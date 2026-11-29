// Licensed to the .NET Foundation under one or more agreements.
// The .NET Foundation licenses this file to you under the MIT license.

using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using Microsoft.Build.Framework;
using Microsoft.Build.Utilities;

namespace Microsoft.OpenHarmony.Tasks
{
    /// <summary>
    /// Validates the NativeAOT application library before a HAP is packed.
    ///
    /// A project-level bare LinkerArg replaces the SDK's native-library link
    /// arguments, so libSystem.Native.a is not linked: the app library then has
    /// undefined SystemNative_* symbols, the host cannot dlopen it, and the app
    /// silently falls back to the JIT route with no managed DLL to run. Parsing
    /// the ELF dynamic symbol table here makes that a build error.
    /// </summary>
    public sealed class OpenHarmonyValidateAotLibrary : Task
    {
        [Required]
        public string LibraryPath { get; set; } = string.Empty;

        public override bool Execute()
        {
            if (string.IsNullOrEmpty(LibraryPath) || !File.Exists(LibraryPath))
            {
                Log.LogError("OpenHarmony AOT app library was not found: {0}", LibraryPath);
                return false;
            }

            byte[] bytes = File.ReadAllBytes(LibraryPath);
            if (bytes.Length < 64 || bytes[0] != 0x7f || bytes[1] != (byte)'E' || bytes[2] != (byte)'L' || bytes[3] != (byte)'F')
            {
                Log.LogError("OpenHarmony AOT app library is not an ELF file: {0}", LibraryPath);
                return false;
            }
            if (bytes[4] != 2 || bytes[5] != 1)
            {
                // Only the arm64 little-endian HAP payload is supported.
                Log.LogError("OpenHarmony AOT app library is not a little-endian ELF64 file: {0}", LibraryPath);
                return false;
            }

            ulong sectionOffset = ReadUInt64(bytes, 0x28);
            ushort sectionEntrySize = ReadUInt16(bytes, 0x3a);
            ushort sectionCount = ReadUInt16(bytes, 0x3c);
            if (sectionEntrySize < 64 || sectionCount == 0 || sectionOffset > (ulong)bytes.Length)
            {
                Log.LogError("OpenHarmony AOT app library has no readable section table: {0}", LibraryPath);
                return false;
            }

            int dynsymOffset = -1;
            int dynsymSize = -1;
            int dynsymEntrySize = -1;
            int dynsymLink = -1;
            var sectionOffsets = new ulong[sectionCount];
            var sectionSizes = new ulong[sectionCount];
            var sectionTypes = new uint[sectionCount];
            var sectionLinks = new uint[sectionCount];
            var sectionEntrySizes = new ulong[sectionCount];

            for (int i = 0; i < sectionCount; i++)
            {
                ulong header = sectionOffset + (ulong)(i * sectionEntrySize);
                if (header + 64 > (ulong)bytes.Length)
                {
                    Log.LogError("OpenHarmony AOT app library section table is truncated: {0}", LibraryPath);
                    return false;
                }

                uint type = ReadUInt32(bytes, (int)header + 4);
                ulong offset = ReadUInt64(bytes, (int)header + 24);
                ulong size = ReadUInt64(bytes, (int)header + 32);
                uint link = ReadUInt32(bytes, (int)header + 40);
                ulong entrySize = ReadUInt64(bytes, (int)header + 56);
                sectionOffsets[i] = offset;
                sectionSizes[i] = size;
                sectionTypes[i] = type;
                sectionLinks[i] = link;
                sectionEntrySizes[i] = entrySize;

                if (type == 11 /* SHT_DYNSYM */ && offset < (ulong)bytes.Length)
                {
                    dynsymOffset = (int)offset;
                    dynsymSize = (int)Math.Min(size, (ulong)(bytes.Length - dynsymOffset));
                    dynsymEntrySize = entrySize == 0 ? 24 : (int)entrySize;
                    dynsymLink = (int)link;
                }
            }

            if (dynsymOffset < 0 || dynsymLink < 0 || dynsymLink >= sectionCount || dynsymEntrySize < 24)
            {
                Log.LogError("OpenHarmony AOT app library has no dynamic symbol table: {0}", LibraryPath);
                return false;
            }

            ulong stringOffset = sectionOffsets[dynsymLink];
            ulong stringSize = sectionSizes[dynsymLink];
            if (stringOffset >= (ulong)bytes.Length)
            {
                Log.LogError("OpenHarmony AOT app library has no dynamic string table: {0}", LibraryPath);
                return false;
            }
            int stringEnd = (int)Math.Min((ulong)bytes.Length, stringOffset + stringSize);
            int stringStart = (int)stringOffset;

            bool hasEntryPoint = false;
            var missingNative = new List<string>();
            for (int offset = dynsymOffset; offset + dynsymEntrySize <= dynsymOffset + dynsymSize; offset += dynsymEntrySize)
            {
                uint nameOffset = ReadUInt32(bytes, offset);
                ushort sectionIndex = ReadUInt16(bytes, offset + 6);
                string name = ReadString(bytes, stringStart, stringEnd, nameOffset);
                if (name.Length == 0)
                {
                    continue;
                }

                if (sectionIndex == 0 && name.StartsWith("SystemNative_", StringComparison.Ordinal))
                {
                    missingNative.Add(name);
                }
                else if (sectionIndex != 0 && name == "openharmony_app_main")
                {
                    hasEntryPoint = true;
                }
            }

            if (missingNative.Count > 0)
            {
                Log.LogError(
                    "OpenHarmony AOT app library has undefined runtime native symbols ({0}): {1}. " +
                    "A project-level bare LinkerArg replaces the SDK's native-library link arguments; " +
                    "remove it or use ExtraLinkerArg.",
                    missingNative.Count,
                    string.Join(", ", missingNative));
                return false;
            }
            if (!hasEntryPoint)
            {
                Log.LogError(
                    "OpenHarmony AOT app library has no openharmony_app_main export: {0}",
                    LibraryPath);
                return false;
            }

            Log.LogMessage(MessageImportance.High,
                "OpenHarmony: AOT app library OK ({0}, no undefined SystemNative_*, openharmony_app_main export)",
                Path.GetFileName(LibraryPath));
            return true;
        }

        private static ushort ReadUInt16(byte[] bytes, int offset)
        {
            return (ushort)(bytes[offset] | (bytes[offset + 1] << 8));
        }

        private static uint ReadUInt32(byte[] bytes, int offset)
        {
            return (uint)(bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16) | (bytes[offset + 3] << 24));
        }

        private static ulong ReadUInt64(byte[] bytes, int offset)
        {
            return ReadUInt32(bytes, offset) | ((ulong)ReadUInt32(bytes, offset + 4) << 32);
        }

        private static string ReadString(byte[] bytes, int start, int end, uint offset)
        {
            int at = start + (int)offset;
            if (at < start || at >= end)
            {
                return string.Empty;
            }
            int limit = at;
            while (limit < end && bytes[limit] != 0)
            {
                limit++;
            }
            return Encoding.UTF8.GetString(bytes, at, limit - at);
        }
    }
}
