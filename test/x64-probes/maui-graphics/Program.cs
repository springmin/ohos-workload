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
            var seenSubSurfaces = new System.Collections.Concurrent.ConcurrentDictionary<string, byte>();
            OpenHarmonyBridge.WindowSurfaceChanged += (id, info) =>
            {
                if (id != "main" && seenSubSurfaces.TryAdd($"{id}:{info.State}", 0))
                {
                    App.Report("subsurface", $"{id}:state={info.State}:{info.Width}x{info.Height}");
                }
            };
            OpenHarmonySubWindow.Changed += (_, e) =>
            {
                string text = e.Text is null ? "" : ":text=" + e.Text.Replace(' ', '_');
                App.Report("subwindow",
                    $"{e.Kind}:surface={e.SurfaceId}:id={e.WindowId}:bounds={e.Bounds.Width:F0}x{e.Bounds.Height:F0}:code={e.Code}{text}");
            };
            OpenHarmonyBridge.Touch += args =>
            {
                if (args.Action == OpenHarmonyTouchAction.Down || args.Action == OpenHarmonyTouchAction.Up)
                {
                    App.Report(args.Action == OpenHarmonyTouchAction.Down ? "touch-down" : "touch-up",
                        $"{args.X:F0}/{args.Y:F0}");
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
