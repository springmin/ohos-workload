using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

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
        await RunRevocationProbe();
        await RunExtendedRevocationProbe();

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

    private static async Task RunRevocationProbe()
    {
        const int crlPort = 58080;
        byte[] goodCrl = ResourceBytes("revoc-good.crl");
        byte[] revokedCrl = ResourceBytes("revoc-revoked.crl");
        int goodRequests = 0;
        int revokedRequests = 0;
        var listener = new TcpListener(IPAddress.Loopback, crlPort);
        try
        {
            listener.Start();
        }
        catch (Exception ex)
        {
            Emit($"TRUSTPROBE revocation setup-error={ErrorCode(ex)}");
            return;
        }
        using var cts = new CancellationTokenSource(TimeSpan.FromMinutes(2));
        var serverTask = Task.Run(async () =>
        {
            while (!cts.IsCancellationRequested)
            {
                TcpClient client;
                try
                {
                    client = await listener.AcceptTcpClientAsync(cts.Token);
                }
                catch
                {
                    break;
                }
                _ = Task.Run(async () =>
                {
                    try
                    {
                        using (client)
                        {
                            var stream = client.GetStream();
                            using var reader = new StreamReader(stream, Encoding.ASCII, false, 1024, leaveOpen: true);
                            string requestLine = await reader.ReadLineAsync() ?? "";
                            string? header;
                            while (!string.IsNullOrEmpty(header = await reader.ReadLineAsync())) { }
                            bool wantRevoked = requestLine.Contains("/revocation-revoked.crl", StringComparison.Ordinal);
                            if (wantRevoked) Interlocked.Increment(ref revokedRequests);
                            else Interlocked.Increment(ref goodRequests);
                            byte[] body = wantRevoked ? revokedCrl : goodCrl;
                            string headers = $"HTTP/1.1 200 OK\r\nContent-Type: application/pkix-crl\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n";
                            await stream.WriteAsync(Encoding.ASCII.GetBytes(headers));
                            await stream.WriteAsync(body);
                            await stream.FlushAsync();
                        }
                    }
                    catch
                    {
                    }
                });
            }
        });
        try
        {
            using var root = X509Certificate2.CreateFromPem(Resource("revoc-root.pem"));
            using var goodLeaf = LoadServerCertificate("revoc-good-leaf");
            using var revokedLeaf = LoadServerCertificate("revoc-revoked-leaf");
            var (goodChainOk, goodStatus) = await RunChainWithRevocationAsync(root, goodLeaf);
            Emit($"TRUSTPROBE chain revoc_good ok={goodChainOk} status=[{goodStatus}]");
            var (goodTlsOk, goodErr) = await ProbeLocalRevocationAsync(goodLeaf, "revocgood.test", root);
            Emit($"TRUSTPROBE case revoc_good ok={goodTlsOk} err={goodErr}");
            int goodCount = Volatile.Read(ref goodRequests);
            var (revokedChainOk, revokedStatus) = await RunChainWithRevocationAsync(root, revokedLeaf);
            Emit($"TRUSTPROBE chain revoc_revoked ok={revokedChainOk} status=[{revokedStatus}]");
            var (revokedTlsOk, revokedErr) = await ProbeLocalRevocationAsync(revokedLeaf, "revocrevoked.test", root);
            Emit($"TRUSTPROBE case revoc_revoked ok={revokedTlsOk} err={revokedErr}");
            int revokedCount = Volatile.Read(ref revokedRequests);
            Emit($"TRUSTPROBE revocation crl_requests good={goodCount} revoked={revokedCount}");
        }
        catch (Exception ex)
        {
            Emit($"TRUSTPROBE revocation error={ErrorCode(ex)}");
        }
        finally
        {
            cts.Cancel();
            try { listener.Stop(); } catch { }
            try { await serverTask; } catch { }
        }
    }

    private static async Task RunExtendedRevocationProbe()
    {
        var missingOcspListener = new TcpListener(IPAddress.Loopback, 58081);
        var timeoutListener = new TcpListener(IPAddress.Loopback, 58082);
        var ocspGoodListener = new TcpListener(IPAddress.Loopback, 58083);
        int missingCrlRequests = 0;
        int ocspRequests = 0;
        int ocspGoodRequests = 0;
        int timeoutAccepts = 0;
        var timeoutClients = new List<TcpClient>();
        var timeoutLock = new object();
        try
        {
            missingOcspListener.Start();
            timeoutListener.Start();
            ocspGoodListener.Start();
        }
        catch (Exception ex)
        {
            Emit($"TRUSTPROBE revocation extended setup-error={ErrorCode(ex)}");
            try { missingOcspListener.Stop(); } catch { }
            try { timeoutListener.Stop(); } catch { }
            try { ocspGoodListener.Stop(); } catch { }
            return;
        }
        using var cts = new CancellationTokenSource(TimeSpan.FromMinutes(2));
        var missingServerTask = Task.Run(async () =>
        {
            while (!cts.IsCancellationRequested)
            {
                TcpClient client;
                try { client = await missingOcspListener.AcceptTcpClientAsync(cts.Token); }
                catch { break; }
                _ = Task.Run(async () =>
                {
                    try
                    {
                        using (client)
                        {
                            var stream = client.GetStream();
                            using var reader = new StreamReader(stream, Encoding.ASCII, false, 1024, leaveOpen: true);
                            string requestLine = await reader.ReadLineAsync() ?? "";
                            string? header;
                            while (!string.IsNullOrEmpty(header = await reader.ReadLineAsync())) { }
                            if (requestLine.Contains("/ocsp", StringComparison.OrdinalIgnoreCase))
                            {
                                Interlocked.Increment(ref ocspRequests);
                            }
                            else if (requestLine.Contains("/revocation-missing.crl", StringComparison.OrdinalIgnoreCase))
                            {
                                Interlocked.Increment(ref missingCrlRequests);
                            }
                            byte[] body = Encoding.ASCII.GetBytes("missing");
                            string headers = $"HTTP/1.1 404 Not Found\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n";
                            await stream.WriteAsync(Encoding.ASCII.GetBytes(headers));
                            await stream.WriteAsync(body);
                            await stream.FlushAsync();
                        }
                    }
                    catch
                    {
                    }
                });
            }
        });
        var timeoutServerTask = Task.Run(async () =>
        {
            while (!cts.IsCancellationRequested)
            {
                TcpClient client;
                try { client = await timeoutListener.AcceptTcpClientAsync(cts.Token); }
                catch { break; }
                lock (timeoutLock) { timeoutClients.Add(client); }
                Interlocked.Increment(ref timeoutAccepts);
                // Deliberately do not respond: exercises the CRL retrieval timeout path.
            }
        });
        byte[] ocspGoodResponse = ResourceBytes("revoc-ocsp-good.ocsp");
        var ocspGoodServerTask = Task.Run(async () =>
        {
            while (!cts.IsCancellationRequested)
            {
                TcpClient client;
                try { client = await ocspGoodListener.AcceptTcpClientAsync(cts.Token); }
                catch { break; }
                _ = Task.Run(async () =>
                {
                    try
                    {
                        using (client)
                        {
                            var stream = client.GetStream();
                            using var reader = new StreamReader(stream, Encoding.ASCII, false, 1024, leaveOpen: true);
                            string requestLine = await reader.ReadLineAsync() ?? "";
                            int contentLength = 0;
                            string? header;
                            while (!string.IsNullOrEmpty(header = await reader.ReadLineAsync()))
                            {
                                const string prefix = "Content-Length:";
                                if (header.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                                {
                                    _ = int.TryParse(header[prefix.Length..].Trim(), out contentLength);
                                }
                            }
                            if (contentLength > 0)
                            {
                                var requestBody = new byte[contentLength];
                                int read = 0;
                                while (read < contentLength)
                                {
                                    int n = await stream.ReadAsync(requestBody.AsMemory(read, contentLength - read));
                                    if (n <= 0)
                                    {
                                        break;
                                    }
                                    read += n;
                                }
                            }
                            bool isOcsp = requestLine.Contains("/ocsp", StringComparison.OrdinalIgnoreCase);
                            if (isOcsp)
                            {
                                Interlocked.Increment(ref ocspGoodRequests);
                            }
                            byte[] body = isOcsp ? ocspGoodResponse : Encoding.ASCII.GetBytes("missing");
                            string statusLine = isOcsp ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 404 Not Found\r\n";
                            string headers = statusLine +
                                (isOcsp ? "Content-Type: application/ocsp-response\r\n" : "") +
                                $"Content-Length: {body.Length}\r\nConnection: close\r\n\r\n";
                            await stream.WriteAsync(Encoding.ASCII.GetBytes(headers));
                            await stream.WriteAsync(body);
                            await stream.FlushAsync();
                        }
                    }
                    catch
                    {
                    }
                });
            }
        });
        try
        {
            using var root = X509Certificate2.CreateFromPem(Resource("revoc-missing-root.pem"));
            using var missingLeaf = LoadServerCertificate("revoc-missing-leaf");
            using var timeoutLeaf = LoadServerCertificate("revoc-timeout-leaf");
            using var ocspLeaf = LoadServerCertificate("revoc-ocsp-leaf");
            using var ocspGoodLeaf = LoadServerCertificate("revoc-ocsp-good-leaf");

            var sw = System.Diagnostics.Stopwatch.StartNew();
            var (missingOk, missingStatus) = await RunChainWithRevocationAsync(root, missingLeaf, TimeSpan.FromSeconds(5));
            sw.Stop();
            Emit($"TRUSTPROBE chain revoc_missing ok={missingOk} status=[{missingStatus}] elapsed_ms={sw.ElapsedMilliseconds} crl_requests={Volatile.Read(ref missingCrlRequests)}");

            sw.Restart();
            var (timeoutOk, timeoutStatus) = await RunChainWithRevocationAsync(root, timeoutLeaf, TimeSpan.FromSeconds(5));
            sw.Stop();
            Emit($"TRUSTPROBE chain revoc_timeout ok={timeoutOk} status=[{timeoutStatus}] elapsed_ms={sw.ElapsedMilliseconds} timeout_accepts={Volatile.Read(ref timeoutAccepts)}");

            sw.Restart();
            var (ocspOk, ocspStatus) = await RunChainWithRevocationAsync(root, ocspLeaf, TimeSpan.FromSeconds(5));
            sw.Stop();
            Emit($"TRUSTPROBE chain revoc_ocsp ok={ocspOk} status=[{ocspStatus}] elapsed_ms={sw.ElapsedMilliseconds} ocsp_requests={Volatile.Read(ref ocspRequests)}");

            sw.Restart();
            var (ocspGoodOk, ocspGoodStatus) = await RunChainWithRevocationAsync(root, ocspGoodLeaf, TimeSpan.FromSeconds(5));
            sw.Stop();
            Emit($"TRUSTPROBE chain revoc_ocsp_good ok={ocspGoodOk} status=[{ocspGoodStatus}] elapsed_ms={sw.ElapsedMilliseconds} ocsp_good_requests={Volatile.Read(ref ocspGoodRequests)}");
            var (ocspGoodTlsOk, ocspGoodErr) = await ProbeLocalRevocationAsync(ocspGoodLeaf, "revococspgood.test", root);
            Emit($"TRUSTPROBE case revoc_ocsp_good ok={ocspGoodTlsOk} err={ocspGoodErr}");
            Emit($"TRUSTPROBE revocation extended missing_crl_requests={Volatile.Read(ref missingCrlRequests)} timeout_accepts={Volatile.Read(ref timeoutAccepts)} ocsp_requests={Volatile.Read(ref ocspRequests)} ocsp_good_requests={Volatile.Read(ref ocspGoodRequests)}");
        }
        catch (Exception ex)
        {
            Emit($"TRUSTPROBE revocation extended error={ErrorCode(ex)}");
        }
        finally
        {
            cts.Cancel();
            try { missingOcspListener.Stop(); } catch { }
            try { timeoutListener.Stop(); } catch { }
            try { ocspGoodListener.Stop(); } catch { }
            lock (timeoutLock)
            {
                foreach (var client in timeoutClients)
                {
                    try { client.Dispose(); } catch { }
                }
                timeoutClients.Clear();
            }
            try { await missingServerTask; } catch { }
            try { await timeoutServerTask; } catch { }
            try { await ocspGoodServerTask; } catch { }
        }
    }

    private static async Task<(bool ok, string status)> RunChainWithRevocationAsync(
        X509Certificate2 root, X509Certificate2 leaf, TimeSpan? retrievalTimeout = null)
    {
        try
        {
            return await Task.Run(() =>
            {
                using var chain = new X509Chain();
                chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
                chain.ChainPolicy.CustomTrustStore.Add(root);
                chain.ChainPolicy.RevocationMode = X509RevocationMode.Online;
                chain.ChainPolicy.RevocationFlag = X509RevocationFlag.EndCertificateOnly;
                chain.ChainPolicy.VerificationFlags = X509VerificationFlags.NoFlag;
                chain.ChainPolicy.UrlRetrievalTimeout = retrievalTimeout ?? TimeSpan.FromSeconds(15);
                chain.ChainPolicy.DisableCertificateDownloads = false;
                bool ok = chain.Build(leaf);
                string status = string.Join(",", chain.ChainStatus.Select(s => s.Status));
                return (ok, status);
            }).WaitAsync(TimeSpan.FromSeconds(30));
        }
        catch (Exception ex)
        {
            return (false, "exception:" + ErrorCode(ex));
        }
    }

    private static async Task<(bool ok, string error)> ProbeLocalRevocationAsync(
        X509Certificate2 serverCert, string targetHost, X509Certificate2 customRoot)
    {
        var listener = new TcpListener(IPAddress.Any, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        IPAddress connectAddress = LocalConnectAddress();
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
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
            var policy = new X509ChainPolicy
            {
                TrustMode = X509ChainTrustMode.CustomRootTrust,
                RevocationMode = X509RevocationMode.Online,
                RevocationFlag = X509RevocationFlag.EndCertificateOnly,
                VerificationFlags = X509VerificationFlags.NoFlag,
                UrlRetrievalTimeout = TimeSpan.FromSeconds(15),
                DisableCertificateDownloads = false,
            };
            policy.CustomTrustStore.Add(customRoot);
            await ssl.AuthenticateAsClientAsync(new SslClientAuthenticationOptions
            {
                TargetHost = targetHost,
                EnabledSslProtocols = SslProtocols.Tls13 | SslProtocols.Tls12,
                CertificateRevocationCheckMode = X509RevocationMode.Online,
                CertificateChainPolicy = policy,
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

    private static byte[] ResourceBytes(string name)
    {
        var assembly = Assembly.GetExecutingAssembly();
        string resourceName = $"trustprobe.{name}";
        using var stream = assembly.GetManifestResourceStream(resourceName)
            ?? throw new InvalidOperationException($"missing embedded resource {resourceName}");
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        return ms.ToArray();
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
