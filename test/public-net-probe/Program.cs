using System.Net;
using System.Net.Http;
using System.Net.Quic;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace PublicNetProbe;

internal static class Program
{
    [DllImport("libhilog_ndk.z.so", EntryPoint = "OH_LOG_PrintMsg")]
    private static extern int OH_LOG_PrintMsg(int type, int level, uint domain, string tag, string message);

    private static readonly List<(string name, bool ok, string detail)> Results = new();

    private static async Task<int> Main()
    {
        try
        {
            Run().GetAwaiter().GetResult();
        }
        catch (Exception ex)
        {
            Results.Add(("fatal", false, DescribeException(ex)));
        }

        bool ok = Results.TrueForAll(r => r.ok);
        string details = string.Join(";", Results.Select(r =>
            $"{r.name}={(r.ok ? "ok" : "fail")}" + (string.IsNullOrEmpty(r.detail) ? "" : $"({r.detail})")));
        string summary = $"PUBLICNET_RESULT {(ok ? "ok" : "fail")} passed={Results.Count(r => r.ok)} failed={Results.Count(r => !r.ok)} {details} framework={RuntimeInformation.FrameworkDescription}";
        Emit(summary);
        Thread.Sleep(2000);
        return ok ? 0 : 1;
    }

    private static async Task Run()
    {
        // Initial public-network capability track (separate from the loopback/offline
        // stock-image acceptance gate). Endpoints are read-only public test targets.
        await Check("dns", async () =>
        {
            var api = await Dns.GetHostAddressesAsync("api.github.com");
            var cf = await Dns.GetHostAddressesAsync("cloudflare-quic.com");
            if (api.Length == 0 || cf.Length == 0)
                return $"fail(api.github.com={api.Length},cloudflare-quic.com={cf.Length})";
            return $"ok(api.github.com={api.Length},cloudflare-quic.com={cf.Length})";
        });

        await Check("tls-api-github", async () => await TlsProbe("api.github.com"));
        await Check("tls-cloudflare-quic", async () => await TlsProbe("cloudflare-quic.com"));

        await Check("http2-api-github", async () =>
        {
            using var handler = new SocketsHttpHandler { UseProxy = false };
            using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(30) };
            using var request = new HttpRequestMessage(HttpMethod.Get, "https://api.github.com/")
            {
                Version = HttpVersion.Version20,
                VersionPolicy = HttpVersionPolicy.RequestVersionOrLower,
            };
            request.Headers.UserAgent.ParseAdd("public-net-probe/1.0");
            request.Headers.Accept.ParseAdd("application/vnd.github+json");
            using var response = await client.SendAsync(request);
            int code = (int)response.StatusCode;
            string version = response.Version.ToString();
            return response.IsSuccessStatusCode && response.Version.Major == 2
                ? $"ok(http/{response.Version.Major} status={code})"
                : $"fail(http={version} status={code})";
        });

        await Check("http3-cloudflare-quic", async () =>
        {
            bool quicSupported;
            try { quicSupported = QuicListener.IsSupported; } catch { quicSupported = false; }
            if (!quicSupported) return "fail(quic-unsupported)";
            using var handler = new SocketsHttpHandler { UseProxy = false };
            using var client = new HttpClient(handler)
            {
                Timeout = TimeSpan.FromSeconds(45),
                DefaultRequestVersion = HttpVersion.Version30,
                DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact,
            };
            using var response = await client.GetAsync("https://cloudflare-quic.com/");
            int code = (int)response.StatusCode;
            return response.IsSuccessStatusCode && response.Version.Major == 3
                ? $"ok(http/3 status={code})"
                : $"fail(http={response.Version} status={code})";
        });

        // Explicitly allowlisted badssl.com negative TLS endpoints (expected rejection only).
        await Check("tls-expired-badssl", async () => await TlsRejectedProbe("expired.badssl.com"));
        await Check("tls-self-signed-badssl", async () => await TlsRejectedProbe("self-signed.badssl.com"));
        await Check("tls-wrong-host-badssl", async () => await TlsRejectedProbe("wrong.host.badssl.com"));
        await Check("tls-untrusted-root-badssl", async () => await TlsRejectedProbe("untrusted-root.badssl.com"));

        // Diagnostic only (not part of the initial pass count): online revocation status of the
        // public TLS chain. CRL/OCSP support/endpoint behavior is tracked separately.
        try
        {
            using var tcp = new TcpClient();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            await tcp.ConnectAsync("api.github.com", 443, cts.Token);
            using var ssl = new SslStream(tcp.GetStream(), leaveInnerStreamOpen: false);
            await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = "api.github.com",
                EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
                CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
            }, cts.Token);
            using var peer = ssl.RemoteCertificate is null ? null : X509CertificateLoader.LoadCertificate(ssl.RemoteCertificate.Export(X509ContentType.Cert));
            if (peer is not null)
            {
                using var chain = new X509Chain();
                chain.ChainPolicy.RevocationMode = X509RevocationMode.Online;
                chain.ChainPolicy.RevocationFlag = X509RevocationFlag.ExcludeRoot;
                chain.ChainPolicy.DisableCertificateDownloads = false;
                bool built = chain.Build(peer);
                string status = string.Join(",", chain.ChainStatus.Select(s => s.Status));
                Emit($"PUBLICNET info revocation-api-github ok={built} status=[{status}]");
            }
        }
        catch (Exception ex)
        {
            Emit($"PUBLICNET info revocation-api-github error={DescribeException(ex)}");
        }
    }

    private static async Task Check(string name, Func<Task<string>> probe)
    {
        try
        {
            string detail = await probe();
            bool ok = detail.StartsWith("ok", StringComparison.Ordinal);
            Results.Add((name, ok, detail));
            Emit($"PUBLICNET check {name} {detail}");
        }
        catch (Exception ex)
        {
            string detail = "fail(" + DescribeException(ex) + ")";
            Results.Add((name, false, detail));
            Emit($"PUBLICNET check {name} {detail}");
        }
    }

    private static async Task<string> TlsRejectedProbe(string host)
    {
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                string accepted = await TlsProbeOnce(host);
                return $"fail(accepted:{accepted})";
            }
            catch (AuthenticationException ex)
            {
                string message = OneLine(ex.Message);
                if (message.Length > 80)
                {
                    message = message[..80];
                }
                return $"ok(rejected:{message.Replace(';', ',')})";
            }
            catch (Exception ex) when (IsTransient(ex) && attempt < 3)
            {
                Emit($"PUBLICNET info tls-reject-retry host={host} attempt={attempt} err={DescribeException(ex).Replace(';', ',')}");
                await Task.Delay(1000);
            }
            catch (Exception ex) when (IsTransient(ex))
            {
                return $"ok(rejected:transport:{DescribeException(ex).Replace(';', ',')})";
            }
            catch (Exception ex)
            {
                return $"fail(unexpected:{DescribeException(ex).Replace(';', ',')})";
            }
        }
    }

    private static async Task<string> TlsProbe(string host)
    {
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                return await TlsProbeOnce(host);
            }
            catch (Exception ex) when (attempt < 3 && IsTransient(ex))
            {
                Emit($"PUBLICNET info tls-retry host={host} attempt={attempt} err={DescribeException(ex)}");
                await Task.Delay(1000);
            }
        }
    }

    private static async Task<string> TlsProbeOnce(string host)
    {
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        using var tcp = new TcpClient();
        await tcp.ConnectAsync(host, 443, cts.Token);
        using var ssl = new SslStream(tcp.GetStream(), leaveInnerStreamOpen: false);
        await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
        {
            TargetHost = host,
            EnabledSslProtocols = SslProtocols.Tls12 | SslProtocols.Tls13,
            CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
        }, cts.Token);
        bool strong = ssl.SslProtocol is SslProtocols.Tls13 or SslProtocols.Tls12;
        return strong
            ? $"ok({ssl.SslProtocol} cipher={ssl.NegotiatedCipherSuite})"
            : $"fail(unexpected protocol {ssl.SslProtocol})";
    }

    private static bool IsTransient(Exception ex)
    {
        for (Exception? cur = ex; cur is not null; cur = cur.InnerException)
        {
            if (cur is IOException or SocketException or TimeoutException or OperationCanceledException)
            {
                return true;
            }
        }
        return false;
    }

    private static string DescribeException(Exception ex)
    {
        var parts = new List<string>();
        for (Exception? cur = ex; cur is not null; cur = cur.InnerException)
        {
            parts.Add(cur.GetType().Name + ":" + OneLine(cur.Message));
        }
        return string.Join(" -> ", parts);
    }

    private static string OneLine(string value) => value.Replace('\r', ' ').Replace('\n', ' ').Trim();

    private static void Emit(string message)
    {
        Console.WriteLine(message);
        Console.Out.Flush();
        try
        {
            _ = OH_LOG_PrintMsg(0, 4, 0x0000, "publicnet", message);
        }
        catch
        {
            // CLI/container runs without hilog still have stdout.
        }
    }
}
