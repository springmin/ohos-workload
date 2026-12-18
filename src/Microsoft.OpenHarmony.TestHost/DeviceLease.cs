using System.Security.Cryptography;
using System.Text;

namespace Microsoft.OpenHarmony.TestHost;

internal sealed class OpenHarmonyDeviceLease : IAsyncDisposable
{
    private readonly FileStream _stream;

    private OpenHarmonyDeviceLease(FileStream stream)
    {
        _stream = stream;
    }

    public static async Task<OpenHarmonyDeviceLease> AcquireAsync(
        string deviceId,
        string packageId,
        CancellationToken cancellationToken)
    {
        string key = Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(deviceId)));
        string directory = Path.Combine(Path.GetTempPath(), "dotnet-openharmony-test-locks");
        Directory.CreateDirectory(directory);
        string path = Path.Combine(directory, $"{key}.lock");

        while (true)
        {
            cancellationToken.ThrowIfCancellationRequested();
            try
            {
                var stream = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
                stream.SetLength(0);
                await using (var writer = new StreamWriter(stream, Encoding.UTF8, leaveOpen: true))
                {
                    await writer.WriteAsync($"pid={Environment.ProcessId};device={deviceId};package={packageId}").ConfigureAwait(false);
                    await writer.FlushAsync(cancellationToken).ConfigureAwait(false);
                }

                return new OpenHarmonyDeviceLease(stream);
            }
            catch (IOException)
            {
                await Task.Delay(100, cancellationToken).ConfigureAwait(false);
            }
        }
    }

    public ValueTask DisposeAsync()
    {
        _stream.Dispose();
        return ValueTask.CompletedTask;
    }
}
