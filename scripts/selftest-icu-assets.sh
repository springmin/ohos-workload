#!/bin/sh
# selftest-icu-assets.sh - offline contract for scripts/sync-icu-assets.sh.
#
# Verifies that the active SDK pack version is derived from the workload
# manifest (not a hard-coded historical version), that both API-band manifests
# are generated from the asset hashes/ELF headers, that --check accepts the
# materialized tree, and that drift/tampering fails closed. The x86_64 ICU
# layout (release/x86_64 with libicudata.so.74) is exercised alongside the
# legacy arm64 release-root layout, including ICU_REQUIRE_X64 fail-closed.
#
# Env: SELFTEST_TMPDIR=<dir>  work dir base (default: the approved opencode tmp dir)
#      SDK_BAND=<band>       workload band to exercise (default 11.0.100; 12.0.100 also works)
#      SELFTEST_KEEP=1       keep the work dir even when all checks pass
# Exit: 0 = all checks passed; 1 = at least one check failed.
set -u

W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-11.0.100}"
WORK_BASE="${SELFTEST_TMPDIR:-/data/storage/el2/base/tmp/opencode}"
KEEP="${SELFTEST_KEEP:-0}"
for _t in python3 mktemp grep sed; do
    command -v "$_t" >/dev/null 2>&1 || { printf 'FATAL: required command not found: %s\n' "$_t" >&2; exit 1; }
done

WORK="$(mktemp -d "$WORK_BASE/selftest-icu-assets.XXXXXX")" || exit 1
CHECKS=0
FAILED=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
cleanup() {
    if [ "$KEEP" = "1" ] || [ "$FAILED" -ne 0 ]; then printf 'work dir kept: %s\n' "$WORK"; else rm -rf "$WORK"; fi
}
trap cleanup EXIT HUP INT TERM

REPO="$WORK/repo"
mkdir -p "$REPO/scripts" "$REPO/packs/ridgraph-canonical.sha256.d" \
    "$REPO/manifests/$BAND/microsoft.net.sdk.openharmony"
: > "$REPO/packs/ridgraph-canonical.sha256"
cp "$W/scripts/sync-icu-assets.sh" "$REPO/scripts/sync-icu-assets.sh"
cat > "$REPO/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json" <<'JSON'
{
  "version": "9.9.9",
  "packs": {
    "Microsoft.OpenHarmony.Sdk": { "kind": "sdk", "version": "9.9.9" }
  }
}
JSON

python3 - "$WORK/assets" <<'PY'
import os, struct, sys
root = sys.argv[1]


def elf(machine):
    b = bytearray(64)
    b[0:4] = b"\x7fELF"
    b[4], b[5], b[6] = 2, 1, 1
    struct.pack_into("<H", b, 18, machine)
    return bytes(b)


for release, version, data_name in (
    ("OpenHarmony-v6.0.0.1-Release", "72.1", "icudt72l.dat"),
    ("OpenHarmony-v6.1-Release", "74.2", "icudt74l.dat"),
):
    d = os.path.join(root, release, "64")
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "libhmicuuc.z.so"), "wb").write(elf(183))
    open(os.path.join(d, "libhmicui18n.z.so"), "wb").write(elf(183))
    open(os.path.join(root, release, data_name), "wb").write((release + "-data").encode())

d = os.path.join(root, "OpenHarmony-v6.1-Release", "x86_64")
os.makedirs(d, exist_ok=True)
for name in ("libhmicuuc.z.so", "libhmicui18n.z.so", "libicudata.so.74"):
    open(os.path.join(d, name), "wb").write(elf(62))
PY

SYNC="sh $REPO/scripts/sync-icu-assets.sh --asset-root $WORK/assets"
out="$(ICU_REQUIRE_X64=1 SDK_BAND="$BAND" $SYNC 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then pass_ "sync succeeds with manifest-derived pack version"; else fail_ "sync failed: $out"; fi
PACK="$REPO/packs/Microsoft.OpenHarmony.Sdk/9.9.9/icu"
if [ -f "$PACK/OpenHarmony-v6.1-Release/manifest.txt" ] && \
   [ -f "$PACK/OpenHarmony-v6.0.0.1-Release/manifest.txt" ]; then
    pass_ "assets materialize under the manifest Sdk pack version 9.9.9"
else
    fail_ "assets did not land under the manifest Sdk pack version"
fi
if [ -e "$REPO/packs/Microsoft.OpenHarmony.Sdk/1.0.3" ]; then
    fail_ "sync ignored the manifest and used the historical 1.0.3 default"
else
    pass_ "sync did not fall back to the historical hard-coded 1.0.3 default"
fi
if grep -q '^info|74.2|OpenHarmony-v6.1-Release|icudt74l.dat$' "$PACK/OpenHarmony-v6.1-Release/manifest.txt" && \
   grep -q '^info|72.1|OpenHarmony-v6.0.0.1-Release|icudt72l.dat$' "$PACK/OpenHarmony-v6.0.0.1-Release/manifest.txt"; then
    pass_ "generated manifests carry both API-band metadata rows"
else
    fail_ "generated manifest metadata rows are wrong"
fi

X64_DIR="$PACK/OpenHarmony-v6.1-Release/x86_64"
if [ -f "$X64_DIR/manifest.txt" ] && \
   grep -q '^info|74.2|OpenHarmony-v6.1-Release|icudt74l.dat$' "$X64_DIR/manifest.txt" && \
   [ "$(grep -c '^lib|.*|2|62$' "$X64_DIR/manifest.txt")" -eq 3 ] && \
   grep -q '^lib|libicudata.so.74|' "$X64_DIR/manifest.txt" && \
   grep -q '^data|icudt74l.dat|' "$X64_DIR/manifest.txt"; then
    pass_ "x86_64 assets materialize under release/x86_64 with three EM_X86_64 libraries"
else
    fail_ "x86_64 ICU manifest is missing or malformed"
fi

out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --check --require-x64 2>&1)"; rc=$?
if [ "$rc" -eq 0 ]; then pass_ "--check accepts the materialized assets"; else fail_ "--check rejected valid assets: $out"; fi

printf 'tampered' >> "$PACK/OpenHarmony-v6.1-Release/icudt74l.dat"
out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --check --require-x64 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'manifest drift'; then
    pass_ "--check rejects a tampered data file"
else
    fail_ "--check accepted or misreported tampered data: $out"
fi

ICU_REQUIRE_X64=1 SDK_BAND="$BAND" $SYNC > /dev/null 2>&1
printf 'tampered' >> "$X64_DIR/libicudata.so.74"
out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --check --require-x64 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'manifest drift'; then
    pass_ "--check rejects a tampered x86_64 library"
else
    fail_ "--check accepted or misreported tampered x86_64 library: $out"
fi
ICU_REQUIRE_X64=1 SDK_BAND="$BAND" $SYNC > /dev/null 2>&1

out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --x64-asset-root "$WORK/missing-x64" --require-x64 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'MISSING x64 ICU assets'; then
    pass_ "x64 ICU assets fail closed when required but absent"
else
    fail_ "x64 required-missing check did not fail correctly: $out"
fi

rm -f "$WORK/assets/OpenHarmony-v6.0.0.1-Release/64/libhmicuuc.z.so"
out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then pass_ "sync fails closed when a source library is missing"; else fail_ "sync accepted a missing source library: $out"; fi

mv "$X64_DIR" "$WORK/x64-materialized"
out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --check 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'SKIP x64 ICU manifest check'; then
    pass_ "arm64-only --check skips absent x86_64 assets when not required"
else
    fail_ "arm64-only --check did not skip absent x86_64 assets: rc=$rc $out"
fi
out="$(SDK_BAND="$BAND" sh "$REPO/scripts/sync-icu-assets.sh" --asset-root "$WORK/assets" --check --require-x64 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then
    pass_ "--check fails closed when x86_64 assets are required but missing"
else
    fail_ "--check accepted absent required x86_64 assets: $out"
fi
mv "$WORK/x64-materialized" "$X64_DIR"

printf 'selftest-icu-assets: checks=%d failed=%d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
