#!/bin/sh
# Publish, sign, install and validate the CA/trust probe on an OpenHarmony
# API 26 device for the app and both trust modes.
#
# Usage:
#   DOTNET=<dotnet> UDID=<udid|for SIGN_MODE=device/external> \
#   OHOS_ENC_PWD=<studio-encrypted-p12-password for SIGN_MODE=huawei> \
#   ARKTS_ABC=<per-bundle modules.abc> \
#   sh test/trust-probe/run-device.sh [--mode app|both|all] [--bundle demo.example.com]
#      [--tfm <tfm>] [--device <serial>]
#
# The bundle must match the ArkTS shell abc and the signing profile. The
# default demo.example.com bundle is the Huawei-device-profile identity used
# for physical device validation; a custom bundle needs its own shell
# (scripts/build-arkts-shell.sh ARKTS_SHELL_BUNDLE_NAME=<bundle>
# ARKTS_TEMPLATE_PACK_VERSION=1.0.9) and matching signing material.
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
SIGN_PROFILE="${SIGN_PROFILE:-}"
SIGN_KEY="${SIGN_KEY:-}"
SIGN_CERT="${SIGN_CERT:-}"
SIGN_KEY_ALIAS="${SIGN_KEY_ALIAS:-releasekey}"
SIGN_KEY_PWD_FILE="${SIGN_KEY_PWD_FILE:-}"
COMPILE_SDK_TYPE="${COMPILE_SDK_TYPE:-}"
COMPILE_SDK_VERSION="${COMPILE_SDK_VERSION:-}"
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
        --tfm) TFM="$2"; shift 2 ;;
        --sign-mode) SIGN_MODE="$2"; shift 2 ;;
        --sign-profile) SIGN_PROFILE="$2"; shift 2 ;;
        --sign-key) SIGN_KEY="$2"; shift 2 ;;
        --sign-cert) SIGN_CERT="$2"; shift 2 ;;
        --sign-key-alias) SIGN_KEY_ALIAS="$2"; shift 2 ;;
        --sign-key-pwd-file) SIGN_KEY_PWD_FILE="$2"; shift 2 ;;
        --compile-sdk-type) COMPILE_SDK_TYPE="$2"; shift 2 ;;
        --compile-sdk-version) COMPILE_SDK_VERSION="$2"; shift 2 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
done
case "$MODE" in app|both|all) ;; *) echo "ERROR: --mode must be app, both or all" >&2; exit 2 ;; esac
case "$SIGN_MODE" in device|huawei|external) ;; *) echo "ERROR: SIGN_MODE must be device, huawei or external" >&2; exit 2 ;; esac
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

publish_mode() {
    mode="$1"
    out="$OUT/$mode"
    mkdir -p "$out"
    rm -rf "$HERE/obj" "$HERE/bin" "$HERE/container/obj" "$HERE/container/bin"
    set -- publish "$HERE/trustprobe.csproj" -c Release -r openharmony-arm64 \
        -p:ProbeTargetFramework="$TFM" \
        -p:OpenHarmonyHapPackage=true \
        -p:OpenHarmonyHapSigning=false \
        -p:OpenHarmonyBundleName="$BUNDLE" \
        -p:OpenHarmonyRuntimeMode=jit \
        -p:OpenHarmonyFeatures=network \
        -p:OpenHarmonyTrustMode="$mode" \
        -p:OpenHarmonyCaBundle="$HERE/certs/custom-root.pem" \
        -p:OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
        -v:m
    if [ -n "$COMPILE_SDK_TYPE" ]; then
        set -- "$@" -p:OpenHarmonyCompileSdkType="$COMPILE_SDK_TYPE" \
            -p:OpenHarmonyCompileSdkVersion="$COMPILE_SDK_VERSION"
    fi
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
    elif [ "$SIGN_MODE" = external ]; then
        ( cd "$W" && OHOS_SDK_ROOT="$OHOS_SDK_ROOT" sh scripts/sign-for-device.sh --external \
            --profile "$SIGN_PROFILE" --key "$SIGN_KEY" --key-alias "$SIGN_KEY_ALIAS" \
            --expect-udid "$UDID" --cert "$SIGN_CERT" --key-pwd-file "$SIGN_KEY_PWD_FILE" \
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
import re, sys
mode, path, bundle = sys.argv[1:4]
lines = open(path, errors='replace').read().splitlines()
def require(prefix, suffix=''):
    if not any(prefix in line and suffix in line for line in lines):
        raise SystemExit(f"FAIL mode={mode}: missing [{prefix} {suffix}] in {path}")
rev_line = next((line for line in lines if 'TRUSTPROBE revocation crl_requests' in line), '')
m = re.search(r'good=(\d+) revoked=(\d+)', rev_line)
if not m or int(m.group(1)) < 1 or int(m.group(2)) < 1:
    raise SystemExit(f"FAIL mode={mode}: missing CRL requests in [{rev_line}]")
ext_line = next((line for line in lines if 'TRUSTPROBE revocation extended' in line), '')
m_good = re.search(r'ocsp_good_requests=(\d+)', ext_line)
if not m_good or int(m_good.group(1)) < 1:
    raise SystemExit(f"FAIL mode={mode}: missing positive OCSP requests in [{ext_line}]")
if mode == 'app':
    require('trust: mode=app', 'app=1 system=0')
    require('TRUSTPROBE env', 'trust-ca.pem cert_dir=<empty>')
    require('TRUSTPROBE case custom ok=True')
    require('TRUSTPROBE case system ok=False')
    require('TRUSTPROBE case self ok=False')
    require('TRUSTPROBE case expired ok=False')
    require('TRUSTPROBE case wrong_host ok=False')
    require('TRUSTPROBE chain revoc_good ok=True status=[]')
    require('TRUSTPROBE case revoc_good ok=True')
    require('TRUSTPROBE chain revoc_revoked ok=False status=[Revoked]')
    require('TRUSTPROBE case revoc_revoked ok=False')
    require('TRUSTPROBE chain revoc_missing ok=False', 'RevocationStatusUnknown')
    require('TRUSTPROBE chain revoc_timeout ok=False', 'OfflineRevocation')
    require('TRUSTPROBE chain revoc_ocsp ok=False', 'OfflineRevocation')
    require('TRUSTPROBE chain revoc_ocsp_good ok=True status=[]')
    require('TRUSTPROBE case revoc_ocsp_good ok=True')
    require('TRUSTPROBE revocation extended', 'missing_crl_requests=1 timeout_accepts=1 ocsp_requests=1')
    require('TRUSTPROBE case public ok=False')
elif mode == 'both':
    require('trust: mode=both', 'app=1 system=1')
    require('TRUSTPROBE env', 'trust-ca.pem cert_dir=/system/etc/security/certificates')
    require('TRUSTPROBE case custom ok=True')
    require('TRUSTPROBE case system ok=False')
    require('TRUSTPROBE case self ok=False')
    require('TRUSTPROBE case expired ok=False')
    require('TRUSTPROBE case wrong_host ok=False')
    require('TRUSTPROBE chain revoc_good ok=True status=[]')
    require('TRUSTPROBE case revoc_good ok=True')
    require('TRUSTPROBE chain revoc_revoked ok=False status=[Revoked]')
    require('TRUSTPROBE case revoc_revoked ok=False')
    require('TRUSTPROBE chain revoc_missing ok=False', 'RevocationStatusUnknown')
    require('TRUSTPROBE chain revoc_timeout ok=False', 'OfflineRevocation')
    require('TRUSTPROBE chain revoc_ocsp ok=False', 'OfflineRevocation')
    require('TRUSTPROBE chain revoc_ocsp_good ok=True status=[]')
    require('TRUSTPROBE case revoc_ocsp_good ok=True')
    require('TRUSTPROBE revocation extended', 'missing_crl_requests=1 timeout_accepts=1 ocsp_requests=1')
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
