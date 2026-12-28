#!/bin/sh
# Publish, sign, install and validate the public-network capability probe on an
# OpenHarmony API 26 arm64 device. This is the separate public-network track; it
# is not part of the offline/loopback stock-image acceptance gate.
#
# Usage:
#   DOTNET=<dotnet> OHOS_ENC_PWD=<studio-encrypted-p12-password> \
#   ARKTS_ABC=<per-bundle modules.abc> MSQUIC_LIB=<arm64 libmsquic.so> \
#   sh test/public-net-probe/run-device.sh [--bundle demo.example.com]
#      [--tfm net12.0-openharmony26.0] [--out <dir>]
#
# The bundle must match the ArkTS shell abc and the Huawei device signing profile.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$HERE/../.." && pwd)"
DOTNET="${DOTNET:-dotnet}"
HDC="${HDC:-hdc}"
DEVICE="${DEVICE:-}"
BUNDLE="${BUNDLE:-demo.example.com}"
ARKTS_ABC="${ARKTS_ABC:-${OPENHARMONY_ARKTS_MODULES_ABC:-}}"
MSQUIC_LIB="${MSQUIC_LIB:-${PARENT_PUBLIC_NET_MSQUIC_LIB:-}}"
SIGN_CONFIG="${SIGN_CONFIG:-${HOME}/.ohos/config}"
OUT="${OUT:-$HERE/out}"
OHOS_SDK_ROOT="${OHOS_SDK_ROOT:-${HOME}/.harmonybrew/opt/ohos-sdk}"
TFM="${PUBLIC_NET_TFM:-net12.0-openharmony26.0}"
while [ $# -gt 0 ]; do
    case "$1" in
        --bundle) BUNDLE="$2"; shift 2 ;;
        --device) DEVICE="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --tfm) TFM="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
[ -f "$HERE/public-net-probe.csproj" ] || { echo "ERROR: run from the ohos-workload checkout" >&2; exit 1; }
[ -x "$OHOS_SDK_ROOT/toolchains/lib/hap-sign-tool" ] || { echo "ERROR: bad OHOS_SDK_ROOT=$OHOS_SDK_ROOT" >&2; exit 1; }
[ -n "${OHOS_ENC_PWD:-}" ] || { echo "ERROR: OHOS_ENC_PWD is required" >&2; exit 2; }
[ -d "$SIGN_CONFIG" ] || { echo "ERROR: SIGN_CONFIG not found: $SIGN_CONFIG" >&2; exit 2; }
[ -n "$MSQUIC_LIB" ] && [ -f "$MSQUIC_LIB" ] || { echo "ERROR: MSQUIC_LIB (arm64 libmsquic.so) not found" >&2; exit 2; }
[ -z "$ARKTS_ABC" ] || [ -f "$ARKTS_ABC" ] || { echo "ERROR: ARKTS_ABC not found: $ARKTS_ABC" >&2; exit 2; }
mkdir -p "$OUT"

HDC_BASE="$HDC"
if [ -n "$DEVICE" ]; then
    HDC_BASE="$HDC -t $DEVICE"
fi

rm -rf "$HERE/obj" "$HERE/bin"
set -- publish "$HERE/public-net-probe.csproj" -c Release -r openharmony-arm64 \
    -p:ProbeTargetFramework="$TFM" \
    -p:OpenHarmonyHapPackage=true \
    -p:OpenHarmonyHapSigning=false \
    -p:OpenHarmonyBundleName="$BUNDLE" \
    -p:OpenHarmonyRuntimeMode=jit \
    -p:OpenHarmonyFeatures=network \
    -p:OpenHarmonyAbi=arm64-v8a \
    -p:OpenHarmonyUIPage=pages/Index \
    -p:OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
    -p:MsQuicLibrary="$MSQUIC_LIB" \
    -v:m
if [ -n "$ARKTS_ABC" ]; then
    set -- "$@" -p:OpenHarmonyArktsModulesAbc="$ARKTS_ABC"
fi
"$DOTNET" "$@" > "$OUT/build.log" 2>&1 || {
    tail -40 "$OUT/build.log" >&2
    echo "ERROR: public-net-probe publish failed" >&2
    exit 1
}
hap="$(find "$HERE/bin/Release/$TFM/openharmony-arm64" -maxdepth 1 -name 'public-net-probe-unsigned.hap' | head -1)"
[ -n "$hap" ] || { echo "ERROR: no unsigned public-net-probe HAP" >&2; exit 1; }
cp "$hap" "$OUT/public-net-probe-unsigned.hap"
python3 - "$OUT/public-net-probe-unsigned.hap" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = z.namelist()
for required in ('libs/arm64-v8a/libmsquic.so', 'ets/modules.abc'):
    if required not in names:
        raise SystemExit(f'{sys.argv[1]}: missing {required}')
data = z.read('libs/arm64-v8a/libmsquic.so')
if len(data) < 64 or data[:4] != b'\x7fELF' or int.from_bytes(data[18:20], 'little') != 183:
    raise SystemExit(f'{sys.argv[1]}: libmsquic.so is not an aarch64 ELF')
print(f'verified HAP: libmsquic.so {len(data)} B aarch64 ELF')
PY

( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" sh scripts/sign-for-device.sh --huawei \
    "$SIGN_CONFIG" "$OHOS_ENC_PWD" \
    --unsigned "$OUT/public-net-probe-unsigned.hap" \
    --out "$OUT/public-net-probe-signed.hap" ) > "$OUT/sign.log" 2>&1 || {
    tail -30 "$OUT/sign.log" >&2
    echo "ERROR: public-net-probe signing failed" >&2
    exit 1
}

log="$OUT/device-hilog.txt"
$HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE install -r "$OUT/public-net-probe-signed.hap" > "$OUT/install.log" 2>&1 || {
    cat "$OUT/install.log" >&2
    echo "ERROR: install failed" >&2
    exit 1
}
$HDC_BASE shell hilog -r >/dev/null 2>&1 || true
$HDC_BASE shell aa start -a EntryAbility -b "$BUNDLE" > "$OUT/start.log" 2>&1
i=0
while [ "$i" -lt 120 ]; do
    $HDC_BASE shell hilog -x > "$log" 2>/dev/null || true
    grep -aq 'PUBLICNET_RESULT' "$log" && break
    i=$((i + 1))
    sleep 1
done
grep -aq 'PUBLICNET_RESULT' "$log" || {
    echo "ERROR: public-net probe did not finish" >&2
    grep -aE 'PUBLICNET|publicnet' "$log" | tail -30 >&2 || true
    exit 1
}
python3 - "$log" <<'PY'
import sys
path = sys.argv[1]
lines = open(path, errors='replace').read().splitlines()
probe = [line for line in lines if 'PUBLICNET' in line]
result = [line for line in lines if 'PUBLICNET_RESULT ' in line]
if not result:
    raise SystemExit(f'FAIL: no PUBLICNET_RESULT in {path}')
last = result[-1]
print('\n'.join(probe))
if 'PUBLICNET_RESULT ok ' not in last:
    raise SystemExit(f'FAIL: {last}')
if 'failed=0 ' not in last:
    raise SystemExit(f'FAIL: nonzero failed in {last}')
print('public-net probe: OK')
PY
echo "public-net: passed on $BUNDLE"
$HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
$HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
