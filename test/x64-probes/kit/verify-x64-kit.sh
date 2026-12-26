#!/system/bin/sh
# Verifies the x64 KaihongOS test-kit files against SHA256SUMS.
# Run inside the extracted kit: sh verify-x64-kit.sh
set -e
KIT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$KIT_DIR"
if [ ! -f SHA256SUMS ]; then
    echo "ERROR: SHA256SUMS missing in $KIT_DIR" >&2
    exit 2
fi
if command -v sha256sum >/dev/null 2>&1; then
    HASH_CMD="sha256sum"
elif command -v busybox >/dev/null 2>&1; then
    HASH_CMD="busybox sha256sum"
else
    echo "ERROR: sha256sum not found; verify SHA256SUMS on the host (verify-x64-kit.ps1) instead" >&2
    exit 2
fi
bad=0
while read -r expected name; do
    [ -n "$expected" ] || continue
    [ -f "$name" ] || { echo "MISSING $name"; bad=$((bad + 1)); continue; }
    actual="$($HASH_CMD "$name" | cut -d' ' -f1)"
    if [ "$actual" = "$expected" ]; then
        echo "OK $name"
    else
        echo "MISMATCH $name (expected $expected actual $actual)"
        bad=$((bad + 1))
    fi
done < SHA256SUMS
[ "$bad" -eq 0 ] || { echo "ERROR: $bad checksum failure(s)" >&2; exit 1; }
for f in x64hap-console-jit.hap x64hap-console-aot.hap x64hap-tlsdiag.hap \
         x64hap-webfull.hap x64hap-maui.hap run-x64-probes.sh \
         collect-x64-results.sh verify-x64-kit.ps1 TEST-PLAN.md; do
    [ -f "$f" ] || { echo "ERROR: missing $f" >&2; exit 1; }
done
echo "x64 kit checksums and required files OK"
