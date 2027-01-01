#!/bin/sh
# Offline contract checks for the local x64 MAUI workload pack generator,
# installer bundle layout and smoke-build helper. Includes a synthetic fixture
# run that packs deterministic nupkgs/manifest/SHA256SUMS without needing
# maui-ohos artifacts or cached official NuGet packages.
set -u
W="$(cd "$(dirname "$0")/.." && pwd)"
CHECKS=0
FAILED=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
check_contains() { if grep -Fq "$2" "$1"; then pass_ "$3"; else fail_ "$3"; fi; }

G="$W/scripts/make-maui-x64-workload-pack.py"
B="$W/scripts/build-maui-x64-workload-smoke.sh"
S="$W/scripts/build-maui-x64-slice.sh"
D="$W/docs/12.0-openharmony-workload.md"
for f in "$G" "$B" "$S" "$D"; do
    if [ -f "$f" ]; then pass_ "file present: $(basename "$f")"; else fail_ "missing file: $f"; fi
done
python3 -m py_compile "$G" && pass_ "generator compiles" || fail_ "generator syntax error"
sh -n "$S" && pass_ "slice build helper syntax" || fail_ "slice build helper syntax error"
check_contains "$S" "BuildTaskOnlyBuild=true" "slice build helper builds build tasks from source"
check_contains "$S" "_MauiBuildTasksLocation" "slice build helper stages .buildtasks cleanly"
check_contains "$S" "net12.0-openharmony23.0" "slice build helper defaults to the x64 slice TFM"
check_contains "$S" "maui_commit=" "slice build helper records provenance"
check_contains "$G" "maui-openharmony" "generator defines maui-openharmony workload"
check_contains "$G" "Microsoft.Maui.Sdk.net12" "generator maps the MSBuild SDK pack alias"
check_contains "$G" "Microsoft.Maui.Controls.Build.Tasks" "generator packages Controls.Build.Tasks"
check_contains "$G" "Microsoft.Maui.Resizetizer" "generator packages Resizetizer"
check_contains "$G" "net12.0-openharmony23.0" "generator packages the x64 slice TFM"
check_contains "$G" "MauiMinimumSupportedWorkloadVersion" "generator aligns Core minimum workload version"
check_contains "$G" "install-maui-x64-workload.sh" "generator emits the bundle installer"
check_contains "$G" "SOURCE.txt" "generator records input provenance"
check_contains "$G" "maui_commit=" "generator records the maui-ohos commit"
check_contains "$G" "SHA256SUMS" "generator emits bundle checksums"
check_contains "$G" "BASE_TEMPLATES" "generator records official base template hashes"
check_contains "$G" "zip_timestamp" "generator uses deterministic ZIP timestamps"
check_contains "$G" "official base package templates" "generator writes base template provenance to SOURCE.txt"
check_contains "$B" "<UseMaui>true</UseMaui>" "smoke helper enables UseMaui"
check_contains "$B" "assert '<UseMaui>true</UseMaui>' in s and 'MauiLibsDir' not in s" "smoke helper removes direct MauiLibsDir references"
check_contains "$B" "library-packs" "smoke helper restores from workload library-packs"
check_contains "$D" "make-maui-x64-workload-pack.py" "workload docs document the generator"
check_contains "$D" "maui-openharmony" "workload docs document the local workload id"
check_contains "$D" "12.0.0-dev" "workload docs document the local pack version"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/selftest-maui-x64.XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' 0 1 2 3 15
MAUI="$WORK/maui"
NUGET="$WORK/nuget"
mkdir -p "$MAUI/src/Workload/Microsoft.Maui.Sdk/Sdk" \
         "$MAUI/src/Workload/Microsoft.NET.Sdk.Maui.Manifest" \
         "$MAUI/.buildtasks" "$NUGET"

python3 - "$MAUI" "$NUGET" <<'PY'
import pathlib, sys, zipfile
maui, nuget = map(pathlib.Path, sys.argv[1:3])
tfm = "net12.0-openharmony23.0"

for project, names in {
    "Graphics": ["Microsoft.Maui.Graphics.dll", "Microsoft.Maui.Graphics.xml", "Microsoft.Maui.Graphics.pdb"],
    "Essentials": ["Microsoft.Maui.Essentials.dll", "Microsoft.Maui.Essentials.xml", "Microsoft.Maui.Essentials.pdb"],
    "Core": ["Microsoft.Maui.dll", "Microsoft.Maui.xml", "Microsoft.Maui.pdb"],
    "Controls.Core": ["Microsoft.Maui.Controls.dll", "Microsoft.Maui.Controls.xml", "Microsoft.Maui.Controls.pdb"],
    "Controls.Xaml": ["Microsoft.Maui.Controls.Xaml.dll", "Microsoft.Maui.Controls.Xaml.xml", "Microsoft.Maui.Controls.Xaml.pdb"],
    "Microsoft.AspNetCore.Components.WebView.Maui": [
        "Microsoft.AspNetCore.Components.WebView.Maui.dll",
        "Microsoft.AspNetCore.Components.WebView.Maui.xml",
        "Microsoft.AspNetCore.Components.WebView.Maui.pdb",
    ],
}.items():
    root = maui / "artifacts/bin" / project / "Release" / tfm
    root.mkdir(parents=True, exist_ok=True)
    for n in names:
        (root / n).write_bytes(("fixture " + project + "/" + n + "\n").encode())

for name in [
    "Microsoft.Maui.Controls.Build.Tasks.dll",
    "Microsoft.Maui.Controls.SourceGen.dll",
    "Microsoft.Maui.Controls.BindingSourceGen.dll",
    "Microsoft.Maui.Core.HybridWebViewSourceGen.dll",
    "Microsoft.Maui.Resizetizer.dll",
]:
    (maui / ".buildtasks" / name).write_bytes(("fixture " + name + "\n").encode())
(maui / ".buildtasks/Microsoft.Maui.Core.BundledVersions.targets").write_text(
    "<Project><PropertyGroup><MauiMinimumSupportedWorkloadVersion>12.0.0</MauiMinimumSupportedWorkloadVersion>"
    "</PropertyGroup></Project>\n", encoding="utf-8")

(maui / "src/Workload/Microsoft.Maui.Sdk/Sdk/BundledVersions.in.targets").write_text(
    "<Project><PropertyGroup><MauiVersion>@VERSION@</MauiVersion>"
    "<MauiTfm>@TFM@</MauiTfm><DotnetVersion>@MAUI_DOTNET_VERSION@</DotnetVersion>"
    "</PropertyGroup></Project>\n", encoding="utf-8")
(maui / "src/Workload/Microsoft.Maui.Sdk/Sdk/Microsoft.Maui.Sdk.targets").write_text(
    "<Project />\n", encoding="utf-8")
(maui / "src/Workload/Microsoft.NET.Sdk.Maui.Manifest/WorkloadManifest.in.targets").write_text(
    "<Project><PropertyGroup><Net>@MAUI_DOTNET_VERSION@</Net>"
    "<Major>@MAUI_DOTNET_VERSION_MAJOR@</Major>"
    "<Prev>@MAUI_PREVIOUS_DOTNET_VERSION@</Prev>"
    "<PrevMajor>@MAUI_PREVIOUS_DOTNET_VERSION_MAJOR@</PrevMajor>"
    "</PropertyGroup></Project>\n", encoding="utf-8")

packages = [
    "Microsoft.Maui.Graphics", "Microsoft.Maui.Essentials", "Microsoft.Maui.Core",
    "Microsoft.Maui.Controls.Core", "Microsoft.Maui.Controls.Xaml",
    "Microsoft.Maui.Controls.Build.Tasks", "Microsoft.Maui.Resizetizer",
    "Microsoft.Maui.Controls", "Microsoft.AspNetCore.Components.WebView.Maui",
]
for pkg in packages:
    d = nuget / pkg.lower() / "11.0.10"
    d.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(d / f"{pkg.lower()}.11.0.10.nupkg", "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(pkg + ".nuspec", f"<package><metadata><id>{pkg}</id><version>11.0.10</version></metadata></package>")
        z.writestr("build/keep.txt", "official-template\n")
        if pkg == "Microsoft.Maui.Core":
            z.writestr("buildTransitive/Microsoft.Maui.Core.BundledVersions.targets",
                       "<Project><PropertyGroup><MauiMinimumSupportedWorkloadVersion>12.0.0</MauiMinimumSupportedWorkloadVersion></PropertyGroup></Project>")
PY

gen() { # <outdir>
    MAUI_ROOT="$MAUI" NUGET_PACKAGES="$NUGET" OUT="$1" MAUI_COMMIT=fixturecommit \
        MAUI_BASE_VERSION=11.0.10 MAUI_EXTENSIONS_VERSION=11.0.1 \
        python3 "$G" > "$WORK/gen.log" 2>&1
}
gen "$WORK/out1"; rc=$?
if [ "$rc" -eq 0 ]; then pass_ "generator packs the synthetic x64 fixture"; else fail_ "generator fixture run failed (rc=$rc): $(tail -5 "$WORK/gen.log")"; fi
gen "$WORK/out2"; rc=$?
if [ "$rc" -eq 0 ]; then pass_ "generator fixture run is repeatable"; else fail_ "second generator fixture run failed"; fi

if [ -f "$WORK/out1/SHA256SUMS" ] && [ -f "$WORK/out2/SHA256SUMS" ] \
   && cmp -s "$WORK/out1/SHA256SUMS" "$WORK/out2/SHA256SUMS"; then
    pass_ "generator produces identical SHA256SUMS on repeated runs"
else
    fail_ "generator output is not deterministic across runs"
fi

if python3 - "$WORK/out1" <<'PY'
import hashlib, json, pathlib, sys, zipfile
out = pathlib.Path(sys.argv[1])
manifest = json.loads((out / "manifests/microsoft.net.sdk.maui/WorkloadManifest.json").read_text())
assert manifest["version"] == "12.0.0-dev"
wl = manifest["workloads"]["maui-openharmony"]
assert wl["extends"] == ["openharmony"]
assert wl["packs"] == [
    "Microsoft.AspNetCore.Components.WebView.Maui", "Microsoft.Maui.Core",
    "Microsoft.Maui.Controls", "Microsoft.Maui.Controls.Build.Tasks",
    "Microsoft.Maui.Controls.Core", "Microsoft.Maui.Controls.Xaml",
    "Microsoft.Maui.Essentials", "Microsoft.Maui.Graphics",
    "Microsoft.Maui.Resizetizer", "Microsoft.Maui.Sdk.net12",
] or set(wl["packs"]) == set(manifest["packs"].keys())
assert manifest["packs"]["Microsoft.Maui.Sdk.net12"]["alias-to"] == {"any": "Microsoft.Maui.Sdk"}
assert len(list((out / "feed").glob("*.nupkg"))) == 10
for nupkg in sorted((out / "feed").glob("*.nupkg")):
    pkg_id = nupkg.name.rsplit(".12.0.0-dev.nupkg", 1)[0]
    with zipfile.ZipFile(nupkg) as z:
        nuspecs = [n for n in z.namelist() if n.endswith(".nuspec")]
        assert len(nuspecs) == 1, (nupkg, nuspecs)
        text = z.read(nuspecs[0]).decode()
        assert f"<id>{pkg_id}</id>" in text and "<version>12.0.0-dev</version>" in text
        if pkg_id == "Microsoft.Maui.Graphics":
            assert "lib/net12.0-openharmony23.0/Microsoft.Maui.Graphics.dll" in z.namelist()
        if pkg_id == "Microsoft.Maui.Core":
            bt = z.read("buildTransitive/Microsoft.Maui.Core.BundledVersions.targets").decode()
            assert "<MauiMinimumSupportedWorkloadVersion>12.0.0-dev<" in bt, bt
        if pkg_id == "Microsoft.Maui.Sdk":
            sdk_bv = z.read("Sdk/BundledVersions.targets").decode()
            assert "12.0.0-dev" in sdk_bv and "net12.0" in sdk_bv and "@" not in sdk_bv
for name in ("WorkloadManifest.targets",):
    text = (out / "manifests/microsoft.net.sdk.maui" / name).read_text()
    assert "@" not in text
source = (out / "SOURCE.txt").read_text()
assert "maui_commit=fixturecommit" in source
assert "# official base package templates" in source and source.count(" 11.0.10 sha256=") == 9
for nupkg in sorted((out / "feed").glob("*.nupkg")):
    digest = hashlib.sha256(nupkg.read_bytes()).hexdigest()
    assert f"feed/{nupkg.name} size={nupkg.stat().st_size} sha256={digest}" in source
lines = (out / "SHA256SUMS").read_text().splitlines()
assert lines
listed = {line.split("  ", 1)[1]: line.split("  ", 1)[0] for line in lines}
assert "SOURCE.txt" in listed and "manifests/microsoft.net.sdk.maui/WorkloadManifest.json" in listed
for rel, expected in listed.items():
    actual = hashlib.sha256((out / rel).read_bytes()).hexdigest()
    assert actual == expected, rel
PY
then pass_ "generator manifest, nupkgs, provenance and SHA256SUMS contract holds"
else fail_ "generator output contract assertions failed"; fi

mkdir -p "$WORK/fake-sdk/sdk/12.0.100"
printf '#!/bin/sh\nexit 0\n' > "$WORK/fake-sdk/dotnet"
chmod +x "$WORK/fake-sdk/dotnet"
out="$("$WORK/out1/install-maui-x64-workload.sh" --dry-run --dotnet "$WORK/fake-sdk/dotnet" "$WORK/out1" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | grep -q 'workload install maui-openharmony'; then
    pass_ "generated installer dry-run plans the local workload install"
else
    fail_ "installer dry-run failed: $out"
fi

printf '\nselftest-maui-x64-workload: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
