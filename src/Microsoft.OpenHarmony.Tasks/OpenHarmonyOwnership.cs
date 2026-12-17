using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

namespace Microsoft.OpenHarmony.Tasks
{
    /// <summary>
    /// Writes a content-addressed ownership manifest for every file the HAP packaging targets
    /// create. Clean uses it to remove only unmodified SDK-owned files.
    /// </summary>
    public sealed class OpenHarmonyWriteOwnershipManifest : Task
    {
        [Required]
        public string ManifestPath { get; set; } = string.Empty;

        [Required]
        public string BaseDirectory { get; set; } = string.Empty;

        public ITaskItem[] Files { get; set; } = Array.Empty<ITaskItem>();

        [Output]
        public int FileCount { get; set; }

        public override bool Execute()
        {
            string baseDir = Path.GetFullPath(BaseDirectory).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            var entries = new SortedDictionary<string, string>(StringComparer.Ordinal);
            foreach (ITaskItem item in Files ?? Array.Empty<ITaskItem>())
            {
                string path = item.ItemSpec;
                if (!Path.IsPathRooted(path))
                {
                    path = Path.Combine(baseDir, path);
                }
                path = Path.GetFullPath(path);
                if (!File.Exists(path))
                {
                    continue;
                }
                string relative = GetRelativePath(baseDir, path).Replace('\\', '/');
                entries[relative] = OpenHarmonyValidateHapStage.Sha256Hex(path);
            }
            Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(ManifestPath)) ?? ".");
            var builder = new StringBuilder();
            builder.Append("{\"schema\":1,\"files\":[");
            bool first = true;
            foreach (KeyValuePair<string, string> entry in entries)
            {
                if (!first)
                {
                    builder.Append(',');
                }
                first = false;
                builder.Append("{\"path\":\"").Append(Escape(entry.Key))
                    .Append("\",\"sha256\":\"").Append(entry.Value).Append("\"}");
            }
            builder.Append("]}");
            File.WriteAllText(ManifestPath, builder.ToString(), new UTF8Encoding(false));
            FileCount = entries.Count;
            Log.LogMessage(MessageImportance.Low,
                "OpenHarmony: wrote ownership manifest {0} ({1} files)", ManifestPath, FileCount);
            return true;
        }

        private static string GetRelativePath(string root, string path)
        {
            string normalizedRoot = root.EndsWith(Path.DirectorySeparatorChar.ToString(), StringComparison.Ordinal)
                ? root
                : root + Path.DirectorySeparatorChar;
            return path.StartsWith(normalizedRoot, StringComparison.Ordinal)
                ? path.Substring(normalizedRoot.Length)
                : path;
        }

        private static string Escape(string value)
        {
            return value.Replace("\\", "\\\\").Replace("\"", "\\\"");
        }
    }

    /// <summary>
    /// Removes the files recorded in the ownership manifest whose content still matches the
    /// recorded SHA-256. Modified or missing files are left untouched; the manifest is removed
    /// once clean finishes.
    /// </summary>
    public sealed class OpenHarmonyCleanOwnedFiles : Task
    {
        [Required]
        public string ManifestPath { get; set; } = string.Empty;

        [Required]
        public string BaseDirectory { get; set; } = string.Empty;

        [Output]
        public int RemovedFiles { get; set; }

        [Output]
        public int KeptFiles { get; set; }

        public override bool Execute()
        {
            if (string.IsNullOrEmpty(ManifestPath) || !File.Exists(ManifestPath))
            {
                return true;
            }
            string baseDir = Path.GetFullPath(BaseDirectory).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
            string json = File.ReadAllText(ManifestPath);
            MatchCollection matches = Regex.Matches(json,
                "\\{\"path\":\"((?:[^\"\\\\]|\\\\.)*)\",\"sha256\":\"([0-9a-f]{64})\"\\}");
            RemovedFiles = 0;
            KeptFiles = 0;
            var removedDirectories = new HashSet<string>(StringComparer.Ordinal);
            foreach (Match match in matches)
            {
                string relative = Unescape(match.Groups[1].Value);
                string expected = match.Groups[2].Value;
                string full = Path.GetFullPath(Path.Combine(baseDir, relative));
                if (!full.StartsWith(baseDir + Path.DirectorySeparatorChar, StringComparison.Ordinal) &&
                    !string.Equals(full, baseDir, StringComparison.Ordinal))
                {
                    Log.LogWarning("OpenHarmony ownership manifest contains a path outside the project: {0}", relative);
                    KeptFiles++;
                    continue;
                }
                if (!File.Exists(full))
                {
                    continue;
                }
                string actual = OpenHarmonyValidateHapStage.Sha256Hex(full);
                if (string.Equals(actual, expected, StringComparison.Ordinal))
                {
                    File.Delete(full);
                    RemovedFiles++;
                    string? dir = Path.GetDirectoryName(full);
                    while (!string.IsNullOrEmpty(dir) &&
                           dir.Length > baseDir.Length &&
                           dir.StartsWith(baseDir + Path.DirectorySeparatorChar, StringComparison.Ordinal))
                    {
                        removedDirectories.Add(dir);
                        dir = Path.GetDirectoryName(dir);
                    }
                }
                else
                {
                    KeptFiles++;
                    Log.LogWarning("OpenHarmony clean: keeping modified SDK-generated file {0}", relative);
                }
            }
            File.Delete(ManifestPath);
            foreach (string dir in removedDirectories.OrderByDescending(d => d.Length))
            {
                if (Directory.Exists(dir) && Directory.GetFileSystemEntries(dir).Length == 0)
                {
                    Directory.Delete(dir);
                }
            }
            Log.LogMessage(MessageImportance.High,
                "OpenHarmony: clean removed {0} owned file(s), kept {1} modified file(s)", RemovedFiles, KeptFiles);
            return true;
        }

        private static string Unescape(string value)
        {
            return value.Replace("\\\\", "\\").Replace("\\\"", "\"");
        }
    }
}
