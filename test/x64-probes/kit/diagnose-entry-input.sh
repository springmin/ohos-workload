#!/system/bin/sh
# Minimal MAUI Entry input diagnostic for the KVM V3 entry-text:x64probe issue.
# Run inside the KaihongOS x64 guest from the extracted x64-kit-1.0.25 directory:
#   sh diagnose-entry-input.sh inputtext [text]   # baseline: focus click + inputText <x> <y> <text>
#   sh diagnose-entry-input.sh text [text]        # focused text injection: focus click + uiInput text <text>
#
# Each invocation clean-installs x64hap-maui.hap, waits for pixels:ok, focuses
# the Entry, captures screenshots/layout around the soft keyboard, performs the
# selected injection, saves the MAUI result + hilog, and packages the results.
# It does NOT modify the kit HAPs, system files or the stock image.
set -u
export PATH=/system/bin:/vendor/bin:/bin:$PATH
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE=mauidemo.dotnet.springmin.com
VARIANT="${1:-inputtext}"
TEXT="${2:-x64probe}"
case "$VARIANT" in
    inputtext|text) ;;
    *)
        echo "usage: sh $0 {inputtext|text} [text]" >&2
        exit 2
        ;;
esac
OUT_BASE="${X64_RESULTS_DIR:-/data/local/tmp/x64-entry-diag}"
export PATH=/system/bin:/vendor/bin:/bin:$PATH
RUN_ID="$(date +%Y%m%d-%H%M%S)"
OUT="$OUT_BASE/${VARIANT}-${RUN_ID}"
mkdir -p "$OUT" || exit 1
LOGFILE="$OUT/run.log"
log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOGFILE"; }
die() { log "ERROR: $*"; exit 1; }

find_maui_result() {
    find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" \
        -name x64hap-maui-result.txt -type f 2>/dev/null | head -n 1
}
remove_maui_result() {
    find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" \
        -name x64hap-maui-result.txt -type f 2>/dev/null | while read -r _f; do
        rm -f "$_f" 2>/dev/null || true
    done
}
snapshot_maui() { # <dest>
    _p="$(find_maui_result)"
    [ -n "$_p" ] && [ -f "$_p" ] || { log "WARN: MAUI result not found"; return 1; }
    cp -f "$_p" "$1" 2>/dev/null || cat "$_p" > "$1" 2>/dev/null || return 1
    log "saved snapshot -> $1"
}

log "variant=$VARIANT text='$TEXT' kit=$KIT_DIR"
[ -f "$KIT_DIR/x64hap-maui.hap" ] || die "missing $KIT_DIR/x64hap-maui.hap (run from kit directory)"

if [ -f "$KIT_DIR/verify-x64-kit.sh" ]; then
    sh "$KIT_DIR/verify-x64-kit.sh" > "$OUT/verify-x64-kit-output.txt" 2>&1 \
        || die "verify-x64-kit.sh failed (see $OUT/verify-x64-kit-output.txt)"
    log "kit verification OK"
fi

{
    echo "=== date: $(date) ==="
    echo "variant=$VARIANT"
    echo "text=$TEXT"
    uname -a 2>&1 || true
    id 2>&1 || true
    for p in const.product.software.version const.ohos.version const.ohos.apiversion \
             const.ohos.fullname const.product.model const.product.devicetype \
             const.product.brand persist.hdc.mode.tcp persist.hdc.port; do
        echo "param $p=$(param get "$p" 2>/dev/null)"
    done
    echo "=== uitest version ==="
    uitest --version 2>&1 || true
    echo "=== uitest hash ==="
    sha256sum /system/bin/uitest 2>&1 || true
    echo "=== /proc mount ==="
    cat /proc/mounts 2>/dev/null | grep -E ' /proc | /data | / ' || true
} > "$OUT/env.txt" 2>&1

log "uninstall/install x64hap-maui.hap"
aa force-stop "$BUNDLE" > "$OUT/force-stop.txt" 2>&1 || true
bm uninstall -n "$BUNDLE" > "$OUT/uninstall.txt" 2>&1 || true
remove_maui_result
sleep 2
bm install -p "$KIT_DIR/x64hap-maui.hap" > "$OUT/install.txt" 2>&1 || die "bm install failed (see $OUT/install.txt)"
bm dump -n "$BUNDLE" > "$OUT/bm-dump.txt" 2>&1 || true
sleep 3

log "start MAUI app"
aa start -a EntryAbility -b "$BUNDLE" > "$OUT/aa-start.txt" 2>&1 || true
sleep 1
_i=0
while [ "$_i" -lt 120 ]; do
    _res="$(find_maui_result)"
    if [ -n "$_res" ] && grep -Fq 'pixels:ok' "$_res" 2>/dev/null; then break; fi
    sleep 1
    _i=$((_i + 1))
done
_res="$(find_maui_result)"
[ -n "$_res" ] && [ -f "$_res" ] || die "MAUI result file not found"
grep -Fq 'pixels:ok' "$_res" || die "MAUI probe did not reach pixels:ok"
snapshot_maui "$OUT/maui-result-t0.txt" || true
sleep 5

MAUI_ORIGIN_X="${MAUI_ORIGIN_X:-211}"
MAUI_ORIGIN_Y="${MAUI_ORIGIN_Y:-169}"
_layout="$OUT/layout-initial.json"
if timeout 20 uitest dumpLayout -p "$_layout" -b "$BUNDLE" > "$OUT/dump-layout-initial.log" 2>&1 && [ -s "$_layout" ]; then
    _flat=""
    while IFS= read -r _ln || [ -n "$_ln" ]; do _flat="$_flat$_ln"; done < "$_layout"
    _origin="$(printf '%s' "$_flat" | sed -n 's/.*"bounds":"\[\([0-9][0-9]*\),\([0-9][0-9]*\)\]\[[0-9][0-9]*,[0-9][0-9]*\]"[^}]*"type":"XComponent".*/\1 \2/p' | head -n 1)"
    if [ -n "$_origin" ]; then
        MAUI_ORIGIN_X="$(printf '%s' "$_origin" | cut -d' ' -f1)"
        MAUI_ORIGIN_Y="$(printf '%s' "$_origin" | cut -d' ' -f2)"
        log "origin auto-detected from XComponent: ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
    else
        log "WARN: XComponent bounds not parsed; using origin ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
    fi
else
    log "WARN: dumpLayout unavailable; using origin ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
fi

_entry="$(sed -n 's/.*entry=\([0-9][0-9]*\),\([0-9][0-9]*\).*/\1 \2/p' "$_res" | head -n 1)"
[ -n "$_entry" ] || _entry="66 340"
EX="$(printf '%s' "$_entry" | cut -d' ' -f1)"
EY="$(printf '%s' "$_entry" | cut -d' ' -f2)"
ENTRY_X=$((MAUI_ORIGIN_X + EX))
ENTRY_Y=$((MAUI_ORIGIN_Y + EY))
log "entry local=${EX},${EY} screen=${ENTRY_X},${ENTRY_Y}"

{
    echo "variant=$VARIANT"
    echo "text=$TEXT"
    echo "origin=${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
    echo "entry_local=${EX},${EY}"
    echo "entry_screen=${ENTRY_X},${ENTRY_Y}"
} > "$OUT/coords.txt"

log "uitest entry-focus: click ${ENTRY_X} ${ENTRY_Y}"
timeout 60 uitest uiInput click "$ENTRY_X" "$ENTRY_Y" > "$OUT/uitest.log" 2>&1
_focus_rc=$?
echo "[$(date '+%H:%M:%S')] entry-focus rc=$_focus_rc" >> "$OUT/uitest.log"
sleep 3

# Capture the screen/layout while the soft keyboard is visible after focus.
timeout 20 uitest screenCap -p "$OUT/focus-keyboard.png" > "$OUT/screencap-focus.log" 2>&1 || true
timeout 20 snapshot_display -f "$OUT/focus-keyboard-snapshot.jpeg" > "$OUT/snapshot-focus.log" 2>&1 || true
timeout 20 uitest dumpLayout -p "$OUT/layout-focus-keyboard.json" -b "$BUNDLE" > "$OUT/dump-layout-focus.log" 2>&1 || true
sleep 2

log "run variant $VARIANT"
if [ "$VARIANT" = "inputtext" ]; then
    timeout 60 uitest uiInput inputText "$ENTRY_X" "$ENTRY_Y" "$TEXT" >> "$OUT/uitest.log" 2>&1
    _rc=$?
else
    timeout 60 uitest uiInput text "$TEXT" >> "$OUT/uitest.log" 2>&1
    _rc=$?
fi
echo "[$(date '+%H:%M:%S')] uiInput $VARIANT rc=$_rc" >> "$OUT/uitest.log"
log "uiInput $VARIANT rc=$_rc"
sleep 6

snapshot_maui "$OUT/maui-result-input.txt" || true
timeout 20 uitest dumpLayout -p "$OUT/layout-after-input.json" -b "$BUNDLE" > "$OUT/dump-layout-after.log" 2>&1 || true
timeout 20 uitest screenCap -p "$OUT/after-input.png" > "$OUT/screencap-after.log" 2>&1 || true
_status="/data/app/el2/100/base/$BUNDLE/haps/entry/files/dotnet-status.txt"
if [ -f "$_status" ]; then
    cp -f "$_status" "$OUT/dotnet-status.txt" 2>/dev/null || cat "$_status" > "$OUT/dotnet-status.txt" 2>/dev/null || true
fi
timeout 15 hilog > "$OUT/hilog-session.txt" 2>&1 || true

echo '--- result entry events ---' > "$OUT/summary.txt"
grep -o 'entry-text:[^ ,]*' "$OUT/maui-result-input.txt" 2>/dev/null >> "$OUT/summary.txt" || true
echo '--- inputmethod key/text lines ---' >> "$OUT/summary.txt"
grep -E 'InputMethodAbility.*(textChange|keyDown event|Commit text)' "$OUT/hilog-session.txt" 2>/dev/null | tail -n 80 >> "$OUT/summary.txt" || true

if command -v tar >/dev/null 2>&1; then
    ( cd "$OUT_BASE" && tar -czf "${OUT_BASE}/x64-entry-diag-${VARIANT}-${RUN_ID}.tar.gz" "${VARIANT}-${RUN_ID}" ) >/dev/null 2>&1 || true
    log "result archive: ${OUT_BASE}/x64-entry-diag-${VARIANT}-${RUN_ID}.tar.gz"
fi
log "done: $OUT"
cat "$OUT/summary.txt" 2>/dev/null || true
