#!/bin/sh
# Build a plain bridge HAP (no OpenHarmonyUIPage / ets shell), install and
# start it, and assert the managed host reaches Main on device. This is the
# regression test for the pack's default host-starting UI page.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
DOTNET="${DOTNET:-dotnet}"
OHOS_WORKLOAD_DIR="${OHOS_WORKLOAD_DIR:-$(cd "$HERE/../.." && pwd)}"
HDC="${HDC:-hdc}"
UDID="${UDID:-}"
BUNDLE="${BUNDLE:-mauidemo.dotnet.springmin.com}"
OUT="${OUT:-$HERE/out}"
mkdir -p "$OUT"

"$DOTNET" publish "$HERE/PlainHapProbe.csproj" -c Release -r openharmony-arm64 \
    -p:OpenHarmonyHapPackage=true \
    -p:OpenHarmonyHapSigning=false \
    -p:OpenHarmonyBundleName="$BUNDLE" \
    -p:OpenHarmonyRuntimeMode=jit \
    -p:OpenHarmonyFeatures=network \
    -v:m

HAP="$(find "$HERE/bin" -name '*-unsigned.hap' -print 2>/dev/null | head -1)"
[ -n "$HAP" ] || { echo "ERROR: publish produced no unsigned HAP" >&2; exit 1; }
[ -n "$UDID" ] || { echo "ERROR: UDID is required" >&2; exit 1; }
SIGNED="$OUT/plain-hap-probe.hap"
( cd "$OHOS_WORKLOAD_DIR" && sh scripts/sign-for-device.sh "$UDID" \
    --bundle "$BUNDLE" --unsigned "$HAP" --out "$SIGNED" )

"$HDC" shell bm clean -n "$BUNDLE" -d >/dev/null 2>&1 || true
"$HDC" shell bm clean -n "$BUNDLE" -c >/dev/null 2>&1 || true
"$HDC" shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
"$HDC" install -r "$SIGNED"
"$HDC" shell hilog -r >/dev/null 2>&1 || true
"$HDC" shell aa start -a EntryAbility -b "$BUNDLE" >/dev/null 2>&1 || true
# Cold start can exceed 5 s on the device runner under load; poll instead of
# assuming a fixed delay.
_started=0
i=0
while [ "$i" -lt 30 ]; do
    if "$HDC" shell hilog -x 2>/dev/null | grep -q 'plain-hap-probe managed start'; then
        _started=1
        break
    fi
    i=$((i + 1))
    sleep 1
done
if [ "$_started" != 1 ]; then
    echo "ERROR: plain HAP did not start the managed host (default UI page/shell)" >&2
    "$HDC" shell hilog -x 2>/dev/null | tail -40 >&2 || true
    exit 1
fi
PID="$("$HDC" shell pidof "$BUNDLE" 2>/dev/null | tr -d '\r' | head -1)"
# The probe returns from Main, so the host may reap the process after the
# managed-start line. The hilog assertion above is the startup contract; keep
# the pid as informational instead of failing a slow/reaped process.
if [ -n "$PID" ]; then
    echo "plain HAP managed start OK (pid=$PID)"
else
    echo "plain HAP managed start OK (process exited after logging; hilog assertion passed)"
fi
