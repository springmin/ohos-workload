#!/bin/sh
# selftest-host-icu.sh - off-device tests for the host ICU preload/ICU_DATA contract (P0-3).
#
# host_icu.c is POSIX C + dlopen; no NAPI, OpenHarmony headers, SDK or device. The cases pin
# <filesDir>/icu/icudt*.dat discovery, the exported ICU_DATA, explicit invariant opt-out via
# DOTNET_OHOS_ICU=0, missing-library diagnostics without an automatic invariant fallback and
# loading libhmicuuc.z.so + libhmicui18n.z.so for RTLD_NOLOAD attachment.
set -u

SELFTEST_VERSION="1 (2026-12-17)"
HOST_ICU_FLOOR=8

log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
HOST="$W/src/OpenHarmonyHost"
ICU_C="$HOST/host_icu.c"
ICU_H="$HOST/host_icu.h"
ENV_C="$HOST/host_environment.c"
ENV_H="$HOST/host_environment.h"
TEST="$HOST/host_icu_test.c"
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

for f in "$ICU_C" "$ICU_H" "$ENV_C" "$ENV_H" "$TEST"; do
    [ -f "$f" ] || { printf 'FATAL: missing %s\n' "$f" >&2; exit 1; }
done

WORK="$(mktemp -d "$WORK_BASE/selftest-host-icu.XXXXXX")" || {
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
trap cleanup 0 1 2 3 15

pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }

log "selftest-host-icu v$SELFTEST_VERSION"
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

section "T2 build fake ICU libs and test binary"
if [ -n "$CC_BIN" ]; then
    printf 'int fake_icuuc(void) { return 1; }\n' > "$WORK/icuuc.c"
    printf 'int fake_icui18n(void) { return 1; }\n' > "$WORK/icui18n.c"
    mkdir -p "$WORK/fake-libs" "$WORK/no-libs"
    if env -u LD_LIBRARY_PATH "$CC_BIN" -O2 -fPIC -shared -Wl,-soname,libhmicuuc.z.so \
        -o "$WORK/fake-libs/libhmicuuc.z.so" "$WORK/icuuc.c" > "$WORK/fake-uc.log" 2>&1 &&
        env -u LD_LIBRARY_PATH "$CC_BIN" -O2 -fPIC -shared -Wl,-soname,libhmicui18n.z.so \
        -o "$WORK/fake-libs/libhmicui18n.z.so" "$WORK/icui18n.c" > "$WORK/fake-i18n.log" 2>&1; then
        pass_ "T2 fake ICU libraries build"
    else
        cat "$WORK/fake-uc.log" "$WORK/fake-i18n.log" >&2
        fail_ "T2 fake ICU libraries do not build"
    fi
    if env -u LD_LIBRARY_PATH "$CC_BIN" -O2 -Wall -Wextra -DOHOS_HOST_ICU_TESTING -I"$HOST" \
        "$ICU_C" "$ENV_C" "$TEST" -ldl -o "$WORK/host-icu-test" > "$WORK/test-build.log" 2>&1; then
        pass_ "T2 host_icu.c + host_environment.c + test compile cleanly"
    else
        sed 's/^/   /' "$WORK/test-build.log" >&2
        fail_ "T2 the ICU helper unit test does not compile"
    fi
else
    fail_ "T2 skipped (no compiler)"
fi

section "T3 unit cases"
if [ -n "$CC_BIN" ] && [ -x "$WORK/host-icu-test" ]; then
    if env -u LD_LIBRARY_PATH TMPDIR="$WORK" "$WORK/host-icu-test" "$WORK" "$WORK/no-libs" \
        "$WORK/fake-libs" > "$WORK/test.log" 2>&1; then
        RC=0
    else
        RC=$?
    fi
    sed 's/^/   /' "$WORK/test.log"
    SUMMARY="$(sed -n 's/^host-icu: \([0-9][0-9]*\) checks, \([0-9][0-9]*\) failure(s)$/\1 \2/p' "$WORK/test.log" | tail -1)"
    CASES="${SUMMARY%% *}"
    FAILS="${SUMMARY##* }"
    if [ "$RC" -eq 0 ] && [ -n "$SUMMARY" ] && [ "$FAILS" = "0" ]; then
        pass_ "T3 unit binary exits 0 with $CASES/$CASES checks"
    else
        fail_ "T3 unit binary failed (exit $RC, summary '$SUMMARY')"
    fi
    if [ -n "$CASES" ] && [ "$CASES" -ge "$HOST_ICU_FLOOR" ] 2>/dev/null; then
        pass_ "T3 check count $CASES >= floor $HOST_ICU_FLOOR"
    else
        fail_ "T3 check count '$CASES' is below the floor $HOST_ICU_FLOOR"
    fi
else
    fail_ "T3 skipped (no unit binary)"
fi

section "T4 device build wiring"
if grep -q 'host_icu\.c' "$HOST/CMakeLists.txt"; then
    pass_ "T4 CMakeLists.txt compiles host_icu.c"
else
    fail_ "T4 CMakeLists.txt does not compile host_icu.c"
fi
if grep -q 'host_icu\.c' "$W/scripts/build-host.sh"; then
    pass_ "T4 build-host.sh compiles host_icu.c"
else
    fail_ "T4 build-host.sh does not compile host_icu.c"
fi
if grep -q 'OhosHostPrepareIcu' "$HOST/openharmony_host.c"; then
    pass_ "T4 openharmony_host.c calls OhosHostPrepareIcu on the launch paths"
else
    fail_ "T4 openharmony_host.c does not call OhosHostPrepareIcu"
fi
if grep -q 'setenv("DOTNET_SYSTEM_GLOBALIZATION_INVARIANT", "1"' "$HOST/host_icu.c" &&
    ! grep -q 'DOTNET_SYSTEM_GLOBALIZATION_INVARIANT", "1", 1' "$HOST/openharmony_host.c"; then
    pass_ "T4 invariant mode is only set through the explicit opt-out path"
else
    fail_ "T4 invariant mode still has an automatic host fallback"
fi

printf '\nselftest-host-icu: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
