#!/bin/sh
# Materialize the pinned feasibility-only x86_64 workload inputs:
#   - hosts/x86_64/libopenharmonyhost.so for the active 12.0 Sdk pack
#   - Microsoft.NETCore.App.Runtime.openharmony-x64.<version>.nupkg
# The tarball and both payload files are verified against their pinned SHA-256 values before
# anything is copied. Only git-ignored paths are written (.feed/ and packs/**/hosts/**/*.so).
#
# Usage: scripts/fetch-x64-workload-assets.sh [output-dir]
# Env: OPENHARMONY_X64_WORKLOAD_ASSET_URL / OPENHARMONY_X64_WORKLOAD_ASSET_SHA256 override the
#      pinned asset location (e.g. a local file:// mirror for offline tests).
set -e
W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-12.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
OUT="${1:-$W/.feed/x64-workload-assets}"
URL="${OPENHARMONY_X64_WORKLOAD_ASSET_URL:-https://github.com/springmin/runtime-ohos/releases/download/ci-x64-workload-assets/ohos-x64-workload-assets-1.tar.gz}"
SHA="${OPENHARMONY_X64_WORKLOAD_ASSET_SHA256:-317f33c464a629a3986a4ac332a496794277b228ba0ebcdee425058da3a6c503}"
HOST_SHA="09ec86391c0207acf80445a22c116a29dbabe3f715cf431ddfc765d209d25bd0"
BCL_SHA="15dec18e79048858c1d0e6f65185b012a848b846ae931ab754caaabb8c8e523d"

[ -f "$MANIFEST" ] || { echo "fetch-x64-workload-assets: manifest not found: $MANIFEST" >&2; exit 1; }
read -r SDK_VER BCL_VER <<EOF
$(python3 - "$MANIFEST" <<'PY'
import json, sys
packs = json.load(open(sys.argv[1], encoding="utf-8")).get("packs", {})
print(packs.get("Microsoft.OpenHarmony.Sdk", {}).get("version", ""),
      packs.get("Microsoft.NETCore.App.Runtime.openharmony-x64", {}).get("version", ""))
PY
)
EOF
[ -n "$SDK_VER" ] && [ -n "$BCL_VER" ] || {
    echo "fetch-x64-workload-assets: manifest $BAND does not pin the x64 workload packs" >&2
    exit 1
}
NUPKG_NAME="Microsoft.NETCore.App.Runtime.openharmony-x64.$BCL_VER.nupkg"
HOST_DEST="$W/packs/Microsoft.OpenHarmony.Sdk/$SDK_VER/hosts/x86_64/libopenharmonyhost.so"

rm -rf "$OUT"
mkdir -p "$OUT"
TAR="$OUT/ohos-x64-workload-assets-1.tar.gz"
echo "== downloading $URL"
curl -fsSL --retry 3 --connect-timeout 20 -o "$TAR" "$URL"
GOT="$(sha256sum "$TAR" | cut -d' ' -f1)"
if [ "$GOT" != "$SHA" ]; then
    echo "fetch-x64-workload-assets: tarball sha256 mismatch" >&2
    echo "  expected $SHA" >&2
    echo "  actual   $GOT" >&2
    exit 1
fi
echo "   tarball sha256 OK: $GOT"
mkdir -p "$OUT/extracted"
tar -xzf "$TAR" -C "$OUT/extracted"
HOST_SRC="$(find "$OUT/extracted" -path '*/hosts/x86_64/libopenharmonyhost.so' -type f | head -1)"
NUPKG="$(find "$OUT/extracted" -name "$NUPKG_NAME" -type f | head -1)"
[ -f "$HOST_SRC" ] || { echo "fetch-x64-workload-assets: missing hosts/x86_64/libopenharmonyhost.so in $TAR" >&2; exit 1; }
[ -f "$NUPKG" ] || { echo "fetch-x64-workload-assets: missing $NUPKG_NAME in $TAR" >&2; exit 1; }
for pair in "$HOST_SHA:$HOST_SRC:host" "$BCL_SHA:$NUPKG:x64 BCL nupkg"; do
    _want="${pair%%:*}"; _rest="${pair#*:}"; _path="${_rest%:*}"; _label="${_rest##*:}"
    _got="$(sha256sum "$_path" | cut -d' ' -f1)"
    [ "$_got" = "$_want" ] || {
        echo "fetch-x64-workload-assets: $_label sha256 mismatch: expected $_want, got $_got" >&2
        exit 1
    }
done
mkdir -p "$(dirname "$HOST_DEST")"
cp -f "$HOST_SRC" "$HOST_DEST"
echo "   x64 host staged at $HOST_DEST"
echo "   x64 BCL nupkg at $NUPKG"
echo "Use with: OPENHARMONY_X64_RUNTIME_NUPKG=$NUPKG"
