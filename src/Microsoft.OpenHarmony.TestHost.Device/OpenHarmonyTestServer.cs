using System.Net;
using System.Net.Sockets;
using Microsoft.OpenHarmony.Testing.Protocol;

namespace Microsoft.OpenHarmony.TestHost;

/// <summary>
/// Device-side TCP server speaking <see cref="OpenHarmonyTestProtocol"/> with the host test proxy.
/// A test HAP binds the server on the loopback interface; the host forwards a local port with
/// <c>hdc fport</c> and connects after the HAP's ability starts.
/// </summary>
public sealed class OpenHarmonyTestServer(IOpenHarmonyTestAdapter adapter, int port = 27183)
{
    public const int DefaultPort = 27183;
    private static readonly TimeSpan s_cancelTimeout = TimeSpan.FromSeconds(10);

    public async Task RunAsync(CancellationToken cancellationToken = default)
    {
        var listener = new TcpListener(IPAddress.Loopback, port);
        listener.Start(1);
        try
        {
            using TcpClient client = await listener.AcceptTcpClientAsync(cancellationToken).ConfigureAwait(false);
            await RunSessionAsync(client.GetStream(), cancellationToken).ConfigureAwait(false);
        }
        finally
        {
            listener.Stop();
        }
    }

    internal async Task RunSessionAsync(Stream stream, CancellationToken cancellationToken)
    {
        using var sendLock = new SemaphoreSlim(1, 1);
        OpenHarmonyTestMessage handshake = await OpenHarmonyTestProtocol.ReadMessageAsync(stream, cancellationToken).ConfigureAwait(false);
        if (handshake.Type != OpenHarmonyTestMessageTypes.Handshake)
        {
            throw new InvalidDataException("The first OpenHarmony test message must be a handshake.");
        }

        string sessionId = handshake.SessionId;
        string token = handshake.Token;
        await SendAsync(OpenHarmonyTestMessageTypes.HandshakeAccepted, new OpenHarmonyHandshake(OpenHarmonyTestProtocol.Version), cancellationToken).ConfigureAwait(false);

        while (!cancellationToken.IsCancellationRequested)
        {
            OpenHarmonyTestMessage request;
            try
            {
                request = await OpenHarmonyTestProtocol.ReadMessageAsync(stream, cancellationToken).ConfigureAwait(false);
            }
            catch (EndOfStreamException)
            {
                return;
            }

            if (request.SessionId != sessionId || request.Token != token)
            {
                throw new InvalidDataException("OpenHarmony test session identity changed after handshake.");
            }

            switch (request.Type)
            {
                case OpenHarmonyTestMessageTypes.DiscoverRequest:
                {
                    OpenHarmonyTestRequest discovery = OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestRequest>(request);
                    IReadOnlyList<OpenHarmonyTestCase> tests = await adapter.DiscoverAsync(discovery, cancellationToken).ConfigureAwait(false);
                    foreach (OpenHarmonyTestCase test in tests)
                    {
                        await SendAsync(OpenHarmonyTestMessageTypes.DiscoveredTest, test, cancellationToken).ConfigureAwait(false);
                    }

                    await SendAsync(
                        OpenHarmonyTestMessageTypes.DiscoverComplete,
                        new OpenHarmonyTestRunSummary(tests.Count, 0, 0, 0),
                        cancellationToken).ConfigureAwait(false);
                    continue;
                }

                case OpenHarmonyTestMessageTypes.RunRequest:
                {
                    OpenHarmonyTestRequest run = OpenHarmonyTestProtocol.ReadPayload<OpenHarmonyTestRequest>(request);
                    Task<OpenHarmonyTestRunSummary> runTask = adapter.RunAsync(run, PublishAsync, cancellationToken);
                    using var controlCancellation = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                    Task<OpenHarmonyTestMessage> controlTask = OpenHarmonyTestProtocol.ReadMessageAsync(stream, controlCancellation.Token).AsTask();
                    Task completed = await Task.WhenAny(runTask, controlTask).ConfigureAwait(false);
                    if (completed == controlTask)
                    {
                        OpenHarmonyTestMessage control = await controlTask.ConfigureAwait(false);
                        if (control.SessionId != sessionId || control.Token != token || control.Type != OpenHarmonyTestMessageTypes.Cancel)
                        {
                            throw new InvalidDataException("Only cancel is valid while OpenHarmony tests are running.");
                        }

                        adapter.Cancel();
                        using var cancelTimeout = new CancellationTokenSource(s_cancelTimeout);
                        try
                        {
                            OpenHarmonyTestRunSummary canceledSummary = await runTask.WaitAsync(cancelTimeout.Token).ConfigureAwait(false);
                            await SendAsync(OpenHarmonyTestMessageTypes.CancelComplete, canceledSummary, CancellationToken.None).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) when (cancelTimeout.IsCancellationRequested)
                        {
                            _ = runTask.ContinueWith(
                                task => _ = task.Exception,
                                CancellationToken.None,
                                TaskContinuationOptions.OnlyOnFaulted | TaskContinuationOptions.ExecuteSynchronously,
                                TaskScheduler.Default);
                            await SendAsync(
                                OpenHarmonyTestMessageTypes.CancelComplete,
                                new OpenHarmonyTestRunSummary(0, 0, 0, 0),
                                CancellationToken.None).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException)
                        {
                            await SendAsync(
                                OpenHarmonyTestMessageTypes.CancelComplete,
                                new OpenHarmonyTestRunSummary(0, 0, 0, 0),
                                CancellationToken.None).ConfigureAwait(false);
                        }
                        catch (Exception ex)
                        {
                            await SendAsync(
                                OpenHarmonyTestMessageTypes.SessionError,
                                new OpenHarmonySessionError("OpenHarmony test cancellation failed.", ex.Message),
                                CancellationToken.None).ConfigureAwait(false);
                        }

                        return;
                    }

                    OpenHarmonyTestRunSummary summary = await runTask.ConfigureAwait(false);
                    controlCancellation.Cancel();
                    try
                    {
                        await controlTask.ConfigureAwait(false);
                    }
                    catch (OperationCanceledException)
                    {
                    }

                    await SendAsync(OpenHarmonyTestMessageTypes.RunComplete, summary, cancellationToken).ConfigureAwait(false);
                    return;
                }

                case OpenHarmonyTestMessageTypes.Cancel:
                    adapter.Cancel();
                    return;

                default:
                    await SendAsync(
                        OpenHarmonyTestMessageTypes.SessionError,
                        new OpenHarmonySessionError($"Unsupported request: {request.Type}"),
                        cancellationToken).ConfigureAwait(false);
                    return;
            }
        }

        ValueTask PublishAsync(string type, object payload, CancellationToken tokenValue)
            => SendAsync(type, payload, tokenValue);

        async ValueTask SendAsync(string type, object payload, CancellationToken tokenValue)
        {
            await sendLock.WaitAsync(tokenValue).ConfigureAwait(false);
            try
            {
                await OpenHarmonyTestProtocol.WriteMessageAsync(
                    stream,
                    OpenHarmonyTestProtocol.CreateMessage(type, sessionId, token, payload),
                    tokenValue).ConfigureAwait(false);
            }
            finally
            {
                sendLock.Release();
            }
        }
    }
}

public static class OpenHarmonyTestHostEntry
{
    public static int Run(string framework, System.Reflection.Assembly testAssembly, int port = OpenHarmonyTestServer.DefaultPort)
    {
        try
        {
            using IOpenHarmonyTestAdapter adapter = OpenHarmonyTestAdapterFactory.Create(framework, testAssembly);
            var server = new OpenHarmonyTestServer(adapter, port);
            server.RunAsync().GetAwaiter().GetResult();
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"DOTNET_OPENHARMONY_TEST_HOST_FAILED {ex}");
            return 1;
        }
    }
}
