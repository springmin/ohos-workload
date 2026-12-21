#!/bin/sh
# Publish, sign, install and validate the CA/trust probe on an OpenHarmony
# API 26 device for the app and both trust modes.
#
# Usage:
#   DOTNET=<dotnet> UDID=<udid|for SIGN_MODE=device> \
#   OHOS_ENC_PWD=<studio-encrypted-p12-password for SIGN_MODE=huawei> \
#   ARKTS_ABC=<per-bundle modules.abc> \
#   sh test/trust-probe/run-device.sh [--mode app|both|all] [--bundle demo.example.com]
#
# The bundle must match the ArkTS shell abc and the signing profile. The
# default demo.example.com bundle is the Huawei-device-profile identity used
# for physical device validation; a custom bundle needs its own shell
# (scripts/build-arkts-shell.sh ARKTS_SHELL_BUNDLE_NAME=<bundle>
# ARKTS_TEMPLATE_PACK_VERSION=1.0.8) and matching signing material.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
W="$(cd "$HERE/../.." && pwd)"
DOTNET="${DOTNET:-dotnet}"
HDC="${HDC:-hdc}"
DEVICE="${DEVICE:-}"
UDID="${UDID:-}"
BUNDLE="${BUNDLE:-demo.example.com}"
ARKTS_ABC="${ARKTS_ABC:-${OPENHARMONY_ARKTS_MODULES_ABC:-}}"
SIGN_MODE="${SIGN_MODE:-device}"
SIGN_CONFIG="${SIGN_CONFIG:-${HOME}/.ohos/config}"
OUT="${OUT:-$HERE/out}"
OHOS_SDK_ROOT="${OHOS_SDK_ROOT:-${HOME}/.harmonybrew/opt/ohos-sdk}"
TFM="${TRUST_PROBE_TFM:-net12.0-openharmony26.0}"
MODE=all
while [ $# -gt 0 ]; do
    case "$1" in
        --mode) MODE="$2"; shift 2 ;;
        --bundle) BUNDLE="$2"; shift 2 ;;
        --device) DEVICE="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
case "$MODE" in app|both|all) ;; *) echo "ERROR: --mode must be app, both or all" >&2; exit 2 ;; esac
case "$SIGN_MODE" in device|huawei) ;; *) echo "ERROR: SIGN_MODE must be device or huawei" >&2; exit 2 ;; esac
[ -f "$HERE/trustprobe.csproj" ] || { echo "ERROR: run from the ohos-workload checkout" >&2; exit 1; }
[ -x "$OHOS_SDK_ROOT/toolchains/lib/hap-sign-tool" ] || { echo "ERROR: bad OHOS_SDK_ROOT=$OHOS_SDK_ROOT" >&2; exit 1; }
mkdir -p "$OUT"

HDC_BASE="$HDC"
if [ -n "$DEVICE" ]; then
    HDC_BASE="$HDC -t $DEVICE"
fi

if [ "$SIGN_MODE" = huawei ]; then
    [ -n "${OHOS_ENC_PWD:-}" ] || { echo "ERROR: OHOS_ENC_PWD is required for SIGN_MODE=huawei" >&2; exit 2; }
    [ -d "$SIGN_CONFIG" ] || { echo "ERROR: SIGN_CONFIG not found: $SIGN_CONFIG" >&2; exit 2; }
else
    [ -n "$UDID" ] || { echo "ERROR: UDID is required for SIGN_MODE=device" >&2; exit 2; }
fi

publish_mode() {
    mode="$1"
    out="$OUT/$mode"
    mkdir -p "$out"
    rm -rf "$HERE/obj" "$HERE/bin"
    set -- publish "$HERE/trustprobe.csproj" -c Release -f "$TFM" -r openharmony-arm64 \
        -p:OpenHarmonyHapPackage=true \
        -p:OpenHarmonyHapSigning=false \
        -p:OpenHarmonyBundleName="$BUNDLE" \
        -p:OpenHarmonyRuntimeMode=jit \
        -p:OpenHarmonyFeatures=network \
        -p:OpenHarmonyTrustMode="$mode" \
        -p:OpenHarmonyCaBundle="$HERE/certs/custom-root.pem" \
        -p:OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
        -v:m
    if [ -n "$ARKTS_ABC" ]; then
        set -- "$@" -p:OpenHarmonyArktsModulesAbc="$ARKTS_ABC" -p:OpenHarmonyUIPage=pages/Index
    fi
    "$DOTNET" "$@" > "$out/build.log" 2>&1 || {
        tail -30 "$out/build.log" >&2
        echo "ERROR: trust probe publish failed for mode $mode" >&2
        exit 1
    }
    hap="$(find "$HERE/bin/Release/$TFM/openharmony-arm64" -maxdepth 1 -name 'trustprobe-unsigned.hap' | head -1)"
    [ -n "$hap" ] || { echo "ERROR: no unsigned trust probe hap for $mode" >&2; exit 1; }
    cp "$hap" "$out/trustprobe-$mode-unsigned.hap"
}

sign_mode() {
    mode="$1"
    out="$OUT/$mode"
    if [ "$SIGN_MODE" = huawei ]; then
        ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" sh scripts/sign-for-device.sh --huawei \
            "$SIGN_CONFIG" "$OHOS_ENC_PWD" \
            --unsigned "$out/trustprobe-$mode-unsigned.hap" \
            --out "$out/trustprobe-$mode-signed.hap" ) > "$out/sign.log" 2>&1
    else
        ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" sh scripts/sign-for-device.sh "$UDID" \
            --bundle "$BUNDLE" \
            --unsigned "$out/trustprobe-$mode-unsigned.hap" \
            --out "$out/trustprobe-$mode-signed.hap" ) > "$out/sign.log" 2>&1
    fi
}

run_mode() {
    mode="$1"
    out="$OUT/$mode"
    log="$out/device-hilog.txt"
    $HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
    $HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
    $HDC_BASE install -r "$out/trustprobe-$mode-signed.hap" > "$out/install.log" 2>&1 || {
        cat "$out/install.log" >&2
        echo "ERROR: install failed for mode $mode" >&2
        exit 1
    }
    $HDC_BASE shell hilog -r >/dev/null 2>&1 || true
    $HDC_BASE shell aa start -a EntryAbility -b "$BUNDLE" > "$out/start.log" 2>&1
    i=0
    while [ "$i" -lt 30 ]; do
        $HDC_BASE shell hilog -x > "$log" 2>/dev/null || true
        grep -aq 'TRUSTPROBE done' "$log" && break
        i=$((i + 1))
        sleep 1
    done
    grep -aq 'TRUSTPROBE done' "$log" || {
        echo "ERROR: trust probe did not finish for mode $mode" >&2
        grep -aE 'TRUSTPROBE|trust:' "$log" | tail -30 >&2 || true
        exit 1
    }
    python3 - "$mode" "$log" "$BUNDLE" <<'PY'
import sys
mode, path, bundle = sys.argv[1:4]
lines = open(path, errors='replace').read().splitlines()
def require(prefix, suffix=''):
    if not any(prefix in line and suffix in line for line in lines):
        raise SystemExit(f"FAIL mode={mode}: missing [{prefix} {suffix}] in {path}")
if mode == 'app':
    require('trust: mode=app', 'app=1 system=0')
    require('TRUSTPROBE env', 'trust-ca.pem cert_dir=<empty>')
    require('TRUSTPROBE case custom ok=True')
    require('TRUSTPROBE case system ok=False')
    require('TRUSTPROBE case self ok=False')
    require('TRUSTPROBE case expired ok=False')
    require('TRUSTPROBE case wrong_host ok=False')
    require('TRUSTPROBE case public ok=False')
elif mode == 'both':
    require('trust: mode=both', 'app=1 system=1')
    require('TRUSTPROBE env', 'trust-ca.pem cert_dir=/system/etc/security/certificates')
    require('TRUSTPROBE case custom ok=True')
    require('TRUSTPROBE case system ok=False')
    require('TRUSTPROBE case self ok=False')
    require('TRUSTPROBE case expired ok=False')
    require('TRUSTPROBE case wrong_host ok=False')
    require('TRUSTPROBE case public ok=True')
else:
    raise SystemExit(f"FAIL unknown mode {mode}")
print(f"trust probe {mode}: OK")
PY
    echo "trust: $mode passed on $BUNDLE"
    $HDC_BASE shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
    $HDC_BASE uninstall "$BUNDLE" >/dev/null 2>&1 || true
}

MODES="$MODE"
[ "$MODE" != all ] || MODES="app both"
for mode in $MODES; do
    echo "=== trust probe mode=$mode bundle=$BUNDLE"
    publish_mode "$mode"
    sign_mode "$mode"
    run_mode "$mode"
done
echo "trust probe matrix ($MODES) OK"
