// Diagnostic channel for the HAP-host investigation. It connects out to the host's
// 127.0.0.1:5090 listener, sends the host status file and a thread stack, then tries to
// create a dump with the staged createdump and stream it to the host.
using System;
using System.Diagnostics;
using System.IO;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Threading;

namespace HelloWeb;

internal static class DiagClient
{
    private const int HostPort = 5090;
    private static readonly string[] Hosts = { "127.0.0.1", "192.168.1.4" };

    public static void Start()
    {
        var thread = new Thread(Run) { IsBackground = true, Name = "hello-web-diag" };
        thread.Start();
    }

    private static void Run()
    {
        TcpClient? client = null;
        foreach (var host in Hosts)
        {
            try
            {
                var candidate = new TcpClient();
                if (candidate.ConnectAsync(host, HostPort).Wait(2000) && candidate.Connected)
                {
                    client = candidate;
                    break;
                }
                candidate.Dispose();
            }
            catch
            {
            }
        }
        if (client is null)
        {
            return;
        }

        try
        {
            using (client)
            {
                using var stream = client.GetStream();
                // Hand-written JSON: NativeAOT trims the reflection serializer, so
                // JsonSerializer.Serialize(object) throws and the diag stream closes
                // before the host sees a single line.
                SendRawJson(stream,
                    "{\"type\":\"status\"," +
                    $"\"pid\":{Environment.ProcessId}," +
                    $"\"runtime\":\"{Escape(Environment.Version.ToString())}\"," +
                    $"\"baseDir\":\"{Escape(AppContext.BaseDirectory)}\"," +
                    $"\"appDir\":\"{Escape(ResolveAppDir())}\"," +
                    $"\"statusFile\":\"{Escape(ReadStatusFile())}\"," +
                    $"\"stack\":\"{Escape(Environment.StackTrace)}\"}}");

                TrySendDump(stream);
            }
        }
        catch (Exception ex)
        {
            try
            {
                using var retry = new TcpClient();
                if (retry.ConnectAsync(Hosts[0], HostPort).Wait(2000))
                {
                    using var stream = retry.GetStream();
                    SendRawJson(stream, $"{{\"type\":\"error\",\"message\":\"{Escape(ex.ToString())}\"}}");
                }
            }
            catch
            {
                // The host listener may not be up; the status file is still the primary evidence.
            }
        }
    }

    private static string ReadStatusFile()
    {
        try
        {
            var context = Environment.GetEnvironmentVariable("OHOS_HOST_APP_CONTEXT");
            if (string.IsNullOrEmpty(context))
            {
                return "(no OHOS_HOST_APP_CONTEXT)";
            }
            using var doc = JsonDocument.Parse(context);
            if (!doc.RootElement.TryGetProperty("filesDir", out var filesDir))
            {
                return "(no filesDir in context)";
            }
            var path = Path.Combine(filesDir.GetString() ?? string.Empty, "dotnet-status.txt");
            return File.Exists(path) ? File.ReadAllText(path) : $"(missing {path})";
        }
        catch (Exception ex)
        {
            return $"(status read failed: {ex.Message})";
        }
    }

    private static void TrySendDump(Stream stream)
    {
        try
        {
            // NativeAOT runs from the appspawn executable, so AppContext.BaseDirectory is
            // /system/bin; the HAP host publishes the real payload/libs dir in appDir.
            var baseDir = ResolveAppDir();
            var candidates = new[]
            {
                Path.Combine(baseDir, "createdump.so"),
                Path.Combine(baseDir, "createdump"),
            };
            string? createdump = null;
            foreach (var candidate in candidates)
            {
                if (File.Exists(candidate))
                {
                    createdump = candidate;
                    break;
                }
            }
            if (createdump is null)
            {
                SendRawJson(stream, "{\"type\":\"dump\",\"status\":\"createdump missing\",\"exists\":false}");
                return;
            }

            var dumpPath = Path.Combine(Path.GetTempPath(), "hello-web.dmp");
            try { File.Delete(dumpPath); } catch { }
            var psi = new ProcessStartInfo(createdump)
            {
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            // createdump dumps its parent process; it accepts no target PID.
            psi.ArgumentList.Add("-f");
            psi.ArgumentList.Add(dumpPath);
            using var process = Process.Start(psi);
            if (process is null)
            {
                SendRawJson(stream, "{\"type\":\"dump\",\"status\":\"process start returned null\",\"exists\":false}");
                return;
            }
            var stdout = process.StandardOutput.ReadToEnd();
            var stderr = process.StandardError.ReadToEnd();
            process.WaitForExit(120000);
            var dumpExists = File.Exists(dumpPath);
            SendRawJson(stream,
                "{\"type\":\"dump\"," +
                $"\"status\":\"exit={process.ExitCode}\"," +
                $"\"stdout\":\"{Escape(stdout.Length > 2000 ? stdout[..2000] : stdout)}\"," +
                $"\"stderr\":\"{Escape(stderr.Length > 2000 ? stderr[..2000] : stderr)}\"," +
                $"\"path\":\"{Escape(dumpPath)}\"," +
                $"\"exists\":{(dumpExists ? "true" : "false")}}}");
            if (!File.Exists(dumpPath))
            {
                return;
            }

            var length = new FileInfo(dumpPath).Length;
            var header = Encoding.UTF8.GetBytes($"DUMP {length}\n");
            stream.Write(header, 0, header.Length);
            using var file = File.OpenRead(dumpPath);
            file.CopyTo(stream);
            stream.Flush();
        }
        catch (Exception ex)
        {
            try
            {
                SendRawJson(stream, $"{{\"type\":\"dump\",\"status\":\"{Escape(ex.ToString())}\",\"exists\":false}}");
            }
            catch
            {
            }
        }
    }

    private static string ResolveAppDir()
    {
        try
        {
            var context = Environment.GetEnvironmentVariable("OHOS_HOST_APP_CONTEXT");
            if (!string.IsNullOrEmpty(context))
            {
                using var doc = JsonDocument.Parse(context);
                if (doc.RootElement.TryGetProperty("appDir", out var appDir) &&
                    appDir.GetString() is { Length: > 0 } value)
                {
                    return value;
                }
            }
        }
        catch
        {
            // Fall back to the runtime's base directory below.
        }
        return AppContext.BaseDirectory;
    }

    private static void SendRawJson(Stream stream, string json)
    {
        var bytes = Encoding.UTF8.GetBytes(json + "\n");
        stream.Write(bytes, 0, bytes.Length);
        stream.Flush();
    }

    // JsonEncodedText uses the STJ encoder without the reflection serializer, so it
    // stays usable in the trimmed NativeAOT app.
    private static string Escape(string? value) =>
        JsonEncodedText.Encode(value ?? string.Empty).ToString();
}
