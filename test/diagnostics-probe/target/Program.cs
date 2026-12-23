// Diagnostics revalidation target: either emits EventPipe events while alive
// (serve mode) or triggers a controlled crash for crash-time minidump policy.
using System.Diagnostics.Tracing;
using System.Runtime.InteropServices;

var mode = args.Length > 0 ? args[0] : "help";
if (mode == "crash")
{
    var kind = args.Length > 1 ? args[1] : "failfast";
    Console.WriteLine($"DIAGTARGET pid={Environment.ProcessId} mode=crash kind={kind}");
    Console.Out.Flush();
    if (kind == "abort")
    {
        raise(6);
        return 0;
    }
    if (kind == "segv")
    {
        raise(11);
        return 0;
    }
    Environment.FailFast("diagtarget controlled failfast");
    return 0;
}

if (mode == "serve")
{
    var readyFile = args.Length > 1 ? args[1] : throw new ArgumentException("ready file required");
    var stopFile = args.Length > 2 ? args[2] : throw new ArgumentException("stop file required");
    using var source = new DiagEventSource();
    File.WriteAllText(readyFile, Environment.ProcessId.ToString());
    Console.WriteLine($"DIAGTARGET pid={Environment.ProcessId} mode=serve ready={readyFile}");
    Console.Out.Flush();
    for (var i = 0; i < 1200 && !File.Exists(stopFile); i++)
    {
        source.Tick(i, $"diag-event-{i}");
        Thread.Sleep(100);
    }
    return 0;
}

Console.Error.WriteLine("usage: DiagTarget crash [failfast|abort|segv] | serve <ready-file> <stop-file>");
return 2;

[DllImport("libc", EntryPoint = "raise")]
static extern int raise(int signal);

[EventSource(Name = "DiagProbe")]
sealed class DiagEventSource : EventSource
{
    [Event(1, Level = EventLevel.Informational)]
    public void Tick(int count, string marker)
    {
        if (IsEnabled())
        {
            WriteEvent(1, count, marker);
        }
    }
}
