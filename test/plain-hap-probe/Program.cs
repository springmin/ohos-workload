// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

using System.Runtime.InteropServices;

namespace PlainHapProbe;

public static class Program
{
    public static int Main(string[] args)
    {
        // The host line is the assertion: a plain HAP with no OpenHarmonyUIPage
        // or ets shell must still reach the managed entry point.
        Hilog.Info("plain-hap-probe managed start");

        var worker = new Thread(() =>
        {
            Thread.Sleep(TimeSpan.FromSeconds(2));
            Hilog.Info("plain-hap-probe alive");
            Thread.Sleep(TimeSpan.FromSeconds(60));
        });
        worker.IsBackground = false;
        worker.Start();
        return 0;
    }
}

public static class Hilog
{
    // OH_LOG_PrintMsg is the non-variadic hilog entry point; the varargs
    // OH_LOG_Print P/Invoke produced no lines in the HAP probes.
    [DllImport("libhilog_ndk.z.so", EntryPoint = "OH_LOG_PrintMsg")]
    private static extern int OH_LOG_PrintMsg(int type, int level, uint domain, string tag, string message);

    public static void Info(string message)
    {
        try
        {
            _ = OH_LOG_PrintMsg(0, 4, 0x0000, "plain-hap-probe", message);
        }
        catch
        {
            // The device test asserts the host line; hilog is best-effort.
        }
    }
}
