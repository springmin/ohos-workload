#!/bin/sh
# Build the x64 MAUI probe HAP through the installed local maui-openharmony
# workload pack (UseMaui=true), without X64_MAUI_LIBS or direct <Reference>s.
#
# Usage:
#   DOTNET=<sdk-with-openharmony+maui-openharmony>/dotnet \
#   OpenHarmonySdkRoot=<ohos-sdk> \
#   OpenHarmonyArktsModulesAbc=<x64-shell>/ets/modules.abc \
#   sh scripts/build-maui-x64-workload-smoke.sh [output-dir]
set -eu
W="$(cd "$(dirname "$0")/.." && pwd)"
DOTNET="${DOTNET:-dotnet}"
OHOS_SDK_ROOT="${OpenHarmonySdkRoot:-${OHOS_SDK_ROOT:-$HOME/.harmonybrew/opt/ohos-sdk}}"
ARKTS_ABC="${OpenHarmonyArktsModulesAbc:-${ARKTS_ABC:-}}"
OUT="${1:-$W/dist/maui-x64-workload-smoke}"
[ -x "$OHOS_SDK_ROOT/toolchains/lib/hap-sign-tool" ] || { echo "ERROR: bad OpenHarmonySdkRoot=$OHOS_SDK_ROOT" >&2; exit 1; }
[ -n "$ARKTS_ABC" ] && [ -f "$ARKTS_ABC" ] || { echo "ERROR: OpenHarmonyArktsModulesAbc is required" >&2; exit 1; }
REAL_DOTNET="$(readlink -f "$DOTNET" 2>/dev/null || printf '%s' "$DOTNET")"
SDK_TEXT_ROOT="$(cd "$(dirname "$REAL_DOTNET")" && pwd)"
[ -d "$SDK_TEXT_ROOT/library-packs" ] || { echo "ERROR: $SDK_TEXT_ROOT/library-packs missing (install the local maui-openharmony workload first)" >&2; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT"
cp "$W/test/x64-probes/maui-graphics/App.cs" "$W/test/x64-probes/maui-graphics/Program.cs" \
   "$W/test/x64-probes/maui-graphics/PixelProbe.cs" "$W/test/x64-probes/maui-graphics/x64hap-maui.csproj" "$OUT/"
cp -r "$W/test/x64-probes/maui-graphics/resources" "$OUT/"
python3 - "$OUT/x64hap-maui.csproj" <<'PY'
import sys
from pathlib import Path
p = Path(sys.argv[1]); s = p.read_text()
s = s.replace('    <MauiLibsDir Condition=" \'$(MauiLibsDir)\' == \'\' ">$(X64_MAUI_LIBS)</MauiLibsDir>\n',
              '    <UseMaui>true</UseMaui>\n    <SkipValidateMauiImplicitPackageReferences>true</SkipValidateMauiImplicitPackageReferences>\n')
s = s.replace('''  <ItemGroup>
    <Content Remove="module.json" />
    <Content Remove="resources/**" />
    <Reference Include="$(MauiLibsDir)/*.dll" Condition=" '$(MauiLibsDir)' != '' " />
  </ItemGroup>
  <Target Name="_CheckMauiLibs" BeforeTargets="ResolveAssemblyReferences" Condition=" '$(MauiLibsDir)' == '' ">
    <Error Text="x64 MAUI probe needs MauiLibsDir: pass -p:MauiLibsDir=... or set X64_MAUI_LIBS to the net12.0-openharmony23.0 MAUI slice assemblies" />
  </Target>
''', '''  <ItemGroup>
    <Content Remove="module.json" />
    <Content Remove="resources/**" />
  </ItemGroup>
''')
assert '<UseMaui>true</UseMaui>' in s and 'MauiLibsDir' not in s
p.write_text(s)
PY
unset DOTNET_ROOT || true
export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT="${DOTNET_SYSTEM_GLOBALIZATION_INVARIANT:-1}"
export MSBUILDDISABLENODEREUSE=1 DOTNET_CLI_DO_NOT_USE_MSBUILD_SERVER=1 DOTNET_CLI_TELEMETRY_OPTOUT=1
set -- restore "$OUT/x64hap-maui.csproj" --source "$SDK_TEXT_ROOT/library-packs" -v:m
[ -z "${MAUI_LOCAL_FEED:-}" ] || set -- "$@" --source "$MAUI_LOCAL_FEED"
"$DOTNET" "$@" > "$OUT/restore.log" 2>&1 || { tail -40 "$OUT/restore.log" >&2; exit 1; }
"$DOTNET" publish "$OUT/x64hap-maui.csproj" -c Release -r openharmony-x64 --no-restore \
  -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapSigning=false \
  -p:OpenHarmonyRuntimeMode=jit -p:OpenHarmonyAbi=x86_64 \
  -p:OpenHarmonyBundleName=mauidemo.dotnet.springmin.com \
  -p:OpenHarmonyAppName=x64hap-maui \
  -p:OpenHarmonyUIPage=pages/Index \
  -p:OpenHarmonyFeatures=network \
  -p:OpenHarmonySdkRoot="$OHOS_SDK_ROOT" \
  -p:OpenHarmonyArktsModulesAbc="$ARKTS_ABC" \
  -p:BuildInParallel=false -nr:false -v:m -m:1 > "$OUT/publish.log" 2>&1 || { tail -60 "$OUT/publish.log" >&2; exit 1; }
HAP="$OUT/bin/Release/net12.0-openharmony23.0/openharmony-x64/x64hap-maui-unsigned.hap"
[ -f "$HAP" ] || { echo "ERROR: smoke HAP not produced" >&2; exit 1; }
ls -l "$HAP"
sha256sum "$HAP"
