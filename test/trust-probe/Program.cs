using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace TrustProbe;

internal static class Program
{
    [DllImport("libhilog_ndk.z.so", EntryPoint = "OH_LOG_PrintMsg")]
    private static extern int OH_LOG_PrintMsg(int type, int level, uint domain, string tag, string message);

    private static int Main()
    {
        try
        {
            Run().GetAwaiter().GetResult();
        }
        catch (Exception ex)
        {
            Emit($"TRUSTPROBE fatal {ex.GetType().Name}: {OneLine(ex.Message)}");
        }

        // The HAP host tears down after Main returns; keep the process alive briefly so
        // hilog receives every line before the ability is stopped.
        Thread.Sleep(2000);
        return 0;
    }

    private static async Task Run()
    {
        string certFile = FormatEnv(Environment.GetEnvironmentVariable("SSL_CERT_FILE"));
        string certDir = FormatEnv(Environment.GetEnvironmentVariable("SSL_CERT_DIR"));
        Emit($"TRUSTPROBE env cert_file={certFile} cert_dir={certDir}");

        if (Environment.GetEnvironmentVariable("TRUSTPROBE_CHAIN_ONLY") == "1")
        {
            RunChain("custom", "custom-leaf");
            RunChain("system", "system-leaf");
            RunChain("self", "self-signed");
            RunChain("expired", "custom-expired");
            Emit("TRUSTPROBE done");
            return;
        }

        await RunLocal("custom", "custom-leaf", "trustprobe.test");
        await RunLocal("system", "system-leaf", "trustprobe.test");
        await RunLocal("self", "self-signed", "trustprobe.test");
        await RunLocal("expired", "custom-expired", "trustprobe.test");
        await RunLocal("wrong_host", "custom-wrong-host", "trustprobe.test");

        if (Environment.GetEnvironmentVariable("TRUSTPROBE_SKIP_PUBLIC") != "1")
        {
            var (ok, error) = await ProbePublicAsync("api.github.com");
            Emit($"TRUSTPROBE case public ok={ok} err={error}");
        }

        Emit("TRUSTPROBE done");
    }

    private static void RunChain(string name, string certBase)
    {
        using var cert = X509Certificate2.CreateFromPem(Resource($"{certBase}.pem"));
        using var chain = new X509Chain();
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.VerificationFlags = X509VerificationFlags.NoFlag;
        bool ok = chain.Build(cert);
        string status = string.Join(",", chain.ChainStatus.Select(s => s.Status));
        Emit($"TRUSTPROBE chain {name} ok={ok} status=[{status}]");
    }

    private static async Task RunLocal(string name, string certBase, string targetHost)
    {
        using var cert = LoadServerCertificate(certBase);
        var (ok, error) = await ProbeLocalAsync(cert, targetHost);
        Emit($"TRUSTPROBE case {name} ok={ok} err={error}");
    }

    private static IPAddress LocalConnectAddress()
    {
        // Prefer a configured loopback address; minimal container userlands can lack one,
        // so fall back to the first up non-loopback IPv4 interface.
        IPAddress? loopback = null;
        IPAddress? other = null;
        try
        {
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (nic.OperationalStatus != OperationalStatus.Up)
                {
                    continue;
                }
                foreach (var unicast in nic.GetIPProperties().UnicastAddresses)
                {
                    if (unicast.Address.AddressFamily != AddressFamily.InterNetwork)
                    {
                        continue;
                    }
                    if (IPAddress.IsLoopback(unicast.Address))
                    {
                        loopback ??= unicast.Address;
                    }
                    else if (nic.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                    {
                        other ??= unicast.Address;
                    }
                }
            }
        }
        catch
        {
            // Fall back below.
        }
        return loopback ?? other ?? IPAddress.Loopback;
    }

    private static async Task<(bool ok, string error)> ProbeLocalAsync(X509Certificate2 serverCert, string targetHost)
    {
        var listener = new TcpListener(IPAddress.Any, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        IPAddress connectAddress = LocalConnectAddress();
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15));

        var serverTask = Task.Run(async () =>
        {
            try
            {
                using var client = await listener.AcceptTcpClientAsync(cts.Token);
                using var ssl = new SslStream(client.GetStream(), leaveInnerStreamOpen: false);
                await ssl.AuthenticateAsServerAsync(new SslServerAuthenticationOptions
                {
                    ServerCertificate = serverCert,
                    ClientCertificateRequired = false,
                    EnabledSslProtocols = SslProtocols.Tls13 | SslProtocols.Tls12,
                    CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
                }, cts.Token);
                await ssl.WriteAsync(new byte[] { (byte)'O', (byte)'K' }, cts.Token);
                await ssl.FlushAsync(cts.Token);
            }
            catch
            {
                // The client-side result carries the assertion; server handshake failures are expected
                // for expired/self-signed/wrong-host fixtures.
            }
            finally
            {
                try { listener.Stop(); } catch { }
            }
        }, cts.Token);

        try
        {
            using var tcp = new TcpClient();
            await tcp.ConnectAsync(connectAddress, port, cts.Token);
            using var ssl = new SslStream(tcp.GetStream(), leaveInnerStreamOpen: false,
                (sender, cert, chain, errors) => errors == SslPolicyErrors.None);
            await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = targetHost,
                EnabledSslProtocols = SslProtocols.Tls13 | SslProtocols.Tls12,
                CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
            }, cts.Token);
            return (true, "-");
        }
        catch (Exception ex)
        {
            return (false, ErrorCode(ex));
        }
        finally
        {
            cts.Cancel();
            try { await serverTask; } catch { }
            try { listener.Stop(); } catch { }
        }
    }

    private static async Task<(bool ok, string error)> ProbePublicAsync(string host)
    {
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(12));
        try
        {
            using var tcp = new TcpClient();
            await tcp.ConnectAsync(host, 443, cts.Token);
            using var ssl = new SslStream(tcp.GetStream(), leaveInnerStreamOpen: false,
                (sender, cert, chain, errors) => errors == SslPolicyErrors.None);
            await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = host,
                EnabledSslProtocols = SslProtocols.Tls13 | SslProtocols.Tls12,
                CertificateRevocationCheckMode = X509RevocationMode.NoCheck,
            }, cts.Token);
            return (true, "-");
        }
        catch (Exception ex)
        {
            return (false, ErrorCode(ex));
        }
    }

    private static X509Certificate2 LoadServerCertificate(string baseName)
    {
        string certPem = Resource($"{baseName}.pem");
        string keyPem = Resource($"{baseName}.key");
        using var ephemeral = X509Certificate2.CreateFromPem(certPem, keyPem);
        return X509CertificateLoader.LoadPkcs12(ephemeral.Export(X509ContentType.Pkcs12), null);
    }

    private static string Resource(string name)
    {
        var assembly = Assembly.GetExecutingAssembly();
        string resourceName = $"trustprobe.{name}";
        using var stream = assembly.GetManifestResourceStream(resourceName)
            ?? throw new InvalidOperationException($"missing embedded resource {resourceName}");
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    private static string ErrorCode(Exception ex)
    {
        var parts = new List<string>();
        for (Exception? current = ex; current is not null; current = current.InnerException)
        {
            parts.Add(current.GetType().Name);
            if (current is AuthenticationException || current is CryptographicException)
            {
                string message = OneLine(current.Message);
                if (message.Length > 80)
                {
                    message = message[..80];
                }
                if (message.Length > 0)
                {
                    parts.Add(message);
                }
            }
        }
        return string.Join(":", parts).Replace(' ', '_');
    }

    private static string OneLine(string value) =>
        value.Replace('\r', ' ').Replace('\n', ' ').Trim();

    private static string FormatEnv(string? value) =>
        value is null ? "<unset>" : value.Length == 0 ? "<empty>" : value;

    private static void Emit(string message)
    {
        Console.WriteLine(message);
        Console.Out.Flush();
        try
        {
            _ = OH_LOG_PrintMsg(0, 4, 0x0000, "trustprobe", message);
        }
        catch
        {
            // CLI/container runs have no hilog NDK library; stdout is the result channel there.
        }
    }
}
