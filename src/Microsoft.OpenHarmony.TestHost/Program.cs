// Workload-layer test host proxy for Microsoft.Testing.Platform device tests.
// Reads the openharmony-testmodule.json manifest written by the SDK pack and drives hdc to
// install and start the test HAP. --check and --dry-run work without a device.
using System.Diagnostics;
using System.Text.Json;

namespace Microsoft.OpenHarmony.TestHost;

internal static class Program
{
    private sealed record TestModule(
        string TestAssembly,
        string HapPath,
        string PackageId,
        string AbilityName,
        string Framework,
        string ProtocolVersion,
        int DevicePort,
        int MinimumApiLevel,
        int MaximumValidatedApiLevel,
        int TimeoutSeconds,
        bool KeepApp,
        string ArtifactResultsDirectory);

    private static int Main(string[] args)
    {
        string? modulePath = null;
        string hdc = "hdc";
        string? device = null;
        bool dryRun = false;
        bool check = false;
        for (int i = 0; i < args.Length; i++)
        {
            string arg = args[i];
            string? next = i + 1 < args.Length ? args[i + 1] : null;
            switch (arg)
            {
                case "--module" when next != null:
                    modulePath = next;
                    i++;
                    break;
                case "--hdc" when next != null:
                    hdc = next;
                    i++;
                    break;
                case "--device" when next != null:
                    device = next;
                    i++;
                    break;
                case "--dry-run":
                    dryRun = true;
                    break;
                case "--check":
                    check = true;
                    break;
                case "-h":
                case "--help":
                    Console.WriteLine("usage: Microsoft.OpenHarmony.TestHost --module <openharmony-testmodule.json> [--hdc <path>] [--device <serial>] [--check] [--dry-run]");
                    return 0;
                default:
                    Console.Error.WriteLine($"unknown argument: {arg}");
                    return 2;
            }
        }
        if (string.IsNullOrEmpty(modulePath) || !File.Exists(modulePath))
        {
            Console.Error.WriteLine($"test module manifest not found: {modulePath ?? "(missing)"}");
            return 2;
        }

        TestModule? module;
        try
        {
            JsonDocument document = JsonDocument.Parse(File.ReadAllText(modulePath));
            JsonElement root = document.RootElement;
            if (root.GetProperty("schema").GetInt32() != 1)
            {
                Console.Error.WriteLine("unsupported test module manifest schema");
                return 2;
            }
            module = new TestModule(
                root.GetProperty("testAssembly").GetString() ?? string.Empty,
                root.GetProperty("hapPath").GetString() ?? string.Empty,
                root.GetProperty("packageId").GetString() ?? string.Empty,
                root.GetProperty("abilityName").GetString() ?? "EntryAbility",
                root.GetProperty("framework").GetString() ?? string.Empty,
                root.GetProperty("protocolVersion").GetString() ?? string.Empty,
                root.GetProperty("devicePort").GetInt32(),
                root.GetProperty("minimumApiLevel").GetInt32(),
                root.GetProperty("maximumValidatedApiLevel").GetInt32(),
                root.GetProperty("timeoutSeconds").GetInt32(),
                root.GetProperty("keepApp").GetBoolean(),
                root.GetProperty("artifactResultsDirectory").GetString() ?? string.Empty);
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"invalid test module manifest: {ex.Message}");
            return 2;
        }

        if (string.IsNullOrEmpty(module.TestAssembly) ||
            (module.Framework != "xunit" && module.Framework != "xunit-v3") ||
            module.DevicePort <= 0 || module.DevicePort > 65535 ||
            module.MinimumApiLevel <= 0 || module.MaximumValidatedApiLevel < module.MinimumApiLevel)
        {
            Console.Error.WriteLine("test module manifest failed validation");
            return 2;
        }
        if (check)
        {
            Console.WriteLine($"[testhost] manifest OK: {module.TestAssembly} ({module.Framework}, port {module.DevicePort}, API {module.MinimumApiLevel}..{module.MaximumValidatedApiLevel})");
            return 0;
        }
        if (string.IsNullOrEmpty(module.HapPath))
        {
            Console.Error.WriteLine("test module manifest has no hapPath; publish the test project with OpenHarmonyHapPackage=true");
            return 2;
        }

        List<string> Prefix(string command) =>
            device is null
                ? new List<string> { hdc, command }
                : new List<string> { hdc, "-t", device, command };

        List<List<string>> commands =
        [
            [.. Prefix("install"), "-r", module.HapPath],
            [.. Prefix("shell"), "aa", "start", "-a", module.AbilityName, "-b", module.PackageId],
        ];
        foreach (List<string> command in commands)
        {
            Console.WriteLine("[testhost] " + string.Join(" ", command.Select(Quote)));
            if (dryRun)
            {
                continue;
            }
            var info = new ProcessStartInfo(command[0])
            {
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
            };
            foreach (string arg in command.Skip(1))
            {
                info.ArgumentList.Add(arg);
            }
            using Process? process = Process.Start(info);
            if (process is null)
            {
                Console.Error.WriteLine($"failed to start {command[0]}");
                return 3;
            }
            string output = process.StandardOutput.ReadToEnd();
            string error = process.StandardError.ReadToEnd();
            process.WaitForExit();
            if (output.Length > 0)
            {
                Console.Write(output);
            }
            if (error.Length > 0)
            {
                Console.Error.Write(error);
            }
            if (process.ExitCode != 0)
            {
                Console.Error.WriteLine($"[testhost] {command[0]} {command[1]} failed with exit {process.ExitCode}");
                return process.ExitCode;
            }
        }
        Console.WriteLine($"[testhost] started {module.TestAssembly} on device port {module.DevicePort} (timeout {module.TimeoutSeconds}s)");
        return 0;
    }

    private static string Quote(string value) =>
        value.Contains(' ') ? "\"" + value.Replace("\"", "\\\"") + "\"" : value;
}
