#!/bin/sh
# Publish, sign, install and run the ICU probe HAP on a real OpenHarmony target.
#
# This is the end-to-end gate for full globalization without compat ICU
# aliases: the workload pack stages the validated ICU libraries/data for the
# selected API band, the native host preloads them and exports ICU_DATA, and the
# managed probe asserts culture/date/number/currency/casing/normalization/IDN.
#
# Usage:
#   UDID=<device-udid> sh test/icu-probe/run-device.sh [--api 20|22|26] [--tfm <tfm>]
#
# Env:
#   DOTNET=<dotnet>            SDK with the OpenHarmony workload installed
#   HDC=<hdc>                  device connector (default: hdc)
#   DEVICE=<serial>            optional hdc target serial
#   UDID=<udid>                required for device/external signing
#   BUNDLE=<bundleName>        default mauidemo.dotnet.springmin.com
#   OUT=<dir>                  signed HAP/log output dir (default test/icu-probe/out)
#   OHOS_WORKLOAD_DIR=<dir>    workload checkout (default: repo root)
#   SIGN_MODE=<device|huawei|external> signing path (default device)
#   SIGN_CONFIG=<dir>          Huawei auto-signing material dir (default ~/.ohos/config)
#   SIGN_PASSWORD=<hex>        Studio-encrypted password for SIGN_MODE=huawei
#   SIGN_PROFILE/SIGN_KEY/SIGN_CERT/SIGN_KEY_ALIAS/SIGN_KEY_PWD_FILE
#                              external debug profile + p12 + app cert chain + key password file
#   COMPILE_SDK_TYPE/VERSION   optional OpenHarmonyCompileSdkType/Version overrides
#   ICU_PROBE_TFM=<tfm>        default net11.0-openharmony${API}.0 (use net12.0-openharmony20.0
#                              for a .NET 12 SDK / API 20-22 band run)
#   OPENHARMONY_ARKTS_MODULES_ABC=<file>
#                              custom shell ABC when BUNDLE differs from the pack shell
#   OPENHARMONY_ICU_ASSET_DIR=<dir>
#                              override the API-band ICU asset directory
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
DOTNET="${DOTNET:-dotnet}"
OHOS_WORKLOAD_DIR="${OHOS_WORKLOAD_DIR:-$(cd "$HERE/../.." && pwd)}"
HDC="${HDC:-hdc}"
DEVICE="${DEVICE:-}"
UDID="${UDID:-}"
BUNDLE="${BUNDLE:-mauidemo.dotnet.springmin.com}"
SIGN_MODE="${SIGN_MODE:-device}"
SIGN_CONFIG="${SIGN_CONFIG:-${HOME}/.ohos/config}"
SIGN_PASSWORD="${SIGN_PASSWORD:-}"
SIGN_PROFILE="${SIGN_PROFILE:-}"
SIGN_KEY="${SIGN_KEY:-}"
SIGN_CERT="${SIGN_CERT:-}"
SIGN_KEY_ALIAS="${SIGN_KEY_ALIAS:-releasekey}"
SIGN_KEY_PWD_FILE="${SIGN_KEY_PWD_FILE:-}"
COMPILE_SDK_TYPE="${COMPILE_SDK_TYPE:-}"
COMPILE_SDK_VERSION="${COMPILE_SDK_VERSION:-}"
ARKTS_ABC="${OPENHARMONY_ARKTS_MODULES_ABC:-}"
ICU_ASSET_DIR="${OPENHARMONY_ICU_ASSET_DIR:-}"
OUT="${OUT:-$HERE/out}"
API=26
TFM="${ICU_PROBE_TFM:-}"
while [ $# -gt 0 ]; do
    case "$1" in
        --api) shift; API="${1:-}"; [ -n "$API" ] || { echo "ERROR: --api needs a numeric API level" >&2; exit 2; } ;;
        --tfm) shift; TFM="${1:-}"; [ -n "$TFM" ] || { echo "ERROR: --tfm needs a target framework" >&2; exit 2; } ;;
        --device) shift; DEVICE="${1:-}"; [ -n "$DEVICE" ] || { echo "ERROR: --device needs a serial" >&2; exit 2; } ;;
        --sign-mode) shift; SIGN_MODE="${1:-}"; [ -n "$SIGN_MODE" ] || { echo "ERROR: --sign-mode needs a mode" >&2; exit 2; } ;;
        --sign-profile) shift; SIGN_PROFILE="${1:-}" ;;
        --sign-key) shift; SIGN_KEY="${1:-}" ;;
        --sign-cert) shift; SIGN_CERT="${1:-}" ;;
        --sign-key-alias) shift; SIGN_KEY_ALIAS="${1:-}" ;;
        --sign-key-pwd-file) shift; SIGN_KEY_PWD_FILE="${1:-}" ;;
        --compile-sdk-type) shift; COMPILE_SDK_TYPE="${1:-}" ;;
        --compile-sdk-version) shift; COMPILE_SDK_VERSION="${1:-}" ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done
case "$API" in ''|*[!0-9]*) echo "ERROR: --api must be numeric (got $API)" >&2; exit 2 ;; esac
if [ "$API" -lt 20 ] || [ "$API" -gt 26 ]; then
    echo "ERROR: --api must be in 20..26 (got $API)" >&2; exit 2
fi
case "$SIGN_MODE" in device|huawei|external) ;; *) echo "ERROR: SIGN_MODE must be device, huawei or external" >&2; exit 2 ;; esac
[ -n "$UDID" ] || { echo "ERROR: UDID is required" >&2; exit 2; }
if [ "$SIGN_MODE" = huawei ]; then
    [ -n "$SIGN_PASSWORD" ] || { echo "ERROR: SIGN_PASSWORD is required for SIGN_MODE=huawei" >&2; exit 2; }
    [ -d "$SIGN_CONFIG" ] || { echo "ERROR: SIGN_CONFIG not found: $SIGN_CONFIG" >&2; exit 2; }
elif [ "$SIGN_MODE" = external ]; then
    [ -n "$SIGN_PROFILE" ] && [ -f "$SIGN_PROFILE" ] || { echo "ERROR: SIGN_PROFILE (.p7b) not found: $SIGN_PROFILE" >&2; exit 2; }
    [ -n "$SIGN_KEY" ] && [ -f "$SIGN_KEY" ] || { echo "ERROR: SIGN_KEY (.p12) not found: $SIGN_KEY" >&2; exit 2; }
    [ -n "$SIGN_CERT" ] && [ -f "$SIGN_CERT" ] || { echo "ERROR: SIGN_CERT (.cer) not found: $SIGN_CERT" >&2; exit 2; }
    [ -n "$SIGN_KEY_PWD_FILE" ] && [ -f "$SIGN_KEY_PWD_FILE" ] || { echo "ERROR: SIGN_KEY_PWD_FILE not found: $SIGN_KEY_PWD_FILE" >&2; exit 2; }
    [ -n "$SIGN_KEY_ALIAS" ] || { echo "ERROR: SIGN_KEY_ALIAS is required for SIGN_MODE=external" >&2; exit 2; }
fi
if [ -n "$COMPILE_SDK_TYPE" ] || [ -n "$COMPILE_SDK_VERSION" ]; then
    [ -n "$COMPILE_SDK_TYPE" ] && [ -n "$COMPILE_SDK_VERSION" ] || {
        echo "ERROR: COMPILE_SDK_TYPE and COMPILE_SDK_VERSION must be set together" >&2
        exit 2
    }
fi
mkdir -p "$OUT"
[ -n "$TFM" ] || TFM="net11.0-openharmony${API}.0"
HDC_BASE="$HDC"
if [ -n "$DEVICE" ]; then
    HDC_BASE="$HDC -t $DEVICE"
fi

set -- publish "$HERE/icuprobe.csproj" -c Release -r openharmony-arm64 \
    -p:ProbeTargetFramework="$TFM" \
    -p:OpenHarmonyHapPackage=true \
    -p:OpenHarmonyHapSigning=false \
    -p:OpenHarmonyBundleName="$BUNDLE" \
    -p:OpenHarmonyRuntimeMode=jit \
    -p:OpenHarmonyFeatures=network \
    -v:m
if [ -n "$COMPILE_SDK_TYPE" ]; then
    set -- "$@" -p:OpenHarmonyCompileSdkType="$COMPILE_SDK_TYPE" \
        -p:OpenHarmonyCompileSdkVersion="$COMPILE_SDK_VERSION"
fi
[ -z "$ARKTS_ABC" ] || set -- "$@" -p:OpenHarmonyArktsModulesAbc="$ARKTS_ABC"
[ -z "$ICU_ASSET_DIR" ] || set -- "$@" -p:OpenHarmonyIcuAssetDir="$ICU_ASSET_DIR"
"$DOTNET" "$@"

HAP="$(find "$HERE/bin" -path "*$TFM*" -name '*-unsigned.hap' -print 2>/dev/null | head -1)"
[ -n "$HAP" ] || HAP="$(find "$HERE/bin" -name '*-unsigned.hap' -print 2>/dev/null | head -1)"
[ -n "$HAP" ] || { echo "ERROR: publish produced no unsigned HAP for $TFM" >&2; exit 1; }

# The HAP must carry the workload-staged ICU libraries and API-band data from
# the manifest-validated pack, not hand-copied compat aliases.
python3 - "$HAP" "$API" <<'PY'
import sys, zipfile
hap, api = sys.argv[1], sys.argv[2]
want_data = "icudt72l.dat" if int(api) <= 22 else "icudt74l.dat"
with zipfile.ZipFile(hap) as z:
    names = z.namelist()
libs = [n for n in names if n.endswith("/libhmicuuc.z.so") or n.endswith("/libhmicui18n.z.so")]
data = [n for n in names if n.endswith("/" + want_data)]
if len(libs) < 2 or not data:
    raise SystemExit("HAP is missing staged ICU assets: libs=%r data=%r" % (libs, data))
bad = [n for n in names if "libhmicu" in n and not n.endswith(("/libhmicuuc.z.so", "/libhmicui18n.z.so"))]
if bad:
    raise SystemExit("HAP carries unexpected compat ICU alias files: %r" % bad)
print("ICU probe HAP assets OK (%s, %s)" % (libs, data))
PY

SIGNED="$OUT/icu-probe-api${API}.hap"
if [ "$SIGN_MODE" = huawei ]; then
    ( cd "$OHOS_WORKLOAD_DIR" && sh scripts/sign-for-device.sh --huawei "$SIGN_CONFIG" "$SIGN_PASSWORD" \
        --unsigned "$HAP" --out "$SIGNED" )
elif [ "$SIGN_MODE" = external ]; then
    ( cd "$OHOS_WORKLOAD_DIR" && sh scripts/sign-for-device.sh --external \
        --profile "$SIGN_PROFILE" --key "$SIGN_KEY" --key-alias "$SIGN_KEY_ALIAS" \
        --expect-udid "$UDID" --cert "$SIGN_CERT" --key-pwd-file "$SIGN_KEY_PWD_FILE" \
        --unsigned "$HAP" --out "$SIGNED" )
else
    ( cd "$OHOS_WORKLOAD_DIR" && sh scripts/sign-for-device.sh "$UDID" \
        --bundle "$BUNDLE" --unsigned "$HAP" --out "$SIGNED" )
fi

$HDC_BASE shell bm clean -n "$BUNDLE" -d >/dev/null 2>&1 || true
$HDC_BASE shell bm clean -n "$BUNDLE" -c >/dev/null 2>&1 || true
$HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE install -r "$SIGNED"
$HDC_BASE shell hilog -r >/dev/null 2>&1 || true
$HDC_BASE shell aa start -a EntryAbility -b "$BUNDLE" >/dev/null 2>&1 || true

LOG="$OUT/icu-probe-api${API}.log"
_probe=""
i=0
while [ "$i" -lt 30 ]; do
    $HDC_BASE shell hilog -x > "$LOG" 2>/dev/null || true
    _probe="$(grep -a 'GLOBPROBE' "$LOG" | tail -1 || true)"
    [ -n "$_probe" ] && break
    i=$((i + 1))
    sleep 1
done

[ -n "$_probe" ] || { echo "ERROR: no GLOBPROBE line in hilog" >&2; tail -40 "$LOG" >&2 || true; exit 1; }
printf '%s\n' "$_probe"
case "$_probe" in
    *"invariant=False"*) ;;
    *) echo "ERROR: managed runtime is in invariant globalization mode: $_probe" >&2; exit 1 ;;
esac
case "$_probe" in
    *"cultures="*) ;;
    *) echo "ERROR: cultures count missing: $_probe" >&2; exit 1 ;;
esac
case "$_probe" in
    *"cultures=1 "*) echo "ERROR: ICU loader exposed only the invariant culture: $_probe" >&2; exit 1 ;;
esac
case "$_probe" in
    *"icu_data="*"/icu/"*) ;;
    *) echo "ERROR: managed runtime did not see app-local ICU_DATA: $_probe" >&2; exit 1 ;;
esac
for token in "svCmp=1" "num=1.234,50" "curEur=True" "dateOk=True" "tr=True" "norm=True" "idn=xn--mnchen-3ya.example"; do
    case "$_probe" in
        *"$token"*) ;;
        *) echo "ERROR: missing globalization assertion '$token': $_probe" >&2; exit 1 ;;
    esac
done
echo "ICU probe API $API OK"
