#!/bin/sh
# selftest-public-net-probe.sh - offline contract checks for the separate
# public-network capability probe (test/public-net-probe).
set -u
W="$(cd "$(dirname "$0")/.." && pwd)"
P="$W/test/public-net-probe"
CHECKS=0
FAILED=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
check_contains() { if grep -Fq "$2" "$1"; then pass_ "$3"; else fail_ "$3"; fi; }
check_not_contains() { if grep -Fq "$2" "$1"; then fail_ "$3"; else pass_ "$3"; fi; }

for rel in public-net-probe.csproj Program.cs run-device.sh README.md; do
    if [ -f "$P/$rel" ]; then pass_ "public-net probe file present: $rel"; else fail_ "missing public-net probe file: $rel"; fi
done
C="$P/public-net-probe.csproj"
check_contains "$C" "net12.0-openharmony26.0" "probe defaults to arm64 API 26 TFM"
check_contains "$C" "OpenHarmonyHapPackage>true" "probe packages a HAP"
check_contains "$C" "OpenHarmonyFeatures>network" "probe declares network feature"
check_contains "$C" "MsQuicLibrary" "probe stages an explicit libmsquic.so"
check_contains "$P/Program.cs" "QuicListener.IsSupported" "probe checks QUIC support"
check_contains "$P/Program.cs" "HttpVersion.Version30" "probe requests HTTP/3"
check_contains "$P/Program.cs" "X509RevocationMode.Online" "probe records online revocation diagnostic"
check_contains "$P/Program.cs" "UserAgent.ParseAdd" "GitHub API request sets User-Agent"
check_contains "$P/Program.cs" "UseProxy = false" "probe disables proxies"
check_contains "$P/Program.cs" "tls-retry" "probe retries transient TLS failures"
check_contains "$P/Program.cs" "TlsRejectedProbe" "probe validates expected TLS rejections"
for endpoint in expired self-signed wrong.host untrusted-root; do
    check_contains "$P/Program.cs" "$endpoint.badssl.com" "probe allowlists badssl endpoint: $endpoint"
done
check_contains "$P/README.md" "badssl.com" "README records the explicit badssl.com allowlist"
check_contains "$P/Program.cs" "PUBLICNET_RESULT " "probe emits stable result line"
check_not_contains "$P/Program.cs" "HttpMethod.Post" "public-network probe is read-only (no POST)"
check_not_contains "$P/Program.cs" "HttpMethod.Put" "public-network probe is read-only (no PUT)"
check_not_contains "$P/Program.cs" "HttpMethod.Delete" "public-network probe is read-only (no DELETE)"
R="$P/run-device.sh"
check_contains "$R" "libs/arm64-v8a/libmsquic.so" "device script verifies bundled arm64 libmsquic"
check_contains "$R" "PUBLICNET_RESULT" "device script validates the result line"
check_contains "$R" "scripts/sign-for-device.sh --huawei" "device script uses Huawei profile signing"
check_contains "$R" "OpenHarmonyArktsModulesAbc" "device script accepts per-bundle shell abc"
check_contains "$R" 'uninstall "$BUNDLE"' "device script uninstalls after validation"
check_contains "$P/README.md" "separate public-network capability track" "README labels the separate track"
check_contains "$P/README.md" "api.github.com" "README lists the TLS/HTTP2 allowlist endpoint"
check_contains "$P/README.md" "cloudflare-quic.com" "README lists the HTTP/3 allowlist endpoint"
check_contains "$P/README.md" "PUBLICNET_RESULT ok passed=9 failed=0" "README records the 9-check result"

printf '\nselftest-public-net-probe: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
