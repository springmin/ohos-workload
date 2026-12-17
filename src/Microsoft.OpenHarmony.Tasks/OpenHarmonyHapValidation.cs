using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

namespace Microsoft.OpenHarmony.Tasks
{
    /// <summary>
    /// Validates the staged HAP tree before the packing tool runs. The checks mirror the static
    /// assertions of scripts/verify-kit.sh so a malformed HAP fails the build instead of the
    /// device: shell/resources.index presence, module identity fields, deterministic payload
    /// marker consistency, runtime-mode flavor separation, AOT entry export, ICU assets and
    /// per-ELF signatures under libs/&lt;abi&gt;/.
    /// </summary>
    public sealed class OpenHarmonyValidateHapStage : Task
    {
        [Required]
        public string StageDirectory { get; set; } = string.Empty;

        [Required]
        public string BundleName { get; set; } = string.Empty;

        [Required]
        public string AssemblyFileName { get; set; } = string.Empty;

        public string Abi { get; set; } = "arm64-v8a";

        public string RuntimeMode { get; set; } = "jit";

        public bool PayloadInLibs { get; set; } = true;

        public bool PayloadZip { get; set; } = true;

        public bool ExpectedIcuAssets { get; set; }

        public string MinApiVersion { get; set; } = string.Empty;

        public override bool Execute()
        {
            if (string.IsNullOrEmpty(StageDirectory) || !Directory.Exists(StageDirectory))
            {
                Log.LogError("OpenHarmony HAP stage directory was not found: {0}", StageDirectory);
                return false;
            }

            bool ok = true;
            string modulesAbc = Path.Combine(StageDirectory, "ets", "modules.abc");
            if (!File.Exists(modulesAbc) || new FileInfo(modulesAbc).Length == 0)
            {
                Log.LogError("OpenHarmony HAP stage has no ets/modules.abc shell");
                ok = false;
            }
            else
            {
                byte[] header = ReadPrefix(modulesAbc, 16);
                if (header.Length < 16 || Encoding.ASCII.GetString(header, 0, 5) != "PANDA")
                {
                    Log.LogError("OpenHarmony HAP shell ets/modules.abc is not a PANDA abc file");
                    ok = false;
                }
            }

            string index = Path.Combine(StageDirectory, "resources.index");
            if (!File.Exists(index))
            {
                index = Path.Combine(StageDirectory, "res-index", "resources.index");
            }
            if (!File.Exists(index))
            {
                Log.LogError("OpenHarmony HAP stage has no resources.index (run restool before packing)");
                ok = false;
            }
            else
            {
                byte[] prefix = ReadPrefix(index, 9);
                if (prefix.Length < 9 || Encoding.ASCII.GetString(prefix) != "RestoolV2")
                {
                    Log.LogError("OpenHarmony HAP resources.index is not RestoolV2 (minAPIVersion below the API 20 floor)");
                    ok = false;
                }
            }

            ok = ValidateModuleJson() && ok;

            string libsRelative = "libs/" + Abi;
            string libsDir = Path.Combine(StageDirectory, "libs", Abi);
            if (!Directory.Exists(libsDir))
            {
                Log.LogError("OpenHarmony HAP stage has no {0} directory", libsRelative);
                return false;
            }

            string[] libFiles = Directory.GetFiles(libsDir, "*", SearchOption.AllDirectories)
                .OrderBy(p => p, StringComparer.Ordinal)
                .ToArray();
            foreach (string file in libFiles)
            {
                string relative = ToRelative(StageDirectory, file);
                byte[] magic = ReadPrefix(file, 4);
                bool isElf = magic.Length == 4 && magic[0] == 0x7f && magic[1] == (byte)'E' &&
                    magic[2] == (byte)'L' && magic[3] == (byte)'F';
                if (!isElf)
                {
                    continue;
                }
                if (!ElfInspect.IsLittleEndian64(file))
                {
                    Log.LogError("OpenHarmony HAP library {0} is not a little-endian ELF64 file", relative);
                    ok = false;
                    continue;
                }
                if (!ElfInspect.HasSection(file, ".codesign"))
                {
                    Log.LogError("OpenHarmony HAP library {0} has no .codesign signature section", relative);
                    ok = false;
                }
            }

            string host = Path.Combine(libsDir, "libopenharmonyhost.so");
            if (!File.Exists(host))
            {
                Log.LogError("OpenHarmony HAP stage has no {0}/libopenharmonyhost.so", libsRelative);
                ok = false;
            }
            if (!File.Exists(Path.Combine(libsDir, "libc++_shared.so")))
            {
                Log.LogError("OpenHarmony HAP stage has no {0}/libc++_shared.so", libsRelative);
                ok = false;
            }

            string mode = string.IsNullOrEmpty(RuntimeMode) ? "jit" : RuntimeMode.Trim();
            if (mode != "jit" && mode != "aot" && mode != "interp")
            {
                Log.LogError("OpenHarmony HAP runtime mode '{0}' is not jit, aot or interp", RuntimeMode);
                ok = false;
            }

            ok = ValidatePayload(libsDir, libsRelative, mode) && ok;
            ok = ValidateIcuAssets(libsDir, libsRelative) && ok;

            if (ok)
            {
                Log.LogMessage(MessageImportance.High,
                    "OpenHarmony: HAP stage validation OK ({0} libs files, mode={1}, payloadInLibs={2}, icu={3})",
                    libFiles.Length, mode, PayloadInLibs, ExpectedIcuAssets);
            }
            return ok;
        }

        private bool ValidateModuleJson()
        {
            string path = Path.Combine(StageDirectory, "module.json");
            if (!File.Exists(path))
            {
                Log.LogError("OpenHarmony HAP stage has no module.json");
                return false;
            }
            string json = File.ReadAllText(path);
            bool ok = true;
            if (!Regex.IsMatch(json, "\"bundleName\"\\s*:\\s*\"" + Regex.Escape(BundleName ?? string.Empty) + "\""))
            {
                Log.LogError("OpenHarmony HAP module.json bundleName does not match '{0}'", BundleName);
                ok = false;
            }
            if (!Regex.IsMatch(json, "\"labelId\"\\s*:\\s*[1-9][0-9]*") ||
                !Regex.IsMatch(json, "\"iconId\"\\s*:\\s*[1-9][0-9]*"))
            {
                Log.LogError("OpenHarmony HAP module.json is missing restool's resolved app.labelId/iconId fields");
                ok = false;
            }
            if (!string.IsNullOrEmpty(MinApiVersion))
            {
                Match min = Regex.Match(json, "\"minAPIVersion\"\\s*:\\s*([0-9]+)");
                if (!min.Success || min.Groups[1].Value != MinApiVersion.Trim())
                {
                    Log.LogError("OpenHarmony HAP module.json minAPIVersion does not match '{0}'", MinApiVersion);
                    ok = false;
                }
            }
            return ok;
        }

        private bool ValidatePayload(string libsDir, string libsRelative, string mode)
        {
            bool ok = true;
            string markerPath = Path.Combine(libsDir, ".dotnet-payload.json");
            if (!PayloadInLibs)
            {
                return true;
            }
            if (!File.Exists(markerPath))
            {
                Log.LogError("OpenHarmony HAP stage has no {0}/.dotnet-payload.json payload marker", libsRelative);
                return false;
            }
            string marker = File.ReadAllText(markerPath);
            string assembly = JsonString(marker, "assembly");
            string declaredText = JsonNumber(marker, "entries");
            string payloadEntriesText = JsonNumber(marker, "payloadEntries");
            string zipEntriesText = JsonNumber(marker, "zipEntries");
            string zipSha = JsonString(marker, "zipSha256");
            int declared;
            if (string.IsNullOrEmpty(assembly) || !int.TryParse(declaredText, out declared) || declared <= 0)
            {
                Log.LogError("OpenHarmony HAP payload marker is malformed: {0}", markerPath);
                return false;
            }
            if (!string.Equals(assembly, AssemblyFileName, StringComparison.Ordinal))
            {
                Log.LogError("OpenHarmony HAP payload marker assembly '{0}' does not match '{1}'", assembly, AssemblyFileName);
                ok = false;
            }
            int actualEntries = Directory.GetFiles(libsDir, "*", SearchOption.AllDirectories).Length - 1;
            if (declared != actualEntries)
            {
                Log.LogError("OpenHarmony HAP payload marker entries={0} does not match {1} files (excluding marker)",
                    declared, actualEntries);
                ok = false;
            }

            string stem = Path.GetFileNameWithoutExtension(assembly);
            string aotLib = Path.Combine(libsDir, "lib" + stem + ".so");
            string coreclr = Path.Combine(libsDir, "libcoreclr.so");
            if (mode == "aot")
            {
                if (!File.Exists(aotLib) || new FileInfo(aotLib).Length == 0)
                {
                    Log.LogError("OpenHarmony AOT HAP is missing non-empty {0}/lib{1}.so", libsRelative, stem);
                    ok = false;
                }
                else if (!ElfInspect.HasDefinedDynamicSymbol(aotLib, "openharmony_app_main"))
                {
                    Log.LogError("OpenHarmony AOT HAP library {0}/lib{1}.so has no openharmony_app_main export",
                        libsRelative, stem);
                    ok = false;
                }
                if (File.Exists(coreclr))
                {
                    Log.LogError("OpenHarmony AOT HAP carries {0}/libcoreclr.so; AOT and JIT flavors must not mix",
                        libsRelative);
                    ok = false;
                }
            }
            else
            {
                if (!File.Exists(Path.Combine(libsDir, assembly)))
                {
                    Log.LogError("OpenHarmony JIT HAP is missing the entry assembly {0}/{1}", libsRelative, assembly);
                    ok = false;
                }
                if (File.Exists(aotLib) && ElfInspect.HasDefinedDynamicSymbol(aotLib, "openharmony_app_main"))
                {
                    Log.LogError("OpenHarmony {0} HAP carries the NativeAOT library {1}/lib{2}.so; flavors must not mix",
                        mode, libsRelative, stem);
                    ok = false;
                }
                if (mode == "interp" && !File.Exists(Path.Combine(libsDir, "libclrinterpreter.so")))
                {
                    Log.LogError("OpenHarmony interp HAP is missing {0}/libclrinterpreter.so", libsRelative);
                    ok = false;
                }
            }

            if (PayloadZip)
            {
                string zipPath = Path.Combine(StageDirectory, "resources", "rawfile", "dotnet.zip");
                if (!File.Exists(zipPath))
                {
                    Log.LogError("OpenHarmony HAP payload zip fallback is missing: {0}", zipPath);
                    ok = false;
                }
                else
                {
                    try
                    {
                        using (var archive = new ZipArchive(File.OpenRead(zipPath), ZipArchiveMode.Read))
                        {
                            foreach (var entry in archive.Entries)
                            {
                                if (entry.FullName.EndsWith(".so", StringComparison.OrdinalIgnoreCase))
                                {
                                    Log.LogError("OpenHarmony dotnet.zip carries an unsigned ELF duplicate: {0}",
                                        entry.FullName);
                                    ok = false;
                                }
                            }
                            int zipCount = archive.Entries.Count;
                            if (!string.IsNullOrEmpty(zipEntriesText) &&
                                zipEntriesText != "0" &&
                                int.TryParse(zipEntriesText, out int expectedZip) &&
                                zipCount != expectedZip)
                            {
                                Log.LogError("OpenHarmony payload marker zipEntries={0} does not match dotnet.zip entry count {1}",
                                    expectedZip, zipCount);
                                ok = false;
                            }
                        }
                        if (!string.IsNullOrEmpty(zipSha))
                        {
                            string actualSha = Sha256Hex(zipPath);
                            if (!string.Equals(actualSha, zipSha, StringComparison.OrdinalIgnoreCase))
                            {
                                Log.LogError("OpenHarmony payload marker zipSha256 does not match dotnet.zip bytes");
                                ok = false;
                            }
                        }
                    }
                    catch (Exception ex)
                    {
                        Log.LogError("OpenHarmony dotnet.zip cannot be read: {0}", ex.Message);
                        ok = false;
                    }
                }
            }
            else if (!string.IsNullOrEmpty(zipEntriesText) && zipEntriesText != "0")
            {
                Log.LogError("OpenHarmony payload marker declares zip entries while OpenHarmonyHapPayloadZip=false");
                ok = false;
            }
            return ok;
        }

        private bool ValidateIcuAssets(string libsDir, string libsRelative)
        {
            if (!ExpectedIcuAssets)
            {
                return true;
            }
            bool ok = true;
            foreach (string name in new[] { "libhmicuuc.z.so", "libhmicui18n.z.so" })
            {
                string file = Path.Combine(libsDir, name);
                if (!File.Exists(file))
                {
                    Log.LogError("OpenHarmony HAP stage is missing ICU library {0}/{1}", libsRelative, name);
                    ok = false;
                }
                else if (!ElfInspect.HasSection(file, ".codesign"))
                {
                    Log.LogError("OpenHarmony ICU library {0}/{1} has no .codesign signature section", libsRelative, name);
                    ok = false;
                }
            }
            string rawIcu = Path.Combine(StageDirectory, "resources", "rawfile", "icu");
            if (!Directory.Exists(rawIcu) ||
                Directory.GetFiles(rawIcu, "icudt*.dat").Length == 0)
            {
                Log.LogError("OpenHarmony HAP stage is missing resources/rawfile/icu/icudt*.dat");
                ok = false;
            }
            return ok;
        }

        internal static string JsonString(string json, string name)
        {
            Match match = Regex.Match(json, "\"" + Regex.Escape(name) + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
            return match.Success ? Regex.Unescape(match.Groups[1].Value) : string.Empty;
        }

        internal static string JsonNumber(string json, string name)
        {
            Match match = Regex.Match(json, "\"" + Regex.Escape(name) + "\"\\s*:\\s*([0-9]+)");
            return match.Success ? match.Groups[1].Value : string.Empty;
        }

        internal static byte[] ReadPrefix(string path, int count)
        {
            using (var stream = File.OpenRead(path))
            {
                byte[] buffer = new byte[count];
                int read = stream.Read(buffer, 0, count);
                if (read == count)
                {
                    return buffer;
                }
                var copy = new byte[read];
                Array.Copy(buffer, copy, read);
                return copy;
            }
        }

        internal static string ToRelative(string root, string path)
        {
            return path.Substring(root.Length).TrimStart(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar)
                .Replace('\\', '/');
        }

        internal static string Sha256Hex(string path)
        {
            using (var stream = File.OpenRead(path))
            using (var sha = SHA256.Create())
            {
                var builder = new StringBuilder();
                foreach (byte b in sha.ComputeHash(stream))
                {
                    builder.Append(b.ToString("x2"));
                }
                return builder.ToString();
            }
        }
    }

    internal static class ElfInspect
    {
        internal static bool IsLittleEndian64(string path)
        {
            byte[] prefix = OpenHarmonyValidateHapStage.ReadPrefix(path, 6);
            return prefix.Length >= 6 && prefix[0] == 0x7f && prefix[1] == (byte)'E' &&
                prefix[2] == (byte)'L' && prefix[3] == (byte)'F' && prefix[4] == 2 && prefix[5] == 1;
        }

        internal static bool HasSection(string path, string sectionName)
        {
            byte[] bytes = File.ReadAllBytes(path);
            if (!TryReadSections(bytes, out ulong sectionOffset, out ushort entrySize, out ushort count,
                    out uint namesIndex))
            {
                return false;
            }
            if (namesIndex >= count)
            {
                return false;
            }
            ulong namesHeader = sectionOffset + (ulong)namesIndex * entrySize;
            if (!HasRange(bytes, namesHeader, 64))
            {
                return false;
            }
            ulong namesOffset = ReadUInt64(bytes, (int)namesHeader + 24);
            ulong namesSize = ReadUInt64(bytes, (int)namesHeader + 32);
            if (!HasRange(bytes, namesOffset, namesSize))
            {
                return false;
            }
            for (int i = 0; i < count; i++)
            {
                ulong header = sectionOffset + (ulong)i * entrySize;
                if (!HasRange(bytes, header, 64))
                {
                    return false;
                }
                uint nameOffset = ReadUInt32(bytes, (int)header);
                if (ReadCString(bytes, (int)namesOffset, (int)(namesOffset + namesSize), nameOffset) == sectionName)
                {
                    return true;
                }
            }
            return false;
        }

        internal static bool HasDefinedDynamicSymbol(string path, string symbolName)
        {
            byte[] bytes = File.ReadAllBytes(path);
            if (!TryReadSections(bytes, out ulong sectionOffset, out ushort entrySize, out ushort count,
                    out uint namesIndex))
            {
                return false;
            }
            for (int i = 0; i < count; i++)
            {
                ulong header = sectionOffset + (ulong)i * entrySize;
                if (!HasRange(bytes, header, 64))
                {
                    return false;
                }
                uint type = ReadUInt32(bytes, (int)header + 4);
                if (type != 11 /* SHT_DYNSYM */)
                {
                    continue;
                }
                ulong offset = ReadUInt64(bytes, (int)header + 24);
                ulong size = ReadUInt64(bytes, (int)header + 32);
                uint link = ReadUInt32(bytes, (int)header + 40);
                ulong entsize = ReadUInt64(bytes, (int)header + 56);
                if (entsize == 0)
                {
                    entsize = 24;
                }
                if (link >= count || !HasRange(bytes, offset, size))
                {
                    return false;
                }
                ulong strHeader = sectionOffset + (ulong)link * entrySize;
                if (!HasRange(bytes, strHeader, 64))
                {
                    return false;
                }
                ulong strOffset = ReadUInt64(bytes, (int)strHeader + 24);
                ulong strSize = ReadUInt64(bytes, (int)strHeader + 32);
                if (!HasRange(bytes, strOffset, strSize))
                {
                    return false;
                }
                for (ulong at = offset; at + 24 <= offset + size; at += entsize)
                {
                    uint nameOffset = ReadUInt32(bytes, (int)at);
                    ushort shndx = ReadUInt16(bytes, (int)at + 6);
                    if (shndx != 0 &&
                        ReadCString(bytes, (int)strOffset, (int)(strOffset + strSize), nameOffset) == symbolName)
                    {
                        return true;
                    }
                }
            }
            return false;
        }

        private static bool TryReadSections(byte[] bytes, out ulong sectionOffset, out ushort entrySize,
            out ushort count, out uint namesIndex)
        {
            sectionOffset = 0;
            entrySize = 0;
            count = 0;
            namesIndex = 0;
            if (bytes.Length < 64 || bytes[0] != 0x7f || bytes[1] != (byte)'E' || bytes[2] != (byte)'L' ||
                bytes[3] != (byte)'F' || bytes[4] != 2 || bytes[5] != 1)
            {
                return false;
            }
            sectionOffset = ReadUInt64(bytes, 0x28);
            entrySize = ReadUInt16(bytes, 0x3a);
            count = ReadUInt16(bytes, 0x3c);
            namesIndex = ReadUInt16(bytes, 0x3e);
            return entrySize >= 64 && count > 0 && HasRange(bytes, sectionOffset, (ulong)entrySize * count);
        }

        private static bool HasRange(byte[] bytes, ulong offset, ulong size)
        {
            return offset <= (ulong)bytes.Length && size <= (ulong)bytes.Length - offset;
        }

        private static string ReadCString(byte[] bytes, int start, int end, uint offset)
        {
            long at = (long)start + offset;
            if (at < start || at >= end)
            {
                return string.Empty;
            }
            int limit = (int)at;
            while (limit < end && bytes[limit] != 0)
            {
                limit++;
            }
            return Encoding.UTF8.GetString(bytes, (int)at, limit - (int)at);
        }

        private static ushort ReadUInt16(byte[] bytes, int offset) =>
            (ushort)(bytes[offset] | (bytes[offset + 1] << 8));

        private static uint ReadUInt32(byte[] bytes, int offset) =>
            (uint)(bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24));

        private static ulong ReadUInt64(byte[] bytes, int offset) =>
            ReadUInt32(bytes, offset) | ((ulong)ReadUInt32(bytes, offset + 4) << 32);
    }
}
