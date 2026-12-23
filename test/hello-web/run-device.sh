#!/bin/sh
# Build, sign, install and start the hello-web HAP on an OpenHarmony device,
# then curl the loopback-forwarded Kestrel endpoint. This is the device E2E
# case for the OpenHarmony ASP.NET Core runtime pack.
#
# Usage:
#   sh run-device.sh [--mode jit|aot] [--device <hdc target>] [--udid <udid>]
#                    [--port 5080] [--keep-installed] [--uninstall] [--expect-quic]
#                    [--dump]   (JIT only; createdump needs CoreCLR)
#                    [--diag-status] (AOT only; verify DiagClient reports createdump unavailable)
#                    [--auth]   (JIT only; cookie auth + DataProtection key persistence)
#
# Env: DOTNET, HDC, DEVICE, UDID, OUT, PORT, OHOS_WORKLOAD_DIR, BUNDLE,
#      SHELL_ABC (a modules.abc built for BUNDLE via scripts/build-arkts-shell.sh),
#      SIGN_MODE=device|huawei|release, SIGN_ARGS (extra sign-for-device.sh args),
#      OHOS_ENC_PWD (Studio-encrypted p12 password for SIGN_MODE=huawei),
#      MSQUIC_LIB (path to an OHOS-built libmsquic.so; enables System.Net.Quic/HTTP/3),
#      AOT_PACKS_FEED (local feed from sdk-ohos/eng/ohos-install/fetch-nativeaot-packs.sh),
#      AOT_STATIC_OPENSSL_DIR (runtime-ohos/scripts/build-ohos-aot-static-openssl.sh output;
#      links OpenSSL into the AOT app instead of dlopening libssl.so.3, which OHOS lacks),
#      DIAG_HOST (host address for the --dump listener; default 127.0.0.1),
#      H2_PORT (cleartext HTTP/2 listener; default 5081),
#      HTTPS_PORT (self-signed TLS listener; default 5443)
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
OHOS_WORKLOAD_DIR="${OHOS_WORKLOAD_DIR:-$(cd "$HERE/../.." && pwd)}"
DOTNET="${DOTNET:-dotnet}"
HDC="${HDC:-hdc}"
DEVICE="${DEVICE:-}"
UDID="${UDID:-}"
OUT="${OUT:-$HERE/out}"
PORT="${PORT:-5080}"
H2_PORT="${H2_PORT:-5081}"
HTTPS_PORT="${HTTPS_PORT:-5443}"
MODE="jit"
KEEP=0
UNINSTALL=0
EXPECT_QUIC=0
DUMP=0
DIAG_STATUS=0
AUTH=0
DIAG_HOST="${DIAG_HOST:-127.0.0.1}"
BUNDLE="${BUNDLE:-mauidemo.dotnet.springmin.com}"
SHELL_ABC="${SHELL_ABC:-}"
MSQUIC_LIB="${MSQUIC_LIB:-}"
SIGN_MODE="${SIGN_MODE:-device}"
SIGN_ARGS="${SIGN_ARGS:-}"

usage() {
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 0
}

while [ $# -gt 0 ]; do
    case "$1" in
        --mode) shift; MODE="${1:-}"; [ -n "$MODE" ] || { echo "missing --mode value" >&2; exit 2; } ;;
        --device) shift; DEVICE="${1:-}"; [ -n "$DEVICE" ] || { echo "missing --device value" >&2; exit 2; } ;;
        --udid) shift; UDID="${1:-}"; [ -n "$UDID" ] || { echo "missing --udid value" >&2; exit 2; } ;;
        --port) shift; PORT="${1:-}"; [ -n "$PORT" ] || { echo "missing --port value" >&2; exit 2; } ;;
        --keep-installed) KEEP=1 ;;
        --uninstall) UNINSTALL=1 ;;
        --expect-quic) EXPECT_QUIC=1 ;;
        --dump) DUMP=1 ;;
        --diag-status) DIAG_STATUS=1 ;;
        --auth) AUTH=1 ;;
        -h|--help) usage ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done

case "$MODE" in
    jit|aot) ;;
    *) echo "unsupported --mode '$MODE' (expected jit or aot)" >&2; exit 2 ;;
esac

hdc_cmd() {
    if [ -n "$DEVICE" ]; then
        "$HDC" -t "$DEVICE" "$@"
    else
        "$HDC" "$@"
    fi
}

mkdir -p "$OUT"
LOG="$OUT/device-$MODE.log"
: > "$LOG"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*" | tee -a "$LOG"; }
fail() { log "ERROR: $*"; exit 1; }

targets="$(hdc_cmd list targets 2>/dev/null | tr -d '\r' | grep -v '^[[:space:]]*$' || true)"
[ -n "$targets" ] || fail "no hdc device (set DEVICE or connect one)"
target_key="$(printf '%s\n' "$targets" | head -1)"
local_target=0
case "$target_key" in
    127.0.0.1:*|localhost:*|::1:*) local_target=1 ;;
esac

if [ -z "$UDID" ]; then
    UDID="$(hdc_cmd shell bm get -u 2>/dev/null | tr -d '\r' | grep -E '^[0-9A-Fa-f]{16,}$' | head -1)"
fi
[ -n "$UDID" ] || fail "could not determine device UDID; set UDID"

log "device=$DEVICE udid=$UDID mode=$MODE bundle=$BUNDLE"

publish_args="-c Release -r openharmony-arm64"
# The Rust/Roslyn compiler server does not always answer on the OpenHarmony
# host and leaves `csc` waiting indefinitely; keep compilation in-process.
publish_args="$publish_args -p:UseSharedCompilation=false"
# Keep restore offline-safe: the OHOS CI host cannot rely on nuget.org
# vulnerability endpoints, which otherwise stall the whole publish.
publish_args="$publish_args -p:NuGetAudit=false"
publish_args="$publish_args -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapSigning=false"
publish_args="$publish_args -p:OpenHarmonyBundleName=$BUNDLE -p:OpenHarmonyFeatures=network"
publish_args="$publish_args -p:HelloWebUrl=http://127.0.0.1:$PORT"
if [ -n "$SHELL_ABC" ]; then
    # A bundle name other than the pack's bundled shell needs a shell compiled for that
    # bundle: ARKTS_SHELL_BUNDLE_NAME=<bundle> scripts/build-arkts-shell.sh.
    publish_args="$publish_args -p:OpenHarmonyUIPage=pages/Index -p:OpenHarmonyArktsModulesAbc=$SHELL_ABC"
fi
if [ -n "$MSQUIC_LIB" ]; then
    publish_args="$publish_args -p:MsQuicLibrary=$MSQUIC_LIB"
fi
if [ "$MODE" = "aot" ]; then
    # NativeAOT HAP recipe from make-mode-kit.sh. Requires the ILCompiler and
    # NativeAOT runtime packs: see sdk-ohos/eng/ohos-install/fetch-nativeaot-packs.sh.
    publish_args="$publish_args -p:PublishAot=true -p:PublishAotUsingRuntimePack=true"
    publish_args="$publish_args -p:NativeLib=Shared -p:CopyOutputSymbolsToPublishDirectory=false"
    publish_args="$publish_args -p:OpenHarmonyRuntimeMode=aot"
    if [ -n "${AOT_PACKS_FEED:-}" ]; then
        publish_args="$publish_args -p:RestoreAdditionalProjectSources=$AOT_PACKS_FEED"
    fi
    if [ -n "${AOT_STATIC_OPENSSL_DIR:-}" ]; then
        publish_args="$publish_args -p:OpenHarmonyStaticOpenSsl=true"
        publish_args="$publish_args -p:OpenHarmonyStaticOpenSslDir=$AOT_STATIC_OPENSSL_DIR"
    fi
    if [ "$DIAG_STATUS" = "1" ]; then
        # The AOT negative control isolates createdump/DAC absence from ICU setup; the
        # long-lived 11.0.101-r8 runner workload predates the host ICU preloader, so keep
        # this diagnostic HAP invariant (full-globalization device rounds run separately).
        publish_args="$publish_args -p:InvariantGlobalization=true"
    fi
else
    publish_args="$publish_args -p:OpenHarmonyRuntimeMode=jit"
fi

log "publishing $MODE HAP"
publish_log="$OUT/publish-$MODE.log"
# Do not pipe publish through tee without checking its status: a C#/ILC error would
# otherwise be masked by tee and the script would install a stale HAP.
# shellcheck disable=SC2086
if ! "$DOTNET" publish "$HERE/hello-web.csproj" $publish_args -v:m >"$publish_log" 2>&1; then
    cat "$publish_log" | tee -a "$LOG"
    fail "publish failed (AOT needs the OHOS NativeAOT packs; see $publish_log)"
fi
cat "$publish_log" | tee -a "$LOG"

UNSIGNED="$(find "$HERE/bin" -name '*-unsigned.hap' -print 2>/dev/null | head -1)"
[ -n "$UNSIGNED" ] || fail "publish produced no unsigned HAP"
SIGNED="$OUT/hello-web-$MODE.hap"
log "signing $UNSIGNED"
case "$SIGN_MODE" in
    device) sign_args="$UDID --bundle $BUNDLE" ;;
    huawei) sign_args="--huawei $SIGN_ARGS" ;;
    release) sign_args="--release $SIGN_ARGS" ;;
    external) sign_args="--external $SIGN_ARGS" ;;
    *) fail "unsupported SIGN_MODE '$SIGN_MODE' (device|huawei|release|external)" ;;
esac
sign_log="$OUT/sign-$MODE.log"
# shellcheck disable=SC2086
if ! ( cd "$OHOS_WORKLOAD_DIR" 2>/dev/null || cd "$HERE/../.." ; \
       sh scripts/sign-for-device.sh $sign_args --unsigned "$UNSIGNED" --out "$SIGNED" ) \
       >"$sign_log" 2>&1; then
    cat "$sign_log" | tee -a "$LOG"
    fail "signing failed (see $sign_log)"
fi
cat "$sign_log" | tee -a "$LOG"

log "installing $SIGNED"
hdc_cmd shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
# Start from a clean install so the test never runs a previous build and a stale payload
# cannot mask a packaging regression.
hdc_cmd uninstall "$BUNDLE" >/dev/null 2>&1 || true
sleep 2
if [ "$UNINSTALL" = 1 ]; then
    hdc_cmd shell bm clean -n "$BUNDLE" -d >/dev/null 2>&1 || true
    hdc_cmd shell bm clean -n "$BUNDLE" -c >/dev/null 2>&1 || true
    hdc_cmd uninstall "$BUNDLE" >/dev/null 2>&1 || true
fi
install_out="$(hdc_cmd install -r "$SIGNED" 2>&1 | tee -a "$LOG")"
printf '%s' "$install_out" | grep -qiE 'error:|failed to install' && \
    fail "install rejected the HAP. If the message is 'fail to verify pkcs7 file', this device does not trust the SDK test certificate/profile: set SIGN_MODE=huawei or SIGN_MODE=release (and SIGN_ARGS) with material registered for UDID $UDID, or use --uninstall only if the existing app has a different signature."
hdc_cmd shell bm dump -n "$BUNDLE" 2>/dev/null | tee -a "$LOG" | grep -q "$BUNDLE" || \
    fail "install did not register $BUNDLE (hdc install exited without a usable app)"

if [ "$local_target" = 1 ]; then
    log "local hdc target: skipping hdc fport (the app listens on host loopback)"
else
    hdc_cmd fport rm "tcp:$PORT" "tcp:$PORT" >/dev/null 2>&1 || true
    hdc_cmd fport rm "tcp:$H2_PORT" "tcp:$H2_PORT" >/dev/null 2>&1 || true
    hdc_cmd fport rm "tcp:$HTTPS_PORT" "tcp:$HTTPS_PORT" >/dev/null 2>&1 || true
    hdc_cmd fport "tcp:$PORT" "tcp:$PORT" 2>&1 | tee -a "$LOG" || fail "hdc fport failed"
    hdc_cmd fport "tcp:$H2_PORT" "tcp:$H2_PORT" 2>&1 | tee -a "$LOG" || fail "h2c hdc fport failed"
    hdc_cmd fport "tcp:$HTTPS_PORT" "tcp:$HTTPS_PORT" 2>&1 | tee -a "$LOG" || fail "HTTPS hdc fport failed"
fi

DIAG_PID=""
cleanup() {
    status=$?
    if [ -n "$DIAG_PID" ]; then
        kill "$DIAG_PID" >/dev/null 2>&1 || true
    fi
    hdc_cmd shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
    hdc_cmd fport rm "tcp:$PORT" "tcp:$PORT" >/dev/null 2>&1 || true
    hdc_cmd fport rm "tcp:$H2_PORT" "tcp:$H2_PORT" >/dev/null 2>&1 || true
    hdc_cmd fport rm "tcp:$HTTPS_PORT" "tcp:$HTTPS_PORT" >/dev/null 2>&1 || true
    if [ "$UNINSTALL" = 1 ] && [ "$KEEP" = 0 ]; then
        hdc_cmd uninstall "$BUNDLE" >/dev/null 2>&1 || true
    fi
    exit "$status"
}
trap cleanup EXIT INT TERM

if [ "$DUMP" = 1 ] && [ "$DIAG_STATUS" = 1 ]; then
    fail "--dump and --diag-status are mutually exclusive"
fi
if [ "$DUMP" = 1 ]; then
    [ "$MODE" = jit ] || fail "--dump requires --mode jit: createdump is a CoreCLR tool and the AOT HAP has no DAC"
    command -v python3 >/dev/null 2>&1 || fail "--dump needs python3 on the host"
fi
if [ "$DIAG_STATUS" = 1 ]; then
    [ "$MODE" = aot ] || fail "--diag-status requires --mode aot (JIT has createdump and reports a dump)"
fi
if [ "$DUMP" = 1 ] || [ "$DIAG_STATUS" = 1 ]; then
    command -v python3 >/dev/null 2>&1 || fail "--dump/--diag-status needs python3 on the host"
    rm -f "$OUT/hello-web.dmp" "$OUT/diag.log"
    # DiagClient connects at startup, so the listener must be up before aa start.
    expect_missing=""
    if [ "$DIAG_STATUS" = 1 ]; then
        expect_missing="--expect-missing"
    fi
    # shellcheck disable=SC2086
    python3 "$HERE/diag-listen.py" --host "$DIAG_HOST" --out "$OUT/hello-web.dmp" --no-start $expect_missing \
        >"$OUT/diag.log" 2>&1 &
    DIAG_PID=$!
    sleep 1
fi

log "starting $BUNDLE"
start_out="$(hdc_cmd shell aa start -a EntryAbility -b "$BUNDLE" 2>&1 || true)"
printf '%s\n' "$start_out" | tee -a "$LOG"
case "$start_out" in
    *10106102*)
        fail "device screen is locked (aa start 10106102); unlock the device and retry" ;;
esac
printf '%s' "$start_out" | grep -q "start ability successfully" || fail "aa start failed"

health="http://127.0.0.1:$PORT/health"
i=0
while [ "$i" -lt 60 ]; do
    if body="$(curl -fsS -m 2 "$health" 2>/dev/null)"; then
        if [ "$body" = "ok" ]; then
            log "health OK after ${i}s"
            break
        fi
    fi
    i=$((i + 1))
    sleep 1
done
[ "$i" -lt 60 ] || {
    log "device hilog tail:"
    hdc_cmd shell hilog -x 2>/dev/null | tail -40 | tee -a "$LOG" || true
    fail "hello-web did not answer $health"
}

root="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/")"
[ "$root" = "Hello Web!" ] || fail "unexpected / body: $root"
log "GET / -> $root"

if curl --version 2>/dev/null | grep -qi "http2"; then
    h2_body="$(curl -fsS -m 5 --http2-prior-knowledge "http://127.0.0.1:$H2_PORT/health")"
    [ "$h2_body" = "ok" ] || fail "unexpected h2c /health body: $h2_body"
    h2_version="$(curl -sS -o /dev/null -w '%{http_version}' -m 5 \
        --http2-prior-knowledge "http://127.0.0.1:$H2_PORT/health")"
    [ "$h2_version" = "2" ] || fail "h2c response used HTTP/$h2_version, expected 2"
    log "GET http://127.0.0.1:$H2_PORT/health -> ok (h2c, http_version=$h2_version)"

    https_body="$(curl -k -fsS -m 5 --http2 "https://127.0.0.1:$HTTPS_PORT/health")"
    [ "$https_body" = "ok" ] || fail "unexpected HTTPS /health body: $https_body"
    https_version="$(curl -k -sS -o /dev/null -w '%{http_version}' -m 5 \
        --http2 "https://127.0.0.1:$HTTPS_PORT/health")"
    [ "$https_version" = "2" ] || fail "HTTPS response used HTTP/$https_version, expected 2"
    log "GET https://127.0.0.1:$HTTPS_PORT/health -> ok (TLS + HTTP/2)"

    if [ "$EXPECT_QUIC" = 1 ] && [ "$local_target" = 1 ] \
        && curl --version 2>/dev/null | grep -qi "HTTP3"; then
        h3_body="$(curl -k -fsS -m 10 --http3-only "https://127.0.0.1:$HTTPS_PORT/health")"
        [ "$h3_body" = "ok" ] || fail "unexpected HTTP/3 /health body: $h3_body"
        h3_version="$(curl -k -sS -o /dev/null -w '%{http_version}' -m 10 \
            --http3-only "https://127.0.0.1:$HTTPS_PORT/health")"
        [ "$h3_version" = "3" ] || fail "HTTP/3 response used HTTP/$h3_version, expected 3"
        log "GET https://127.0.0.1:$HTTPS_PORT/health -> ok (HTTP/3, http_version=$h3_version)"
    else
        log "note: HTTP/3 probe needs --expect-quic, a local target and curl with HTTP3; skipping"
    fi
else
    log "note: curl has no HTTP/2 support; skipping the h2c probe"
fi

# The WebSocket handshake hashes Sec-WebSocket-Key with SHA-1. Check the same crypto
# stack directly so a regression is reported even when node is unavailable.
sha1="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/sha1")"
[ "$sha1" = "572982BBC4F29EE92AE2D65A9EDC2453D2C9170C" ] || fail "unexpected /sha1 body: $sha1"
log "GET /sha1 -> $sha1"
# Process.Start exercises the native fork/exec path (the OpenHarmony
# RestrictHandleInheritance fallback); it must return the child's stdout and 0.
exec_out="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/exec")"
[ "$exec_out" = "exec-ok||0" ] || fail "Process.Start /exec failed: $exec_out"
log "GET /exec -> $exec_out (Process.Start / pal_process)"

if [ "$MODE" = jit ]; then
    mvc="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/api/ping")"
    [ "$mvc" = "pong" ] || fail "unexpected /api/ping body: $mvc"
    log "GET /api/ping -> $mvc (MVC)"

    razor="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/razor")"
    printf '%s' "$razor" | grep -q "Razor on OpenHarmony" \
        || fail "unexpected /razor body: $razor"
    log "GET /razor -> Razor view OK"

    blazor="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/blazor/render")"
    printf '%s' "$blazor" | grep -q "Hello, OpenHarmony from Blazor Server" \
        || fail "unexpected /blazor/render body: $blazor"
    log "GET /blazor/render -> Blazor component render OK"

    signalr_negotiate="$(curl -fsS -m 5 -X POST \
        "http://127.0.0.1:$PORT/hub/negotiate?negotiateVersion=1")"
    printf '%s' "$signalr_negotiate" | grep -q '"connectionToken"' \
        || fail "SignalR negotiate did not return a connectionToken: $signalr_negotiate"
    if command -v node >/dev/null 2>&1; then
        node "$HERE/signalr-probe.mjs" "http://127.0.0.1:$PORT" >>"$LOG" 2>&1 \
            || fail "SignalR /hub WebSocket invocation failed (see $LOG)"
        log "SignalR /hub WebSocket invocation OK"
    else
        log "note: node is not available; skipping the SignalR WebSocket invocation"
    fi

    blazor_negotiate="$(curl -fsS -m 5 -X POST \
        "http://127.0.0.1:$PORT/blazor/negotiate?negotiateVersion=1")"
    printf '%s' "$blazor_negotiate" | grep -q '"connectionToken"' \
        || fail "Blazor Server negotiate did not return a connectionToken: $blazor_negotiate"
    log "Blazor Server /blazor negotiate OK"
fi

diag="$(curl -fsS -m 5 "http://127.0.0.1:$PORT/diagnostics")"
log "GET /diagnostics -> $diag"
printf '%s' "$diag" | grep -q '"rid":"openharmony-arm64"' \
    || fail "diagnostics did not report openharmony-arm64"
if [ "$EXPECT_QUIC" = 1 ]; then
    printf '%s' "$diag" | grep -q '"quic":true' || fail "QUIC expected true"
else
    printf '%s' "$diag" | grep -q '"quic":false' || log "note: QUIC is supported on this device"
fi
printf '%s' "$diag" | grep -q '"invariant":true' \
    || log "note: app is not running in invariant globalization mode (ICU present)"

if command -v node >/dev/null 2>&1 && node -e "process.exit(typeof WebSocket === 'function' ? 0 : 1)" 2>/dev/null; then
    if node "$HERE/ws-probe.mjs" "ws://127.0.0.1:$PORT/ws" >>"$LOG" 2>&1; then
        log "WebSocket /ws echo OK"
    else
        fail "WebSocket /ws echo failed (see $LOG)"
    fi
else
    log "note: node with a global WebSocket is not available; skipping the /ws probe"
fi

if [ "$DUMP" = 1 ]; then
    if ! wait "$DIAG_PID"; then
        cat "$OUT/diag.log" | tee -a "$LOG"
        fail "createdump did not produce a dump (see $OUT/diag.log)"
    fi
    DIAG_PID=""
    cat "$OUT/diag.log" | tee -a "$LOG"
    [ -s "$OUT/hello-web.dmp" ] || fail "createdump produced an empty dump file"
    log "createdump dump: $(wc -c <"$OUT/hello-web.dmp") bytes at $OUT/hello-web.dmp"
fi

if [ "$DIAG_STATUS" = 1 ]; then
    if ! wait "$DIAG_PID"; then
        cat "$OUT/diag.log" | tee -a "$LOG"
        fail "AOT createdump negative control failed (see $OUT/diag.log)"
    fi
    DIAG_PID=""
    cat "$OUT/diag.log" | tee -a "$LOG"
    grep -q 'RESULT: createdump unavailable as expected' "$OUT/diag.log" \
        || fail "AOT DiagClient did not report createdump missing"
    log "AOT negative control: createdump unavailable without crash"
fi

if [ "$AUTH" = 1 ]; then
    [ "$MODE" = jit ] || fail "--auth requires --mode jit (the AOT variant trims the auth stack)"
    base="http://127.0.0.1:$PORT"
    secure_status="$(curl -sS -o /dev/null -w '%{http_code}' -m 5 "$base/secure")"
    [ "$secure_status" = 401 ] || fail "/secure without a cookie returned $secure_status (expected 401)"

    login="$(curl -fsS -m 5 -c "$OUT/cookies.txt" "$base/login")"
    [ "$login" = "login-ok" ] || fail "unexpected /login body: $login"
    secure="$(curl -fsS -m 5 -b "$OUT/cookies.txt" "$base/secure")"
    [ "$secure" = "secure-ok" ] || fail "cookie auth failed: $secure"

    token="$(curl -fsS -m 5 --get --data-urlencode 'value=hello-dp' "$base/dp/protect")"
    [ -n "$token" ] || fail "/dp/protect returned an empty token"
    printf '%s' "$token" >"$OUT/dp-token.txt"
    roundtrip="$(curl -fsS -m 5 --get --data-urlencode "token=$token" "$base/dp/unprotect")"
    [ "$roundtrip" = "hello-dp" ] || fail "DataProtection round-trip returned: $roundtrip"
    log "cookie auth + DataProtection round-trip OK"

    log "restarting $BUNDLE to verify key persistence"
    hdc_cmd shell aa force-stop "$BUNDLE" >/dev/null 2>&1 || true
    sleep 2
    hdc_cmd shell aa start -a EntryAbility -b "$BUNDLE" 2>&1 | tee -a "$LOG" || fail "restart failed"
    i=0
    while [ "$i" -lt 60 ]; do
        if body="$(curl -fsS -m 2 "$base/health" 2>/dev/null)" && [ "$body" = "ok" ]; then
            break
        fi
        i=$((i + 1))
        sleep 1
    done
    [ "$i" -lt 60 ] || fail "restarted app did not answer /health"

    after="$(curl -fsS -m 5 --get --data-urlencode "token=$token" "$base/dp/unprotect")"
    [ "$after" = "hello-dp" ] || fail "DataProtection key did not survive restart: $after"
    secure_after="$(curl -fsS -m 5 -b "$OUT/cookies.txt" "$base/secure")"
    [ "$secure_after" = "secure-ok" ] || fail "cookie auth did not survive restart: $secure_after"
    log "cookie auth + DataProtection keys survived restart OK"
fi

log "hello-web $MODE device round PASS"
