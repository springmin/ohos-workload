#!/usr/bin/env python3
"""Assemble a local, unpublished x64 MAUI workload pack bundle.

This packages the existing net12.0-openharmony23.0 MAUI slice assemblies from a
maui-ohos checkout (artifacts/bin) together with the locally prepared
.buildtasks staging directory and the maui-ohos workload SDK/manifest sources
into a local workload manifest + NuGet feed bundle.

The result is intended for local x64/CoreCLR feasibility builds only; it is not
published, not signed, and does not claim official MAUI workload support.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import zipfile
from pathlib import Path


def die(message: str) -> None:
    print(f"make-maui-x64-workload-pack: {message}", file=sys.stderr)
    raise SystemExit(1)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def zip_timestamp() -> tuple[int, int, int, int, int, int]:
    raw = os.environ.get("SOURCE_DATE_EPOCH")
    if raw:
        try:
            t = time.gmtime(int(raw))
            if t.tm_year >= 1980:
                return (t.tm_year, t.tm_mon, t.tm_mday, t.tm_hour, t.tm_min, t.tm_sec)
        except (ValueError, OverflowError):
            pass
    return (2020, 1, 1, 0, 0, 0)


HERE = Path(__file__).resolve().parent
W = HERE.parent
MAUI = Path(os.environ.get("MAUI_ROOT", str(W.parent / "maui-ohos"))).resolve()
NUGET = Path(os.environ.get("NUGET_PACKAGES", str(Path.home() / ".nuget" / "packages")))
OUT = Path(os.environ.get("OUT", str(W / "dist" / "maui-openharmony-x64-workload")))
VERSION = os.environ.get("MAUI_PACK_VERSION", "12.0.0-dev")
TFM = os.environ.get("MAUI_TFM", "net12.0-openharmony23.0")
EXT = os.environ.get("MAUI_EXTENSIONS_VERSION", "11.0.1")
BASE_VERSION = os.environ.get("MAUI_BASE_VERSION", "11.0.10")
MAUI_DOTNET_VERSION = os.environ.get("MAUI_DOTNET_VERSION", "12.0")
MAUI_DOTNET_MAJOR = os.environ.get("MAUI_DOTNET_MAJOR", "12")
MAUI_PREVIOUS_DOTNET_VERSION = os.environ.get("MAUI_PREVIOUS_DOTNET_VERSION", "11.0")
MAUI_PREVIOUS_DOTNET_MAJOR = os.environ.get("MAUI_PREVIOUS_DOTNET_MAJOR", "11")

ARTIFACTS = MAUI / "artifacts" / "bin"
BUILDTASKS = MAUI / ".buildtasks"
FEED = OUT / "feed"
MANIFEST = OUT / "manifests" / "microsoft.net.sdk.maui"
BASE_TEMPLATES: dict[str, tuple[str, str]] = {}


def official_files(pkg: str) -> dict[str, bytes]:
    path = NUGET / pkg.lower() / BASE_VERSION / f"{pkg.lower()}.{BASE_VERSION}.nupkg"
    if not path.is_file():
        die(f"missing cached official package template: {path}")
    BASE_TEMPLATES[pkg] = (BASE_VERSION, sha256_file(path))
    with zipfile.ZipFile(path) as z:
        return {
            n: z.read(n)
            for n in z.namelist()
            if not n.endswith("/")
            and n != ".signature.p7s"
            and not n.startswith("package/")
            and not n.endswith(".nuspec")
        }


def content_types(files: dict[str, bytes]) -> bytes:
    exts = sorted(
        {ext for n in files if "." in Path(n).name for ext in [Path(n).name.rsplit(".", 1)[1].lower()]}
        | {"rels", "nuspec"}
    )
    defaults = []
    for ext in exts:
        if ext == "rels":
            ct = "application/vnd.openxmlformats-package.relationships+xml"
        else:
            ct = "application/octet"
        defaults.append(f'  <Default Extension="{ext}" ContentType="{ct}" />')
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\n'
        + "\n".join(defaults)
        + "\n</Types>\n"
    ).encode()


def rels(nuspec_name: str) -> bytes:
    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\n'
        f'  <Relationship Type="http://schemas.microsoft.com/packaging/2010/07/manifest" Target="/{nuspec_name}" Id="R1" />\n'
        "</Relationships>\n"
    ).encode()


def write_nupkg(pkg_id: str, files: dict[str, bytes], nuspec: str) -> None:
    files = {
        n: b
        for n, b in files.items()
        if n not in ("[Content_Types].xml", "_rels/.rels", f"{pkg_id}.nuspec")
    }
    files["[Content_Types].xml"] = content_types(files | {"x.nuspec": b""})
    files["_rels/.rels"] = rels(f"{pkg_id}.nuspec")
    files[f"{pkg_id}.nuspec"] = nuspec.encode()
    out = FEED / f"{pkg_id}.{VERSION}.nupkg"
    ts = zip_timestamp()
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name in sorted(files):
            info = zipfile.ZipInfo(name, date_time=ts)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = (0o644 & 0xFFFF) << 16
            z.writestr(info, files[name])
    print(f"  packed {pkg_id} {VERSION} -> {out} ({out.stat().st_size} B)")


def nuspec(pkg_id: str, groups: list[tuple[str, list[tuple[str, str, str]]]], description: str, sdk: bool = False) -> str:
    deps = []
    for tfm, items in groups:
        if items:
            deps.append(f'      <group targetFramework="{tfm}">')
            for did, ver, exclude in items:
                ex = f' exclude="{exclude}"' if exclude else ""
                deps.append(f'        <dependency id="{did}" version="{ver}"{ex} />')
            deps.append("      </group>")
        else:
            deps.append(f'      <group targetFramework="{tfm}" />')
    dependency_xml = "    <dependencies>\n" + "\n".join(deps) + "\n    </dependencies>"
    package_types = (
        "    <packageTypes><packageType name=\"DotnetPlatform\" /></packageTypes>\n" if sdk else ""
    )
    return f'''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://schemas.microsoft.com/packaging/2013/05/nuspec.xsd">
  <metadata>
    <id>{pkg_id}</id>
    <version>{VERSION}</version>
    <authors>Microsoft</authors>
    <requireLicenseAcceptance>true</requireLicenseAcceptance>
    <license type="expression">MIT</license>
    <projectUrl>https://github.com/dotnet/maui</projectUrl>
    <description>{description}</description>
    <copyright>© Microsoft Corporation. All rights reserved.</copyright>
    <tags>dotnet-maui dotnet maui openharmony x64</tags>
{package_types}{dependency_xml}
  </metadata>
</package>
'''


def add_artifact(files: dict[str, bytes], project: str, names: list[str]) -> None:
    root = ARTIFACTS / project / "Release" / TFM
    for name in names:
        p = root / name
        if not p.is_file():
            die(f"missing built artifact: {p}")
        files[f"lib/{TFM}/{name}"] = p.read_bytes()


def add_buildtasks(files: dict[str, bytes], dest: str, names: list[str] | None = None, dirs: list[str] | None = None) -> None:
    if not BUILDTASKS.is_dir():
        die(f"missing buildtasks staging directory: {BUILDTASKS}")
    for name in names or []:
        p = BUILDTASKS / name
        if p.is_file():
            files[f"{dest}/{name}"] = p.read_bytes()
    for name in dirs or []:
        root = BUILDTASKS / name
        if not root.is_dir():
            die(f"missing buildtasks subdirectory: {root}")
        for p in root.rglob("*"):
            if p.is_file():
                files[f"{dest}/{name}/{p.relative_to(root)}"] = p.read_bytes()


def build_library_pack(pkg_id: str, groups: list[tuple[str, list[tuple[str, str, str]]]], desc: str,
                       artifacts: tuple[str, list[str]] | None = None,
                       buildtasks: tuple[str, list[str] | None, list[str] | None] | None = None,
                       patch_core_bundled: bool = False) -> None:
    files = official_files(pkg_id)
    files = {n: b for n, b in files.items() if not n.startswith("lib/")}
    if artifacts:
        add_artifact(files, artifacts[0], artifacts[1])
    if buildtasks:
        add_buildtasks(files, buildtasks[0], buildtasks[1], buildtasks[2])
    if patch_core_bundled:
        path = "buildTransitive/Microsoft.Maui.Core.BundledVersions.targets"
        if path in files:
            files[path] = files[path].replace(
                b"<MauiMinimumSupportedWorkloadVersion>12.0.0<",
                f"<MauiMinimumSupportedWorkloadVersion>{VERSION}<".encode(),
            )
    write_nupkg(pkg_id, files, nuspec(pkg_id, groups, desc))


def main() -> None:
    BASE_TEMPLATES.clear()
    if not ARTIFACTS.is_dir():
        die(f"missing MAUI artifacts directory: {ARTIFACTS} (build the net12.0-openharmony23.0 slice first; set MAUI_ROOT)")
    if not (MAUI / "src/Workload/Microsoft.Maui.Sdk/Sdk").is_dir():
        die(f"missing MAUI workload SDK sources under {MAUI}")
    if OUT.exists():
        shutil.rmtree(OUT)
    FEED.mkdir(parents=True)
    MANIFEST.mkdir(parents=True)

    print(f"== assembling local x64 MAUI workload {VERSION} ({TFM}) ==")
    print(f"   maui root: {MAUI}")
    print(f"   output:    {OUT}")

    # Microsoft.Maui.Graphics
    build_library_pack(
        "Microsoft.Maui.Graphics",
        [(TFM, [])],
        ".NET MAUI Graphics (local OpenHarmony x64 workload pack)",
        artifacts=("Graphics", ["Microsoft.Maui.Graphics.dll", "Microsoft.Maui.Graphics.xml", "Microsoft.Maui.Graphics.pdb"]),
    )

    # Microsoft.Maui.Essentials
    build_library_pack(
        "Microsoft.Maui.Essentials",
        [(TFM, [("Microsoft.Maui.Graphics", VERSION, "Build,Analyzers")])],
        ".NET MAUI Essentials (local OpenHarmony x64 workload pack)",
        artifacts=("Essentials", ["Microsoft.Maui.Essentials.dll", "Microsoft.Maui.Essentials.xml", "Microsoft.Maui.Essentials.pdb"]),
    )

    # Microsoft.Maui.Core
    core_names = sorted(
        n for n in os.listdir(BUILDTASKS)
        if n.startswith("Microsoft.Maui.Core.") or n == "WinUI.targets"
    )
    core_dirs = ["net12.0-windows10.0.17763.0"] if (BUILDTASKS / "net12.0-windows10.0.17763.0").is_dir() else []
    build_library_pack(
        "Microsoft.Maui.Core",
        [(TFM, [
            ("Microsoft.Maui.Essentials", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Graphics", VERSION, "Build,Analyzers"),
            ("Microsoft.Extensions.Configuration", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.DependencyInjection", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.Hosting.Abstractions", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.Logging", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.Logging.Abstractions", EXT, "Build,Analyzers"),
        ])],
        ".NET MAUI Core (local OpenHarmony x64 workload pack)",
        artifacts=("Core", ["Microsoft.Maui.dll", "Microsoft.Maui.xml", "Microsoft.Maui.pdb"]),
        buildtasks=("buildTransitive", core_names, core_dirs),
        patch_core_bundled=True,
    )

    # Microsoft.Maui.Controls.Core
    build_library_pack(
        "Microsoft.Maui.Controls.Core",
        [(TFM, [
            ("Microsoft.Maui.Core", VERSION, "Build,Analyzers"),
            ("Microsoft.Extensions.Configuration", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.DependencyInjection", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.Logging", EXT, "Build,Analyzers"),
            ("Microsoft.Extensions.Logging.Abstractions", EXT, "Build,Analyzers"),
        ])],
        ".NET MAUI Controls Core (local OpenHarmony x64 workload pack)",
        artifacts=("Controls.Core", [
            "Microsoft.Maui.Controls.dll", "Microsoft.Maui.Controls.xml", "Microsoft.Maui.Controls.pdb",
        ]),
    )

    # Microsoft.Maui.Controls.Xaml
    build_library_pack(
        "Microsoft.Maui.Controls.Xaml",
        [(TFM, [
            ("Microsoft.Maui.Controls.Core", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Core", VERSION, "Build,Analyzers"),
            ("Microsoft.Extensions.Configuration", EXT, "Build,Analyzers"),
        ])],
        ".NET MAUI Controls Xaml (local OpenHarmony x64 workload pack)",
        artifacts=("Controls.Xaml", [
            "Microsoft.Maui.Controls.Xaml.dll", "Microsoft.Maui.Controls.Xaml.xml", "Microsoft.Maui.Controls.Xaml.pdb",
        ]),
    )

    # Microsoft.Maui.Controls.Build.Tasks
    bt_names = []
    bt_dirs = []
    resizetizer_native_dirs = {"arm", "arm64", "x64", "x86", "musl-x64"}
    windows_dirs = {"net11.0-windows10.0.17763.0", "net12.0-windows10.0.17763.0"}
    for n in sorted(os.listdir(BUILDTASKS)):
        p = BUILDTASKS / n
        if p.is_file():
            if (
                n.startswith("Microsoft.Maui.Controls.")
                or n.startswith("Microsoft.Maui.Core.HybridWebViewSourceGen.")
                or n.startswith("Mono.Cecil")
                or n in ("System.CodeDom.dll", "proguard.cfg", "maui.aotprofile", "maui-sc.aotprofile", "maui-blazor.aotprofile")
            ):
                bt_names.append(n)
        elif (
            p.is_dir()
            and n not in resizetizer_native_dirs
            and n not in windows_dirs
            and not re.match(r"^net[0-9]+\.", n)
        ):
            bt_dirs.append(n)
    build_library_pack(
        "Microsoft.Maui.Controls.Build.Tasks",
        [("netstandard2.0", [
            ("Microsoft.Maui.Controls.Core", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Controls.Xaml", VERSION, "Build,Analyzers"),
        ])],
        ".NET MAUI Controls Build Tasks (local OpenHarmony x64 workload pack)",
        buildtasks=("buildTransitive/netstandard2.0", bt_names, bt_dirs),
    )

    # Microsoft.Maui.Resizetizer
    res_names = []
    res_dirs = []
    for n in sorted(os.listdir(BUILDTASKS)):
        p = BUILDTASKS / n
        if p.is_file():
            if (
                n.startswith("Microsoft.Maui.Resizetizer.")
                or n.startswith("HarfBuzzSharp")
                or n.startswith("SkiaSharp")
                or n.startswith("Svg.")
                or n.startswith("libSkia")
                or n.startswith("libHarfBuzz")
                or n in (
                    "ExCSS.dll", "Fizzler.dll", "ShimSkiaSharp.dll", "Microsoft.Bcl.AsyncInterfaces.dll",
                    "System.Buffers.dll", "System.IO.UnmanagedMemoryStream.dll", "System.Memory.dll",
                    "System.Numerics.Vectors.dll", "System.ObjectModel.dll", "System.Runtime.CompilerServices.Unsafe.dll",
                )
            ):
                res_names.append(n)
        elif p.is_dir() and n in resizetizer_native_dirs:
            res_dirs.append(n)
    build_library_pack(
        "Microsoft.Maui.Resizetizer",
        [("netstandard2.0", [])],
        ".NET MAUI Resizetizer (local OpenHarmony x64 workload pack)",
        buildtasks=("buildTransitive", res_names, res_dirs),
    )

    # Microsoft.Maui.Controls (meta package)
    build_library_pack(
        "Microsoft.Maui.Controls",
        [(TFM, [
            ("Microsoft.Maui.Controls.Build.Tasks", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Controls.Core", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Controls.Xaml", VERSION, "Build,Analyzers"),
            ("Microsoft.Maui.Resizetizer", VERSION, "Build,Analyzers"),
        ])],
        ".NET MAUI Controls (local OpenHarmony x64 workload pack)",
    )

    # Microsoft.AspNetCore.Components.WebView.Maui
    build_library_pack(
        "Microsoft.AspNetCore.Components.WebView.Maui",
        [(TFM, [
            ("Microsoft.AspNetCore.Authorization", EXT, "Build,Analyzers"),
            ("Microsoft.AspNetCore.Components.WebView", EXT, "Build,Analyzers"),
            ("Microsoft.JSInterop", EXT, "Build,Analyzers"),
        ])],
        ".NET MAUI Blazor WebView (local OpenHarmony x64 workload pack)",
        artifacts=("Microsoft.AspNetCore.Components.WebView.Maui", [
            "Microsoft.AspNetCore.Components.WebView.Maui.dll",
            "Microsoft.AspNetCore.Components.WebView.Maui.xml",
            "Microsoft.AspNetCore.Components.WebView.Maui.pdb",
        ]),
    )

    # Microsoft.Maui.Sdk
    sdk_src = MAUI / "src/Workload/Microsoft.Maui.Sdk/Sdk"
    sdk_files: dict[str, bytes] = {}
    for p in sorted(sdk_src.iterdir()):
        if not p.is_file():
            continue
        if p.name == "BundledVersions.in.targets":
            data = p.read_text()
            for old, new in (
                ("@VERSION@", VERSION),
                ("@TFM@", f"net{MAUI_DOTNET_VERSION}"),
                ("@MAUI_DOTNET_VERSION@", MAUI_DOTNET_VERSION),
            ):
                data = data.replace(old, new)
            if re.search(r"@[A-Z][A-Z0-9_]*@", data):
                die("unreplaced placeholder in BundledVersions.targets")
            sdk_files["Sdk/BundledVersions.targets"] = data.encode()
        else:
            sdk_files[f"Sdk/{p.name}"] = p.read_bytes()
    write_nupkg(
        "Microsoft.Maui.Sdk",
        sdk_files,
        nuspec("Microsoft.Maui.Sdk", [], ".NET MAUI SDK (local OpenHarmony x64 workload pack)", sdk=True),
    )

    packs = {
        "Microsoft.AspNetCore.Components.WebView.Maui": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Core": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Controls": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Controls.Build.Tasks": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Controls.Core": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Controls.Xaml": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Essentials": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Graphics": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Resizetizer": {"kind": "library", "version": VERSION},
        "Microsoft.Maui.Sdk.net12": {
            "kind": "sdk",
            "version": VERSION,
            "alias-to": {"any": "Microsoft.Maui.Sdk"},
        },
    }
    manifest = {
        "version": VERSION,
        "workloads": {
            "maui-openharmony": {
                "description": ".NET MAUI SDK for OpenHarmony x64 (local experimental workload; requires the openharmony workload)",
                "extends": ["openharmony"],
                "packs": list(packs.keys()),
            }
        },
        "packs": packs,
    }
    (MANIFEST / "WorkloadManifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    targets = (MAUI / "src/Workload/Microsoft.NET.Sdk.Maui.Manifest/WorkloadManifest.in.targets").read_text()
    for old, new in (
        ("@MAUI_DOTNET_VERSION@", MAUI_DOTNET_VERSION),
        ("@MAUI_DOTNET_VERSION_MAJOR@", MAUI_DOTNET_MAJOR),
        ("@MAUI_PREVIOUS_DOTNET_VERSION@", MAUI_PREVIOUS_DOTNET_VERSION),
        ("@MAUI_PREVIOUS_DOTNET_VERSION_MAJOR@", MAUI_PREVIOUS_DOTNET_MAJOR),
    ):
        targets = targets.replace(old, new)
    if re.search(r"@[A-Z][A-Z0-9_]*@", targets):
        die("unreplaced placeholder in WorkloadManifest.targets")
    (MANIFEST / "WorkloadManifest.targets").write_text(targets)
    (MANIFEST / "WorkloadDependencies.json").write_text(
        json.dumps({"microsoft.net.sdk.maui": {"workload": {"alias": ["maui"], "version": VERSION}}}, indent=2)
        + "\n"
    )

    install_script = OUT / "install-maui-x64-workload.sh"
    install_script.write_text('''#!/bin/sh
# Install the local x64 MAUI workload bundle into a .NET SDK root.
# Usage: install-maui-x64-workload.sh [--dry-run] [--dotnet <muxer>] [bundle-dir]
set -eu
DRY_RUN=0
DOTNET=""
BUNDLE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) DRY_RUN=1 ;;
        --dotnet) shift; DOTNET="$1" ;;
        *) BUNDLE="$1" ;;
    esac
    shift
done
[ -n "$BUNDLE" ] || BUNDLE="$(cd "$(dirname "$0")" && pwd)"
[ -f "$BUNDLE/manifests/microsoft.net.sdk.maui/WorkloadManifest.json" ] || { echo "ERROR: missing manifest in $BUNDLE" >&2; exit 1; }
[ -d "$BUNDLE/feed" ] || { echo "ERROR: missing feed in $BUNDLE" >&2; exit 1; }
[ -n "$DOTNET" ] || DOTNET="$(command -v dotnet 2>/dev/null || true)"
[ -n "$DOTNET" ] || { echo "ERROR: dotnet muxer not found (use --dotnet)" >&2; exit 1; }
REAL_DOTNET="$(readlink -f "$DOTNET" 2>/dev/null || printf '%s' "$DOTNET")"
ROOT="$(cd "$(dirname "$REAL_DOTNET")" && pwd)"
[ -d "$ROOT/sdk" ] || { echo "ERROR: $ROOT is not a .NET SDK root" >&2; exit 1; }
SDK_VERSION="$(basename "$(ls -d "$ROOT"/sdk/*/ 2>/dev/null | sort -V | tail -1)")"
BAND="$(printf '%s' "$SDK_VERSION" | sed -E 's/^([0-9]+\\.[0-9]+\\.[0-9]+(-[a-z]+\\.[0-9]+)?)(\\.[0-9]+)*$/\\1/')"
case "$SDK_VERSION" in *-*) ;; *) BAND="$(printf '%s' "$BAND" | awk -F. '{printf "%s.%s.%d", $1, $2, int($3/100)*100}')" ;; esac
DEST="$ROOT/sdk-manifests/$BAND/microsoft.net.sdk.maui"
if [ "$DRY_RUN" = 1 ]; then
    echo "[dry-run] copy $BUNDLE/manifests/microsoft.net.sdk.maui -> $DEST"
    echo "[dry-run] $REAL_DOTNET workload install maui-openharmony --skip-manifest-update --source $BUNDLE/feed"
    exit 0
fi
rm -rf "$DEST"
mkdir -p "$ROOT/sdk-manifests/$BAND"
cp -r "$BUNDLE/manifests/microsoft.net.sdk.maui" "$DEST"
unset DOTNET_ROOT || true
export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT="${DOTNET_SYSTEM_GLOBALIZATION_INVARIANT:-1}"
export MSBUILDDISABLENODEREUSE=1 DOTNET_CLI_DO_NOT_USE_MSBUILD_SERVER=1
"$REAL_DOTNET" workload install maui-openharmony --skip-manifest-update --source "$BUNDLE/feed"
''')
    install_script.chmod(0o755)
    (OUT / "README.md").write_text(
        f"""# Local x64 MAUI workload bundle ({VERSION}, {TFM})

Generated by `ohos-workload/scripts/make-maui-x64-workload-pack.py` from the
`maui-ohos` checkout `{MAUI}`. Local, experimental, unsigned, and unpublished;
requires the `microsoft.net.sdk.openharmony` workload already installed in the
target SDK.

Regenerate the slice artifacts and `.buildtasks` first with
`ohos-workload/scripts/build-maui-x64-slice.sh`; input commit and hashes are
recorded in `SOURCE.txt`. `SHA256SUMS` covers this bundle's generated files,
and the feed nupkgs use fixed ZIP timestamps so repeated runs from identical
inputs produce identical package hashes.

Packages: Microsoft.Maui.Sdk, Microsoft.Maui.Core, Microsoft.Maui.Controls,
Controls.Core, Controls.Xaml, Controls.Build.Tasks, Essentials, Graphics,
Resizetizer, Microsoft.AspNetCore.Components.WebView.Maui (all {VERSION}).
Only `lib/net12.0-openharmony23.0` assemblies are included; templates and
other platform TFMs are intentionally not included.

Install:
    ./install-maui-x64-workload.sh --dotnet <sdk>/dotnet .
"""
    )

    def git_value(*args: str) -> str:
        try:
            return subprocess.run(
                ["git", "-C", str(MAUI), *args],
                capture_output=True,
                text=True,
                check=True,
            ).stdout.strip()
        except Exception:
            return "unknown"

    commit = os.environ.get("MAUI_COMMIT") or git_value("rev-parse", "HEAD")
    status = git_value("status", "--porcelain")
    dirty = "unknown" if status == "unknown" else ("true" if status else "false")
    source_lines = [
        f"maui_root={MAUI}",
        f"maui_commit={commit}",
        f"maui_dirty={dirty}",
        f"tfm={TFM}",
        f"pack_version={VERSION}",
        "",
        "# slice artifacts",
    ]
    for project, name in [
        ("Graphics", "Microsoft.Maui.Graphics.dll"),
        ("Essentials", "Microsoft.Maui.Essentials.dll"),
        ("Core", "Microsoft.Maui.dll"),
        ("Controls.Core", "Microsoft.Maui.Controls.dll"),
        ("Controls.Xaml", "Microsoft.Maui.Controls.Xaml.dll"),
        ("Microsoft.AspNetCore.Components.WebView.Maui", "Microsoft.AspNetCore.Components.WebView.Maui.dll"),
    ]:
        rel = f"artifacts/bin/{project}/Release/{TFM}/{name}"
        source_lines.append(f"{rel} sha256={sha256_file(MAUI / rel)}")
    source_lines.append("")
    source_lines.append("# .buildtasks")
    for name in [
        "Microsoft.Maui.Core.BundledVersions.targets",
        "Microsoft.Maui.Controls.Build.Tasks.dll",
        "Microsoft.Maui.Controls.SourceGen.dll",
        "Microsoft.Maui.Controls.BindingSourceGen.dll",
        "Microsoft.Maui.Core.HybridWebViewSourceGen.dll",
        "Microsoft.Maui.Resizetizer.dll",
    ]:
        rel = f".buildtasks/{name}"
        source_lines.append(f"{rel} sha256={sha256_file(MAUI / rel)}")
    source_lines.append("")
    source_lines.append("# feed packages")
    for nupkg in sorted(FEED.glob("*.nupkg")):
        source_lines.append(
            f"feed/{nupkg.name} size={nupkg.stat().st_size} sha256={sha256_file(nupkg)}"
        )
    source_lines.append("")
    source_lines.append("# official base package templates")
    for pkg in sorted(BASE_TEMPLATES):
        ver, digest = BASE_TEMPLATES[pkg]
        source_lines.append(f"{pkg} {ver} sha256={digest}")
    source_lines.append("generator=scripts/make-maui-x64-workload-pack.py")
    (OUT / "SOURCE.txt").write_text("\n".join(source_lines) + "\n")

    checksums = []
    for path in sorted(OUT.rglob("*")):
        if path.is_file() and path.name != "SHA256SUMS":
            rel = path.relative_to(OUT).as_posix()
            checksums.append(f"{sha256_file(path)}  {rel}")
    (OUT / "SHA256SUMS").write_text("\n".join(checksums) + "\n")

    print(f"manifest: {MANIFEST}/WorkloadManifest.json")
    print(f"source:   {OUT}/SOURCE.txt")
    print(f"checksums: {OUT}/SHA256SUMS")
    print("done")


if __name__ == "__main__":
    main()
