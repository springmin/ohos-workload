#!/bin/sh
# Materialize the ASP.NET Core static web assets package for offline 12.0 SDK restore.
#
# The .NET 12 SDK implicitly references Microsoft.AspNetCore.App.Internal.Assets with
# version 12.0.0-dev whenever a project has Razor static web assets (for example a
# .razor file, even when RequiresAspNetWebAssets is left at its default true). The
# minimal 12.0 x64 SDK used for the OpenHarmony feasibility track has no NuGet feed,
# so an offline restore fails with NU1101 unless this package is staged next to the
# workload feed.
#
# This script downloads the pinned public dotnet12 build of the package (the SDK's
# 12.0.0-dev version is not published on nuget.org), verifies the source digest,
# rewrites only the package version to 12.0.0-dev (matching KnownAspNetCorePack),
# drops the now-invalid signature entry, and verifies the derived digest.
#
# Usage: scripts/fetch-aspnetcore-internal-assets.sh [out-dir]
#   out-dir defaults to .feed-extra (added to the workload bundle feed by
#   scripts/pack-workload-bundle.sh for 12.0 bands).
# Env: ASPNETCORE_INTERNAL_ASSETS_VERSION (default 12.0.0-alpha.1.26624.101)
#      ASPNETCORE_INTERNAL_ASSETS_URL (override feed URL)
#      ASPNETCORE_INTERNAL_ASSETS_DIR (default out-dir arg)
set -e
W="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-${ASPNETCORE_INTERNAL_ASSETS_DIR:-$W/.feed-extra}}"
SRC_VER="${ASPNETCORE_INTERNAL_ASSETS_VERSION:-12.0.0-alpha.1.26624.101}"
SRC_SHA="fe7e374747dff93824fcebced93e9b2f8d8cc3ddced2db2038b7a7bce1b9ccff"
DEV_VER="12.0.0-dev"
DERIVED_SHA="3603ccdf3870cef2cdec7162964ea4f6a5d737eeb8afd159d74a6dc02b2f9dfe"
URL="${ASPNETCORE_INTERNAL_ASSETS_URL:-https://pkgs.dev.azure.com/dnceng/public/_packaging/dotnet12/nuget/v3/flat2/microsoft.aspnetcore.app.internal.assets/$SRC_VER/microsoft.aspnetcore.app.internal.assets.$SRC_VER.nupkg}"
SRC="$OUT/.cache/microsoft.aspnetcore.app.internal.assets.$SRC_VER.nupkg"
DERIVED="$OUT/Microsoft.AspNetCore.App.Internal.Assets.$DEV_VER.nupkg"
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else python3 -c "import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$1"; fi
}
mkdir -p "$OUT/.cache"
if [ ! -f "$SRC" ]; then
    echo "==> downloading Microsoft.AspNetCore.App.Internal.Assets $SRC_VER from dotnet12 feed"
    tmp="$SRC.part.$$"
    python3 - "$URL" "$tmp" <<'PY'
import shutil, sys, time, urllib.request
last = None
for attempt in range(3):
    try:
        with urllib.request.urlopen(sys.argv[1], timeout=60) as r, open(sys.argv[2], 'wb') as f:
            shutil.copyfileobj(r, f)
        break
    except Exception as exc:
        last = exc
        time.sleep(2)
else:
    raise SystemExit(f'download failed after 3 attempts: {last}')
PY
    mv -f "$tmp" "$SRC"
fi
[ "$(sha256_of "$SRC")" = "$SRC_SHA" ] || {
    echo "fetch-aspnetcore-internal-assets: source sha256 mismatch for $SRC (expected $SRC_SHA)" >&2
    exit 1
}
python3 - "$SRC" "$DERIVED" "$SRC_VER" "$DEV_VER" <<'PY'
import os, sys, zipfile
src, out, src_ver, dev_ver = sys.argv[1:5]
tmp = out + '.tmp'
with zipfile.ZipFile(src) as zin, zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED) as zout:
    nuspec_count = 0
    for item in zin.infolist():
        name = item.filename
        if name == '.signature.p7s':
            continue
        data = zin.read(name)
        if name.endswith('.nuspec'):
            text = data.decode('utf-8-sig')
            needle = f'<version>{src_ver}</version>'
            if needle not in text:
                raise SystemExit('source nuspec does not carry expected version ' + src_ver)
            data = text.replace(needle, f'<version>{dev_ver}</version>', 1).encode('utf-8')
            nuspec_count += 1
        zout.writestr(item, data)
    if nuspec_count != 1:
        raise SystemExit(f'expected one nuspec, found {nuspec_count}')
os.replace(tmp, out)
PY
[ "$(sha256_of "$DERIVED")" = "$DERIVED_SHA" ] || {
    echo "fetch-aspnetcore-internal-assets: derived sha256 mismatch for $DERIVED (expected $DERIVED_SHA)" >&2
    exit 1
}
echo "==> staged $DERIVED ($(stat -c%s "$DERIVED" 2>/dev/null || wc -c < "$DERIVED") B, sha256 $DERIVED_SHA)"
