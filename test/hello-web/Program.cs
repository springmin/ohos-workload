// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Quic;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
#if HELLO_WEB_MVC
using System.Security.Claims;
using System.Text.Json;
using HelloWeb.Hubs;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.DataProtection;
#endif
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;
using Microsoft.AspNetCore.Server.Kestrel.Core;
using Microsoft.AspNetCore.Server.Kestrel.Https;

namespace HelloWeb;

public static class Program
{
    private static readonly string ListenUrl = ResolveListenUrl();

    // Cleartext HTTP/2 (h2c) listener for the device transport gate. It is separate from
    // the HTTP/1.1 Kestrel URL so the test proves HTTP/2 framing without TLS setup.
    private const int Http2Port = 5081;

    // Self-signed TLS listener for the device HTTPS + ALPN gate. curl -k is used by
    // the harness; the certificate is regenerated on each app start.
    private const int HttpsPort = 5443;

    private static string ResolveListenUrl()
    {
        try
        {
            var path = Path.Combine(AppContext.BaseDirectory, "hello-web-url.txt");
            if (File.Exists(path))
            {
                var value = File.ReadAllText(path).Trim();
                if (value.Length > 0)
                {
                    return value;
                }
            }
        }
        catch
        {
            // Fall back to the environment/default below.
        }
        return Environment.GetEnvironmentVariable("HELLO_WEB_URL") ?? "http://127.0.0.1:5080";
    }

    public static int Main(string[] args)
    {
        // The HAP host invokes the managed entry point on the ArkTS UI thread. Blocking that
        // thread in app.Run() freezes the ability's UI loop; keep the entry point short and run
        // the web server on a foreground managed thread instead. The foreground thread also
        // keeps the runtime alive after the native host returns from the entry point.
        SynchronizationContext.SetSynchronizationContext(null);
        AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            Hilog.Info($"UNHANDLED: {e.ExceptionObject}");
        TaskScheduler.UnobservedTaskException += (_, e) =>
        {
            Hilog.Info($"UNOBSERVED: {e.Exception}");
            e.SetObserved();
        };
        DiagClient.Start();

        // Keep the managed entry point on the host's app thread for the life of the server.
        // Returning from this method lets the host tear the runtime down while native listeners
        // remain, which is the stall this diagnostic build is isolating.
        RunServer(args);
        return 0;
    }

    private static void RunServer(string[] args)
    {
        // A web server must not capture the HAP UI SynchronizationContext: Kestrel's
        // accept/request continuations would be posted back to the UI thread.
        SynchronizationContext.SetSynchronizationContext(null);

        Hilog.Info("hello-web managed start");

        var builder = WebApplication.CreateBuilder(args);
        builder.Logging.ClearProviders();
        builder.Logging.AddSimpleConsole(options => options.SingleLine = true);
        // UseUrls is ignored once ConfigureKestrel adds explicit endpoints, so both
        // listeners are configured here: the HAP URL for HTTP/1.1 and a separate h2c port.
        var listenUri = new Uri(ListenUrl);
        var listenAddress = IPAddress.Loopback;
        if (IPAddress.TryParse(listenUri.Host, out var parsedAddress))
        {
            listenAddress = parsedAddress;
        }
        builder.WebHost.ConfigureKestrel(options =>
        {
            options.Listen(listenAddress, listenUri.Port, listen =>
                listen.Protocols = HttpProtocols.Http1);
            options.Listen(IPAddress.Loopback, Http2Port, listen =>
                listen.Protocols = HttpProtocols.Http2);
            options.Listen(IPAddress.Loopback, HttpsPort, listen =>
            {
                // HTTP/3 uses QUIC on UDP 5443; Kestrel shares the TLS cert and
                // advertises Alt-Svc on the TCP responses.
                listen.Protocols = HttpProtocols.Http1AndHttp2AndHttp3;
                listen.UseHttps(CreateSelfSignedCertificate());
            });
        });
#if HELLO_WEB_MVC
        builder.Services.AddControllersWithViews();
        builder.Services.AddSignalR();
        builder.Services.AddServerSideBlazor();

        // DataProtection keys live in the HAP files dir (not ~/.aspnet), so the key
        // ring survives a force-stop/restart inside the sandbox.
        builder.Services.AddDataProtection()
            .PersistKeysToFileSystem(new DirectoryInfo(Path.Combine(ResolveFilesDir(), "dp-keys")))
            .SetApplicationName("hello-web");

        builder.Services.AddAuthentication(CookieAuthenticationDefaults.AuthenticationScheme)
            .AddCookie(options =>
            {
                options.Cookie.Name = "hello-web-auth";
                options.Cookie.SecurePolicy = CookieSecurePolicy.None;
                options.SlidingExpiration = false;
                options.Events.OnRedirectToLogin = context =>
                {
                    context.Response.StatusCode = StatusCodes.Status401Unauthorized;
                    return Task.CompletedTask;
                };
            });
        builder.Services.AddAuthorization();
#endif

        var app = builder.Build();

        app.UseWebSockets();
#if HELLO_WEB_MVC
        app.UseAuthentication();
        app.UseAuthorization();

        app.MapControllers();
        app.MapHub<EchoHub>("/hub");
        app.MapBlazorHub("/blazor");
        // Blazor Server circuits need a browser; render one component through
        // HtmlRenderer so the device gate exercises the component model itself.
        app.MapGet("/blazor/render", async (IServiceProvider services) =>
        {
            await using var renderer = new HtmlRenderer(
                services,
                services.GetRequiredService<ILoggerFactory>());
            var html = await renderer.Dispatcher.InvokeAsync(async () =>
            {
                var output = await renderer.RenderComponentAsync<HelloWeb.Components.StaticGreeting>(
                    ParameterView.FromDictionary(new Dictionary<string, object?>
                    {
                        ["Name"] = "OpenHarmony",
                    }));
                return output.ToHtmlString();
            });
            return Results.Content(html, "text/html");
        });

        app.MapGet("/login", async (HttpContext context) =>
        {
            var identity = new ClaimsIdentity(
                new[] { new Claim(ClaimTypes.Name, "device-user") },
                CookieAuthenticationDefaults.AuthenticationScheme);
            await context.SignInAsync(
                CookieAuthenticationDefaults.AuthenticationScheme,
                new ClaimsPrincipal(identity));
            return Results.Text("login-ok");
        });

        app.MapGet("/logout", async (HttpContext context) =>
        {
            await context.SignOutAsync(CookieAuthenticationDefaults.AuthenticationScheme);
            return Results.Text("logout-ok");
        });

        app.MapGet("/secure", (HttpContext context) =>
            context.User.Identity?.IsAuthenticated == true
                ? Results.Text("secure-ok")
                : Results.Unauthorized())
            .RequireAuthorization();

        app.MapGet("/dp/protect", (IDataProtectionProvider provider, string value) =>
            Results.Text(provider.CreateProtector("hello-web.dp").Protect(value)));

        app.MapGet("/dp/unprotect", (IDataProtectionProvider provider, string token) =>
        {
            try
            {
                return Results.Text(provider.CreateProtector("hello-web.dp").Unprotect(token));
            }
            catch (CryptographicException)
            {
                return Results.Text("unprotect-failed", statusCode: StatusCodes.Status400BadRequest);
            }
        });
#endif
        app.Map("/ws", async context =>
        {
            try
            {
                if (!context.WebSockets.IsWebSocketRequest)
                {
                    context.Response.StatusCode = StatusCodes.Status400BadRequest;
                    return;
                }

                using var socket = await context.WebSockets.AcceptWebSocketAsync();
                var buffer = new byte[1024];
                var received = await socket.ReceiveAsync(buffer, context.RequestAborted);
                if (received.MessageType == WebSocketMessageType.Text)
                {
                    await socket.SendAsync(
                        buffer.AsMemory(0, received.Count),
                        WebSocketMessageType.Text,
                        endOfMessage: true,
                        context.RequestAborted);
                }
                await socket.CloseAsync(WebSocketCloseStatus.NormalClosure, "done", context.RequestAborted);
            }
            catch (Exception ex)
            {
                Hilog.Info($"ws exception: {ex}");
                try
                {
                    if (!context.Response.HasStarted)
                    {
                        context.Response.StatusCode = StatusCodes.Status500InternalServerError;
                    }
                }
                catch
                {
                    // The connection may already be aborted.
                }
            }
        });

        app.MapGet("/", () => "Hello Web!");
        app.MapGet("/health", () => "ok");
        app.MapGet("/sha1", () => Convert.ToHexString(SHA1.HashData(Encoding.ASCII.GetBytes("ping"))));
        app.MapGet("/exec", () =>
        {
            try
            {
                var psi = new ProcessStartInfo("/bin/echo")
                {
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    UseShellExecute = false,
                };
                psi.ArgumentList.Add("exec-ok");
                using var process = Process.Start(psi);
                if (process is null)
                {
                    return Results.Text("start-failed");
                }
                string stdout = process.StandardOutput.ReadToEnd().Trim();
                string stderr = process.StandardError.ReadToEnd().Trim();
                process.WaitForExit(5000);
                return Results.Text($"{stdout}|{stderr}|{process.ExitCode}");
            }
            catch (Exception ex)
            {
                return Results.Text($"exec-error:{ex.GetType().Name}:{ex.Message}");
            }
        });
        app.MapGet("/diagnostics", () =>
        {
            // Hand-serialize this tiny payload: the AOT/trimmed app cannot use
            // Results.Json's reflection-based serializer for an anonymous type.
            bool quic = IsQuicSupported();
            string culture = CultureInfo.CurrentCulture.Name;
            string json = $"{{\"rid\":\"{RuntimeInformation.RuntimeIdentifier}\",\"framework\":\"{RuntimeInformation.FrameworkDescription}\",\"invariant\":{(culture.Length == 0 ? "true" : "false")},\"culture\":\"{culture}\",\"quic\":{(quic ? "true" : "false")},\"http3\":{(quic ? "true" : "false")}}}";
            return Results.Text(json, "application/json");
        });

        Hilog.Info($"hello-web listening on {ListenUrl}");
        app.Run();
    }

    private static X509Certificate2 CreateSelfSignedCertificate()
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest(
            "CN=hello-web.local",
            rsa,
            HashAlgorithmName.SHA256,
            RSASignaturePadding.Pkcs1);
        var san = new SubjectAlternativeNameBuilder();
        san.AddIpAddress(IPAddress.Loopback);
        san.AddDnsName("localhost");
        request.CertificateExtensions.Add(san.Build());
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, false));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(
            new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") },
            critical: false));
        using var certificate = request.CreateSelfSigned(
            DateTimeOffset.UtcNow.AddDays(-1),
            DateTimeOffset.UtcNow.AddYears(1));
        // Linux/SslStream needs the private key material re-imported from PKCS#12.
        return X509CertificateLoader.LoadPkcs12(certificate.Export(X509ContentType.Pfx), null);
    }

#if HELLO_WEB_MVC
    private static string ResolveFilesDir()
    {
        try
        {
            var context = Environment.GetEnvironmentVariable("OHOS_HOST_APP_CONTEXT");
            if (!string.IsNullOrEmpty(context))
            {
                using var doc = JsonDocument.Parse(context);
                if (doc.RootElement.TryGetProperty("filesDir", out var filesDir) &&
                    filesDir.GetString() is { Length: > 0 } value)
                {
                    return value;
                }
            }
        }
        catch
        {
            // Fall back to the runtime's base directory below.
        }
        return AppContext.BaseDirectory;
    }
#endif

    private static bool IsQuicSupported()
    {
        try
        {
            return QuicListener.IsSupported;
        }
        catch
        {
            return false;
        }
    }
}

internal static class Hilog
{
    // OH_LOG_PrintMsg is the non-variadic hilog entry point; the varargs
    // OH_LOG_Print P/Invoke produced no lines in the HAP probes.
    [DllImport("libhilog_ndk.z.so", EntryPoint = "OH_LOG_PrintMsg")]
    private static extern int OH_LOG_PrintMsg(int type, int level, uint domain, string tag, string message);

    public static void Info(string message)
    {
        try
        {
            _ = OH_LOG_PrintMsg(0, 4, 0x0000, "hello-web", message);
        }
        catch
        {
            // The device test asserts the HTTP endpoint; hilog is best-effort.
        }

        Console.WriteLine($"[hello-web] {message}");
    }
}

internal static class RawProbe
{
    public static void Start()
    {
        var thread = new Thread(() =>
        {
            try
            {
                var listener = new TcpListener(IPAddress.Loopback, 5083);
                listener.Start();
                Hilog.Info("raw probe listening on 127.0.0.1:5082");
                while (true)
                {
                    using var client = listener.AcceptTcpClient();
                    var stream = client.GetStream();
                    // Write before reading: isolates the app's send path from its receive path.
                    const string body = "raw-ok";
                    var response = $"HTTP/1.1 200 OK\r\nContent-Length: {body.Length}\r\nConnection: close\r\n\r\n{body}";
                    var bytes = Encoding.ASCII.GetBytes(response);
                    stream.Write(bytes, 0, bytes.Length);
                    stream.Flush();
                    client.Client.Shutdown(SocketShutdown.Send);
                }
            }
            catch (Exception ex)
            {
                Hilog.Info($"raw probe failed: {ex}");
            }
        })
        { IsBackground = true };
        thread.Start();
    }
}
