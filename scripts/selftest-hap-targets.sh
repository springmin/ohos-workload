#!/bin/sh
# selftest-hap-targets.sh - repeatable functional selftest for the hap packaging contracts that
# can run without a device, the OpenHarmony SDK or a full publish:
#
#   T1 static      the three packs stay byte-identical; the tasks are loaded from the pack's
#                  tools/Microsoft.OpenHarmony.Tasks.dll (eight UsingTask AssemblyFile entries, no
#                  RoslynCodeTaskFactory inline code, the DLL shipped byte-identically in all
#                  three packs) and the ReadLinesFromFile template read stays gone
#   T2 golden      the task reproduces the documented module.json bytes for the API 20 band, the
#                  device band with compileSdk+permissions, a multi-line template, and the
#                  app-link skill insertion (OpenHarmonyAppLinkHosts -> skills[].uris with
#                  domainVerify; the home skill element stays first)
#   T3 negatives   an unknown template placeholder, a bare non-literal value, a malformed
#                  template and an invalid app-link host all fail the build instead of packing a
#                  broken manifest
#   T4 toolchain   the strict toolchain resolution fails without a root / with a root that has no
#                  toolchains/lib, naming the property or the missing file (no $HOME probe)
#   T5 features    the feature -> permission matrix resolves to module.json entries with
#                  reason/usedScene, an unknown feature id and the strict request-point mode fail,
#                  'all' emits the nine non-ACL permissions (including GET_NETWORK_INFO; the webview-media camera/microphone
#                  pair joined in 7cb1f31; the ACL-marked clipboard/READ_PASTEBOARD and
#                  contacts/READ_CONTACTS entries are skipped - both are system_basic and would
#                  fail the install), an explicitly named ACL feature still declares with a
#                  warning (the clipboard feature declares READ_PASTEBOARD only when named
#                  explicitly; the default set and 'all' never carry it), an Acl-stripped scratch
#                  copy shows 'all' would then declare it (mutation red control), and the raw
#                  extra-permission path keeps its minimal form plus the raw-permission warning
#                  (the default feature set is 'network' - INTERNET - and
#                  -p:OpenHarmonyFeatures=none restores the declare-nothing behaviour)
#   T6 device      hdc-gated install + grant integration: installs OHOS_TEST_HAP, reads the
#                  installed requestPermissions back through bm dump and checks that each entry
#                  carries name/reason/usedScene; SKIPs without a device or the hap (no device
#                  is attached to this build host, so the scaffold + the manual commands in the
#                  packaging doc are the evidence there)
#   T7 runtime mode switch: the _OpenHarmonyStageRuntimeMode fixture (MS-MODE) - jit writes the
#                  default marker, an invalid value and an aot publish without lib<stem>.so fail
#                  with the pointer at the aot-haps publish flags, an aot publish stages the
#                  marker, an interp pack stages libcoreclr.so + libclrinterpreter.so (both the
#                  <dir>/ and <dir>/native/ layouts) and a pack without the interpreter library
#                  or outside interp mode fails
#   T8 payload-in-libs device compat default: the pack default resolves true and the staging
#                  normalizes the libs copy (extension-less -> .so/.bin, exactly 4096 B -> +4 B)
#                  with the status line, a marker over the normalized staging (entries/
#                  payloadEntries/payloadBytes/zipSha256, the fallback zip untouched) and the
#                  AOT/interp pre-staged natives untouched; -p:...DeviceCompat=false is the
#                  escape hatch (raw names/bytes + the warning naming the incompatible files)
#   T9 app links   end-to-end: a fixture project imports the real pack targets and packs an
#                  unsigned hap offline with the SDK toolchain (restool + ohos_packing_tool).
#                  The packed module.json must carry the home skill plus the browsable/viewData
#                  skill whose https uris and domainVerify match the OpenHarmonyAppLinkHosts
#                  property, and resources/rawfile/app.json must list the same hosts in the same
#                  order; OpenHarmonyAppLinkDomainVerify=false keeps the uris and drops the
#                  gate; an invalid host fails the build and leaves no hap. Requires
#                  OHOS_SDK_ROOT (toolchains/lib/ohos_packing_tool + toolchains/restool) and an
#                  OpenHarmony-enabled dotnet; SKIPs otherwise. On hosts whose built-in Exec task
#                  writes a Windows batch wrapper (the OpenHarmony sandbox), the fixture
#                  substitutes an in-process sh Exec; the shipped command strings stay as-is.
#   T10 webauth   same fixture and conditions as T9: OpenHarmonyWebAuthenticatorCallbackUrls
#                  adds its own browsable/viewData skill element carrying one uri per callback
#                  route (full URL -> scheme+host, bare scheme -> scheme-only) next to the
#                  app-link skill; an invalid route fails the build naming the route rule and
#                  leaves no hap.
#   T11 identity  the active preview.28 pack packs the launcher identity end to end: the
#                  packed resources.index carries the RestoolV2 header (the legacy V1 index is
#                  unreadable on current devices), the packed module.json is restool's
#                  id-resolved manifest (app labelId/iconId, module/ability descriptionId,
#                  startWindow*Id), resources.index/resources/** are STORED with no directory
#                  entries, and the default feature set declares INTERNET with reason/usedScene.
#                  Same conditions as T9 (OHOS_SDK_ROOT + OpenHarmony-enabled dotnet).
#   T15 plain HAP  the active pack defaults a plain app to OpenHarmonyUIPage=pages/Index and the
#                  UI ArkTS shell; OpenHarmonyHeadless=true or an explicit shell keeps the
#                  headless route; a page paired with the headless shell fails the build with
#                  the blank-page root cause named.
#
# The fixture imports the real pack targets (so the UsingTask under test is the shipped one) and
# calls the task directly. Needs a dotnet SDK; when dotnet is unavailable the functional half is
# reported as [SKIP] so the static half still gates.
#
# Env: SELFTEST_TMPDIR=<dir>  work dir base (default: the approved opencode tmp dir)
#      DOTNET=<dotnet>       SDK used for the fixture
#      OHOS_SDK_ROOT=<dir>   SDK root for T9 (T9 SKIPs when unset or missing the toolchain)
#      SELFTEST_KEEP=1       keep the work dir even when all checks pass
# Exit: 0 = all checks passed; 1 = at least one check failed (work dir kept for triage).
set -u

SELFTEST_VERSION="6 (2026-10-04)"

log()     { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
section() { printf '\n=== %s ===\n' "$*"; }

W="$(cd "$(dirname "$0")/.." && pwd)"
PACK_VERSIONS="1.0.0-preview.22 1.0.0-preview.23 1.0.0-preview.24"
WORK_BASE="${SELFTEST_TMPDIR:-/data/storage/el2/base/tmp/opencode}"
KEEP="${SELFTEST_KEEP:-0}"
DOTNET="${DOTNET:-dotnet}"

for _t in python3 grep sed cmp mktemp; do
    command -v "$_t" >/dev/null 2>&1 || { printf 'FATAL: required command not found: %s\n' "$_t" >&2; exit 1; }
done

WORK="$(mktemp -d "$WORK_BASE/selftest-hap-targets.XXXXXX")" || {
    printf 'FATAL: cannot create a work dir under %s\n' "$WORK_BASE" >&2
    exit 1
}
CHECKS=0
FAILED=0
SKIP=0

pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }
skip_() { CHECKS=$((CHECKS + 1)); SKIP=$((SKIP + 1)); printf '  [SKIP] %s\n' "$*"; }
assert_rc() { # <expected> <actual> <label>
    if [ "$2" -eq "$1" ]; then pass_ "$3 (exit $2)"; else fail_ "$3 (expected exit $1, got $2)"; fi
}

log "selftest-hap-targets v$SELFTEST_VERSION"
log "work: $WORK"

# ---- T1: static pack contract -----------------------------------------------------------
section "T1 static pack contract"
REF="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/targets/OpenHarmony.Hap.targets"
same=1
for v in $PACK_VERSIONS; do
    cmp -s "$W/packs/Microsoft.OpenHarmony.Sdk/$v/targets/OpenHarmony.Hap.targets" "$REF" || same=0
done
[ "$same" -eq 1 ] && pass_ "T1 preview.22/23/24 OpenHarmony.Hap.targets are byte-identical" \
                  || fail_ "T1 the three pack targets differ"
# Task-assembly migration (audit V8): every task is loaded from the pack's tools/ DLL; no inline
# RoslynCodeTaskFactory code and no inline class body may come back, and the three pack copies of
# the assembly must stay byte-identical (the drift gate against the built assembly is
# scripts/selftest-tasks.sh).
TASKS_DLL_REL="tools/Microsoft.OpenHarmony.Tasks.dll"
TASKS_TARGET='AssemblyFile="$(MSBuildThisFileDirectory)../tools/Microsoft.OpenHarmony.Tasks.dll"'
tasks_ok=1
for task in OpenHarmonyDeterministicZip OpenHarmonyStageRuntimeLibs OpenHarmonyStagePayloadLibs \
            OpenHarmonyWritePayloadMarker OpenHarmonyResolvePermissions OpenHarmonyGenerateModuleJson \
            OpenHarmonyExtractEmbeddedResource OpenHarmonyCodesign; do
    grep -qF "<UsingTask TaskName=\"$task\" $TASKS_TARGET />" "$REF" || { tasks_ok=0; echo "    missing UsingTask: $task" >&2; }
done
if grep -qF 'TaskFactory="RoslynCodeTaskFactory"' "$REF"; then
    tasks_ok=0; echo "    inline TaskFactory remains" >&2
fi
if grep -qF '<Code Type=' "$REF"; then
    tasks_ok=0; echo "    inline <Code> block remains" >&2
fi
[ "$tasks_ok" -eq 1 ] && pass_ "T1 the eight tasks load $TASKS_DLL_REL and no inline code remains" \
                      || fail_ "T1 the task-assembly UsingTask contract drifted"
if grep -qF 'class OpenHarmonyGenerateModuleJson' "$REF"; then
    fail_ "T1 the inline module.json class body is still in the targets"
else
    pass_ "T1 the task bodies live only in src/Microsoft.OpenHarmony.Tasks"
fi
tasks_dll_ok=1
tasks_first=""
for v in $PACK_VERSIONS; do
    _dll="$W/packs/Microsoft.OpenHarmony.Sdk/$v/$TASKS_DLL_REL"
    if [ ! -f "$_dll" ]; then
        tasks_dll_ok=0
        echo "    missing pack assembly: packs/Microsoft.OpenHarmony.Sdk/$v/$TASKS_DLL_REL" >&2
        continue
    fi
    _sha="$(sha256sum "$_dll" | cut -d' ' -f1)"
    if [ -z "$tasks_first" ]; then
        tasks_first="$_sha"
    elif [ "$_sha" != "$tasks_first" ]; then
        tasks_dll_ok=0
        echo "    pack assembly differs: $v ($_sha != $tasks_first)" >&2
    fi
done
[ "$tasks_dll_ok" -eq 1 ] && pass_ "T1 preview.22/23/24 ship byte-identical $TASKS_DLL_REL" \
                         || fail_ "T1 the pack task assemblies are missing or differ"
if ! grep -qF '<ReadLinesFromFile File="$(_OpenHarmonyTemplatesDir)module.json.template">' "$REF"; then
    pass_ "T1 the ReadLinesFromFile template read is gone"
else
    fail_ "T1 the ReadLinesFromFile template read came back"
fi
# App links (P2c): one property feeds module.json skills[].uris and app.json linkHosts. The
# targets must pass both task parameters and keep the domainVerify default.
if grep -qF 'AppLinkHosts="$(OpenHarmonyAppLinkHosts)"' "$REF" \
    && grep -qF 'AppLinkDomainVerify="$(OpenHarmonyAppLinkDomainVerify)"' "$REF" \
    && grep -qF '<OpenHarmonyAppLinkDomainVerify Condition=' "$REF" \
    && grep -qF '<OpenHarmonyAppLinkHosts Condition=' "$REF"; then
    pass_ "T1 the targets declare the app-link hosts/domainVerify contract"
else
    fail_ "T1 the app-link hosts/domainVerify contract is missing from the targets"
fi

# The prebuilt shells are bundle-bound. Each pack's OpenHarmonyBundledArktsShellBundle must
# name the bundle actually compiled into both abc templates, or the HAP gate would reject the
# matching bundle and accept a mismatching one.
if python3 - "$W" <<'PY'
import pathlib, re, sys
w = pathlib.Path(sys.argv[1])
ok = True
for n in range(22, 32):
    pack = w / 'packs' / 'Microsoft.OpenHarmony.Sdk' / f'1.0.0-preview.{n}'
    target = pack / 'targets' / 'OpenHarmony.Hap.targets'
    text = target.read_text()
    m = re.search(r'<OpenHarmonyBundledArktsShellBundle[^>]*>([^<]+)<', text)
    if not m:
        print(f'preview.{n}: OpenHarmonyBundledArktsShellBundle is missing', file=sys.stderr)
        ok = False
        continue
    bundle = m.group(1).strip()
    for name in ('modules.abc', 'modules.ui.abc'):
        data = (pack / 'templates' / 'ets' / name).read_bytes()
        if bundle.encode() not in data:
            print(f'preview.{n}: {name} does not contain {bundle!r}', file=sys.stderr)
            ok = False
sys.exit(0 if ok else 1)
PY
then
    pass_ "T1 every pack's bundled shell matches OpenHarmonyBundledArktsShellBundle"
else
    fail_ "T1 a pack's bundled shell and OpenHarmonyBundledArktsShellBundle disagree"
fi

# GET_NETWORK_INFO source pin: Connectivity reads the default network through the NetConn NDK
# and needs this system_grant permission; every shipped pack's matrix and reason string must
# keep the network feature entry (T5 also proves the resolved module.json output).
if python3 - "$W" "$PACK_VERSIONS 1.0.3 1.0.11 1.0.12" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
versions = sys.argv[2].split()
for v in versions:
    pack = root / 'packs' / 'Microsoft.OpenHarmony.Sdk' / v
    text = (pack / 'targets' / 'OpenHarmony.Hap.targets').read_text(encoding='utf-8')
    m = re.search(r'<_OpenHarmonyFeaturePermission Include="ohos\.permission\.GET_NETWORK_INFO">(.*?)</_OpenHarmonyFeaturePermission>', text, re.S)
    assert m, f'{v}: GET_NETWORK_INFO matrix entry missing'
    block = m.group(1)
    assert '<Feature>network</Feature>' in block, f'{v}: GET_NETWORK_INFO is not in the network feature'
    assert '<GrantMode>system_grant</GrantMode>' in block, f'{v}: GET_NETWORK_INFO must be system_grant'
    assert '<Reason>$string:permission_reason_network_info</Reason>' in block, f'{v}: network reason missing'
    strings = json.loads((pack / 'templates' / 'resources' / 'base' / 'element' / 'string.json').read_text(encoding='utf-8'))['string']
    assert any(s['name'] == 'permission_reason_network_info' for s in strings), f'{v}: permission_reason_network_info missing'
PY
then
    pass_ "T1 every shipped pack keeps the network GET_NETWORK_INFO matrix entry and reason string"
else
    fail_ "T1 a shipped pack is missing the network GET_NETWORK_INFO matrix entry/reason string"
fi

# ---- T2/T3: the functional fixture -------------------------------------------------------
section "T2/T3 module.json fixture"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T2/T3 need dotnet (set DOTNET= to run the fixture)"
else
    FIX="$WORK/fixture"
    mkdir -p "$FIX"
    TPL="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/templates/module.json.template"
    python3 - "$FIX" "$TPL" "$REF" <<'PY'
import json, os, sys

fix, template, targets = sys.argv[1:4]
tpl = open(template).read()
values = {
    'BUNDLE_NAME': 'mauidemo.dotnet.springmin.com',
    'VENDOR': 'openharmony',
    'VERSION_CODE': '1',
    'VERSION_NAME': '1.0.0',
    'MIN_API': '60000020',
    'TARGET_API': '60000020',
    'API_RELEASE_TYPE': 'Release',
    'DEBUG': 'true',
    'ABILITY_NAME': 'EntryAbility',
}
perms = ['ohos.permission.ACCESS_BLUETOOTH', 'ohos.permission.PRINT']

def fill(s):
    for k, v in values.items():
        s = s.replace(f'@{k}@', v)
    return s

def with_compile_sdk(s):
    return s.replace('"apiReleaseType":"Release",',
                     '"apiReleaseType":"Release","compileSdkVersion":"6.0.2.130","compileSdkType":"HarmonyOS",')

def with_perms(s):
    body = ','.join('{"name":"%s"}' % p for p in perms)
    cut = len(s.rstrip('}'))
    return s[:cut] + f',"requestPermissions":[{body}]' + '}}'

base = tpl.rstrip('\n')
open(os.path.join(fix, 'expected-A.json'), 'w').write(fill(base) + '\n')
open(os.path.join(fix, 'expected-B.json'), 'w').write(with_perms(with_compile_sdk(fill(base))) + '\n')

# multi-line variant: the JSON pretty-printed with the bundle-name placeholder still in place
pretty = json.dumps(json.loads(fill(base)), indent=2).replace('mauidemo.dotnet.springmin.com', '@BUNDLE_NAME@')
open(os.path.join(fix, 'multi-line.template'), 'w').write(pretty + '\n')
open(os.path.join(fix, 'expected-C.json'), 'w').write(pretty.replace('@BUNDLE_NAME@', 'mauidemo.dotnet.springmin.com') + '\n')

# malformed template: a string value without its closing quote (must fail JSON validation)
bad = fill(base).replace('"vendor":"openharmony"', '"vendor""openharmony"')
open(os.path.join(fix, 'bad-json.template'), 'w').write(bad + '\n')

def items(name, vals):
    return '\n'.join(f'      <{name} Include="{k}"><Value>{v}</Value></{name}>' for k, v in vals.items())

proj = f'''<Project>
  <PropertyGroup>
    <!-- Satisfies the Hap.targets UsingTask evaluation; the codesign task is never run here. -->
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="{targets}" />
  <ItemGroup>
{items('_R', values)}
      <_P Include="{perms[0]}" /><_P Include="{perms[1]}" />
      <_Partial Include="BUNDLE_NAME"><Value>com.example.x</Value></_Partial>
{items('_RBadRaw', dict(values, VERSION_CODE='one'))}
  </ItemGroup>
  <Target Name="Run">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-A.json" Replacements="@(_R)" />
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-B.json" Replacements="@(_R)"
                                   CompileSdkVersion="6.0.2.130" CompileSdkType="HarmonyOS" ExtraPermissions="@(_P)" />
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplMulti)" OutputFile="out-C.json" Replacements="@(_R)" />
  </Target>
  <Target Name="BadMissing">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-bad-missing.json" Replacements="@(_Partial)" />
  </Target>
  <Target Name="BadRaw">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-bad-raw.json" Replacements="@(_RBadRaw)" />
  </Target>
  <Target Name="BadJson">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplBad)" OutputFile="out-bad-json.json" Replacements="@(_R)" />
  </Target>
  <Target Name="Link">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-link.json" Replacements="@(_R)"
                                   AppLinkHosts="example.com;www.example.com" AppLinkDomainVerify="true" />
  </Target>
  <Target Name="BadAppLinkHost">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(TplA)" OutputFile="out-bad-link.json" Replacements="@(_R)"
                                   AppLinkHosts="exa mple.com" />
  </Target>
  <Target Name="DetectNoRoot">
    <CallTarget Targets="_OpenHarmonyDetectToolchain" />
  </Target>
  <Target Name="DetectBadRoot">
    <CallTarget Targets="_OpenHarmonyDetectToolchain" />
  </Target>
</Project>
'''
open(os.path.join(fix, 'fixture.proj'), 'w').write(proj)
print('fixture written')
PY
    run_fixture() { # <target>
        ( cd "$FIX" && "$DOTNET" msbuild fixture.proj -t:"$1" -nologo -v:m \
            -p:TplA="$TPL" -p:TplMulti="$FIX/multi-line.template" -p:TplBad="$FIX/bad-json.template" ) \
            > "$WORK/$1.log" 2>&1
    }

    run_fixture Run
    assert_rc 0 $? "T2 the fixture evaluates and runs"
    for pair in "A:golden API20 placeholders" "B:golden compileSdk+permissions" "C:multi-line template"; do
        out="${pair%%:*}"; label="${pair#*:}"
        if cmp -s "$FIX/expected-$out.json" "$FIX/out-$out.json"; then
            pass_ "T2 $label is byte-identical"
        else
            fail_ "T2 $label differs (see $FIX/out-$out.json)"
        fi
    done

    for target in BadMissing BadRaw BadJson; do
        run_fixture "$target"
        rc=$?
        if [ "$rc" -ne 0 ]; then
            pass_ "T3 $target fails the build (exit $rc)"
        else
            fail_ "T3 $target was accepted (expected a failure)"
        fi
    done
    grep -qF 'no value was supplied' "$WORK/BadMissing.log" && pass_ "T3 BadMissing names the missing placeholder" \
        || fail_ "T3 BadMissing does not name the missing placeholder"
    grep -qF 'must be a JSON literal' "$WORK/BadRaw.log" && pass_ "T3 BadRaw names the JSON-literal requirement" \
        || fail_ "T3 BadRaw does not name the JSON-literal requirement"
    grep -qF 'not valid JSON' "$WORK/BadJson.log" && pass_ "T3 BadJson reports the JSON validation failure" \
        || fail_ "T3 BadJson does not report the JSON validation failure"

    # T2 app links: the hosts become module.json abilities[0].skills[1] (uris + domainVerify)
    # while the home skill element stays first; T3: an invalid host fails the build.
    run_fixture Link
    assert_rc 0 $? "T2 the app-link fixture runs"
    python3 - "$FIX/out-link.json" <<'PY' && pass_ "T2 the app-link skill carries the https uris and domainVerify" || fail_ "T2 the app-link skill is incomplete"
import json, sys
module = json.load(open(sys.argv[1]))['module']
skills = module['abilities'][0]['skills']
assert len(skills) == 2, skills
assert skills[0]['entities'] == ['entity.system.home'], skills[0]
link = skills[1]
assert link['entities'] == ['entity.system.browsable'], link
assert link['actions'] == ['ohos.want.action.viewData'], link
assert link['uris'] == [{'scheme': 'https', 'host': 'example.com'}, {'scheme': 'https', 'host': 'www.example.com'}], link
assert link['domainVerify'] is True, link
PY
    run_fixture BadAppLinkHost
    rc=$?
    if [ "$rc" -ne 0 ]; then
        pass_ "T3 BadAppLinkHost fails the build (exit $rc)"
    else
        fail_ "T3 BadAppLinkHost was accepted (expected a failure)"
    fi
    grep -qF 'is not a host name' "$WORK/BadAppLinkHost.log" && pass_ "T3 BadAppLinkHost names the invalid host" \
        || fail_ "T3 BadAppLinkHost does not name the invalid host"

    # T4: the strict toolchain resolution (no $HOME probe): with neither root set the target
    # fails naming the property, with a bad root it names the missing toolchains/lib.
    ( cd "$FIX" && env -u OHOS_SDK_ROOT -u OHOS_SDK -u OpenHarmonySdkRoot -u OpenHarmonyToolchainDir \
        "$DOTNET" msbuild fixture.proj -t:DetectNoRoot -nologo -v:m -p:OpenHarmonyHapPackage=true \
        -p:OpenHarmonySdkRoot= -p:OpenHarmonyToolchainDir= ) > "$WORK/DetectNoRoot.log" 2>&1
    assert_rc 1 $? "T4 DetectNoRoot fails without an SDK root"
    grep -qF 'Set OpenHarmonySdkRoot (or OHOS_SDK_ROOT)' "$WORK/DetectNoRoot.log" \
        && pass_ "T4 DetectNoRoot names the property to set" \
        || fail_ "T4 DetectNoRoot does not name the property to set"
    ( cd "$FIX" && env -u OHOS_SDK_ROOT -u OHOS_SDK -u OpenHarmonySdkRoot -u OpenHarmonyToolchainDir \
        "$DOTNET" msbuild fixture.proj -t:DetectBadRoot -nologo -v:m -p:OpenHarmonyHapPackage=true \
        -p:OpenHarmonySdkRoot="$WORK/does-not-exist" -p:OpenHarmonyToolchainDir= ) > "$WORK/DetectBadRoot.log" 2>&1
    assert_rc 1 $? "T4 DetectBadRoot fails on a root without toolchains/lib"
    grep -qF 'does not contain toolchains/lib/ohos_packing_tool' "$WORK/DetectBadRoot.log" \
        && pass_ "T4 DetectBadRoot names the missing toolchain path" \
        || fail_ "T4 DetectBadRoot does not name the missing toolchain path"
fi

# ---- T5: feature permissions (fixture) --------------------------------------------------
section "T5 feature permissions"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T5 needs dotnet for the feature-permission fixture"
else
    PERMFIX="$WORK/permfix"
    mkdir -p "$PERMFIX"
    python3 - "$PERMFIX" "$W" "$REF" "$TPL" <<'PY'
import os, shutil, sys
fix, root, targets, template = sys.argv[1:5]
pack_dir = os.path.dirname(os.path.dirname(targets)) + '/'
values = {
    'BUNDLE_NAME': 'com.example.permprobe',
    'VENDOR': 'openharmony',
    'VERSION_CODE': '1',
    'VERSION_NAME': '1.0.0',
    'MIN_API': '60000020',
    'TARGET_API': '60000020',
    'API_RELEASE_TYPE': 'Release',
    'DEBUG': 'true',
    'ABILITY_NAME': 'EntryAbility',
}
items = '\n'.join(f'      <_R Include="{k}"><Value>{v}</Value></_R>' for k, v in values.items())
proj = f'''<Project>
  <PropertyGroup>
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
    <_OpenHarmonySdkPackDir>{pack_dir}</_OpenHarmonySdkPackDir>
  </PropertyGroup>
  <Import Project="{targets}" />
  <ItemGroup>
{items}
  </ItemGroup>
  <Target Name="Emit" DependsOnTargets="_OpenHarmonyResolvePermissions">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(Tpl)" OutputFile="out.json" Replacements="@(_R)"
                                   ExtraPermissions="@(_OpenHarmonyModuleJsonPermission)" />
  </Target>
</Project>
'''
open(os.path.join(fix, 'perm.proj'), 'w').write(proj)

# ACL red control fixture: the same targets with the clipboard entry's Acl mark stripped, so
# 'all' must then declare READ_PASTEBOARD - the primary assertions are load-bearing.
redpack = os.path.join(fix, 'redpack')
os.makedirs(os.path.join(redpack, 'targets'), exist_ok=True)
os.makedirs(os.path.join(redpack, 'tools'), exist_ok=True)
text = open(targets).read()
anchor = text.find('ohos.permission.READ_PASTEBOARD')
mark = text.find('<Acl>true</Acl>', anchor)
end = text.find('</_OpenHarmonyFeaturePermission>', anchor)
assert anchor > 0 and 0 < mark < end, 'clipboard Acl anchor not found in the targets'
open(os.path.join(redpack, 'targets', 'OpenHarmony.Hap.targets'), 'w').write(
    text[:mark] + text[mark + len('<Acl>true</Acl>'):])
shutil.copy(os.path.join(pack_dir, 'tools', 'Microsoft.OpenHarmony.Tasks.dll'),
            os.path.join(redpack, 'tools', 'Microsoft.OpenHarmony.Tasks.dll'))
proj_red = f'''<Project>
  <PropertyGroup>
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
    <_OpenHarmonySdkPackDir>{redpack}/</_OpenHarmonySdkPackDir>
  </PropertyGroup>
  <Import Project="{redpack}/targets/OpenHarmony.Hap.targets" />
  <ItemGroup>
{items}
  </ItemGroup>
  <Target Name="Emit" DependsOnTargets="_OpenHarmonyResolvePermissions">
    <OpenHarmonyGenerateModuleJson TemplateFile="$(Tpl)" OutputFile="out-red.json" Replacements="@(_R)"
                                   ExtraPermissions="@(_OpenHarmonyModuleJsonPermission)" />
  </Target>
</Project>
'''
open(os.path.join(fix, 'perm-red.proj'), 'w').write(proj_red)
PY
    run_perm() { # <args...>
        ( cd "$PERMFIX" && "$DOTNET" msbuild perm.proj -t:Emit -nologo -v:m -p:Tpl="$TPL" \
            -p:TargetPlatformIdentifier=openharmony -p:OpenHarmonyHapPackage=true "$@" ) > "$WORK/T5-case.log" 2>&1
    }
    run_perm -p:OpenHarmonyFeatures=bluetooth
    assert_rc 0 $? "T5 the bluetooth feature resolves"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 the bluetooth entry carries name/reason/usedScene" || fail_ "T5 the bluetooth entry is incomplete"
import json, sys
perms = json.load(open(sys.argv[1]))['module'].get('requestPermissions', [])
assert len(perms) == 1, perms
entry = perms[0]
assert entry['name'] == 'ohos.permission.ACCESS_BLUETOOTH', entry
assert entry['reason'] == '$string:permission_reason_bluetooth', entry
assert entry['usedScene']['abilities'] == ['EntryAbility'], entry
assert entry['usedScene']['when'] == 'inuse', entry
PY
    run_perm -p:OpenHarmonyFeatures=bogus
    assert_rc 1 $? "T5 an unknown feature id fails"
    grep -qF 'unknown feature id' "$WORK/T5-case.log" && pass_ "T5 names the unknown feature" \
        || fail_ "T5 does not name the unknown feature"
    run_perm
    assert_rc 0 $? "T5 no -p keeps the default feature set working"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 the default set declares INTERNET + GET_NETWORK_INFO, never the ACL clipboard permission (network; LAUNCHER-IDENTITY / A)" || fail_ "T5 the default module.json does not declare INTERNET + GET_NETWORK_INFO"
import json, sys
perms = json.load(open(sys.argv[1]))['module']['requestPermissions']
by_name = {p['name']: p for p in perms}
assert len(perms) == 2 and set(by_name) == {
    'ohos.permission.INTERNET', 'ohos.permission.GET_NETWORK_INFO'}, perms
assert 'ohos.permission.READ_PASTEBOARD' not in by_name, perms
entry = by_name['ohos.permission.INTERNET']
assert entry['reason'] == '$string:permission_reason_internet', entry
assert entry['usedScene'] == {'abilities': ['EntryAbility'], 'when': 'inuse'}, entry
netinfo = by_name['ohos.permission.GET_NETWORK_INFO']
assert netinfo['reason'] == '$string:permission_reason_network_info', netinfo
assert netinfo['usedScene'] == {'abilities': ['EntryAbility'], 'when': 'inuse'}, netinfo
PY
    run_perm -p:OpenHarmonyFeatures=none
    assert_rc 0 $? "T5 the none sentinel keeps the legacy build working"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 none emits no requestPermissions (the pre-default behaviour)" || fail_ "T5 the none module.json carries requestPermissions"
import json, sys
assert 'requestPermissions' not in json.load(open(sys.argv[1]))['module']
PY
    grep -qF 'the shipped shell can request permission(s) the app does not declare' "$WORK/T5-case.log" \
        && pass_ "T5 the default set warns about the remaining shell request points" \
        || fail_ "T5 no request-point warning"
    run_perm -p:OpenHarmonyFeatures=all
    assert_rc 0 $? "T5 the 'all' feature selection resolves"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 'all' declares the nine non-ACL permissions once each" || fail_ "T5 'all' declaration set is wrong"
import json, sys
names = [p['name'] for p in json.load(open(sys.argv[1]))['module']['requestPermissions']]
assert len(names) == len(set(names)) == 9, names
for want in ('ohos.permission.ACCESS_BLUETOOTH', 'ohos.permission.APPROXIMATELY_LOCATION',
             'ohos.permission.READ_CALENDAR', 'ohos.permission.WRITE_CALENDAR',
             'ohos.permission.PRINT', 'ohos.permission.INTERNET',
             'ohos.permission.GET_NETWORK_INFO',
             'ohos.permission.CAMERA', 'ohos.permission.MICROPHONE'):
    assert want in names, (want, names)
assert 'ohos.permission.READ_PASTEBOARD' not in names, names
assert 'ohos.permission.READ_CONTACTS' not in names, names
PY
    # ACL subset: ACL-level permissions must not ride 'all'; an explicitly named ACL feature
    # still declares its permission (with the warning pinned below). The Acl-marked clipboard
    # entry is named next to contacts (ordinal order), so 'all' skips both.
    grep -qF "skips the ACL-level feature(s) clipboard;contacts" "$WORK/T5-case.log" && pass_ "T5 'all' names both skipped ACL features" \
        || fail_ "T5 'all' does not name the skipped ACL features"
    run_perm -p:OpenHarmonyFeatures=contacts
    assert_rc 0 $? "T5 an explicitly named ACL feature resolves"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 the explicit contacts feature declares READ_CONTACTS" || fail_ "T5 the explicit contacts declaration is wrong"
import json, sys
perms = json.load(open(sys.argv[1]))['module']['requestPermissions']
assert [p['name'] for p in perms] == ['ohos.permission.READ_CONTACTS'], perms
assert perms[0]['reason'] == '$string:permission_reason_contacts', perms
assert perms[0]['usedScene'] == {'abilities': ['EntryAbility'], 'when': 'inuse'}, perms
PY
    grep -qF "feature 'contacts' declares the ACL-level permission 'ohos.permission.READ_CONTACTS'" "$WORK/T5-case.log" \
        && pass_ "T5 the explicit ACL feature warns about the install hazard" \
        || fail_ "T5 the explicit ACL feature does not warn"
    # ACL-PROFILE: the clipboard feature is back, but ACL-gated - an explicit selection declares
    # READ_PASTEBOARD with reason/usedScene and warns about the install hazard; the default set
    # (asserted above) and 'all' (asserted above) never carry it.
    run_perm -p:OpenHarmonyFeatures=clipboard
    assert_rc 0 $? "T5 an explicitly named ACL clipboard feature resolves"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 the explicit clipboard feature declares READ_PASTEBOARD with reason/usedScene" || fail_ "T5 the explicit clipboard declaration is wrong"
import json, sys
perms = json.load(open(sys.argv[1]))['module']['requestPermissions']
assert [p['name'] for p in perms] == ['ohos.permission.READ_PASTEBOARD'], perms
assert perms[0]['reason'] == '$string:permission_reason_clipboard', perms
assert perms[0]['usedScene'] == {'abilities': ['EntryAbility'], 'when': 'inuse'}, perms
PY
    grep -qF "feature 'clipboard' declares the ACL-level permission 'ohos.permission.READ_PASTEBOARD'" "$WORK/T5-case.log" \
        && pass_ "T5 the explicit clipboard feature warns about the install hazard" \
        || fail_ "T5 the explicit clipboard feature does not warn"
    run_perm -p:OpenHarmonyFeatures=bluetooth -p:OpenHarmonyRequireDeclaredRequestPoints=true
    assert_rc 1 $? "T5 the strict request-point mode fails on an undeclared point"
    grep -qF 'does not declare' "$WORK/T5-case.log" && pass_ "T5 strict mode names the undeclared points" \
        || fail_ "T5 strict mode does not name the undeclared points"
    run_perm '-p:OpenHarmonyExtraPermissions="ohos.permission.VIBRATE"'
    assert_rc 0 $? "T5 the raw extra-permission escape hatch still works"
    grep -qF 'raw permission' "$WORK/T5-case.log" && pass_ "T5 flags a raw permission without a reason" \
        || fail_ "T5 does not flag the raw permission"
    python3 - "$PERMFIX/out.json" <<'PY' && pass_ "T5 the raw extra keeps the minimal entry form next to the default network permissions" || fail_ "T5 the raw extra entry changed"
import json, sys
perms = json.load(open(sys.argv[1]))['module']['requestPermissions']
assert perms == [
    {'name': 'ohos.permission.INTERNET', 'reason': '$string:permission_reason_internet',
     'usedScene': {'abilities': ['EntryAbility'], 'when': 'inuse'}},
    {'name': 'ohos.permission.GET_NETWORK_INFO', 'reason': '$string:permission_reason_network_info',
     'usedScene': {'abilities': ['EntryAbility'], 'when': 'inuse'}},
    {'name': 'ohos.permission.VIBRATE'},
], perms
PY
    # ACL red control: the scratch copy (PERMFIX/redpack) dropped the clipboard entry's
    # <Acl>true</Acl>; 'all' must then declare READ_PASTEBOARD next to the eight non-ACL
    # permissions (nine names) - the 'all'/default exclusions above are load-bearing.
    ( cd "$PERMFIX" && "$DOTNET" msbuild perm-red.proj -t:Emit -nologo -v:m -p:Tpl="$TPL" \
        -p:TargetPlatformIdentifier=openharmony -p:OpenHarmonyHapPackage=true -p:OpenHarmonyFeatures=all ) > "$WORK/T5-red.log" 2>&1
    assert_rc 0 $? "T5 the Acl-stripped red control resolves"
    python3 - "$PERMFIX/out-red.json" <<'PY' && pass_ "T5 the red control: without the Acl mark 'all' declares READ_PASTEBOARD" || fail_ "T5 the red control did not flip the 'all' set (see $WORK/T5-red.log)"
import json, sys
names = [p['name'] for p in json.load(open(sys.argv[1]))['module']['requestPermissions']]
assert len(names) == len(set(names)) == 10, names
assert 'ohos.permission.READ_PASTEBOARD' in names, names
assert 'ohos.permission.READ_CONTACTS' not in names, names
PY
fi

# ---- T6: device install + grant (hdc-gated) ---------------------------------------------
section "T6 device install + grant"
HDC="$(command -v hdc 2>/dev/null || true)"
DEVICE=""
if [ -n "$HDC" ]; then
    DEVICE="$("$HDC" list targets 2>/dev/null | head -1)"
fi
HAP="${OHOS_TEST_HAP:-}"
if [ -z "$DEVICE" ]; then
    skip_ "T6 no hdc device attached; run on a device with OHOS_TEST_HAP=<signed hap> to verify install + grant"
elif [ -z "$HAP" ] || [ ! -f "$HAP" ]; then
    skip_ "T6 set OHOS_TEST_HAP=<signed hap> to run the install + grant integration"
else
    BUNDLE="$(python3 - "$HAP" <<'PY'
import json, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    print(json.loads(z.read('module.json'))['app']['bundleName'])
PY
)"
    "$HDC" install -r "$HAP" > "$WORK/T6-install.log" 2>&1
    assert_rc 0 $? "T6 hdc install accepts the hap"
    "$HDC" shell bm dump -n "$BUNDLE" > "$WORK/T6-dump.json" 2>&1
    assert_rc 0 $? "T6 bm dump reports the installed bundle"
    python3 - "$WORK/T6-dump.json" <<'PY' && pass_ "T6 the installed requestPermissions carry reason+usedScene" \
        || fail_ "T6 the installed requestPermissions are incomplete (see $WORK/T6-dump.json)"
import json, sys
text = open(sys.argv[1]).read()
start = text.find('{')
data = json.loads(text[start:]) if start >= 0 else json.loads(text)
# bm dump emits a list (or a single object) of modules; collect requestPermissions.
records = data if isinstance(data, list) else [data]
found = []
for record in records:
    for module in (record.get('moduleInfos') or record.get('moduleInfo') or [record]):
        found.extend(module.get('requestPermissions') or [])
assert found, 'no requestPermissions in bm dump'
for entry in found:
    assert entry.get('name'), entry
    assert entry.get('reason'), entry
    assert entry.get('usedScene'), entry
print('    requestPermissions:', ', '.join(e['name'] for e in found))
PY
    # System-grant permissions (INTERNET/PRINT) must already be granted at install time; the
    # user_grant entries stay ungranted until the app requests them, which UI automation drives.
    "$HDC" shell atm dump -n "$BUNDLE" > "$WORK/T6-atm.log" 2>&1 || true
    if grep -qE 'INTERNET|PRINT' "$WORK/T6-atm.log"; then
        pass_ "T6 atm dump reports the system-grant permissions (full log: $WORK/T6-atm.log)"
    else
        skip_ "T6 atm dump shape not recognized on this device; inspect $WORK/T6-atm.log"
    fi
    pass_ "T6 device evidence kept in $WORK (install/dump/atm logs)"
fi

# ---- T7: runtime mode switch (fixture) --------------------------------------------------
section "T7 runtime mode switch"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T7 needs dotnet for the runtime-mode fixture"
else
    RF="$WORK/runtimefix"
    mkdir -p "$RF/publish-empty" "$RF/publish" "$RF/pack/native"
    : > "$RF/publish/libHelloApp.so"
    printf 'pack-coreclr' > "$RF/pack/native/libcoreclr.so"
    printf 'pack-interp' > "$RF/pack/libclrinterpreter.so"
    python3 - "$RF" "$REF" <<'PY'
import os, sys

fix, targets = sys.argv[1:3]
proj = f'''<Project>
  <PropertyGroup>
    <!-- Satisfies the Hap.targets UsingTask evaluation; the codesign task is never run here. -->
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="{targets}" />
  <Target Name="StageMode">
    <CallTarget Targets="_OpenHarmonyStageRuntimeMode" />
  </Target>
</Project>
'''
open(os.path.join(fix, 'mode.proj'), 'w').write(proj)
print('runtime-mode fixture written')
PY
    run_mode() { # <log name> <args...>
        _rm_log="$1"
        shift
        ( cd "$RF" && "$DOTNET" msbuild mode.proj -t:StageMode -nologo -v:m \
            -p:OpenHarmonyHapPackage=true -p:TargetPlatformIdentifier=openharmony \
            -p:OpenHarmonyHapStageDir="$RF/stage" -p:TargetFileName=HelloApp.dll "$@" ) \
            > "$WORK/$_rm_log.log" 2>&1
    }
    mode_marker() { cat "$RF/stage/libs/arm64-v8a/runtime-mode.txt" 2>/dev/null; }

    rm -rf "$RF/stage"
    run_mode ModeInvalid -p:OpenHarmonyRuntimeMode=full
    assert_rc 1 $? "T7 an invalid OpenHarmonyRuntimeMode fails the build"
    grep -qF "OpenHarmonyRuntimeMode 'full' is not a runtime mode" "$WORK/ModeInvalid.log" \
        && pass_ "T7 the invalid value names the accepted modes" \
        || fail_ "T7 the invalid-mode error does not name jit/aot/interp"

    rm -rf "$RF/stage"
    run_mode ModeDefault
    assert_rc 0 $? "T7 the default runtime mode stages"
    if [ "$(mode_marker)" = "jit" ]; then
        pass_ "T7 the default marker is libs/arm64-v8a/runtime-mode.txt=jit"
    else
        fail_ "T7 the default marker is '$(mode_marker)' (expected jit)"
    fi
    grep -qF "runtime mode 'jit' written to libs/arm64-v8a/runtime-mode.txt" "$WORK/ModeDefault.log" \
        && pass_ "T7 the stage logs the marker path" \
        || fail_ "T7 the marker log line is missing"

    rm -rf "$RF/stage"
    run_mode ModeAotMissing -p:OpenHarmonyRuntimeMode=aot -p:PublishDir="$RF/publish-empty"
    assert_rc 1 $? "T7 aot without the NativeAOT app library fails"
    grep -qF 'requires the NativeAOT application library libHelloApp.so' "$WORK/ModeAotMissing.log" \
        && grep -qF 'the aot-haps build' "$WORK/ModeAotMissing.log" \
        && pass_ "T7 the aot error names libHelloApp.so and the aot-haps publish flags" \
        || fail_ "T7 the aot error does not point at the AOT publish flags"

    rm -rf "$RF/stage"
    run_mode ModeAot -p:OpenHarmonyRuntimeMode=aot -p:PublishDir="$RF/publish" -p:OpenHarmonyValidateAotAppLibrary=false
    assert_rc 0 $? "T7 aot with the application library stages"
    [ "$(mode_marker)" = "aot" ] && pass_ "T7 the aot marker is runtime-mode.txt=aot" \
                                  || fail_ "T7 the aot marker is '$(mode_marker)'"

    rm -rf "$RF/stage"
    run_mode ModeInterp -p:OpenHarmonyRuntimeMode=interp -p:OpenHarmonyInterpreterPack="$RF/pack"
    assert_rc 0 $? "T7 interp with the interpreter pack stages"
    if [ "$(mode_marker)" = "interp" ] &&
       cmp -s "$RF/pack/native/libcoreclr.so" "$RF/stage/libs/arm64-v8a/libcoreclr.so" &&
       cmp -s "$RF/pack/libclrinterpreter.so" "$RF/stage/libs/arm64-v8a/libclrinterpreter.so"; then
        pass_ "T7 the interp marker plus both pack libraries (<dir>/ + native/) are staged"
    else
        fail_ "T7 the interp marker or the staged pack libraries are wrong"
    fi
    grep -qF 'staged the interpreter pack (libcoreclr.so + libclrinterpreter.so)' "$WORK/ModeInterp.log" \
        && pass_ "T7 the interp staging reports the replaced natives" \
        || fail_ "T7 the interp staging message is missing"

    rm -rf "$RF/stage"
    mkdir -p "$RF/pack-broken"
    printf 'pack-coreclr' > "$RF/pack-broken/libcoreclr.so"
    run_mode ModeInterpBroken -p:OpenHarmonyRuntimeMode=interp -p:OpenHarmonyInterpreterPack="$RF/pack-broken"
    assert_rc 1 $? "T7 an interpreter pack without libclrinterpreter.so fails"
    grep -qF 'carries no libclrinterpreter.so' "$WORK/ModeInterpBroken.log" \
        && pass_ "T7 the incomplete pack error names libclrinterpreter.so" \
        || fail_ "T7 the incomplete-pack error does not name the missing library"

    rm -rf "$RF/stage"
    run_mode ModePackJit -p:OpenHarmonyRuntimeMode=jit -p:OpenHarmonyInterpreterPack="$RF/pack"
    assert_rc 1 $? "T7 the interpreter pack outside interp mode fails"
    grep -qF 'only meaningful with OpenHarmonyRuntimeMode=interp' "$WORK/ModePackJit.log" \
        && pass_ "T7 the pack/mode mismatch error names the interp mode" \
        || fail_ "T7 the pack/mode mismatch error is missing"
fi

# ---- T8: payload-in-libs device compat default (fixture) --------------------------------
# DEVCOMPAT-DEFAULT: the pack targets default OpenHarmonyHapPayloadInLibsDeviceCompat to true,
# so a default publish normalizes the staged libs copy (extension-less -> .so/.bin, exactly
# 4096 B -> +4 B) while the dotnet.zip fallback keeps the original names/bytes and the marker
# (entries/payloadEntries/zipSha256) keeps its count/identity semantics. false stays the
# escape hatch: the raw names/bytes plus the warning naming the incompatible files.
section "T8 payload-in-libs device compat default"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T8 needs dotnet for the payload fixture"
else
    PF="$WORK/payloadfix"
    mkdir -p "$PF/src/wwwroot"
    python3 - "$PF" <<'PY'
import hashlib, os, sys
fix = sys.argv[1]
src = os.path.join(fix, 'src')
open(os.path.join(src, 'createdump'), 'wb').write(b'\x7fELF' + b'\x01' * 8)   # extension-less ELF
open(os.path.join(src, 'notes'), 'wb').write(b'no extension, not ELF')        # extension-less non-ELF
open(os.path.join(src, 'exact.dll'), 'wb').write(b'\x00' * 4096)              # exactly one fs-verity block
open(os.path.join(src, 'keep.dll'), 'wb').write(b'keep')                      # untouched
open(os.path.join(src, 'wwwroot', 'index.html'), 'wb').write(b'<html></html>')  # nested (Blazor-style) payload
zip_path = os.path.join(fix, 'dotnet.zip')
open(zip_path, 'wb').write(b'zip-fallback-original')                          # the fallback identity
open(zip_path + '.sha256', 'w').write(hashlib.sha256(open(zip_path, 'rb').read()).hexdigest())
print('payload fixture written')
PY
    python3 - "$PF" "$REF" <<'PY'
import os, sys
fix, targets = sys.argv[1:3]
proj = f'''<Project>
  <PropertyGroup>
    <MicrosoftNETBuildTasksAssembly>$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="{targets}" />
  <Target Name="StagePayload">
    <Message Importance="high" Text="T8 compat=[$(OpenHarmonyHapPayloadInLibsDeviceCompat)]" />
    <OpenHarmonyStagePayloadLibs SourceDirectory="$(PayloadSrc)"
                                 DestinationDirectory="$(PayloadDst)"
                                 DeviceCompat="$(OpenHarmonyHapPayloadInLibsDeviceCompat)">
      <Output TaskParameter="CopiedCount" PropertyName="PayloadCopiedCount" />
      <Output TaskParameter="CopiedBytes" PropertyName="PayloadCopiedBytes" />
      <Output TaskParameter="CompatRewrites" PropertyName="PayloadCompatRewrites" />
    </OpenHarmonyStagePayloadLibs>
    <OpenHarmonyWritePayloadMarker DestinationDirectory="$(PayloadDst)"
                                   MarkerFileName=".dotnet-payload.json"
                                   Assembly="probe.dll"
                                   PayloadEntries="$(PayloadCopiedCount)"
                                   PayloadBytes="$(PayloadCopiedBytes)"
                                   ZipEntries="7"
                                   ZipFile="$(PayloadZip)" />
    <Message Importance="high" Text="T8 copied=$(PayloadCopiedCount) bytes=$(PayloadCopiedBytes) rewrites=$(PayloadCompatRewrites)" />
  </Target>
</Project>
'''
open(os.path.join(fix, 'payload.proj'), 'w').write(proj)
print('payload fixture project written')
PY
    run_payload() { # <log name> <destination> <args...>
        _pl_log="$1"; _pl_dst="$2"
        shift 2
        ( cd "$PF" && "$DOTNET" msbuild payload.proj -t:StagePayload -nologo -v:m \
            -p:OpenHarmonyHapPackage=true -p:TargetPlatformIdentifier=openharmony \
            -p:PayloadSrc="$PF/src" -p:PayloadDst="$_pl_dst" -p:PayloadZip="$PF/dotnet.zip" "$@" ) \
            > "$WORK/$_pl_log.log" 2>&1
    }
    assert_payload_marker() { # <stage dir> <expected entries> <expected payloadEntries> <expected payloadBytes> <label>
        if python3 - "$PF/dotnet.zip" "$1" "$2" "$3" "$4" <<'PY'
import hashlib, json, os, sys
zip_path, stage, entries, payload_entries, payload_bytes = sys.argv[1:6]
marker = json.load(open(os.path.join(stage, '.dotnet-payload.json')))
real = [f for f in os.listdir(stage) if f != '.dotnet-payload.json']
assert marker['entries'] == int(entries), (marker['entries'], entries)
assert marker['payloadEntries'] == int(payload_entries), (marker['payloadEntries'], payload_entries)
assert marker['payloadBytes'] == int(payload_bytes), (marker['payloadBytes'], payload_bytes)
assert marker['zipEntries'] == 7, marker
assert marker['zipSha256'] == hashlib.sha256(open(zip_path, 'rb').read()).hexdigest(), marker
assert marker['assembly'] == 'probe.dll', marker
assert len(real) == int(entries), (len(real), entries)
PY
        then
            pass_ "$5"
        else
            fail_ "$5 (see $1/.dotnet-payload.json)"
        fi
    }

    # Default: the property resolves true, the staging rewrites and the status line shows.
    run_payload T8-default "$PF/stage-default"
    assert_rc 0 $? "T8 the default fixture stages"
    grep -qF 'T8 compat=[true]' "$WORK/T8-default.log" && pass_ "T8 the pack default resolves OpenHarmonyHapPayloadInLibsDeviceCompat=true" \
        || fail_ "T8 the pack default is not true"
    grep -qF 'device compat: enabled' "$WORK/T8-default.log" && pass_ "T8 the default build logs the device-compat status line" \
        || fail_ "T8 the device-compat status line is missing"
    grep -qF 'dotnet.zip keeps the original names/bytes' "$WORK/T8-default.log" && pass_ "T8 the status line promises the zip fallback" \
        || fail_ "T8 the status line does not mention the zip fallback"
    [ -f "$PF/stage-default/createdump.so" ] && [ ! -e "$PF/stage-default/createdump" ] \
        && pass_ "T8 the default stages the extension-less ELF as createdump.so" \
        || fail_ "T8 the extension-less ELF was not normalized to .so"
    [ -f "$PF/stage-default/notes.bin" ] && [ ! -e "$PF/stage-default/notes" ] \
        && pass_ "T8 the default stages the extension-less non-ELF as notes.bin" \
        || fail_ "T8 the extension-less non-ELF was not normalized to .bin"
    [ "$(wc -c < "$PF/stage-default/exact.dll")" = 4100 ] && pass_ "T8 the default pads the 4096-byte file to 4100" \
        || fail_ "T8 the 4096-byte file was not padded"
    [ "$(cat "$PF/stage-default/keep.dll")" = keep ] && [ -f "$PF/stage-default/wwwroot/index.html" ] \
        && pass_ "T8 the default keeps other payload entries and the nested layout untouched" \
        || fail_ "T8 an untouched payload entry changed"
    assert_payload_marker "$PF/stage-default" 5 5 4150 "the normalized marker counts and the fallback zip identity hold"

    # Escape hatch: false keeps the previous names/bytes and warns instead.
    run_payload T8-escape "$PF/stage-escape" -p:OpenHarmonyHapPayloadInLibsDeviceCompat=false
    assert_rc 0 $? "T8 the escape-hatch fixture stages"
    grep -qF 'T8 compat=[false]' "$WORK/T8-escape.log" && pass_ "T8 -p:OpenHarmonyHapPayloadInLibsDeviceCompat=false reaches the task" \
        || fail_ "T8 the escape hatch did not reach the task"
    grep -qF 'device compat: enabled' "$WORK/T8-escape.log" && fail_ "T8 the escape hatch still logs the enabled status line" \
        || pass_ "T8 the escape hatch does not log the enabled status line"
    grep -qF 'cannot be installed on enforcing device images' "$WORK/T8-escape.log" \
        && pass_ "T8 the escape hatch warns about enforcing images" \
        || fail_ "T8 the escape hatch warning is missing"
    [ -f "$PF/stage-escape/createdump" ] && [ ! -e "$PF/stage-escape/createdump.so" ] \
        && [ "$(wc -c < "$PF/stage-escape/exact.dll")" = 4096 ] \
        && pass_ "T8 the escape hatch keeps the raw names and bytes" \
        || fail_ "T8 the escape hatch rewrote the staged payload"
    assert_payload_marker "$PF/stage-escape" 5 5 4146 "the escape-hatch marker keeps the raw byte count"

    # AOT + interp swap shape: runtime natives and the interpreter swap are staged before the
    # payload, so the payload staging must not touch them and the marker counts them all.
    mkdir -p "$PF/stage-runtime"
    printf 'stock-coreclr' > "$PF/stage-runtime/libcoreclr.so"
    printf 'interp-coreclr' > "$PF/stage-runtime/libclrinterpreter.so"
    printf 'aot-app-lib' > "$PF/stage-runtime/libhello-maui-app.so"
    printf 'interp' > "$PF/stage-runtime/runtime-mode.txt"
    run_payload T8-runtime "$PF/stage-runtime"
    assert_rc 0 $? "T8 the pre-staged AOT/interp runtime fixture stages"
    [ "$(cat "$PF/stage-runtime/libcoreclr.so")" = stock-coreclr ] && [ "$(cat "$PF/stage-runtime/libclrinterpreter.so")" = interp-coreclr ] \
        && [ "$(cat "$PF/stage-runtime/libhello-maui-app.so")" = aot-app-lib ] && [ "$(cat "$PF/stage-runtime/runtime-mode.txt")" = interp ] \
        && pass_ "T8 the payload staging leaves the pre-staged AOT/interp natives untouched" \
        || fail_ "T8 the payload staging changed a pre-staged runtime native"
    [ -f "$PF/stage-runtime/createdump.so" ] && pass_ "T8 the normalization also applies next to AOT/interp natives" \
        || fail_ "T8 the normalization did not apply next to the runtime natives"
    assert_payload_marker "$PF/stage-runtime" 9 5 4150 "the AOT/interp marker counts the pre-staged natives plus the payload"
fi

# ---- T9: OpenHarmonyAppLinkHosts -> packed hap (fixture) --------------------------------
# The end-to-end half of the P2c contract that T2 checks at task level: the real targets stage and
# pack a fixture hap, and the packed manifest must agree with the property. Offline: the local
# OpenHarmony SDK toolchain only (no device, no network).
section "T9 app-link property -> packed hap (fixture)"
SDK_ROOT="${OHOS_SDK_ROOT:-${OpenHarmonySdkRoot:-}}"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T9 needs dotnet for the fixture hap"
elif [ -z "$SDK_ROOT" ] || [ ! -f "$SDK_ROOT/toolchains/lib/ohos_packing_tool" ] || [ ! -f "$SDK_ROOT/toolchains/restool" ]; then
    skip_ "T9 needs OHOS_SDK_ROOT with toolchains/lib/ohos_packing_tool and toolchains/restool (set OHOS_SDK_ROOT to run)"
else
    DOTNET_REAL="$(readlink -f "$(command -v "$DOTNET")" 2>/dev/null || command -v "$DOTNET")"
    TASKS_DLL="$(dirname "$DOTNET_REAL")/sdk/$("$DOTNET" --version 2>/dev/null)/Sdks/Microsoft.NET.Sdk/tools/net11.0/Microsoft.NET.Build.Tasks.dll"
    if [ ! -f "$TASKS_DLL" ] || ! tr -d '\0' < "$TASKS_DLL" | grep -aq "OpenHarmonyCodesign"; then
        skip_ "T9 needs an OpenHarmony-enabled dotnet (Microsoft.NET.Build.Tasks.dll with the ElfSigner task)"
    else
        LINKFIX="$WORK/linkfix"
        rm -rf "$LINKFIX"
        mkdir -p "$LINKFIX/publish"
        printf 'probe payload' > "$LINKFIX/publish/probe.dll"
        cp "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/hosts/arm64-v8a/libopenharmonyhost.so" "$LINKFIX/publish/libprobe.so"
        PACKDIR="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/"
        python3 - "$LINKFIX" "$REF" "$PACKDIR" <<'PY'
import os, sys
fix, targets, packdir = sys.argv[1:4]
proj = f'''<Project>
  <PropertyGroup>
    <AssemblyName>linkprobe</AssemblyName>
    <OutputPath>bin/e2e/</OutputPath>
    <RuntimeIdentifier>openharmony-arm64</RuntimeIdentifier>
    <TargetFileName>probe.dll</TargetFileName>
    <PublishDir>publish/</PublishDir>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <OpenHarmonyHapSigning>false</OpenHarmonyHapSigning>
    <OpenHarmonyBundleName>com.example.linkprobe</OpenHarmonyBundleName>
    <!-- T9 checks packaging, not launchability: use the bundled headless shell explicitly.
         The shell is compiled for mauidemo.dotnet.springmin.com; a real app bundle needs a
         shell rebuilt for that bundle (see the T12 bundle gate and the packaging doc). -->
    <OpenHarmonyArktsModulesAbc>{packdir}/templates/ets/modules.abc</OpenHarmonyArktsModulesAbc>
    <OpenHarmonyHapStageDir>stage/</OpenHarmonyHapStageDir>
    <_OpenHarmonySdkPackDir>{packdir}</_OpenHarmonySdkPackDir>
  </PropertyGroup>
  <Import Project="{targets}" />
  <!-- T9 keeps the real hybrid staging target: a project without Microsoft.Maui.dll must
       make the empty batching a no-op instead of failing with MSB4044. -->
  <!-- Optional host Exec workaround (see the probe below); absent on healthy hosts. -->
  <Import Project="$(ExecHook)" Condition=" '$(ExecHook)' != '' and Exists('$(ExecHook)') " />
</Project>
'''
open(os.path.join(fix, 'linkfix.proj'), 'w').write(proj)
PY
        # Hosts whose built-in Exec task writes a Windows batch wrapper (the OpenHarmony sandbox):
        # probe once and substitute an in-process sh Exec, so the shipped target bodies and command
        # strings are exercised unmodified.
        EXEC_HOOK=""
        cat > "$WORK/t9-execprobe.proj" <<'EOF'
<Project>
  <Target Name="P"><Exec Command="true" /></Target>
</Project>
EOF
        if ! ( cd "$WORK" && "$DOTNET" msbuild t9-execprobe.proj -t:P -nologo -v:q ) >/dev/null 2>&1; then
            EXEC_HOOK="$WORK/t9-exec-hook.targets"
            cat > "$EXEC_HOOK" <<'EOF'
<Project>
  <!-- T9 fallback: override the built-in Exec with an in-process /bin/sh runner for hosts whose
       Exec task writes a Windows batch wrapper (verified on the OpenHarmony sandbox). -->
  <UsingTask TaskName="Exec" TaskFactory="RoslynCodeTaskFactory" AssemblyFile="$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll">
    <ParameterGroup>
      <Command ParameterType="System.String" Required="true" />
      <WorkingDirectory ParameterType="System.String" Required="false" />
      <IgnoreExitCode ParameterType="System.Boolean" Required="false" />
    </ParameterGroup>
    <Task>
      <Code Type="Fragment" Language="cs"><![CDATA[
        var script = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "msbuild-exec-" + System.Guid.NewGuid().ToString("N") + ".sh");
        System.IO.File.WriteAllText(script, "#!/bin/sh\n" + Command + "\n");
        var psi = new System.Diagnostics.ProcessStartInfo("/bin/sh", script) { UseShellExecute = false };
        if (!string.IsNullOrEmpty(WorkingDirectory)) { psi.WorkingDirectory = WorkingDirectory; }
        var process = System.Diagnostics.Process.Start(psi);
        process.WaitForExit();
        System.IO.File.Delete(script);
        if (process.ExitCode != 0 && !IgnoreExitCode) { Log.LogError("Command exited with code " + process.ExitCode + ": " + Command); }
      ]]></Code>
    </Task>
  </UsingTask>
</Project>
EOF
            log "  T9 note: the built-in Exec task is broken on this host; the fixture uses the in-process sh Exec"
        fi
        run_link() { # <log label> <extra msbuild args...>
            _link_log="$1"; shift
            ( cd "$LINKFIX" && "$DOTNET" msbuild linkfix.proj -t:_OpenHarmonyPackHap -nologo -v:m \
                -p:OpenHarmonySdkRoot="$SDK_ROOT" -p:MicrosoftNETBuildTasksAssembly="$TASKS_DLL" \
                -p:ExecHook="$EXEC_HOOK" "$@" ) > "$WORK/$_link_log.log" 2>&1
        }
        HAP="$LINKFIX/bin/e2e/openharmony-arm64/linkprobe-unsigned.hap"
        check_link_hap() { # <hap> <expected hosts> <true|false> <staged module.json>
            python3 - "$1" "$2" "$3" "$4" <<'PY'
import json, os, sys, zipfile
hap, expected, gate, staged = sys.argv[1:5]
hosts = [h for h in expected.split(';') if h]
z = zipfile.ZipFile(hap)
module = json.loads(z.read('module.json'))
abilities = module['module']['abilities']
assert len(abilities) == 1, abilities
skills = abilities[0]['skills']
assert len(skills) == 2, skills
assert skills[0]['entities'] == ['entity.system.home'], skills[0]
assert skills[0]['actions'] == ['action.system.home'], skills[0]
link = skills[1]
assert link['entities'] == ['entity.system.browsable'], link
assert link['actions'] == ['ohos.want.action.viewData'], link
assert link['uris'] == [{'scheme': 'https', 'host': h} for h in hosts], link
if gate == 'true':
    assert link.get('domainVerify') is True, link
else:
    assert 'domainVerify' not in link, link
app = json.loads(z.read('resources/rawfile/app.json'))
assert app.get('linkHosts') == hosts, app
assert app.get('assembly') == 'probe.dll', app
# The packed manifest must be the staged one (JSON-equal; the packer only strips the final \n).
if os.path.exists(staged):
    assert module == json.load(open(staged)), 'packed module.json differs from the staged manifest'
PY
        }
        check_webauth_hap() { # <hap> <staged module.json>
            python3 - "$1" "$2" <<'PY'
import json, os, sys, zipfile
hap, staged = sys.argv[1:3]
z = zipfile.ZipFile(hap)
module = json.loads(z.read('module.json'))
abilities = module['module']['abilities']
assert len(abilities) == 1, abilities
skills = abilities[0]['skills']
assert len(skills) == 3, skills
assert skills[0]['entities'] == ['entity.system.home'], skills[0]
assert skills[1]['uris'] == [{'scheme': 'https', 'host': 'example.com'}], skills[1]
assert skills[1].get('domainVerify') is True, skills[1]
callbacks = skills[2]
assert callbacks['entities'] == ['entity.system.browsable'], callbacks
assert callbacks['actions'] == ['ohos.want.action.viewData'], callbacks
assert callbacks['uris'] == [{'scheme': 'myapp', 'host': 'callback'}, {'scheme': 'custom'}], callbacks
app = json.loads(z.read('resources/rawfile/app.json'))
assert app.get('linkHosts') == ['example.com'], app
# The packed manifest must be the staged one (JSON-equal; the packer only strips the final \n).
if os.path.exists(staged):
    assert module == json.load(open(staged)), 'packed module.json differs from the staged manifest'
PY
        }
        rm -rf "$LINKFIX/bin" "$LINKFIX/stage"
        run_link T9-badhost -p:OpenHarmonyAppLinkHosts='exa mple.com'
        rc=$?
        [ "$rc" -ne 0 ] && pass_ "T9 an invalid app-link host fails the staged hap build (exit $rc)" \
                        || fail_ "T9 an invalid app-link host was accepted"
        grep -qF 'is not a host name' "$WORK/T9-badhost.log" \
            && pass_ "T9 the invalid-host error names the host rule" \
            || fail_ "T9 the invalid-host error does not name the host rule"
        [ ! -e "$HAP" ] && pass_ "T9 the failed build leaves no hap behind" \
                        || fail_ "T9 the failed build left a hap behind"
        rm -rf "$LINKFIX/bin" "$LINKFIX/stage"
        run_link T9-default -p:OpenHarmonyAppLinkHosts='example.com%3Bwww.example.com'
        rc=$?
        [ "$rc" -eq 0 ] && [ -f "$HAP" ] && pass_ "T9 the fixture packs a hap with two app-link hosts (exit 0)" \
                                          || fail_ "T9 the fixture hap build failed (exit $rc; see $WORK/T9-default.log)"
        if [ -f "$HAP" ]; then
            check_link_hap "$HAP" 'example.com;www.example.com' true "$LINKFIX/stage/module.json" \
                && pass_ "T9 the packed module.json uris + domainVerify and app.json linkHosts match OpenHarmonyAppLinkHosts" \
                || fail_ "T9 the packed hap disagrees with OpenHarmonyAppLinkHosts (see $HAP)"
        fi
        rm -rf "$LINKFIX/bin" "$LINKFIX/stage"
        run_link T9-noverify -p:OpenHarmonyAppLinkHosts='example.com%3Bwww.example.com' -p:OpenHarmonyAppLinkDomainVerify=false
        rc=$?
        [ "$rc" -eq 0 ] && [ -f "$HAP" ] || fail_ "T9 the domainVerify=false fixture build failed (exit $rc; see $WORK/T9-noverify.log)"
        if [ -f "$HAP" ]; then
            check_link_hap "$HAP" 'example.com;www.example.com' false "$LINKFIX/stage/module.json" \
                && pass_ "T9 OpenHarmonyAppLinkDomainVerify=false keeps the uris and drops the gate in the packed hap" \
                || fail_ "T9 the domainVerify=false packed hap is wrong (see $HAP)"
        fi
        # T10 (same fixture, same conditions): OpenHarmonyWebAuthenticatorCallbackUrls adds its
        # own browsable/viewData skill element next to the app-link one; an invalid route fails
        # the build with the route rule named and leaves no hap.
        rm -rf "$LINKFIX/bin" "$LINKFIX/stage"
        run_link T10-webauth -p:OpenHarmonyAppLinkHosts='example.com' -p:OpenHarmonyWebAuthenticatorCallbackUrls='myapp://callback%3Bcustom'
        rc=$?
        [ "$rc" -eq 0 ] && [ -f "$HAP" ] && pass_ "T10 the fixture packs a hap with app links and webauth callback routes (exit 0)" \
                                          || fail_ "T10 the webauth fixture hap build failed (exit $rc; see $WORK/T10-webauth.log)"
        if [ -f "$HAP" ]; then
            check_webauth_hap "$HAP" "$LINKFIX/stage/module.json" \
                && pass_ "T10 the packed module.json carries the callback-route skill next to the app-link skill" \
                || fail_ "T10 the packed hap disagrees with OpenHarmonyWebAuthenticatorCallbackUrls (see $HAP)"
        fi
        rm -rf "$LINKFIX/bin" "$LINKFIX/stage"
        run_link T10-badroute -p:OpenHarmonyWebAuthenticatorCallbackUrls='exa mple'
        rc=$?
        [ "$rc" -ne 0 ] && pass_ "T10 an invalid callback route fails the staged hap build (exit $rc)" \
                        || fail_ "T10 an invalid callback route was accepted"
        grep -qF 'is not a callback route' "$WORK/T10-badroute.log" \
            && pass_ "T10 the invalid-route error names the route rule" \
            || fail_ "T10 the invalid-route error does not name the route rule"
        [ ! -e "$HAP" ] && pass_ "T10 the failed build leaves no hap behind" \
                        || fail_ "T10 the failed build left a hap behind"

        # ---- T11: launcher identity (LAUNCHER-IDENTITY, 2026-10-12) ----------------------
        # The active pack (preview.28) must pack the identity a device launcher can resolve:
        # the resources.index is compiled on the V2 path (RestoolV2 header - the legacy V1
        # index a minAPIVersion below 60000020 produced is unreadable on current devices),
        # restool's id-resolved manifest replaces the staged module.json (app labelId/iconId
        # plus the ability/module id fields the launcher needs), resources.index/resources/**
        # stay STORED with no directory entries, and the default feature set declares
        # INTERNET. The fixture drives the real preview.28 targets end to end (restool +
        # ohos_packing_tool) and inspects the packed hap.
        section "T11 launcher identity: V2 index + resolved ids + STORED resources (fixture)"
        PACK28="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.28/"
        IDFIX="$WORK/idfix"
        rm -rf "$IDFIX"
        mkdir -p "$IDFIX/publish"
        printf 'probe payload' > "$IDFIX/publish/probe.dll"
        cp "$PACK28/hosts/arm64-v8a/libopenharmonyhost.so" "$IDFIX/publish/libprobe.so"
        python3 - "$IDFIX" "$PACK28/targets/OpenHarmony.Hap.targets" "$PACK28" <<'PY'
import os, sys
fix, targets, packdir = sys.argv[1:4]
proj = f'''<Project>
  <PropertyGroup>
    <AssemblyName>idprobe</AssemblyName>
    <OutputPath>bin/e2e/</OutputPath>
    <RuntimeIdentifier>openharmony-arm64</RuntimeIdentifier>
    <TargetFileName>probe.dll</TargetFileName>
    <PublishDir>publish/</PublishDir>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <OpenHarmonyHapSigning>false</OpenHarmonyHapSigning>
    <OpenHarmonyBundleName>com.example.idprobe</OpenHarmonyBundleName>
    <OpenHarmonyAppName>IdentityProbe</OpenHarmonyAppName>
    <!-- T11 checks launcher identity, not launchability: explicit bundled headless shell. -->
    <OpenHarmonyArktsModulesAbc>{packdir}/templates/ets/modules.abc</OpenHarmonyArktsModulesAbc>
    <OpenHarmonyHapStageDir>stage/</OpenHarmonyHapStageDir>
    <_OpenHarmonySdkPackDir>{packdir}</_OpenHarmonySdkPackDir>
  </PropertyGroup>
  <Import Project="{targets}" />
  <!-- T11 keeps the real hybrid staging target: no Microsoft.Maui.dll means empty batching
       must be a no-op, not MSB4044. -->
  <!-- Optional host Exec workaround (see T9); absent on healthy hosts. -->
  <Import Project="$(ExecHook)" Condition=" '$(ExecHook)' != '' and Exists('$(ExecHook)') " />
</Project>
'''
open(os.path.join(fix, 'idfix.proj'), 'w').write(proj)
PY
        ( cd "$IDFIX" && "$DOTNET" msbuild idfix.proj -t:_OpenHarmonyPackHap -nologo -v:m \
            -p:OpenHarmonySdkRoot="$SDK_ROOT" -p:MicrosoftNETBuildTasksAssembly="$TASKS_DLL" \
            -p:ExecHook="$EXEC_HOOK" ) > "$WORK/T11-build.log" 2>&1
        rc=$?
        IDHAP="$IDFIX/bin/e2e/openharmony-arm64/idprobe-unsigned.hap"
        [ "$rc" -eq 0 ] && [ -f "$IDHAP" ] && pass_ "T11 the preview.28 fixture packs an unsigned hap (exit 0)" \
            || fail_ "T11 the fixture hap build failed (exit $rc; see $WORK/T11-build.log)"
        if [ -f "$IDHAP" ]; then
            grep -qF 'RestoolV2' "$WORK/T11-build.log" && pass_ "T11 the build reports the RestoolV2 index" \
                || fail_ "T11 the build did not report a RestoolV2 index"
            python3 - "$IDHAP" "$IDFIX/stage/module.json" <<'PY' && pass_ "T11 the packed hap: RestoolV2 index + resolved ids + STORED resources + default INTERNET" || fail_ "T11 the packed hap misses the launcher-identity contract (traceback above names the field)"
import json, sys, zipfile
hap, staged = sys.argv[1:3]
z = zipfile.ZipFile(hap)
names = z.namelist()
assert not any(n.endswith('/') for n in names), 'directory entries present'
idx = z.read('resources.index')
assert idx[:9] == b'RestoolV2', idx[:12]
assert z.getinfo('resources.index').compress_type == zipfile.ZIP_STORED, 'index is deflated'
for n in names:
    if n == 'resources.index' or n.startswith('resources/'):
        assert z.getinfo(n).compress_type == zipfile.ZIP_STORED, n
assert b'IdentityProbe' in idx, 'app name string missing from the index'
module = json.loads(z.read('module.json'))
app = module['app']
assert isinstance(app.get('labelId'), int) and app['labelId'] > 0, app
assert isinstance(app.get('iconId'), int) and app['iconId'] > 0, app
assert app.get('minAPIVersion') >= 60000020, app
assert isinstance(module['module'].get('descriptionId'), int) and module['module']['descriptionId'] > 0
ability = module['module']['abilities'][0]
for field in ('labelId', 'iconId', 'descriptionId', 'startWindowIconId', 'startWindowBackgroundId'):
    assert isinstance(ability.get(field), int) and ability[field] > 0, (field, ability)
perms = module['module'].get('requestPermissions') or []
assert [p['name'] for p in perms] == ['ohos.permission.INTERNET'], perms
assert perms[0].get('reason') == '$string:permission_reason_internet', perms[0]
assert module == json.load(open(staged)), 'packed module.json differs from the staged manifest'
PY
        fi
    fi
fi


# ---- T12: ArkTS shell bundle gate ------------------------------------------------------
# The bundled shell embeds the bundle name in its ability/page records. A HAP with a
# different OpenHarmonyBundleName must either pass an explicitly built abc (the T9/T11
# escape hatch) or fail before staging; otherwise the install succeeds and launch fails.
section "T12 ArkTS shell bundle gate"
if ! command -v "$DOTNET" >/dev/null 2>&1 || [ -z "${FIX:-}" ]; then
    skip_ "T12 needs the T2/T3 dotnet fixture"
else
    run_shell_gate() { # <log> <bundle> <ui-page|-> <explicit-abc> [extra msbuild args...]
        _log="$1"; _bundle="$2"; _page="$3"; _abc="$4"; shift 4
        _args="-p:TargetPlatformIdentifier=openharmony -p:OpenHarmonyHapPackage=true -p:OpenHarmonyBundleName=$_bundle"
        [ "$_page" = "-" ] || _args="$_args -p:OpenHarmonyUIPage=$_page"
        [ -z "$_abc" ] || _args="$_args -p:OpenHarmonyArktsModulesAbc=$_abc"
        ( cd "$FIX" && "$DOTNET" msbuild fixture.proj -t:_OpenHarmonyValidateArktsShellBundle -nologo -v:m $_args "$@" ) > "$WORK/$_log.log" 2>&1
    }
    run_shell_gate T12-ui com.example.other pages/Index ""; rc=$?
    assert_rc 1 $rc "T12 a custom UI bundle without an explicit shell fails"
    grep -qF 'bundled ArkTS UI shell was compiled for bundle' "$WORK/T12-ui.log"         && pass_ "T12 the UI failure names the bundled shell bundle"         || fail_ "T12 the UI failure does not name the bundled shell bundle"
    grep -qF "ARKTS_SHELL_BUNDLE_NAME='com.example.other'" "$WORK/T12-ui.log"         && pass_ "T12 the UI failure prints the per-bundle rebuild command"         || fail_ "T12 the UI failure does not print the rebuild command"

    run_shell_gate T12-headless com.example.other - "" -p:OpenHarmonyHeadless=true; rc=$?
    assert_rc 1 $rc "T12 a custom headless bundle without an explicit shell fails"
    grep -qF 'bundled ArkTS headless shell was compiled for bundle' "$WORK/T12-headless.log"         && pass_ "T12 the headless failure names the bundled shell bundle"         || fail_ "T12 the headless failure does not name the bundled shell bundle"
    grep -qF "ARKTS_SHELL_VARIANT=headless" "$WORK/T12-headless.log"         && pass_ "T12 the headless failure prints the headless rebuild command"         || fail_ "T12 the headless failure does not print the headless rebuild command"

    run_shell_gate T12-default mauidemo.dotnet.springmin.com pages/Index ""; rc=$?
    assert_rc 0 $rc "T12 the bundled shell bundle stays accepted"
    run_shell_gate T12-explicit com.example.other pages/Index "$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.24/templates/ets/modules.ui.abc"; rc=$?
    assert_rc 0 $rc "T12 an explicit OpenHarmonyArktsModulesAbc bypasses the bundle gate"
fi


# ---- T13: trust payload staging --------------------------------------------------------
# The target writes trust.json + trust-ca.pem into PublishDir before the payload zip/staging;
# the host consumes the same files from app_dir. This is the packaging half of the CA policy.
section "T13 trust payload staging"
if ! command -v "$DOTNET" >/dev/null 2>&1 || [ -z "${FIX:-}" ]; then
    skip_ "T13 needs the T2/T3 dotnet fixture"
else
    printf '%s
' '-----BEGIN CERTIFICATE-----' 'TEST-CA' '-----END CERTIFICATE-----' > "$FIX/trust-ca.pem"
    run_trust() { # <log> <extra msbuild args...>
        _log="$1"; shift
        ( cd "$FIX" && "$DOTNET" msbuild fixture.proj -t:_OpenHarmonyStageTrust -nologo -v:m             -p:TargetPlatformIdentifier=openharmony -p:OpenHarmonyHapPackage=true             -p:PublishDir=trust-publish/ "$@" ) > "$WORK/$_log.log" 2>&1
    }
    run_trust T13-both -p:OpenHarmonyTrustMode=both -p:OpenHarmonyCaBundle=trust-ca.pem; rc=$?
    assert_rc 0 $rc "T13 both mode stages the trust payload"
    python3 - "$FIX/trust-publish/trust.json" "$FIX/trust-publish/trust-ca.pem" "$FIX/trust-ca.pem" <<'PY' && pass_ "T13 trust.json and trust-ca.pem match the selected policy" || fail_ "T13 trust payload contents are wrong"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {'mode': 'both', 'caFile': 'trust-ca.pem', 'systemCaDir': '/etc/ssl/certs'}, doc
assert open(sys.argv[2], 'rb').read() == open(sys.argv[3], 'rb').read()
PY

    run_trust T13-system-no-ca -p:OpenHarmonyTrustMode=both; rc=$?
    assert_rc 0 $rc "T13 both without a bundle degrades to system-only"
    python3 - "$FIX/trust-publish/trust.json" <<'PY' && pass_ "T13 the system-only trust.json omits caFile" || fail_ "T13 the system-only trust.json is wrong"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {'mode': 'both', 'systemCaDir': '/etc/ssl/certs'}, doc
PY

    run_trust T13-app-no-ca -p:OpenHarmonyTrustMode=app; rc=$?
    assert_rc 1 $rc "T13 app mode without a bundle fails"
    grep -qF 'requires OpenHarmonyCaBundle' "$WORK/T13-app-no-ca.log"         && pass_ "T13 app mode names the missing bundle"         || fail_ "T13 app mode does not name the missing bundle"

    run_trust T13-system-ca -p:OpenHarmonyTrustMode=system -p:OpenHarmonyCaBundle=trust-ca.pem; rc=$?
    assert_rc 1 $rc "T13 system mode rejects an unused bundle"
    grep -qF 'cannot use OpenHarmonyCaBundle' "$WORK/T13-system-ca.log"         && pass_ "T13 system mode names the conflict"         || fail_ "T13 system mode does not name the conflict"

    run_trust T13-missing-ca -p:OpenHarmonyTrustMode=app -p:OpenHarmonyCaBundle=does-not-exist.pem; rc=$?
    assert_rc 1 $rc "T13 a missing bundle fails"
    grep -qF 'OpenHarmonyCaBundle does not exist' "$WORK/T13-missing-ca.log"         && pass_ "T13 names the missing bundle path"         || fail_ "T13 does not name the missing bundle path"

    run_trust T13-invalid-mode -p:OpenHarmonyTrustMode=invalid; rc=$?
    assert_rc 1 $rc "T13 an invalid trust mode fails"
fi


# ---- T14: NativeAOT static OpenSSL linker rewrite ------------------------------------
# The target must replace the runtime pack's dlopen-shim crypto archive with the direct
# archive + static libssl/libcrypto arguments. This is an evaluation/target-level test (it
# does not need a native AOT toolchain): a fake LinkerArg list is dumped after the target.
section "T14 NativeAOT static OpenSSL target"
PACK31="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0-preview.31"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T14 needs dotnet"
elif [ ! -f "$PACK31/targets/OpenHarmony.Hap.targets" ]; then
    skip_ "T14 needs the preview.31 pack targets"
else
    T14="$WORK/T14"
    mkdir -p "$T14/framework" "$T14/static"
    : > "$T14/framework/libSystem.Security.Cryptography.Native.OpenSsl.a"
    : > "$T14/static/libSystem.Security.Cryptography.Native.OpenSsl.a"
    : > "$T14/static/libssl.a"
    : > "$T14/static/libcrypto.a"
    cat > "$T14/fixture.proj" <<EOF
<Project>
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <PublishAot>true</PublishAot>
    <OpenHarmonyStaticOpenSsl>true</OpenHarmonyStaticOpenSsl>
    <OpenHarmonyStaticOpenSslDir>$T14/static</OpenHarmonyStaticOpenSslDir>
    <IlcFrameworkNativePath>$T14/framework/</IlcFrameworkNativePath>
    <!-- The HAP targets load packaging tasks through this SDK property. T14 calls only the
         linker-argument target, but MSBuild still evaluates every UsingTask import. -->
    <MicrosoftNETBuildTasksAssembly>$PACK31/tools/Microsoft.OpenHarmony.Tasks.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <ItemGroup>
    <LinkerArg Include="\$(IlcFrameworkNativePath)libSystem.Security.Cryptography.Native.OpenSsl.a" />
    <LinkerArg Include="-existing" />
  </ItemGroup>
  <Import Project="$PACK31/targets/OpenHarmony.Hap.targets" />
  <Target Name="Dump" DependsOnTargets="_OpenHarmonyPrepareStaticOpenSsl">
    <WriteLinesToFile File="\$(MSBuildProjectDirectory)/args.txt" Lines="@(LinkerArg)" Overwrite="true" />
  </Target>
</Project>
EOF
    ( cd "$T14" && "$DOTNET" msbuild fixture.proj -t:Dump -nologo -v:m ) > "$T14/ok.log" 2>&1
    rc=$?
    assert_rc 0 $rc "T14 the static linker target evaluates"
    if [ -f "$T14/args.txt" ]; then
        grep -qF "$T14/static/libSystem.Security.Cryptography.Native.OpenSsl.a" "$T14/args.txt" &&
            pass_ "T14 uses the direct crypto archive" ||
            fail_ "T14 does not use the direct crypto archive"
        if grep -qF "$T14/framework/libSystem.Security.Cryptography.Native.OpenSsl.a" "$T14/args.txt"; then
            fail_ "T14 left the runtime pack shim archive in LinkerArg"
        else
            pass_ "T14 removed the runtime pack shim archive from LinkerArg"
        fi
        grep -qF -- "-L$T14/static" "$T14/args.txt" && grep -qF -- "-Wl,-Bstatic" "$T14/args.txt" &&
            grep -qF -- "-lssl" "$T14/args.txt" && grep -qF -- "-lcrypto" "$T14/args.txt" &&
            grep -qF -- "-Wl,-Bdynamic" "$T14/args.txt" &&
            pass_ "T14 appends the static OpenSSL link arguments" ||
            fail_ "T14 misses the static OpenSSL link arguments (see $T14/args.txt)"
        grep -qF -- "-existing" "$T14/args.txt" &&
            pass_ "T14 keeps unrelated linker arguments" ||
            fail_ "T14 dropped unrelated linker arguments"
    else
        fail_ "T14 did not write args.txt (see $T14/ok.log)"
    fi

    rm -f "$T14/static/libSystem.Security.Cryptography.Native.OpenSsl.a"
    ( cd "$T14" && "$DOTNET" msbuild fixture.proj -t:Dump -nologo -v:m ) > "$T14/missing.log" 2>&1
    rc=$?
    assert_rc 1 $rc "T14 a missing direct archive fails"
    grep -qF 'direct NativeAOT crypto archive was not found' "$T14/missing.log" &&
        pass_ "T14 the missing archive error names the direct archive" ||
        fail_ "T14 the missing archive error is not actionable"

    # The active preview.31 target must stamp the certificate_manager store (the preview.24
    # fixture in T13 keeps its historical default because that pack is frozen).
    ( cd "$T14" && "$DOTNET" msbuild fixture.proj -t:_OpenHarmonyStageTrust -nologo -v:m \
        -p:OpenHarmonyHapPackage=true -p:PublishDir=trust-publish/ ) > "$T14/trust.log" 2>&1
    rc=$?
    assert_rc 0 $rc "T14 preview.31 stages the default trust payload"
    python3 - "$T14/trust-publish/trust.json" <<'PY' && pass_ "T14 preview.31 defaults to /system/etc/security/certificates" || fail_ "T14 preview.31 trust.json has the wrong system directory"
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc == {'mode': 'both', 'systemCaDir': '/system/etc/security/certificates'}, doc
PY
fi


# ---- T15: plain-HAP default UI shell + fail-closed -----------------------------------
# A plain app (no OpenHarmonyUIPage, no ets shell) must get the host-starting UI page by
# default; headless callers must opt in (OpenHarmonyHeadless=true or an explicit shell).
# A page paired with the headless shell is the blank-page root cause and must fail closed.
section "T15 plain-HAP default UI shell + fail-closed"
PACK_ACTIVE="$W/packs/Microsoft.OpenHarmony.Sdk/1.0.0"
if ! command -v "$DOTNET" >/dev/null 2>&1; then
    skip_ "T15 needs dotnet"
elif [ ! -f "$PACK_ACTIVE/targets/OpenHarmony.Hap.targets" ]; then
    skip_ "T15 needs the active 1.0.0 pack targets"
else
    T15="$WORK/T15"
    rm -rf "$T15"; mkdir -p "$T15"
    cat > "$T15/plain.proj" <<EOF
<Project>
  <PropertyGroup>
    <TargetPlatformIdentifier>openharmony</TargetPlatformIdentifier>
    <OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>
    <OpenHarmonyBundleName>mauidemo.dotnet.springmin.com</OpenHarmonyBundleName>
    <_OpenHarmonySdkPackDir>$PACK_ACTIVE/</_OpenHarmonySdkPackDir>
    <MicrosoftNETBuildTasksAssembly>\$(MSBuildToolsPath)/Microsoft.Build.Tasks.Core.dll</MicrosoftNETBuildTasksAssembly>
  </PropertyGroup>
  <Import Project="$PACK_ACTIVE/targets/OpenHarmony.Hap.targets" />
  <Target Name="Dump" DependsOnTargets="_OpenHarmonyValidatePlainUIShell">
    <WriteLinesToFile File="\$(MSBuildProjectDirectory)/props.txt"
                      Lines="ui=\$(OpenHarmonyUIPage);abc=\$(OpenHarmonyArktsModulesAbc);headless=\$(OpenHarmonyHeadless)"
                      Overwrite="true" />
  </Target>
</Project>
EOF
    run_plain() { # <log> [extra msbuild args...]
        _pl_log="$1"; shift
        ( cd "$T15" && "$DOTNET" msbuild plain.proj -t:Dump -nologo -v:m "$@" ) > "$WORK/$_pl_log.log" 2>&1
    }
    plain_props() { tr ';' '\n' < "$T15/props.txt" 2>/dev/null; }

    run_plain T15-default; rc=$?
    assert_rc 0 $rc "T15 a plain HAP without a page/shell builds"
    plain_props | grep -qx 'ui=pages/Index' \
        && pass_ "T15 the default page is pages/Index" \
        || fail_ "T15 the default page is not pages/Index ($(plain_props | tr '\n' ' '))"
    plain_props | grep -q 'abc=.*/templates/ets/modules.ui.abc$' \
        && pass_ "T15 the default page selects the UI ArkTS shell" \
        || fail_ "T15 the default page did not select the UI shell"

    run_plain T15-headless -p:OpenHarmonyHeadless=true; rc=$?
    assert_rc 0 $rc "T15 an explicit headless caller builds"
    plain_props | grep -qx 'ui=' \
        && pass_ "T15 headless leaves OpenHarmonyUIPage empty" \
        || fail_ "T15 headless still defaults a UI page"
    plain_props | grep -q 'abc=.*/templates/ets/modules.abc$' \
        && pass_ "T15 headless keeps the headless shell" \
        || fail_ "T15 headless did not keep the headless shell"

    run_plain T15-explicit -p:OpenHarmonyArktsModulesAbc="$PACK_ACTIVE/templates/ets/modules.abc"; rc=$?
    assert_rc 0 $rc "T15 an explicit headless shell (no page) builds"
    plain_props | grep -qx 'ui=' \
        && pass_ "T15 an explicit shell leaves the page unset" \
        || fail_ "T15 an explicit shell was overridden by the default page"

    run_plain T15-headless-page -p:OpenHarmonyUIPage=pages/Index \
        -p:OpenHarmonyArktsModulesAbc="$PACK_ACTIVE/templates/ets/modules.abc"; rc=$?
    assert_rc 1 $rc "T15 a page paired with the headless shell fails closed"
    grep -qF 'OpenHarmonyUIPage requires the UI ArkTS shell' "$WORK/T15-headless-page.log" \
        && pass_ "T15 the failure names the headless-shell mismatch" \
        || fail_ "T15 the failure does not name the headless-shell mismatch"
fi

log "checks: $CHECKS, failed: $FAILED, skipped: $SKIP"
if [ "$FAILED" -gt 0 ]; then
    log "SELFTEST FAILED - work dir kept: $WORK"
    exit 1
fi
log "SELFTEST OK - the shipped module.json task reproduces the documented bytes and rejects broken input"
if [ "$KEEP" = "1" ]; then
    log "work dir kept (SELFTEST_KEEP=1): $WORK"
else
    rm -rf "$WORK"
fi
exit 0
