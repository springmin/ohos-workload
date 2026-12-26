using System.Diagnostics;
using System.Globalization;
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

var lines = new List<string>
{
    $"X64_HAP_TLS_DIAG_RESULT ok culture={CultureInfo.CurrentCulture.Name} cultures={CultureInfo.GetCultures(CultureTypes.AllCultures).Length} framework={RuntimeInformation.FrameworkDescription} os={RuntimeInformation.OSDescription}",
    $"TRUSTPROBE env cert_file={FormatEnv(Environment.GetEnvironmentVariable("SSL_CERT_FILE"))} cert_dir={FormatEnv(Environment.GetEnvironmentVariable("SSL_CERT_DIR"))}",
    $"TRUSTPROBE chain custom {Chain("custom-leaf.pem")}",
    $"TRUSTPROBE chain system {Chain("system-leaf.pem")}",
    $"TRUSTPROBE chain self {Chain("self-signed.pem")}",
    $"TRUSTPROBE chain expired {Chain("custom-expired.pem")}",
};
foreach (var (name, certBase, targetHost) in new[]
{
    ("custom", "custom-leaf", "trustprobe.test"),
    ("system", "system-leaf", "trustprobe.test"),
    ("self", "self-signed", "trustprobe.test"),
    ("expired", "custom-expired", "trustprobe.test"),
    ("wrong_host", "custom-wrong-host", "trustprobe.test"),
})
{
    var (ok, detail) = await RunLocalAsync(certBase, targetHost);
    lines.Add($"TRUSTPROBE tls {name} ok={ok} detail={detail}");
}
lines.Add($"REVOCATION {await RunRevocationProbeAsync()}");

string tzdir = FormatEnv(Environment.GetEnvironmentVariable("TZDIR"));
string tzid = "?";
string tzOffset = "?";
try
{
    var berlin = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
    tzid = berlin.Id;
    var jan = TimeZoneInfo.ConvertTime(new DateTimeOffset(2026, 1, 15, 12, 0, 0, TimeSpan.Zero), berlin);
    var jul = TimeZoneInfo.ConvertTime(new DateTimeOffset(2026, 7, 15, 12, 0, 0, TimeSpan.Zero), berlin);
    tzOffset = $"jan={jan.Offset},jul={jul.Offset}";
}
catch (Exception ex)
{
    tzid = "error=" + ex.GetType().Name;
}
int zones = -1;
try { zones = TimeZoneInfo.GetSystemTimeZones().Count; } catch { }
lines.Add($"TZPROBE tzdir={tzdir} tzid={tzid} tzoffset={tzOffset} zones={zones}");

string selfPidText = Environment.ProcessId.ToString();
string selfStatusRaw = "";
try { selfStatusRaw = File.ReadAllText($"/proc/{selfPidText}/status"); } catch (Exception ex) { selfStatusRaw = "error:" + ex.GetType().Name + ":" + ex.Message; }
string ppidText = "?";
foreach (var line in (selfStatusRaw ?? "").Split('\n'))
{
    if (line.StartsWith("PPid:")) { ppidText = line.Substring(5).Trim(); break; }
}
string procMount = "";
try
{
    foreach (var line in File.ReadLines("/proc/mounts"))
    {
        if (line.Contains(" /proc ")) { procMount = line; break; }
    }
}
catch (Exception ex) { procMount = "error:" + ex.GetType().Name; }
lines.Add($"PROCDIAG pid={selfPidText} ppid={ppidText} self_mem={TryOpenMem("/proc/self/mem")} parent_mem={TryOpenMem($"/proc/{ppidText}/mem")}");
lines.Add($"PROCDIAG proc_mount={OneLine(procMount)}");
lines.Add($"PROCDIAG status={OneLine(FilterStatus(selfStatusRaw))}");
lines.Add($"SHELLDIAG {RunShellDiag()}");

string createdump = "not-run";
string dumpPath = Path.Combine(Path.GetTempPath(), "x64hap-tlsdiag.dmp");
try
{
    string baseDir = AppContext.BaseDirectory;
    string asmDir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location) ?? "";
    string? tool = new[]
        {
            Path.Combine(baseDir, "createdump.so"),
            Path.Combine(baseDir, "createdump"),
            Path.Combine(asmDir, "createdump.so"),
            Path.Combine(asmDir, "createdump"),
        }
        .Where(p => !string.IsNullOrEmpty(p))
        .FirstOrDefault(File.Exists);
    if (tool is null)
    {
        createdump = $"createdump missing baseDir={baseDir} asmDir={asmDir}";
    }
    else
    {
        try { File.Delete(dumpPath); } catch { }
        var psi = new ProcessStartInfo(tool)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("-d");
        psi.ArgumentList.Add("-n");
        psi.ArgumentList.Add("-f");
        psi.ArgumentList.Add(dumpPath);
        using var process = Process.Start(psi);
        if (process is null)
        {
            createdump = "process start null";
        }
        else
        {
            var stdoutTask = process.StandardOutput.ReadToEndAsync();
            var stderrTask = process.StandardError.ReadToEndAsync();
            bool exited = process.WaitForExit(120000);
            if (!exited)
            {
                try { process.Kill(); } catch { }
                createdump = "timeout";
            }
            else
            {
                string stdout = OneLine(await stdoutTask);
                string stderr = OneLine(await stderrTask);
                if (stdout.Length > 1200) stdout = stdout[..1200];
                if (stderr.Length > 1200) stderr = stderr[..1200];
                bool exists = File.Exists(dumpPath);
                long size = exists ? new FileInfo(dumpPath).Length : 0;
                string header = "";
                if (exists)
                {
                    using var fs = File.OpenRead(dumpPath);
                    var buf = new byte[4];
                    int read = fs.Read(buf, 0, 4);
                    header = Encoding.ASCII.GetString(buf, 0, read);
                }
                createdump = $"exit={process.ExitCode} exists={exists} size={size} header={header} stdout=[{stdout}] stderr=[{stderr}]";
            }
        }
    }
}
catch (Exception ex)
{
    createdump = $"exception={ex.GetType().Name}:{OneLine(ex.Message)}";
}
lines.Add($"CREATEDUMP {createdump}");
// Probe the dumpable/procfs gate only after the createdump attempt: setting PR_SET_DUMPABLE=1
// before invoking createdump on KaihongOS lets createdump reach ptrace/attach and suspend the
// target (observed as a stopped app on boot30), so the diagnostic must not alter that path.
string selfMaps = ProcSummary("/proc/self/maps");
string corePattern = TryReadSmall("/proc/sys/kernel/core_pattern");
string ptraceScope = TryReadSmall("/proc/sys/kernel/yama/ptrace_scope");
int dumpableBefore = NativeProc.Prctl(3, 0, 0, 0, 0);
int setDumpableRc = NativeProc.Prctl(4, 1, 0, 0, 0);
int setDumpableErrno = Marshal.GetLastWin32Error();
int dumpableAfter = NativeProc.Prctl(3, 0, 0, 0, 0);
string selfMemAfter = TryOpenMem("/proc/self/mem");
string parentMemAfter = TryOpenMem($"/proc/{ppidText}/mem");
int restoreDumpableRc = NativeProc.Prctl(4, (nuint)dumpableBefore, 0, 0, 0);
lines.Add($"PROCBLOCK gid={NativeProc.GetGid()} dumpable_before={dumpableBefore} prctl_set_rc={setDumpableRc} errno={setDumpableErrno} dumpable_after={dumpableAfter} restore_rc={restoreDumpableRc} self_mem_after={selfMemAfter} parent_mem_after={parentMemAfter} self_maps={selfMaps} core_pattern={corePattern} ptrace_scope={ptraceScope}");
lines.Add($"DumpPath {dumpPath}");
lines.Add($"ENV HOME={Environment.GetEnvironmentVariable("HOME")}");
lines.Add($"ENV TMPDIR={Environment.GetEnvironmentVariable("TMPDIR")}");
lines.Add($"TempPath={Path.GetTempPath()}");
lines.Add($"BaseDirectory={AppContext.BaseDirectory}");
lines.Add($"AssemblyLocation={Assembly.GetExecutingAssembly().Location}");

string payload = string.Join("\n", lines) + "\n";
var candidates = new List<string>
{
    "/data/local/tmp/x64hap-tlsdiag-result.txt",
    Path.Combine(Path.GetTempPath(), "x64hap-tlsdiag-result.txt"),
    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "x64hap-tlsdiag-result.txt"),
};
foreach (var path in candidates)
{
    try
    {
        string? dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
        File.WriteAllText(path, payload);
    }
    catch
    {
    }
}
Console.WriteLine(lines[0]);
Console.WriteLine(lines[^6]);
return 0;

static string FormatEnv(string? value) =>
    value is null ? "<unset>" : value.Length == 0 ? "<empty>" : value;

static string OneLine(string value) =>
    value.Replace('\r', ' ').Replace('\n', ' ').Trim();

static string Resource(string name)
{
    using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream($"probe.{name}")
        ?? throw new InvalidOperationException($"missing embedded resource probe.{name}");
    using var reader = new StreamReader(stream);
    return reader.ReadToEnd();
}

static byte[] ResourceBytes(string name)
{
    using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream($"probe.{name}")
        ?? throw new InvalidOperationException($"missing embedded resource probe.{name}");
    using var memory = new MemoryStream();
    stream.CopyTo(memory);
    return memory.ToArray();
}

static string Chain(string certFile)
{
    try
    {
        using var cert = X509Certificate2.CreateFromPem(Resource(certFile));
        using var chain = new X509Chain();
        chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
        chain.ChainPolicy.VerificationFlags = X509VerificationFlags.NoFlag;
        bool ok = chain.Build(cert);
        string status = string.Join(",", chain.ChainStatus.Select(s => s.Status));
        return $"ok={ok} status=[{status}]";
    }
    catch (Exception ex)
    {
        return $"exception={ex.GetType().Name}:{OneLine(ex.Message)}";
    }
}

static IPAddress LocalConnectAddress()
{
    IPAddress? loopback = null;
    IPAddress? other = null;
    try
    {
        foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (nic.OperationalStatus != OperationalStatus.Up) continue;
            foreach (var unicast in nic.GetIPProperties().UnicastAddresses)
            {
                if (unicast.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                if (IPAddress.IsLoopback(unicast.Address)) loopback ??= unicast.Address;
                else if (nic.NetworkInterfaceType != NetworkInterfaceType.Loopback) other ??= unicast.Address;
            }
        }
    }
    catch
    {
    }
    return loopback ?? other ?? IPAddress.Loopback;
}

static async Task<string> RunRevocationProbeAsync()
{
    const int crlPort = 58080;
    var goodCrl = ResourceBytes("revoc-good.crl");
    var revokedCrl = ResourceBytes("revoc-revoked.crl");
    int goodRequests = 0;
    int revokedRequests = 0;
    var listener = new TcpListener(IPAddress.Loopback, crlPort);
    try
    {
        listener.Start();
    }
    catch (Exception ex)
    {
        return $"setup-error={ErrorCode(ex)}";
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
                        // Distinct CDP URLs per leaf avoid any process-wide CRL cache hit.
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
        using var goodEphemeral = X509Certificate2.CreateFromPem(Resource("revoc-good-leaf.pem"), Resource("revoc-good-leaf.key"));
        using var goodLeaf = X509CertificateLoader.LoadPkcs12(goodEphemeral.Export(X509ContentType.Pkcs12), null);
        using var revokedEphemeral = X509Certificate2.CreateFromPem(Resource("revoc-revoked-leaf.pem"), Resource("revoc-revoked-leaf.key"));
        using var revokedLeaf = X509CertificateLoader.LoadPkcs12(revokedEphemeral.Export(X509ContentType.Pkcs12), null);

        var (goodOk, goodStatus) = await RunChainWithRevocationAsync(root, goodLeaf);
        var (goodTlsOk, goodTlsDetail) = await RunLocalAsync("revoc-good-leaf", "revocgood.test", root, X509RevocationMode.Online);
        int goodCount = Volatile.Read(ref goodRequests);

        var (badOk, badStatus) = await RunChainWithRevocationAsync(root, revokedLeaf);
        var (badTlsOk, badTlsDetail) = await RunLocalAsync("revoc-revoked-leaf", "revocrevoked.test", root, X509RevocationMode.Online);
        int revokedCount = Volatile.Read(ref revokedRequests);

        bool passed = goodOk && goodTlsOk && !badOk && badStatus.Contains("Revoked", StringComparison.OrdinalIgnoreCase)
            && !badTlsOk && goodCount >= 1 && revokedCount >= 1;
        return $"ok={passed} chain_good={goodOk} status_good=[{goodStatus}] tls_good={goodTlsOk}:{goodTlsDetail} "
            + $"chain_revoked={badOk} status_revoked=[{badStatus}] tls_revoked={badTlsOk}:{badTlsDetail} "
            + $"crl_requests=good={goodCount},revoked={revokedCount}";
    }
    catch (Exception ex)
    {
        return $"exception={ErrorCode(ex)}";
    }
    finally
    {
        cts.Cancel();
        try { listener.Stop(); } catch { }
        try { await serverTask; } catch { }
    }
}

static async Task<(bool ok, string status)> RunChainWithRevocationAsync(X509Certificate2 root, X509Certificate2 leaf)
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
            chain.ChainPolicy.UrlRetrievalTimeout = TimeSpan.FromSeconds(15);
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

static async Task<(bool ok, string detail)> RunLocalAsync(
    string certBase, string targetHost, X509Certificate2? customRoot = null,
    X509RevocationMode revocationMode = X509RevocationMode.NoCheck)
{
    try
    {
        using var ephemeral = X509Certificate2.CreateFromPem(Resource(certBase + ".pem"), Resource(certBase + ".key"));
        using var serverCert = X509CertificateLoader.LoadPkcs12(ephemeral.Export(X509ContentType.Pkcs12), null);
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
            var options = new SslClientAuthenticationOptions
            {
                TargetHost = targetHost,
                EnabledSslProtocols = SslProtocols.Tls13 | SslProtocols.Tls12,
                CertificateRevocationCheckMode = revocationMode,
            };
            if (customRoot is not null && revocationMode != X509RevocationMode.NoCheck)
            {
                var policy = new X509ChainPolicy
                {
                    TrustMode = X509ChainTrustMode.CustomRootTrust,
                    RevocationMode = revocationMode,
                    RevocationFlag = X509RevocationFlag.EndCertificateOnly,
                    VerificationFlags = X509VerificationFlags.NoFlag,
                    UrlRetrievalTimeout = TimeSpan.FromSeconds(15),
                    DisableCertificateDownloads = false,
                };
                policy.CustomTrustStore.Add(customRoot);
                options.CertificateChainPolicy = policy;
            }
            await ssl.AuthenticateAsClientAsync(options, cts.Token);
            return (true, ssl.SslProtocol.ToString());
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
    catch (Exception ex)
    {
        return (false, "setup:" + ErrorCode(ex));
    }
}

static string ErrorCode(Exception ex)
{
    var parts = new List<string>();
    for (Exception? current = ex; current is not null; current = current.InnerException)
    {
        parts.Add(current.GetType().Name);
        if (current is AuthenticationException || current is CryptographicException)
        {
            string message = OneLine(current.Message);
            if (message.Length > 100) message = message[..100];
            if (message.Length > 0) parts.Add(message);
        }
    }
    return string.Join(":", parts).Replace(' ', '_');
}

static string TryOpenMem(string path)
{
    try
    {
        if (!File.Exists(path)) return "exists=False";
        using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        return "exists=True open=True";
    }
    catch (Exception ex)
    {
        return $"exists=True open=False {ex.GetType().Name} hr=0x{ex.HResult:x} msg={OneLine(ex.Message)}";
    }
}

static string ProcSummary(string path)
{
    try
    {
        if (!File.Exists(path)) return "exists=False";
        string text = File.ReadAllText(path);
        return $"ok(lines={text.Split('\n').Length},bytes={text.Length})";
    }
    catch (Exception ex)
    {
        return "error=" + ex.GetType().Name + ":" + OneLine(ex.Message);
    }
}

static string TryReadSmall(string path)
{
    try
    {
        if (!File.Exists(path)) return "<absent>";
        return OneLine(File.ReadAllText(path));
    }
    catch (Exception ex)
    {
        return "error=" + ex.GetType().Name;
    }
}

static string FilterStatus(string status)
{
    var keep = new[] { "Name", "Pid", "PPid", "TracerPid", "Uid", "Gid", "Seccomp", "NoNewPrivs", "CapEff", "CoreDumping" };
    var parts = new List<string>();
    foreach (var line in (status ?? "").Split('\n'))
    {
        int colon = line.IndexOf(':');
        if (colon > 0 && keep.Contains(line[..colon].Trim()))
        {
            parts.Add(line.Trim());
        }
    }
    return string.Join(" | ", parts);
}

static string RunShellDiag()
{
    try
    {
        var psi = new ProcessStartInfo("/system/bin/sh")
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        psi.ArgumentList.Add("-c");
        psi.ArgumentList.Add("export PATH=/system/bin:/vendor/bin:/bin; echo SHELL_PID=$$ SHELL_PPID=$PPID; ls -l /proc/$PPID/mem 2>&1; ls -l /proc/self/mem 2>&1; cat /proc/$PPID/status 2>&1");
        using var process = Process.Start(psi);
        if (process is null) return "start-null";
        var outTask = process.StandardOutput.ReadToEndAsync();
        var errTask = process.StandardError.ReadToEndAsync();
        if (!process.WaitForExit(15000))
        {
            try { process.Kill(); } catch { }
            return "timeout";
        }
        string text = $"exit={process.ExitCode} out=[{OneLine(outTask.Result)}] err=[{OneLine(errTask.Result)}]";
        return text.Length > 1500 ? text[..1500] : text;
    }
    catch (Exception ex)
    {
        return "exception=" + ex.GetType().Name + ":" + OneLine(ex.Message);
    }
}

internal static class NativeProc
{
    [DllImport("libc", EntryPoint = "prctl", SetLastError = true)]
    internal static extern int Prctl(int option, nuint arg2, nuint arg3, nuint arg4, nuint arg5);

    [DllImport("libc", EntryPoint = "getgid")]
    internal static extern uint GetGid();
}
