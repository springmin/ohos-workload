#!/bin/sh
# Build the 1.0.25 / Sdk 1.0.12 x64 regression probe HAPs from the frozen handoff bundle,
# using the exact candidate Sdk 1.0.12 pack (x64 host 466297ea...), the bundled
# MAUI x64 runtime slice libs, libmsquic.so and tzdata, then sign them with the
# SDK test release profile and create a self-verifying target kit.
#
# Required env:
#   DOTNET_ROOT (or X64_DOTNET)  .NET 12 SDK root (or muxer) where openharmony is installed;
#                                expected SDK 12.0.100-alpha.1.26615.101
#   OHOS_SDK_ROOT (or OpenHarmonySdkRoot)  OpenHarmony 7.0 public SDK x64 root
# Optional env:
#   X64_TZDATA_DIR        tzdata zoneinfo directory (default: /usr/share/zoneinfo)
#   X64_HANDOFF_WORK      build scratch dir (default: $PWD/x64-1.0.25-work)
#   X64_CLEAN_SDK=0       do not uninstall/purge OpenHarmony workload before install
#   MAUI_X64_LIBS         flat MAUI libs dir (default: <handoff>/maui-x64-libs)
#   X64_MSQUIC_LIB        x86_64 libmsquic.so (default: <handoff>/libmsquic.so)
set -eu

HANDOFF="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_TAR="${BUNDLE_TAR:-$HANDOFF/bundle/openharmony-workload-1.0.25.tar.gz}"
BUNDLE_SHA="cc04d93dbf42ad62fb1992e1b75f78fec5b32e1a1223573332dc0917ac19d56a"
SDK_NUPKG_SHA="eb2501143bddbb563cef3a2b00602fe7554ca6e3ee9e8a86a11a5cf44ed716c2"
EXPECTED_HOST_X64="466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077"
EXPECTED_HOST_ARM64="44020cab58e11d3011454dc7551a18f50bc5de74a35238a56764e0d64e3fc823"
EXPECTED_UI_ABC="0a72c956e3d167275c2b06379ef8b9c2992e2f82838c61614437acbae78e994d"
EXPECTED_HEADLESS_ABC="51ebc414d4de1db478478ff050751431c6b1d697cd13efb85c6c3923137d3891"
EXPECTED_MSQUIC_SHA="ff9d6417768f63650fcfff2cc5bb9009041661981ee5fdbc650365fa90f3b885"

die() { echo "ERROR: $*" >&2; exit 1; }
sha() { sha256sum "$1" | cut -d' ' -f1; }

[ -f "$BUNDLE_TAR" ] || die "bundle missing: $BUNDLE_TAR"
[ "$(sha "$BUNDLE_TAR")" = "$BUNDLE_SHA" ] || die "bundle sha256 mismatch: $(sha "$BUNDLE_TAR")"

if [ -n "${X64_DOTNET:-}" ]; then
    DOTNET="$(readlink -f "$X64_DOTNET" 2>/dev/null || printf '%s' "$X64_DOTNET")"
else
    DOTNET_ROOT="${DOTNET_ROOT:-}"
    [ -n "$DOTNET_ROOT" ] || die "set DOTNET_ROOT or X64_DOTNET to the x64 .NET 12 SDK"
    DOTNET="$DOTNET_ROOT/dotnet"
    [ -x "$DOTNET" ] || die "dotnet muxer not executable: $DOTNET"
    DOTNET="$(readlink -f "$DOTNET" 2>/dev/null || printf '%s' "$DOTNET")"
fi
[ -x "$DOTNET" ] || die "dotnet muxer not executable: $DOTNET"
DOTNET_ROOT="$(cd "$(dirname "$DOTNET")" && pwd)"
export DOTNET_ROOT
export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1
DOTNET_VERSION="$("$DOTNET" --version 2>/dev/null || true)"
case "$DOTNET_VERSION" in
    12.0.100|12.0.100-*) ;;
    *) die "expected a .NET SDK 12.0.100 build (handoff tested 12.0.100-alpha.1.26615.101), got '$DOTNET_VERSION' (set X64_DOTNET/DOTNET_ROOT)" ;;
esac

OHOS_SDK_ROOT="${OHOS_SDK_ROOT:-${OpenHarmonySdkRoot:-}}"
[ -n "$OHOS_SDK_ROOT" ] || die "set OHOS_SDK_ROOT to the OpenHarmony 7.0 public SDK x64 root"
TC="${OHOS_SIGN_TOOLCHAIN:-$OHOS_SDK_ROOT/toolchains/lib}"
[ -x "$TC/hap-sign-tool" ] || die "OpenHarmony toolchain missing: $TC/hap-sign-tool"
for f in UnsgnedReleasedProfileTemplate.json OpenHarmony.p12 OpenHarmonyApplication.pem OpenHarmonyProfileRelease.pem; do
    [ -f "$TC/$f" ] || die "OpenHarmony release signing material missing: $TC/$f"
done

TZDIR="${X64_TZDATA_DIR:-/usr/share/zoneinfo}"
for tzf in UTC Etc/UTC Europe/Berlin; do
    [ -f "$TZDIR/$tzf" ] || die "tzdata zoneinfo tree missing $tzf at $TZDIR (set X64_TZDATA_DIR)"
done
TZDIR="$(cd "$TZDIR" && pwd)"
MAUI_LIBS="${MAUI_X64_LIBS:-$HANDOFF/maui-x64-libs}"
[ -f "$MAUI_LIBS/Microsoft.Maui.dll" ] || die "MAUI x64 libs missing: $MAUI_LIBS/Microsoft.Maui.dll"
MAUI_LIBS="$(cd "$MAUI_LIBS" && pwd)"
[ -f "$HANDOFF/maui-x64-libs/SHA256SUMS" ] || die "included maui-x64-libs/SHA256SUMS missing"
( cd "$MAUI_LIBS" && sha256sum -c "$HANDOFF/maui-x64-libs/SHA256SUMS" >/dev/null ) \
    || die "MAUI x64 libs do not match bundled maui-x64-libs/SHA256SUMS"
echo "   OK MAUI x64 libs SHA256SUMS"
MSQUIC="${X64_MSQUIC_LIB:-$HANDOFF/libmsquic.so}"
[ -f "$MSQUIC" ] || die "libmsquic missing: $MSQUIC"
MSQUIC="$(readlink -f "$MSQUIC" 2>/dev/null || printf '%s' "$MSQUIC")"
[ "$(sha "$MSQUIC")" = "$EXPECTED_MSQUIC_SHA" ] || die "libmsquic sha256 mismatch: $(sha "$MSQUIC")"
[ -d "$HANDOFF/ohos-workload-src/test/x64-probes" ] || die "included x64 probe sources missing"
[ -f "$HANDOFF/scripts/sign-hap-release.sh" ] || die "included release signing helper missing"

WORK="${X64_HANDOFF_WORK:-$PWD/x64-1.0.25-work}"
mkdir -p "$WORK"
echo "==> work: $WORK"
echo "==> dotnet: $DOTNET ($DOTNET_VERSION)"
echo "==> OpenHarmony SDK root: $OHOS_SDK_ROOT"
echo "==> tzdata: $TZDIR"

# ---- 1. extract exact candidate bundle and verify it -------------------------
BUNDLE_DIR="$WORK/openharmony-workload-1.0.25"
rm -rf "$BUNDLE_DIR"
tar -xzf "$BUNDLE_TAR" -C "$WORK"
[ -f "$BUNDLE_DIR/feed/Microsoft.OpenHarmony.Sdk.1.0.12.nupkg" ] || die "bundle missing Sdk 1.0.12 nupkg"
[ "$(sha "$BUNDLE_DIR/feed/Microsoft.OpenHarmony.Sdk.1.0.12.nupkg")" = "$SDK_NUPKG_SHA" ] \
    || die "bundle Sdk 1.0.12 nupkg sha mismatch"
[ -f "$BUNDLE_DIR/feed/Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg" ] \
    || die "bundle feed missing Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg"

# ---- 2. force a clean exact install of the candidate workload ---------------
SDK_DIR="$(ls -d "$DOTNET_ROOT"/sdk/*/ | sort -V | tail -1)"
SDK_DIR="${SDK_DIR%/}"
SDK_VERSION="$(basename "$SDK_DIR")"
case "$SDK_VERSION" in
    12.0.100*) ;;
    *) die "unexpected SDK directory '$SDK_VERSION' under $DOTNET_ROOT/sdk" ;;
esac
BAND="$(printf '%s' "$SDK_VERSION" | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+(-[a-z]+\.[0-9]+)?)(\.[0-9]+)*$/\1/')"
[ -n "$BAND" ] || die "could not derive SDK band from '$SDK_VERSION'"
if [ "${X64_CLEAN_SDK:-1}" != 0 ]; then
    echo "==> cleaning previous openharmony workload install/cache in $DOTNET_ROOT"
    "$DOTNET" workload uninstall openharmony >/dev/null 2>&1 || true
    python3 - "$BUNDLE_DIR/manifests/microsoft.net.sdk.openharmony/WorkloadManifest.json" <<'PY' > "$WORK/packs.list"
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
for pid, info in d.get("packs", {}).items():
    print(f"{pid}|{info.get('version','')}")
PY
    NUGET_PKGS="${NUGET_PACKAGES:-$HOME/.nuget/packages}"
    while IFS='|' read -r pid ver; do
        [ -n "$pid" ] || continue
        rm -rf "$DOTNET_ROOT/packs/$pid/$ver"
        rm -rf "$DOTNET_ROOT/metadata/workloads/InstalledPacks/v1/$pid/$ver"
        lc="$(printf '%s' "$pid" | tr 'A-Z' 'a-z')"
        rm -rf "$NUGET_PKGS/$lc/$ver"
    done < "$WORK/packs.list"
    for marker in "$DOTNET_ROOT"/metadata/workloads/*/InstalledWorkloads/openharmony \
                  "$DOTNET_ROOT"/metadata/workloads/*/*/InstalledWorkloads/openharmony; do
        if [ -e "$marker" ]; then rm -f "$marker"; fi
    done
    rm -rf "$DOTNET_ROOT/sdk-manifests/$BAND/microsoft.net.sdk.openharmony"
fi
sh "$BUNDLE_DIR/install-ohos-workload.sh" --dotnet "$DOTNET" "$BUNDLE_DIR"
"$DOTNET" workload list | sed 's/^/   /' || true

# ---- 3. verify installed Sdk 1.0.12 contents (V0) ---------------------------
SDK_PACK="$DOTNET_ROOT/packs/Microsoft.OpenHarmony.Sdk/1.0.12"
[ -d "$SDK_PACK" ] || die "installed Sdk 1.0.12 pack missing: $SDK_PACK"
check_hash() { # <file> <want> <label>
    [ -f "$1" ] || die "$3 missing: $1"
    got="$(sha "$1")"
    [ "$got" = "$2" ] || die "$3 sha256 mismatch: got $got want $2"
    echo "   OK $3"
}
check_hash "$SDK_PACK/hosts/x86_64/libopenharmonyhost.so" "$EXPECTED_HOST_X64" "x64 host"
check_hash "$SDK_PACK/hosts/arm64-v8a/libopenharmonyhost.so" "$EXPECTED_HOST_ARM64" "arm64 host"
check_hash "$SDK_PACK/templates/ets/modules.ui.abc" "$EXPECTED_UI_ABC" "UI shell abc"
check_hash "$SDK_PACK/templates/ets/modules.abc" "$EXPECTED_HEADLESS_ABC" "headless shell abc"
grep -Fq 'Include="ohos.permission.GET_NETWORK_INFO"' "$SDK_PACK/targets/OpenHarmony.Hap.targets" \
    || die "Sdk 1.0.12 OpenHarmony.Hap.targets missing GET_NETWORK_INFO include"
grep -Fq '<Reason>$string:permission_reason_network_info</Reason>' "$SDK_PACK/targets/OpenHarmony.Hap.targets" \
    || die "Sdk 1.0.12 OpenHarmony.Hap.targets missing permission_reason_network_info reason"
grep -Fq '"permission_reason_network_info"' "$SDK_PACK/templates/resources/base/element/string.json" \
    || die "Sdk 1.0.12 string.json missing permission_reason_network_info"
echo "   OK network GET_NETWORK_INFO target + reason string"
grep -Fq 'requires API 23 or later' "$SDK_PACK/targets/OpenHarmony.MinApi.targets" \
    || die "Sdk 1.0.12 OpenHarmony.MinApi.targets missing x64 API<23 fail-closed guard"
echo "   OK x64 API<23 MinApi guard present"

# ---- 3b. API22 x64 fail / API23 x64 pass build contract ---------------------
# The contract fixture lives outside test/x64-probes, so embed the same
# KnownFrameworkReference runtime-pack version alignment as the probe
# Directory.Build.targets. This keeps the fixture self-contained on a stock Linux
# SDK (12.0.0-alpha runtime-pack metadata vs the fork's 12.0.0-dev feed) and does
# not rely on an external DirectoryBuildTargetsPath variable.
CONTRACT="$WORK/api23-contract-test"
rm -rf "$CONTRACT"
mkdir -p "$CONTRACT/api22" "$CONTRACT/api23"
unset DirectoryBuildTargetsPath 2>/dev/null || true
cat > "$CONTRACT/Directory.Build.targets" <<'XML'
<Project>
  <ItemGroup Condition=" '$(TargetPlatformIdentifier)' == 'openharmony' and '$(TargetFrameworkVersion)' == 'v12.0' ">
    <KnownFrameworkReference Update="Microsoft.NETCore.App"
                              DefaultRuntimeFrameworkVersion="$(OpenHarmonyNetCoreRuntimePackVersion)"
                              LatestRuntimeFrameworkVersion="$(OpenHarmonyNetCoreRuntimePackVersion)" />
    <KnownFrameworkReference Update="Microsoft.AspNetCore.App"
                              DefaultRuntimeFrameworkVersion="$(OpenHarmonyAspNetCoreRuntimePackVersion)"
                              LatestRuntimeFrameworkVersion="$(OpenHarmonyAspNetCoreRuntimePackVersion)" />
  </ItemGroup>
</Project>
XML
cat > "$CONTRACT/Program.cs" <<'CS'
Console.WriteLine("hello");
CS
cat > "$CONTRACT/api22/api22.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net12.0-openharmony22.0</TargetFramework>
    <RuntimeIdentifier>openharmony-x64</RuntimeIdentifier>
    <OpenHarmonyAbi>x86_64</OpenHarmonyAbi>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
  <ItemGroup><Compile Include="../Program.cs" /></ItemGroup>
</Project>
XML
cat > "$CONTRACT/api23/api23.csproj" <<'XML'
<Project Sdk="Microsoft.NET.Sdk">
  <PropertyGroup>
    <OutputType>Exe</OutputType>
    <TargetFramework>net12.0-openharmony23.0</TargetFramework>
    <RuntimeIdentifier>openharmony-x64</RuntimeIdentifier>
    <OpenHarmonyAbi>x86_64</OpenHarmonyAbi>
    <ImplicitUsings>enable</ImplicitUsings>
    <Nullable>enable</Nullable>
  </PropertyGroup>
  <ItemGroup><Compile Include="../Program.cs" /></ItemGroup>
</Project>
XML
if "$DOTNET" restore "$CONTRACT/api22/api22.csproj" --source "$BUNDLE_DIR/feed" -v:m > "$CONTRACT/api22.log" 2>&1 \
   && "$DOTNET" build "$CONTRACT/api22/api22.csproj" -c Release --no-restore -v:m >> "$CONTRACT/api22.log" 2>&1; then
    tail -30 "$CONTRACT/api22.log" >&2
    die "API22 x64 build unexpectedly succeeded"
fi
grep -Fq 'requires API 23 or later' "$CONTRACT/api22.log" || {
    cat "$CONTRACT/api22.log" >&2
    die "API22 x64 failure did not report the MinApi API23 guard"
}
echo "   OK API22 x64 rejected by MinApi API23 guard"
"$DOTNET" restore "$CONTRACT/api23/api23.csproj" --source "$BUNDLE_DIR/feed" -v:m > "$CONTRACT/api23.log" 2>&1 \
    || { cat "$CONTRACT/api23.log" >&2; die "API23 x64 restore failed"; }
"$DOTNET" build "$CONTRACT/api23/api23.csproj" -c Release --no-restore -v:m >> "$CONTRACT/api23.log" 2>&1 \
    || { cat "$CONTRACT/api23.log" >&2; die "API23 x64 build failed"; }
echo "   OK API23 x64 build succeeded"

# ---- 4. build unsigned probes (webfull, tlsdiag, maui, webview) ---------------
OUT_UNSIGNED="$WORK/x64-probes-1.0.12"
rm -rf "$OUT_UNSIGNED"
(
    cd "$HANDOFF/ohos-workload-src"
    X64_DOTNET="$DOTNET" \
    OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
    X64_LOCAL_FEED="$BUNDLE_DIR/feed" \
    OPENHARMONY_SDK_PACK_VERSION=1.0.12 \
    X64_ARKTS_SHELL_ABC="$SDK_PACK/templates/ets/modules.ui.abc" \
    X64_TZDATA_DIR="$TZDIR" \
    X64_MSQUIC_LIB="$MSQUIC" \
    X64_MAUI_LIBS="$MAUI_LIBS" \
    X64_PROBE_OUT="$OUT_UNSIGNED" \
    sh test/x64-probes/build-probes.sh --with-maui --with-webview
)

# Verify embedded host/abc/permissions and source-pack payloads before signing.
python3 "$HANDOFF/scripts/verify-x64-haps.py" \
    "$OUT_UNSIGNED/x64hap-webfull-unsigned.hap" \
    "$OUT_UNSIGNED/x64hap-tlsdiag-unsigned.hap" \
    "$OUT_UNSIGNED/x64hap-maui-unsigned.hap" \
    --webview "$OUT_UNSIGNED/x64hap-webview-unsigned.hap" \
    --maui-libs "$MAUI_LIBS" --msquic "$MSQUIC"

# ---- 5. sign with the SDK test release profile and build target kit ----------
KIT="$WORK/x64-kit-1.0.25"
rm -rf "$KIT"
mkdir -p "$KIT"
for pair in "x64hap-webfull-unsigned.hap:x64hap-webfull.hap" \
            "x64hap-tlsdiag-unsigned.hap:x64hap-tlsdiag.hap" \
            "x64hap-maui-unsigned.hap:x64hap-maui.hap" \
            "x64hap-webview-unsigned.hap:x64hap-webview.hap"; do
    src="${pair%%:*}"; dst="${pair##*:}"
    echo "==> signing $dst (release profile)"
    sh "$HANDOFF/scripts/sign-hap-release.sh" "$TC" "$OUT_UNSIGNED/$src" "$KIT/$dst"
done
python3 "$HANDOFF/scripts/verify-x64-haps.py" \
    "$KIT/x64hap-webfull.hap" "$KIT/x64hap-tlsdiag.hap" "$KIT/x64hap-maui.hap" \
    --webview "$KIT/x64hap-webview.hap" \
    --maui-libs "$MAUI_LIBS" --msquic "$MSQUIC"
cp -f "$HANDOFF/kit-src/run-x64-probes.sh" "$HANDOFF/kit-src/run-x64-regression.sh" \
      "$HANDOFF/kit-src/collect-x64-results.sh" "$HANDOFF/kit-src/verify-x64-kit.sh" \
      "$HANDOFF/kit-src/verify-x64-kit.ps1" "$KIT/"
cp -f "$HANDOFF/docs/TEST-PLAN.md" "$KIT/"
cp -f "$HANDOFF/README-HANDOFF.md" "$KIT/HANDOFF-README.md"
chmod 0755 "$KIT/run-x64-probes.sh" "$KIT/run-x64-regression.sh" "$KIT/collect-x64-results.sh" "$KIT/verify-x64-kit.sh"
(
    cd "$KIT"
    sha256sum x64hap-webfull.hap x64hap-tlsdiag.hap x64hap-maui.hap x64hap-webview.hap \
        run-x64-probes.sh run-x64-regression.sh collect-x64-results.sh \
        verify-x64-kit.sh verify-x64-kit.ps1 TEST-PLAN.md HANDOFF-README.md > SHA256SUMS
)
sh "$KIT/verify-x64-kit.sh"

{
    echo "OpenHarmony x64 1.0.25 / Sdk 1.0.12 regression probe build provenance ($(date -u '+%Y-%m-%dT%H:%M:%SZ'))"
    echo "dotnet=$DOTNET ($DOTNET_VERSION)"
    echo "dotnet_root=$DOTNET_ROOT"
    echo "ohos_sdk_root=$OHOS_SDK_ROOT"
    echo "tzdata=$TZDIR"
    echo "bundle=$BUNDLE_TAR sha256=$BUNDLE_SHA"
    echo "sdk_nupkg_sha256=$SDK_NUPKG_SHA"
    echo "installed_x64_host=$EXPECTED_HOST_X64"
    echo "installed_arm64_host=$EXPECTED_HOST_ARM64"
    echo "installed_ui_abc=$EXPECTED_UI_ABC"
    echo "installed_headless_abc=$EXPECTED_HEADLESS_ABC"
    echo "x64_minapi_guard=API<23 fail-closed present; API22 x64 restore/build rejected; API23 x64 build passed"
    echo "webview_probe=durable V7 source test/x64-probes/webview (offline HtmlWebViewSource + HTTPS example.com)"
    echo "maui_libs=$MAUI_LIBS (source: handoff maui-x64-libs.SOURCE.txt)"
    echo "probe_source=ohos-workload@4cdc54d test/x64-probes + patches/maui-soak-wait-15m.patch"
    echo "signing=SDK test release profile (os_integration, UDID-free; debug profile not used)"
    echo "hap_verification=scripts/verify-x64-haps.py PASS (all 4 HAPs; includes durable V7 webview)"
    echo "libmsquic=$MSQUIC sha256=$EXPECTED_MSQUIC_SHA"
    echo "kit=$KIT"
    (cd "$KIT" && sha256sum x64hap-webfull.hap x64hap-tlsdiag.hap x64hap-maui.hap x64hap-webview.hap)
} > "$WORK/build-provenance.txt"
cp -f "$WORK/build-provenance.txt" "$KIT/build-provenance.txt"

echo
echo "==> kit ready: $KIT"
echo "    provenance: $WORK/build-provenance.txt"
echo "    copy the kit directory to the KaihongOS x64 VM and run:"
echo "      sh verify-x64-kit.sh && sh run-x64-regression.sh"
