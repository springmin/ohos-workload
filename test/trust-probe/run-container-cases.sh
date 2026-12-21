#!/bin/sh
# Runs the CA/trust environment matrix inside a DockerHarmony container.
# Paths: /work self-contained runtime, /muxroot muxer, /icu band ICU, /probe
# mounted test-probe assets (work/trustprobe.dll+runtimeconfig,
# certs/custom-root.pem, systemdir hashed system-root.pem). Mirrors the host
# trust policy:
#   app  -> SSL_CERT_FILE=<bundle>/trust-ca.pem, SSL_CERT_DIR="" (system off)
#   both -> SSL_CERT_FILE=<bundle>/trust-ca.pem, SSL_CERT_DIR=<system dir>
set -u
APP=/tmp/trustprobe-app
rm -rf "$APP"
mkdir -p "$APP"
cp -a /work/. "$APP"/
cp /probe/work/trustprobe.dll /probe/work/trustprobe.runtimeconfig.json "$APP"/
export DOTNET_ROOT="$APP"
export LD_LIBRARY_PATH="$APP"
export ICU_DATA=/icu
export TRUSTPROBE_SKIP_PUBLIC=1
export TRUSTPROBE_CHAIN_ONLY=1
mkdir -p /lib64 2>/dev/null || true
cp /icu/libhmi*.z.so /lib64/ 2>/dev/null || true

require_line() {
    name="$1"; pattern="$2"; output="$3"
    if ! printf '%s\n' "$output" | grep -Fq "$pattern"; then
        echo "FAIL $name: missing [$pattern]"
        printf '%s\n' "$output"
        exit 1
    fi
}

run_mode() {
    name="$1"; shift
    output="$(env "$@" /muxroot/dotnet "$APP/trustprobe.dll" 2>&1)"
    rc=$?
    printf '%s\n' "$output" | sed "s/^/[$name] /"
    case "$output" in
        *"TRUSTPROBE fatal"*) echo "FAIL $name: probe fatal (rc=$rc)"; exit 1 ;;
    esac
    require_line "$name" "TRUSTPROBE done" "$output"
    RUN_OUTPUT="$output"
}

run_mode app \
    SSL_CERT_FILE=/probe/certs/custom-root.pem \
    SSL_CERT_DIR=
require_line app "TRUSTPROBE env cert_file=/probe/certs/custom-root.pem cert_dir=<empty>" "$RUN_OUTPUT"
require_line app "TRUSTPROBE chain custom ok=True status=[]" "$RUN_OUTPUT"
require_line app "TRUSTPROBE chain system ok=False " "$RUN_OUTPUT"
require_line app "TRUSTPROBE chain self ok=False " "$RUN_OUTPUT"
require_line app "TRUSTPROBE chain expired ok=False " "$RUN_OUTPUT"
echo "TRUST-CASE app passed"

run_mode both \
    SSL_CERT_FILE=/probe/certs/custom-root.pem \
    SSL_CERT_DIR=/probe/systemdir
require_line both "TRUSTPROBE env cert_file=/probe/certs/custom-root.pem cert_dir=/probe/systemdir" "$RUN_OUTPUT"
require_line both "TRUSTPROBE chain custom ok=True status=[]" "$RUN_OUTPUT"
require_line both "TRUSTPROBE chain system ok=True status=[]" "$RUN_OUTPUT"
require_line both "TRUSTPROBE chain self ok=False " "$RUN_OUTPUT"
require_line both "TRUSTPROBE chain expired ok=False " "$RUN_OUTPUT"
echo "TRUST-CASE both passed"
