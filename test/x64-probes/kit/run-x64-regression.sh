#!/system/bin/sh
# One-shot target-side V0-V7 driver for the 1.0.25 / Sdk 1.0.12 x64 regression kit.
# Run inside the KaihongOS x64 guest from the extracted kit directory:
#   sh verify-x64-kit.sh && sh run-x64-regression.sh
#
# 2027-01-02 KVM/V3 fix: after entry-focus use `uitest uiInput text x64probe`
# (focused text injection) instead of `inputText <x> <y> x64probe`.
# `inputText` clicks the target coordinate again; if the window shifts so that
# coordinate overlaps the soft keyboard it injects a stray leading key (KVM saw
# `3x64probe`). See docs/openharmony-x64-v3-entry-diagnostic.md.
#
# Covers env, tls, webfull (two launches), maui initial draw/a11y/pixels,
# automated MAUI input via uitest uiInput, a full 600 s post-input soak
# (covering the ~320 s subwindow request), capture, MAUI collection, and the
# durable V7 WebView probe (offline HtmlWebViewSource + HTTPS example.com;
# public-network phase is explicitly recorded). Prints the result tar path at the end.
set -u
export PATH=/system/bin:/vendor/bin:/bin:$PATH
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUT_BASE="${X64_RESULTS_DIR:-/data/local/tmp/x64-kit-results}"
BUNDLE=mauidemo.dotnet.springmin.com
# Stock KaihongOS 6.1 x86 VM 1280x800 content origin derived from the prior
# uitest dumpLayout (root [211,109][1068,645], DecorBar 37 px -> [211,146]).
# Override if the app window is moved/scaled.
MAUI_ORIGIN_X="${MAUI_ORIGIN_X:-211}"
MAUI_ORIGIN_Y="${MAUI_ORIGIN_Y:-146}"
MAUI_SOAK_SECONDS="${MAUI_SOAK_SECONDS:-600}"
MAUI_START_WAIT_SECONDS="${MAUI_START_WAIT_SECONDS:-30}"
STEP_DIR=""

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
fail() { log "ERROR: $*"; exit 1; }
find_maui_result() {
    find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" \
        -name x64hap-maui-result.txt -type f 2>/dev/null | head -n 1
}
snapshot_maui() { # <dest>
    _dest="$1"
    _p="$(find_maui_result)"
    [ -n "$_p" ] && [ -f "$_p" ] || { log "WARN: MAUI result file not found for snapshot"; return 1; }
    cp -f "$_p" "$_dest" 2>/dev/null || cat "$_p" > "$_dest" 2>/dev/null || return 1
    log "saved snapshot -> $_dest"
    return 0
}
wait_event() { # <pattern> <label> [timeout_s]
    _pat="$1"; _label="$2"; _limit="${3:-25}"
    _start="$(date +%s)"
    while :; do
        _p="$(find_maui_result)"
        if [ -n "$_p" ] && grep -Fq "$_pat" "$_p" 2>/dev/null; then
            log "PASS $_label (pattern '$_pat')"
            return 0
        fi
        _now="$(date +%s)"
        if [ $((_now - _start)) -ge "$_limit" ]; then
            log "WARN $_label not observed in ${_limit}s (pattern '$_pat')"
            return 1
        fi
        sleep 2
    done
}
wait_entry_x64probe() { # [timeout_s] exact event token check
    _limit="${1:-45}"
    _start="$(date +%s)"
    while :; do
        _p="$(find_maui_result)"
        if [ -n "$_p" ] && { grep -Fq 'entry-text:x64probe,' "$_p" 2>/dev/null || \
                             grep -Fq 'entry-text:x64probe ' "$_p" 2>/dev/null; }; then
            log "PASS entry-text:x64probe exact"
            return 0
        fi
        _now="$(date +%s)"
        if [ $((_now - _start)) -ge "$_limit" ]; then
            log "WARN entry-text:x64probe exact not observed in ${_limit}s"
            return 1
        fi
        sleep 2
    done
}
ui() { # <label> <uitest uiInput args...>
    _label="$1"; shift
    log "uitest $_label: uiInput $*"
    if timeout 60 uitest uiInput "$@" >> "$STEP_DIR/uitest.log" 2>&1; then
        _rc=0
    else
        _rc=$?
    fi
    printf '[%s] uiInput %s rc=%s\n' "$(date '+%H:%M:%S')" "$_label" "$_rc" >> "$STEP_DIR/uitest.log"
    [ "$_rc" -eq 0 ] || log "WARN: uitest uiInput $_label returned rc=$_rc"
    sleep 3
}
click_with_retry() { # <label> <x> <y> <pattern-to-wait-for-or-empty>
    _label="$1"; _x="$2"; _y="$3"; _pat="${4:-}"
    ui "$_label" click "$_x" "$_y"
    if [ -n "$_pat" ]; then
        if wait_event "$_pat" "$_label"; then return 0; fi
        log "retrying $_label click once"
        ui "${_label}-retry" click "$_x" "$_y"
        wait_event "$_pat" "$_label-retry" 20 || return 1
    fi
    return 0
}

sh "$KIT_DIR/verify-x64-kit.sh" || exit 1

log "== step 1/6: env + tls + webfull =="
sh "$KIT_DIR/run-x64-probes.sh" env || fail "env mode failed"
sh "$KIT_DIR/run-x64-probes.sh" tls || fail "tls mode failed"
sh "$KIT_DIR/run-x64-probes.sh" webfull || fail "webfull mode failed"

log "== step 2/6: MAUI initial draw/a11y/pixels =="
sh "$KIT_DIR/run-x64-probes.sh" maui || fail "maui mode failed"
STEP_DIR="$OUT_BASE/maui-steps-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$STEP_DIR"
: > "$STEP_DIR/uitest.log"

# Wait for the initial pixels:ok result (the probe emits it ~20 s after start).
_i=0
while [ "$_i" -lt "$MAUI_START_WAIT_SECONDS" ]; do
    _res="$(find_maui_result)"
    if [ -n "$_res" ] && grep -Fq 'pixels:ok' "$_res" 2>/dev/null; then
        break
    fi
    sleep 1
    _i=$((_i + 1))
done
_res="$(find_maui_result)"
[ -n "$_res" ] && [ -f "$_res" ] || fail "MAUI result file not found after startup"
grep -Fq 'pixels:ok' "$_res" || fail "MAUI probe did not reach pixels:ok"
grep -Fq 'state=drawn' "$_res" || fail "MAUI probe not in state=drawn"
grep -Fq 'nodes=9' "$_res" || fail "MAUI a11y nodes=9 missing"
grep -Fq 'roles=button=1+group=5+text=2+textInput=1' "$_res" || fail "MAUI a11y roles mismatch"
grep -Fq 'announce=True' "$_res" || fail "MAUI announce=True missing"
grep -Fq 'pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)' "$_res" || fail "MAUI pixel fill/bg mismatch"
snapshot_maui "$STEP_DIR/maui-result-t0.txt" || true
# Let desktop focus settle before system input, matching the prior runs.
sleep 5

# Try to derive the MAUI content origin from a live uitest dumpLayout
# (XComponent bounds), falling back to the stock 1280x800 default (211,146).
_layout="$STEP_DIR/layout-maui-input.json"
if timeout 20 uitest dumpLayout -p "$_layout" -b "$BUNDLE" >/dev/null 2>&1 && [ -s "$_layout" ]; then
    _flat=""
    while IFS= read -r _ln || [ -n "$_ln" ]; do _flat="$_flat$_ln"; done < "$_layout"
    _origin="$(printf '%s' "$_flat" | sed -n 's/.*"bounds":"\[\([0-9][0-9]*\),\([0-9][0-9]*\)\]\[[0-9][0-9]*,[0-9][0-9]*\]"[^}]*"type":"XComponent".*/\1 \2/p' | head -n 1)"
    if [ -n "$_origin" ]; then
        _ox="$(printf '%s' "$_origin" | cut -d' ' -f1)"
        _oy="$(printf '%s' "$_origin" | cut -d' ' -f2)"
        MAUI_ORIGIN_X="$_ox"
        MAUI_ORIGIN_Y="$_oy"
        log "MAUI origin auto-detected from XComponent bounds: ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
    else
        log "MAUI origin: dumpLayout present but XComponent bounds not parsed; using ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
    fi
else
    log "MAUI origin: dumpLayout unavailable; using ${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y}"
fi

# Parse the a11y node centers reported in the MAUI result (surface-local
# coordinates) and add the window content origin.
_btn="$(sed -n 's/.*button=\([0-9][0-9]*\),\([0-9][0-9]*\).*/\1 \2/p' "$_res" | head -n 1)"
_entry="$(sed -n 's/.*entry=\([0-9][0-9]*\),\([0-9][0-9]*\).*/\1 \2/p' "$_res" | head -n 1)"
[ -n "$_btn" ] || _btn="82 390"
[ -n "$_entry" ] || _entry="66 340"
BX="$(printf '%s' "$_btn" | cut -d' ' -f1)"
BY="$(printf '%s' "$_btn" | cut -d' ' -f2)"
EX="$(printf '%s' "$_entry" | cut -d' ' -f1)"
EY="$(printf '%s' "$_entry" | cut -d' ' -f2)"
log "MAUI coordinates: origin=${MAUI_ORIGIN_X},${MAUI_ORIGIN_Y} button=${BX},${BY} entry=${EX},${EY}"

log "== step 3/6: MAUI system input (click, swipe left, button, entry) =="
click_with_retry root-tap $((MAUI_ORIGIN_X + 400)) $((MAUI_ORIGIN_Y + 250)) 'tapped' || true
snapshot_maui "$STEP_DIR/maui-result-tap.txt" || true

ui swipe-left swipe $((MAUI_ORIGIN_X + 650)) $((MAUI_ORIGIN_Y + 450)) \
                     $((MAUI_ORIGIN_X + 150)) $((MAUI_ORIGIN_Y + 450))
if ! wait_event 'swiped:Left' swipe-left 25; then
    log "retrying swipe-left once"
    ui swipe-left-retry swipe $((MAUI_ORIGIN_X + 650)) $((MAUI_ORIGIN_Y + 450)) \
                             $((MAUI_ORIGIN_X + 150)) $((MAUI_ORIGIN_Y + 450))
    wait_event 'swiped:Left' swipe-left-retry 20 || true
fi
snapshot_maui "$STEP_DIR/maui-result-swipe.txt" || true

click_with_retry button $((MAUI_ORIGIN_X + BX)) $((MAUI_ORIGIN_Y + BY)) 'button-clicked' || true
snapshot_maui "$STEP_DIR/maui-result-button.txt" || true

ui entry-focus click $((MAUI_ORIGIN_X + EX)) $((MAUI_ORIGIN_Y + EY))
sleep 2
# Use focused text injection: `inputText <x> <y>` clicks the coordinate again and
# can hit the soft keyboard when the window origin shifts (e.g. 3x64probe on KVM).
ui inputText text x64probe
wait_entry_x64probe 45 || true
snapshot_maui "$STEP_DIR/maui-result-inputtext.txt" || true

log "== step 4/6: MAUI soak ${MAUI_SOAK_SECONDS}s (~320 s subwindow request + 10 min stability) =="
SOAK_START="$(date +%s)"
while :; do
    _now="$(date +%s)"
    _elapsed=$((_now - SOAK_START))
    [ "$_elapsed" -ge "$MAUI_SOAK_SECONDS" ] && break
    sleep 10
    _after="$(date +%s)"
    _el="$((_after - SOAK_START))"
    if [ $((_el % 60)) -lt 10 ]; then
        log "soak ${_el}s / ${MAUI_SOAK_SECONDS}s"
    fi
done
_res="$(find_maui_result)"
[ -n "$_res" ] && [ -f "$_res" ] || fail "MAUI result file disappeared during soak"
_pid="$(sed -n 's/.* pid=\([0-9][0-9]*\).*/\1/p' "$_res" | head -n 1)"
_pid_alive=0
if [ -n "$_pid" ] && [ -d "/proc/$_pid" ]; then
    _pid_alive=1
    log "PASS MAUI PID $_pid alive after ${MAUI_SOAK_SECONDS}s soak"
else
    log "WARN MAUI PID '${_pid:-?}' not alive after soak"
fi
if grep -Fq 'subwindow:Failed' "$_res" 2>/dev/null && grep -Fq 'code=801' "$_res" 2>/dev/null; then
    log "PASS subwindow failure guard code=801 present"
elif grep -Fq 'subwindow-window-created' "$_res" 2>/dev/null; then
    log "PASS subwindow success event present"
elif grep -Fq 'subwindow:Failed' "$_res" 2>/dev/null; then
    log "WARN subwindow failure present with non-801 code (record verbatim)"
elif grep -Fq 'subwindow-open:requested' "$_res" 2>/dev/null; then
    log "WARN subwindow-open requested without terminal event"
else
    log "WARN no subwindow event observed in MAUI result"
fi
# Also snapshot the app status provider line (V4) and final result.
_status_src="/data/app/el2/100/base/$BUNDLE/haps/entry/files/dotnet-status.txt"
if [ -f "$_status_src" ]; then
    cp -f "$_status_src" "$STEP_DIR/maui-status-final.txt" 2>/dev/null || cat "$_status_src" > "$STEP_DIR/maui-status-final.txt" 2>/dev/null || true
    if grep -Fq 'accessibility provider status=' "$STEP_DIR/maui-status-final.txt" 2>/dev/null; then
        log "PASS V4 a11y status: $(grep -F 'accessibility provider status=' "$STEP_DIR/maui-status-final.txt" | tail -n 1)"
    else
        log "WARN no accessibility provider status line in final MAUI status"
    fi
fi
snapshot_maui "$STEP_DIR/maui-result-final.txt" || true
{
    echo "soak_seconds=$MAUI_SOAK_SECONDS"
    echo "soak_start_epoch=$SOAK_START"
    echo "soak_end_epoch=$(date +%s)"
    echo "maui_pid=$_pid"
    echo "maui_pid_alive=$_pid_alive"
    echo "maui_result=$_res"
    [ -n "$_res" ] && [ -f "$_res" ] && cat "$_res"
} > "$STEP_DIR/soak-metadata.txt" 2>/dev/null || true
# Capture the passed-surface state while MAUI is still alive/foreground.
sh "$KIT_DIR/run-x64-probes.sh" capture || true

log "== step 5/6: capture / MAUI collection =="
sh "$KIT_DIR/run-x64-probes.sh" maui-collect || true

log "== step 6/6: V7 durable WebView probe (offline HtmlWebViewSource + HTTPS example.com public-network smoke) =="
sh "$KIT_DIR/run-x64-probes.sh" webview || log "WARN: webview mode returned non-zero; any collected webview result files remain in $OUT_BASE"

if command -v hilog >/dev/null 2>&1; then
    timeout 15 hilog 2>/dev/null | tail -n 20000 > "$OUT_BASE/hilog-session.txt" 2>/dev/null || true
    if [ -f "$OUT_BASE/hilog-session.txt" ]; then
        _hlines="$(wc -l < "$OUT_BASE/hilog-session.txt" 2>/dev/null || echo 0)"
        _hbad="$(grep -Eic 'APP_FREEZE|CppCrash|JsError|THREAD_BLOCK|LIFECYCLE_TIMEOUT|FATAL|SIGSEGV|SIGABRT|jscrash|cppcrash' "$OUT_BASE/hilog-session.txt" 2>/dev/null || true)"
        log "hilog-session.txt lines=${_hlines} fatal-marker-lines=${_hbad:-0}"
    fi
fi
sh "$KIT_DIR/collect-x64-results.sh" || fail "result packaging failed"

log "REGRESSION COMPLETE (V0-V7). Copy the printed /data/local/tmp/x64-kit-results-*.tar.gz back to the host."
log "Optional full hilog capture on the host: hdc shell hilog > regression-hilog.txt"
