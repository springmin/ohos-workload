#!/bin/sh
# Prepare the servicing workload pack layout and manifest from the GA 1.0.0
# layout. The 11.0.1 servicing release keeps the same pack contents but moves
# the internal Ref/Runtime packs to a stable 1.0.0 version, the Sdk pack to
# 1.0.1, and the runtime/aspnetcore framework references to 11.0.1.
#
# This script only rewrites the checkout; run pack-workload-bundle.sh after it.
#
# Usage:
#   sh scripts/prepare-servicing-packs.sh
#
# Env:
#   SDK_BAND               manifest band (default 11.0.100)
#   NEW_WORKLOAD_VERSION   manifest version (default 1.0.1)
#   NEW_SDK_PACK           Sdk pack version (default 1.0.1)
#   NEW_INTERNAL_PACK      Ref/Runtime pack version (default 1.0.0)
#   NEW_RUNTIME_VERSION    Microsoft.NETCore.App/AspNetCore version (default 11.0.1)
#   OLD_SDK_PACK           source Sdk pack version (default 1.0.0)
#   OLD_INTERNAL_PACK      source Ref/Runtime version (default 1.0.0-preview.32)
#   RUNTIME_NUPKG          optional local Microsoft.NETCore.App.Runtime nupkg
#   ASPNETCORE_NUPKG       optional local Microsoft.AspNetCore.App.Runtime nupkg
#                          (both skip the GitHub release download for offline
#                          validation builds)
#   PREVIOUS_BUNDLE_URL / PREVIOUS_BUNDLE_SHA256
#                          previous published bundle used to seed the ignored
#                          prebuilt host library when the checkout lacks it
#                          (default: workload-1.0.6)
set -eu

W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-11.0.100}"
NEW_WORKLOAD_VERSION="${NEW_WORKLOAD_VERSION:-1.0.1}"
NEW_SDK_PACK="${NEW_SDK_PACK:-1.0.1}"
NEW_INTERNAL_PACK="${NEW_INTERNAL_PACK:-1.0.0}"
NEW_RUNTIME_VERSION="${NEW_RUNTIME_VERSION:-11.0.1}"
NEW_ASPNETCORE_REF_VERSION="${NEW_ASPNETCORE_REF_VERSION:-11.0.0}"
OLD_SDK_PACK="${OLD_SDK_PACK:-1.0.0}"
OLD_INTERNAL_PACK="${OLD_INTERNAL_PACK:-1.0.0}"
OLD_INTERNAL_VERSION="${OLD_INTERNAL_VERSION:-1.0.0-preview.32}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }

# The repo's preview.32 Ref/Runtime directories are incomplete (they predate
# the hosting/graphics assemblies). Pull the GA 1.0.0 bundle feed and extract
# its Sdk/Ref/Runtime packs as the 1.0.0 content.
GA_BUNDLE_URL="${GA_BUNDLE_URL:-https://github.com/springmin/sdk-ohos/releases/download/v11.0.100-openharmony/openharmony-workload-1.0.0.tar.gz}"
GA_TAR="$W/.ga-workload-1.0.0.tar.gz"
GA_DIR="$W/.ga-workload"
if [ ! -f "$GA_TAR" ]; then
    log "fetching the GA 1.0.0 workload bundle"
    curl -fL --retry 3 --connect-timeout 20 -o "$GA_TAR" "$GA_BUNDLE_URL" \
        || die "failed to download $GA_BUNDLE_URL"
fi
rm -rf "$GA_DIR"
mkdir -p "$GA_DIR"
tar -xzf "$GA_TAR" -C "$GA_DIR" || die "failed to extract $GA_TAR"
python3 - "$GA_DIR/openharmony-workload-1.0.0/feed" "$W/packs" <<'PY'
import pathlib, shutil, sys, zipfile
feed, packs = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
mapping = {
    'Microsoft.OpenHarmony.Sdk.1.0.0.nupkg': 'Microsoft.OpenHarmony.Sdk/1.0.0',
    'Microsoft.OpenHarmony.Ref.20.0.1.0.0-preview.32.nupkg': 'Microsoft.OpenHarmony.Ref.20.0/1.0.0',
    'Microsoft.OpenHarmony.Ref.26.0.1.0.0-preview.32.nupkg': 'Microsoft.OpenHarmony.Ref.26.0/1.0.0',
    'Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64.1.0.0-preview.32.nupkg': 'Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64/1.0.0',
    'Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64.1.0.0-preview.32.nupkg': 'Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64/1.0.0',
}
for name, rel in mapping.items():
    src = feed / name
    if not src.is_file():
        raise SystemExit(f'missing GA pack: {src}')
    dst = packs / rel
    shutil.rmtree(dst, ignore_errors=True)
    dst.mkdir(parents=True)
    zipfile.ZipFile(src).extractall(dst)
    print(f'extracted {name} -> {rel}')
PY

# The repo does not track the prebuilt host library
# (packs/**/hosts/**/*.so is ignored), so a bundle built from a clean checkout
# would lose it and every HAP build would fail with
# "Missing libopenharmonyhost.so in the platform SDK pack". Seed the source
# Sdk pack from the previous published bundle before the versioned copy.
HOST_SO="$W/packs/Microsoft.OpenHarmony.Sdk/$OLD_SDK_PACK/hosts/arm64-v8a/libopenharmonyhost.so"
if [ ! -f "$HOST_SO" ]; then
    PREV_URL="${PREVIOUS_BUNDLE_URL:-https://github.com/springmin/sdk-ohos/releases/download/workload-1.0.6/openharmony-workload-1.0.6.tar.gz}"
    PREV_SHA="${PREVIOUS_BUNDLE_SHA256:-da143c97600701864ce835b39a5a6dabc79b56a5c38c59b8d107872416977398}"
    PREV_TAR="$W/.previous-workload.tar.gz"
    PREV_DIR="$W/.previous-workload"
    if [ ! -f "$PREV_TAR" ]; then
        log "fetching the previous workload bundle for the host library"
        curl -fL --retry 3 --connect-timeout 20 -o "$PREV_TAR" "$PREV_URL" \
            || die "failed to download $PREV_URL"
    fi
    echo "$PREV_SHA  $PREV_TAR" | sha256sum -c - >/dev/null \
        || die "previous bundle sha256 mismatch: $PREV_TAR"
    rm -rf "$PREV_DIR"
    mkdir -p "$PREV_DIR"
    tar -xzf "$PREV_TAR" -C "$PREV_DIR" || die "failed to extract $PREV_TAR"
    PREV_NUPKG="$(find "$PREV_DIR" -name "Microsoft.OpenHarmony.Sdk.$OLD_SDK_PACK.nupkg" -print | head -1)"
    [ -n "$PREV_NUPKG" ] || die "previous bundle has no Sdk $OLD_SDK_PACK pack"
    python3 - "$PREV_NUPKG" "$W/packs/Microsoft.OpenHarmony.Sdk/$OLD_SDK_PACK" <<'PYSEED'
import sys, zipfile
src, dst = sys.argv[1:3]
z = zipfile.ZipFile(src)
names = [n for n in z.namelist() if n.startswith('hosts/')]
if not names:
    raise SystemExit(f'no hosts/ payload in {src}')
for n in names:
    z.extract(n, dst)
print(f'seeded {len(names)} host file(s) from {src}')
PYSEED
fi
[ -f "$HOST_SO" ] || die "missing $HOST_SO (run scripts/build-host.sh or set PREVIOUS_BUNDLE_URL)"

[ -d "$W/packs/Microsoft.OpenHarmony.Sdk/$OLD_SDK_PACK" ] \
    || die "missing source Sdk pack: packs/Microsoft.OpenHarmony.Sdk/$OLD_SDK_PACK"
for api in 20.0 26.0; do
    [ -d "$W/packs/Microsoft.OpenHarmony.Ref.$api/$OLD_INTERNAL_PACK" ] \
        || die "missing source Ref pack: packs/Microsoft.OpenHarmony.Ref.$api/$OLD_INTERNAL_PACK"
    [ -d "$W/packs/Microsoft.OpenHarmony.Runtime.$api.openharmony-arm64/$OLD_INTERNAL_PACK" ] \
        || die "missing source Runtime pack: packs/Microsoft.OpenHarmony.Runtime.$api.openharmony-arm64/$OLD_INTERNAL_PACK"
done

if [ "$OLD_SDK_PACK" = "$NEW_SDK_PACK" ]; then
    log "keeping Sdk pack $NEW_SDK_PACK"
else
    log "copying Sdk pack $OLD_SDK_PACK -> $NEW_SDK_PACK"
    rm -rf "$W/packs/Microsoft.OpenHarmony.Sdk/$NEW_SDK_PACK"
    cp -a "$W/packs/Microsoft.OpenHarmony.Sdk/$OLD_SDK_PACK" "$W/packs/Microsoft.OpenHarmony.Sdk/$NEW_SDK_PACK"
fi

has_x64_pack() { # <pack-id>
    python3 - "$MANIFEST" "$1" <<'PYH'
import json, sys
packs = json.load(open(sys.argv[1], encoding="utf-8")).get("packs", {})
sys.exit(0 if sys.argv[2] in packs else 1)
PYH
}
manifest_pack_version() { # <pack-id> -> version ("" when absent)
    python3 - "$MANIFEST" "$1" <<'PYV'
import json, sys
packs = json.load(open(sys.argv[1], encoding="utf-8")).get("packs", {})
print((packs.get(sys.argv[2]) or {}).get("version", ""))
PYV
}

if has_x64_pack "Microsoft.NETCore.App.Runtime.openharmony-x64"; then
    HOST_X64="$W/packs/Microsoft.OpenHarmony.Sdk/$NEW_SDK_PACK/hosts/x86_64/libopenharmonyhost.so"
    if [ ! -f "$HOST_X64" ]; then
        if [ -n "${X64_HOST_SO:-}" ] && [ -f "${X64_HOST_SO}" ]; then
            mkdir -p "$(dirname "$HOST_X64")"
            cp -f "$X64_HOST_SO" "$HOST_X64"
            log "seeded x64 host from $X64_HOST_SO"
        else
            die "missing $HOST_X64 (run scripts/build-host.sh --arch x64 --version $NEW_SDK_PACK, or set X64_HOST_SO)"
        fi
    fi
fi

for api in 20.0 26.0; do
    if [ "$OLD_INTERNAL_PACK" = "$NEW_INTERNAL_PACK" ]; then
        log "keeping extracted Ref/Runtime.$api $NEW_INTERNAL_PACK"
        continue
    fi
    log "copying Ref.$api $OLD_INTERNAL_PACK -> $NEW_INTERNAL_PACK"
    rm -rf "$W/packs/Microsoft.OpenHarmony.Ref.$api/$NEW_INTERNAL_PACK"
    cp -a "$W/packs/Microsoft.OpenHarmony.Ref.$api/$OLD_INTERNAL_PACK" \
          "$W/packs/Microsoft.OpenHarmony.Ref.$api/$NEW_INTERNAL_PACK"
    log "copying Runtime.$api $OLD_INTERNAL_PACK -> $NEW_INTERNAL_PACK"
    rm -rf "$W/packs/Microsoft.OpenHarmony.Runtime.$api.openharmony-arm64/$NEW_INTERNAL_PACK"
    cp -a "$W/packs/Microsoft.OpenHarmony.Runtime.$api.openharmony-arm64/$OLD_INTERNAL_PACK" \
          "$W/packs/Microsoft.OpenHarmony.Runtime.$api.openharmony-arm64/$NEW_INTERNAL_PACK"
done

# x64 managed platform runtime pack (12.0 feasibility band): version it with the same
# internal pack version when the manifest carries the x64 pack.
OLD_X64_RT_PACK="$(manifest_pack_version "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64")"
if [ -n "$OLD_X64_RT_PACK" ] && [ "$OLD_X64_RT_PACK" != "$NEW_INTERNAL_PACK" ]; then
    log "copying Runtime.26.0.openharmony-x64 $OLD_X64_RT_PACK -> $NEW_INTERNAL_PACK"
    [ -d "$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$OLD_X64_RT_PACK" ] \
        || die "missing source x64 Runtime pack: packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$OLD_X64_RT_PACK"
    rm -rf "$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$NEW_INTERNAL_PACK"
    cp -a "$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$OLD_X64_RT_PACK" \
          "$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$NEW_INTERNAL_PACK"
fi

# The workload manifest also references the BCL runtime packs. The repo only
# carries the GA 11.0.0 copies, so fetch the matching servicing nupkgs from the
# runtime/aspnetcore releases and lay them out as packs/<id>/<version>.
fetch_bcl_pack() { # <repo> <pack-id>
    repo="$1"; id="$2"
    case "$repo" in
        runtime-ohos)    tag="${RUNTIME_RELEASE_TAG:-v${NEW_RUNTIME_VERSION}-openharmony}" ;;
        aspnetcore-ohos) tag="${ASPNETCORE_RELEASE_TAG:-v${NEW_RUNTIME_VERSION}-openharmony}" ;;
        *)               tag="v${NEW_RUNTIME_VERSION}-openharmony" ;;
    esac
    url="https://github.com/springmin/$repo/releases/download/$tag/${id}.${NEW_RUNTIME_VERSION}.nupkg"
    nupkg="$W/.feed/.$id.$NEW_RUNTIME_VERSION.nupkg"
    local_override=""
    case "$repo" in
        runtime-ohos) local_override="${RUNTIME_NUPKG:-}" ;;
        aspnetcore-ohos) local_override="${ASPNETCORE_NUPKG:-}" ;;
    esac
    mkdir -p "$W/.feed"
    if [ -n "$local_override" ]; then
        log "using local $id $NEW_RUNTIME_VERSION: $local_override"
        cp -f "$local_override" "$nupkg" || die "failed to copy $local_override"
    else
        log "fetching $id $NEW_RUNTIME_VERSION from $repo"
        curl -fL --retry 3 --connect-timeout 20 -o "$nupkg" "$url" \
            || die "failed to download $url"
    fi
    rm -rf "$W/packs/$id/$NEW_RUNTIME_VERSION"
    mkdir -p "$W/packs/$id/$NEW_RUNTIME_VERSION"
    python3 - "$nupkg" "$W/packs/$id/$NEW_RUNTIME_VERSION" <<'PY'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PY
    rm -f "$nupkg"
}
fetch_bcl_pack runtime-ohos Microsoft.NETCore.App.Runtime.openharmony-arm64
fetch_bcl_pack aspnetcore-ohos Microsoft.AspNetCore.App.Runtime.openharmony-arm64

if has_x64_pack "Microsoft.NETCore.App.Runtime.openharmony-x64"; then
    X64_BCL_PACK="$W/packs/Microsoft.NETCore.App.Runtime.openharmony-x64/$NEW_RUNTIME_VERSION"
    X64_RUNTIME_NUPKG_LOCAL="${RUNTIME_X64_NUPKG:-${OPENHARMONY_X64_RUNTIME_NUPKG:-}}"
    if [ -n "$X64_RUNTIME_NUPKG_LOCAL" ]; then
        [ -f "$X64_RUNTIME_NUPKG_LOCAL" ] || die "x64 runtime pack not found: $X64_RUNTIME_NUPKG_LOCAL"
        if [ -n "${RUNTIME_X64_NUPKG_SHA256:-}" ]; then
            _x64sum="$(sha256sum "$X64_RUNTIME_NUPKG_LOCAL" | cut -d' ' -f1)"
            [ "$_x64sum" = "$RUNTIME_X64_NUPKG_SHA256" ] || die "sha256 mismatch for $X64_RUNTIME_NUPKG_LOCAL: expected $RUNTIME_X64_NUPKG_SHA256, got $_x64sum"
        fi
        rm -rf "$X64_BCL_PACK"
        mkdir -p "$X64_BCL_PACK"
        python3 - "$X64_RUNTIME_NUPKG_LOCAL" "$X64_BCL_PACK" <<'PYX64'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PYX64
        log "laid out x64 BCL runtime pack from $X64_RUNTIME_NUPKG_LOCAL"
    elif [ ! -f "$X64_BCL_PACK/runtimes/openharmony-x64/native/libcoreclr.so" ]; then
        die "missing openharmony-x64 BCL runtime pack payload under $X64_BCL_PACK; set RUNTIME_X64_NUPKG (or OPENHARMONY_X64_RUNTIME_NUPKG)"
    fi
    python3 "$W/scripts/mirror-aspnetcore-pack-x64.py" \
        "$W/packs/Microsoft.AspNetCore.App.Runtime.openharmony-arm64/$NEW_RUNTIME_VERSION" \
        "$W/packs/Microsoft.AspNetCore.App.Runtime.openharmony-x64/$NEW_RUNTIME_VERSION" \
        || die "failed to derive the openharmony-x64 ASP.NET Core runtime pack"
fi

log "patching the Sdk pack framework versions"
python3 - "$W/packs/Microsoft.OpenHarmony.Sdk/$NEW_SDK_PACK" "$OLD_INTERNAL_VERSION" "$NEW_INTERNAL_PACK" "$NEW_RUNTIME_VERSION" "$NEW_ASPNETCORE_REF_VERSION" <<'PY'
import pathlib, sys
root = pathlib.Path(sys.argv[1])
old_internal, new_internal, new_runtime, new_aspnetcore_ref = sys.argv[2:6]
platform = root / "targets" / "OpenHarmony.PlatformItems.targets"
text = platform.read_text(encoding="utf-8")
# Idempotent: the source Sdk pack may already carry the target 11.0.x runtime
# version (the 1.0.3 pack is already pinned to 11.0.2), so replace every known
# servicing token and skip a no-op instead of failing on it.
replacements = []
for token in ("DefaultRuntimeFrameworkVersion", "LatestRuntimeFrameworkVersion"):
    for old in ("11.0.0", "11.0.1", "11.0.2"):
        replacements.append((f'{token}="{old}"', f'{token}="{new_runtime}"'))
for old in ("11.0.0", "11.0.1", "11.0.2"):
    replacements.append((f'TargetingPackVersion="{old}"', f'TargetingPackVersion="{new_aspnetcore_ref}"'))
for token in ("DefaultRuntimeFrameworkVersion", "LatestRuntimeFrameworkVersion", "TargetingPackVersion"):
    replacements.append((f'{token}="{old_internal}"', f'{token}="{new_internal}"'))

for old, new in replacements:
    if old == new:
        continue
    text = text.replace(old, new)
platform.write_text(text, encoding="utf-8")
print(f"patched {platform}")
PY

log "patching the workload manifest"
python3 - "$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json" \
    "$NEW_WORKLOAD_VERSION" "$NEW_SDK_PACK" "$NEW_INTERNAL_PACK" "$NEW_RUNTIME_VERSION" <<'PY'
import json, os, sys
path, workload_version, sdk_pack, internal_pack, runtime_version = sys.argv[1:6]
with open(path, encoding="utf-8") as f:
    manifest = json.load(f)
manifest["version"] = workload_version
manifest["packs"]["Microsoft.OpenHarmony.Sdk"]["version"] = sdk_pack
for pack in (
    "Microsoft.OpenHarmony.Ref.20.0",
    "Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64",
    "Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64",
    "Microsoft.OpenHarmony.Ref.26.0",
    "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64",
):
    if pack in manifest["packs"]:
        manifest["packs"][pack]["version"] = internal_pack
for pack in (
    "Microsoft.NETCore.App.Runtime.openharmony-arm64",
    "Microsoft.NETCore.App.Runtime.openharmony-x64",
    "Microsoft.AspNetCore.App.Runtime.openharmony-arm64",
    "Microsoft.AspNetCore.App.Runtime.openharmony-x64",
):
    if pack in manifest["packs"]:
        manifest["packs"][pack]["version"] = runtime_version
with open(path, "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2)
    f.write("\n")
print(f"patched {path}")

# Keep WorkloadDependencies.json's workload version in sync with the manifest.
deps_path = path.replace("WorkloadManifest.json", "WorkloadDependencies.json")
if os.path.isfile(deps_path):
    with open(deps_path, encoding="utf-8") as f:
        deps = json.load(f)
    entry = deps.get("microsoft.net.sdk.openharmony", {})
    if isinstance(entry.get("workload"), dict):
        entry["workload"]["version"] = workload_version
    with open(deps_path, "w", encoding="utf-8") as f:
        json.dump(deps, f, indent=2)
        f.write("\n")
    print(f"patched {deps_path}")
PY

if [ -d "$W/packs/Microsoft.OpenHarmony.Sdk/$NEW_SDK_PACK/targets" ]; then
    log "regenerating BundledVersions from the updated manifest"
    SDK_BAND="$BAND" sh "$W/scripts/generate-bundled-versions.sh"
fi

log "servicing pack layout ready"
