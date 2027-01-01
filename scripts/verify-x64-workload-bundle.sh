#!/bin/sh
# Verify that an OpenHarmony workload bundle carries a complete, usable
# x86_64/API 23+ payload set. Accepts a bundle tarball or an extracted bundle
# directory. Manifests without x64 packs are reported as skipped unless
# --require-x64 is passed (for x64 CI legs).
#
# Usage: scripts/verify-x64-workload-bundle.sh [--require-x64] <bundle.tar.gz|extracted-dir>
set -eu
REQUIRE_X64=0
if [ "${1:-}" = "--require-x64" ]; then
    REQUIRE_X64=1
    shift
fi
[ "$#" -eq 1 ] || { echo "usage: $0 [--require-x64] <bundle.tar.gz|extracted-dir>" >&2; exit 2; }
TARGET="$1"
[ -e "$TARGET" ] || { echo "verify-x64-workload-bundle: not found: $TARGET" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
python3 - "$TARGET" "$REQUIRE_X64" <<'PY'
import io
import os
import shutil
import stat
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path

target = Path(sys.argv[1])
require_x64 = sys.argv[2] == "1"
tmp = None
try:
    if target.is_dir():
        root = target
        # Allow passing either the extracted bundle root or a parent directory.
        candidates = [p for p in [root, *sorted(root.iterdir())] if p.is_dir() and (p / "manifests").is_dir()]
        if not candidates:
            raise SystemExit(f"{target}: no manifests/ directory found")
        root = candidates[0]
    else:
        tmp = Path(tempfile.mkdtemp(prefix="verify-x64-bundle."))
        try:
            with tarfile.open(target, "r:*") as t:
                t.extractall(tmp, filter="data")
        except TypeError:
            with tarfile.open(target, "r:*") as t:
                t.extractall(tmp)
        candidates = [p for p in sorted(tmp.rglob("manifests"))]
        if not candidates:
            raise SystemExit(f"{target}: no manifests/ directory in bundle")
        root = candidates[0].parent

    manifests = sorted((root / "manifests").glob("*/WorkloadManifest.json"))
    if not manifests:
        raise SystemExit(f"{root}: WorkloadManifest.json not found")
    manifest_path = manifests[0]
    import json
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    packs = manifest.get("packs", {})
    x64_required = {
        "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64",
        "Microsoft.NETCore.App.Runtime.openharmony-x64",
        "Microsoft.AspNetCore.App.Runtime.openharmony-x64",
    }
    present = {pid for pid in x64_required if pid in packs}
    if not present:
        if require_x64:
            raise SystemExit(f"{manifest_path}: manifest has no x64 runtime packs (required)")
        print(f"X64_BUNDLE_SKIP manifest {manifest_path} has no x64 packs")
        raise SystemExit(0)
    missing_ids = sorted(x64_required - present)
    if missing_ids:
        raise SystemExit(f"{manifest_path}: incomplete x64 pack set (missing: {', '.join(missing_ids)})")

    errors = []
    def check(cond, msg):
        if not cond:
            errors.append(msg)
        else:
            print(f"  OK {msg}")

    workload = manifest.get("workloads", {}).get("openharmony", {})
    declared = set(workload.get("packs", []))
    platforms = set(workload.get("platforms", []))
    check(x64_required <= declared, "workload lists the full x64 pack set")
    check("openharmony-x64" in platforms, "workload platforms include openharmony-x64")
    check("Microsoft.OpenHarmony.Sdk" in packs, "manifest pins Microsoft.OpenHarmony.Sdk")
    feed = root / "feed"
    check(feed.is_dir(), "bundle has feed/")

    def elf_check(data, want_machine=62, want_type=None):
        if len(data) < 64 or data[:4] != b"\x7fELF":
            return False, "not ELF"
        if data[4] != 2 or data[5] != 1:
            return False, "not ELF64 little-endian"
        machine = int.from_bytes(data[18:20], "little")
        etype = int.from_bytes(data[16:18], "little")
        if machine != want_machine:
            return False, f"e_machine={machine} != {want_machine}"
        if want_type is not None and etype != want_type:
            return False, f"e_type={etype} != {want_type}"
        return True, ""

    def read_nupkg(pack_id):
        if pack_id not in packs:
            errors.append(f"manifest missing pack {pack_id}")
            return None, None
        ver = packs[pack_id]["version"]
        path = feed / f"{pack_id}.{ver}.nupkg"
        if not path.is_file():
            errors.append(f"missing feed nupkg: {path.name}")
            return None, None
        try:
            return zipfile.ZipFile(path), path
        except zipfile.BadZipFile as exc:
            errors.append(f"{path.name}: invalid zip: {exc}")
            return None, path

    sdk_id = "Microsoft.OpenHarmony.Sdk"
    z, path = read_nupkg(sdk_id)
    if z:
        names = z.namelist()
        check("hosts/x86_64/libopenharmonyhost.so" in names, "Sdk pack carries hosts/x86_64/libopenharmonyhost.so")
        if "hosts/x86_64/libopenharmonyhost.so" in names:
            ok, why = elf_check(z.read("hosts/x86_64/libopenharmonyhost.so"), 62, 3)
            host = z.read("hosts/x86_64/libopenharmonyhost.so")
            check(ok and b".codesign" in host,
                  "x64 host is a signed ELF64 x86_64 DYN object" + ("" if ok else f" ({why})"))
        check("hosts/arm64-v8a/libopenharmonyhost.so" in names,
              "Sdk pack keeps the primary arm64 host")
        x64_dir = "icu/OpenHarmony-v6.1-Release/x86_64"
        manifest_name = f"{x64_dir}/manifest.txt"
        check(manifest_name in names, "Sdk pack carries x86_64 ICU 74.2 manifest")
        if manifest_name in names:
            text = z.read(manifest_name).decode("utf-8", "replace")
            check("info|74.2|OpenHarmony-v6.1-Release|icudt74l.dat" in text,
                  "x86_64 ICU manifest pins ICU 74.2 data")
            libs = [ln for ln in text.splitlines() if ln.startswith("lib|")]
            check(len(libs) == 3 and all(ln.rstrip().endswith("|2|62") for ln in libs),
                  "x86_64 ICU manifest lists three ELF64 x86_64 libraries")
            check(any(ln.startswith("lib|libicudata.so.74|") for ln in libs),
                  "x86_64 ICU manifest includes libicudata.so.74")
            for ln in libs:
                parts = ln.split("|")
                libname = parts[1] if len(parts) > 1 else ""
                member = f"{x64_dir}/{libname}"
                if member not in names:
                    errors.append(f"Sdk pack missing x64 ICU library {member}")
                else:
                    ok, why = elf_check(z.read(member))
                    check(ok, f"ICU library {libname} is x86_64" + ("" if ok else f" ({why})"))
            check(f"{x64_dir}/icudt74l.dat" in names, "Sdk pack carries x86_64 icudt74l.dat")
        check("icu/OpenHarmony-v6.0.0.1-Release/x86_64/manifest.txt" not in names,
              "Sdk pack has no unsupported x86_64 API 20-22 ICU 72.1 band")
        minapi = "targets/OpenHarmony.MinApi.targets"
        if minapi in names:
            mt = z.read(minapi).decode("utf-8", "replace")
            check("requires API 23 or later" in mt and "openharmony-x64" in mt,
                  "Sdk pack fails closed for x64 API<23 in MinApi.targets")
        else:
            errors.append("Sdk pack missing targets/OpenHarmony.MinApi.targets")

    platform_id = "Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64"
    z, path = read_nupkg(platform_id)
    if z:
        names = z.namelist()
        rl = "data/RuntimeList.xml"
        if rl in names:
            text = z.read(rl).decode("utf-8-sig", "replace")
            check("runtimes/openharmony-x64/lib/net12.0/" in text and "openharmony-arm64/" not in text,
                  "x64 OpenHarmony runtime pack metadata targets openharmony-x64 only")
        else:
            errors.append("x64 OpenHarmony runtime pack missing data/RuntimeList.xml")
        for dll in ("Microsoft.OpenHarmony.dll", "Microsoft.OpenHarmony.Hosting.dll",
                    "Microsoft.OpenHarmony.Maui.Graphics.dll"):
            member = f"runtimes/openharmony-x64/lib/net12.0/{dll}"
            check(member in names, f"x64 OpenHarmony runtime pack carries {dll}")
        check(not any(n.startswith("runtimes/openharmony-arm64/") for n in names),
              "x64 OpenHarmony runtime pack has no arm64 payload")

    bcl_id = "Microsoft.NETCore.App.Runtime.openharmony-x64"
    z, path = read_nupkg(bcl_id)
    if z:
        names = z.namelist()
        check(not any(n.startswith("runtimes/openharmony-arm64/") for n in names),
              "x64 BCL runtime pack has no arm64 payload")
        core = "runtimes/openharmony-x64/native/libcoreclr.so"
        if core in names:
            ok, why = elf_check(z.read(core), 62, 3)
            check(ok, "x64 BCL libcoreclr.so is ELF64 x86_64 DYN" + ("" if ok else f" ({why})"))
        else:
            errors.append("x64 BCL pack missing libcoreclr.so")
        for native in ("libhostfxr.so", "libhostpolicy.so", "libclrjit.so", "libclrgc.so",
                       "libSystem.Native.so", "libSystem.Security.Cryptography.Native.OpenSsl.so"):
            member = f"runtimes/openharmony-x64/native/{native}"
            if member in names:
                ok, why = elf_check(z.read(member), 62)
                check(ok, f"x64 BCL native {native} is ELF64 x86_64" + ("" if ok else f" ({why})"))
            else:
                errors.append(f"x64 BCL pack missing {member}")
        shim = "runtimes/openharmony-x64/native/libSystem.Security.Cryptography.Native.OpenSsl.so"
        if shim in names:
            check(b"OpenSSL 3.5.10" in z.read(shim),
                  "x64 BCL shared crypto shim is OpenSSL 3.5.10 LTS")
        http = "runtimes/openharmony-x64/lib/net12.0/System.Net.Http.dll"
        if http in names:
            check(b"TrySendUsingHttp3Async" in z.read(http),
                  "x64 BCL System.Net.Http.dll retains the HTTP/3 client path")
        else:
            errors.append("x64 BCL pack missing System.Net.Http.dll")
        check(any(n.startswith("runtimes/openharmony-x64/lib/net12.0/") and n.endswith(".dll")
                  for n in names), "x64 BCL pack carries net12.0 managed assemblies")

    asp_id = "Microsoft.AspNetCore.App.Runtime.openharmony-x64"
    z, path = read_nupkg(asp_id)
    if z:
        names = z.namelist()
        check(not any(n.startswith("runtimes/openharmony-arm64/") for n in names),
              "x64 ASP.NET Core runtime pack has no arm64 payload")
        for dll in ("Microsoft.AspNetCore.Components.Web.dll",
                    "Microsoft.AspNetCore.Server.Kestrel.Core.dll"):
            member = f"runtimes/openharmony-x64/lib/net12.0/{dll}"
            check(member in names, f"x64 ASP.NET Core runtime pack carries {dll}")
        rl = "data/RuntimeList.xml"
        if rl in names:
            text = z.read(rl).decode("utf-8-sig", "replace")
            check("runtimes/openharmony-x64/" in text and "openharmony-arm64/" not in text,
                  "x64 ASP.NET Core RuntimeList targets openharmony-x64 only")
        else:
            errors.append("x64 ASP.NET Core runtime pack missing data/RuntimeList.xml")
        deps = "runtimes/openharmony-x64/lib/net12.0/Microsoft.AspNetCore.App.deps.json"
        if deps in names:
            check("openharmony-x64" in z.read(deps).decode("utf-8-sig", "replace"),
                  "x64 ASP.NET Core deps runtime target is openharmony-x64")
        else:
            errors.append("x64 ASP.NET Core runtime pack missing deps.json")

    internal = feed / "Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg"
    if not internal.is_file():
        errors.append("missing offline Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg")
    else:
        try:
            with zipfile.ZipFile(internal) as zi:
                check(len(zi.namelist()) > 0, "offline Internal.Assets package is present")
        except zipfile.BadZipFile as exc:
            errors.append(f"{internal.name}: invalid zip: {exc}")

    if errors:
        print("X64_BUNDLE_FAIL:", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        raise SystemExit(1)
    print(f"X64_BUNDLE_OK manifest={manifest_path} bundle={target}")
finally:
    if tmp is not None:
        shutil.rmtree(tmp, ignore_errors=True)
PY
