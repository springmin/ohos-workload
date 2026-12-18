// Workload-layer Microsoft.Testing.Platform test host for OpenHarmony device tests.
// Reads openharmony-testmodule.json, installs/starts the test HAP through hdc, forwards the
// device test host port and bridges the MTP test framework events to dotnet test.
// --check and --dry-run work without a device.
using System.Text.Json;
using Microsoft.Testing.Platform.Builder;
using Microsoft.Testing.Platform.Capabilities.TestFramework;

namespace Microsoft.OpenHarmony.TestHost;

internal sealed record TestModule(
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

internal sealed record ProxyArguments(
    string ModulePath,
    string? DeviceId,
    string HdcPath,
    int? LocalPort,
    bool ValidateModuleOnly,
    bool DryRun,
    bool Help,
    string[] PlatformArguments)
{
    public static ProxyArguments Parse(string[] args)
    {
        string? modulePath = null;
        string? deviceId = null;
        string hdcPath = "hdc";
        int? localPort = null;
        bool validateOnly = false;
        bool dryRun = false;
        bool help = false;
        var platformArguments = new List<string>();

        for (int index = 0; index < args.Length; index++)
        {
            string argument = args[index];
            if (TryReadValue(args, ref index, argument, "--module", out string? module))
            {
                modulePath = module;
            }
            else if (TryReadValue(args, ref index, argument, "--device", out string? device))
            {
                deviceId = device;
            }
            else if (TryReadValue(args, ref index, argument, "--hdc", out string? hdc))
            {
                hdcPath = hdc ?? "hdc";
            }
            else if (TryReadValue(args, ref index, argument, "--local-port", out string? portValue))
            {
                localPort = int.TryParse(portValue, out int port) && port is > 0 and <= 65535
                    ? port
                    : throw new ArgumentException("--local-port requires a valid TCP port.");
            }
            else if (argument == "--check")
            {
                validateOnly = true;
            }
            else if (argument == "--dry-run")
            {
                dryRun = true;
            }
            else if ((argument == "-h" || argument == "--help") && !args.Contains("--server", StringComparer.Ordinal))
            {
                help = true;
            }
            else
            {
                platformArguments.Add(argument);
            }
        }

        if (help)
        {
            return new ProxyArguments(modulePath ?? string.Empty, deviceId, hdcPath, localPort, false, false, true, platformArguments.ToArray());
        }

        if (string.IsNullOrWhiteSpace(modulePath))
        {
            throw new ArgumentException("The OpenHarmony test host requires --module <openharmony-testmodule.json>.");
        }

        return new ProxyArguments(modulePath, deviceId, hdcPath, localPort, validateOnly, dryRun, false, platformArguments.ToArray());
    }

    private static bool TryReadValue(string[] args, ref int index, string argument, string option, out string? value)
    {
        string prefix = option + "=";
        if (argument.StartsWith(prefix, StringComparison.Ordinal))
        {
            value = argument[prefix.Length..];
            return true;
        }

        if (argument == option)
        {
            if (++index >= args.Length || string.IsNullOrWhiteSpace(args[index]))
            {
                throw new ArgumentException($"{option} requires a value.");
            }

            value = args[index];
            return true;
        }

        value = null;
        return false;
    }
}

internal static class Program
{
    private const string Usage =
        "usage: Microsoft.OpenHarmony.TestHost --module <openharmony-testmodule.json> [--hdc <path>] [--device <serial>] [--local-port <port>] [--check] [--dry-run]";

    private static async Task<int> Main(string[] args)
    {
        try
        {
            ProxyArguments options = ProxyArguments.Parse(args);
            if (options.Help)
            {
                Console.WriteLine(Usage);
                return 0;
            }

            if (!File.Exists(options.ModulePath))
            {
                Console.Error.WriteLine($"test module manifest not found: {options.ModulePath}");
                return 2;
            }

            TestModule module;
            try
            {
                module = LoadModule(options.ModulePath);
            }
            catch (Exception ex)
            {
                Console.Error.WriteLine($"invalid test module manifest: {ex.Message}");
                return 2;
            }

            if (options.ValidateModuleOnly)
            {
                Console.WriteLine($"[testhost] manifest OK: {module.TestAssembly} ({module.Framework}, port {module.DevicePort}, API {module.MinimumApiLevel}..{module.MaximumValidatedApiLevel})");
                return 0;
            }

            if (string.IsNullOrEmpty(module.HapPath))
            {
                Console.Error.WriteLine("test module manifest has no hapPath; publish the test project with OpenHarmonyHapPackage=true");
                return 2;
            }

            if (options.DryRun)
            {
                PrintDryRun(module, options);
                return 0;
            }

            if (!File.Exists(module.HapPath))
            {
                Console.Error.WriteLine($"test module manifest references a missing HAP: {module.HapPath}");
                return 2;
            }

            ITestApplicationBuilder builder = await TestApplication.CreateBuilderAsync(options.PlatformArguments).ConfigureAwait(false);
            builder.RegisterTestFramework(
                _ => new TestFrameworkCapabilities(),
                (_, _) => new OpenHarmonyTestFramework(module, options));
            using ITestApplication application = await builder.BuildAsync().ConfigureAwait(false);
            return await application.RunAsync().ConfigureAwait(false);
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine($"OpenHarmony test host failed: {ex.Message}");
            return 1;
        }
    }

    private static TestModule LoadModule(string modulePath)
    {
        using JsonDocument document = JsonDocument.Parse(File.ReadAllText(modulePath));
        JsonElement root = document.RootElement;
        if (root.GetProperty("schema").GetInt32() != 1)
        {
            throw new InvalidDataException("unsupported test module manifest schema");
        }

        string hapPath = root.GetProperty("hapPath").GetString() ?? string.Empty;
        if (!string.IsNullOrWhiteSpace(hapPath) && !Path.IsPathRooted(hapPath))
        {
            string fromWorkingDirectory = Path.GetFullPath(hapPath);
            string manifestDirectory = Path.GetDirectoryName(Path.GetFullPath(modulePath)) ?? Directory.GetCurrentDirectory();
            string fromManifestDirectory = Path.GetFullPath(Path.Combine(manifestDirectory, hapPath));
            hapPath = File.Exists(fromWorkingDirectory) ? fromWorkingDirectory : fromManifestDirectory;
        }

        var module = new TestModule(
            root.GetProperty("testAssembly").GetString() ?? string.Empty,
            hapPath,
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

        if (string.IsNullOrEmpty(module.TestAssembly) ||
            (module.Framework != "xunit" && module.Framework != "xunit-v3") ||
            module.ProtocolVersion != Testing.Protocol.OpenHarmonyTestProtocol.Version ||
            module.DevicePort <= 0 || module.DevicePort > 65535 ||
            module.MinimumApiLevel <= 0 || module.MaximumValidatedApiLevel < module.MinimumApiLevel ||
            module.TimeoutSeconds <= 0)
        {
            throw new InvalidDataException("test module manifest failed validation");
        }

        return module;
    }

    private static void PrintDryRun(TestModule module, ProxyArguments options)
    {
        string devicePrefix = string.IsNullOrWhiteSpace(options.DeviceId) ? options.HdcPath : $"{options.HdcPath} -t {options.DeviceId}";
        Console.WriteLine($"[testhost] {devicePrefix} install -r {module.HapPath}");
        Console.WriteLine($"[testhost] {devicePrefix} fport tcp:<local> tcp:{module.DevicePort}");
        Console.WriteLine($"[testhost] {devicePrefix} shell aa force-stop {module.PackageId}");
        Console.WriteLine($"[testhost] {devicePrefix} shell aa start -a {module.AbilityName} -b {module.PackageId}");
        Console.WriteLine($"[testhost] started {module.TestAssembly} on device port {module.DevicePort} (timeout {module.TimeoutSeconds}s)");
    }
}
