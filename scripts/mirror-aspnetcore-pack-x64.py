#!/usr/bin/env python3
"""Mirror the managed-only Microsoft.AspNetCore.App.Runtime pack to openharmony-x64.

The ASP.NET Core runtime pack carries only managed assemblies plus RID-specific
RuntimeList/deployment metadata, so the openharmony-x64 pack is derived from the
same-version openharmony-arm64 pack instead of being built separately. Every
path and textual metadata file is rewritten from openharmony-arm64 to
openharmony-x64; binary assemblies are copied unchanged.

Usage: mirror-aspnetcore-pack-x64.py <src-arm64-pack-dir> <dst-x64-pack-dir>
"""
import os
import pathlib
import shutil
import sys

if len(sys.argv) != 3:
    raise SystemExit(f"usage: {sys.argv[0]} <src-arm64-pack-dir> <dst-x64-pack-dir>")
src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
sentinel = src / "runtimes/openharmony-arm64/lib/net12.0/Microsoft.AspNetCore.Components.Web.dll"
if not sentinel.is_file():
    raise SystemExit(
        f"arm64 ASP.NET Core runtime pack payload is missing: {sentinel}\n"
        "  lay out the arm64 pack first (ASPNETCORE_PACK_PATH or the release nupkg)"
    )

TEXT_SUFFIXES = {".xml", ".json", ".nuspec", ".psmdcp", ".rels", ".txt", ".props", ".targets"}
shutil.rmtree(dst, ignore_errors=True)
dst.mkdir(parents=True, exist_ok=True)
copied = 0
for path in sorted(src.rglob("*")):
    if not path.is_file() or path.suffix.lower() == ".nupkg":
        continue
    rel = path.relative_to(src).as_posix().replace("openharmony-arm64", "openharmony-x64")
    out = dst / rel
    out.parent.mkdir(parents=True, exist_ok=True)
    # pathlib treats a dotfile such as `_rels/.rels` as having no suffix, so match it by name.
    is_text = path.suffix.lower() in TEXT_SUFFIXES or path.name.lower().endswith(".rels")
    if is_text:
        data = path.read_bytes().replace(b"openharmony-arm64", b"openharmony-x64")
        out.write_bytes(data)
    else:
        shutil.copy2(path, out)
    copied += 1
print(f"derived openharmony-x64 ASP.NET Core runtime pack from {src} ({copied} files)")
