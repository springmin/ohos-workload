#!/system/bin/sh
# Drives the OpenHarmony x64 / KaihongOS 6.1 feasibility probes inside the guest.
# Run from the extracted kit on a root/developer shell (bm/aa are in /system/bin):
#   sh run-x64-probes.sh all
# Individual modes: env baseline tls webfull maui maui-collect capture webview
# NOTE: the webview mode accesses https://example.com/ (public network smoke, V7)
# and is intentionally not part of "all" so the main suite stays offline.
set -u
export PATH=/system/bin:/vendor/bin:/bin:$PATH
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUNDLE=mauidemo.dotnet.springmin.com
OUT_BASE="${X64_RESULTS_DIR:-/data/local/tmp/x64-kit-results}"
RUN_ID="$(date +%Y%m%d-%H%M%S)"
OUT="$OUT_BASE/$RUN_ID"
LOGFILE="$OUT/run.log"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOGFILE"; }
die() { log "ERROR: $*"; exit 1; }
need_cmds() {
    for c in bm aa; do
        command -v "$c" >/dev/null 2>&1 || die "missing $c in PATH (run inside KaihongOS guest shell)"
    done
}
collect_path() { # <name> <dest>
    _name="$1"; _dest="$2"
    _p="$(find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" -name "$_name" -type f 2>/dev/null | head -n 1)"
    if [ -n "$_p" ] && [ -f "$_p" ]; then
        cp -f "$_p" "$_dest" 2>/dev/null || cat "$_p" > "$_dest" 2>/dev/null || true
        log "collected $_p -> $_dest"
        return 0
    fi
    log "WARN: result file $_name not found"
    return 1
}
copy_app_sidecars() { # <prefix>
    _p="$1"
    _status="/data/app/el2/100/base/$BUNDLE/haps/entry/files/dotnet-status.txt"
    [ -f "$_status" ] && { cp -f "$_status" "$OUT/$_p-status.txt" 2>/dev/null || cat "$_status" > "$OUT/$_p-status.txt" 2>/dev/null || true; }
    _console="/data/app/el2/100/base/$BUNDLE/haps/entry/temp/x64hap-webfull-console.log"
    [ -f "$_console" ] && { cp -f "$_console" "$OUT/$_p-console.log" 2>/dev/null || cat "$_console" > "$OUT/$_p-console.log" 2>/dev/null || true; }
}
wait_result() { # <name> <timeout_s> <dest>
    _name="$1"; _limit="$2"; _dest="$3"; _start="$(date +%s)"
    while :; do
        _p="$(find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" -name "$_name" -type f 2>/dev/null | head -n 1)"
        if [ -n "$_p" ] && [ -f "$_p" ]; then
            sleep 1
            cp -f "$_p" "$_dest" 2>/dev/null || cat "$_p" > "$_dest" 2>/dev/null || true
            _now="$(date +%s)"; _elapsed=$((_now - _start))
            log "result found after ${_elapsed}s: $_p"
            return 0
        fi
        _now="$(date +%s)"; _elapsed=$((_now - _start))
        [ "$_elapsed" -ge "$_limit" ] && { log "WARN: timed out waiting for $_name (${_limit}s)"; return 1; }
        sleep 2
    done
}
wait_result_contains() { # <name> <pattern> <timeout_s> <dest>
    _name="$1"; _pat="$2"; _limit="$3"; _dest="$4"; _start="$(date +%s)"
    while :; do
        _p="$(find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" -name "$_name" -type f 2>/dev/null | head -n 1)"
        if [ -n "$_p" ] && [ -f "$_p" ] && grep -q "$_pat" "$_p" 2>/dev/null; then
            cp -f "$_p" "$_dest" 2>/dev/null || cat "$_p" > "$_dest" 2>/dev/null || true
            _now="$(date +%s)"; _elapsed=$((_now - _start))
            log "result pattern '$_pat' found after ${_elapsed}s: $_p"
            return 0
        fi
        _now="$(date +%s)"; _elapsed=$((_now - _start))
        [ "$_elapsed" -ge "$_limit" ] && { log "WARN: timed out waiting for $_name pattern '$_pat' (${_limit}s)"; return 1; }
        sleep 2
    done
}
remove_results() { # <name>
    find "/data/app/el2/100/base/$BUNDLE" "/data/local/tmp" -name "$1" -type f 2>/dev/null | while read -r _f; do
        rm -f "$_f" 2>/dev/null || true
    done
}
cleanup_known_results() {
    for _n in x64hap-result.txt x64hap-tlsdiag-result.txt x64hap-webfull-result.txt x64hap-maui-result.txt \
              x64hap-webview-result.txt x64hap-webview-html-result.txt; do
        remove_results "$_n"
    done
}
install_hap() { # <hap> <label>
    _hap="$1"; _label="$2"
    [ -f "$KIT_DIR/$_hap" ] || die "missing $KIT_DIR/$_hap"
    log "uninstall $BUNDLE"
    aa force-stop "$BUNDLE" > "$OUT/$_label-force-stop.txt" 2>&1 || true
    bm uninstall -n "$BUNDLE" > "$OUT/$_label-uninstall.txt" 2>&1 || true
    cleanup_known_results
    sleep 2
    log "install $_hap"
    bm install -p "$KIT_DIR/$_hap" > "$OUT/$_label-install.txt" 2>&1
    _rc=$?
    cat "$OUT/$_label-install.txt" >> "$LOGFILE" 2>/dev/null || true
    [ "$_rc" -eq 0 ] || die "bm install $_hap failed rc=$_rc (see $OUT/$_label-install.txt)"
    bm dump -n "$BUNDLE" > "$OUT/$_label-bm-dump.txt" 2>&1 || true
    sleep 3
}
start_app() { # <label>
    _label="$1"
    log "start $BUNDLE ($_label)"
    aa start -a EntryAbility -b "$BUNDLE" > "$OUT/$_label-aa-start.txt" 2>&1
    _rc=$?
    cat "$OUT/$_label-aa-start.txt" >> "$LOGFILE" 2>/dev/null || true
    log "aa start rc=$_rc"
}
run_result_app() { # <hap> <label> <result_name> <timeout>
    _hap="$1"; _label="$2"; _res="$3"; _to="$4"
    install_hap "$_hap" "$_label"
    remove_results "$_res"
    start_app "$_label"
    wait_result "$_res" "$_to" "$OUT/$_label-result.txt" || true
    copy_app_sidecars "$_label"
}
do_env() {
    {
        echo "=== date: $(date) ==="
        uname -a 2>&1 || true
        id 2>&1 || true
        cat /proc/mounts 2>/dev/null | grep -E ' /proc | /data | / ' | head -10 || true
        for p in const.product.software.version const.ohos.version const.ohos.apiversion \
                 const.ohos.fullname const.ohos.releasetype const.product.model \
                 const.product.devicetype const.product.brand persist.hdc.mode.tcp; do
            echo "param $p=$(param get "$p" 2>/dev/null)"
        done
        command -v bm aa uitest snapshot_display param hdc hdcd 2>&1 || true
    } > "$OUT/env.txt" 2>&1
    log "saved environment -> $OUT/env.txt"
}
do_baseline() {
    run_result_app x64hap-console-jit.hap baseline-jit x64hap-result.txt 180
    run_result_app x64hap-console-aot.hap baseline-aot x64hap-result.txt 180
}
do_tls() {
    run_result_app x64hap-tlsdiag.hap tlsdiag x64hap-tlsdiag-result.txt 240
}
do_webfull() {
    install_hap x64hap-webfull.hap webfull-run1
    start_app webfull-run1
    wait_result x64hap-webfull-result.txt 300 "$OUT/webfull-run1-result.txt" || true
    copy_app_sidecars webfull-run1
    log "force-stop without uninstall for dp-persist reuse run"
    aa force-stop "$BUNDLE" > "$OUT/webfull-run2-force-stop.txt" 2>&1 || true
    sleep 3
    cleanup_known_results
    start_app webfull-run2
    wait_result x64hap-webfull-result.txt 300 "$OUT/webfull-run2-result.txt" || true
    copy_app_sidecars webfull-run2
}
do_maui() {
    install_hap x64hap-maui.hap maui
    start_app maui
    wait_result_contains x64hap-maui-result.txt "pixels:ok" 120 "$OUT/maui-result-t0.txt" || true
    copy_app_sidecars maui
    log "MAUI probe started. The primary window should be visible."
    log "Interact in the window: tap blank area, swipe left, click Probe Button, click Probe Entry and type x64probe."
    log "Wait at least 6 minutes after start for the subwindow/801 event, then run:"
    log "  sh $KIT_DIR/run-x64-probes.sh maui-collect"
}
do_maui_collect() {
    _dest="$OUT/maui-result-$(date +%H%M%S).txt"
    collect_path x64hap-maui-result.txt "$_dest" || true
    copy_app_sidecars maui
    log "MAUI result snapshot saved; copy the whole results directory back to the test owner."
}
do_webview() {
    install_hap x64hap-webview.hap webview
    start_app webview
    wait_result_contains x64hap-webview-result.txt "offline=ok" 180 "$OUT/webview-offline-result.txt" || true
    collect_path x64hap-webview-html-result.txt "$OUT/webview-html-result.txt" || true
    copy_app_sidecars webview
    # The probe holds the offline document for ~20s for screenshots, then loads
    # https://example.com/ (V7 network smoke). Wait for the final phase.
    wait_result_contains x64hap-webview-result.txt "done=True" 180 "$OUT/webview-final-result.txt" || true
    copy_app_sidecars webview
    log "webview probe finished (offline + HTTPS example.com public-network smoke)"
}
do_capture() {
    mkdir -p "$OUT/capture"
    log "snapshot_display attempt"
    timeout 20 snapshot_display -f "$OUT/capture/snapshot.jpeg" > "$OUT/capture/snapshot-display.log" 2>&1 || true
    log "uitest dumpLayout attempt"
    timeout 30 uitest dumpLayout -p "$OUT/capture/layout.json" -b "$BUNDLE" > "$OUT/capture/dump-layout.log" 2>&1 || true
    log "uitest screenCap attempt"
    timeout 30 uitest screenCap -p "$OUT/capture/screen.png" > "$OUT/capture/screen-cap.log" 2>&1 || true
    log "capture attempts finished (stock-image failures are recorded, not modified)"
}
main() {
    mkdir -p "$OUT"
    log "x64 KaihongOS test kit run: $RUN_ID"
    log "results directory: $OUT"
    mode="${1:-all}"
    case "$mode" in
        env) do_env ;;
        baseline) need_cmds; do_baseline ;;
        tls) need_cmds; do_tls ;;
        webfull) need_cmds; do_webfull ;;
        maui) need_cmds; do_maui ;;
        maui-collect) do_maui_collect ;;
        webview) need_cmds; do_webview ;;
        capture) do_capture ;;
        all)
            need_cmds
            do_env
            do_baseline
            do_tls
            do_webfull
            do_maui
            do_capture
            log "ALL requested steps finished. Interact with MAUI, wait for the 6-minute subwindow marker, then run maui-collect. Run the separate 'webview' mode explicitly for the public-network V7 smoke (https://example.com/)."
            ;;
        *)
            echo "usage: sh $0 {all|env|baseline|tls|webfull|maui|maui-collect|webview|capture}" >&2
            exit 2 ;;
    esac
    log "done: $OUT"
    echo "RESULTS_DIR=$OUT"
}
main "$@"
