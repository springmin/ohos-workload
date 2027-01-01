#!/bin/sh
# Materialize the pinned x86_64 workload inputs:
#   - hosts/x86_64/libopenharmonyhost.so for the active 12.0 Sdk pack
#   - Microsoft.NETCore.App.Runtime.openharmony-x64.<version>.nupkg
# The tarball and both payload files are verified against their pinned SHA-256 values before
# anything is copied. Only git-ignored paths are written (packs/**/hosts/**/*.so); the nupkg
# stays in the output directory and is passed to prepare-packs.sh via
# OPENHARMONY_X64_RUNTIME_NUPKG.
#
# Asset set 2 bundles the synced host (unchanged from 1.0.11 into 1.0.12) and the HTTP/3-ILLink-fixed BCL pack. It is
# prepared deterministically by scripts/pack-x64-workload-assets.sh and published as a
# prerelease asset on runtime-ohos@ci-x64-workload-assets-2. If GitHub release downloads are
# unreachable, use a local file URL or host/nupkg overrides:
#   OPENHARMONY_X64_WORKLOAD_ASSET_URL=file:///path/ohos-x64-workload-assets-2.tar.gz \
#   OPENHARMONY_X64_WORKLOAD_ASSET_SHA256=60fbd610... sh scripts/fetch-x64-workload-assets.sh
#
# Usage: scripts/fetch-x64-workload-assets.sh [output-dir]
# Env:
#   OPENHARMONY_X64_WORKLOAD_ASSET_URL      override the asset location (http(s) or file://)
#   OPENHARMONY_X64_WORKLOAD_ASSET_SHA256   expected tarball SHA-256
#   OPENHARMONY_X64_HOST_SHA256             expected host SHA-256
#   OPENHARMONY_X64_BCL_SHA256              expected x64 BCL nupkg SHA-256
#   OPENHARMONY_X64_HOST_SO                 local host override (staged with SHA check)
#   OPENHARMONY_X64_RUNTIME_NUPKG           local nupkg override (staged with SHA check)
#   SDK_BAND                                workload manifest band (default 12.0.100)
set -e
W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-12.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
OUT="${1:-$W/.feed/x64-workload-assets}"
URL="${OPENHARMONY_X64_WORKLOAD_ASSET_URL:-https://github.com/springmin/runtime-ohos/releases/download/ci-x64-workload-assets-2/ohos-x64-workload-assets-2.tar.gz}"
SHA="${OPENHARMONY_X64_WORKLOAD_ASSET_SHA256:-60fbd610a33281efcfed47fee6069bb94f5688befcfa12019021a9b5d5578990}"
HOST_SHA="${OPENHARMONY_X64_HOST_SHA256:-466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077}"
BCL_SHA="${OPENHARMONY_X64_BCL_SHA256:-2d1871424168b0c703f84472dc1ceebf69e72b2f7a88c67fb34b027424a19af0}"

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
HOST_SRC=""
NUPKG=""
if [ -n "${OPENHARMONY_X64_HOST_SO:-}" ] && [ -n "${OPENHARMONY_X64_RUNTIME_NUPKG:-}" ]; then
    HOST_SRC="$OPENHARMONY_X64_HOST_SO"
    NUPKG="$OPENHARMONY_X64_RUNTIME_NUPKG"
    echo "== using local x64 host/nupkg overrides (skipping tarball download)"
else
    TAR="$OUT/ohos-x64-workload-assets-2.tar.gz"
    echo "== downloading $URL"
    if ! curl -fsSL --retry 3 --connect-timeout 20 -o "$TAR" "$URL"; then
        echo "fetch-x64-workload-assets: download failed for $URL" >&2
        echo "  Check network/proxy access to the GitHub release asset, or prepare the local archive with scripts/pack-x64-workload-assets.sh and pass OPENHARMONY_X64_WORKLOAD_ASSET_URL=file://<path> (or set both local overrides)." >&2
        exit 1
    fi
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
    [ -f "$HOST_SRC" ] || { echo "fetch-x64-workload-assets: missing hosts/x86_64/libopenharmonyhost.so in tarball" >&2; exit 1; }
    [ -f "$NUPKG" ] || { echo "fetch-x64-workload-assets: missing $NUPKG_NAME in tarball" >&2; exit 1; }
fi
[ -f "$HOST_SRC" ] || { echo "fetch-x64-workload-assets: host not found: $HOST_SRC" >&2; exit 1; }
[ -f "$NUPKG" ] || { echo "fetch-x64-workload-assets: $NUPKG_NAME not found: $NUPKG" >&2; exit 1; }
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
if [ "$NUPKG" != "$OUT/$NUPKG_NAME" ]; then
    cp -f "$NUPKG" "$OUT/$NUPKG_NAME"
    NUPKG="$OUT/$NUPKG_NAME"
fi
echo "   x64 BCL nupkg at $NUPKG"
echo "Use with: OPENHARMONY_X64_RUNTIME_NUPKG=$NUPKG OPENHARMONY_X64_RUNTIME_SHA256=$BCL_SHA"
