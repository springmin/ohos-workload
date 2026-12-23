#!/bin/sh
# L3 diagnostics revalidation probes on a non-sandboxed OpenHarmony host/runner.
# Records crash-time minidump, external dump attach, and EventPipe results.
# Usage: DOTNET_ROOT=<root> sh run-diagnostics-probes.sh <output-dir>
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${1:-}"
if [ -z "$OUT" ]; then
    echo "usage: $0 <output-dir>" >&2
    exit 2
fi
mkdir -p "$OUT"
SUMMARY="$OUT/summary.txt"
: > "$SUMMARY"

DOTNET_ROOT="${DOTNET_ROOT:-$(dirname "$(command -v dotnet)")}"
DOTNET="${DOTNET:-$DOTNET_ROOT/dotnet}"
export DOTNET_ROOT
export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1

log() {
    printf '%s\n' "$*" | tee -a "$SUMMARY"
}
probe_result() {
    printf 'PROBE_RESULT %s=%s\n' "$1" "$2" | tee -a "$SUMMARY"
}

log "=== diagnostics probe environment ==="
uname -a | tee -a "$SUMMARY"
log "dotnet_root=$DOTNET_ROOT dotnet=$DOTNET"
"$DOTNET" --version 2>&1 | sed 's/^/dotnet-version: /' | tee -a "$SUMMARY"

CLIENT_DLL="$(find "$DOTNET_ROOT/sdk" -maxdepth 3 -name Microsoft.Diagnostics.NETCore.Client.dll 2>/dev/null | sort -V | tail -1)"
if [ -z "$CLIENT_DLL" ]; then
    log "FATAL: Microsoft.Diagnostics.NETCore.Client.dll not found under $DOTNET_ROOT/sdk"
    exit 1
fi
log "diagnostics_client=$CLIENT_DLL"

log "=== build probes ==="
if ! "$DOTNET" build "$HERE/target/DiagTarget.csproj" -c Release -v:q \
        -p:NuGetAudit=false -p:UseSharedCompilation=false -o "$OUT/bin-target" \
        > "$OUT/build-target.log" 2>&1; then
    cat "$OUT/build-target.log"
    exit 1
fi
if ! "$DOTNET" build "$HERE/client/DiagTool.csproj" -c Release -v:q \
        -p:NuGetAudit=false -p:UseSharedCompilation=false \
        -p:DiagnosticsClientDll="$CLIENT_DLL" -o "$OUT/bin-client" \
        > "$OUT/build-client.log" 2>&1; then
    cat "$OUT/build-client.log"
    exit 1
fi
log "build: OK"

TARGET_PID=""
TARGET_LAUNCHER=""
cleanup() {
    if [ -n "$TARGET_PID" ]; then
        kill "$TARGET_PID" >/dev/null 2>&1 || true
    fi
    if [ -n "$TARGET_LAUNCHER" ]; then
        kill "$TARGET_LAUNCHER" >/dev/null 2>&1 || true
        wait "$TARGET_LAUNCHER" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT INT TERM

log "=== step 2: crash-time minidump (JIT host CLI process) ==="
CRASH_DIR="$OUT/crash"
rm -rf "$CRASH_DIR"
mkdir -p "$CRASH_DIR/tmp"
crash_kind="failfast"
env DOTNET_ROOT="$DOTNET_ROOT" DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
    DOTNET_DbgEnableMiniDump=1 DOTNET_DbgMiniDumpType=4 \
    DOTNET_DbgMiniDumpName="$CRASH_DIR/crash-%p.dmp" TMPDIR="$CRASH_DIR/tmp" \
    timeout 90 "$DOTNET" "$OUT/bin-target/DiagTarget.dll" crash "$crash_kind" \
    > "$CRASH_DIR/$crash_kind.log" 2>&1
crash_rc=$?
grep -E 'DIAGTARGET|Process terminated|failfast|\[createdump\]|Unhandled' \
    "$CRASH_DIR/$crash_kind.log" 2>/dev/null | sed 's/^/  /' | tee -a "$SUMMARY"
crash_dump="$(ls "$CRASH_DIR"/crash-*.dmp 2>/dev/null | head -1)"
if [ -z "$crash_dump" ]; then
    # Fall back to a hard signal crash so the signal-handler path is not hidden by
    # the managed FailFast path.
    crash_kind="segv"
    env DOTNET_ROOT="$DOTNET_ROOT" DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
        DOTNET_DbgEnableMiniDump=1 DOTNET_DbgMiniDumpType=4 \
        DOTNET_DbgMiniDumpName="$CRASH_DIR/crash-%p.dmp" TMPDIR="$CRASH_DIR/tmp" \
        timeout 90 "$DOTNET" "$OUT/bin-target/DiagTarget.dll" crash "$crash_kind" \
        > "$CRASH_DIR/$crash_kind.log" 2>&1
    crash_rc=$?
    grep -E 'DIAGTARGET|Process terminated|\[createdump\]|Unhandled|Segmentation' \
        "$CRASH_DIR/$crash_kind.log" 2>/dev/null | sed 's/^/  /' | tee -a "$SUMMARY"
    crash_dump="$(ls "$CRASH_DIR"/crash-*.dmp 2>/dev/null | head -1)"
fi
if [ -n "$crash_dump" ]; then
    crash_size="$(wc -c < "$crash_dump" | tr -d ' ')"
    crash_magic="$(od -An -tx1 -N8 "$crash_dump" 2>/dev/null | tr -d ' \n')"
    log "CRASH_MINIDUMP kind=$crash_kind rc=$crash_rc file=$crash_dump size=$crash_size magic=$crash_magic"
    probe_result crash_minidump pass
else
    log "CRASH_MINIDUMP kind=$crash_kind rc=$crash_rc file=none"
    probe_result crash_minidump fail
fi

WORK="$OUT/session"
rm -rf "$WORK"
mkdir -p "$WORK"

start_target() { # <name> <tmpdir|unset>
    name="$1"
    tmp="$2"
    ready="$WORK/$name.ready"
    stop="$WORK/$name.stop"
    rm -f "$ready" "$stop"
    if [ "$tmp" = "unset" ]; then
        env -u DOTNET_DbgEnableMiniDump -u TMPDIR DOTNET_ROOT="$DOTNET_ROOT" \
            DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
            "$DOTNET" "$OUT/bin-target/DiagTarget.dll" serve "$ready" "$stop" \
            > "$WORK/$name.log" 2>&1 &
    else
        mkdir -p "$tmp"
        env -u DOTNET_DbgEnableMiniDump TMPDIR="$tmp" DOTNET_ROOT="$DOTNET_ROOT" \
            DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1 \
            "$DOTNET" "$OUT/bin-target/DiagTarget.dll" serve "$ready" "$stop" \
            > "$WORK/$name.log" 2>&1 &
    fi
    TARGET_LAUNCHER=$!
    i=0
    while [ ! -s "$ready" ] && [ "$i" -lt 100 ]; do
        sleep 0.1
        i=$((i + 1))
    done
    if [ ! -s "$ready" ]; then
        log "TARGET_START_FAIL name=$name tmpdir=$tmp"
        cat "$WORK/$name.log" 2>/dev/null | sed 's/^/  /' | tee -a "$SUMMARY"
        return 1
    fi
    TARGET_PID="$(cat "$ready")"
    log "TARGET_STARTED name=$name pid=$TARGET_PID tmpdir=$tmp"
    if [ "$tmp" != "unset" ]; then
        ls -la "$tmp" 2>&1 | sed 's/^/  tmp: /' | tee -a "$SUMMARY"
    fi
    return 0
}

stop_target() { # <name>
    name="$1"
    if [ -n "$TARGET_PID" ]; then
        touch "$WORK/$name.stop"
        kill "$TARGET_PID" >/dev/null 2>&1 || true
        TARGET_PID=""
    fi
    if [ -n "$TARGET_LAUNCHER" ]; then
        wait "$TARGET_LAUNCHER" >/dev/null 2>&1 || true
        TARGET_LAUNCHER=""
    fi
}

log "=== step 3/4: external attach and EventPipe (custom TMPDIR) ==="
TMP_CUSTOM="$WORK/tmp-custom"
if start_target custom "$TMP_CUSTOM"; then
    log "-- published processes --"
    TMPDIR="$TMP_CUSTOM" "$DOTNET" "$OUT/bin-client/DiagTool.dll" published 2>&1 \
        | sed 's/^/  /' | tee -a "$SUMMARY"
    log "-- external environment --"
    TMPDIR="$TMP_CUSTOM" "$DOTNET" "$OUT/bin-client/DiagTool.dll" env "$TARGET_PID" 2>&1 \
        | sed 's/^/  /' | tee -a "$SUMMARY"

    log "-- external dump attach --"
    attach_dump="$WORK/attach.dmp"
    TMPDIR="$TMP_CUSTOM" "$DOTNET" "$OUT/bin-client/DiagTool.dll" dump "$TARGET_PID" "$attach_dump" \
        > "$WORK/attach-dump.log" 2>&1
    attach_rc=$?
    sed 's/^/  /' "$WORK/attach-dump.log" | tee -a "$SUMMARY"
    if [ -s "$attach_dump" ]; then
        log "ATTACH_DUMP rc=$attach_rc file=$attach_dump size=$(wc -c < "$attach_dump" | tr -d ' ')"
        probe_result external_dump pass
    else
        log "ATTACH_DUMP rc=$attach_rc file=none"
        probe_result external_dump fail
    fi

    log "-- EventPipe session --"
    trace="$WORK/events.nettrace"
    TMPDIR="$TMP_CUSTOM" "$DOTNET" "$OUT/bin-client/DiagTool.dll" eventpipe "$TARGET_PID" "$trace" 4 \
        > "$WORK/eventpipe.log" 2>&1
    ep_rc=$?
    sed 's/^/  /' "$WORK/eventpipe.log" | tee -a "$SUMMARY"
    if [ "$ep_rc" -eq 0 ] && [ -s "$trace" ]; then
        log "EVENTPIPE rc=$ep_rc file=$trace size=$(wc -c < "$trace" | tr -d ' ')"
        probe_result eventpipe_tmpdir pass
    else
        log "EVENTPIPE rc=$ep_rc file=${trace} missing_or_empty"
        probe_result eventpipe_tmpdir fail
    fi
    stop_target custom
else
    probe_result external_dump fail
    probe_result eventpipe_tmpdir fail
fi

log "=== step 4: EventPipe with default TMPDIR (unset) ==="
if start_target default unset; then
    trace_default="$WORK/events-default.nettrace"
    env -u TMPDIR "$DOTNET" "$OUT/bin-client/DiagTool.dll" eventpipe "$TARGET_PID" "$trace_default" 2 \
        > "$WORK/eventpipe-default.log" 2>&1
    ep_default_rc=$?
    sed 's/^/  /' "$WORK/eventpipe-default.log" | tee -a "$SUMMARY"
    sed 's/^/  target: /' "$WORK/default.log" 2>/dev/null | tee -a "$SUMMARY"
    if [ "$ep_default_rc" -eq 0 ] && [ -s "$trace_default" ]; then
        log "EVENTPIPE_DEFAULT rc=$ep_default_rc file=$trace_default size=$(wc -c < "$trace_default" | tr -d ' ')"
        probe_result eventpipe_default_tmpdir pass
    else
        log "EVENTPIPE_DEFAULT rc=$ep_default_rc file=$trace_default missing_or_empty"
        probe_result eventpipe_default_tmpdir fail
    fi
    stop_target default
else
    probe_result eventpipe_default_tmpdir fail
fi

log "=== summary ==="
grep '^PROBE_RESULT ' "$SUMMARY" || true
log "diagnostics probes finished; evidence in $OUT"
exit 0
