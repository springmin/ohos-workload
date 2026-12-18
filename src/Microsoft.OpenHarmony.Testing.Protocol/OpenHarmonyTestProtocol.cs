using System.Buffers.Binary;
using System.Text.Json;

namespace Microsoft.OpenHarmony.Testing.Protocol;

/// <summary>
/// Device/host framing protocol for OpenHarmony Microsoft.Testing.Platform device tests.
/// The HAP runs a TCP listener on 127.0.0.1 (device side); the host test proxy reaches it through
/// <c>hdc fport tcp:&lt;local&gt; tcp:&lt;devicePort&gt;</c>. Every frame is a little-endian 4-byte
/// length followed by a UTF-8 JSON message. The protocol is intentionally independent of the
/// Microsoft.Testing.Platform IPC pipe so the device side only needs a TCP stream.
/// </summary>
public static class OpenHarmonyTestProtocol
{
    public const int ModuleSchemaVersion = 1;
    public const string Version = "1.0";
    public const int MaximumMessageBytes = 1024 * 1024;

    private static readonly JsonSerializerOptions s_jsonOptions = new(JsonSerializerDefaults.Web)
    {
        WriteIndented = false,
    };

    public static async ValueTask WriteMessageAsync(Stream stream, OpenHarmonyTestMessage message, CancellationToken cancellationToken = default)
    {
        ValidateMessage(message);
        byte[] payload = JsonSerializer.SerializeToUtf8Bytes(message, s_jsonOptions);
        if (payload.Length > MaximumMessageBytes)
        {
            throw new InvalidDataException($"OpenHarmony test message exceeds the {MaximumMessageBytes}-byte limit.");
        }

        byte[] length = new byte[sizeof(int)];
        BinaryPrimitives.WriteInt32LittleEndian(length, payload.Length);
        await stream.WriteAsync(length, cancellationToken).ConfigureAwait(false);
        await stream.WriteAsync(payload, cancellationToken).ConfigureAwait(false);
        await stream.FlushAsync(cancellationToken).ConfigureAwait(false);
    }

    public static async ValueTask<OpenHarmonyTestMessage> ReadMessageAsync(Stream stream, CancellationToken cancellationToken = default)
    {
        byte[] length = new byte[sizeof(int)];
        await ReadExactlyAsync(stream, length, cancellationToken).ConfigureAwait(false);
        int payloadLength = BinaryPrimitives.ReadInt32LittleEndian(length);
        if (payloadLength <= 0 || payloadLength > MaximumMessageBytes)
        {
            throw new InvalidDataException($"OpenHarmony test message length {payloadLength} is invalid.");
        }

        byte[] payload = new byte[payloadLength];
        await ReadExactlyAsync(stream, payload, cancellationToken).ConfigureAwait(false);
        OpenHarmonyTestMessage message = JsonSerializer.Deserialize<OpenHarmonyTestMessage>(payload, s_jsonOptions)
            ?? throw new InvalidDataException("OpenHarmony test message was empty.");
        ValidateMessage(message);
        return message;
    }

    public static void ValidateMessage(OpenHarmonyTestMessage message)
    {
        ArgumentNullException.ThrowIfNull(message);
        Require(message.Type, nameof(message.Type));
        Require(message.SessionId, nameof(message.SessionId));
        Require(message.Token, nameof(message.Token));
        if (!string.Equals(message.ProtocolVersion, Version, StringComparison.Ordinal))
        {
            throw new InvalidDataException($"OpenHarmony test protocol version '{message.ProtocolVersion}' is not supported. Expected '{Version}'.");
        }
    }

    public static OpenHarmonyTestMessage CreateMessage<T>(string type, string sessionId, string token, T payload)
        => new()
        {
            Type = type,
            SessionId = sessionId,
            Token = token,
            Payload = JsonSerializer.SerializeToElement(payload, s_jsonOptions),
        };

    public static T ReadPayload<T>(OpenHarmonyTestMessage message)
        => message.Payload.Deserialize<T>(s_jsonOptions)
            ?? throw new InvalidDataException($"OpenHarmony test message '{message.Type}' has an empty payload.");

    internal static void Require(string? value, string name)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            throw new InvalidDataException($"OpenHarmony test {name} must not be empty.");
        }
    }

    private static async Task ReadExactlyAsync(Stream stream, byte[] buffer, CancellationToken cancellationToken)
    {
        int offset = 0;
        while (offset < buffer.Length)
        {
            int read = await stream.ReadAsync(buffer.AsMemory(offset, buffer.Length - offset), cancellationToken).ConfigureAwait(false);
            if (read == 0)
            {
                throw new EndOfStreamException();
            }

            offset += read;
        }
    }
}

public static class OpenHarmonyTestMessageTypes
{
    public const string Handshake = "handshake";
    public const string HandshakeAccepted = "handshake-accepted";
    public const string DiscoverRequest = "discover-request";
    public const string DiscoveredTest = "discovered-test";
    public const string DiscoverComplete = "discover-complete";
    public const string RunRequest = "run-request";
    public const string TestStarted = "test-started";
    public const string TestOutput = "test-output";
    public const string TestResult = "test-result";
    public const string RunComplete = "run-complete";
    public const string Cancel = "cancel";
    public const string CancelComplete = "cancel-complete";
    public const string SessionError = "session-error";
}

public sealed record OpenHarmonyTestMessage
{
    public string ProtocolVersion { get; init; } = OpenHarmonyTestProtocol.Version;
    public string Type { get; init; } = string.Empty;
    public string SessionId { get; init; } = string.Empty;
    public string Token { get; init; } = string.Empty;
    public JsonElement Payload { get; init; }
}

public sealed record OpenHarmonyHandshake(string PackageVersion);

public sealed record OpenHarmonyTestRequest(string? Filter = null, string[]? TestIds = null);

public sealed record OpenHarmonyTestCase(
    string Id,
    string DisplayName,
    string Assembly,
    string? Namespace = null,
    string? Type = null,
    string? Method = null,
    string? FullyQualifiedName = null,
    Dictionary<string, string[]>? Traits = null,
    string? SourceFilePath = null,
    int? SourceLine = null);

public sealed record OpenHarmonyTestOutput(string TestId, string Text);

public sealed record OpenHarmonyTestResult(
    string TestId,
    string DisplayName,
    string Outcome,
    double DurationMilliseconds = 0,
    string? ErrorMessage = null,
    string? ErrorStackTrace = null,
    string? Output = null,
    OpenHarmonyTestCase? TestCase = null);

public sealed record OpenHarmonyTestRunSummary(int Total, int Passed, int Failed, int Skipped);

public sealed record OpenHarmonySessionError(string Message, string? Detail = null);
