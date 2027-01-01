#!/bin/sh
# Builds the x64 feasibility probe HAPs from this directory using an installed
# x64-capable 12.0 OpenHarmony SDK/workload. No device or QEMU is needed for the
# build half; the resulting unsigned (or signed) HAPs can be installed on a
# KaihongOS 6.1 x86 / OpenHarmony x64 target for the runtime probes.
#
# Usage: test/x64-probes/build-probes.sh [--with-maui] [--with-webview] [--sign]
# Env:
#   X64_DOTNET         dotnet muxer (default: dotnet on PATH)
#   OpenHarmonySdkRoot / OHOS_SDK_ROOT  OpenHarmony SDK root (native tools)
#   X64_LOCAL_FEED     NuGet folder feed containing Microsoft.AspNetCore.App.Internal.Assets
#                      (default: <repo>/.feed; run scripts/fetch-aspnetcore-internal-assets.sh
#                      then scripts/pack-workload-bundle.sh, or point at the bundle feed)
#   X64_PROBE_OUT      output directory (default: <repo>/dist/x64-probes)
#   X64_TZDATA_DIR     optional tzdata zoneinfo directory to bundle into tls-diag
#   X64_MSQUIC_LIB     optional x86_64 OHOS libmsquic.so to bundle into web-full (QUIC/HTTP3)
#   X64_ARKTS_SHELL_ABC optional UI shell modules.abc override (default active Sdk pack shell)
#   X64_MAUI_LIBS      net12.0-openharmony23.0 MAUI slice assemblies dir (--with-maui/--with-webview)
#   X64_HAP_SIGN       with --sign: optional explicit sign (default unsigned)
set -e
W="$(cd "$(dirname "$0")/../.." && pwd)"
DOTNET="${X64_DOTNET:-${DOTNET:-dotnet}}"
SDK_ROOT="${OpenHarmonySdkRoot:-${OHOS_SDK_ROOT:-$HOME/.harmonybrew/opt/ohos-sdk}}"
LOCAL_FEED="${X64_LOCAL_FEED:-$W/.feed}"
OUT="${X64_PROBE_OUT:-$W/dist/x64-probes}"
SDK_PACK_VERSION="${OPENHARMONY_SDK_PACK_VERSION:-1.0.10}"
TFM="net12.0-openharmony23.0"
RID="openharmony-x64"
WITH_MAUI=0
WITH_WEBVIEW=0
SIGN=0
for arg in "$@"; do
    case "$arg" in
        --with-maui) WITH_MAUI=1 ;;
        --with-webview) WITH_WEBVIEW=1 ;;
        --sign) SIGN=1 ;;
        -h|--help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "build-probes: unknown argument $arg" >&2; exit 2 ;;
    esac
done
[ -d "$LOCAL_FEED" ] || { echo "build-probes: local feed missing: $LOCAL_FEED" >&2; exit 1; }
[ -f "$LOCAL_FEED/Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg" ] || {
    echo "build-probes: missing Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg in $LOCAL_FEED; run scripts/fetch-aspnetcore-internal-assets.sh" >&2
    exit 1
}
EXPECTED_ABC="${X64_ARKTS_SHELL_ABC:-$W/packs/Microsoft.OpenHarmony.Sdk/$SDK_PACK_VERSION/templates/ets/modules.ui.abc}"
[ -f "$EXPECTED_ABC" ] || { echo "build-probes: UI shell abc missing: $EXPECTED_ABC" >&2; exit 1; }
EXPECTED_ABC_SHA="$(sha256sum "$EXPECTED_ABC" | cut -d' ' -f1)"
SHELL_EXTRA=""
if [ -n "${X64_ARKTS_SHELL_ABC:-}" ]; then
    SHELL_EXTRA="-p:OpenHarmonyArktsModulesAbc=$X64_ARKTS_SHELL_ABC"
fi
mkdir -p "$OUT"

build_probe() {
    _name="$1"; _dir="$2"; _appname="$3"; shift 3
    _proj="$_dir/$_appname.csproj"
    echo "==> restoring $_name ($_appname)"
    "$DOTNET" restore "$_proj" --source "$LOCAL_FEED" -v:m
    echo "==> publishing $_name"
    "$DOTNET" publish "$_proj" -c Release -r "$RID" --no-restore \
        -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapSigning=false \
        -p:OpenHarmonyRuntimeMode=jit -p:OpenHarmonyAbi=x86_64 \
        -p:OpenHarmonyBundleName=mauidemo.dotnet.springmin.com \
        -p:OpenHarmonyAppName="$_appname" \
        -p:OpenHarmonyUIPage=pages/Index \
        -p:OpenHarmonyFeatures=network \
        -p:OpenHarmonySdkRoot="$SDK_ROOT" \
        -p:BuildInParallel=false -nr:false -v:m -m:1 $SHELL_EXTRA "$@"
    _hap="$_dir/bin/Release/$TFM/$RID/$_appname-unsigned.hap"
    [ -f "$_hap" ] || { echo "build-probes: missing unsigned HAP: $_hap" >&2; exit 1; }
    python3 - "$_hap" "$EXPECTED_ABC_SHA" "${X64_MSQUIC_LIB:-}" <<'PY'
import hashlib, sys, zipfile
hap, expected, msquic = sys.argv[1], sys.argv[2], sys.argv[3]
z = zipfile.ZipFile(hap)
abc = hashlib.sha256(z.read('ets/modules.abc')).hexdigest()
if abc != expected:
    raise SystemExit(f'{hap}: ets/modules.abc sha256 {abc} != active shell {expected}')
if 'libs/x86_64/.dotnet-payload.json' not in z.namelist():
    raise SystemExit(f'{hap}: missing x86_64 payload-in-libs marker')
if msquic and hap.endswith('x64hap-webfull-unsigned.hap'):
    name = 'libs/x86_64/libmsquic.so'
    if name not in z.namelist():
        raise SystemExit(f'{hap}: missing {name} (X64_MSQUIC_LIB={msquic})')
    data = z.read(name)
    if len(data) < 64 or data[:4] != b'\x7fELF' or int.from_bytes(data[18:20], 'little') != 62:
        raise SystemExit(f'{hap}: {name} is not an x86_64 ELF')
print(f'    verified {hap}: abc={abc[:12]}... payload-in-libs ok' + (f' msquic={len(data)}B' if msquic and hap.endswith('x64hap-webfull-unsigned.hap') else ''))
PY
    _out="$OUT/$_appname-unsigned.hap"
    cp -f "$_hap" "$_out"
    if [ "$SIGN" = 1 ]; then
        _signed="$OUT/$_appname.hap"
        sh "$W/packs/Microsoft.OpenHarmony.Sdk/$SDK_PACK_VERSION/templates/scripts/sign-hap.sh" \
            "${X64_SIGN_TOOLCHAIN:-$SDK_ROOT/toolchains/lib}" "$_out" "$_signed" "mauidemo.dotnet.springmin.com"
        echo "    signed: $_signed"
    else
        echo "    unsigned: $_out"
    fi
}

cd "$W/test/x64-probes"
WEB_EXTRA=""
if [ -n "${X64_MSQUIC_LIB:-}" ]; then
    [ -f "$X64_MSQUIC_LIB" ] || { echo "build-probes: X64_MSQUIC_LIB not found: $X64_MSQUIC_LIB" >&2; exit 1; }
    WEB_EXTRA="-p:X64MsquicLib=$X64_MSQUIC_LIB"
fi
# shellcheck disable=SC2086
build_probe web-full "$W/test/x64-probes/web-full" x64hap-webfull $WEB_EXTRA
TLS_EXTRA=""
if [ -n "${X64_TZDATA_DIR:-}" ]; then
    TLS_EXTRA="-p:OpenHarmonyTzDataDir=$X64_TZDATA_DIR"
fi
# shellcheck disable=SC2086
build_probe tls-diag "$W/test/x64-probes/tls-diag" x64hap-tlsdiag \
    -p:OpenHarmonyTrustMode=both \
    -p:OpenHarmonyCaBundle="$W/test/x64-probes/tls-diag/certs/custom-root.pem" \
    $TLS_EXTRA
if [ "$WITH_MAUI" = 1 ] || [ -n "${X64_MAUI_LIBS:-}" ]; then
    [ -n "${X64_MAUI_LIBS:-}" ] || { echo "build-probes: --with-maui needs X64_MAUI_LIBS" >&2; exit 1; }
    build_probe maui-graphics "$W/test/x64-probes/maui-graphics" x64hap-maui \
        -p:MauiLibsDir="$X64_MAUI_LIBS"
fi
if [ "$WITH_WEBVIEW" = 1 ]; then
    [ -n "${X64_MAUI_LIBS:-}" ] || { echo "build-probes: --with-webview needs X64_MAUI_LIBS" >&2; exit 1; }
    build_probe webview "$W/test/x64-probes/webview" x64hap-webview \
        -p:MauiLibsDir="$X64_MAUI_LIBS"
fi
echo "==> x64 probe build complete: $OUT"
ls -l "$OUT"
