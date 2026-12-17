#!/bin/sh
# Local NativeAOT smoke for a running OpenHarmony host (no device, no hdc): both host AOT
# routes (docs/aot-single-entry.md) are exercised in-process with the hand-written stand-in
# application library, exactly like the device instructions in fake-aot-app.c, but using the
# local host's own libopenharmonyhost.so.
#
#   clang --target=aarch64-linux-ohos  ->  libFakeApp.so + test_host
#   binary-sign-tool -selfSign 1       ->  both binaries (see "codesign" below)
#   LD_LIBRARY_PATH=<pack host dir>    ->  ./test_host <dir> FakeApp.dll alpha beta
#   asserts: stdout "managed exit code = 7", payload-received.txt ==
#            "<dir>/FakeApp.dll\nalpha\nbeta"
#   LD_LIBRARY_PATH=<pack host dir>    ->  ./test_host --bridge <dir> FakeApp.dll <context-json>
#   asserts (R2-SHELL-EXT): the same payload file == "<dir>/FakeApp.dll" (no args on the
#            bridged command line) and the same exit code, through start_app's aot=1 route
#   LD_LIBRARY_PATH=<pack host dir>    ->  ./test_host --bridge <dir> NoEntry.dll <context-json>
#   asserts: the no-export library logs start_app: aot=0, keeps the hostfxr route and fails
#            cleanly there (negative control for the AOT probe), never aot=1 or a crash
#   runtime-mode rounds (MS-MODE; marker <dir>/runtime-mode.txt, override <dir>/interp.txt):
#     default (no marker)      -> logs runtime-mode=jit source=default, DOTNET_InterpMode unset
#     aot + libFakeApp.so      -> existing AOT route, logs source=manifest
#     aot without the library  -> explicit "falling back to the JIT route" line for MissingApp.dll
#     interp marker            -> logs interp=3 source=manifest, sets DOTNET_InterpMode=3
#                                 and DOTNET_ReadyToRun=0 (the CG2-R2R R2R opt-out)
#     interp.txt over the mark -> file wins: interp=<v> source=file, the value is honoured
#     invalid marker           -> one warning, keeps jit
#   The host's own effective DOTNET_InterpMode is read back by test_host's "[test_host] env"
#   line, so the setenv contract is asserted without starting a runtime.
#
# codesign: an OpenHarmony kernel refuses an unsigned ELF twice - execve returns EACCES
# ("Permission denied" from the shell) and dlopen of a library without a .codesign section
# fails the same way. The SDK's binary-sign-tool with -selfSign 1 is what makes the two
# local test binaries loadable; the real published .so already carries a codesign section
# (OpenHarmonyCodesign runs inside the NativeAOT publish).
#
# Env:
#   OPENHARMONY_SDK_ROOT / OHOS_SDK_ROOT   SDK root with bin/binary-sign-tool + native/
#                                          (default: the local homebrew Cellar layout)
#   CC                                     clang with an aarch64-linux-ohos default target
#                                          (default: clang from PATH)
#   HOSTLIB_DIR                            dir with libopenharmonyhost.so
#                                          (default: the local workload pack's hosts/arm64-v8a)
#   OUT                                    work directory (default: a fresh mktemp -d)
#   KEEP=1                                 keep the work directory on success
set -u

W="$(cd "$(dirname "$0")/../.." && pwd)"
CC="${CC:-clang}"
OUT="${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/aot-smoke.XXXXXX")}" || exit 1

if [ -z "${OPENHARMONY_SDK_ROOT:-}" ] && [ -z "${OHOS_SDK_ROOT:-}" ]; then
    for _dir in "$HOME"/.harmonybrew/Cellar/ohos-sdk/*/; do
        [ -x "${_dir}bin/binary-sign-tool" ] && OPENHARMONY_SDK_ROOT="${_dir%/}" && break
    done
fi
SDK="${OPENHARMONY_SDK_ROOT:-${OHOS_SDK_ROOT:-}}"
SIGN="$SDK/bin/binary-sign-tool"
[ -x "$SIGN" ] || {
    echo "SKIP: binary-sign-tool not found; set OPENHARMONY_SDK_ROOT to the SDK root (tried '$SDK')" >&2
    exit 0
}
[ -n "${HOSTLIB_DIR:-}" ] || HOSTLIB_DIR="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/hosts/arm64-v8a"
[ -f "$HOSTLIB_DIR/libopenharmonyhost.so" ] || {
    echo "SKIP: libopenharmonyhost.so not found in '$HOSTLIB_DIR' (build it with scripts/build-host.sh)" >&2
    exit 0
}

echo "== build the fake AOT app + the host driver for aarch64-linux-ohos =="
"$CC" -x c --target=aarch64-linux-ohos -fPIC -shared -O1 \
    -o "$OUT/libFakeApp.so.unsigned" "$W/test/aot-smoke/fake-aot-app.c" || exit 1
"$CC" --target=aarch64-linux-ohos -I "$W/src/OpenHarmonyHost" \
    -o "$OUT/test_host.unsigned" "$W/src/OpenHarmonyHost/test_host.c" -ldl || exit 1

echo "== self-sign both (the kernel refuses unsigned ELFs) =="
"$SIGN" sign -inFile "$OUT/libFakeApp.so.unsigned" -outFile "$OUT/libFakeApp.so" -selfSign 1 >/dev/null || exit 1
"$SIGN" sign -inFile "$OUT/test_host.unsigned" -outFile "$OUT/test_host" -selfSign 1 >/dev/null || exit 1
chmod +x "$OUT/test_host"

echo "== run the host's one-shot AOT route =="
cd "$OUT" || exit 1
export LD_LIBRARY_PATH="$HOSTLIB_DIR:$SDK/native/sysroot/usr/lib/aarch64-linux-ohos${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
smoke_context="$(printf '{"appDir":"%s","filesDir":"%s","cacheDir":"%s","tempDir":"%s","locale":"en-US"}' "$OUT" "$OUT" "$OUT" "$OUT")"
rm -f payload-received.txt
OHOS_HOST_APP_CONTEXT="$smoke_context" timeout 60 ./test_host "$OUT" FakeApp.dll alpha beta
rc=$?

expected="$(printf '%s/FakeApp.dll\nalpha\nbeta' "$OUT")"
actual="$(cat payload-received.txt 2>/dev/null)"
if [ "$rc" != "7" ] || [ "$actual" != "$expected" ]; then
    echo "[FAIL] one-shot rc=$rc (expected 7); payload-received.txt:" >&2
    printf '%s\n' "$actual" >&2
    exit 1
fi
echo "[PASS] NativeAOT single-entry route: payload and exit code match (libFakeApp.so)"

echo "== run the host's bridged AOT route (start_app) =="
rm -f payload-received.txt
timeout 60 ./test_host --bridge "$OUT" FakeApp.dll "$smoke_context"
rc=$?

expected="$(printf '%s/FakeApp.dll' "$OUT")"
actual="$(cat payload-received.txt 2>/dev/null)"
if [ "$rc" != "7" ] || [ "$actual" != "$expected" ]; then
    echo "[FAIL] bridged rc=$rc (expected 7); payload-received.txt:" >&2
    printf '%s\n' "$actual" >&2
    exit 1
fi
echo "[PASS] NativeAOT bridged route (start_app): payload and exit code match (aot=1)"

echo "== runtime-mode switch: default jit (no marker) =="
rm -f runtime-mode.txt interp.txt
timeout 60 ./test_host "$OUT" FakeApp.dll alpha beta > mode-jit.out 2>&1
rc=$?
if [ "$rc" = "7" ] && grep -q 'runtime-mode=jit source=default' mode-jit.out &&
   grep -q 'interp=0 source=default' mode-jit.out &&
   grep -q 'env DOTNET_InterpMode=(unset)' mode-jit.out; then
    echo "[PASS] no marker keeps jit and leaves DOTNET_InterpMode unset"
else
    echo "[FAIL] default runtime-mode round rc=$rc; output:" >&2
    sed 's/^/  /' mode-jit.out >&2
    exit 1
fi

echo "== runtime-mode switch: marker aot with the library present =="
printf 'aot\n' > runtime-mode.txt
rm -f payload-received.txt
timeout 60 ./test_host "$OUT" FakeApp.dll > mode-aot.out 2>&1
rc=$?
expected="$(printf '%s/FakeApp.dll' "$OUT")"
actual="$(cat payload-received.txt 2>/dev/null)"
if [ "$rc" = "7" ] && [ "$actual" = "$expected" ] &&
   grep -q 'runtime-mode=aot source=manifest' mode-aot.out &&
   grep -q 'env DOTNET_InterpMode=(unset)' mode-aot.out; then
    echo "[PASS] the aot marker keeps the existing AOT route (payload + exit code) and logs source=manifest"
else
    echo "[FAIL] aot-marker round rc=$rc payload='$actual'; output:" >&2
    sed 's/^/  /' mode-aot.out >&2
    exit 1
fi

echo "== runtime-mode switch: marker aot without the library -> explicit fallback =="
timeout 60 ./test_host "$OUT" MissingApp.dll > mode-aot-missing.out 2>&1
rc=$?
if [ "$rc" != "0" ] && grep -q 'runtime-mode=aot but .*libMissingApp.so did not load; falling back to the JIT route' mode-aot-missing.out; then
    echo "[PASS] a missing AOT library logs the explicit fallback and keeps the hostfxr route"
else
    echo "[FAIL] aot missing-library round rc=$rc; output:" >&2
    sed 's/^/  /' mode-aot-missing.out >&2
    exit 1
fi

echo "== runtime-mode switch: marker interp selects DOTNET_InterpMode=3 =="
printf 'interp\n' > runtime-mode.txt
timeout 60 ./test_host "$OUT" FakeApp.dll > mode-interp.out 2>&1
rc=$?
if [ "$rc" = "7" ] && grep -q 'runtime-mode=interp source=manifest' mode-interp.out &&
   grep -q 'interp=3 source=manifest' mode-interp.out &&
   grep -q 'env DOTNET_InterpMode=3' mode-interp.out &&
   grep -q 'env DOTNET_ReadyToRun=0' mode-interp.out; then
    echo "[PASS] the interp marker sets DOTNET_InterpMode=3 (source=manifest) and R2R off"
else
    echo "[FAIL] interp-marker round rc=$rc; output:" >&2
    sed 's/^/  /' mode-interp.out >&2
    exit 1
fi

echo "== runtime-mode switch: interp.txt overrides the marker (file is priority) =="
printf '1' > interp.txt
timeout 60 ./test_host "$OUT" FakeApp.dll > mode-interp-file.out 2>&1
rc=$?
if [ "$rc" = "7" ] && grep -q 'runtime-mode=interp source=file' mode-interp-file.out &&
   grep -q 'interp=1 source=file' mode-interp-file.out &&
   grep -q 'env DOTNET_InterpMode=1' mode-interp-file.out &&
   grep -q 'env DOTNET_ReadyToRun=(unset)' mode-interp-file.out; then
    echo "[PASS] interp.txt wins over the marker (source=file, value honoured; mixed mode keeps R2R)"
else
    echo "[FAIL] interp.txt override round rc=$rc; output:" >&2
    sed 's/^/  /' mode-interp-file.out >&2
    exit 1
fi
rm -f interp.txt

echo "== runtime-mode switch: invalid marker warns and keeps jit =="
printf 'bogus\n' > runtime-mode.txt
timeout 60 ./test_host "$OUT" FakeApp.dll > mode-invalid.out 2>&1
rc=$?
if [ "$rc" = "7" ] && grep -q 'runtime-mode.txt carries an unknown value; keeping jit' mode-invalid.out &&
   grep -q 'runtime-mode=jit source=default' mode-invalid.out; then
    echo "[PASS] an invalid marker logs one warning and keeps the jit default"
else
    echo "[FAIL] invalid-marker round rc=$rc; output:" >&2
    sed 's/^/  /' mode-invalid.out >&2
    exit 1
fi
rm -f runtime-mode.txt

echo "== run the bridged fallback (no openharmony_app_main -> hostfxr, aot=0) =="
# Negative control: a library that loads but has no entry export must not take the AOT route.
# There is no hostfxr in this directory either, so start_app is expected to fail cleanly after
# logging aot=0 and attempting the hostfxr route; a crash or aot=1 fails this check.
"$CC" -x c --target=aarch64-linux-ohos -fPIC -shared -O1 \
    -o "$OUT/libNoEntry.so.unsigned" "$W/test/aot-smoke/no-entry-app.c" || exit 1
"$SIGN" sign -inFile "$OUT/libNoEntry.so.unsigned" -outFile "$OUT/libNoEntry.so" -selfSign 1 >/dev/null || exit 1
rm -f fallback.out
timeout 60 ./test_host --bridge "$OUT" NoEntry.dll "$smoke_context" > fallback.out 2>&1
rc=$?
if [ "$rc" != "0" ] && grep -q "start_app: aot=0" fallback.out; then
    echo "[PASS] non-AOT library keeps the hostfxr route (aot=0, clean failure without hostfxr)"
    [ "${KEEP:-0}" = "1" ] || rm -rf "$OUT"
    exit 0
fi
echo "[FAIL] fallback rc=$rc (expected non-zero) or the aot=0 line is missing; output:" >&2
sed 's/^/  /' fallback.out >&2
exit 1
