#!/bin/sh
# selftest-host-environment.sh - off-device tests for the host environment contract (P0-1).
#
# host_environment.c is pure POSIX C; no NAPI, OpenHarmony headers, SDK or device. The cases pin
# the context JSON extraction, HOME/TMPDIR/XDG_*/LANG application, the TZDIR export from the
# extracted <filesDir>/tzdata bundle, and the strict validation that rejects missing paths,
# relative paths or a missing locale before the runtime starts.
set -u

SELFTEST_VERSION="2 (2026-12-21)"
HOST_ENV_FLOOR=29

log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
HOST="$W/src/OpenHarmonyHost"
ENV_C="$HOST/host_environment.c"
ENV_H="$HOST/host_environment.h"
TEST="$HOST/host_environment_test.c"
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

for f in "$ENV_C" "$ENV_H" "$TEST"; do
    [ -f "$f" ] || { printf 'FATAL: missing %s\n' "$f" >&2; exit 1; }
done

WORK="$(mktemp -d "$WORK_BASE/selftest-host-environment.XXXXXX")" || {
    printf 'FATAL: cannot create a work dir under %s\n' "$WORK_BASE" >&2
    exit 1
}
CHECKS=0
FAILED=0
cleanup() {
    if [ "$KEEP" = 1 ] || [ "$FAILED" -ne 0 ]; then
        log "work dir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap 'cleanup' 0 1 2 3 15

pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }

log "selftest-host-environment v$SELFTEST_VERSION"
log "repo: $W"
log "work: $WORK"

section "T1 compiler probe"
printf 'int main(void) { return 0; }\n' > "$WORK/cc_probe.c"
CC_BIN=""
for candidate in ${CC:-} cc clang gcc; do
    [ -n "$candidate" ] || continue
    command -v "$candidate" >/dev/null 2>&1 || continue
    if env -u LD_LIBRARY_PATH "$candidate" -O2 -o "$WORK/cc_probe" "$WORK/cc_probe.c" > "$WORK/cc_probe.log" 2>&1 &&
        "$WORK/cc_probe" >> "$WORK/cc_probe.log" 2>&1; then
        CC_BIN="$candidate"
        break
    fi
done
if [ -n "$CC_BIN" ]; then
    pass_ "T1 compiler probe succeeded ($CC_BIN)"
else
    fail_ "T1 no working C compiler found (set CC=)"
fi

section "T2 build"
if [ -n "$CC_BIN" ]; then
    if env -u LD_LIBRARY_PATH "$CC_BIN" -O2 -Wall -Wextra -I"$HOST" "$ENV_C" "$TEST" \
        -o "$WORK/host-environment-test" > "$WORK/build.log" 2>&1; then
        pass_ "T2 host_environment.c + test compile cleanly"
    else
        sed 's/^/   /' "$WORK/build.log" >&2
        fail_ "T2 the environment helper unit test does not compile"
    fi
else
    fail_ "T2 skipped (no compiler)"
fi

section "T3 unit cases"
if [ -n "$CC_BIN" ] && [ -x "$WORK/host-environment-test" ]; then
    if TMPDIR="$WORK" "$WORK/host-environment-test" > "$WORK/test.log" 2>&1; then
        RC=0
    else
        RC=$?
    fi
    sed 's/^/   /' "$WORK/test.log"
    SUMMARY="$(sed -n 's/^host-environment: \([0-9][0-9]*\) checks, \([0-9][0-9]*\) failure(s)$/\1 \2/p' "$WORK/test.log" | tail -1)"
    CASES="${SUMMARY%% *}"
    FAILS="${SUMMARY##* }"
    if [ "$RC" -eq 0 ] && [ -n "$SUMMARY" ] && [ "$FAILS" = "0" ]; then
        pass_ "T3 unit binary exits 0 with $CASES/$CASES checks"
    else
        fail_ "T3 unit binary failed (exit $RC, summary '$SUMMARY')"
    fi
    if [ -n "$CASES" ] && [ "$CASES" -ge "$HOST_ENV_FLOOR" ] 2>/dev/null; then
        pass_ "T3 check count $CASES >= floor $HOST_ENV_FLOOR"
    else
        fail_ "T3 check count '$CASES' is below the floor $HOST_ENV_FLOOR"
    fi
else
    fail_ "T3 skipped (no unit binary)"
fi

section "T4 device build wiring"
if grep -q 'host_environment\.c' "$HOST/CMakeLists.txt"; then
    pass_ "T4 CMakeLists.txt compiles host_environment.c"
else
    fail_ "T4 CMakeLists.txt does not compile host_environment.c"
fi
if grep -q 'host_environment\.c' "$W/scripts/build-host.sh"; then
    pass_ "T4 build-host.sh compiles host_environment.c"
else
    fail_ "T4 build-host.sh does not compile host_environment.c"
fi
if grep -q 'OhosHostApplyEnvironmentPolicy' "$HOST/openharmony_host.c" &&
    grep -q 'OhosHostApplyEnvironmentPolicy("run_app"' "$HOST/openharmony_host.c" &&
    grep -q 'OhosHostApplyEnvironmentPolicy("set_app_context"' "$HOST/openharmony_host.c"; then
    pass_ "T4 openharmony_host.c applies the host environment policy on both launch paths and context refresh"
else
    fail_ "T4 openharmony_host.c does not apply the host environment policy to all runtime entry paths"
fi
if grep -q 'OhosHostResolveTzDataDir' "$ENV_C" &&
    grep -q 'SetEnvValue("TZDIR"' "$ENV_C"; then
    pass_ "T4 host_environment.c exports TZDIR from <filesDir>/tzdata"
else
    fail_ "T4 host_environment.c does not export TZDIR from the sandbox tzdata bundle"
fi
if grep -q 'setenv("OHOS_HOST_APP_CONTEXT", env_context, 1)' "$HOST/openharmony_host.c"; then
    pass_ "T4 start_app publishes the context before the NativeAOT dlopen"
else
    fail_ "T4 start_app does not publish OHOS_HOST_APP_CONTEXT before AOT module initializers"
fi
if grep -q 'APP_CONTEXT_BASE_DIRECTORY' "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/OpenHarmonyAppContextInitializer.cs" &&
    grep -q 'NATIVE_DLL_SEARCH_DIRECTORIES' "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/OpenHarmonyAppContextInitializer.cs" &&
    grep -q 'PLATFORM_RESOURCE_ROOTS' "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/OpenHarmonyAppContextInitializer.cs"; then
    pass_ "T4 the NativeAOT initializer installs base and search roots"
else
    fail_ "T4 the NativeAOT initializer is missing the app context data keys"
fi
for key in filesDir tempDir locale; do
    if grep -q "$key" "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/ets/entryability/EntryAbility.ets" &&
        grep -q "$key" "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/ets/entryability/EntryAbility.ui.ets" &&
        grep -q "$key" "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.3/templates/ets/pages/Index.ets"; then
        pass_ "T4 templates carry context.$key"
    else
        fail_ "T4 templates are missing context.$key"
    fi
done

printf '\nselftest-host-environment: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
