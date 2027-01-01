#!/bin/sh
# Pack the x86_64 OpenHarmony workload inputs into the deterministic
# ohos-x64-workload-assets-<set>.tar.gz archive consumed by
# scripts/fetch-x64-workload-assets.sh.
#
# The archive carries:
#   hosts/x86_64/libopenharmonyhost.so
#   Microsoft.NETCore.App.Runtime.openharmony-x64.<version>.nupkg
#   SHA256SUMS
#
# The inputs are validated (x86_64 ELF host with .codesign, x64 BCL nupkg with
# libcoreclr, fixed HTTP/3 System.Net.Http.dll and OpenSSL 3.5.10 shim) and the
# resulting tarball is deterministic (fixed tar/gzip mtime and ownership), so
# the tarball digest can be pinned before publication. This script does not
# publish or upload anything.
#
# Usage:
#   X64_HOST_SO=<host.so> \
#   OPENHARMONY_X64_RUNTIME_NUPKG=<x64 bcl nupkg> \
#   sh scripts/pack-x64-workload-assets.sh
#
# Env:
#   X64_ASSET_SET             archive set suffix (default 2)
#   X64_ASSETS_OUT            output directory (default <repo>/dist/x64-workload-assets-<set>)
#   X64_HOST_SO               x86_64 libopenharmonyhost.so (default active Sdk pack path)
#   X64_HOST_SHA256           optional expected host SHA-256
#   OPENHARMONY_X64_RUNTIME_NUPKG  x64 BCL nupkg (default .feed/<manifest version>.nupkg)
#   OPENHARMONY_X64_RUNTIME_SHA256 optional expected nupkg SHA-256
#   SDK_BAND                  workload manifest band (default 12.0.100)
set -eu
W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-12.0.100}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
SET="${X64_ASSET_SET:-2}"
OUT="${X64_ASSETS_OUT:-$W/dist/x64-workload-assets-$SET}"
[ -f "$MANIFEST" ] || { echo "pack-x64-workload-assets: manifest not found: $MANIFEST" >&2; exit 1; }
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
    echo "pack-x64-workload-assets: manifest $BAND does not pin the x64 workload packs" >&2
    exit 1
}
HOST_SO="${X64_HOST_SO:-$W/packs/Microsoft.OpenHarmony.Sdk/$SDK_VER/hosts/x86_64/libopenharmonyhost.so}"
NUPKG_NAME="Microsoft.NETCore.App.Runtime.openharmony-x64.$BCL_VER.nupkg"
NUPKG="${OPENHARMONY_X64_RUNTIME_NUPKG:-$W/.feed/$NUPKG_NAME}"
[ -f "$HOST_SO" ] || { echo "pack-x64-workload-assets: host not found: $HOST_SO (set X64_HOST_SO)" >&2; exit 1; }
[ -f "$NUPKG" ] || { echo "pack-x64-workload-assets: x64 BCL nupkg not found: $NUPKG (set OPENHARMONY_X64_RUNTIME_NUPKG)" >&2; exit 1; }

DIGEST="$(python3 - "$HOST_SO" "$NUPKG" "$NUPKG_NAME" "$BCL_VER" "${X64_HOST_SHA256:-}" "${OPENHARMONY_X64_RUNTIME_SHA256:-}" <<'PY'
import hashlib, os, sys, zipfile

host_path, nupkg_path, nupkg_name, bcl_ver, want_host, want_nupkg = sys.argv[1:7]

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def elf_header(data, label):
    if len(data) < 64 or data[:4] != b"\x7fELF":
        raise SystemExit(f"{label}: not an ELF file")
    if data[4] != 2 or data[5] != 1:
        raise SystemExit(f"{label}: expected ELF64 little-endian")
    machine = int.from_bytes(data[18:20], "little")
    etype = int.from_bytes(data[16:18], "little")
    if machine != 62:
        raise SystemExit(f"{label}: expected EM_X86_64 (62), got {machine}")
    return etype

host = open(host_path, "rb").read()
etype = elf_header(host, host_path)
if etype != 3:
    raise SystemExit(f"{host_path}: expected ET_DYN host shared object, got e_type={etype}")
if b".codesign" not in host:
    raise SystemExit(f"{host_path}: missing .codesign section marker (not signed?)")
host_sha = hashlib.sha256(host).hexdigest()
if want_host and host_sha != want_host:
    raise SystemExit(f"{host_path}: sha256 mismatch (expected {want_host}, got {host_sha})")

nupkg_sha = sha256_file(nupkg_path)
if want_nupkg and nupkg_sha != want_nupkg:
    raise SystemExit(f"{nupkg_path}: sha256 mismatch (expected {want_nupkg}, got {nupkg_sha})")
try:
    with zipfile.ZipFile(nupkg_path) as z:
        names = z.namelist()
        nuspec = [n for n in names if n.endswith(".nuspec")]
        if len(nuspec) != 1 or f"<id>Microsoft.NETCore.App.Runtime.openharmony-x64</id>" not in z.read(nuspec[0]).decode("utf-8", "replace"):
            raise SystemExit(f"{nupkg_path}: unexpected/missing nuspec id")
        if f"<version>{bcl_ver}</version>" not in z.read(nuspec[0]).decode("utf-8", "replace"):
            raise SystemExit(f"{nupkg_path}: nuspec version does not match manifest {bcl_ver}")
        core = [n for n in names if n.endswith("/native/libcoreclr.so")]
        if len(core) != 1 or not core[0].startswith("runtimes/openharmony-x64/"):
            raise SystemExit(f"{nupkg_path}: missing openharmony-x64 libcoreclr.so")
        elf_header(z.read(core[0]), f"{nupkg_path}:{core[0]}")
        http = [n for n in names if n.endswith("/lib/net12.0/System.Net.Http.dll")]
        if len(http) != 1 or b"TrySendUsingHttp3Async" not in z.read(http[0]):
            raise SystemExit(f"{nupkg_path}: System.Net.Http.dll is missing the HTTP/3 client path (trimmed pack?)")
        shim = [n for n in names if n.endswith("/native/libSystem.Security.Cryptography.Native.OpenSsl.so")]
        if len(shim) != 1:
            raise SystemExit(f"{nupkg_path}: missing shared OpenSSL crypto shim")
        elf_header(z.read(shim[0]), f"{nupkg_path}:{shim[0]}")
        if b"OpenSSL 3.5.10" not in z.read(shim[0]):
            raise SystemExit(f"{nupkg_path}: shared crypto shim is not OpenSSL 3.5.10 LTS")
except zipfile.BadZipFile as exc:
    raise SystemExit(f"{nupkg_path}: invalid nupkg: {exc}")
print(host_sha, nupkg_sha)
PY
)"
HOST_SHA="$(printf '%s\n' "$DIGEST" | awk '{print $1}')"
BCL_SHA="$(printf '%s\n' "$DIGEST" | awk '{print $2}')"

rm -rf "$OUT"
mkdir -p "$OUT"
TOP="ohos-x64-workload-assets-$SET"
python3 - "$OUT" "$TOP" "$HOST_SO" "$NUPKG" "$NUPKG_NAME" "$HOST_SHA" "$BCL_SHA" "$SDK_VER" "$BCL_VER" <<'PY'
import gzip, hashlib, io, os, sys, tarfile

out_dir, top, host_path, nupkg_path, nupkg_name, host_sha, bcl_sha, sdk_ver, bcl_ver = sys.argv[1:10]

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

readme = (
    "OpenHarmony x86_64 workload asset bundle\n"
    f"Sdk pack version: {sdk_ver}\n"
    f"Microsoft.NETCore.App.Runtime.openharmony-x64 version: {bcl_ver}\n\n"
    "Files:\n"
    "  hosts/x86_64/libopenharmonyhost.so\n"
    f"  {nupkg_name}\n\n"
    "This archive is a feasibility/workload input for x86_64/API 23+ builds; it is not\n"
    "a standalone release and does not replace the arm64 primary line. Verify with\n"
    "SHA256SUMS and the pinned digests in ohos-workload scripts/fetch-x64-workload-assets.sh.\n"
).encode()
sums = (
    f"{host_sha}  hosts/x86_64/libopenharmonyhost.so\n"
    f"{bcl_sha}  {nupkg_name}\n"
).encode()

files = {
    f"{top}/README.txt": readme,
    f"{top}/SHA256SUMS": sums,
}
# Read the larger payloads directly while streaming the deterministic tar.
payloads = [
    (f"{top}/hosts/x86_64/libopenharmonyhost.so", host_path, host_sha),
    (f"{top}/{nupkg_name}", nupkg_path, bcl_sha),
]
tar_path = os.path.join(out_dir, f"{top}.tar.gz")
with open(tar_path, "wb") as raw:
    with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0, compresslevel=9) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
            def add_bytes(name, data):
                ti = tarfile.TarInfo(name)
                ti.size = len(data)
                ti.mtime = 0
                ti.uid = ti.gid = 0
                ti.uname = ti.gname = ""
                ti.mode = 0o755 if name.endswith((".sh", "createdump")) else 0o644
                tar.addfile(ti, io.BytesIO(data))
            for name in sorted(files):
                add_bytes(name, files[name])
            for name, src, expected in payloads:
                actual = sha256_file(src)
                if actual != expected:
                    raise SystemExit(f"{src}: source changed while packing")
                ti = tarfile.TarInfo(name)
                ti.size = os.path.getsize(src)
                ti.mtime = 0
                ti.uid = ti.gid = 0
                ti.uname = ti.gname = ""
                ti.mode = 0o644
                with open(src, "rb") as f:
                    tar.addfile(ti, f)
print(f"TARBALL={tar_path}")
print(f"TARBALL_SHA256={sha256_file(tar_path)}")
print(f"HOST_SHA256={host_sha}")
print(f"BCL_SHA256={bcl_sha}")
PY
ls -l "$OUT/$TOP.tar.gz"
echo "Use with: sh scripts/pack-x64-workload-assets.sh (local) or publish $TOP.tar.gz and set OPENHARMONY_X64_WORKLOAD_ASSET_URL/SHA256"
