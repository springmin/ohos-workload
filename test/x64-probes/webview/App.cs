using System.Text;
using Microsoft.Maui;
using Microsoft.Maui.Controls;
using Microsoft.Maui.Dispatching;
using Microsoft.Maui.Graphics;
using Microsoft.Maui.Platform;
using Microsoft.OpenHarmony.Hosting;

namespace X64WebViewProbe;

public sealed class App : Application
{
    private const string OfflineHtml =
        "<html><head><title>V7-HTML-OK</title></head><body>" +
        "<h1 id=\"h\">V7_offline_HtmlWebViewSource</h1>" +
        "<p id=\"p\">local-inline-document</p></body></html>";
    private const string OnlineUrl = "https://example.com/";

    private static readonly object s_sync = new();
    private static readonly List<string> s_events = new();
    private static string s_phase = "starting";
    private static string s_offline = "pending";
    private static string s_https = "pending";
    private static string s_lastExtra = "";
    private static bool s_done;
    private static int s_started;
    private static int s_offlineStarted;
    private static int s_offlineReady;
    private static int s_offlineHandled;
    private static int s_httpsHandled;
    private static int s_httpsStarted;
    private static int s_httpsWatchdog;
    private static WebView? s_web;
    private static Label? s_status;

    private static string Clean(string? value, int maxLength = 0)
    {
        if (string.IsNullOrEmpty(value)) return "null";
        var sb = new StringBuilder(value.Length);
        foreach (char ch in value)
        {
            if (ch == '\r' || ch == '\n' || ch == '\t' || ch == ' ')
                sb.Append('_');
            else if (ch == ',')
                sb.Append(';');
            else if (ch == '"')
                sb.Append('\'');
            else if (!char.IsControl(ch))
                sb.Append(ch);
        }
        string result = sb.ToString();
        if (maxLength > 0 && result.Length > maxLength)
            result = result[..maxLength];
        return result;
    }

    private static string Snapshot()
    {
        lock (s_sync)
        {
            string framework = System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription;
            return $"X64_HAP_WEBVIEW_RESULT phase={s_phase} offline={s_offline} https={s_https} done={(s_done ? "True" : "False")} " +
                   $"events={string.Join(",", s_events)} last_extra={s_lastExtra} url={OnlineUrl} framework={framework} pid={Environment.ProcessId}\n";
        }
    }

    private static void WriteResult(bool htmlSnapshot)
    {
        string text = Snapshot();
        var candidates = new List<string>();
        try
        {
            candidates.Add(Path.Combine(Path.GetTempPath(), htmlSnapshot ? "x64hap-webview-html-result.txt" : "x64hap-webview-result.txt"));
            if (!htmlSnapshot)
            {
                candidates.Add(Path.Combine(Path.GetTempPath(), "x64hap-webview-result.txt"));
            }
        }
        catch
        {
        }
        try
        {
            string? profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!string.IsNullOrEmpty(profile))
            {
                candidates.Add(Path.Combine(profile, htmlSnapshot ? "x64hap-webview-html-result.txt" : "x64hap-webview-result.txt"));
            }
        }
        catch
        {
        }
        candidates.Add("/data/local/tmp/" + (htmlSnapshot ? "x64hap-webview-html-result.txt" : "x64hap-webview-result.txt"));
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
        bool writeHtmlSnapshot = false;
        lock (s_sync)
        {
            if (state == "html-ok")
            {
                s_offline = "ok";
                s_phase = "offline-hold";
                s_lastExtra = "offline=ok";
                writeHtmlSnapshot = true;
            }
            else if (state == "html-fail")
            {
                s_offline = "fail";
                s_phase = "offline-hold";
                s_lastExtra = "offline=fail";
                writeHtmlSnapshot = true;
            }
            else if (state == "https-ok")
            {
                s_https = "ok";
                s_phase = "done";
                s_done = true;
                s_lastExtra = $"offline={s_offline};https=ok";
            }
            else if (state == "https-fail")
            {
                s_https = "fail";
                s_phase = "done";
                s_done = true;
                s_lastExtra = $"offline={s_offline};https=fail";
            }
            else if (string.IsNullOrEmpty(s_lastExtra) || state == "https-start")
            {
                s_lastExtra = string.IsNullOrEmpty(extra) ? state : extra;
            }
            if (s_events.Count < 160)
            {
                s_events.Add(string.IsNullOrEmpty(extra) ? state : state + ":" + extra);
            }
        }
        try
        {
            OpenHarmonyBridge.WriteStatus($"[x64-webview] {state} {extra}");
        }
        catch
        {
        }
        WriteResult(false);
        if (writeHtmlSnapshot)
        {
            WriteResult(true);
        }
    }

    private static void SetStatus(string text)
    {
        try
        {
            if (s_status is not null) s_status.Text = text;
        }
        catch
        {
        }
    }

    private static async Task<string> EvalAsync(WebView web, string script)
    {
        try
        {
            string? result = await web.EvaluateJavaScriptAsync(script);
            return Clean(result);
        }
        catch (Exception ex)
        {
            return "error:" + Clean(ex.GetType().Name + ":" + ex.Message);
        }
    }

    private static async void OnNavigated(WebView web, WebNavigatedEventArgs e)
    {
        string phase = "offline";
        string url = e.Url ?? "";
        if (url.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            phase = "https";
        }
        Report("navigated", $"phase={phase};url={Clean(url, 120)};result={e.Result}");
        if (phase == "offline")
        {
            if (Interlocked.Exchange(ref s_offlineHandled, 1) != 0) return;
            string title = await EvalAsync(web, "document.title || 'no-title'");
            string heading = await EvalAsync(web, "(function(){var h=document.getElementById('h');return h?h.textContent:'no-h';})()");
            string href = await EvalAsync(web, "location.href || 'no-href'");
            if (href.Length > 120) href = href[..120];
            Report("html-read", $"title={title};text={heading};href={href}");
            bool ok = title.Contains("V7-HTML-OK", StringComparison.Ordinal)
                && heading.Contains("V7_offline_HtmlWebViewSource", StringComparison.Ordinal)
                && e.Result == WebNavigationResult.Success;
            if (ok)
            {
                SetStatus("offline HtmlWebViewSource: ok");
                Report("html-ok", "offline=ok");
                Interlocked.Exchange(ref s_offlineReady, 1);
            }
            else
            {
                SetStatus("offline HtmlWebViewSource: fail");
                Report("html-fail", $"offline=fail;result={e.Result}");
                Interlocked.Exchange(ref s_offlineReady, 1);
            }
            return;
        }

        if (Interlocked.Exchange(ref s_httpsHandled, 1) != 0) return;
        string hTitle = await EvalAsync(web, "document.title || 'no-title'");
        string hHref = await EvalAsync(web, "location.href || 'no-href'");
        string hText = await EvalAsync(web, "(function(){var b=document.body;return b?(b.innerText||b.textContent||''):'';})()");
        if (hText.Length > 160) hText = hText[..160];
        Report("https-read", $"title={hTitle};href={hHref};text={hText}");
        bool hOk = e.Result == WebNavigationResult.Success
            && hTitle.Contains("Example_Domain", StringComparison.OrdinalIgnoreCase)
            && hHref.Contains("example.com", StringComparison.OrdinalIgnoreCase);
        if (hOk)
        {
            SetStatus("https WebView: ok");
            Report("https-ok", "https=ok");
            Report("final", "offline=ok;https=ok");
        }
        else
        {
            SetStatus("https WebView: fail");
            Report("https-fail", $"https=fail;result={e.Result}");
            Report("final", $"offline={s_offline};https=fail");
        }
    }

    protected override Window CreateWindow(IActivationState? activationState)
    {
        var status = new Label
        {
            Text = "WebView probe: starting",
            FontSize = 18,
            TextColor = Colors.DarkSlateBlue,
            HorizontalOptions = LayoutOptions.Start,
        };
        s_status = status;
        var web = new WebView
        {
            HeightRequest = 420,
            HorizontalOptions = LayoutOptions.Fill,
            VerticalOptions = LayoutOptions.Fill,
        };
        s_web = web;
        web.Navigating += (_, e) => Report("navigating", Clean(e.Url, 140));
        web.Navigated += (_, e) => OnNavigated(web, e);
        var page = new ContentPage
        {
            BackgroundColor = Colors.White,
            Content = new VerticalStackLayout
            {
                Padding = 16,
                Spacing = 8,
                Children = { status, web },
            },
        };
        var window = new Window(page) { Title = "x64 WebView Probe" };
        window.Created += (_, _) => Report("window-created");
        window.Activated += (_, _) => Report("window-activated");
        Report("window-built", "offline-source");
        return window;
    }

    protected override void OnStart()
    {
        base.OnStart();
        Report("app-started");
        if (Interlocked.Exchange(ref s_started, 1) != 0) return;
        IDispatcher dispatcher = Dispatcher;
        _ = Task.Run(async () =>
        {
            await Task.Delay(1000);
            dispatcher.Dispatch(() =>
            {
                if (Interlocked.Exchange(ref s_offlineStarted, 1) != 0 || s_web is null) return;
                Report("offline-start", "source=HtmlWebViewSource");
                s_web.Source = new HtmlWebViewSource { Html = OfflineHtml };
            });
        });
        _ = Task.Run(async () =>
        {
            while (Volatile.Read(ref s_offlineReady) == 0)
            {
                await Task.Delay(200);
            }
            await Task.Delay(20000);
            dispatcher.Dispatch(() =>
            {
                if (Interlocked.Exchange(ref s_httpsStarted, 1) != 0 || s_web is null) return;
                Report("https-start", $"url={OnlineUrl}");
                SetStatus("loading https WebView...");
                s_web.Source = new UrlWebViewSource { Url = OnlineUrl };
            });
            _ = Task.Run(async () =>
            {
                if (Interlocked.Exchange(ref s_httpsWatchdog, 1) != 0) return;
                await Task.Delay(45000);
                if (!Volatile.Read(ref s_done))
                {
                    dispatcher.Dispatch(() =>
                    {
                        if (!Volatile.Read(ref s_done))
                        {
                            SetStatus("https WebView: timeout");
                            Report("https-fail", "https=timeout");
                            Report("final", $"offline={s_offline};https=fail");
                        }
                    });
                }
            });
        });
    }
}
