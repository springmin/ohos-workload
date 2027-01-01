#!/bin/sh
# selftest-12-workload.sh - offline contract tests for the .NET 12 / OpenHarmony 12.0.100
# workload band.
#
#   T1 manifest 12.0.100 declares the net12.0 workload/pack set and the OpenHarmony device
#                platform; every referenced pack directory exists; the 1.0.4 templates target
#                net12.0-openharmony26.0.
#   T2 layouts   Ref/Runtime FrameworkList.xml and RuntimeList.xml use TargetFrameworkVersion
#                12.0 and net12.0 asset paths.
#   T3 targets   the Sdk pack defaults unversioned net12.0-openharmony to API 20.0, registers the
#                Microsoft.OpenHarmony KnownFrameworkReference for net12.0, keeps the AspNetCore
#                pin scoped to net11.0, defaults CompressSymbols=false, scopes the NativeAOT
#                RuntimePackLabels update to Microsoft.NETCore.App, and signs ILCompiler tools on
#                an OpenHarmony build host.
#   T4 reporting generated BundledVersions.targets and the 12.0 TestHost tool match the manifest.
#   T5 plumbing  prepare-packs/pack-workload-bundle carry the parameterized 12.0 build path.
#   T6 tzdata    the active 1.0.12 Sdk pack stages OpenHarmonyTzDataDir as tzdata.zip and the
#                rebuilt ArkTS shells extract it; provenance matches the template sources.
#
# This suite is offline and needs no SDK, device or materialized ICU/ELF binaries. Env:
#   SDK_BAND=<band>          workload band (default 12.0.100)
#   SELFTEST_TMPDIR=<dir>    work dir base (default approved opencode tmp dir, else TMPDIR)
#   SELFTEST_KEEP=1          keep the work dir even when all checks pass
# Exit: 0 = all checks passed; 1 = at least one check failed.
set -u

SELFTEST_VERSION="1 (2026-12-19)"
log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-12.0.100}"
WORK_BASE="${SELFTEST_TMPDIR:-}"
if [ -z "$WORK_BASE" ]; then
    if [ -d /data/storage/el2/base/tmp/opencode ]; then
        WORK_BASE="/data/storage/el2/base/tmp/opencode"
    elif [ -n "${TMPDIR:-}" ]; then
        WORK_BASE="$TMPDIR"
    else
        WORK_BASE="/tmp"
    fi
fi
KEEP="${SELFTEST_KEEP:-0}"
command -v python3 >/dev/null 2>&1 || { printf 'FATAL: python3 is required\n' >&2; exit 1; }
WORK="$(mktemp -d "$WORK_BASE/selftest-12-workload.XXXXXX")" || exit 1
CHECKS=0
FAILED=0
cleanup() {
    if [ "$KEEP" = 1 ] || [ "$FAILED" -ne 0 ]; then
        log "work dir kept: $WORK"
    else
        rm -rf "$WORK"
    fi
}
trap cleanup 0 1 2 3 15

pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }

log "selftest-12-workload v$SELFTEST_VERSION"
log "repo: $W"
log "band: $BAND"

python3 - "$W" "$BAND" > "$WORK/checks.txt" <<'PY'
import hashlib
import json
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

w = pathlib.Path(sys.argv[1])
band = sys.argv[2]
results = []


def check(ok, message):
    results.append(('PASS' if ok else 'FAIL', message))


manifest_path = w / 'manifests' / band / 'microsoft.net.sdk.openharmony' / 'WorkloadManifest.json'
if not manifest_path.is_file():
    check(False, f'T1 manifest exists: {manifest_path}')
    for status, message in results:
        print(f'{status}|{message}')
    raise SystemExit(0)
check(True, f'T1 manifest exists: {manifest_path}')
manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
version = manifest.get('version', '')
check(bool(version), f'T1 manifest version is declared ({version})')
workload = manifest.get('workloads', {}).get('openharmony', {})
expected_packs = [
    'Microsoft.OpenHarmony.Sdk',
    'Microsoft.OpenHarmony.Ref.20.0',
    'Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64',
    'Microsoft.NETCore.App.Runtime.openharmony-arm64',
    'Microsoft.AspNetCore.App.Runtime.openharmony-arm64',
    'Microsoft.OpenHarmony.Ref.26.0',
    'Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64',
    'Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64',
    'Microsoft.NETCore.App.Runtime.openharmony-x64',
    'Microsoft.AspNetCore.App.Runtime.openharmony-x64',
    'Microsoft.OpenHarmony.Templates',
]
packs = manifest.get('packs', {})
declared = workload.get('packs', [])
missing_declared = [p for p in expected_packs if p not in declared]
check(not missing_declared, 'T1 workload lists the full net12.0 pack set'
      + (f' (missing: {missing_declared})' if missing_declared else ''))
platforms = workload.get('platforms', [])
check('openharmony-arm64' in platforms and 'openharmony-x64' in platforms,
      'T1 workload platforms include openharmony-arm64 and openharmony-x64')
missing_pack_dirs = []
for pack_id in expected_packs:
    pack_version = packs.get(pack_id, {}).get('version', '')
    if not pack_version or not (w / 'packs' / pack_id / pack_version).is_dir():
        missing_pack_dirs.append(f'{pack_id}/{pack_version or "?"}')
check(not missing_pack_dirs, 'T1 every manifest pack version has a pack directory'
      + (f' (missing: {missing_pack_dirs})' if missing_pack_dirs else ''))

sdk_version = packs.get('Microsoft.OpenHarmony.Sdk', {}).get('version', '')
templates_version = packs.get('Microsoft.OpenHarmony.Templates', {}).get('version', '')
templates_csprojs = [
    w / 'packs' / 'Microsoft.OpenHarmony.Templates' / templates_version / 'content' / name
    for name in ('ohos/OpenHarmonyApp1.csproj', 'ohoslib/OpenHarmonyLib1.csproj', 'ohostest/OpenHarmonyTest1.csproj')
]
template_ok = bool(templates_version) and all(p.is_file() for p in templates_csprojs)
if template_ok:
    template_ok = all('net12.0-openharmony26.0' in p.read_text(encoding='utf-8') for p in templates_csprojs)
check(template_ok, f'T1 templates {templates_version} target net12.0-openharmony26.0')

# T2 Ref/Runtime metadata layouts.
for api in ('20.0', '26.0'):
    ref_id = f'Microsoft.OpenHarmony.Ref.{api}'
    ref_version = packs.get(ref_id, {}).get('version', '')
    ref_xml = w / 'packs' / ref_id / ref_version / 'data' / 'FrameworkList.xml'
    ok = ref_xml.is_file()
    detail = 'missing file'
    if ok:
        root = ET.parse(ref_xml).getroot()
        ok = root.attrib.get('TargetFrameworkVersion') == '12.0'
        entries = [e.attrib.get('Path', '') for e in root.findall('File')]
        if not entries or any(not p.startswith('ref/net12.0/') for p in entries):
            ok = False
            detail = f'entries={entries}'
    check(ok, f'T2 {ref_id} FrameworkList uses TargetFrameworkVersion=12.0 and ref/net12.0 paths'
          + ('' if ok else f' ({detail})'))

    rt_id = f'Microsoft.OpenHarmony.Runtime.{api}.openharmony-arm64'
    rt_version = packs.get(rt_id, {}).get('version', '')
    rt_xml = w / 'packs' / rt_id / rt_version / 'data' / 'RuntimeList.xml'
    ok = rt_xml.is_file()
    detail = 'missing file'
    if ok:
        root = ET.parse(rt_xml).getroot()
        ok = root.attrib.get('TargetFrameworkVersion') == '12.0'
        entries = [e.attrib.get('Path', '') for e in root.findall('File')]
        if not entries or any(not p.startswith('runtimes/openharmony-arm64/lib/net12.0/') for p in entries):
            ok = False
            detail = f'entries={entries}'
    check(ok, f'T2 {rt_id} RuntimeList uses TargetFrameworkVersion=12.0 and net12.0 runtimes paths'
          + ('' if ok else f' ({detail})'))

x64_rt_id = 'Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64'
x64_rt_version = packs.get(x64_rt_id, {}).get('version', '')
x64_rt_xml = w / 'packs' / x64_rt_id / x64_rt_version / 'data' / 'RuntimeList.xml'
ok = x64_rt_xml.is_file()
detail = 'missing file'
if ok:
    root = ET.parse(x64_rt_xml).getroot()
    ok = root.attrib.get('TargetFrameworkVersion') == '12.0'
    entries = [e.attrib.get('Path', '') for e in root.findall('File')]
    if not entries or any(not p.startswith('runtimes/openharmony-x64/lib/net12.0/') for p in entries):
        ok = False
        detail = f'entries={entries}'
check(ok, f'T2 {x64_rt_id} RuntimeList uses TargetFrameworkVersion=12.0 and openharmony-x64 paths'
      + ('' if ok else f' ({detail})'))

x64_bcl_xml = w / 'packs' / 'Microsoft.NETCore.App.Runtime.openharmony-x64' / packs.get('Microsoft.NETCore.App.Runtime.openharmony-x64', {}).get('version', '') / 'data' / 'RuntimeList.xml'
check(x64_bcl_xml.is_file() and 'runtimes/openharmony-x64/' in x64_bcl_xml.read_text(encoding='utf-8-sig'),
      'T2 Microsoft.NETCore.App.Runtime.openharmony-x64 RuntimeList carries openharmony-x64 paths')

x64_aspnet_version = packs.get('Microsoft.AspNetCore.App.Runtime.openharmony-x64', {}).get('version', '')
x64_aspnet_root = w / 'packs' / 'Microsoft.AspNetCore.App.Runtime.openharmony-x64' / x64_aspnet_version
x64_aspnet_xml = x64_aspnet_root / 'data' / 'RuntimeList.xml'
x64_aspnet_deps = x64_aspnet_root / 'runtimes' / 'openharmony-x64' / 'lib' / 'net12.0' / 'Microsoft.AspNetCore.App.deps.json'
check(x64_aspnet_xml.is_file() and 'runtimes/openharmony-x64/' in x64_aspnet_xml.read_text(encoding='utf-8-sig')
      and x64_aspnet_deps.is_file() and 'openharmony-x64' in x64_aspnet_deps.read_text(encoding='utf-8-sig')
      and 'openharmony-arm64' not in x64_aspnet_xml.read_text(encoding='utf-8-sig'),
      'T2 Microsoft.AspNetCore.App.Runtime.openharmony-x64 metadata carries openharmony-x64 paths only')

sdk_root = w / 'packs' / 'Microsoft.OpenHarmony.Sdk' / sdk_version
sdk_targets = (sdk_root / 'Sdk' / 'Sdk.targets').read_text(encoding='utf-8')
check('<TargetPlatformVersion>20.0</TargetPlatformVersion>' in sdk_targets,
      'T3 Sdk.targets defaults unversioned net12.0-openharmony to TargetPlatformVersion 20.0')

platform_items = (sdk_root / 'targets' / 'OpenHarmony.PlatformItems.targets').read_text(encoding='utf-8')
kfr_ok = re.search(
    r'<KnownFrameworkReference\s+Include="Microsoft\.OpenHarmony"[^>]*TargetFramework="net12\.0"',
    platform_items, re.S) is not None
check(kfr_ok, 'T3 PlatformItems registers the Microsoft.OpenHarmony KnownFrameworkReference for net12.0')
check("TargetFrameworkVersion)' == 'v11.0'" in platform_items,
      'T3 PlatformItems keeps the AspNetCore runtime-pack pin scoped to net11.0')
check('openharmony-x64' in platform_items and 'RuntimePackRuntimeIdentifiers="%(RuntimePackRuntimeIdentifiers);openharmony-arm64;openharmony-x64"' in platform_items,
      'T3 PlatformItems widens the CoreCLR/NativeAOT RID lists to openharmony-x64')

nativeaot = (sdk_root / 'targets' / 'OpenHarmony.NativeAot.targets').read_text(encoding='utf-8')
check(re.search(r'<CompressSymbols[^>]*>\s*false\s*</CompressSymbols>', nativeaot) is not None,
      'T3 NativeAot.targets defaults CompressSymbols=false for the OHOS lld without zlib')
label_update = re.search(r'<FrameworkReference\s+Update="Microsoft\.NETCore\.App"[^>]*RuntimePackLabels="NativeAOT"[^>]*>', nativeaot, re.S)
check(label_update is not None and "Condition=\"'%(FrameworkReference.Identity)' == 'Microsoft.NETCore.App'\"" in label_update.group(0),
      'T3 NativeAot.targets scopes RuntimePackLabels=NativeAOT to Microsoft.NETCore.App')
check('_OpenHarmonyCodesignIlcTools' in nativeaot and 'BeforeTargets="IlcCompile"' in nativeaot
      and 'OpenHarmonyCodesign' in nativeaot,
      'T3 NativeAot.targets signs ILCompiler tools before IlcCompile on OpenHarmony hosts')
initializer = (sdk_root / 'templates' / 'OpenHarmonyAppContextInitializer.cs').read_text(encoding='utf-8')
check('#nullable enable' in initializer and 'CA2255' in initializer,
      'T3 AppContext initializer template is nullable-enabled and suppresses CA2255')
build_contracts = (sdk_root / 'targets' / 'OpenHarmony.BuildContracts.targets').read_text(encoding='utf-8')
check('Microsoft.NET.ILLink.targets' in build_contracts and 'Exists(' in build_contracts,
      'T3 BuildContracts gates the local ILLink fallback warning on the targets file existing')
minapi = (sdk_root / 'targets' / 'OpenHarmony.MinApi.targets').read_text(encoding='utf-8')
check('_OpenHarmonyX64Requested' in minapi
      and "'$(RuntimeIdentifier)' == 'openharmony-x64'" in minapi
      and "Contains('openharmony-x64')" in minapi
      and "'$(OpenHarmonyAbi)' == 'x86_64'" in minapi
      and 'requires API 23 or later' in minapi
      and "$(_OpenHarmonyTargetPlatformApiLevel) &lt; 23" in minapi,
      'T3 MinApi.targets fails closed for x64 (RID/ABI) targets below API 23')
icu_targets = (sdk_root / 'targets' / 'OpenHarmony.Icu.targets').read_text(encoding='utf-8')
check('OpenHarmony x86_64 requires API 23+' in icu_targets,
      'T3 Icu.targets retains the x64 API 23+ ICU asset-band guard')

# T4 BundledVersions + TestHost metadata.
bundled = (sdk_root / 'targets' / 'OpenHarmony.BundledVersions.targets').read_text(encoding='utf-8')
def bundled_value(prop):
    m = re.search(rf'<{prop}[^>]*>([^<]+)</{prop}>', bundled)
    return m.group(1).strip() if m else ''

expected_bundled = {
    'OpenHarmonySdkPackVersion': sdk_version,
    'OpenHarmonyRef20Version': packs.get('Microsoft.OpenHarmony.Ref.20.0', {}).get('version', ''),
    'OpenHarmonyRef26Version': packs.get('Microsoft.OpenHarmony.Ref.26.0', {}).get('version', ''),
    'OpenHarmonyRuntime20Version': packs.get('Microsoft.OpenHarmony.Runtime.20.0.openharmony-arm64', {}).get('version', ''),
    'OpenHarmonyRuntime26Version': packs.get('Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64', {}).get('version', ''),
    'OpenHarmonyNetCoreRuntimePackVersion': packs.get('Microsoft.NETCore.App.Runtime.openharmony-arm64', {}).get('version', ''),
    'OpenHarmonyAspNetCoreRuntimePackVersion': packs.get('Microsoft.AspNetCore.App.Runtime.openharmony-arm64', {}).get('version', ''),
}
for prop, expected in expected_bundled.items():
    actual = bundled_value(prop)
    check(actual == expected, f'T4 BundledVersions {prop}={expected}' + ('' if actual == expected else f' (got {actual})'))

testhost_dir = sdk_root / 'tools' / 'testing'
runtimeconfig = testhost_dir / 'Microsoft.OpenHarmony.TestHost.runtimeconfig.json'
deps = testhost_dir / 'Microsoft.OpenHarmony.TestHost.deps.json'
try:
    rc = json.loads(runtimeconfig.read_text(encoding='utf-8'))
    tfm = rc.get('runtimeOptions', {}).get('tfm', '')
    fw = rc.get('runtimeOptions', {}).get('framework', {})
    ok = tfm == 'net12.0' and fw.get('name') == 'Microsoft.NETCore.App' and str(fw.get('version', '')).startswith('12.')
    detail = f'tfm={tfm} framework={fw}'
except Exception as exc:  # noqa: BLE001
    ok = False
    detail = str(exc)
check(ok, 'T4 pack TestHost runtimeconfig targets net12.0 on the 12.0 shared framework' + ('' if ok else f' ({detail})'))
try:
    deps_data = json.loads(deps.read_text(encoding='utf-8'))
    target = deps_data.get('runtimeTarget', {}).get('name', '')
    ok = target == '.NETCoreApp,Version=v12.0'
    detail = target
except Exception as exc:  # noqa: BLE001
    ok = False
    detail = str(exc)
check(ok, 'T4 pack TestHost deps runtimeTarget is .NETCoreApp,Version=v12.0' + ('' if ok else f' ({detail})'))
device_dlls = [
    'Microsoft.OpenHarmony.TestHost.Device.dll',
    'Microsoft.OpenHarmony.Testing.Protocol.dll',
    'Microsoft.OpenHarmony.Testing.Xunit.V3.dll',
]
check(all((testhost_dir / 'device' / name).is_file() for name in device_dlls),
      'T4 pack ships the device TestHost/adaptor assemblies under tools/testing/device')

# T5 build plumbing.
prepare = (w / 'scripts' / 'prepare-packs.sh').read_text(encoding='utf-8')
check('TFM="${TFM:-net11.0}"' in prepare and 'SDK_BAND:-11.0.100' in prepare,
      'T5 prepare-packs defaults stay 11.0 but accept TFM/SDK_BAND overrides')
check(prepare.count('-p:OpenHarmonyTargetFramework="$TFM"') >= 2 and 'PREPARE_PACKS_SKIP_TESTHOST' in prepare
      and 'skipped test host build for $TFM' not in prepare,
      'T5 prepare-packs builds the TestHost projects for the selected 12.0 TFM')
check('mirror-aspnetcore-pack-x64.py' in prepare and 'OPENHARMONY_X64_RUNTIME_NUPKG' in prepare
      and 'Runtime.26.0.openharmony-x64' in prepare,
      'T5 prepare-packs materializes the x64 managed/BCL/AspNetCore runtime packs')
packer = (w / 'scripts' / 'pack-workload-bundle.sh').read_text(encoding='utf-8')
check('rm -f "$W/.feed"/*.nupkg' in packer,
      'T5 pack-workload-bundle clears stale feed nupkgs before assembling a bundle')
check('ICU_REQUIRE_X64=1' in packer,
      'T5 pack-workload-bundle requires x86_64 ICU assets when the manifest pins x64 packs')
packer_local = (w / 'scripts' / 'pack-local-workload.sh').read_text(encoding='utf-8')
check('refusing to pack incomplete openharmony-x64 payload' in packer_local
      and 'hosts/x86_64/libopenharmonyhost.so' in packer_local,
      'T5 pack-local-workload fails closed on incomplete x64 payloads')
fetch = w / 'scripts' / 'fetch-x64-workload-assets.sh'
fetch_text = fetch.read_text(encoding='utf-8') if fetch.is_file() else ''
asset_pack = w / 'scripts' / 'pack-x64-workload-assets.sh'
asset_pack_text = asset_pack.read_text(encoding='utf-8') if asset_pack.is_file() else ''
check('ci-x64-workload-assets-2/ohos-x64-workload-assets-2.tar.gz' in fetch_text
      and '60fbd610a33281efcfed47fee6069bb94f5688befcfa12019021a9b5d5578990' in fetch_text
      and '466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077' in fetch_text
      and '2d1871424168b0c703f84472dc1ceebf69e72b2f7a88c67fb34b027424a19af0' in fetch_text
      and 'OPENHARMONY_X64_WORKLOAD_ASSET_URL' in fetch_text
      and 'OPENHARMONY_X64_HOST_SO' in fetch_text,
      'T5 fetch-x64-workload-assets pins asset set 2 (synced host + HTTP/3-fixed BCL) with local overrides')
check('TARBALL_SHA256' in asset_pack_text and 'TrySendUsingHttp3Async' in asset_pack_text
      and 'OpenSSL 3.5.10' in asset_pack_text and '.codesign' in asset_pack_text,
      'T5 pack-x64-workload-assets validates inputs and emits a deterministic asset tarball')
verify_bundle = w / 'scripts' / 'verify-x64-workload-bundle.sh'
check(verify_bundle.is_file() and 'X64_BUNDLE_OK' in verify_bundle.read_text(encoding='utf-8'),
      'T5 verify-x64-workload-bundle validates complete x64 bundles / skips arm64-only ones')
check('X64_HOST_SO' in prepare and 'X64_HOST_SHA256' in prepare,
      'T5 prepare-packs stages/verifies the x64 native host on a clean checkout')
bundle_wf = (w / '.github' / 'workflows' / 'ohos-workload-bundle.yml').read_text(encoding='utf-8')
check('x64_runtime_nupkg_url' in bundle_wf and 'x64_host_so_url' in bundle_wf
      and 'sdk_band' in bundle_wf and 'verify-x64-workload-bundle.sh' in bundle_wf,
      'T5 bundle workflow accepts clean-checkout x64 inputs and verifies x64 payloads')
assets_fetch = w / 'scripts' / 'fetch-aspnetcore-internal-assets.sh'
assets_text = assets_fetch.read_text(encoding='utf-8') if assets_fetch.is_file() else ''
check('12.0.0-alpha.1.26624.101' in assets_text
      and 'fe7e374747dff93824fcebced93e9b2f8d8cc3ddced2db2038b7a7bce1b9ccff' in assets_text
      and '3603ccdf3870cef2cdec7162964ea4f6a5d737eeb8afd159d74a6dc02b2f9dfe' in assets_text
      and 'DEV_VER="12.0.0-dev"' in assets_text
      and 'Microsoft.AspNetCore.App.Internal.Assets.$DEV_VER.nupkg' in assets_text,
      'T5 fetch-aspnetcore-internal-assets pins source/derived Internal.Assets digests')
check('Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg' in packer
      and '3603ccdf3870cef2cdec7162964ea4f6a5d737eeb8afd159d74a6dc02b2f9dfe' in packer
      and 'fetch-aspnetcore-internal-assets.sh' in packer,
      'T5 pack-workload-bundle stages the offline Internal.Assets package')

# T6 time-zone data bundle (TZDIR) contract.
hap_targets = (sdk_root / 'targets' / 'OpenHarmony.Hap.targets').read_text(encoding='utf-8')
check('OpenHarmonyTzDataDir' in hap_targets and '_OpenHarmonyStageTzData' in hap_targets
      and 'resources/rawfile/tzdata.zip' in hap_targets,
      'T6 Sdk pack stages OpenHarmonyTzDataDir into resources/rawfile/tzdata.zip')
ets_root = sdk_root / 'templates' / 'ets'
for source_name in ('entryability/EntryAbility.ets', 'entryability/EntryAbility.ui.ets'):
    source_text = (ets_root / source_name).read_text(encoding='utf-8')
    check('prepareTzData' in source_text and 'TZDATA_RAWFILE' in source_text
          and 'tzdata.marker' in source_text,
          f'T6 {source_name} extracts tzdata.zip into filesDir/tzdata')
provenance = json.loads((ets_root / 'abc-provenance.json').read_text(encoding='utf-8'))
def sha256_file(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()
for variant, abc_name, source_name in (
    ('headless', 'modules.abc', 'entryability/EntryAbility.ets'),
    ('ui', 'modules.ui.abc', 'entryability/EntryAbility.ui.ets'),
):
    raw_abc = (ets_root / abc_name).read_bytes()
    source_sha = sha256_file(ets_root / source_name)
    entry = provenance.get('variants', {}).get(variant, {})
    check(entry.get('sources', {}).get(source_name) == source_sha,
          f'T6 {abc_name} provenance matches {source_name}')
    check(entry.get('bytes') == len(raw_abc) and entry.get('sha256') == sha256_file(ets_root / abc_name),
          f'T6 {abc_name} matches its provenance bytes/sha256')
    check(b'tzdata.zip' in raw_abc and b'tzdata.marker' in raw_abc,
          f'T6 {abc_name} carries the tzdata extraction literals')
ui_sources = provenance.get('variants', {}).get('ui', {}).get('sources', {})
check(ui_sources.get('pages/Index.ets') == sha256_file(ets_root / 'pages' / 'Index.ets'),
      'T6 modules.ui.abc provenance matches pages/Index.ets')
index_source = (ets_root / 'pages' / 'Index.ets').read_text(encoding='utf-8')
resolve_parts = index_source.split('private resolvePayloadDir', 1)
resolve_block = resolve_parts[1][:2000] if len(resolve_parts) == 2 else ''
check("const abis: string[] = ['arm64-v8a', 'arm64', 'x86_64'];" in resolve_block,
      'T6 resolvePayloadDir probes x86_64 alongside arm64 payload-in-libs dirs')
check('private async createShellSubWindow' in index_source
      and 'window.findWindow(name)' in index_source
      and 'createSubWindowWithOptions returned no window' in index_source
      and '(failure as BusinessError).code = 801' in index_source,
      'T6 createShellSubWindow guards undefined createSubWindowWithOptions with findWindow/801')

# T7 active-pack sync fixes (12.0 / 1.0.25 refresh): the active 1.0.12 shell carries the
# same lazy imports, print URI fix and accessibility provider diagnostic as the 11.0.2 line,
# and its targets/strings declare GET_NETWORK_INFO for the network feature.
index11 = (ets_root / 'pages' / 'Index.ets').read_text(encoding='utf-8')
check('import lazy { photoAccessHelper } from \'@kit.MediaLibraryKit\';' in index11
      and 'const printUri: string = fileUri.getUriFromPath(path);' in index11
      and 'const task: print.PrintTask = await print.print([printUri], context);' in index11
      and 'print.print([path]' not in index11
      and 'accessibilityDiagnostic' in index11,
      'T7 active 1.0.12 shell carries lazy @kit imports, the print URI conversion and the a11y provider diagnostic')
check(re.search(r"^\s*[^/\s].*import\(['\"]@kit\.", index11, re.M) is None,
      'T7 active 1.0.12 shell has no literal dynamic @kit import')
hap11 = (sdk_root / 'targets' / 'OpenHarmony.Hap.targets').read_text(encoding='utf-8')
m = re.search(r'<_OpenHarmonyFeaturePermission Include="ohos\.permission\.GET_NETWORK_INFO">(.*?)</_OpenHarmonyFeaturePermission>', hap11, re.S)
check(m is not None and '<Feature>network</Feature>' in m.group(1)
      and '<GrantMode>system_grant</GrantMode>' in m.group(1)
      and '<Reason>$string:permission_reason_network_info</Reason>' in m.group(1),
      'T7 active 1.0.12 targets declare GET_NETWORK_INFO in the network feature')
try:
    strings11 = json.loads((ets_root / '..' / 'resources' / 'base' / 'element' / 'string.json').read_text(encoding='utf-8'))['string']
    has_reason = any(s.get('name') == 'permission_reason_network_info' for s in strings11)
except Exception:
    has_reason = False
check(has_reason, 'T7 active 1.0.12 string resources carry permission_reason_network_info')

for status, message in results:
    print(f'{status}|{message}')
PY

current=""
while IFS='|' read -r status message; do
    case "$status" in
        PASS|FAIL) : ;;
        [0-9]*) section "$status $message"; current="$status"; continue ;;
        *) continue ;;
    esac
    if [ "$status" = "PASS" ]; then pass_ "$message"; else fail_ "$message"; fi
done < "$WORK/checks.txt"

log "checks: $CHECKS, failed: $FAILED"
if [ "$FAILED" -ne 0 ]; then
    log "SELFTEST FAILED - work dir kept: $WORK"
    exit 1
fi
log "SELFTEST OK - 12.0 workload manifest, net12.0 layouts, Sdk targets, TestHost and plumbing contracts hold"
exit 0
