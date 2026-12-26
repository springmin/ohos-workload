using System.Text;
using Microsoft.Maui;
using Microsoft.Maui.Controls;
using Microsoft.Maui.Devices;
using Microsoft.Maui.Dispatching;
using Microsoft.Maui.Graphics;
using Microsoft.Maui.Platform;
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
    private static int s_createWindowCalls;
    private static int s_pixelProbed;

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
            if (s_events.Count < 120)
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
        int call = Interlocked.Increment(ref s_createWindowCalls);
        if (call == 1)
        {
            return CreatePrimaryWindow();
        }
        return CreateSecondaryWindow(call);
    }

    private static Window CreatePrimaryWindow()
    {
        var entry = new Entry
        {
            Placeholder = "Probe Entry",
            AutomationId = "probe-entry",
            WidthRequest = 260,
            HeightRequest = 40,
            HorizontalOptions = LayoutOptions.Start,
            BackgroundColor = Colors.LightGray,
            TextColor = Colors.Black,
        };
        SemanticProperties.SetDescription(entry, "probe entry");
        entry.TextChanged += (_, e) => Report("entry-text", e.NewTextValue ?? "");
        entry.Completed += (_, _) => Report("entry-completed", "");

        var button = new Button
        {
            Text = "Probe Button",
            AutomationId = "probe-button",
            WidthRequest = 240,
            HeightRequest = 60,
            HorizontalOptions = LayoutOptions.Start,
            BackgroundColor = Colors.RoyalBlue,
            TextColor = Colors.White,
        };
        SemanticProperties.SetDescription(button, "probe button");
        button.Clicked += (_, _) => Report("button-clicked", "");

        var stack = new VerticalStackLayout
        {
            Padding = 16,
            Spacing = 8,
            Children =
            {
                new Label
                {
                    Text = "OpenHarmony x64 MAUI",
                    FontSize = 28,
                    TextColor = Colors.DarkSlateBlue,
                },
                new Label
                {
                    Text = "Graphics surface probe",
                    FontSize = 18,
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
                entry,
                button,
            },
        };
        var root = new Grid { Children = { stack } };
        var tap = new TapGestureRecognizer();
        tap.Tapped += (_, _) => Report("tapped", "");
        root.GestureRecognizers.Add(tap);
        var swipe = new SwipeGestureRecognizer { Direction = SwipeDirection.Left, Threshold = 20 };
        swipe.Swiped += (_, _) => Report("swiped", "Left");
        root.GestureRecognizers.Add(swipe);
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

    private static Window CreateSecondaryWindow(int call)
    {
        var page = new ContentPage
        {
            BackgroundColor = Colors.LightYellow,
            Content = new VerticalStackLayout
            {
                Padding = 16,
                Spacing = 8,
                Children =
                {
                    new Label { Text = "Secondary x64 window", FontSize = 24, TextColor = Colors.DarkBlue },
                    new Label { Text = $"subwindow call={call}", FontSize = 16, TextColor = Colors.DarkSlateGray },
                },
            },
        };
        var window = new Window(page) { Title = "x64 SubWindow Probe" };
        window.Created += (_, _) => Report("subwindow-window-created");
        window.Activated += (_, _) => Report("subwindow-window-activated");
        window.Destroying += (_, _) => Report("subwindow-window-destroying");
        Report("subwindow-window-built", call.ToString());
        return window;
    }

    private static void ReportA11ySnapshot()
    {
        try
        {
            var nodes = OpenHarmonyAccessibility.Nodes;
            string roles = string.Join("+", nodes.GroupBy(n => n.Role).OrderBy(g => g.Key)
                .Select(g => $"{g.Key}={g.Count()}"));
            var button = nodes.FirstOrDefault(n => n.Role == "button"
                && (n.Text ?? "").Contains("Probe Button", StringComparison.Ordinal));
            var entry = nodes.FirstOrDefault(n => n.Role == "textInput");
            string buttonCenter = button is null
                ? "none"
                : $"{button.Bounds.X + button.Bounds.Width / 2:F0},{button.Bounds.Y + button.Bounds.Height / 2:F0}";
            string entryCenter = entry is null
                ? "none"
                : $"{entry.Bounds.X + entry.Bounds.Width / 2:F0},{entry.Bounds.Y + entry.Bounds.Height / 2:F0}";
            string display = "unknown";
            try
            {
                var info = DeviceDisplay.Current.MainDisplayInfo;
                display = $"{info.Width:F0}x{info.Height:F0}@{info.Density:F2}";
            }
            catch
            {
            }
            bool announced = OpenHarmonyAccessibility.Announce("x64 probe accessibility");
            Report("a11y", $"nodes={nodes.Count};roles={roles};button={buttonCenter};entry={entryCenter};display={display};announce={(announced ? "True" : "False")}");
        }
        catch (Exception ex)
        {
            Report("a11y-error", ex.GetType().Name + ":" + ex.Message.Replace(' ', '_'));
        }
        if (Interlocked.Exchange(ref s_pixelProbed, 1) == 0)
        {
            Report("pixels", PixelProbe.Run());
        }
    }

    private static void OpenSecondaryWindow()
    {
        try
        {
            var app = Application.Current;
            if (app is null)
            {
                Report("subwindow-error", "no-app");
                return;
            }
            Report("subwindow-open", "requested");
            app.OpenWindow(new Window(new ContentPage { Content = new Label { Text = "requested" } }));
            Report("subwindow-open", "returned");
        }
        catch (Exception ex)
        {
            Report("subwindow-error", ex.GetType().Name + ":" + ex.Message.Replace(' ', '_'));
        }
    }

    protected override void OnStart()
    {
        base.OnStart();
        Report("app-started");
        if (Interlocked.Exchange(ref s_started, 1) == 0)
        {
            IDispatcher dispatcher = Dispatcher;
            _ = Task.Run(async () =>
            {
                await Task.Delay(15000);
                Report("settled");
                await Task.Delay(5000);
                dispatcher.Dispatch(ReportA11ySnapshot);
                await Task.Delay(300000);
                dispatcher.Dispatch(OpenSecondaryWindow);
            });
        }
    }
}
