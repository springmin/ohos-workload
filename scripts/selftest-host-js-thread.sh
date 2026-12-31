#!/bin/sh
# selftest-host-js-thread.sh - source-wiring regression gate for the host's same-JS-thread
# synchronous callback path (src/OpenHarmonyHost/host_napi.cpp, HostCallJs).
#
# Managed callbacks (touch, text, lifecycle, frame) run on the ArkTS/JS thread. If HostCallJs
# queues them through the TSFN and waits for the same thread to dispatch them, it self-deadlocks
# until kHostCallTimeoutMs and freezes Entry focus/input (THREAD_BLOCK_3S / APP_INPUT_BLOCK).
# The shipped host therefore:
#   * retains the shell callback in HostSink::callback_ref at registration time;
#   * invokes it directly (HostSinkDispatch) when HostIsJsThread() is true, before any TSFN wait;
#   * releases callback_ref in HostSinkReset.
# This gate pins those source markers and proves the check is load-bearing by mutating a copy
# (red control). It needs no compiler, device, SDK or network.
#
# Env: SELFTEST_TMPDIR=<dir>  work dir base (default: approved opencode dir, else TMPDIR, else /tmp)
#      SELFTEST_KEEP=1        keep the work dir even when all checks pass
# Exit: 0 = all checks passed; 1 = at least one check failed.
set -u

SELFTEST_VERSION="1 (2026-12-31)"
log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
HOST="$W/src/OpenHarmonyHost/host_napi.cpp"
WORK_BASE="${SELFTEST_TMPDIR:-}"
if [ -z "$WORK_BASE" ]; then
    if [ -d /data/storage/el2/base/tmp/opencode ]; then
        WORK_BASE="/data/storage/el2/base/tmp/opencode"
    elif [ -n "${TMPDIR:-}" ]; then
        WORK_BASE="$TMPDIR"
    else
        WORK_BASE="/tmp"
    fi
fi
KEEP="${SELFTEST_KEEP:-0}"
[ -f "$HOST" ] || { printf 'FATAL: missing %s\n' "$HOST" >&2; exit 1; }
WORK="$(mktemp -d "$WORK_BASE/selftest-host-js-thread.XXXXXX")" || exit 1
CHECKS=0
FAILED=0
cleanup() {
    if [ "$KEEP" = 1 ] || [ "$FAILED" -ne 0 ]; then log "work dir kept: $WORK"; else rm -rf "$WORK"; fi
}
trap 'cleanup' 0 1 2 3 15
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }

check_file() { # <file>; prints missing markers, returns 1 when any is missing
    _f="$1"; _missing=0
    for _marker in \
        "static bool HostIsJsThread() {" \
        "napi_ref callback_ref = nullptr;" \
        "if (HostIsJsThread()) {" \
        "callback_ref = sink.callback_ref;" \
        "napi_get_reference_value(env, callback_ref, &callback)" \
        "HostSinkDispatch(env, callback, &sink, call);" \
        "sink.callback_ref = callback_ref;" \
        "napi_delete_reference(env, sink.callback_ref);" \
        "HostSinkReset(sink, env);"; do
        grep -Fq -- "$_marker" "$_f" 2>/dev/null || {
            printf '  missing marker: %s\n' "$_marker"
            _missing=1
        }
    done
    # The direct same-thread branch must precede the TSFN queue/wait path inside HostCallJs
    # (other functions also call HostIsJsThread, so scope the ordering to that function).
    _start="$(grep -nF 'static napi_status HostCallJs(HostSink& sink' "$_f" | head -1 | cut -d: -f1)"
    _direct="$(awk -v s="${_start:-0}" 'NR>s && index($0,"if (HostIsJsThread()) {"){print NR; exit}' "$_f")"
    _tsfn="$(awk -v s="${_start:-0}" 'NR>s && index($0,"status = napi_call_threadsafe_function(sink.tsfn, call, napi_tsfn_nonblocking);"){print NR; exit}' "$_f")"
    _wait="$(awk -v s="${_start:-0}" 'NR>s && index($0,"reply->cv.wait_for(lock, std::chrono::milliseconds(kHostCallTimeoutMs)"){print NR; exit}' "$_f")"
    if [ -z "$_direct" ] || [ -z "$_tsfn" ] || [ -z "$_wait" ] ||
       [ "$_direct" -ge "$_tsfn" ] || [ "$_tsfn" -ge "$_wait" ]; then
        printf '  ordering: direct=%s tsfn=%s wait=%s\n' "$_direct" "$_tsfn" "$_wait"
        _missing=1
    fi
    return "$_missing"
}

log "selftest-host-js-thread v$SELFTEST_VERSION"
log "source: $HOST"
log "work:   $WORK"

section "T1 shipped host same-thread path"
if check_file "$HOST" > "$WORK/check.log" 2>&1; then
    pass_ "T1 host_napi.cpp carries the retained-callback direct-dispatch path"
else
    sed 's/^/   /' "$WORK/check.log" >&2
    fail_ "T1 host_napi.cpp is missing the same-thread callback wiring"
fi
# Pin the marker count and lifecycle: callback_ref must be deleted on reset and the sink reset
# must pass env for the reference deletion.
if [ "$(grep -cF 'HostSinkReset(sink, env);' "$HOST")" -ge 1 ] &&
   grep -Fq 'napi_delete_reference(env, sink.callback_ref);' "$HOST" &&
   grep -Fq 'callback_ref = sink.callback_ref;' "$HOST"; then
    pass_ "T1 callback_ref is created, read on the same thread and released by HostSinkReset"
else
    fail_ "T1 callback_ref lifecycle markers are incomplete"
fi

section "T2 red control: removing the same-thread branch fails the gate"
sed 's/if (HostIsJsThread()) {/if (false) {/' "$HOST" > "$WORK/host_napi-no-direct.cpp"
if check_file "$WORK/host_napi-no-direct.cpp" > "$WORK/red.log" 2>&1; then
    fail_ "T2 the red-control copy without the same-thread branch was accepted"
else
    pass_ "T2 the gate rejects the copy without the same-thread branch"
fi
if grep -Fq 'missing marker: if (HostIsJsThread()) {' "$WORK/red.log" &&
   grep -Fq 'ordering:' "$WORK/red.log"; then
    pass_ "T2 the red-control failure names the missing branch/ordering"
else
    fail_ "T2 the red-control failure does not explain the missing same-thread branch"
fi

section "T3 red control: dropping reference cleanup fails the gate"
sed 's/napi_delete_reference(env, sink.callback_ref);/napi_delete_reference(env, nullptr);/' "$HOST" > "$WORK/host_napi-no-delete.cpp"
if check_file "$WORK/host_napi-no-delete.cpp" > "$WORK/red2.log" 2>&1; then
    fail_ "T3 the red-control copy without callback_ref deletion was accepted"
else
    pass_ "T3 the gate rejects the copy without callback_ref cleanup"
fi

section "summary"
log "checks: $CHECKS, failed: $FAILED"
if [ "$FAILED" -gt 0 ]; then
    log "SELFTEST FAILED - work dir kept: $WORK"
    exit 1
fi
log "SELFTEST OK - same-JS-thread HostCallJs direct-dispatch contract holds"
exit 0
