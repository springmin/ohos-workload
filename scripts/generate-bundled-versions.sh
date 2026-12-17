#!/bin/sh
# Generates packs/Microsoft.OpenHarmony.Sdk/<sdk-version>/targets/OpenHarmony.BundledVersions.targets
# from the workload manifest, so pack/SDK/runtime versions have a single source of truth.
#
# Usage: scripts/generate-bundled-versions.sh [--check]
# Env:   SDK_BAND=<band> (default 11.0.100)
#        OPENHARMONY_SDK_PACK_VERSION=<ver> override the SDK pack version
#        OPENHARMONY_ILLINK_PACK_VERSION=<ver> override ILLink package version
#        OPENHARMONY_ASPNETCORE_TARGETING_PACK_VERSION=<ver> override AspNetCore targeting pack
set -eu

W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-11.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
CHECK=0
[ "${1:-}" = "--check" ] && CHECK=1

[ -f "$MANIFEST" ] || { echo "manifest not found: $MANIFEST" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "python3 is required" >&2; exit 1; }

python3 - "$W" "$MANIFEST" "$CHECK" <<'PY'
import json, os, sys
w, manifest_path, check = sys.argv[1], sys.argv[2], int(sys.argv[3])
manifest = json.load(open(manifest_path))
packs = manifest.get("packs", {})
def version(pack_id, required=True):
    entry = packs.get(pack_id)
    if not entry or not entry.get("version"):
        if required:
            raise SystemExit("manifest has no pack version for " + pack_id)
        return ""
    return entry["version"]

sdk_version = os.environ.get("OPENHARMONY_SDK_PACK_VERSION") or version("Microsoft.OpenHarmony.Sdk")
netcore = version("Microsoft.NETCore.App.Runtime.openharmony-arm64")
aspnet = version("Microsoft.AspNetCore.App.Runtime.openharmony-arm64")
aspnet_targeting = os.environ.get("OPENHARMONY_ASPNETCORE_TARGETING_PACK_VERSION")
if not aspnet_targeting:
    parts = aspnet.split(".")
    if len(parts) < 3:
        raise SystemExit("cannot derive AspNetCore targeting pack version from " + aspnet)
    aspnet_targeting = ".".join(parts[:2] + ["0"])
illink = os.environ.get("OPENHARMONY_ILLINK_PACK_VERSION") or netcore
tokens = {
    "OPENHARMONY_SDK_PACK_VERSION": sdk_version,
    "OPENHARMONY_REF_20_VERSION": version("Microsoft.OpenHarmony.Ref.20.0"),
    "OPENHARMONY_REF_26_VERSION": version("Microsoft.OpenHarmony.Ref.26.0"),
    "OPENHARMONY_RUNTIME_20_VERSION": version("Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64"),
    "OPENHARMONY_RUNTIME_26_VERSION": version("Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64"),
    "OPENHARMONY_NETCORE_RUNTIME_VERSION": netcore,
    "OPENHARMONY_ASPNETCORE_TARGETING_PACK_VERSION": aspnet_targeting,
    "OPENHARMONY_ASPNETCORE_RUNTIME_VERSION": aspnet,
    "OPENHARMONY_ILLINK_PACK_VERSION": illink,
}
pack_dir = os.path.join(w, "packs", "Microsoft.OpenHarmony.Sdk", sdk_version, "targets")
source = os.path.join(pack_dir, "OpenHarmony.BundledVersions.in.targets")
if not os.path.isfile(source):
    # A release branch may keep the source Sdk pack at an older directory until the bundle
    # workflow copies it to the manifest version; fall back to the newest pack carrying the
    # BundledVersions template.
    sdk_root = os.path.join(w, "packs", "Microsoft.OpenHarmony.Sdk")
    candidates = [d for d in os.listdir(sdk_root)
                  if os.path.isfile(os.path.join(sdk_root, d, "targets", "OpenHarmony.BundledVersions.in.targets"))]
    if not candidates:
        raise SystemExit("BundledVersions template not found under " + sdk_root)
    candidates.sort(key=lambda x: [int(p) if p.isdigit() else p for p in x.replace('-', '.').split('.')])
    sdk_version = candidates[-1]
    pack_dir = os.path.join(sdk_root, sdk_version, "targets")
    source = os.path.join(pack_dir, "OpenHarmony.BundledVersions.in.targets")
output = os.path.join(pack_dir, "OpenHarmony.BundledVersions.targets")
text = open(source, encoding="utf-8").read()
for key, value in tokens.items():
    text = text.replace("@" + key + "@", value)
if "@" in text.split("-->", 1)[-1]:
    leftovers = [t for t in text.split() if t.startswith("@") or t.endswith("@")]
    if leftovers:
        raise SystemExit("unreplaced tokens in BundledVersions: " + " ".join(leftovers))
if check:
    if not os.path.isfile(output):
        raise SystemExit("missing generated " + output + " (run scripts/generate-bundled-versions.sh)")
    if open(output, encoding="utf-8").read() != text:
        raise SystemExit("BundledVersions drift in " + output + " (run scripts/generate-bundled-versions.sh)")
    print("   BundledVersions OK: " + output)
else:
    open(output, "w", encoding="utf-8").write(text)
    print("   BundledVersions generated: " + output)
PY
