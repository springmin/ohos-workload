#!/bin/sh
# Produces a self-contained OpenHarmony workload bundle:
#   dist/openharmony-workload-<version>.tar.gz
#     manifests/microsoft.net.sdk.openharmony/...
#     feed/*.nupkg
#     install-ohos-workload.sh
#     README.md
# Usage: scripts/pack-workload-bundle.sh [output-dir]
set -e

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
warn() { printf '[%s] WARN: %s\n' "$(date '+%H:%M:%S')" "$*" >&2; }

W="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$W/dist}"
BAND="${SDK_BAND:-11.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
VER="$(python3 -c "import json;print(json.load(open('$MANIFEST'))['version'])")"
SDKVER="$(python3 -c "import json;print(json.load(open('$MANIFEST'))['packs']['Microsoft.OpenHarmony.Sdk']['version'])")"
NAME="openharmony-workload-$VER"
STAGE="$OUT/$NAME"

# ICU binaries/data are untracked in git. Fail closed instead of emitting a bundle whose Sdk
# pack only carries the manifest.txt files: the SDK tarball gate rejects such a bundle.
log "== verifying materialized ICU assets (Sdk pack $SDKVER) =="
if python3 - "$MANIFEST" <<'PY'
import json, sys
packs = json.load(open(sys.argv[1], encoding="utf-8")).get("packs", {})
sys.exit(0 if "Microsoft.NETCore.App.Runtime.openharmony-x64" in packs else 1)
PY
then
    ICU_REQUIRE_X64=1 sh "$W/scripts/sync-icu-assets.sh" --check || {
        echo "pack-workload-bundle: arm64 and x86_64 ICU assets for Sdk pack $SDKVER are missing or stale; run scripts/sync-icu-assets.sh with ICU_ASSET_ROOT=<arm64-assets> ICU_X64_ASSET_ROOT=<x64-assets> ICU_REQUIRE_X64=1 before packing" >&2
        exit 1
    }
else
    sh "$W/scripts/sync-icu-assets.sh" --check || {
        echo "pack-workload-bundle: ICU assets for Sdk pack $SDKVER are missing or stale; run scripts/sync-icu-assets.sh with ICU_ASSET_ROOT=<assets> before packing" >&2
        exit 1
    }
fi

log "== packing the workload feed =="
# Drop nupkgs from a previous version so the bundle cannot carry stale pack versions.
if [ -d "$W/.feed" ]; then rm -f "$W/.feed"/*.nupkg; fi
sh "$W/scripts/pack-local-workload.sh" "$W/.feed"

log "== assembling $NAME =="
rm -rf "$STAGE"
mkdir -p "$STAGE/feed" "$STAGE/manifests"
cp -r "$W/manifests/$BAND/microsoft.net.sdk.openharmony" "$STAGE/manifests/"
cp "$W/.feed"/*.nupkg "$STAGE/feed/"
cp "$W/templates/install-ohos-workload.sh" "$STAGE/"
chmod +x "$STAGE/install-ohos-workload.sh"
cat > "$STAGE/README.md" <<'MD'
# OpenHarmony platform workload bundle

Contents:
- `manifests/microsoft.net.sdk.openharmony/` — the workload manifest (workload ids + packs)
- `feed/*.nupkg` — the workload packs (Sdk/Ref/Runtime + the BCL runtime pack alias).
  The Sdk pack also carries the prebuilt ArkTS shells (`templates/ets/modules.abc`
  headless and `templates/ets/modules.ui.abc` UI) and the native host
  (`hosts/arm64-v8a/libopenharmonyhost.so`; x64 bands also carry
  `hosts/x86_64/libopenharmonyhost.so`, self-signed with the SDK's ElfSigner).
- `install-ohos-workload.sh` — installer

Install into a .NET SDK root:

```sh
./install-ohos-workload.sh                 # uses `dotnet` from PATH
./install-ohos-workload.sh --dry-run       # show what would happen
./install-ohos-workload.sh --dotnet ~/.dotnet/dotnet .
```

Afterwards `net11.0-openharmony<api>` projects build and publish without any
`DOTNETSDK_WORKLOAD_*` environment variables.

## UI builds

`-p:OpenHarmonyUIPage=pages/Index` selects the prebuilt UI shell automatically (an ArkUI
page with an `XComponent` surface + `ContentSlot`, compiled with the official ArkTS
toolchain). Supply your own shell with
`-p:OpenHarmonyArktsModulesAbc=<path to modules.abc>`
(see `scripts/build-arkts-shell.sh` in the workload repo to rebuild it without DevEco).

At runtime the shell starts the managed app, forwards lifecycle events and hands over:
- `OpenHarmonyBridge.NodeContent` — native ArkUI nodes attached by managed code,
- `OpenHarmonyBridge.SurfaceChanged` — the `OHNativeWindow*` (XComponent surface) for the
  managed renderer (Skia/MAUI).

## Signing

- ELF binaries/libraries: the SDK's own algorithm (ElfSigner / `selfsign`).
- The `.hap`: `templates/scripts/sign-hap.sh` (POSIX) or `sign-hap.ps1` (Windows), both
  driven automatically by `dotnet publish -p:OpenHarmonyHapPackage=true`.
MD

log "== creating the tarball =="
mkdir -p "$OUT"
tar -czf "$OUT/$NAME.tar.gz" -C "$OUT" "$NAME"
ls -l "$OUT/$NAME.tar.gz"
