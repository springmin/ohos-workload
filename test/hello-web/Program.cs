// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Quic;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
#if HELLO_WEB_MVC
using HelloWeb.Hubs;
#endif
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Components.Web;

namespace HelloWeb;

public static class Program
{
    private static readonly string ListenUrl = ResolveListenUrl();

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
        builder.WebHost.UseUrls(ListenUrl);
#if HELLO_WEB_MVC
        builder.Services.AddControllersWithViews();
        builder.Services.AddSignalR();
        builder.Services.AddServerSideBlazor();
#endif

        var app = builder.Build();

        app.UseWebSockets();
#if HELLO_WEB_MVC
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
