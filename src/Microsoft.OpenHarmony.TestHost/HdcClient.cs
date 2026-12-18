using System.Diagnostics;
using System.Text.RegularExpressions;

namespace Microsoft.OpenHarmony.TestHost;

internal sealed class HdcClient(string executable, string? deviceId)
{
    private static readonly Regex s_apiLevelPattern = new(@"(?<!\d)(\d+)(?!\d)", RegexOptions.CultureInvariant);

    public async Task<string> RunAsync(IEnumerable<string> arguments, CancellationToken cancellationToken, bool includeDevice = true)
        => (await RunDetailedAsync(arguments, cancellationToken, includeDevice).ConfigureAwait(false)).CombinedOutput;

    public async Task<HdcCommandResult> RunDetailedAsync(IEnumerable<string> arguments, CancellationToken cancellationToken, bool includeDevice = true)
    {
        string[] commandArguments = arguments.ToArray();
        using var process = new Process();
        process.StartInfo = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        if (includeDevice && !string.IsNullOrWhiteSpace(deviceId))
        {
            process.StartInfo.ArgumentList.Add("-t");
            process.StartInfo.ArgumentList.Add(deviceId);
        }

        foreach (string argument in commandArguments)
        {
            process.StartInfo.ArgumentList.Add(argument);
        }

        var stopwatch = Stopwatch.StartNew();
        process.Start();
        Task<string> stdout = process.StandardOutput.ReadToEndAsync(cancellationToken);
        Task<string> stderr = process.StandardError.ReadToEndAsync(cancellationToken);
        try
        {
            await process.WaitForExitAsync(cancellationToken).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            TryKill(process);
            throw;
        }

        string standardOutput = await stdout.ConfigureAwait(false);
        string standardError = await stderr.ConfigureAwait(false);
        string output = standardOutput + standardError;
        if (process.ExitCode != 0 || output.Split('\n').Any(line => line.TrimStart().StartsWith("error:", StringComparison.OrdinalIgnoreCase)))
        {
            throw new HdcCommandException(commandArguments, process.ExitCode, standardOutput, standardError);
        }

        return new HdcCommandResult(process.ExitCode, standardOutput, standardError, stopwatch.Elapsed);
    }

    private static void TryKill(Process process)
    {
        try
        {
            if (!process.HasExited)
            {
                process.Kill(entireProcessTree: true);
                process.WaitForExit();
            }
        }
        catch (InvalidOperationException)
        {
        }
        catch (System.ComponentModel.Win32Exception)
        {
        }
    }

    public async Task<DeviceInfo> GetDeviceInfoAsync(CancellationToken cancellationToken)
    {
        string apiOutput = await RunAsync(
            ["shell", "param", "get", "const.ohos.apiversion"],
            cancellationToken).ConfigureAwait(false);
        string architectureOutput = await RunAsync(
            ["shell", "uname", "-m"],
            cancellationToken).ConfigureAwait(false);
        return new DeviceInfo(ParseApiLevel(apiOutput), ParseArchitecture(architectureOutput));
    }

    internal static int ParseApiLevel(string output)
    {
        Match match = s_apiLevelPattern.Match(output);
        if (!match.Success || !int.TryParse(match.Groups[1].Value, out int apiLevel) || apiLevel < 1)
        {
            throw new InvalidDataException($"Unable to determine the OpenHarmony device API level from hdc output: {output.Trim()}");
        }

        return apiLevel;
    }

    internal static string ParseArchitecture(string output)
    {
        string? architecture = output.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries)
            .Select(line => line.Trim())
            .LastOrDefault(line => line.Length > 0 && !line.StartsWith("[", StringComparison.Ordinal));
        return !string.IsNullOrWhiteSpace(architecture)
            ? architecture
            : throw new InvalidDataException("Unable to determine the OpenHarmony device architecture from hdc output.");
    }

    public static async Task<string> SelectDeviceAsync(string executable, string? requestedDevice, CancellationToken cancellationToken)
    {
        if (!string.IsNullOrWhiteSpace(requestedDevice))
        {
            return requestedDevice;
        }

        var query = new HdcClient(executable, null);
        string output = await query.RunAsync(["list", "targets"], cancellationToken, includeDevice: false).ConfigureAwait(false);
        string[] devices = output.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries)
            .Select(line => line.Trim())
            .Where(line => line.Length > 0 &&
                !line.StartsWith("[", StringComparison.Ordinal) &&
                !string.Equals(line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(), "Empty", StringComparison.OrdinalIgnoreCase))
            .Select(line => line.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)[0])
            .Distinct(StringComparer.Ordinal)
            .ToArray();
        return devices.Length switch
        {
            1 => devices[0],
            0 => throw new InvalidOperationException("No OpenHarmony device is connected."),
            _ => throw new InvalidOperationException("Multiple OpenHarmony devices are connected. Pass --device <id>."),
        };
    }
}

internal sealed record DeviceInfo(int ApiLevel, string Architecture);

internal sealed record HdcCommandResult(int ExitCode, string StandardOutput, string StandardError, TimeSpan Duration)
{
    public string CombinedOutput => StandardOutput + StandardError;
}

internal sealed class HdcCommandException(
    IReadOnlyList<string> arguments,
    int exitCode,
    string standardOutput,
    string standardError)
    : InvalidOperationException($"hdc {string.Join(' ', arguments)} failed with exit code {exitCode}: {(standardOutput + standardError).Trim()}")
{
    public IReadOnlyList<string> Arguments { get; } = arguments;
    public int ExitCode { get; } = exitCode;
    public string StandardOutput { get; } = standardOutput;
    public string StandardError { get; } = standardError;
}
