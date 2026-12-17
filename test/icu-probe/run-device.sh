#!/bin/sh
# Publish, sign, install and run the ICU probe HAP on a real OpenHarmony target.
#
# This is the end-to-end gate for full globalization without compat ICU
# aliases: the workload pack stages the validated ICU libraries/data for the
# selected API band, the native host preloads them and exports ICU_DATA, and the
# managed probe asserts culture/date/number/currency/casing/normalization/IDN.
#
# Usage:
#   UDID=<device-udid> sh test/icu-probe/run-device.sh [--api 20|26]
#
# Env:
#   DOTNET=<dotnet>            SDK with the OpenHarmony workload installed
#   HDC=<hdc>                  device connector (default: hdc)
#   UDID=<udid>                required for device-profile signing
#   BUNDLE=<bundleName>        default mauidemo.dotnet.springmin.com
#   OUT=<dir>                  signed HAP/log output dir (default test/icu-probe/out)
#   OHOS_WORKLOAD_DIR=<dir>    workload checkout (default: repo root)
#   SIGN_MODE=<device|huawei>  signing path (default device)
#   SIGN_CONFIG=<dir>          Huawei auto-signing material dir (default ~/.ohos/config)
#   SIGN_PASSWORD=<hex>        Studio-encrypted password for SIGN_MODE=huawei
#   OPENHARMONY_ARKTS_MODULES_ABC=<file>
#                              custom shell ABC when BUNDLE differs from the pack shell
#   OPENHARMONY_ICU_ASSET_DIR=<dir>
#                              override the API-band ICU asset directory
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
DOTNET="${DOTNET:-dotnet}"
OHOS_WORKLOAD_DIR="${OHOS_WORKLOAD_DIR:-$(cd "$HERE/../.." && pwd)}"
HDC="${HDC:-hdc}"
UDID="${UDID:-}"
BUNDLE="${BUNDLE:-mauidemo.dotnet.springmin.com}"
SIGN_MODE="${SIGN_MODE:-device}"
SIGN_CONFIG="${SIGN_CONFIG:-${HOME}/.ohos/config}"
SIGN_PASSWORD="${SIGN_PASSWORD:-}"
ARKTS_ABC="${OPENHARMONY_ARKTS_MODULES_ABC:-}"
ICU_ASSET_DIR="${OPENHARMONY_ICU_ASSET_DIR:-}"
OUT="${OUT:-$HERE/out}"
API=26
while [ $# -gt 0 ]; do
    case "$1" in
        --api) shift; API="${1:-}"; [ -n "$API" ] || { echo "ERROR: --api needs 20 or 26" >&2; exit 2; } ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done
case "$API" in 20|26) ;; *) echo "ERROR: --api must be 20 or 26 (got $API)" >&2; exit 2 ;; esac
case "$SIGN_MODE" in device|huawei) ;; *) echo "ERROR: SIGN_MODE must be device or huawei" >&2; exit 2 ;; esac
[ -n "$UDID" ] || { echo "ERROR: UDID is required" >&2; exit 2; }
if [ "$SIGN_MODE" = huawei ]; then
    [ -n "$SIGN_PASSWORD" ] || { echo "ERROR: SIGN_PASSWORD is required for SIGN_MODE=huawei" >&2; exit 2; }
    [ -d "$SIGN_CONFIG" ] || { echo "ERROR: SIGN_CONFIG not found: $SIGN_CONFIG" >&2; exit 2; }
fi
mkdir -p "$OUT"

TFM="net11.0-openharmony${API}.0"
set -- publish "$HERE/icuprobe.csproj" -c Release -r openharmony-arm64 \
    -p:TargetFramework="$TFM" \
    -p:OpenHarmonyHapPackage=true \
    -p:OpenHarmonyHapSigning=false \
    -p:OpenHarmonyBundleName="$BUNDLE" \
    -p:OpenHarmonyRuntimeMode=jit \
    -p:OpenHarmonyFeatures=network \
    -v:m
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
want_data = "icudt72l.dat" if api == "20" else "icudt74l.dat"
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
else
    ( cd "$OHOS_WORKLOAD_DIR" && sh scripts/sign-for-device.sh "$UDID" \
        --bundle "$BUNDLE" --unsigned "$HAP" --out "$SIGNED" )
fi

"$HDC" shell bm clean -n "$BUNDLE" -d >/dev/null 2>&1 || true
"$HDC" shell bm clean -n "$BUNDLE" -c >/dev/null 2>&1 || true
"$HDC" shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
"$HDC" install -r "$SIGNED"
"$HDC" shell hilog -r >/dev/null 2>&1 || true
"$HDC" shell aa start -a EntryAbility -b "$BUNDLE" >/dev/null 2>&1 || true

LOG="$OUT/icu-probe-api${API}.log"
_probe=""
i=0
while [ "$i" -lt 30 ]; do
    "$HDC" shell hilog -x > "$LOG" 2>/dev/null || true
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
