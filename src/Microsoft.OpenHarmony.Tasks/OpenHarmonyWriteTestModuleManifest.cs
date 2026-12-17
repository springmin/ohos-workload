using System;
using System.IO;
using System.Text;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

namespace Microsoft.OpenHarmony.Tasks
{
    /// <summary>
    /// Writes the workload's OpenHarmony test-module manifest, the input consumed by the
    /// Microsoft.Testing.Platform test host proxy. The manifest stays in the workload layer so
    /// the generic SDK/VSTest paths are not modified.
    /// </summary>
    public sealed class OpenHarmonyWriteTestModuleManifest : Task
    {
        [Required]
        public string OutputPath { get; set; } = string.Empty;

        [Required]
        public string TestAssembly { get; set; } = string.Empty;

        public string HapPath { get; set; } = string.Empty;
        public string PackageId { get; set; } = string.Empty;
        public string AbilityName { get; set; } = "EntryAbility";
        public string Framework { get; set; } = "xunit-v3";
        public string ProtocolVersion { get; set; } = "1.0";
        public int DevicePort { get; set; } = 27183;
        public int MinimumApiLevel { get; set; } = 20;
        public int MaximumValidatedApiLevel { get; set; } = 26;
        public int TimeoutSeconds { get; set; } = 1800;
        public bool KeepApp { get; set; }
        public string ArtifactResultsDirectory { get; set; } = string.Empty;

        [Output]
        public string GeneratedFile { get; set; } = string.Empty;

        public override bool Execute()
        {
            if (string.IsNullOrEmpty(OutputPath))
            {
                Log.LogError("OpenHarmony test module manifest path is empty");
                return false;
            }
            if (string.IsNullOrEmpty(TestAssembly))
            {
                Log.LogError("OpenHarmony test module manifest requires TestAssembly");
                return false;
            }
            if (DevicePort <= 0 || DevicePort > 65535)
            {
                Log.LogError("OpenHarmonyTestDevicePort must be a valid TCP port (1-65535), got {0}", DevicePort);
                return false;
            }
            if (MinimumApiLevel <= 0 || MaximumValidatedApiLevel < MinimumApiLevel)
            {
                Log.LogError("OpenHarmony test API range is invalid: {0}..{1}",
                    MinimumApiLevel, MaximumValidatedApiLevel);
                return false;
            }
            string framework = (Framework ?? string.Empty).Trim().ToLowerInvariant();
            if (framework != "xunit" && framework != "xunit-v3")
            {
                Log.LogError("OpenHarmonyTestFramework must be xunit or xunit-v3, got '{0}'", Framework);
                return false;
            }

            var builder = new StringBuilder();
            builder.Append("{\"schema\":1");
            builder.Append(",\"testAssembly\":\"").Append(Escape(TestAssembly)).Append('"');
            builder.Append(",\"hapPath\":\"").Append(Escape(HapPath)).Append('"');
            builder.Append(",\"packageId\":\"").Append(Escape(PackageId)).Append('"');
            builder.Append(",\"abilityName\":\"").Append(Escape(AbilityName)).Append('"');
            builder.Append(",\"framework\":\"").Append(framework).Append('"');
            builder.Append(",\"protocolVersion\":\"").Append(Escape(ProtocolVersion)).Append('"');
            builder.Append(",\"devicePort\":").Append(DevicePort);
            builder.Append(",\"minimumApiLevel\":").Append(MinimumApiLevel);
            builder.Append(",\"maximumValidatedApiLevel\":").Append(MaximumValidatedApiLevel);
            builder.Append(",\"timeoutSeconds\":").Append(TimeoutSeconds);
            builder.Append(",\"keepApp\":").Append(KeepApp ? "true" : "false");
            builder.Append(",\"artifactResultsDirectory\":\"").Append(Escape(ArtifactResultsDirectory)).Append('"');
            builder.Append('}');
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(OutputPath)) ?? ".");
            File.WriteAllText(OutputPath, builder.ToString(), new UTF8Encoding(false));
            GeneratedFile = OutputPath;
            Log.LogMessage(MessageImportance.High,
                "OpenHarmony: wrote test module manifest {0} (framework={1}, port={2})",
                OutputPath, framework, DevicePort);
            return true;
        }

        private static string Escape(string value)
        {
            return (value ?? string.Empty).Replace("\\", "\\\\").Replace("\"", "\\\"");
        }
    }
}
