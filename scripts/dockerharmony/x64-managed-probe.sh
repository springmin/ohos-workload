#!/bin/sh
# x64 OpenHarmony managed userland validation for DockerHarmony amd64 containers.
#
# Detects openharmony-x64 runtime packs in the workload bundle. Once those packs and
# an OpenHarmony x64 minimal SDK tarball (dotnet muxer + hostfxr) are available,
# runs the same loader/CLI/TZDIR/trust probes as the arm64 API 20/23/26 matrix
# inside the amd64 container. Otherwise prints an explicit pending status and exits 0.
set -eu

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BASE=""
WORKLOAD_DIR=""
MINIMAL_SDK_URL=""
MINIMAL_SDK_SHA256=""
ICU_DIR=""
IMAGE="${X64_IMAGE:-ghcr.io/hqzing/dockerharmony:main}"
DOTNET="${DOTNET:-dotnet}"

while [ $# -gt 0 ]; do
    case "$1" in
        --base) shift; BASE="${1:-}" ;;
        --workload-dir) shift; WORKLOAD_DIR="${1:-}" ;;
        --minimal-sdk-url) shift; MINIMAL_SDK_URL="${1:-}" ;;
        --minimal-sdk-sha256) shift; MINIMAL_SDK_SHA256="${1:-}" ;;
        --icu-dir) shift; ICU_DIR="${1:-}" ;;
        --image) shift; IMAGE="${1:-}" ;;
        -h|--help)
            sed -n '1,12p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *) echo "unknown argument: $1" >&2; exit 2 ;;
    esac
    shift
done

if [ -z "$BASE" ] || [ -z "$WORKLOAD_DIR" ]; then
    echo "usage: $0 --base <work-dir> --workload-dir <bundle-dir> [--minimal-sdk-url URL] [--minimal-sdk-sha256 SHA] [--icu-dir DIR] [--image IMAGE]" >&2
    exit 2
fi
if [ ! -d "$WORKLOAD_DIR/feed" ]; then
    echo "x64-managed-probe: workload bundle feed not found under $WORKLOAD_DIR" >&2
    exit 2
fi

FEED="$WORKLOAD_DIR/feed"
CORE_PACK="$(find "$FEED" -maxdepth 1 -type f -name 'Microsoft.NETCore.App.Runtime.openharmony-x64.*.nupkg' ! -name '*.symbols.nupkg' | sort -V | tail -1)"
OH_PACK="$(find "$FEED" -maxdepth 1 -type f -name 'Microsoft.OpenHarmony.Runtime.*.openharmony-x64.*.nupkg' ! -name '*.symbols.nupkg' | sort -V | tail -1)"

if [ -z "$CORE_PACK" ] || [ -z "$OH_PACK" ]; then
    echo "X64_MANAGED_PENDING runtime_pack=absent reason=no_openharmony_x64_runtime_packs_in_workload_bundle"
    echo "X64_MANAGED_SCOPE environment=validated managed=owned_by_future_x64_pack"
    exit 0
fi
echo "x64-managed-probe: core pack: $CORE_PACK"
echo "x64-managed-probe: OpenHarmony pack: $OH_PACK"

if [ -z "$MINIMAL_SDK_URL" ]; then
    echo "X64_MANAGED_PENDING runtime_pack=present minimal_sdk_x64=absent reason=supply_x64_minimal_sdk_url"
    echo "X64_MANAGED_SCOPE environment=validated managed=runtime_pack_present_minimal_sdk_pending"
    exit 0
fi

X="$BASE/x64-managed"
rm -rf "$X"
mkdir -p "$X/runtime" "$X/icu74" "$X/muxroot" "$X/muxroot-clean" "$X/loader" \
    "$X/probe-out" "$X/trustprobe-out" "$X/trust-probe/work" "$X/trust-probe/certs" \
    "$X/trust-probe/systemdir" "$X/trust-probe/script" "$X/minimal-sdk"

CORE_VER="$(basename "$CORE_PACK" .nupkg)"
CORE_VER="${CORE_VER#Microsoft.NETCore.App.Runtime.openharmony-x64.}"
OH_VER="$(basename "$OH_PACK" .nupkg)"
OH_VER="$(printf '%s' "$OH_VER" | sed -E 's/^Microsoft\.OpenHarmony\.Runtime\.[0-9.]+\.openharmony-x64\.//')"
echo "x64-managed-probe: core_version=$CORE_VER oh_version=$OH_VER"

# ICU 74 assets (API >= 23 band) from the workload Sdk pack. The arm64 assets sit at
# the release root; the x64 assets are under x86_64/. Select the x86_64 directory
# explicitly instead of relying on zip entry order when flattening into one directory.
python3 - "$WORKLOAD_DIR" "$X/icu74" <<'PY'
import pathlib, struct, sys, zipfile
bundle, dest = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
feed = bundle / 'feed'
sdk = [p for p in feed.glob('Microsoft.OpenHarmony.Sdk.*.nupkg') if not p.name.endswith('.symbols.nupkg')]
assert len(sdk) == 1, sdk
with zipfile.ZipFile(sdk[0]) as z:
    prefix = 'icu/OpenHarmony-v6.1-Release/x86_64/'
    members = [n for n in z.namelist()
               if n.startswith(prefix) and '/' not in n[len(prefix):] and not n.endswith('/')]
    assert members, 'no x86_64 ICU 74 assets in Sdk pack'
    for n in members:
        data = z.read(n)
        if n.endswith('.so') and not n.endswith('libicudata.so.74'):
            assert data[:4] == b'\x7fELF', n
            machine = struct.unpack_from('<H', data, 18)[0]
            assert machine == 62, f'{n}: ELF machine {machine} is not x86-64'
        (dest / pathlib.Path(n).name).write_bytes(data)
print('extracted x86_64 ICU 74 assets into', dest, sorted(pathlib.Path(n).name for n in members))
PY

if [ -n "$ICU_DIR" ]; then
    [ -d "$ICU_DIR" ] || { echo "x64-managed-probe: --icu-dir not found: $ICU_DIR" >&2; exit 2; }
    # Replace the arm64 Sdk-pack libraries with the x86_64 OpenHarmony-style ICU
    # build; keep the arch-neutral icudt74l.dat extracted above.
    cp -a "$ICU_DIR"/*.so* "$X/icu74"/
    python3 - "$X/icu74" <<'PY'
import pathlib, struct, sys
dest = pathlib.Path(sys.argv[1])
for name in ('libhmicuuc.z.so', 'libhmicui18n.z.so'):
    p = dest / name
    data = p.read_bytes()
    assert data[:4] == b'\x7fELF', p
    machine = struct.unpack_from('<H', data, 18)[0]
    assert machine == 62, f'{p}: ELF machine {machine} is not x86-64'
    print(f'{p}: x86-64 ELF OK')
PY
fi

python3 - "$CORE_PACK" "$OH_PACK" "$X/runtime" <<'PY'
import pathlib, sys, zipfile
core, oh, out = map(pathlib.Path, sys.argv[1:4])
def extract(pack, prefixes):
    with zipfile.ZipFile(pack) as z:
        for n in z.namelist():
            if n.endswith('/'):
                continue
            if any(n.startswith(prefix) for prefix in prefixes):
                (out / pathlib.Path(n).name).write_bytes(z.read(n))
extract(core, ['runtimes/openharmony-x64/lib/net12.0/', 'runtimes/openharmony-x64/native/'])
extract(oh, ['runtimes/openharmony-x64/lib/net12.0/'])
print('extracted x64 runtime pack assets into', out)
PY
# Make the ICU libraries and their direct dependencies resolvable from the
# self-contained runtime directory (CLI and trust-probe load from here).
cp -a "$X/icu74"/*.so* "$X/runtime"/

# Minimal x64 SDK: muxer + hostfxr only.
if ! curl -fsSL --retry 3 --connect-timeout 20 -o "$X/minimal-sdk.tar.gz" "$MINIMAL_SDK_URL"; then
    echo "x64-managed-probe: failed to download minimal SDK from $MINIMAL_SDK_URL" >&2
    exit 1
fi
if [ -n "$MINIMAL_SDK_SHA256" ]; then
    echo "$MINIMAL_SDK_SHA256  $X/minimal-sdk.tar.gz" | sha256sum -c -
fi
tar -xzf "$X/minimal-sdk.tar.gz" -C "$X/minimal-sdk"
MUXER="$(find "$X/minimal-sdk" -type f -name dotnet -perm -u+x | head -1)"
FXR="$(find "$X/minimal-sdk" -type f -path '*/host/fxr/*/libhostfxr.so' | head -1)"
if [ -z "$MUXER" ] || [ -z "$FXR" ]; then
    echo "x64-managed-probe: minimal SDK tarball lacks dotnet muxer or libhostfxr.so" >&2
    exit 1
fi
FXR_VER="$(basename "$(dirname "$FXR")")"
mkdir -p "$X/muxroot-clean/host/fxr/$FXR_VER"
cp "$MUXER" "$X/muxroot-clean/dotnet"
cp "$FXR" "$X/muxroot-clean/host/fxr/$FXR_VER/libhostfxr.so"
chmod +x "$X/muxroot-clean/dotnet"

"$DOTNET" publish "$ROOT/scripts/dockerharmony/probe/Probe.csproj" -c Release -o "$X/probe-out" \
    --nologo -p:NuGetAudit=false
cp "$X/probe-out/globprobe.dll" "$X/runtime/globprobe.dll"
"$DOTNET" publish "$ROOT/test/trust-probe/container/Container.csproj" -c Release -o "$X/trustprobe-out" \
    --nologo -p:NuGetAudit=false
cp "$X/trustprobe-out/trustprobe.dll" "$X/trust-probe/work/trustprobe.dll"
cp "$ROOT/test/trust-probe/certs/custom-root.pem" "$X/trust-probe/certs/custom-root.pem"
cp "$ROOT/test/trust-probe/certs/system-root.pem" "$X/trust-probe/systemdir/system-root.pem"
CERT_HASH="$(openssl x509 -in "$X/trust-probe/systemdir/system-root.pem" -hash -noout)"
ln -s system-root.pem "$X/trust-probe/systemdir/$CERT_HASH.0"
cp "$ROOT/test/trust-probe/run-container-cases.sh" "$X/trust-probe/script/run-cases.sh"

cat > "$X/runtime/globprobe.runtimeconfig.json" <<JSON
{
  "runtimeOptions": {
    "tfm": "net12.0",
    "includedFrameworks": [
      { "name": "Microsoft.NETCore.App", "version": "$CORE_VER" },
      { "name": "Microsoft.OpenHarmony", "version": "$OH_VER" }
    ],
    "configProperties": {
      "System.GC.Concurrent": false,
      "System.GC.Server": false,
      "System.Reflection.Metadata.MetadataUpdater.IsSupported": false,
      "System.Runtime.Serialization.EnableUnsafeBinaryFormatterSerialization": false
    }
  }
}
JSON
cat > "$X/trust-probe/work/trustprobe.runtimeconfig.json" <<JSON
{
  "runtimeOptions": {
    "tfm": "net12.0",
    "includedFrameworks": [
      { "name": "Microsoft.NETCore.App", "version": "$CORE_VER" },
      { "name": "Microsoft.OpenHarmony", "version": "$OH_VER" }
    ],
    "configProperties": {
      "System.GC.Concurrent": false,
      "System.GC.Server": false,
      "System.Reflection.Metadata.MetadataUpdater.IsSupported": false,
      "System.Runtime.Serialization.EnableUnsafeBinaryFormatterSerialization": false
    }
  }
}
JSON

# Dynamic musl loader probe (static musl has no dlopen support).
musl-gcc -O2 -o "$X/loader/loader-probe" "$ROOT/scripts/dockerharmony/loader-probe.c"

docker pull --platform linux/amd64 "$IMAGE"
IMAGE_ID="$(docker image inspect --format '{{.Id}}' "$IMAGE")"
echo "X64_MANAGED_IMAGE image=$IMAGE id=$IMAGE_ID"
docker run --rm --platform linux/amd64 "$IMAGE" sh -c 'uname -m' | grep -Fx 'x86_64'

run_loader() {
    mode="$1"
    set +e
    output="$(docker run --rm --network host --platform linux/amd64 \
        -v "$X/runtime:/work:ro" \
        -v "$X/icu74:/icu:ro" \
        -v "$X/loader:/probe:ro" \
        "$IMAGE" \
        sh -c "mkdir -p /lib64; cp -a /icu/*.so* /lib64/; ICU_DATA=/icu LD_LIBRARY_PATH=/lib64 /probe/loader-probe ${mode} /work/libSystem.Globalization.Native.so /lib64 libhmicuuc.z.so" 2>&1)"
    rc=$?
    set -e
    echo "$output"
    if [ "$rc" -ne 0 ]; then
        echo "x64-managed-probe: loader-probe mode=$mode exited $rc" >&2
        exit "$rc"
    fi
    echo "$output" | grep -F "RESULT mode=${mode} LoadICU=1 ICUVersion=74.2.0.0 "
    echo "$output" | grep -F "u_strlen=2 ucol_clone=1"
}
run_loader direct
run_loader preload

set +e
CLI_OUT="$(docker run --rm --network host --platform linux/amd64 \
    -v "$X/runtime:/work:ro" \
    -v "$X/icu74:/icu:ro" \
    -v "$X/muxroot-clean:/muxroot:ro" \
    -v "/usr/share/zoneinfo:/tz:ro" \
    "$IMAGE" \
    sh -c 'mkdir -p /lib64; cp -a /icu/*.so* /lib64/ 2>/dev/null || true; LANG=en_US.UTF-8 ICU_DATA=/icu TZDIR=/tz DOTNET_ROOT=/work LD_LIBRARY_PATH=/work:/lib64 /muxroot/dotnet /work/globprobe.dll' 2>&1)"
CLI_RC=$?
set -e
echo "$CLI_OUT"
if [ "$CLI_RC" -ne 0 ]; then
    echo "x64-managed-probe: globprobe exited $CLI_RC" >&2
    exit "$CLI_RC"
fi
echo "$CLI_OUT" | grep -F 'GLOBPROBE ' | grep -F 'invariant=False cultures=860 '
echo "$CLI_OUT" | grep -F 'svCmp=1 '
echo "$CLI_OUT" | grep -F 'curEur=True '
echo "$CLI_OUT" | grep -F 'tr=True norm=True idn=xn--mnchen-3ya.example icu_data=/icu'
echo "$CLI_OUT" | grep -F 'TZPROBE tzdir=/tz tzid=Europe/Berlin tzoffset=02:00:00 tzdst=True '

set +e
TRUST_OUT="$(docker run --rm --network host --platform linux/amd64 \
    -v "$X/runtime:/work:ro" \
    -v "$X/icu74:/icu:ro" \
    -v "$X/muxroot-clean:/muxroot:ro" \
    -v "$X/trust-probe:/probe:ro" \
    "$IMAGE" \
    sh /probe/script/run-cases.sh 2>&1)"
TRUST_RC=$?
set -e
echo "$TRUST_OUT"
if [ "$TRUST_RC" -ne 0 ]; then
    echo "x64-managed-probe: trust-probe exited $TRUST_RC" >&2
    exit "$TRUST_RC"
fi
echo "$TRUST_OUT" | grep -F 'TRUST-CASE app passed'
echo "$TRUST_OUT" | grep -F 'TRUST-CASE both passed'

echo "X64_MANAGED_PROBE PASS image=$IMAGE id=$IMAGE_ID"
