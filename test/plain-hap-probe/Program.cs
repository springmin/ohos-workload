// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

using System.Runtime.InteropServices;
using Microsoft.OpenHarmony.Hosting;

namespace PlainHapProbe;

public static class Program
{
    public static int Main(string[] args)
    {
        Hilog.Info("plain-hap-probe managed start");

        var worker = new Thread(() =>
        {
            for (int i = 0; i < 200 && OpenHarmonyBridge.Context is null; i++)
            {
                Thread.Sleep(100);
            }

            Hilog.Info($"plain-hap-probe context={OpenHarmonyBridge.Context is not null}");
            Thread.Sleep(TimeSpan.FromSeconds(60));
        });
        worker.IsBackground = false;
        worker.Start();
        return 0;
    }
}

public static class Hilog
{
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
