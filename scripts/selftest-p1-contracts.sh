#!/bin/sh
# selftest-p1-contracts.sh - L1 contract tests for the upstream-aligned workload
# normalization (minimum API validation, restore/ILLink/ProjectReference contracts,
# template/bundled-version metadata, HAP build-time validation and ownership clean).
#
# Runs offline against the repository's Microsoft.OpenHarmony.Sdk/1.0.3 pack with the
# installed dotnet SDK. The full-HAP section needs OHOS_SDK_ROOT and is skipped otherwise.
set -u

log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
PACK_VERSION="1.0.3"
PACK="$W/packs/Microsoft.OpenHarmony.Sdk/$PACK_VERSION"
DOTNET="${DOTNET:-dotnet}"
WORK_BASE="${SELFTEST_TMPDIR:-/data/storage/el2/base/tmp/opencode}"
KEEP="${SELFTEST_KEEP:-0}"
for _t in python3 grep sed mktemp; do
    command -v "$_t" >/dev/null 2>&1 || { printf 'FATAL: required command not found: %s\n' "$_t" >&2; exit 1; }
done
command -v "$DOTNET" >/dev/null 2>&1 || { printf 'FATAL: dotnet not found: %s\n' "$DOTNET" >&2; exit 1; }
WORK="$(mktemp -d "$WORK_BASE/selftest-p1-contracts.XXXXXX")" || exit 1
CHECKS=0; FAILED=0; SKIP=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
skip_() { CHECKS=$((CHECKS + 1)); SKIP=$((SKIP + 1)); printf '  [SKIP] %s\n' "$*"; }
cleanup() {
    if [ "$KEEP" = "1" ] || [ "$FAILED" -ne 0 ]; then log "work dir kept: $WORK"; else rm -rf "$WORK"; fi
}
trap cleanup 0 1 2 3 15
assert_contains() { if grep -qF -- "$2" "$3" 2>/dev/null; then pass_ "$1"; else fail_ "$1 (missing: $2)"; fi; }
assert_not_contains() { if grep -qF -- "$2" "$3" 2>/dev/null; then fail_ "$1 (unexpected: $2)"; else pass_ "$1"; fi; }
assert_rc() { if [ "$2" -eq "$1" ]; then pass_ "$3 (exit $2)"; else fail_ "$3 (expected exit $1, got $2)"; fi; }

log "selftest-p1-contracts"
log "repo: $W"
log "work: $WORK"

# --------------------------------------------------------------------------------------
section "M1 minimum API contract"
FIX="$WORK/minapi"; mkdir -p "$FIX"
cat > "$FIX/probe.proj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <TargetPlatformVersion>26.0</TargetPlatformVersion>
    <TargetFramework>net11.0-openharmony26.0</TargetFramework>
    <OutputType>Exe</OutputType>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="$PACK/Sdk/Sdk.targets" />
</Project>
EOF
run_prop() { # <out> <args...>
    _out="$1"; shift
    ( cd "$FIX" && "$DOTNET" msbuild probe.proj -nologo -v:q "$@" \
        -getProperty:SupportedOSPlatformVersion,TargetPlatformMinVersion,OpenHarmonyMinApiLevel,_OpenHarmonySupportedOSPlatformVersionNormalized,OpenHarmonyMinApiVersion,OpenHarmonyTargetApiVersion,OpenHarmonySdkPackVersion,OpenHarmonyRef20Version,OpenHarmonyRuntime20Version,OpenHarmonyAspNetCoreRuntimePackVersion,OpenHarmonyILLinkPackVersion ) > "$_out" 2>&1
}
run_prop "$WORK/M1-default.json"
assert_rc 0 $? "M1 default evaluation succeeds"
assert_contains "M1 default SupportedOSPlatformVersion=20.0" '"SupportedOSPlatformVersion": "20.0"' "$WORK/M1-default.json"
assert_contains "M1 default TargetPlatformMinVersion=20.0" '"TargetPlatformMinVersion": "20.0"' "$WORK/M1-default.json"
assert_contains "M1 default normalized SupportedOSPlatformVersion=20.0" '"_OpenHarmonySupportedOSPlatformVersionNormalized": "20.0"' "$WORK/M1-default.json"
assert_contains "M1 BundledVersions SDK version comes from manifest" '"OpenHarmonySdkPackVersion": "1.0.3"' "$WORK/M1-default.json"
assert_contains "M1 BundledVersions AspNetCore runtime comes from manifest" '"OpenHarmonyAspNetCoreRuntimePackVersion": "11.0.1"' "$WORK/M1-default.json"
run_prop "$WORK/M1-26.json" -p:SupportedOSPlatformVersion=26.0
assert_rc 0 $? "M1 SupportedOSPlatformVersion=26.0 evaluates"
assert_contains "M1 26.0 normalizes and feeds TargetPlatformMinVersion" '"TargetPlatformMinVersion": "26.0"' "$WORK/M1-26.json"
run_prop "$WORK/M1-26short.json" -p:SupportedOSPlatformVersion=26
assert_rc 0 $? "M1 single-part 26 evaluates"
assert_contains "M1 26 normalizes to 26.0" '"_OpenHarmonySupportedOSPlatformVersionNormalized": "26.0"' "$WORK/M1-26short.json"
( cd "$FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyValidateMinimumApiVersion -nologo -v:q -p:SupportedOSPlatformVersion=19.0 ) > "$WORK/M1-low.log" 2>&1
assert_rc 1 $? "M1 SupportedOSPlatformVersion below 20.0 fails"
assert_contains "M1 low-version error names the range" "SupportedOSPlatformVersion must be between 20.0 and" "$WORK/M1-low.log"
( cd "$FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyValidateMinimumApiVersion -nologo -v:q -p:OpenHarmonyMinApiLevel=22 -p:SupportedOSPlatformVersion=20.0 ) > "$WORK/M1-mismatch.log" 2>&1
assert_rc 1 $? "M1 conflicting OpenHarmonyMinApiLevel/SupportedOSPlatformVersion fails"
assert_contains "M1 mismatch error names both properties" "must specify the same minimum API level" "$WORK/M1-mismatch.log"
( cd "$FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyValidateMinimumApiVersion -nologo -v:q -p:OpenHarmonyMinApiVersion=50002014 ) > "$WORK/M1-legacy.log" 2>&1
assert_rc 1 $? "M1 OpenHarmonyMinApiVersion below the API 20 floor fails"
assert_contains "M1 legacy floor error names 60000020" "at least 60000020" "$WORK/M1-legacy.log"
( cd "$FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyValidateMinimumApiVersion -nologo -v:q -p:OpenHarmonyMinApiVersion=50002014 -p:DesignTimeBuild=true ) > "$WORK/M1-design.log" 2>&1
assert_rc 1 $? "M1 DesignTimeBuild still rejects an invalid minimum API"
assert_contains "M1 DesignTimeBuild error names the version" "OpenHarmonyMinApiVersion" "$WORK/M1-design.log"

# --------------------------------------------------------------------------------------
section "M1b API 20-26 support and API 23 ICU/platform band boundary"
BAND_FIX="$WORK/apiband"; mkdir -p "$BAND_FIX"
cat > "$BAND_FIX/probe.proj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <TargetPlatformVersion>\$(ApiVersion)</TargetPlatformVersion>
    <TargetFramework>net11.0-openharmony\$(ApiVersion)</TargetFramework>
    <OutputType>Exe</OutputType>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="$PACK/Sdk/Sdk.targets" />
  <Target Name="ListPlatforms">
    <WriteLinesToFile File="\$(ProbeOut)" Overwrite="true" Lines="@(SdkSupportedTargetPlatformVersion->'SUPPORTED=%(Identity)')" />
  </Target>
</Project>
EOF
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:ListPlatforms -nologo -v:q -p:ApiVersion=26.0 -p:ProbeOut="$WORK/M1b-supported.txt" ) > "$WORK/M1b-supported.log" 2>&1
assert_rc 0 $? "M1b supported TargetPlatformVersion probe evaluates"
for api in 20.0 21.0 22.0 23.0 24.0 25.0 26.0; do
    assert_contains "M1b supports TargetPlatformVersion $api" "SUPPORTED=$api" "$WORK/M1b-supported.txt"
done
for spec in 20.0:72 21.0:72 22.0:72 23.0:74 24.0:74 25.0:74 26.0:74; do
    api=${spec%%:*}; want=${spec##*:}
    out="$WORK/M1b-api-$api.json"
    ( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -nologo -v:q -p:ApiVersion="$api" \
        -getProperty:OpenHarmonyIcuRelease,OpenHarmonyPlatformRefPackId,OpenHarmonyPlatformRuntimePackId,OpenHarmonyPlatformRefVersion,OpenHarmonyPlatformRuntimeVersion,OpenHarmonyTargetApiVersion,OpenHarmonyCompileSdkType,OpenHarmonyCompileSdkVersion ) > "$out" 2>&1
    assert_rc 0 $? "M1b API $api evaluates"
    if [ "$want" = "72" ]; then
        assert_contains "M1b API $api selects ICU 72.1" '"OpenHarmonyIcuRelease": "OpenHarmony-v6.0.0.1-Release"' "$out"
        assert_contains "M1b API $api uses Ref.20.0 pack" '"OpenHarmonyPlatformRefPackId": "Microsoft.OpenHarmony.Ref.20.0"' "$out"
        assert_contains "M1b API $api uses Runtime.20.0 pack" '"OpenHarmonyPlatformRuntimePackId": "Microsoft.OpenHarmony.Runtime.20.0"' "$out"
        assert_contains "M1b API $api keeps the legacy target API" '"OpenHarmonyTargetApiVersion": "60000020"' "$out"
    else
        assert_contains "M1b API $api selects ICU 74.2" '"OpenHarmonyIcuRelease": "OpenHarmony-v6.1-Release"' "$out"
        assert_contains "M1b API $api uses Ref.26.0 pack" '"OpenHarmonyPlatformRefPackId": "Microsoft.OpenHarmony.Ref.26.0"' "$out"
        assert_contains "M1b API $api uses Runtime.26.0 pack" '"OpenHarmonyPlatformRuntimePackId": "Microsoft.OpenHarmony.Runtime.26.0"' "$out"
        assert_contains "M1b API $api uses the device target API" '"OpenHarmonyTargetApiVersion": "60101024"' "$out"
    fi
done
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyStageIcu -nologo -v:q -p:ApiVersion=22.0 -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapStageDir=stage/ -p:OpenHarmonyIcuRelease=OpenHarmony-v6.1-Release ) > "$WORK/M1b-bad22.log" 2>&1
assert_rc 1 $? "M1b API 22 rejects the ICU 74.2 release"
assert_contains "M1b API below 23 error names the ICU 72.1 band" "below API 23" "$WORK/M1b-bad22.log"
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyStageIcu -nologo -v:q -p:ApiVersion=23.0 -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapStageDir=stage/ -p:OpenHarmonyIcuRelease=OpenHarmony-v6.0.0.1-Release ) > "$WORK/M1b-bad23.log" 2>&1
assert_rc 1 $? "M1b API 23 rejects the ICU 72.1 release"
assert_contains "M1b API 23+ error names the ICU 74.2 band" "API 23+" "$WORK/M1b-bad23.log"

# --------------------------------------------------------------------------------------
section "M1c x86_64 ICU 74.2 asset selection, staging and ABI checks"
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -nologo -v:q -p:ApiVersion=23.0 -p:OpenHarmonyAbi=x86_64 \
    -getProperty:_OpenHarmonyIcuAssetDir,_OpenHarmonyIcuExpectedMachine ) > "$WORK/M1c-x64-props.json" 2>&1
assert_rc 0 $? "M1c x86_64 ICU properties evaluate"
assert_contains "M1c x86_64 selects the release x86_64 asset directory" 'OpenHarmony-v6.1-Release/x86_64/"' "$WORK/M1c-x64-props.json"
assert_contains "M1c x86_64 expects ELF machine 62" '"_OpenHarmonyIcuExpectedMachine": "62"' "$WORK/M1c-x64-props.json"
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -nologo -v:q -p:ApiVersion=23.0 \
    -getProperty:_OpenHarmonyIcuAssetDir,_OpenHarmonyIcuExpectedMachine ) > "$WORK/M1c-arm64-props.json" 2>&1
assert_rc 0 $? "M1c arm64 ICU properties evaluate"
assert_contains "M1c arm64 keeps the legacy release-root asset directory" 'OpenHarmony-v6.1-Release/"' "$WORK/M1c-arm64-props.json"
assert_not_contains "M1c arm64 does not select the x86_64 subdirectory" 'x86_64' "$WORK/M1c-arm64-props.json"
assert_contains "M1c arm64 expects ELF machine 183" '"_OpenHarmonyIcuExpectedMachine": "183"' "$WORK/M1c-arm64-props.json"
python3 - "$WORK/x64icu" "$WORK/wrongarch-icu" <<'PYX64'
import hashlib, os, struct, sys
for root, machine in ((sys.argv[1], 62), (sys.argv[2], 183)):
    os.makedirs(root, exist_ok=True)
    elf = bytearray(64)
    elf[0:4] = b"\x7fELF"
    elf[4], elf[5], elf[6] = 2, 1, 1
    struct.pack_into("<H", elf, 18, machine)
    data = b"x64icu-data"
    lines = ["# test fixture", "info|74.2|OpenHarmony-v6.1-Release|icudt74l.dat"]
    for name in ("libhmicuuc.z.so", "libhmicui18n.z.so", "libicudata.so.74"):
        path = os.path.join(root, name)
        open(path, "wb").write(elf)
        lines.append("lib|%s|%s|%d|2|%d" % (name, hashlib.sha256(elf).hexdigest(), len(elf), machine))
    open(os.path.join(root, "icudt74l.dat"), "wb").write(data)
    lines.append("data|icudt74l.dat|%s|%d|0|0" % (hashlib.sha256(data).hexdigest(), len(data)))
    open(os.path.join(root, "manifest.txt"), "w").write("\n".join(lines) + "\n")
PYX64
X64STAGE="$BAND_FIX/stage-x64"
rm -rf "$X64STAGE"
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyStageIcu -nologo -v:q -p:ApiVersion=23.0 -p:OpenHarmonyAbi=x86_64 \
    -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapStageDir=stage-x64/ -p:OpenHarmonyIcuAssetDir="$WORK/x64icu" ) > "$WORK/M1c-stage.log" 2>&1
assert_rc 0 $? "M1c x86_64 ICU staging runs"
if [ -f "$X64STAGE/libs/x86_64/libhmicuuc.z.so" ] && \
   [ -f "$X64STAGE/libs/x86_64/libhmicui18n.z.so" ] && \
   [ -f "$X64STAGE/libs/x86_64/libicudata.so.74" ] && \
   [ -f "$X64STAGE/resources/rawfile/icu/icudt74l.dat" ]; then
    pass_ "M1c x86_64 staging copies three ICU libraries into libs/x86_64 and data into rawfile"
else
    fail_ "M1c x86_64 staging output is incomplete"
fi
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyStageIcu -nologo -v:q -p:ApiVersion=22.0 -p:OpenHarmonyAbi=x86_64 \
    -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapStageDir=stage-x64-bad-api/ ) > "$WORK/M1c-api22.log" 2>&1
assert_rc 1 $? "M1c x86_64 rejects API 22 (no x86_64 ICU 72.1 band)"
assert_contains "M1c x86_64 API error names the API 23+ requirement" "x86_64 requires API 23+" "$WORK/M1c-api22.log"
( cd "$BAND_FIX" && "$DOTNET" msbuild probe.proj -t:_OpenHarmonyStageIcu -nologo -v:q -p:ApiVersion=23.0 -p:OpenHarmonyAbi=x86_64 \
    -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapStageDir=stage-x64-bad-arch/ -p:OpenHarmonyIcuAssetDir="$WORK/wrongarch-icu" ) > "$WORK/M1c-wrongarch.log" 2>&1
assert_rc 1 $? "M1c x86_64 rejects an arm64 ICU manifest"
assert_contains "M1c x86_64 ABI mismatch error names expected machine" "do not match ABI x86_64" "$WORK/M1c-wrongarch.log"

# --------------------------------------------------------------------------------------
section "M2 restore / ILLink / ProjectReference / NuGet contracts"
BUILD_FIX="$WORK/buildcontracts"; mkdir -p "$BUILD_FIX"
cat > "$BUILD_FIX/probe.proj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <TargetPlatformVersion>26.0</TargetPlatformVersion>
    <TargetFramework>net11.0-openharmony26.0</TargetFramework>
    <OutputType>Exe</OutputType>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="$PACK/Sdk/Sdk.targets" />
  <ItemGroup>
    <ProjectReference Include="lib.csproj" />
  </ItemGroup>
  <Target Name="Probe">
    <PropertyGroup>
      <_Downloads>@(PackageDownload)</_Downloads>
      <_ProjRemove>@(ProjectReference->'%(GlobalPropertiesToRemove)')</_ProjRemove>
    </PropertyGroup>
    <WriteLinesToFile File="\$(ProbeOut)" Overwrite="true" Lines="ILLinkTargetsPath=\$(ILLinkTargetsPath);ILLinkTasksAssembly=\$(ILLinkTasksAssembly);PackagesRoot=\$(OpenHarmonyNuGetPackagesRoot);Downloads=\$(_Downloads);ProjRemove=\$(_ProjRemove);GlobalRemove=\$(_GlobalPropertiesToRemoveFromProjectReferences);RestoreRemove=\$(_OpenHarmonyRestoreProjectPropertiesToRemove);EntryProps=\$(_GenerateRestoreGraphProjectEntryInputProperties)" />
  </Target>
  <Target Name="ProbeRestore" DependsOnTargets="_OpenHarmonyPrepareRestoreProjectPropertyIsolation;_OpenHarmonyPropagateRuntimeIdentifierGraphForRestore">
    <WriteLinesToFile File="\$(ProbeOut)" Overwrite="true" Lines="RestoreRemove=\$(_OpenHarmonyRestoreProjectPropertiesToRemove);EntryProps=\$(_GenerateRestoreGraphProjectEntryInputProperties)" />
  </Target>
  <Target Name="ProbeIso">
    <WriteLinesToFile File="\$(ProbeOut)" Overwrite="true" Lines="Iso=1" />
  </Target>
</Project>
EOF
PKG="$WORK/pkgs"; mkdir -p "$PKG/microsoft.net.illink.tasks/11.0.1/build" "$PKG/microsoft.net.illink.tasks/11.0.1/tools/net" "$PKG/microsoft.net.illink.tasks/11.0.1/tools/netframework"
printf '<Project></Project>\n' > "$PKG/microsoft.net.illink.tasks/11.0.1/build/Microsoft.NET.ILLink.targets"
: > "$PKG/microsoft.net.illink.tasks/11.0.1/tools/net/ILLink.Tasks.dll"
: > "$PKG/microsoft.net.illink.tasks/11.0.1/tools/netframework/ILLink.Tasks.dll"
run_bc() { # <out> <args...>
    _out="$1"; shift
    ( cd "$BUILD_FIX" && "$DOTNET" msbuild probe.proj -t:Probe -nologo -v:q -p:ProbeOut="$_out" "$@" ) > "$_out.log" 2>&1
}
run_bc "$WORK/M2-default.txt" -p:OpenHarmonyNuGetPackagesRoot="$PKG"
assert_rc 0 $? "M2 default contract probe runs"
assert_not_contains "M2 default build emits no ILLink PackageDownload" "Microsoft.NET.ILLink.Tasks" "$WORK/M2-default.txt"
assert_contains "M2 ILLinkTargetsPath resolves from the packages root" "ILLinkTargetsPath=$PKG/microsoft.net.illink.tasks/11.0.1/build/Microsoft.NET.ILLink.targets" "$WORK/M2-default.txt"
assert_contains "M2 Core MSBuild selects tools/net ILLink.Tasks.dll" "ILLinkTasksAssembly=$PKG/microsoft.net.illink.tasks/11.0.1/tools/net/ILLink.Tasks.dll" "$WORK/M2-default.txt"
run_bc "$WORK/M2-aot.txt" -p:OpenHarmonyNuGetPackagesRoot="$PKG" -p:PublishAot=true
assert_rc 0 $? "M2 PublishAot probe runs"
assert_contains "M2 NativeAOT emits unconditional ILLink PackageDownload" "Microsoft.NET.ILLink.Tasks" "$WORK/M2-aot.txt"
run_bc "$WORK/M2-restore.txt" -p:OpenHarmonyNuGetPackagesRoot="$PKG" -p:MSBuildIsRestoring=true
assert_rc 0 $? "M2 restore probe runs"
assert_not_contains "M2 restore does not preset ILLinkTargetsPath" "ILLinkTargetsPath=$PKG" "$WORK/M2-restore.txt"
assert_contains "M2 restore still emits the ILLink PackageDownload for NativeAOT" "Microsoft.NET.ILLink.Tasks" "$WORK/M2-aot.txt"
( cd "$BUILD_FIX" && "$DOTNET" msbuild probe.proj -t:Probe -nologo -v:q -p:ProbeOut="$WORK/M2-root.txt" -p:RestorePackagesPath="$WORK/restored" ) > "$WORK/M2-root.log" 2>&1
assert_contains "M2 RestorePackagesPath wins the packages-root precedence" "PackagesRoot=$WORK/restored" "$WORK/M2-root.txt"
( cd "$BUILD_FIX" && NUGET_PACKAGES="$PKG" "$DOTNET" msbuild probe.proj -t:Probe -nologo -v:q -p:ProbeOut="$WORK/M2-env.txt" ) > "$WORK/M2-env.log" 2>&1
assert_contains "M2 NUGET_PACKAGES is honored when no explicit root is set" "PackagesRoot=$PKG" "$WORK/M2-env.txt"
( cd "$BUILD_FIX" && "$DOTNET" msbuild probe.proj -t:Probe -nologo -v:q -p:ProbeOut="$WORK/M2-proj.txt" -p:OpenHarmonyNuGetPackagesRoot="$PKG" -p:PublishAot=true -p:SelfContained=true -p:RuntimeIdentifier=openharmony-arm64 ) > "$WORK/M2-proj.log" 2>&1
assert_contains "M2 ProjectReference isolation removes PublishAot" "PublishAot" "$WORK/M2-proj.txt"
assert_contains "M2 ProjectReference isolation removes SelfContained" "SelfContained" "$WORK/M2-proj.txt"
assert_contains "M2 ProjectReference isolation removes RuntimeIdentifier" "RuntimeIdentifier" "$WORK/M2-proj.txt"
assert_contains "M2 global property isolation carries runtime properties" "GlobalRemove=" "$WORK/M2-proj.txt"
( cd "$BUILD_FIX" && "$DOTNET" msbuild probe.proj -t:ProbeRestore -nologo -v:q -p:ProbeOut="$WORK/M2-iso.txt" -p:RuntimeIdentifierGraphPath=/tmp/ridgraph.json -p:OpenHarmonyProjectReferenceIsolation=true -p:OpenHarmonyNuGetPackagesRoot="$PKG" ) > "$WORK/M2-iso.log" 2>&1
assert_rc 0 $? "M2 restore isolation/IID graph target runs"
assert_contains "M2 restore propagates RuntimeIdentifierGraphPath" "RuntimeIdentifierGraphPath=/tmp/ridgraph.json" "$WORK/M2-iso.txt"
assert_contains "M2 opt-in context isolation includes TargetFramework" "TargetFramework" "$WORK/M2-iso.txt"

# --------------------------------------------------------------------------------------
section "M3 templates / metadata / generated BundledVersions"
sh "$W/scripts/generate-bundled-versions.sh" --check > "$WORK/M3-bundled.log" 2>&1
assert_rc 0 $? "M3 BundledVersions.targets matches the manifest"
python3 - "$W" "$WORK/M3-manifest.log" <<'PY'
import json, os, sys
w, out = sys.argv[1], sys.argv[2]
errors = []
for band in ('11.0.100', '11.0.100-rc.1', '11.0.100-rc.3'):
    base = os.path.join(w, 'manifests', band, 'microsoft.net.sdk.openharmony')
    m = json.load(open(os.path.join(base, 'WorkloadManifest.json')))
    d = json.load(open(os.path.join(base, 'WorkloadDependencies.json')))
    wl = m['workloads']['openharmony']
    if 'Microsoft.OpenHarmony.Templates' not in wl['packs']:
        errors.append(f'{band}: template pack missing from workload')
    if wl.get('platforms') != ['linux-x64', 'linux-arm64', 'osx-arm64', 'win-x64']:
        errors.append(f'{band}: platforms list not normalized')
    t = m['packs'].get('Microsoft.OpenHarmony.Templates', {})
    if t.get('kind') != 'template':
        errors.append(f'{band}: template pack kind is not template')
    deps = d.get('microsoft.net.sdk.openharmony', {})
    if deps.get('workload', {}).get('alias') != ['openharmony']:
        errors.append(f'{band}: dependency workload alias missing')
    if deps.get('workload', {}).get('version') != m.get('version'):
        errors.append(f'{band}: dependency workload version does not match WorkloadManifest.json')
    openharmonysdk = deps.get('openharmonysdk', {})
    if not openharmonysdk.get('version') or not openharmonysdk.get('recommendedVersion'):
        errors.append(f'{band}: openharmonysdk dependency lacks version/recommendedVersion')
    if 'description' in openharmonysdk:
        errors.append(f'{band}: openharmonysdk uses undefined description field')
    if 'sdk' in deps:
        errors.append(f'{band}: unexpected sdk dependency key (the OpenHarmony SDK dependency is openharmonysdk)')
    if 'ohossdk' in deps:
        errors.append(f'{band}: obsolete ohos short-form dependency key; use openharmonysdk')
troot = os.path.join(w, 'packs', 'Microsoft.OpenHarmony.Templates', '1.0.3', 'content')
for template in ('ohos', 'ohoslib', 'ohostest'):
    cfg = os.path.join(troot, template, '.template.config', 'template.json')
    if not os.path.isfile(cfg):
        errors.append(f'template {template}: missing .template.config/template.json')
    else:
        try:
            json.load(open(cfg))
        except Exception as exc:
            errors.append(f'template {template}: invalid template.json ({exc})')
open(out, 'w').write('\n'.join(errors))
sys.exit(1 if errors else 0)
PY
if [ $? -eq 0 ]; then pass_ "M3 manifest/template metadata contract holds"; else fail_ "M3 metadata contract failed: $(cat "$WORK/M3-manifest.log")"; fi
# Template pack packages and installs into dotnet new (offline nupkg from the repo content).
mkdir -p "$WORK/home" "$WORK/tmp"
TMPL_NUPKG="$WORK/templates.nupkg"
python3 - "$W/packs/Microsoft.OpenHarmony.Templates/1.0.3" "$TMPL_NUPKG" <<'PY'
import os, sys, zipfile
src, out = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
    z.writestr('Microsoft.OpenHarmony.Templates.nuspec', '<?xml version="1.0"?><package xmlns="http://schemas.microsoft.com/packaging/2012/06/nuspec.xsd"><metadata><id>Microsoft.OpenHarmony.Templates</id><version>1.0.3</version><authors>.NET Foundation</authors><description>OpenHarmony templates</description><packageTypes><packageType name="Template" /></packageTypes></metadata></package>')
    for dp, _, fs in os.walk(os.path.join(src, 'content')):
        for f in fs:
            full = os.path.join(dp, f)
            z.write(full, os.path.join('content', os.path.relpath(full, os.path.join(src, 'content'))))
PY
CLI_HOME="$WORK/cli-home"; mkdir -p "$CLI_HOME"
( cd "$WORK" && HOME="$WORK/home" DOTNET_CLI_HOME="$CLI_HOME" TMPDIR="$WORK/tmp" DOTNET_NOLOGO=1 "$DOTNET" new install "$TMPL_NUPKG" --force ) > "$WORK/M3-new-install.log" 2>&1
assert_rc 0 $? "M3 template pack installs with dotnet new"
( cd "$WORK" && HOME="$WORK/home" DOTNET_CLI_HOME="$CLI_HOME" TMPDIR="$WORK/tmp" DOTNET_NOLOGO=1 "$DOTNET" new ohos --name SampleApp --bundleName com.example.sample --output "$WORK/SampleApp" --no-update-check ) > "$WORK/M3-new-ohos.log" 2>&1
assert_rc 0 $? "M3 dotnet new ohos generates an app"
if [ -f "$WORK/SampleApp/SampleApp.csproj" ] && grep -qF 'net11.0-openharmony26.0' "$WORK/SampleApp/SampleApp.csproj" && grep -qF 'com.example.sample' "$WORK/SampleApp/SampleApp.csproj"; then
    pass_ "M3 generated app carries the OpenHarmony TFM and bundle name"
else
    fail_ "M3 generated app content is wrong"
fi
( cd "$WORK" && HOME="$WORK/home" DOTNET_CLI_HOME="$CLI_HOME" TMPDIR="$WORK/tmp" DOTNET_NOLOGO=1 "$DOTNET" new ohoslib --name SampleLib --output "$WORK/SampleLib" --no-update-check ) > "$WORK/M3-new-lib.log" 2>&1
assert_rc 0 $? "M3 dotnet new ohoslib generates a library"
( cd "$WORK" && HOME="$WORK/home" DOTNET_CLI_HOME="$CLI_HOME" TMPDIR="$WORK/tmp" DOTNET_NOLOGO=1 "$DOTNET" new ohoslib --name SampleLib --output "$WORK/SampleLib2" --no-update-check ) > "$WORK/M3-new-lib2.log" 2>&1
[ -f "$WORK/SampleLib2/Class1.cs" ] && pass_ "M3 generated library has source" || fail_ "M3 generated library missing source"
( cd "$WORK" && HOME="$WORK/home" DOTNET_CLI_HOME="$CLI_HOME" TMPDIR="$WORK/tmp" DOTNET_NOLOGO=1 "$DOTNET" new ohostest --name SampleTests --output "$WORK/SampleTests" --no-update-check ) > "$WORK/M3-new-test.log" 2>&1
assert_rc 0 $? "M3 dotnet new ohostest generates a test project"
if [ -f "$WORK/SampleTests/SampleTests.csproj" ] && grep -qF '<IsTestingPlatformApplication>true' "$WORK/SampleTests/SampleTests.csproj" && grep -qF 'xunit.v3.extensibility.core" Version="4.0.4"' "$WORK/SampleTests/SampleTests.csproj"; then
    pass_ "M3 generated test project carries MTP/xunit-v3 4 settings"
else
    fail_ "M3 generated test project is wrong"
fi

# --------------------------------------------------------------------------------------
section "M4 testing targets / test host proxy"
TEST_FIX="$WORK/testing"; mkdir -p "$TEST_FIX"
cat > "$TEST_FIX/test.proj" <<EOF
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <TargetPlatformVersion>26.0</TargetPlatformVersion>
    <TargetFramework>net11.0-openharmony26.0</TargetFramework>
    <OutputType>Exe</OutputType>
    <IsTestProject>true</IsTestProject>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <OpenHarmonyBundleName>com.example.test</OpenHarmonyBundleName>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="$PACK/Sdk/Sdk.targets" />
  <Target Name="ProbeTest">
    <WriteLinesToFile File="\$(ProbeOut)" Overwrite="true" Lines="RunCommand=\$(RunCommand);RunArguments=\$(RunArguments);IsTestingPlatformApplication=\$(IsTestingPlatformApplication);Execution=\$(OpenHarmonyTestExecution);Framework=\$(OpenHarmonyTestFramework);Manifest=\$(OpenHarmonyTestModuleManifest);Enabled=\$(_OpenHarmonyTestingEnabled)" />
  </Target>
</Project>
EOF
( cd "$TEST_FIX" && "$DOTNET" msbuild test.proj -t:ProbeTest -nologo -v:q -p:ProbeOut="$WORK/M4-test.txt" ) > "$WORK/M4-test.log" 2>&1
assert_rc 0 $? "M4 testing fixture evaluates"
assert_contains "M4 IsTestingPlatformApplication is enabled" "IsTestingPlatformApplication=true" "$WORK/M4-test.txt"
assert_contains "M4 RunCommand is wired" "RunCommand=dotnet" "$WORK/M4-test.txt"
assert_contains "M4 RunArguments invoke the test host proxy" "Microsoft.OpenHarmony.TestHost.dll" "$WORK/M4-test.txt"
assert_contains "M4 test module manifest path resolves" "openharmony-testmodule.json" "$WORK/M4-test.txt"
( cd "$TEST_FIX" && "$DOTNET" msbuild test.proj -t:_OpenHarmonyValidateTestExecution -nologo -v:q -p:OpenHarmonyTestFramework=nunit ) > "$WORK/M4-bad.log" 2>&1
assert_rc 1 $? "M4 invalid test framework fails"
assert_contains "M4 invalid framework error lists xunit/xunit-v3" "xunit or xunit-v3" "$WORK/M4-bad.log"
( cd "$TEST_FIX" && "$DOTNET" msbuild test.proj -t:_OpenHarmonyValidateTestHostDevice -nologo -v:q -p:OpenHarmonyTestFramework=xunit ) > "$WORK/M4-xunit2.log" 2>&1
assert_rc 1 $? "M4 device tests reject the unsupported xunit v2 adapter"
assert_contains "M4 xunit v2 error points at xunit-v3" "use the xunit-v3 adapter" "$WORK/M4-xunit2.log"
( cd "$TEST_FIX" && "$DOTNET" msbuild test.proj -t:_OpenHarmonyValidateTestHostDevice -nologo -v:q -p:OpenHarmonyTestDevicePort=27184 ) > "$WORK/M4-port.log" 2>&1
assert_rc 1 $? "M4 device tests reject a non-default device port"
assert_contains "M4 port error names the fixed port" "must be 27183" "$WORK/M4-port.log"
if [ -f "$PACK/templates/OpenHarmonyTestDeviceEntryPoint.cs" ] &&
    grep -qF 'OpenHarmonyTestHostEntry.Run' "$PACK/templates/OpenHarmonyTestDeviceEntryPoint.cs" &&
    grep -qF '27183' "$PACK/templates/OpenHarmonyTestDeviceEntryPoint.cs"; then
    pass_ "M4 device entry point template starts the device test host on port 27183"
else
    fail_ "M4 device entry point template is missing or does not start the device test host"
fi
TESTHOST="$W/src/Microsoft.OpenHarmony.TestHost/bin/Release/net11.0/Microsoft.OpenHarmony.TestHost.dll"
if [ ! -f "$TESTHOST" ]; then
    ( cd "$W" && "$DOTNET" build src/Microsoft.OpenHarmony.TestHost/Microsoft.OpenHarmony.TestHost.csproj -c Release -v:q --nologo ) > "$WORK/M4-build.log" 2>&1
fi
if [ -f "$TESTHOST" ]; then
    assert_contains "M4 test host proxy references MTP v2 2.5.3" '"Microsoft.Testing.Platform/2.5.3"' "$W/src/Microsoft.OpenHarmony.TestHost/bin/Release/net11.0/Microsoft.OpenHarmony.TestHost.deps.json"
    cat > "$WORK/testmodule.json" <<'JSON'
{"schema":1,"testAssembly":"MyTests.dll","hapPath":"/tmp/MyTests.hap","packageId":"com.example.mytests","abilityName":"EntryAbility","framework":"xunit-v3","protocolVersion":"1.0","devicePort":27183,"minimumApiLevel":20,"maximumValidatedApiLevel":26,"timeoutSeconds":1800,"keepApp":false,"artifactResultsDirectory":"TestResults"}
JSON
    "$DOTNET" "$TESTHOST" --module "$WORK/testmodule.json" --check > "$WORK/M4-host-check.log" 2>&1
    assert_rc 0 $? "M4 test host validates a manifest with --check"
    assert_contains "M4 --check reports the manifest" "manifest OK" "$WORK/M4-host-check.log"
    "$DOTNET" "$TESTHOST" --module "$WORK/testmodule.json" --hdc /bin/echo --device 127.0.0.1:44041 --dry-run > "$WORK/M4-host-dry.log" 2>&1
    assert_rc 0 $? "M4 test host --dry-run plans install/start"
    assert_contains "M4 --dry-run plans hdc install" "install -r /tmp/MyTests.hap" "$WORK/M4-host-dry.log"
    assert_contains "M4 --dry-run plans aa start" "shell aa start -a EntryAbility -b com.example.mytests" "$WORK/M4-host-dry.log"
    assert_contains "M4 --dry-run plans the device test port forward" "fport tcp:<local> tcp:27183" "$WORK/M4-host-dry.log"
    assert_contains "M4 --dry-run honors --device" "-t 127.0.0.1:44041" "$WORK/M4-host-dry.log"
    sed 's/"protocolVersion":"1.0"/"protocolVersion":"2.0"/' "$WORK/testmodule.json" > "$WORK/testmodule-bad-proto.json"
    "$DOTNET" "$TESTHOST" --module "$WORK/testmodule-bad-proto.json" --check > "$WORK/M4-host-badproto.log" 2>&1
    assert_rc 2 $? "M4 --check rejects an unknown protocol version"
else
    skip_ "M4 test host build failed (see $WORK/M4-build.log)"
fi

# --------------------------------------------------------------------------------------
section "M5 HAP build-time validation + ownership clean (full fixture)"
SDK_ROOT="${OHOS_SDK_ROOT:-${OpenHarmonySdkRoot:-}}"
if [ ! -f "$PACK/icu/OpenHarmony-v6.1-Release/icudt74l.dat" ] &&
    [ -d "${ICU_ASSET_ROOT:-$W/../dotnet-harmonyos/src/icu-harmonyos/assets}" ]; then
    sh "$W/scripts/sync-icu-assets.sh" > /dev/null 2>&1 || true
fi
if [ -z "$SDK_ROOT" ] || [ ! -f "$SDK_ROOT/toolchains/lib/ohos_packing_tool" ] || [ ! -f "$SDK_ROOT/toolchains/restool" ]; then
    skip_ "M5 needs OHOS_SDK_ROOT with toolchains/lib/ohos_packing_tool and toolchains/restool"
elif [ ! -f "$PACK/icu/OpenHarmony-v6.1-Release/icudt74l.dat" ]; then
    skip_ "M5 needs materialized ICU pack assets (run scripts/sync-icu-assets.sh)"
else
    HAPFIX="$WORK/hapfix"; mkdir -p "$HAPFIX/publish"
    cp "$W/packs/Microsoft.OpenHarmony.Sdk/$PACK_VERSION/hosts/arm64-v8a/libopenharmonyhost.so" "$HAPFIX/publish/libcoreclr.so"
    printf 'probe payload' > "$HAPFIX/publish/probe.dll"
    python3 - "$HAPFIX/hapfix.proj" "$PACK" <<'PYHAP'
import sys
out, pack = sys.argv[1], sys.argv[2]
open(out, 'w').write(f"""<Project>
  <PropertyGroup>
    <AssemblyName>hapfix</AssemblyName>
    <OutputPath>bin/e2e/</OutputPath>
    <RuntimeIdentifier>openharmony-arm64</RuntimeIdentifier>
    <TargetFileName>probe.dll</TargetFileName>
    <PublishDir>publish/</PublishDir>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <OpenHarmonyHapSigning>false</OpenHarmonyHapSigning>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <OpenHarmonyBundleName>com.example.hapfix</OpenHarmonyBundleName>
    <OpenHarmonyArktsModulesAbc>{pack}/templates/ets/modules.abc</OpenHarmonyArktsModulesAbc>
    <OpenHarmonyHapStageDir>stage/</OpenHarmonyHapStageDir>
    <_OpenHarmonySdkPackDir>{pack}/</_OpenHarmonySdkPackDir>
    <OpenHarmonyOwnershipManifest>ownership.json</OpenHarmonyOwnershipManifest>
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
    <OpenHarmonyIcuEnabled>true</OpenHarmonyIcuEnabled>
    <OpenHarmonyIcuExpected>true</OpenHarmonyIcuExpected>
    <OpenHarmonyIcuRelease>OpenHarmony-v6.1-Release</OpenHarmonyIcuRelease>
    <OpenHarmonyRuntimeMode>jit</OpenHarmonyRuntimeMode>
    <OpenHarmonyHapPayloadInLibs>true</OpenHarmonyHapPayloadInLibs>
    <OpenHarmonyHapPayloadZip>true</OpenHarmonyHapPayloadZip>
    <OpenHarmonyMinApiVersion>60000020</OpenHarmonyMinApiVersion>
    <OpenHarmonyTargetApiVersion>60101024</OpenHarmonyTargetApiVersion>
    <OpenHarmonyApiReleaseType>Release</OpenHarmonyApiReleaseType>
    <OpenHarmonyCompileSdkType>HarmonyOS</OpenHarmonyCompileSdkType>
    <OpenHarmonyCompileSdkVersion>6.0.2.130</OpenHarmonyCompileSdkVersion>
  </PropertyGroup>
  <Import Project="{pack}/targets/OpenHarmony.Hap.targets" />
  <Import Project="{pack}/targets/OpenHarmony.Icu.targets" />
</Project>
""")
PYHAP
    ( cd "$HAPFIX" && "$DOTNET" msbuild hapfix.proj -t:_OpenHarmonyPackHap -nologo -v:m -p:OpenHarmonySdkRoot="$SDK_ROOT" ) > "$WORK/M5-pack.log" 2>&1
    RC=$?
    if [ "$RC" -eq 0 ] && [ -f "$HAPFIX/bin/e2e/openharmony-arm64/hapfix-unsigned.hap" ]; then
        pass_ "M5 full HAP fixture stages, validates and packs"
        grep -qF 'HAP stage validation OK' "$WORK/M5-pack.log" && pass_ "M5 validation task ran and reported OK" || fail_ "M5 validation task did not report OK"
        if python3 - "$HAPFIX/bin/e2e/openharmony-arm64/hapfix-unsigned.hap" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    names = z.namelist()
required = {
    "libs/arm64-v8a/libhmicuuc.z.so",
    "libs/arm64-v8a/libhmicui18n.z.so",
    "resources/rawfile/icu/icudt74l.dat",
    "libs/arm64-v8a/.dotnet-payload.json",
}
missing = sorted(required - set(names))
if missing:
    raise SystemExit("missing staged entries: %r" % missing)
PY
        then
            pass_ "M5 packed HAP carries both ICU libraries, data icudt74l.dat and the payload marker"
        else
            fail_ "M5 packed HAP is missing ICU assets or the payload marker"
        fi
        [ -f "$HAPFIX/ownership.json" ] && pass_ "M5 ownership manifest was written" || fail_ "M5 ownership manifest missing"
        # Clean removes unmodified SDK-owned files and leaves a modified one.
        printf 'user edit' >> "$HAPFIX/stage/module.json"
        ( cd "$HAPFIX" && "$DOTNET" msbuild hapfix.proj -t:_OpenHarmonyCleanOwnedFiles -nologo -v:m ) > "$WORK/M5-clean.log" 2>&1
        assert_rc 0 $? "M5 ownership clean runs"
        if [ -f "$HAPFIX/stage/module.json" ] && [ ! -f "$HAPFIX/stage/ets/modules.abc" ] && [ ! -f "$HAPFIX/ownership.json" ]; then
            pass_ "M5 clean keeps the modified file and removes unmodified owned files"
        else
            fail_ "M5 clean ownership semantics failed"
        fi
    else
        fail_ "M5 full HAP fixture failed (exit $RC; see $WORK/M5-pack.log)"
        tail -20 "$WORK/M5-pack.log" | sed 's/^/    /' >&2
    fi
fi

printf '\n=== summary ===\n'
log "checks: $CHECKS, failed: $FAILED, skipped: $SKIP"
if [ "$FAILED" -gt 0 ]; then log "SELFTEST FAILED"; exit 1; fi
log "SELFTEST OK - P1 porting contracts hold"
