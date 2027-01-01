#!/bin/sh
# Offline contract tests for the x86_64 workload asset/bundle tooling:
#   - scripts/pack-x64-workload-assets.sh deterministic archive + input validation
#   - scripts/fetch-x64-workload-assets.sh pinned asset set 2 / override contract
#   - scripts/verify-x64-workload-bundle.sh synthetic bundle pass/fail cases
#   - prepare-packs host staging and bundle workflow CI wiring
set -u
W="$(cd "$(dirname "$0")/.." && pwd)"
CHECKS=0
FAILED=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
check_contains() { if grep -Fq "$2" "$1"; then pass_ "$3"; else fail_ "$3"; fi; }
check_rc() { # expected label actual
    if [ "$3" = "$2" ]; then pass_ "$1"; else fail_ "$1 (rc=$3 expected $2)"; fi
}

PACK="$W/scripts/pack-x64-workload-assets.sh"
FETCH="$W/scripts/fetch-x64-workload-assets.sh"
VERIFY="$W/scripts/verify-x64-workload-bundle.sh"
for f in "$PACK" "$FETCH" "$VERIFY"; do
    if [ -f "$f" ]; then pass_ "file present: $(basename "$f")"; else fail_ "missing file: $f"; fi
    if [ -x "$f" ]; then pass_ "executable: $(basename "$f")"; else fail_ "not executable: $f"; fi
    if sh -n "$f"; then pass_ "shell syntax: $(basename "$f")"; else fail_ "shell syntax: $f"; fi
done
check_contains "$PACK" "TrySendUsingHttp3Async" "asset packer rejects HTTP/3-trimmed BCL packs"
check_contains "$PACK" "OpenSSL 3.5.10" "asset packer checks the OpenSSL 3.5.10 shim marker"
check_contains "$PACK" ".codesign" "asset packer checks the signed x64 host"
check_contains "$PACK" "TARBALL_SHA256" "asset packer prints the deterministic tarball digest"
check_contains "$FETCH" "ci-x64-workload-assets-2/ohos-x64-workload-assets-2.tar.gz" "fetcher pins asset set 2"
check_contains "$FETCH" "60fbd610a33281efcfed47fee6069bb94f5688befcfa12019021a9b5d5578990" "fetcher pins set 2 tarball digest"
check_contains "$FETCH" "466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077" "fetcher pins the synced 1.0.11 host digest"
check_contains "$FETCH" "2d1871424168b0c703f84472dc1ceebf69e72b2f7a88c67fb34b027424a19af0" "fetcher pins the HTTP/3-fixed x64 BCL nupkg digest"
check_contains "$FETCH" "OPENHARMONY_X64_WORKLOAD_ASSET_URL" "fetcher supports local/overridden asset URL"
check_contains "$FETCH" "OPENHARMONY_X64_HOST_SO" "fetcher supports local host+nupkg overrides"
check_contains "$W/scripts/prepare-packs.sh" "X64_HOST_SO" "prepare-packs stages the x64 host from an explicit override"
check_contains "$W/scripts/prepare-packs.sh" "X64_HOST_SHA256" "prepare-packs verifies the x64 host digest when supplied"
check_contains "$W/.github/workflows/ohos-workload-bundle.yml" "verify-x64-workload-bundle.sh" "bundle workflow runs the x64 bundle verifier"
check_contains "$W/.github/workflows/ohos-workload-bundle.yml" "x64_runtime_nupkg_url" "bundle workflow accepts clean-checkout x64 asset inputs"
check_contains "$W/.github/workflows/ohos-workload-bundle.yml" "x64_host_so_url" "bundle workflow accepts clean-checkout x64 host input"
check_contains "$W/.github/workflows/ohos-workload-bundle.yml" "sdk_band" "bundle workflow accepts the workload band input"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/selftest-x64-bundle.XXXXXX")" || exit 1
cleanup() { rm -rf "$WORK"; }
trap cleanup 0 1 2 3 15

python3 - "$W" "$WORK" <<'PY'
import json
import pathlib
import shutil
import sys
import zipfile

repo = pathlib.Path(sys.argv[1])
work = pathlib.Path(sys.argv[2])
minapi = (repo / "packs/Microsoft.OpenHarmony.Sdk/1.0.11/targets/OpenHarmony.MinApi.targets").read_text(encoding="utf-8")


def elf(machine=62, etype=3):
    data = bytearray(128)
    data[:4] = b"\x7fELF"
    data[4] = 2
    data[5] = 1
    data[6] = 1
    data[16:18] = etype.to_bytes(2, "little")
    data[18:20] = machine.to_bytes(2, "little")
    return bytes(data)


def nupkg(path: pathlib.Path, files: dict[str, bytes]):
    path.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for name in sorted(files):
            z.writestr(name, files[name])


def make_bundle(name, bad_host=False, trimmed_http=False, arm64_only=False, missing_id=None):
    root = work / name
    mdir = root / "manifests/microsoft.net.sdk.openharmony"
    feed = root / "feed"
    mdir.mkdir(parents=True)
    feed.mkdir(parents=True)
    packs = {
        "Microsoft.OpenHarmony.Sdk": {"kind": "sdk", "version": "1.0.11"},
        "Microsoft.OpenHarmony.Ref.26.0": {"kind": "framework", "version": "1.0.2"},
        "Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64": {"kind": "framework", "version": "1.0.2"},
        "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64": {"kind": "framework", "version": "1.0.2"},
        "Microsoft.OpenHarmony.Ref.20.0": {"kind": "framework", "version": "1.0.2"},
        "Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64": {"kind": "framework", "version": "1.0.2"},
        "Microsoft.NETCore.App.Runtime.openharmony-arm64": {"kind": "framework", "version": "12.0.0-dev"},
        "Microsoft.NETCore.App.Runtime.openharmony-x64": {"kind": "framework", "version": "12.0.0-dev"},
        "Microsoft.AspNetCore.App.Runtime.openharmony-arm64": {"kind": "framework", "version": "12.0.0-dev"},
        "Microsoft.AspNetCore.App.Runtime.openharmony-x64": {"kind": "framework", "version": "12.0.0-dev"},
    }
    workload_packs = list(packs.keys())
    platforms = ["openharmony-arm64", "openharmony-x64"]
    if arm64_only:
        for pid in list(packs):
            if "x64" in pid:
                del packs[pid]
        workload_packs = list(packs.keys())
        platforms = ["openharmony-arm64"]
    if missing_id:
        del packs[missing_id]
        workload_packs = [p for p in workload_packs if p != missing_id]
    manifest = {
        "version": "1.0.24",
        "workloads": {"openharmony": {"description": "probe", "packs": workload_packs, "platforms": platforms}},
        "packs": packs,
    }
    (mdir / "WorkloadManifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

    # Sdk pack
    sdk_files = {
        "hosts/x86_64/libopenharmonyhost.so": elf(183 if bad_host else 62) + b"\0.codesign\0",
        "hosts/arm64-v8a/libopenharmonyhost.so": elf(183),
        "icu/OpenHarmony-v6.1-Release/x86_64/manifest.txt": (
            "info|74.2|OpenHarmony-v6.1-Release|icudt74l.dat\n"
            "lib|libhmicuuc.z.so|1|2|62\n"
            "lib|libhmicui18n.z.so|1|2|62\n"
            "lib|libicudata.so.74|1|2|62\n"
            "data|icudt74l.dat|1\n"
        ).encode(),
        "icu/OpenHarmony-v6.1-Release/x86_64/libhmicuuc.z.so": elf(),
        "icu/OpenHarmony-v6.1-Release/x86_64/libhmicui18n.z.so": elf(),
        "icu/OpenHarmony-v6.1-Release/x86_64/libicudata.so.74": elf(),
        "icu/OpenHarmony-v6.1-Release/x86_64/icudt74l.dat": b"data",
        "targets/OpenHarmony.MinApi.targets": minapi.encode(),
    }
    nupkg(feed / "Microsoft.OpenHarmony.Sdk.1.0.11.nupkg", sdk_files)

    # Platform runtime pack
    platform_pack = {
        "data/RuntimeList.xml": b'<FileList><File Path="runtimes/openharmony-x64/lib/net12.0/Microsoft.OpenHarmony.dll" /></FileList>',
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.OpenHarmony.dll": b"MZ",
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.OpenHarmony.Hosting.dll": b"MZ",
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.OpenHarmony.Maui.Graphics.dll": b"MZ",
    }
    nupkg(feed / "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64.1.0.2.nupkg", platform_pack)

    # BCL x64 pack
    bcl_files = {
        "runtimes/openharmony-x64/native/libcoreclr.so": elf(),
        "runtimes/openharmony-x64/native/libhostfxr.so": elf(),
        "runtimes/openharmony-x64/native/libhostpolicy.so": elf(),
        "runtimes/openharmony-x64/native/libclrjit.so": elf(),
        "runtimes/openharmony-x64/native/libclrgc.so": elf(),
        "runtimes/openharmony-x64/native/libSystem.Native.so": elf(),
        "runtimes/openharmony-x64/native/libSystem.Security.Cryptography.Native.OpenSsl.so": elf() + b"OpenSSL 3.5.10",
        "runtimes/openharmony-x64/lib/net12.0/System.Net.Http.dll": b"MZ" + (b"" if trimmed_http else b"TrySendUsingHttp3Async"),
        "runtimes/openharmony-x64/lib/net12.0/System.Private.CoreLib.dll": b"MZ",
    }
    nupkg(feed / "Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg", bcl_files)

    # ASP.NET Core x64 pack
    asp_files = {
        "data/RuntimeList.xml": b'<FileList><File Path="runtimes/openharmony-x64/lib/net12.0/Microsoft.AspNetCore.Components.Web.dll" /></FileList>',
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.AspNetCore.Components.Web.dll": b"MZ",
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.AspNetCore.Server.Kestrel.Core.dll": b"MZ",
        "runtimes/openharmony-x64/lib/net12.0/Microsoft.AspNetCore.App.deps.json": b'{"targets": {".NETCoreApp,Version=v12.0/openharmony-x64": {}}}',
    }
    nupkg(feed / "Microsoft.AspNetCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg", asp_files)
    nupkg(feed / "Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg", {"lib/net12.0/dummy.dll": b"MZ"})
    return root


make_bundle("good")
make_bundle("badhost", bad_host=True)
make_bundle("trimmed", trimmed_http=True)
make_bundle("arm64only", arm64_only=True)
make_bundle("missingid", missing_id="Microsoft.AspNetCore.App.Runtime.openharmony-x64")

# Mini inputs for pack-x64-workload-assets.sh
mini = work / "mini"
mini.mkdir()
(mini / "host.so").write_bytes(elf() + b"\0.codesign\0")
bcl = {
    "Microsoft.NETCore.App.Runtime.openharmony-x64.nuspec": (
        '<?xml version="1.0"?><package><metadata>'
        "<id>Microsoft.NETCore.App.Runtime.openharmony-x64</id>"
        "<version>12.0.0-dev</version></metadata></package>"
    ).encode(),
    "runtimes/openharmony-x64/native/libcoreclr.so": elf(),
    "runtimes/openharmony-x64/native/libSystem.Security.Cryptography.Native.OpenSsl.so": elf() + b"OpenSSL 3.5.10",
    "runtimes/openharmony-x64/lib/net12.0/System.Net.Http.dll": b"MZ TrySendUsingHttp3Async",
}
nupkg(mini / "Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg", bcl)
bad_host = mini / "badhost.so"
bad_host.write_bytes(elf(183) + b"\0.codesign\0")
bad_bcl = dict(bcl)
bad_bcl["runtimes/openharmony-x64/lib/net12.0/System.Net.Http.dll"] = b"MZ"
nupkg(mini / "trimmed.nupkg", bad_bcl)
PY

# Good bundle passes (extracted directory and tarball)
out="$("$VERIFY" "$WORK/good" 2>&1)"; rc=$?
check_rc "verifier accepts a complete extracted x64 bundle" 0 "$rc"
if printf '%s' "$out" | grep -q 'X64_BUNDLE_OK'; then pass_ "verifier prints X64_BUNDLE_OK"; else fail_ "verifier did not print X64_BUNDLE_OK: $out"; fi
tar -czf "$WORK/good.tar.gz" -C "$WORK" good
out="$("$VERIFY" "$WORK/good.tar.gz" 2>&1)"; rc=$?
check_rc "verifier accepts a complete x64 bundle tarball" 0 "$rc"

for case_name in badhost trimmed missingid; do
    out="$("$VERIFY" "$WORK/$case_name" 2>&1)"; rc=$?
    case "$case_name" in
        badhost) expect="x64 host" ;;
        trimmed) expect="HTTP/3" ;;
        missingid) expect="incomplete x64 pack set" ;;
    esac
    if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -qi "$expect"; then
        pass_ "verifier rejects $case_name bundle"
    else
        fail_ "verifier failed to reject $case_name (rc=$rc out=$out)"
    fi
done
out="$("$VERIFY" "$WORK/arm64only" 2>&1)"; rc=$?
check_rc "verifier skips an arm64-only bundle" 0 "$rc"
if printf '%s' "$out" | grep -q 'X64_BUNDLE_SKIP'; then pass_ "verifier reports X64_BUNDLE_SKIP"; else fail_ "verifier did not report skip"; fi
out="$("$VERIFY" --require-x64 "$WORK/arm64only" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ]; then pass_ "verifier --require-x64 rejects an arm64-only bundle"; else fail_ "verifier --require-x64 accepted arm64-only bundle"; fi

# Deterministic asset archive
HOST_SHA="$(sha256sum "$WORK/mini/host.so" | cut -d' ' -f1)"
BCL_SHA="$(sha256sum "$WORK/mini/Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg" | cut -d' ' -f1)"
out1="$(X64_HOST_SO="$WORK/mini/host.so" OPENHARMONY_X64_RUNTIME_NUPKG="$WORK/mini/Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg" X64_ASSETS_OUT="$WORK/pack1" sh "$PACK" 2>&1)"
rc=$?
check_rc "asset packer accepts valid synthetic x64 inputs" 0 "$rc"
out2="$(X64_HOST_SO="$WORK/mini/host.so" OPENHARMONY_X64_RUNTIME_NUPKG="$WORK/mini/Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg" X64_ASSETS_OUT="$WORK/pack2" sh "$PACK" 2>&1)"
sha1="$(printf '%s\n' "$out1" | sed -n 's/^TARBALL_SHA256=//p')"
sha2="$(printf '%s\n' "$out2" | sed -n 's/^TARBALL_SHA256=//p')"
if [ -n "$sha1" ] && [ "$sha1" = "$sha2" ]; then pass_ "asset packer produces a deterministic tarball digest"; else fail_ "asset packer not deterministic: '$sha1' vs '$sha2'"; fi
if printf '%s\n' "$out1" | grep -q "HOST_SHA256=$HOST_SHA" && printf '%s\n' "$out1" | grep -q "BCL_SHA256=$BCL_SHA"; then
    pass_ "asset packer reports verified input digests"
else
    fail_ "asset packer digest report mismatch: $out1"
fi
if tar -tzf "$WORK/pack1/ohos-x64-workload-assets-2.tar.gz" | grep -q 'ohos-x64-workload-assets-2/hosts/x86_64/libopenharmonyhost.so' \
   && tar -tzf "$WORK/pack1/ohos-x64-workload-assets-2.tar.gz" | grep -q 'Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg'; then
    pass_ "asset archive layout contains host and x64 BCL nupkg"
else
    fail_ "asset archive layout unexpected"
fi
out="$(X64_HOST_SO="$WORK/mini/badhost.so" OPENHARMONY_X64_RUNTIME_NUPKG="$WORK/mini/Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-dev.nupkg" X64_ASSETS_OUT="$WORK/packbad" sh "$PACK" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'EM_X86_64'; then pass_ "asset packer rejects an arm64 host"; else fail_ "asset packer accepted arm64 host (rc=$rc out=$out)"; fi
out="$(X64_HOST_SO="$WORK/mini/host.so" OPENHARMONY_X64_RUNTIME_NUPKG="$WORK/mini/trimmed.nupkg" X64_ASSETS_OUT="$WORK/packtrim" sh "$PACK" 2>&1)"; rc=$?
if [ "$rc" -ne 0 ] && printf '%s' "$out" | grep -q 'HTTP/3'; then pass_ "asset packer rejects a HTTP/3-trimmed BCL nupkg"; else fail_ "asset packer accepted trimmed nupkg (rc=$rc out=$out)"; fi

printf '\nselftest-x64-workload-bundle: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
