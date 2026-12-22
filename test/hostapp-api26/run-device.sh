#!/bin/sh
# Build, sign, install, launch and validate the OpenHarmony HostApp product smoke
# (PlatformImage + Maps + BlazorWebView) on an OpenHarmony device. Defaults to API 26;
# select another API band with HOSTAPP_API (e.g. 20) or HOSTAPP_TFM.
#
# Usage:
#   DOTNET=<dotnet-with-openharmony-12-workload> \
#   DEVICE=<hdc-serial-or-empty> \
#   ARKTS_ABC=<UI shell modules.abc for demo.example.com> \
#   STATIC_OPENSSL_DIR=<dir with libssl.a/libcrypto.a/crypto archive> \
#   SIGN_CONFIG=$HOME/.ohos/config OHOS_ENC_PWD=<studio-encrypted-p12-password> \
#   sh test/hostapp-api26/run-device.sh
#
# Requirements / environment:
#   DOTNET                  .NET 12 SDK with OpenHarmony workload 1.0.22 / Sdk 1.0.9
#   HDC                     hdc binary (default: hdc on PATH)
#   DEVICE                  optional hdc target serial (e.g. 127.0.0.1:44041)
#   MAUI_REPO               maui-ohos checkout (default: sibling ../maui-ohos)
#   BUNDLE                  HAP bundle name (default: demo.example.com)
#   ARKTS_ABC               UI shell abc matching BUNDLE; when empty the script builds it via
#                           scripts/build-arkts-shell.sh with Sdk template pack 1.0.8
#   STATIC_OPENSSL_DIR      static OpenSSL 3.5.10 asset directory; its
#                           libSystem.Security.Cryptography.Native.OpenSsl.a is passed as the
#                           NativeAOT crypto archive so ILCompiler does not build OpenSSL from
#                           source
#   SIGN_MODE               huawei (default, profile-bound bundle), device (SDK test
#                           profile with UDID; rejected on API 26 by current images), or
#                           external (Huawei-issued profile + own p12/cer via --external)
#   SIGN_CONFIG             Huawei profile/config directory (default: $HOME/.ohos/config)
#   OHOS_ENC_PWD            Studio-encrypted p12 password for SIGN_MODE=huawei
#   UDID                    device UDID (required for device and external signing)
#   SIGN_PROFILE            external debug .p7b profile (SIGN_MODE=external)
#   SIGN_KEY                external .p12 keystore (SIGN_MODE=external)
#   SIGN_CERT               external app certificate chain .cer (SIGN_MODE=external)
#   SIGN_KEY_ALIAS          external p12 key alias (default: releasekey)
#   SIGN_KEY_PWD_FILE       file containing the external p12 password
#   COMPILE_SDK_TYPE        optional OpenHarmonyCompileSdkType override (e.g. HarmonyOS)
#   COMPILE_SDK_VERSION     optional OpenHarmonyCompileSdkVersion override (e.g. 6.0.2.130);
#                           both compileSdk values are required for API 20-band HAP installs
#                           on HarmonyOS 6.0.2.130 retail images (otherwise 9568297)
#   OHOS_SDK_ROOT           OpenHarmony SDK root (default: ~/.harmonybrew/opt/ohos-sdk)
#   OUT                     output directory (default: test/hostapp-api26/out for API 26,
#                           test/hostapp-api26/out/api<api> for other API bands)
#   HOSTAPP_NO_RESTORE=1    pass --no-restore to dotnet publish (default restores first)
#   HOSTAPP_API             target OpenHarmony API band (default 26; e.g. 20, 23)
#   HOSTAPP_TFM             explicit TFM (default net12.0-openharmony$(HOSTAPP_API).0)
#   BUILD_ONLY=1            publish and sign the HAP, then exit without installing
#   RUN_BENCH=1             run the 12 MP decode/downsize/resize/4K-save benchmark in the smoke
#   WAIT_SECONDS            device wait budget (default 20)
#   KEEP_APP=1              leave the app installed/stopped instead of uninstalling
#
# The Huawei signing profile must be bound to BUNDLE (the default demo.example.com is the
# profile identity available in the validation environment); the SDK OpenHarmony test cert
# chain is rejected by API 26 install (code 9568257).
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$HERE/../.." && pwd)"
DOTNET="${DOTNET:-dotnet}"
HDC="${HDC:-hdc}"
DEVICE="${DEVICE:-}"
BUNDLE="${BUNDLE:-demo.example.com}"
MAUI_REPO="${MAUI_REPO:-$(cd "$W/../maui-ohos" 2>/dev/null && pwd || true)}"
ARKTS_ABC="${ARKTS_ABC:-${OPENHARMONY_ARKTS_MODULES_ABC:-}}"
STATIC_OPENSSL_DIR="${STATIC_OPENSSL_DIR:-${OPENHARMONY_AOT_STATIC_OPENSSL_DIR:-}}"
SIGN_MODE="${SIGN_MODE:-huawei}"
SIGN_CONFIG="${SIGN_CONFIG:-${HOME}/.ohos/config}"
UDID="${UDID:-}"
SIGN_PROFILE="${SIGN_PROFILE:-}"
SIGN_KEY="${SIGN_KEY:-}"
SIGN_CERT="${SIGN_CERT:-}"
SIGN_KEY_ALIAS="${SIGN_KEY_ALIAS:-releasekey}"
SIGN_KEY_PWD_FILE="${SIGN_KEY_PWD_FILE:-}"
COMPILE_SDK_TYPE="${COMPILE_SDK_TYPE:-}"
COMPILE_SDK_VERSION="${COMPILE_SDK_VERSION:-}"
OHOS_SDK_ROOT="${OHOS_SDK_ROOT:-${HOME}/.harmonybrew/opt/ohos-sdk}"
HOSTAPP_API="${HOSTAPP_API:-}"
HOSTAPP_TFM="${HOSTAPP_TFM:-}"
OUT="${OUT:-}"
OUT_WAS_SET=0
if [ -n "$OUT" ]; then
    OUT_WAS_SET=1
fi
RUN_BENCH="${RUN_BENCH:-0}"
BUILD_ONLY="${BUILD_ONLY:-0}"
WAIT_SECONDS="${WAIT_SECONDS:-20}"
HOSTAPP_NO_RESTORE="${HOSTAPP_NO_RESTORE:-0}"
KEEP_APP="${KEEP_APP:-0}"

while [ $# -gt 0 ]; do
    case "$1" in
        --device) DEVICE="$2"; shift 2 ;;
        --bundle) BUNDLE="$2"; shift 2 ;;
        --out) OUT="$2"; OUT_WAS_SET=1; shift 2 ;;
        --api) HOSTAPP_API="$2"; shift 2 ;;
        --tfm) HOSTAPP_TFM="$2"; shift 2 ;;
        --sign-mode) SIGN_MODE="$2"; shift 2 ;;
        --udid) UDID="$2"; shift 2 ;;
        --sign-profile) SIGN_PROFILE="$2"; shift 2 ;;
        --sign-key) SIGN_KEY="$2"; shift 2 ;;
        --sign-cert) SIGN_CERT="$2"; shift 2 ;;
        --sign-key-alias) SIGN_KEY_ALIAS="$2"; shift 2 ;;
        --sign-key-pwd-file) SIGN_KEY_PWD_FILE="$2"; shift 2 ;;
        --compile-sdk-type) COMPILE_SDK_TYPE="$2"; shift 2 ;;
        --compile-sdk-version) COMPILE_SDK_VERSION="$2"; shift 2 ;;
        --bench) RUN_BENCH=1; shift ;;
        --build-only) BUILD_ONLY=1; shift ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done

if [ -n "$HOSTAPP_API" ] && [ -n "$HOSTAPP_TFM" ]; then
    derived="net12.0-openharmony${HOSTAPP_API}.0"
    if [ "$HOSTAPP_TFM" != "$derived" ]; then
        echo "ERROR: HOSTAPP_API=$HOSTAPP_API and HOSTAPP_TFM=$HOSTAPP_TFM disagree" >&2
        exit 2
    fi
fi
if [ -z "$HOSTAPP_TFM" ]; then
    HOSTAPP_API="${HOSTAPP_API:-26}"
    HOSTAPP_TFM="net12.0-openharmony${HOSTAPP_API}.0"
fi
TFM="$HOSTAPP_TFM"
TFM_API="$(printf '%s' "$TFM" | sed -n 's/^net[0-9][0-9]*\.0-openharmony\([0-9][0-9]*\)\.0$/\1/p')"
if [ -z "$TFM_API" ]; then
    echo "ERROR: unsupported OpenHarmony TFM '$TFM' (expected net12.0-openharmony<api>.0)" >&2
    exit 2
fi
if [ -n "$HOSTAPP_API" ] && [ "$HOSTAPP_API" != "$TFM_API" ]; then
    echo "ERROR: HOSTAPP_API=$HOSTAPP_API disagrees with TFM '$TFM'" >&2
    exit 2
fi
API="$TFM_API"
if [ "$OUT_WAS_SET" = 0 ]; then
    if [ "$API" = 26 ]; then
        OUT="$HERE/out"
    else
        OUT="$HERE/out/api${API}"
    fi
fi
case "$SIGN_MODE" in
    huawei|device|external) ;;
    *) echo "ERROR: SIGN_MODE must be huawei, device or external" >&2; exit 2 ;;
esac
[ -n "$MAUI_REPO" ] && [ -f "$MAUI_REPO/src/Controls/tests/TestCases.HostApp/Controls.TestCases.HostApp.csproj" ] || {
    echo "ERROR: maui-ohos checkout not found at MAUI_REPO='$MAUI_REPO' (set MAUI_REPO)" >&2
    exit 1
}
[ -x "$OHOS_SDK_ROOT/toolchains/lib/hap-sign-tool" ] || {
    echo "ERROR: bad OHOS_SDK_ROOT='$OHOS_SDK_ROOT' (hap-sign-tool missing)" >&2
    exit 1
}
[ -n "$STATIC_OPENSSL_DIR" ] && [ -f "$STATIC_OPENSSL_DIR/libSystem.Security.Cryptography.Native.OpenSsl.a" ] || {
    echo "ERROR: STATIC_OPENSSL_DIR must contain libSystem.Security.Cryptography.Native.OpenSsl.a" >&2
    exit 2
}
if [ "$SIGN_MODE" = huawei ]; then
    [ -n "${OHOS_ENC_PWD:-}" ] || { echo "ERROR: OHOS_ENC_PWD is required for SIGN_MODE=huawei" >&2; exit 2; }
    [ -d "$SIGN_CONFIG" ] || { echo "ERROR: SIGN_CONFIG not found: $SIGN_CONFIG" >&2; exit 2; }
elif [ "$SIGN_MODE" = external ]; then
    [ -n "$UDID" ] || { echo "ERROR: UDID is required for SIGN_MODE=external" >&2; exit 2; }
    [ -n "$SIGN_PROFILE" ] && [ -f "$SIGN_PROFILE" ] || { echo "ERROR: SIGN_PROFILE (.p7b) not found: $SIGN_PROFILE" >&2; exit 2; }
    [ -n "$SIGN_KEY" ] && [ -f "$SIGN_KEY" ] || { echo "ERROR: SIGN_KEY (.p12) not found: $SIGN_KEY" >&2; exit 2; }
    [ -n "$SIGN_CERT" ] && [ -f "$SIGN_CERT" ] || { echo "ERROR: SIGN_CERT (.cer) not found: $SIGN_CERT" >&2; exit 2; }
    [ -n "$SIGN_KEY_PWD_FILE" ] && [ -f "$SIGN_KEY_PWD_FILE" ] || { echo "ERROR: SIGN_KEY_PWD_FILE not found: $SIGN_KEY_PWD_FILE" >&2; exit 2; }
    [ -n "$SIGN_KEY_ALIAS" ] || { echo "ERROR: SIGN_KEY_ALIAS is required for SIGN_MODE=external" >&2; exit 2; }
else
    [ -n "$UDID" ] || { echo "ERROR: UDID is required for SIGN_MODE=device" >&2; exit 2; }
fi
if [ -n "$COMPILE_SDK_TYPE" ] || [ -n "$COMPILE_SDK_VERSION" ]; then
    [ -n "$COMPILE_SDK_TYPE" ] && [ -n "$COMPILE_SDK_VERSION" ] || {
        echo "ERROR: COMPILE_SDK_TYPE and COMPILE_SDK_VERSION must be set together" >&2
        exit 2
    }
fi
DOTNET_DIR="${DOTNET_ROOT:-}"
if [ -z "$DOTNET_DIR" ]; then
    DOTNET_BIN="$(command -v "$DOTNET" 2>/dev/null || true)"
    if [ -n "$DOTNET_BIN" ]; then
        DOTNET_DIR="$(dirname "$DOTNET_BIN")"
    fi
fi
if [ -n "$DOTNET_DIR" ]; then
    # The workload packs are banded: API 20-22 resolve the 20.0 Ref/Runtime packs and
    # API 23-26 resolve the 26.0 packs (OpenHarmony.PlatformItems.targets).
    if [ "$API" -lt 23 ]; then
        PACK_BAND="20.0"
    else
        PACK_BAND="26.0"
    fi
    REF_PACK="$DOTNET_DIR/packs/Microsoft.OpenHarmony.Ref.${PACK_BAND}"
    RUNTIME_PACK="$DOTNET_DIR/packs/Microsoft.OpenHarmony.Runtime.${PACK_BAND}.openharmony-arm64"
    if [ ! -d "$REF_PACK" ] || [ ! -d "$RUNTIME_PACK" ]; then
        echo "ERROR: OpenHarmony API ${API} requires pack band ${PACK_BAND} under $DOTNET_DIR/packs" >&2
        echo "       need Microsoft.OpenHarmony.Ref.${PACK_BAND} and Microsoft.OpenHarmony.Runtime.${PACK_BAND}.openharmony-arm64 for $TFM" >&2
        echo "       installed pack bands: $(ls -d "$DOTNET_DIR"/packs/Microsoft.OpenHarmony.Runtime.*.openharmony-arm64 2>/dev/null | sed 's/.*Runtime\.\([0-9]*\.[0-9]*\)\..*/\1/' | tr '\n' ' ')" >&2
        exit 1
    fi
fi
mkdir -p "$OUT"

HDC_BASE="$HDC"
if [ -n "$DEVICE" ]; then
    HDC_BASE="$HDC -t $DEVICE"
fi

CLEANUP_APP=0
TIMEOUT_OVERRIDE=0
cleanup() {
    if [ "$TIMEOUT_OVERRIDE" = 1 ]; then
        $HDC_BASE shell power-shell timeout -r >/dev/null 2>&1 || true
        TIMEOUT_OVERRIDE=0
    fi
    if [ "$CLEANUP_APP" = 1 ] && [ "$KEEP_APP" != 1 ]; then
        $HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
        $HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
    fi
}
trap cleanup 0 1 2 3 15

if [ -z "$ARKTS_ABC" ]; then
    mkdir -p "$OUT/shell"
    echo "==> building UI shell abc for $BUNDLE (Sdk template pack 1.0.8)"
    ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" \
        ARKTS_TEMPLATE_PACK_VERSION=1.0.8 \
        ARKTS_SHELL_BUNDLE_NAME="$BUNDLE" \
        ARKTS_SHELL_VARIANT=ui \
        OUT_DIR="$OUT/shell/ets" \
        sh scripts/build-arkts-shell.sh ) > "$OUT/build-shell.log" 2>&1 || {
        tail -30 "$OUT/build-shell.log" >&2
        echo "ERROR: build-arkts-shell failed (set ARKTS_ABC to reuse a prebuilt shell)" >&2
        exit 1
    }
    ARKTS_ABC="$OUT/shell/ets/modules.abc"
fi
[ -f "$ARKTS_ABC" ] || { echo "ERROR: ARKTS_ABC not found: $ARKTS_ABC" >&2; exit 1; }

echo "==> publishing HostApp $TFM ($BUNDLE, NativeAOT, static OpenSSL, API $API)"
HOSTAPP="$MAUI_REPO/src/Controls/tests/TestCases.HostApp/Controls.TestCases.HostApp.csproj"
set -- publish "$HOSTAPP" -c Release -f "$TFM" -r openharmony-arm64 \
    -p:MauiSamplePlatforms="$TFM" \
    -p:OpenHarmonyTargetFrameworkVersion="${API}.0" \
    -p:IncludeOpenHarmonyTargetFrameworks=true \
    -p:IncludeAndroidTargetFrameworks=false \
    -p:IncludeIosTargetFrameworks=false \
    -p:IncludeMacCatalystTargetFrameworks=false \
    -p:IncludeWindowsTargetFrameworks=false \
    -p:IncludeMacOSTargetFrameworks=false \
    -p:_UseNativeAot=true \
    -p:NativeAotSupported=true \
    -p:OpenHarmonyStaticOpenSsl=true \
    -p:OpenHarmonyStaticOpenSslDir="$STATIC_OPENSSL_DIR" \
    -p:OpenHarmonyStaticCryptoArchive="$STATIC_OPENSSL_DIR/libSystem.Security.Cryptography.Native.OpenSsl.a" \
    -p:OpenHarmonyHapPackage=true \
    -p:OpenHarmonyRuntimeMode=aot \
    -p:OpenHarmonyUIPage=pages/Index \
    -p:OpenHarmonyArktsModulesAbc="$ARKTS_ABC" \
    -p:OpenHarmonyBundleName="$BUNDLE" \
    -p:OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
    -p:OpenHarmonyHapSigning=false \
    -p:CopyOutputSymbolsToPublishDirectory=false \
    -v:m
if [ -n "$COMPILE_SDK_TYPE" ]; then
    set -- "$@" -p:OpenHarmonyCompileSdkType="$COMPILE_SDK_TYPE"
    set -- "$@" -p:OpenHarmonyCompileSdkVersion="$COMPILE_SDK_VERSION"
fi
if [ "$HOSTAPP_NO_RESTORE" = 1 ]; then
    set -- "$@" --no-restore
fi
"$DOTNET" "$@" > "$OUT/publish.log" 2>&1 || {
    tail -50 "$OUT/publish.log" >&2
    echo "ERROR: HostApp publish failed" >&2
    exit 1
}
UNSIGNED="$(find "$MAUI_REPO/artifacts/bin/Controls.TestCases.HostApp/Release/$TFM/openharmony-arm64" -maxdepth 1 -name 'Controls.TestCases.HostApp-unsigned.hap' 2>/dev/null | head -1)"
[ -n "$UNSIGNED" ] || { echo "ERROR: no unsigned HostApp hap under artifacts/bin" >&2; exit 1; }
cp "$UNSIGNED" "$OUT/hostapp-unsigned.hap"
SIGNED="$OUT/hostapp-signed.hap"

echo "==> signing ($SIGN_MODE)"
if [ "$SIGN_MODE" = huawei ]; then
    ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" OHOS_ENC_PWD="$OHOS_ENC_PWD" \
        sh scripts/sign-for-device.sh --huawei "$SIGN_CONFIG" \
            --unsigned "$OUT/hostapp-unsigned.hap" --out "$SIGNED" ) > "$OUT/sign.log" 2>&1 || {
        tail -30 "$OUT/sign.log" >&2
        echo "ERROR: Huawei signing failed" >&2
        exit 1
    }
elif [ "$SIGN_MODE" = external ]; then
    ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" \
        sh scripts/sign-for-device.sh --external \
            --profile "$SIGN_PROFILE" --key "$SIGN_KEY" --key-alias "$SIGN_KEY_ALIAS" \
            --expect-udid "$UDID" --cert "$SIGN_CERT" --key-pwd-file "$SIGN_KEY_PWD_FILE" \
            --unsigned "$OUT/hostapp-unsigned.hap" --out "$SIGNED" ) > "$OUT/sign.log" 2>&1 || {
        tail -30 "$OUT/sign.log" >&2
        echo "ERROR: external signing failed" >&2
        exit 1
    }
else
    ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" \
        sh scripts/sign-for-device.sh "$UDID" --bundle "$BUNDLE" \
            --unsigned "$OUT/hostapp-unsigned.hap" --out "$SIGNED" ) > "$OUT/sign.log" 2>&1 || {
        tail -30 "$OUT/sign.log" >&2
        echo "ERROR: device signing failed" >&2
        exit 1
    }
fi
[ -f "$SIGNED" ] || { echo "ERROR: signed HAP not produced: $SIGNED" >&2; exit 1; }
if [ "$(unzip -p "$SIGNED" libs/arm64-v8a/runtime-mode.txt 2>/dev/null | tr -d '\r\n')" != "aot" ]; then
    echo "ERROR: signed HAP is not runtime-mode=aot" >&2
    exit 1
fi
unzip -l "$SIGNED" libs/arm64-v8a/libControls.TestCases.HostApp.so >/dev/null 2>&1 || {
    echo "ERROR: signed HAP lacks the NativeAOT app library" >&2
    exit 1
}
if [ "$BUILD_ONLY" = 1 ]; then
    echo "==> build-only: signed HAP at $SIGNED (API $API device launch skipped)"
    echo "hostapp api${API} product smoke build: OK"
    exit 0
fi

echo "==> installing and launching product smoke on device"
CLEANUP_APP=1
$HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE install -r "$SIGNED" > "$OUT/install.log" 2>&1 || {
    cat "$OUT/install.log" >&2
    echo "ERROR: HAP install failed" >&2
    exit 1
}
$HDC_BASE shell power-shell wakeup >/dev/null 2>&1 || true
# Keep the screen on for the validation window (the device's default auto-lock can
# lock the screen while the AOT HAP is being built/signed and reject aa start with
# 10106102). This is an override only; restore the device idle timeout afterwards with
# `hdc shell power-shell timeout -r`.
$HDC_BASE shell power-shell timeout -o 21600000 >/dev/null 2>&1 || true
TIMEOUT_OVERRIDE=1
$HDC_BASE shell hilog -r >/dev/null 2>&1 || true
if [ "$RUN_BENCH" = 1 ]; then
    $HDC_BASE shell aa start -a EntryAbility -b "$BUNDLE" --ps mauiProductSmoke 1 --ps mauiProductBench 1 > "$OUT/start.log" 2>&1 || true
else
    $HDC_BASE shell aa start -a EntryAbility -b "$BUNDLE" --ps mauiProductSmoke 1 > "$OUT/start.log" 2>&1 || true
fi
cat "$OUT/start.log"
case "$(cat "$OUT/start.log")" in
    *10106102*|*"screen is locked"*)
        echo "ERROR: device screen is locked (aa start 10106102); unlock the device and retry" >&2
        exit 1 ;;
esac
grep -q 'start ability successfully' "$OUT/start.log" || {
    echo "ERROR: aa start failed (see $OUT/start.log)" >&2
    exit 1
}

HILOG="$OUT/device-hilog.txt"
if [ "$RUN_BENCH" = 1 ] && [ "$WAIT_SECONDS" = 20 ]; then
    WAIT_SECONDS=90
fi
i=0
while [ "$i" -lt "$WAIT_SECONDS" ]; do
    $HDC_BASE shell hilog -x > "$HILOG" 2>/dev/null || true
    if grep -aq '\[PRODUCTSMOKE\] summary image=True maps=True blazor=True draw=True' "$HILOG"; then
        if [ "$RUN_BENCH" != 1 ] || grep -aq '\[PRODUCTBENCH\]' "$HILOG"; then
            break
        fi
    fi
    i=$((i + 1))
    sleep 1
done
if ! grep -aq '\[PRODUCTSMOKE\] summary image=True maps=True blazor=True draw=True' "$HILOG"; then
    echo "ERROR: product smoke did not report success within ${WAIT_SECONDS}s" >&2
    grep -aE 'PRODUCTSMOKE|platformimage|maps fail|blazor fail|Unhandled|Exception' "$HILOG" | tail -60 >&2 || true
    exit 1
fi
if [ "$RUN_BENCH" = 1 ]; then
    grep -aq '\[PRODUCTBENCH\]' "$HILOG" || {
        echo "ERROR: product benchmark did not report within ${WAIT_SECONDS}s" >&2
        grep -aE 'PRODUCTBENCH|PRODUCTSMOKE|Unhandled|Exception' "$HILOG" | tail -40 >&2 || true
        exit 1
    }
fi

python3 - "$HILOG" "$BUNDLE" "$RUN_BENCH" <<'PY'
import sys
path, bundle, run_bench = sys.argv[1:4]
lines = open(path, errors='replace').read().splitlines()
app_lines = [line for line in lines if bundle in line]

def require(needle, label):
    if not any(needle in line for line in app_lines):
        raise SystemExit(f"FAIL: missing [{label}] ({needle}) in {path}")

def forbid(needle, label):
    bad = [line for line in app_lines if needle in line]
    if bad:
        raise SystemExit(f"FAIL: forbidden [{label}] ({needle}) in {path}:\n" + "\n".join(bad[:5]))

require('[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True', 'product smoke summary')
require('mapHandler=MapHandler', 'MapHandler attached')
require('blazorHandler=OpenHarmonyBlazorWebViewHandler', 'OpenHarmonyBlazorWebViewHandler attached')
require('component=initialized', 'Blazor component initialized')
require('image[source=2x3 identity=ok down=1x2 noUpscale=2x3 fit=4x4 bleed=4x4 stretch=4x4', 'PlatformImage smoke cases')
require('pixels=ok validation=ok metadata=ok', 'PlatformImage pixel, validation, and EXIF metadata checks')
require('maps[handler=MapHandler pin=1 region=10km]', 'Maps pin/region case')
require('blazor[handler=OpenHarmonyBlazorWebViewHandler hostPage=OpenHarmonyBlazorSmoke/index.html component=initialized]', 'Blazor mount case')
require('BlazorWebHost: marker: BLZ_DIAG start hostPage=OpenHarmonyBlazorSmoke/index.html', 'BlazorWebView manager started')
require('BlazorWebHost: marker: BLZ_DIAG page-attached=True', 'Blazor page attached')
if not any('BlazorWebHost: marker: BLZ_DIAG eval out' in line and '["RenderBatch"' in line and 'result="ok"' in line for line in app_lines):
    raise SystemExit(f"FAIL: missing Blazor RenderBatch delivery to ArkWeb in {path}")
for needle, label in (
    ('platformimage fail', 'PlatformImage failure'),
    ('maps fail', 'Maps failure'),
    ('maps move fail', 'Maps MoveToRegion failure'),
    ('blazor fail', 'Blazor failure'),
    ('Unhandled exception', 'unhandled exception'),
):
    forbid(needle, label)
if run_bench == '1':
    require('[PRODUCTBENCH] source=4000x3000', 'benchmark summary')
    require('downsize=', 'benchmark downsize')
    require('resize=', 'benchmark resize')
    require('saveJpeg=', 'benchmark jpeg save')
    require('jpegDownsize=', 'benchmark JPEG downsize')
    require('jpegPng=', 'benchmark JPEG to PNG conversion')
    require('overall=ok', 'benchmark ok')
    forbid('[PRODUCTBENCH] fail', 'benchmark failure')
print('hostapp product smoke assertions: OK')
PY

$HDC_BASE shell snapshot_display -f /data/local/tmp/hostapp-products.jpeg >/dev/null 2>&1 || true
$HDC_BASE file recv /data/local/tmp/hostapp-products.jpeg "$OUT/device-screenshot.jpeg" >/dev/null 2>&1 || true
if [ -s "$OUT/device-screenshot.jpeg" ]; then
    echo "==> screenshot: $OUT/device-screenshot.jpeg"
fi
echo "==> hostapp product smoke logs: $OUT"
echo "hostapp api${API} product smoke: OK"
