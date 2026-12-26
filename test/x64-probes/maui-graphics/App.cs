using System.Text;
using Microsoft.Maui;
using Microsoft.Maui.Controls;
using Microsoft.Maui.Graphics;
using Microsoft.OpenHarmony.Hosting;

namespace X64MauiProbe;

public sealed class ProbeDrawable : IDrawable
{
    private static int s_draws;

    public void Draw(ICanvas canvas, RectF dirtyRect)
    {
        int count = Interlocked.Increment(ref s_draws);
        canvas.FillColor = Color.FromArgb("#FF6B35");
        canvas.FillRectangle(8, 8, Math.Max(16, dirtyRect.Width - 16), Math.Max(16, dirtyRect.Height - 16));
        canvas.FontColor = Colors.White;
        canvas.FontSize = 20;
        canvas.DrawString("x64 MAUI graphics draw", 16, 16, Math.Max(16, dirtyRect.Width - 32), Math.Max(16, dirtyRect.Height - 32),
            HorizontalAlignment.Center, VerticalAlignment.Center);
        if (count == 1)
        {
            App.Report("drawn", $"rect={dirtyRect.Width}x{dirtyRect.Height}");
        }
    }

    public static int Draws => Volatile.Read(ref s_draws);
}

public sealed class App : Application
{
    private static readonly object s_sync = new();
    private static readonly List<string> s_events = new();
    private static string s_state = "init";
    private static string s_extra = "";
    private static int s_started;

    private static void WriteResult()
    {
        string text;
        lock (s_sync)
        {
            string summaryState = ProbeDrawable.Draws > 0 ? "drawn" : s_state;
            text = $"X64_HAP_MAUI_RESULT state={summaryState} draws={ProbeDrawable.Draws} events={string.Join(",", s_events)} last_extra={s_extra} framework={System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription} pid={Environment.ProcessId}\n";
        }
        var candidates = new List<string>();
        try
        {
            candidates.Add(Path.Combine(Path.GetTempPath(), "x64hap-maui-result.txt"));
        }
        catch
        {
        }
        try
        {
            string? profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!string.IsNullOrEmpty(profile))
            {
                candidates.Add(Path.Combine(profile, "x64hap-maui-result.txt"));
            }
        }
        catch
        {
        }
        candidates.Add("/data/local/tmp/x64hap-maui-result.txt");
        foreach (string path in candidates)
        {
            try
            {
                string? dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllText(path, text);
            }
            catch
            {
            }
        }
    }

    public static void Report(string state, string extra = "")
    {
        lock (s_sync)
        {
            if (s_state != "drawn" || state == "lifecycle")
            {
                s_state = state;
            }
            s_extra = extra;
            if (s_events.Count < 40)
            {
                s_events.Add(string.IsNullOrEmpty(extra) ? state : state + ":" + extra);
            }
        }
        try
        {
            OpenHarmonyBridge.WriteStatus($"[x64-maui] {state} {extra}");
        }
        catch
        {
        }
        WriteResult();
    }

    protected override Window CreateWindow(IActivationState? activationState)
    {
        var button = new Button { Text = "Probe Button" };
        button.Clicked += (_, _) => Report("button-clicked", "");
        var stack = new VerticalStackLayout
        {
            Padding = 24,
            Spacing = 12,
            Children =
            {
                new Label
                {
                    Text = "OpenHarmony x64 MAUI",
                    FontSize = 32,
                    TextColor = Colors.DarkSlateBlue,
                },
                new Label
                {
                    Text = "Graphics surface probe",
                    FontSize = 20,
                    TextColor = Colors.DarkGreen,
                },
                new GraphicsView
                {
                    Drawable = new ProbeDrawable(),
                    HeightRequest = 140,
                    WidthRequest = 420,
                    HorizontalOptions = LayoutOptions.Start,
                },
                new BoxView
                {
                    Color = Colors.OrangeRed,
                    HeightRequest = 80,
                    WidthRequest = 300,
                    HorizontalOptions = LayoutOptions.Start,
                },
                button,
            },
        };
        var root = new Grid { Children = { stack } };
        var tap = new TapGestureRecognizer();
        tap.Tapped += (_, _) => Report("tapped", "");
        root.GestureRecognizers.Add(tap);
        var page = new ContentPage
        {
            BackgroundColor = Colors.White,
            Content = root,
        };
        var window = new Window(page) { Title = "x64 MAUI Probe" };
        window.Created += (_, _) => Report("window-created");
        window.Activated += (_, _) => Report("window-activated");
        Report("window-built");
        return window;
    }

    protected override void OnStart()
    {
        base.OnStart();
        Report("app-started");
        if (Interlocked.Exchange(ref s_started, 1) == 0)
        {
            _ = Task.Run(async () =>
            {
                await Task.Delay(15000);
                Report("settled");
            });
        }
    }
}
