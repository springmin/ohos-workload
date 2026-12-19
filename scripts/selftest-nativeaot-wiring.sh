#!/bin/sh
# selftest-nativeaot-wiring.sh - off-device contract tests for the standard OpenHarmony NativeAOT
# wiring in the active SDK pack (default: the 12.0.100 band manifest version).
#
#   T1 defaults   PublishAot=true defaults PublishAotUsingRuntimePack, UseNativeAOTRuntime,
#                 NativeLib=Shared, CustomNativeMain=false, OutputType=Library and the device RID
#   T2 label      _OpenHarmonyApplyNativeAotRuntimePackLabel updates only the implicit
#                 Microsoft.NETCore.App FrameworkReference to RuntimePackLabels=NativeAOT (the
#                 Microsoft.OpenHarmony platform reference must stay unlabeled) and is scheduled
#                 BeforeTargets=ProcessFrameworkReferences for restore/clean/publish
#   T3 validation conflicting properties (NativeLib=Static, CustomNativeMain=true,
#                 PublishAotUsingRuntimePack=false, UseNativeAOTRuntime=false, UseMonoRuntime=true,
#                 a non-OpenHarmony RID, or NativeAOT flags without PublishAot) fail with an
#                 actionable message before build/publish
#   T4 staticssl  the legacy OpenHarmonyStaticOpenSsl/Dir spelling feeds the upstream
#                 StaticOpenSslLinking/StaticSslLibs inputs without a workload-side LinkerArg
#                 rewrite; the runtime-pack direct crypto archive is used by default and
#                 OpenHarmonyStaticCryptoArchive remains an explicit override
#
# Needs dotnet for the MSBuild fixture; reports [SKIP] otherwise so static checks remain green.
# Env: SELFTEST_TMPDIR=<dir>  work dir base (default: approved opencode tmp dir, else TMPDIR)
#      DOTNET=<dotnet>       SDK used for the fixture
#      SELFTEST_KEEP=1       keep the work dir even when all checks pass
set -u

SELFTEST_VERSION="1 (2026-12-17)"
log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-12.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
if [ -n "${SELFTEST_SDK_PACK_VERSION:-}" ]; then
    PACK_VERSION="$SELFTEST_SDK_PACK_VERSION"
else
    PACK_VERSION="$(python3 - "$MANIFEST" <<'PYM'
import json, sys
print(json.load(open(sys.argv[1], encoding='utf-8'))['packs']['Microsoft.OpenHarmony.Sdk']['version'])
PYM
)"
fi
PACK="$W/packs/Microsoft.OpenHarmony.Sdk/$PACK_VERSION"
WORK_BASE="${SELFTEST_TMPDIR:-}"
if [ -z "$WORK_BASE" ]; then
    if [ -d /data/storage/el2/base/tmp/opencode ]; then
        WORK_BASE="/data/storage/el2/base/tmp/opencode"
    elif [ -n "${TMPDIR:-}" ]; then
        WORK_BASE="$TMPDIR"
    else
        WORK_BASE="/tmp"
    fi
fi
KEEP="${SELFTEST_KEEP:-0}"
DOTNET="${DOTNET:-dotnet}"

for f in "$PACK/Sdk/Sdk.targets" "$PACK/targets/OpenHarmony.NativeAot.targets" \
         "$PACK/targets/OpenHarmony.Hap.targets"; do
    [ -f "$f" ] || { printf 'FATAL: missing %s\n' "$f" >&2; exit 1; }
done

WORK="$(mktemp -d "$WORK_BASE/selftest-nativeaot-wiring.XXXXXX")" || {
    printf 'FATAL: cannot create a work dir under %s\n' "$WORK_BASE" >&2
    exit 1
}
CHECKS=0
FAILED=0
SKIP=0
cleanup() {
    if [ "$KEEP" = 1 ] || [ "$FAILED" -ne 0 ]; then
        log "work dir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup 0 1 2 3 15

pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
skip_() { CHECKS=$((CHECKS + 1)); SKIP=$((SKIP + 1)); printf '  [SKIP] %s\n' "$*"; }
assert_rc() { # <expected> <actual> <label>
    if [ "$2" -eq "$1" ]; then pass_ "$3 (exit $2)"; else fail_ "$3 (expected exit $1, got $2)"; fi
}
assert_contains() { # <label> <needle> <file>
    if grep -qF -- "$2" "$3" 2>/dev/null; then pass_ "$1"; else fail_ "$1 (missing: $2)"; fi
}

log "selftest-nativeaot-wiring v$SELFTEST_VERSION"
log "repo: $W"
log "work: $WORK"

# Static source contracts gate even without dotnet.
section "T0 source contracts"
if grep -qF 'BeforeTargets="ProcessFrameworkReferences"' "$PACK/targets/OpenHarmony.NativeAot.targets" &&
    grep -qF 'RuntimePackLabels="NativeAOT"' "$PACK/targets/OpenHarmony.NativeAot.targets"; then
    pass_ "T0 the NativeAOT runtime-pack label target is scheduled before ProcessFrameworkReferences"
else
    fail_ "T0 OpenHarmony.NativeAot.targets lost the before-ProcessFrameworkReferences label"
fi
if grep -qF "Condition=\"'%(FrameworkReference.Identity)' == 'Microsoft.NETCore.App'\"" "$PACK/targets/OpenHarmony.NativeAot.targets"; then
    pass_ "T0 the runtime-pack label Update is scoped to Microsoft.NETCore.App"
else
    fail_ "T0 the runtime-pack label Update is not scoped to Microsoft.NETCore.App (it leaks onto Microsoft.OpenHarmony)"
fi
if grep -qF 'OpenHarmony.NativeAot.targets' "$PACK/Sdk/Sdk.targets"; then
    pass_ "T0 Sdk.targets imports OpenHarmony.NativeAot.targets"
else
    fail_ "T0 Sdk.targets does not import OpenHarmony.NativeAot.targets"
fi
if ! grep -qF '<LinkerArg Remove=' "$PACK/targets/OpenHarmony.Hap.targets" &&
    ! grep -qF '<LinkerArg Include=' "$PACK/targets/OpenHarmony.Hap.targets"; then
    pass_ "T0 the active HAP targets do not rewrite LinkerArg for static OpenSSL"
else
    fail_ "T0 the active HAP targets still rewrite LinkerArg for static OpenSSL"
fi

if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T1-T4 need dotnet (set DOTNET= to run the MSBuild fixture)"
    log "checks: $CHECKS, failed: $FAILED, skipped: $SKIP"
    [ "$FAILED" -eq 0 ]
    exit $?
fi

FIX="$WORK/fixture"
mkdir -p "$FIX"
cat > "$FIX/wiring.proj" <<EOF
<Project>
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <TargetFramework>net12.0-openharmony20.0</TargetFramework>
    <TargetFrameworkIdentifier>.NETCoreApp</TargetFrameworkIdentifier>
    <TargetFrameworkVersion>v12.0</TargetFrameworkVersion>
    <TargetPlatformVersion>20.0</TargetPlatformVersion>
    <OutputType>Exe</OutputType>
    <PublishAot>true</PublishAot>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <OpenHarmonyBundleName>com.example.aot</OpenHarmonyBundleName>
    <AssemblyName>aotapp</AssemblyName>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <ItemGroup>
    <FrameworkReference Include="Microsoft.NETCore.App" />
    <FrameworkReference Include="Microsoft.OpenHarmony" />
  </ItemGroup>
  <Import Project="$PACK/Sdk/Sdk.targets" />
  <Target Name="Dump" DependsOnTargets="_OpenHarmonyApplyNativeAotRuntimePackLabel;_OpenHarmonyValidateNativeAotProperties;_OpenHarmonyPrepareStaticOpenSsl">
    <WriteLinesToFile File="\$(MSBuildProjectDirectory)/props.txt"
                      Lines="OutputType=\$(OutputType);PublishAotUsingRuntimePack=\$(PublishAotUsingRuntimePack);UseNativeAOTRuntime=\$(UseNativeAOTRuntime);NativeLib=\$(NativeLib);CustomNativeMain=\$(CustomNativeMain);RID=\$(RuntimeIdentifier);StaticOpenSslLinking=\$(StaticOpenSslLinking);StaticOpenSslCryptoArchive=\$(StaticOpenSslCryptoArchive)"
                      Overwrite="true" />
    <WriteLinesToFile File="\$(MSBuildProjectDirectory)/props.txt"
                      Lines="@(StaticSslLibs->'StaticSslLibs=%(Identity)')"
                      Overwrite="false" />
  </Target>
  <Target Name="DumpFrameworkLabels" DependsOnTargets="_OpenHarmonyApplyNativeAotRuntimePackLabel">
    <WriteLinesToFile File="\$(MSBuildProjectDirectory)/labels.txt"
                      Lines="@(FrameworkReference->'%(Identity)|%(RuntimePackLabels)')"
                      Overwrite="true" />
  </Target>
</Project>
EOF

run_fix() { # <log> <target> [extra msbuild args...]
    _log="$1"; _target="$2"; shift 2
    ( cd "$FIX" && "$DOTNET" msbuild wiring.proj -t:"$_target" -nologo -v:m -p:BaseIntermediateOutputPath=obj/ -p:BaseOutputPath=bin/ "$@" ) > "$WORK/$_log.log" 2>&1
}
props() { tr ';' '\n' < "$FIX/props.txt" 2>/dev/null; }

section "T1 standard defaults"
rm -f "$FIX/props.txt"
run_fix T1-default Dump; rc=$?
assert_rc 0 $rc "T1 a plain PublishAot=true project evaluates"
if [ -f "$FIX/props.txt" ]; then
    for pair in "PublishAotUsingRuntimePack=true" "UseNativeAOTRuntime=true" "NativeLib=Shared" \
                "CustomNativeMain=false" "OutputType=Library" "RID=openharmony-arm64"; do
        if props | grep -qx "$pair"; then
            pass_ "T1 $pair"
        else
            fail_ "T1 expected $pair (got: $(props | tr '\n' ' '))"
        fi
    done
else
    fail_ "T1 the fixture did not write props.txt"
fi

section "T2 runtime-pack label"
rm -f "$FIX/labels.txt"
run_fix T2-label DumpFrameworkLabels; rc=$?
assert_rc 0 $rc "T2 the label target evaluates"
if grep -qx 'Microsoft.NETCore.App|NativeAOT' "$FIX/labels.txt" 2>/dev/null; then
    pass_ "T2 Microsoft.NETCore.App receives RuntimePackLabels=NativeAOT"
else
    fail_ "T2 Microsoft.NETCore.App label missing (labels: $(tr '\n' ' ' < "$FIX/labels.txt" 2>/dev/null))"
fi
if grep -qx 'Microsoft.OpenHarmony|' "$FIX/labels.txt" 2>/dev/null; then
    pass_ "T2 Microsoft.OpenHarmony keeps an unlabeled FrameworkReference"
else
    fail_ "T2 Microsoft.OpenHarmony received a runtime-pack label (labels: $(tr '\n' ' ' < "$FIX/labels.txt" 2>/dev/null))"
fi

section "T3 conflicting property validation"
run_fix T3-nativelib Dump -p:NativeLib=Static; rc=$?
assert_rc 1 $rc "T3 NativeLib=Static is rejected for a HAP application"
assert_contains "T3 names the shared-library requirement" "NativeLib must be Shared" "$WORK/T3-nativelib.log"
run_fix T3-main Dump -p:CustomNativeMain=true; rc=$?
assert_rc 1 $rc "T3 CustomNativeMain=true is rejected"
assert_contains "T3 names the remove/set fix" "Remove CustomNativeMain=true or set CustomNativeMain=false" "$WORK/T3-main.log"
run_fix T3-pack Dump -p:PublishAotUsingRuntimePack=false; rc=$?
assert_rc 1 $rc "T3 PublishAotUsingRuntimePack=false is rejected"
assert_contains "T3 names the runtime-pack property" "PublishAotUsingRuntimePack=true" "$WORK/T3-pack.log"
run_fix T3-use Dump -p:UseNativeAOTRuntime=false; rc=$?
assert_rc 1 $rc "T3 UseNativeAOTRuntime=false is rejected"
assert_contains "T3 names UseNativeAOTRuntime" "UseNativeAOTRuntime=true" "$WORK/T3-use.log"
run_fix T3-mono Dump -p:UseMonoRuntime=true; rc=$?
assert_rc 1 $rc "T3 UseMonoRuntime=true with PublishAot is rejected"
assert_contains "T3 states Mono is unsupported" "do not use Mono" "$WORK/T3-mono.log"
run_fix T3-rid Dump -p:RuntimeIdentifier=linux-arm64; rc=$?
assert_rc 1 $rc "T3 a non-OpenHarmony RID is rejected"
assert_contains "T3 names the required RID" "require an OpenHarmony RuntimeIdentifier" "$WORK/T3-rid.log"
run_fix T3-flag-no-aot Dump -p:PublishAot=false -p:UseNativeAOTRuntime=true; rc=$?
assert_rc 1 $rc "T3 NativeAOT flags without PublishAot are rejected"
assert_contains "T3 names the required PublishAot=true" "only valid with PublishAot=true" "$WORK/T3-flag-no-aot.log"

section "T4 upstream StaticOpenSslLinking inputs"
mkdir -p "$FIX/static" "$FIX/static-override"
: > "$FIX/static/libssl.a"
: > "$FIX/static/libcrypto.a"
: > "$FIX/static-override/custom-crypto.a"
rm -f "$FIX/props.txt"
run_fix T4-static Dump -p:OpenHarmonyStaticOpenSsl=true -p:OpenHarmonyStaticOpenSslDir="$FIX/static"; rc=$?
assert_rc 0 $rc "T4 the legacy static OpenSSL spelling evaluates"
if [ -f "$FIX/props.txt" ]; then
    props | grep -qx 'StaticOpenSslLinking=true' \
        && pass_ "T4 the workload maps to StaticOpenSslLinking=true" \
        || fail_ "T4 StaticOpenSslLinking was not mapped (got: $(props | tr '\n' ' '))"
    props | grep -qx 'StaticOpenSslCryptoArchive=' \
        && pass_ "T4 the runtime-pack direct archive is used by default" \
        || fail_ "T4 StaticOpenSslCryptoArchive defaulted to an override (got: $(props | tr '\n' ' '))"
    props | grep -qF "StaticSslLibs=-L$FIX/static" \
        && pass_ "T4 the library directory feeds StaticSslLibs" \
        || fail_ "T4 StaticSslLibs does not carry the OpenSSL library directory"
fi
# OpenHarmonyStaticCryptoArchive overrides only the direct crypto archive, even when the
# override lives outside OpenHarmonyStaticOpenSslDir.
rm -f "$FIX/props.txt"
run_fix T4-override Dump -p:OpenHarmonyStaticOpenSsl=true -p:OpenHarmonyStaticOpenSslDir="$FIX/static" \
    -p:OpenHarmonyStaticCryptoArchive="$FIX/static-override/custom-crypto.a"; rc=$?
assert_rc 0 $rc "T4 an external OpenHarmonyStaticCryptoArchive override evaluates"
if [ -f "$FIX/props.txt" ]; then
    props | grep -qF "StaticOpenSslCryptoArchive=$FIX/static-override/custom-crypto.a" \
        && pass_ "T4 OpenHarmonyStaticCryptoArchive overrides the direct archive" \
        || fail_ "T4 OpenHarmonyStaticCryptoArchive did not map the override (got: $(props | tr '\n' ' '))"
    props | grep -qF "StaticSslLibs=-L$FIX/static" \
        && pass_ "T4 the override keeps StaticSslLibs on OpenHarmonyStaticOpenSslDir" \
        || fail_ "T4 OpenHarmonyStaticCryptoArchive changed StaticSslLibs"
fi
# Mapping from OpenHarmonyStaticCryptoArchive must not depend on Dir being set: without Dir
# the validation error names the missing OpenHarmonyStaticOpenSslDir, not the archive.
rm -f "$FIX/props.txt"
run_fix T4-archive-only Dump -p:OpenHarmonyStaticCryptoArchive="$FIX/static-override/custom-crypto.a"; rc=$?
assert_rc 1 $rc "T4 OpenHarmonyStaticCryptoArchive alone still requires OpenHarmonyStaticOpenSslDir"
assert_contains "T4 archive-only error names OpenHarmonyStaticOpenSslDir" "requires OpenHarmonyStaticOpenSslDir" "$WORK/T4-archive-only.log"
assert_contains "T4 archive-only error names the override" "OpenHarmonyStaticCryptoArchive" "$WORK/T4-archive-only.log"
# An explicit OpenHarmonyStaticOpenSsl=false turns static linking off even with stale paths.
rm -f "$FIX/props.txt"
run_fix T4-explicit-off Dump -p:OpenHarmonyStaticOpenSsl=false -p:OpenHarmonyStaticOpenSslDir="$FIX/static"; rc=$?
assert_rc 0 $rc "T4 OpenHarmonyStaticOpenSsl=false with a Dir evaluates"
if [ -f "$FIX/props.txt" ]; then
    props | grep -qx 'StaticOpenSslLinking=' \
        && pass_ "T4 explicit false disables StaticOpenSslLinking despite a stale Dir" \
        || fail_ "T4 explicit false did not disable StaticOpenSslLinking (got: $(props | tr '\n' ' '))"
fi
# A missing staged archive in Dir no longer matters: the runtime pack provides it.
rm -f "$FIX/static/libSystem.Security.Cryptography.Native.OpenSsl.a"
rm -f "$FIX/props.txt"
run_fix T4-no-staged-archive Dump -p:OpenHarmonyStaticOpenSsl=true -p:OpenHarmonyStaticOpenSslDir="$FIX/static"; rc=$?
assert_rc 0 $rc "T4 static OpenSSL evaluates without a staged crypto archive"
assert_contains "T4 runtime-pack archive message is emitted" "using runtime-pack direct crypto archive" "$WORK/T4-no-staged-archive.log"
# An explicit missing override still fails validation with an actionable error.
run_fix T4-missing-override Dump -p:OpenHarmonyStaticOpenSsl=true -p:OpenHarmonyStaticOpenSslDir="$FIX/static" \
    -p:OpenHarmonyStaticCryptoArchive="$FIX/static-override/missing.a"; rc=$?
assert_rc 1 $rc "T4 a missing explicit crypto archive override fails validation"
assert_contains "T4 missing override error names the override path" "overridden NativeAOT crypto archive was not found" "$WORK/T4-missing-override.log"
rm -f "$FIX/static/libssl.a"
run_fix T4-missing Dump -p:OpenHarmonyStaticOpenSsl=true -p:OpenHarmonyStaticOpenSslDir="$FIX/static"; rc=$?
assert_rc 1 $rc "T4 a missing libssl.a fails validation"

log "checks: $CHECKS, failed: $FAILED, skipped: $SKIP"
if [ "$FAILED" -gt 0 ]; then
    log "SELFTEST FAILED - work dir kept: $WORK"
    exit 1
fi
log "SELFTEST OK - standard NativeAOT defaults, labels, validation and static-OpenSSL inputs hold"
exit 0
