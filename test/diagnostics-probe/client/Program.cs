// Diagnostics revalidation client: external attach/dump and EventPipe probes.
using System.Diagnostics.Tracing;
using System.Text;
using Microsoft.Diagnostics.NETCore.Client;

if (args.Length == 0)
{
    Console.Error.WriteLine("usage: DiagTool published | env <pid> | dump <pid> <path> | eventpipe <pid> <out> [seconds]");
    return 2;
}

switch (args[0])
{
    case "published":
    {
        foreach (var pid in DiagnosticsClient.GetPublishedProcesses())
        {
            Console.WriteLine($"PUBLISHED pid={pid}");
        }
        return 0;
    }
    case "env":
    {
        var pid = int.Parse(args[1]);
        try
        {
            var env = new DiagnosticsClient(pid).GetProcessEnvironment();
            Console.WriteLine($"ENV pid={pid} count={env.Count}");
            foreach (var pair in env.OrderBy(p => p.Key, StringComparer.Ordinal))
            {
                if (pair.Key is "TMPDIR" or "DOTNET_ROOT" or "DOTNET_EnableDiagnostics" or "DOTNET_DbgEnableMiniDump")
                {
                    Console.WriteLine($"ENV {pair.Key}={pair.Value}");
                }
            }
            return 0;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"ENV_ERROR type={ex.GetType().Name} message={ex.Message}");
            return 1;
        }
    }
    case "dump":
    {
        var pid = int.Parse(args[1]);
        var path = args[2];
        try
        {
            new DiagnosticsClient(pid).WriteDump(DumpType.Full, path, logDumpGeneration: false);
            Console.WriteLine($"WRITE_DUMP_OK pid={pid} path={path}");
            return 0;
        }
        catch (Exception ex)
        {
            Console.WriteLine($"WRITE_DUMP_ERROR type={ex.GetType().Name} message={ex.Message}");
            return 1;
        }
    }
    case "eventpipe":
    {
        var pid = int.Parse(args[1]);
        var path = args[2];
        var seconds = args.Length > 3 ? int.Parse(args[3]) : 5;
        var client = new DiagnosticsClient(pid);
        var provider = new EventPipeProvider("DiagProbe", EventLevel.Informational, keywords: -1);
        var buffer = new byte[65536];
        using var output = new MemoryStream();
        try
        {
            using var session = client.StartEventPipeSession(new[] { provider }, requestRundown: false, circularBufferMB: 16);
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
            while (true)
            {
                int read;
                try
                {
                    read = session.EventStream.ReadAsync(buffer, cts.Token).AsTask().GetAwaiter().GetResult();
                }
                catch (OperationCanceledException)
                {
                    break;
                }
                if (read <= 0)
                {
                    break;
                }
                output.Write(buffer, 0, read);
                if (output.Length > 4 * 1024 * 1024)
                {
                    break;
                }
            }
            try { session.Stop(); } catch { }
        }
        catch (Exception ex)
        {
            Console.WriteLine($"EVENTPIPE_ERROR type={ex.GetType().Name} message={ex.Message}");
            return 1;
        }
        var bytes = output.ToArray();
        File.WriteAllBytes(path, bytes);
        var marker = "diag-event-";
        var markerUtf8 = Encoding.UTF8.GetString(bytes).Contains(marker, StringComparison.Ordinal);
        var utf16 = Encoding.Unicode.GetString(bytes);
        var markerUtf16 = utf16.Contains(marker, StringComparison.Ordinal);
        var providerUtf8 = Encoding.UTF8.GetString(bytes).Contains("DiagProbe", StringComparison.Ordinal);
        var providerUtf16 = utf16.Contains("DiagProbe", StringComparison.Ordinal);
        var header = bytes.Length >= 8 ? Encoding.ASCII.GetString(bytes, 0, Math.Min(8, bytes.Length)) : string.Empty;
        Console.WriteLine($"EVENTPIPE_OK pid={pid} bytes={bytes.Length} header='{header.Replace("\0", "\\0")}' marker_utf8={markerUtf8} marker_utf16={markerUtf16} provider_utf8={providerUtf8} provider_utf16={providerUtf16} path={path}");
        return bytes.Length > 0 ? 0 : 1;
    }
    default:
        Console.Error.WriteLine($"unknown command: {args[0]}");
        return 2;
}
