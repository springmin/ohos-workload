using Microsoft.Extensions.DependencyInjection;
using Microsoft.Maui;
using Microsoft.Maui.Controls;
using Microsoft.Maui.Controls.Hosting;
using Microsoft.Maui.Hosting;
using Microsoft.Maui.Platform;
using Microsoft.OpenHarmony.Hosting;

namespace X64MauiProbe;

public static class Program
{
    private static int s_frame;
    private static int s_surface;

    public static int Main(string[] args)
    {
        try
        {
            var builder = MauiApp.CreateBuilder();
            builder.UseOpenHarmony();
            builder.UseMauiApp<App>();
            var mauiApp = builder.Build();
            var host = mauiApp.Services.GetRequiredService<OpenHarmonyMauiAppHost>();

            OpenHarmonyBridge.Frame += _ =>
            {
                if (Interlocked.Exchange(ref s_frame, 1) == 0)
                {
                    App.Report("frame", "first");
                }
            };
            OpenHarmonyBridge.SurfaceChanged += info =>
            {
                if (Interlocked.Exchange(ref s_surface, 1) == 0)
                {
                    App.Report("surface", $"state={info.State}");
                }
            };
            OpenHarmonyBridge.LifecycleChanged += e =>
            {
                App.Report("lifecycle", e.ToString());
            };

            App.Report("run", "starting-host");
            host.Run(mauiApp.Services.GetRequiredService<IApplication>());
            using var finished = new ManualResetEventSlim(false);
            OpenHarmonyBridge.LifecycleChanged += e =>
            {
                if (e == OpenHarmonyLifecycleEvent.Destroy)
                {
                    finished.Set();
                }
            };
            if (OpenHarmonyBridge.Context is not null)
            {
                finished.Wait(TimeSpan.FromMinutes(10));
            }
            else
            {
                Thread.Sleep(60000);
            }
            return 0;
        }
        catch (Exception ex)
        {
            OpenHarmonyBridge.WriteStatus("[x64-maui] exception: " + ex);
            App.Report("exception", ex.GetType().Name);
            return 1;
        }
    }
}
