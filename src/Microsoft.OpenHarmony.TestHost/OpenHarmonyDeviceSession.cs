using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using Microsoft.OpenHarmony.Testing.Protocol;

namespace Microsoft.OpenHarmony.TestHost;

internal sealed class OpenHarmonyDeviceSession(TestModule module, ProxyArguments options) : IAsyncDisposable
{
    private HdcClient? _hdc;
    private OpenHarmonyDeviceLease? _lease;
    private TcpClient? _client;
    private int _localPort;
    private string? _deviceId;
    private string? _sessionId;
    private string? _token;
    private bool _installed;
    private bool _forwarded;
    private bool _abilityStarted;
    private bool _disposed;

    internal OpenHarmonyDeviceSessionState State { get; private set; } = OpenHarmonyDeviceSessionState.Created;
    internal List<string> CleanupErrors { get; } = [];

    public Stream Stream => _client?.GetStream() ?? throw new InvalidOperationException("OpenHarmony device session is not connected.");

    public async Task StartAsync(CancellationToken cancellationToken)
    {
        string hdcPath = options.HdcPath;
        _deviceId = await AtStageAsync(
            OpenHarmonyDeviceSessionStage.SelectDevice,
            () => HdcClient.SelectDeviceAsync(hdcPath, options.DeviceId, cancellationToken)).ConfigureAwait(false);
        State = OpenHarmonyDeviceSessionState.DeviceSelected;
        _hdc = new HdcClient(hdcPath, _deviceId);
        DeviceInfo deviceInfo = await AtStageAsync(
            OpenHarmonyDeviceSessionStage.ValidateDevice,
            () => _hdc.GetDeviceInfoAsync(cancellationToken)).ConfigureAwait(false);
        string? compatibilityWarning;
        try
        {
            compatibilityWarning = ValidateDeviceCompatibility(module, deviceInfo);
        }
        catch (Exception ex)
        {
            throw new OpenHarmonyDeviceSessionException(OpenHarmonyDeviceSessionStage.ValidateDevice, ex.Message, ex);
        }

        if (compatibilityWarning is not null)
        {
            Console.Error.WriteLine(compatibilityWarning);
        }

        State = OpenHarmonyDeviceSessionState.DeviceValidated;
        _lease = await AtStageAsync(
            OpenHarmonyDeviceSessionStage.AcquireLease,
            () => OpenHarmonyDeviceLease.AcquireAsync(_deviceId, module.PackageId, cancellationToken)).ConfigureAwait(false);
        State = OpenHarmonyDeviceSessionState.LeaseAcquired;

        string install = await AtStageAsync(
            OpenHarmonyDeviceSessionStage.Install,
            () => _hdc.RunAsync(["install", "-r", module.HapPath], cancellationToken)).ConfigureAwait(false);
        if (install.Contains("install bundle failed", StringComparison.OrdinalIgnoreCase) ||
            install.Contains("failed to install", StringComparison.OrdinalIgnoreCase))
        {
            throw new OpenHarmonyDeviceSessionException(
                OpenHarmonyDeviceSessionStage.Install,
                $"OpenHarmony HAP installation failed: {install.Trim()}");
        }

        _installed = true;
        State = OpenHarmonyDeviceSessionState.Installed;

        _localPort = options.LocalPort ?? ReserveLocalPort();
        await AtStageAsync(
            OpenHarmonyDeviceSessionStage.ForwardPort,
            () => _hdc.RunAsync(["fport", $"tcp:{_localPort}", $"tcp:{module.DevicePort}"], cancellationToken)).ConfigureAwait(false);
        _forwarded = true;
        State = OpenHarmonyDeviceSessionState.PortForwarded;

        try
        {
            await _hdc.RunAsync(["shell", "aa", "force-stop", module.PackageId], cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is HdcCommandException or InvalidOperationException)
        {
            // The app was not running; force-stop is best effort.
        }

        string start = await AtStageAsync(
            OpenHarmonyDeviceSessionStage.StartAbility,
            () => _hdc.RunAsync(["shell", "aa", "start", "-a", module.AbilityName, "-b", module.PackageId], cancellationToken)).ConfigureAwait(false);
        if (start.Contains("start ability failed", StringComparison.OrdinalIgnoreCase) ||
            start.Contains("error:", StringComparison.OrdinalIgnoreCase))
        {
            throw new OpenHarmonyDeviceSessionException(
                OpenHarmonyDeviceSessionStage.StartAbility,
                $"OpenHarmony test Ability did not start: {start.Trim()}");
        }

        _abilityStarted = true;
        State = OpenHarmonyDeviceSessionState.AbilityStarted;

        _sessionId = Guid.NewGuid().ToString("N");
        _token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(24));
        _client = await ConnectAndHandshakeWithRetryAsync(_localPort, _sessionId, _token, cancellationToken).ConfigureAwait(false);
        State = OpenHarmonyDeviceSessionState.Connected;
        State = OpenHarmonyDeviceSessionState.Ready;
    }

    public ValueTask SendAsync(string type, object payload, CancellationToken cancellationToken)
        => OpenHarmonyTestProtocol.WriteMessageAsync(
            Stream,
            OpenHarmonyTestProtocol.CreateMessage(type, _sessionId!, _token!, payload),
            cancellationToken);

    public async ValueTask<OpenHarmonyTestMessage> ReceiveAsync(CancellationToken cancellationToken)
    {
        try
        {
            return await OpenHarmonyTestProtocol.ReadMessageAsync(Stream, cancellationToken).ConfigureAwait(false);
        }
        catch (EndOfStreamException ex)
        {
            throw new OpenHarmonyDeviceSessionException(
                OpenHarmonyDeviceSessionStage.Run,
                "OpenHarmony device Test Host connection closed before the session completed.",
                ex);
        }
    }

    public async Task CancelAsync()
    {
        using var cancellationTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
        await SendAsync(OpenHarmonyTestMessageTypes.Cancel, new { }, cancellationTimeout.Token).ConfigureAwait(false);
        while (true)
        {
            OpenHarmonyTestMessage response = await ReceiveAsync(cancellationTimeout.Token).ConfigureAwait(false);
            if (response.Type is OpenHarmonyTestMessageTypes.CancelComplete or OpenHarmonyTestMessageTypes.RunComplete)
            {
                return;
            }

            if (response.Type == OpenHarmonyTestMessageTypes.SessionError)
            {
                throw new InvalidOperationException(OpenHarmonyTestProtocol.ReadPayload<OpenHarmonySessionError>(response).Message);
            }
        }
    }

    public async ValueTask DisposeAsync()
    {
        if (_disposed)
        {
            return;
        }

        _disposed = true;
        State = OpenHarmonyDeviceSessionState.Cleaning;
        _client?.Dispose();
        using var cleanup = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        if (_hdc is not null)
        {
            if (_abilityStarted)
            {
                await TryCleanupAsync("force-stop", ["shell", "aa", "force-stop", module.PackageId], cleanup.Token).ConfigureAwait(false);
            }

            if (_forwarded)
            {
                await TryCleanupAsync("remove port forwarding", ["fport", "rm", $"tcp:{_localPort}", $"tcp:{module.DevicePort}"], cleanup.Token).ConfigureAwait(false);
            }

            if (_installed && !module.KeepApp)
            {
                await TryCleanupAsync("uninstall", ["uninstall", module.PackageId], cleanup.Token).ConfigureAwait(false);
            }
        }

        if (_lease is not null)
        {
            await _lease.DisposeAsync().ConfigureAwait(false);
        }

        State = OpenHarmonyDeviceSessionState.Closed;
    }

    private async Task TryCleanupAsync(string operation, string[] arguments, CancellationToken cancellationToken)
    {
        try
        {
            await _hdc!.RunAsync(arguments, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            string message = $"OpenHarmony session cleanup failed during {operation}: {ex.Message}";
            CleanupErrors.Add(message);
            Console.Error.WriteLine(message);
        }
    }

    private static async Task<T> AtStageAsync<T>(OpenHarmonyDeviceSessionStage stage, Func<Task<T>> action)
    {
        try
        {
            return await action().ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (OpenHarmonyDeviceSessionException)
        {
            throw;
        }
        catch (Exception ex)
        {
            throw new OpenHarmonyDeviceSessionException(stage, ex.Message, ex);
        }
    }

    private static int ReserveLocalPort()
    {
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        listener.Stop();
        return port;
    }

    internal static async Task<TcpClient> ConnectAndHandshakeWithRetryAsync(
        int port,
        string sessionId,
        string token,
        CancellationToken cancellationToken)
    {
        Exception? lastError = null;
        bool connectedAtLeastOnce = false;
        for (int attempt = 0; attempt < 40; attempt++)
        {
            var client = new TcpClient();
            try
            {
                await client.ConnectAsync(IPAddress.Loopback, port, cancellationToken).ConfigureAwait(false);
                connectedAtLeastOnce = true;
                NetworkStream stream = client.GetStream();
                await OpenHarmonyTestProtocol.WriteMessageAsync(
                    stream,
                    OpenHarmonyTestProtocol.CreateMessage(
                        OpenHarmonyTestMessageTypes.Handshake,
                        sessionId,
                        token,
                        new OpenHarmonyHandshake(OpenHarmonyTestProtocol.Version)),
                    cancellationToken).ConfigureAwait(false);
                OpenHarmonyTestMessage response = await OpenHarmonyTestProtocol.ReadMessageAsync(stream, cancellationToken).ConfigureAwait(false);
                if (response.Type != OpenHarmonyTestMessageTypes.HandshakeAccepted ||
                    response.SessionId != sessionId ||
                    response.Token != token)
                {
                    throw new OpenHarmonyDeviceSessionException(
                        OpenHarmonyDeviceSessionStage.Handshake,
                        "OpenHarmony device Test Host handshake failed.");
                }

                return client;
            }
            catch (Exception ex) when (ex is SocketException or IOException)
            {
                lastError = ex;
                client.Dispose();
                await Task.Delay(250, cancellationToken).ConfigureAwait(false);
            }
        }

        OpenHarmonyDeviceSessionStage stage = connectedAtLeastOnce
            ? OpenHarmonyDeviceSessionStage.Handshake
            : OpenHarmonyDeviceSessionStage.Connect;
        throw new OpenHarmonyDeviceSessionException(
            stage,
            connectedAtLeastOnce
                ? "Timed out completing the OpenHarmony device Test Host handshake."
                : "Timed out connecting to the OpenHarmony device Test Host.",
            lastError);
    }

    internal static string? ValidateDeviceCompatibility(TestModule module, DeviceInfo deviceInfo)
    {
        if (deviceInfo.ApiLevel < module.MinimumApiLevel)
        {
            throw new InvalidOperationException(
                $"OpenHarmony device API {deviceInfo.ApiLevel} is unsupported. Minimum required API is {module.MinimumApiLevel}.");
        }

        string architecture = deviceInfo.Architecture.Replace('_', '-').ToLowerInvariant();
        if (!architecture.Contains("aarch64", StringComparison.Ordinal) &&
            !architecture.Contains("arm64", StringComparison.Ordinal))
        {
            throw new InvalidOperationException(
                $"OpenHarmony device architecture '{deviceInfo.Architecture}' is unsupported. Expected arm64/aarch64.");
        }

        return deviceInfo.ApiLevel > module.MaximumValidatedApiLevel
            ? $"OpenHarmony device API {deviceInfo.ApiLevel} is newer than the highest validated API {module.MaximumValidatedApiLevel}; continuing with compatibility testing."
            : null;
    }
}

internal enum OpenHarmonyDeviceSessionState
{
    Created,
    DeviceSelected,
    DeviceValidated,
    LeaseAcquired,
    Installed,
    PortForwarded,
    AbilityStarted,
    Connected,
    Ready,
    Cleaning,
    Closed,
}

internal enum OpenHarmonyDeviceSessionStage
{
    SelectDevice,
    ValidateDevice,
    AcquireLease,
    Install,
    ForwardPort,
    StartAbility,
    Connect,
    Handshake,
    Run,
    Cleanup,
}

internal sealed class OpenHarmonyDeviceSessionException(
    OpenHarmonyDeviceSessionStage stage,
    string message,
    Exception? innerException = null)
    : InvalidOperationException($"OpenHarmony device session failed during {stage}: {message}", innerException)
{
    public OpenHarmonyDeviceSessionStage Stage { get; } = stage;
}
