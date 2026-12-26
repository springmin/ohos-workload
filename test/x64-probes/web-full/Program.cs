using System.Globalization;
using System.Net;
using System.Net.Http;
using System.Net.Http.Json;
using System.Net.Quic;
using System.Net.Security;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Security.Claims;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Text.Json;
using HelloWeb.Hubs;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.AspNetCore.DataProtection;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.AspNetCore.Server.Kestrel.Https;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace HelloWeb;

public static class Program
{
    private const string HttpBase = "http://127.0.0.1:5080";
    private const string H2CBase = "http://127.0.0.1:5081";
    private const string HttpsBase = "https://127.0.0.1:5443";

    public static int Main(string[] args)
    {
        SynchronizationContext.SetSynchronizationContext(null);
        try
        {
            return Run(args).GetAwaiter().GetResult();
        }
        catch (Exception ex)
        {
            WriteResult("X64_HAP_WEB_FULL_RESULT fail error=" + OneLine(ex.ToString()));
            return 1;
        }
    }

    private static async Task<int> Run(string[] args)
    {
        string homeRoot = Environment.GetEnvironmentVariable("HOME") ?? "";
        if (string.IsNullOrEmpty(homeRoot)) homeRoot = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        if (string.IsNullOrEmpty(homeRoot)) homeRoot = Path.GetTempPath();
        string dpDir = Path.Combine(homeRoot, "dp-keys");
        Directory.CreateDirectory(dpDir);
        string dpTokenPath = Path.Combine(homeRoot, "dp-token.txt");
        Console.WriteLine($"[webfull] dpDir={dpDir}");
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            Args = args,
            ContentRootPath = AppContext.BaseDirectory,
            WebRootPath = "wwwroot",
        });
        builder.Logging.ClearProviders();
        bool quic = IsQuicSupported();
        builder.WebHost.ConfigureKestrel(options =>
        {
            options.Listen(IPAddress.Loopback, 5080, listen => listen.Protocols = HttpProtocols.Http1);
            options.Listen(IPAddress.Loopback, 5081, listen => listen.Protocols = HttpProtocols.Http2);
            options.Listen(IPAddress.Loopback, 5443, listen =>
            {
                listen.Protocols = quic ? HttpProtocols.Http1AndHttp2AndHttp3 : HttpProtocols.Http1AndHttp2;
                listen.UseHttps(CreateSelfSignedCertificate());
            });
        });
        builder.Services.AddControllersWithViews();
        builder.Services.AddRazorPages();
        builder.Services.AddSignalR();
        builder.Services.AddServerSideBlazor();
        builder.Services.AddDataProtection()
            .PersistKeysToFileSystem(new DirectoryInfo(dpDir))
            .SetApplicationName("x64hap-webfull");
        builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
            .AddCookie(options =>
            {
                options.Cookie.Name = "x64hap-webfull-auth";
                options.Cookie.SecurePolicy = CookieSecurePolicy.None;
                options.SlidingExpiration = false;
                options.Events.OnRedirectToLogin = context =>
                {
                    context.Response.StatusCode = StatusCodes.Status401Unauthorized;
                    return Task.CompletedTask;
                };
            });
        builder.Services.AddAuthorization();

        var app = builder.Build();
        app.UseWebSockets();
        app.UseAuthentication();
        app.UseAuthorization();
        app.MapStaticAssets();
        app.MapControllers();
        app.MapRazorPages();
        app.MapHub<EchoHub>("/hub");
        app.MapBlazorHub("/blazor");
        app.MapBlazorHub("/blazor-legacy");
        app.MapGet("/blazor/render", async (IServiceProvider services) =>
        {
            await using var renderer = new HtmlRenderer(services, services.GetRequiredService<ILoggerFactory>());
            var html = await renderer.Dispatcher.InvokeAsync(async () =>
            {
                var output = await renderer.RenderComponentAsync<HelloWeb.Components.StaticGreeting>(
                    ParameterView.FromDictionary(new Dictionary<string, object?> { ["Name"] = "OpenHarmony" }));
                return output.ToHtmlString();
            });
            return Results.Content(html, "text/html");
        });
        app.MapGet("/login", async (HttpContext context) =>
        {
            var identity = new ClaimsIdentity(new[] { new Claim(ClaimTypes.Name, "x64-user") },
                CookieAuthenticationDefaults.AuthenticationScheme);
            await context.SignInAsync(CookieAuthenticationDefaults.AuthenticationScheme, new ClaimsPrincipal(identity));
            return Results.Text("login-ok");
        });
        app.MapGet("/logout", async (HttpContext context) =>
        {
            await context.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
            return Results.Text("logout-ok");
        });
        app.MapGet("/secure", (HttpContext context) =>
            context.User.Identity?.IsAuthenticated == true ? Results.Text("secure-ok") : Results.Unauthorized())
            .RequireAuthorization();
        app.MapGet("/dp/protect", (IDataProtectionProvider provider, string value) =>
            Results.Text(provider.CreateProtector("x64hap-webfull.dp").Protect(value)));
        app.MapGet("/dp/unprotect", (IDataProtectionProvider provider, string token) =>
        {
            try { return Results.Text(provider.CreateProtector("x64hap-webfull.dp").Unprotect(token)); }
            catch (CryptographicException) { return Results.Text("unprotect-failed", statusCode: 400); }
        });
        app.Map("/ws", async context =>
        {
            if (!context.WebSockets.IsWebSocketRequest) { context.Response.StatusCode = 400; return; }
            using var socket = await context.WebSockets.AcceptWebSocketAsync();
            var buffer = new byte[1024];
            var received = await socket.ReceiveAsync(buffer, context.RequestAborted);
            if (received.MessageType == WebSocketMessageType.Text)
            {
                await socket.SendAsync(buffer.AsMemory(0, received.Count), WebSocketMessageType.Text, true, context.RequestAborted);
            }
            await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "done", context.RequestAborted);
        });
        app.MapGet("/", () => "Hello Web!");
        app.MapGet("/health", () => "ok");
        app.MapGet("/sha1", () => Convert.ToHexString(SHA1.HashData(Encoding.ASCII.GetBytes("ping"))));
        app.MapGet("/diagnostics", () =>
        {
            string json = $"{{\"rid\":\"{RuntimeInformation.RuntimeIdentifier}\",\"framework\":\"{RuntimeInformation.FrameworkDescription}\",\"quic\":{(quic ? "true" : "false")},\"http3\":{(quic ? "true" : "false")}}}";
            return Results.Text(json, "application/json");
        });

        await app.StartAsync();
        var results = new List<(string name, bool ok, string detail)>();
        async Task Check(string name, Func<Task<string>> test)
        {
            try
            {
                string detail = await test();
                bool passed = detail == "ok" || detail.StartsWith("ok(", StringComparison.Ordinal);
                results.Add((name, passed, passed ? detail : "fail:" + detail));
            }
            catch (Exception ex)
            {
                results.Add((name, false, ex.GetType().Name + ":" + OneLine(ex.Message)));
            }
        }

        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        await Check("health", async () => (await http.GetStringAsync(HttpBase + "/health")) == "ok" ? "ok" : "unexpected");
        await Check("root", async () => (await http.GetStringAsync(HttpBase + "/")) == "Hello Web!" ? "ok" : "unexpected");
        await Check("mvc-api", async () => (await http.GetStringAsync(HttpBase + "/api/ping")) == "pong" ? "ok" : "unexpected");
        await Check("sha1", async () => (await http.GetStringAsync(HttpBase + "/sha1")) == Convert.ToHexString(SHA1.HashData(Encoding.ASCII.GetBytes("ping"))) ? "ok" : "unexpected");
        await Check("razor-view", async () =>
        {
            string html = await http.GetStringAsync(HttpBase + "/razor");
            return html.Contains("Razor on OpenHarmony", StringComparison.Ordinal) ? "ok" : "missing marker";
        });
        await Check("razor-page", async () =>
        {
            string html = await http.GetStringAsync(HttpBase + "/razorpage");
            return html.Contains("Razor Page OK", StringComparison.Ordinal) ? "ok" : "missing marker";
        });
        await Check("static-web-assets", async () =>
        {
            using var response = await http.GetAsync(HttpBase + "/_framework/blazor.web.js");
            string body = await response.Content.ReadAsStringAsync();
            return response.IsSuccessStatusCode && body.Length > 1000 ? $"ok(len={body.Length})" : $"fail(status={(int)response.StatusCode} len={body.Length})";
        });
        await Check("blazor-render", async () =>
        {
            string html = await http.GetStringAsync(HttpBase + "/blazor/render");
            return html.Contains("Hello, OpenHarmony from Blazor Server on OpenHarmony!", StringComparison.Ordinal) ? "ok" : "missing marker";
        });
        await Check("blazor-negotiate", async () =>
        {
            using var resp = await http.PostAsync(HttpBase + "/blazor/negotiate?negotiateVersion=1", new StringContent(string.Empty));
            string json = await resp.Content.ReadAsStringAsync();
            if (!resp.IsSuccessStatusCode) return $"status={(int)resp.StatusCode}";
            return json.Contains("connectionToken", StringComparison.Ordinal) || json.Contains("connectionId", StringComparison.Ordinal) ? "ok" : "unexpected";
        });
        await Check("signalr-negotiate", async () =>
        {
            using var negotiateResp = await http.PostAsync(HttpBase + "/hub/negotiate?negotiateVersion=1", new StringContent(string.Empty));
            string json = await negotiateResp.Content.ReadAsStringAsync();
            if (!negotiateResp.IsSuccessStatusCode) throw new InvalidOperationException("negotiate status=" + (int)negotiateResp.StatusCode);
            using var doc = JsonDocument.Parse(json);
            string? token = doc.RootElement.TryGetProperty("connectionToken", out var t) ? t.GetString()
                : doc.RootElement.TryGetProperty("connectionId", out var c) ? c.GetString() : null;
            if (string.IsNullOrEmpty(token)) return "no-token";
            using var ws = new ClientWebSocket();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            await ws.ConnectAsync(new Uri($"ws://127.0.0.1:5080/hub?id={Uri.EscapeDataString(token)}"), cts.Token);
            await SendWs(ws, Encoding.UTF8.GetBytes("{\"protocol\":\"json\",\"version\":1}\u001e"), cts.Token);
            await ReceiveWs(ws, cts.Token);
            await SendWs(ws, Encoding.UTF8.GetBytes("{\"type\":1,\"invocationId\":\"1\",\"target\":\"Echo\",\"arguments\":[\"signalr-ok\"]}\u001e"), cts.Token);
            string text = await ReceiveWs(ws, cts.Token);
            for (int i = 0; i < 5 && !text.Contains("\"result\":\"signalr-ok\"", StringComparison.Ordinal); i++)
            {
                text += await ReceiveWs(ws, cts.Token);
            }
            return text.Contains("\"result\":\"signalr-ok\"", StringComparison.Ordinal) ? "ok" : "unexpected:" + OneLine(text);
        });
        await Check("websocket-ws", async () =>
        {
            using var ws = new ClientWebSocket();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
            await ws.ConnectAsync(new Uri("ws://127.0.0.1:5080/ws"), cts.Token);
            await SendWs(ws, Encoding.UTF8.GetBytes("ws-ok"), cts.Token);
            string text = await ReceiveWs(ws, cts.Token);
            return text == "ws-ok" ? "ok" : "unexpected:" + text;
        });
        await Check("cookie-auth", async () =>
        {
            var cookies = new CookieContainer();
            using var handler = new HttpClientHandler { CookieContainer = cookies, UseCookies = true };
            using var client = new HttpClient(handler) { BaseAddress = new Uri(HttpBase), Timeout = TimeSpan.FromSeconds(30) };
            var r1 = await client.GetAsync("/secure");
            if ((int)r1.StatusCode != 401) return "initial:" + (int)r1.StatusCode;
            string login = await client.GetStringAsync("/login");
            if (login != "login-ok") return "login:" + login;
            string secure = await client.GetStringAsync("/secure");
            if (secure != "secure-ok") return "secure:" + secure;
            string logout = await client.GetStringAsync("/logout");
            if (logout != "logout-ok") return "logout:" + logout;
            var r2 = await client.GetAsync("/secure");
            return (int)r2.StatusCode == 401 ? "ok" : "post-logout:" + (int)r2.StatusCode;
        });
        await Check("dataprotection", async () =>
        {
            string token = await http.GetStringAsync(HttpBase + "/dp/protect?value=dp-ok");
            if (string.IsNullOrEmpty(token) || token == "dp-ok") return "protect-failed";
            string value = await http.GetStringAsync(HttpBase + "/dp/unprotect?token=" + Uri.EscapeDataString(token));
            return value == "dp-ok" ? "ok" : "unexpected:" + value;
        });
        await Check("dp-persist", async () =>
        {
            var provider = app.Services.GetRequiredService<IDataProtectionProvider>().CreateProtector("x64hap-webfull.persist");
            if (!File.Exists(dpTokenPath))
            {
                string created = provider.Protect("dp-restart-ok");
                File.WriteAllText(dpTokenPath, created);
                return "ok(new)";
            }
            string saved = File.ReadAllText(dpTokenPath).Trim();
            string value = provider.Unprotect(saved);
            return value == "dp-restart-ok" ? "ok(reused)" : "fail(mismatch:" + value + ")";
        });
        await Check("h2c", async () =>
        {
            using var h2 = new HttpClient { Timeout = TimeSpan.FromSeconds(30), DefaultRequestVersion = HttpVersion.Version20, DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact };
            using var response = await h2.GetAsync(H2CBase + "/health");
            string body = await response.Content.ReadAsStringAsync();
            return response.Version.Major == 2 && body == "ok" ? "ok(http/2)" : $"fail(version={response.Version} body={body})";
        });
        await Check("https-h1", async () =>
        {
            using var handler = new HttpClientHandler { ServerCertificateCustomValidationCallback = (_, _, _, _) => true };
            using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(30), DefaultRequestVersion = HttpVersion.Version11, DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact };
            using var response = await client.GetAsync(HttpsBase + "/health");
            string body = await response.Content.ReadAsStringAsync();
            return response.Version.Major == 1 && body == "ok" ? "ok(tls)" : $"fail(version={response.Version} body={body})";
        });
        await Check("https-h2", async () =>
        {
            using var handler = new HttpClientHandler { ServerCertificateCustomValidationCallback = (_, _, _, _) => true };
            using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(30), DefaultRequestVersion = HttpVersion.Version20, DefaultVersionPolicy = HttpVersionPolicy.RequestVersionExact };
            using var response = await client.GetAsync(HttpsBase + "/health");
            string body = await response.Content.ReadAsStringAsync();
            return response.Version.Major == 2 && body == "ok" ? "ok(tls-http/2)" : $"fail(version={response.Version} body={body})";
        });
        await Check("http-proxy", async () =>
        {
            var proxyListener = new TcpListener(IPAddress.Loopback, 0);
            proxyListener.Start();
            int proxyPort = ((IPEndPoint)proxyListener.LocalEndpoint).Port;
            int hits = 0;
            bool sawAbsoluteForm = false;
            string firstLine = "";
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            var proxyTask = Task.Run(async () =>
            {
                try
                {
                    using var client = await proxyListener.AcceptTcpClientAsync(cts.Token);
                    using var clientStream = client.GetStream();
                    using var reader = new StreamReader(clientStream, Encoding.ASCII, false, 1024, leaveOpen: true);
                    string requestLine = await reader.ReadLineAsync() ?? "";
                    firstLine = requestLine;
                    while (true)
                    {
                        string? h = await reader.ReadLineAsync();
                        if (string.IsNullOrEmpty(h)) break;
                    }
                    string[] parts = requestLine.Split(' ');
                    if (parts.Length < 2) return;
                    Interlocked.Increment(ref hits);
                    string target = parts[1];
                    Uri? absolute = Uri.TryCreate(target, UriKind.Absolute, out Uri? parsed) ? parsed : null;
                    if (absolute is not null) sawAbsoluteForm = true;
                    string host = absolute?.Host ?? "127.0.0.1";
                    int targetPort = absolute?.Port ?? 5080;
                    string path = absolute?.PathAndQuery ?? (target.StartsWith('/') ? target : "/health");
                    using var upstream = new TcpClient();
                    await upstream.ConnectAsync(IPAddress.Loopback, targetPort, cts.Token);
                    using var upstreamStream = upstream.GetStream();
                    string forwarded = $"GET {path} HTTP/1.1\r\nHost: {host}:{targetPort}\r\nConnection: close\r\n\r\n";
                    await upstreamStream.WriteAsync(Encoding.ASCII.GetBytes(forwarded), cts.Token);
                    byte[] buffer = new byte[4096];
                    int read;
                    while ((read = await upstreamStream.ReadAsync(buffer, cts.Token)) > 0)
                    {
                        await clientStream.WriteAsync(buffer.AsMemory(0, read), cts.Token);
                    }
                    await clientStream.FlushAsync(cts.Token);
                }
                catch
                {
                }
                finally
                {
                    try { proxyListener.Stop(); } catch { }
                }
            });
            using var proxyHandler = new SocketsHttpHandler
            {
                Proxy = new WebProxy($"http://127.0.0.1:{proxyPort}"),
                UseProxy = true,
            };
            using var proxyClient = new HttpClient(proxyHandler) { Timeout = TimeSpan.FromSeconds(20) };
            string proxyBody = await proxyClient.GetStringAsync(HttpBase + "/health");
            try { await proxyTask.WaitAsync(TimeSpan.FromSeconds(10)); } catch { }
            cts.Cancel();
            try { proxyListener.Stop(); } catch { }
            return proxyBody == "ok" && hits == 1 && sawAbsoluteForm
                ? $"ok(hits={hits})"
                : $"fail(body={proxyBody} hits={hits} absolute={sawAbsoluteForm} line={OneLine(firstLine)})";
        });
        await Check("diagnostics", async () =>
        {
            string json = await http.GetStringAsync(HttpBase + "/diagnostics");
            using var doc = JsonDocument.Parse(json);
            string quicStr = doc.RootElement.GetProperty("quic").GetBoolean() ? "true" : "false";
            return "ok(quic=" + quicStr + ")";
        });

        await app.StopAsync();
        await app.DisposeAsync();
        bool ok = results.TrueForAll(r => r.ok);
        var summary = string.Join(";", results.Select(r =>
            $"{r.name}={(r.ok ? "ok" : "fail")}" + (r.detail == "ok" ? "" : $"({r.detail})")));
        string line = $"X64_HAP_WEB_FULL_RESULT {(ok ? "ok" : "fail")} passed={results.Count(r => r.ok)} failed={results.Count(r => !r.ok)} dpDir={dpDir} dpToken={dpTokenPath} {summary} framework={RuntimeInformation.FrameworkDescription}";
        WriteResult(line);
        Console.WriteLine(line);
        return ok ? 0 : 1;
    }

    private static async Task SendWs(ClientWebSocket ws, byte[] data, CancellationToken ct)
    {
        await ws.SendAsync(data, WebSocketMessageType.Text, true, ct);
    }

    private static async Task<string> ReceiveWs(ClientWebSocket ws, CancellationToken ct)
    {
        var buffer = new byte[4096];
        var sb = new StringBuilder();
        while (true)
        {
            var result = await ws.ReceiveAsync(buffer, ct);
            if (result.MessageType == WebSocketMessageType.Close) break;
            sb.Append(Encoding.UTF8.GetString(buffer, 0, result.Count));
            if (result.EndOfMessage) break;
        }
        return sb.ToString();
    }

    private static X509Certificate2 CreateSelfSignedCertificate()
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest("CN=x64hap-webfull.local", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var san = new SubjectAlternativeNameBuilder();
        san.AddIpAddress(IPAddress.Loopback);
        san.AddDnsName("localhost");
        request.CertificateExtensions.Add(san.Build());
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, false));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, critical: false));
        using var certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));
        return X509CertificateLoader.LoadPkcs12(certificate.Export(X509ContentType.Pfx), null);
    }

    private static bool IsQuicSupported()
    {
        try { return QuicListener.IsSupported; } catch { return false; }
    }

    private static string OneLine(string value) => value.Replace('\r', ' ').Replace('\n', ' ').Trim();

    private static void WriteResult(string line)
    {
        string payload = line + "\n";
        var candidates = new List<string>
        {
            "/data/local/tmp/x64hap-webfull-result.txt",
            Path.Combine(Path.GetTempPath(), "x64hap-webfull-result.txt"),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "x64hap-webfull-result.txt"),
        };
        foreach (string path in candidates)
        {
            try
            {
                string? dir = Path.GetDirectoryName(path);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                File.WriteAllText(path, payload);
            }
            catch
            {
            }
        }
    }
}
