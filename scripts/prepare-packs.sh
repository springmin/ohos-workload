#!/bin/sh
# Build the thin platform ref assembly and lay out every local workload pack.
#   scripts/prepare-packs.sh [--sha256 <hex>] [--record-sha256] [path-to-Microsoft.NETCore.App.Runtime.openharmony-arm64.nupkg]
#
# The pack ridgraph/PortableRuntimeIdentifierGraph.openharmony.json copies are generated first
# from the canonical sdk-ohos/eng graph by scripts/sync-ridgraph.sh (byte-identical; the recorded
# digest guards offline runs). Drift fails the layout instead of shipping a pack with a stale RID
# graph.
#
# The BCL runtime pack artifact is verified against an expected sha256 *before* it is
# unpacked. The expectation is (in order): RUNTIME_PACK_SHA256 / --sha256 (an explicit
# digest always wins), the <artifact>.sha256 sidecar recorded by a previous run (it only
# fills the gap when no explicit digest was given), then the fixed digest of the released
# artifact below. A locally built artifact is admitted once with --record-sha256 (which
# writes <artifact>.sha256); every later run must match that record. There is no path that
# unpacks an artifact without a matching expected digest, and a tampered sidecar can never
# override the digest the caller supplied.
#
# Without an argument the released runtime pack is downloaded from the fork's
# -openharmony release and verified against the expected digest.
set -e
W="$(cd "$(dirname "$0")/.." && pwd)"
BAND="${SDK_BAND:-11.0.100}"
# Target framework layout for the platform Ref/Runtime packs and their managed assemblies.
# Defaults to net11.0 for the 11.0 band; set TFM=net12.0 for the 12.0 band.
TFM="${TFM:-net11.0}"
TFMVER="${TFM#net}"
EXTRA_DOTNET_ARGS="${PREPARE_PACKS_EXTRA_ARGS:-}"
MANIFEST="$W/manifests/$BAND/microsoft.net.sdk.openharmony/WorkloadManifest.json"
[ -f "$MANIFEST" ] || { echo "manifest not found: $MANIFEST" >&2; exit 1; }
manifest_pack_version() { # <pack-id>
    python3 - "$MANIFEST" "$1" <<'PYM'
import json, sys
data = json.load(open(sys.argv[1], encoding='utf-8'))
print((data.get('packs', {}).get(sys.argv[2]) or {}).get('version', ''))
PYM
}
if [ -z "${DOTNET:-}" ]; then
    if [ -x "$HOME/.dotnet.11.0.100/dotnet" ]; then DOTNET="$HOME/.dotnet.11.0.100/dotnet"; else DOTNET=dotnet; fi
fi
# Shared, overridable dotnet environment (MSBuild server/node reuse off, a TMPDIR that can host
# the server socket) for the builds below; see "Known environment quirks" in
# docs/openharmony-hap-packaging.md.
. "$W/scripts/lib-dotnet-env.sh" "$W"
VER="${WORKLOAD_VERSION:-$(manifest_pack_version Microsoft.OpenHarmony.Sdk)}"
[ -n "$VER" ] || { echo "manifest has no Microsoft.OpenHarmony.Sdk version" >&2; exit 1; }
RTV="${RUNTIME_VERSION:-$(manifest_pack_version Microsoft.NETCore.App.Runtime.openharmony-arm64)}"
[ -n "$RTV" ] || { echo "manifest has no Microsoft.NETCore.App.Runtime.openharmony-arm64 version" >&2; exit 1; }
# Released BCL runtime pack pins (release tag + sha256); overridden by WORKLOAD_BCL_SHA256 /
# WORKLOAD_BCL_URL or a local nupkg admitted once with --record-sha256.
case "$RTV" in
    11.0.1)
        _bcl_tag="${WORKLOAD_BCL_RELEASE_TAG:-v11.0.1-openharmony-r8}"
        _bcl_sha_default="20f83c174fdadf0d7acb01739cd9636adad86348e6350607bcaf17e2cd7c43d9"
        ;;
    11.0.0)
        _bcl_tag="${WORKLOAD_BCL_RELEASE_TAG:-v11.0.0-openharmony}"
        _bcl_sha_default="608da5f05a77c76a68fc03ed2e81c239fb0125ab9a972c1fd1392d087d5ab028"
        ;;
    *)
        _bcl_tag="${WORKLOAD_BCL_RELEASE_TAG:-}"
        _bcl_sha_default=""
        ;;
esac
# sha256 (64 hex chars) of Microsoft.NETCore.App.Runtime.openharmony-arm64.$RTV.nupkg; cross-check with
#   gh api repos/springmin/runtime-ohos/releases/tags/<tag> \
#     --jq '.assets[] | select(.name=="Microsoft.NETCore.App.Runtime.openharmony-arm64.'$RTV'.nupkg") | .digest'
SHA="${WORKLOAD_BCL_SHA256:-$_bcl_sha_default}"
if [ -n "${WORKLOAD_BCL_URL:-}" ]; then
    URL="$WORKLOAD_BCL_URL"
elif [ -n "$_bcl_tag" ]; then
    URL="https://github.com/springmin/runtime-ohos/releases/download/$_bcl_tag/Microsoft.NETCore.App.Runtime.openharmony-arm64.$RTV.nupkg"
else
    URL=""
fi
BCL="$W/packs/Microsoft.NETCore.App.Runtime.openharmony-arm64/$RTV"
ref_pack_version() { manifest_pack_version "Microsoft.OpenHarmony.Ref.$1"; }
runtime_pack_version() { manifest_pack_version "Microsoft.OpenHarmony.Runtime.$1.openharmony-arm64"; }
runtime_pack_version_rid() { manifest_pack_version "Microsoft.OpenHarmony.Runtime.$1.$2"; }

# Expected digest of whatever artifact gets unpacked. EXPECT_SHA_SRC records where it came
# from: "explicit" (env or --sha256) always wins, "sidecar" only fills a gap.
EXPECT_SHA="${RUNTIME_PACK_SHA256:-}"
EXPECT_SHA_SRC=""
if [ -n "$EXPECT_SHA" ]; then EXPECT_SHA_SRC=explicit; fi
RECORD_SHA256=0
NPKG=""
while [ $# -gt 0 ]; do
    case "$1" in
        --sha256)
            shift
            [ $# -gt 0 ] || { echo "--sha256 needs a sha256 digest" >&2; exit 2; }
            EXPECT_SHA="$1"
            EXPECT_SHA_SRC=explicit
            ;;
        --record-sha256) RECORD_SHA256=1 ;;
        -h|--help)
            echo "usage: $0 [--sha256 <hex>] [--record-sha256] [path-to-runtime-pack.nupkg]"
            exit 0
            ;;
        -*)
            echo "unknown argument: $1" >&2
            exit 2
            ;;
        *)
            [ -z "$NPKG" ] || { echo "unexpected extra argument: $1" >&2; exit 2; }
            NPKG="$1"
            ;;
    esac
    shift
done

digest_artifact() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    else
        python3 -c "import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$1"
    fi
}

# Fail closed unless the artifact matches EXPECT_SHA (which must not be empty).
check_artifact() {
    _file="$1"; _label="$2"
    [ -f "$_file" ] || { echo "$_label not found: $_file" >&2; exit 1; }
    if [ -z "$EXPECT_SHA" ]; then
        echo "refusing to unpack $_file without an expected sha256" >&2
        echo "  pass --sha256 <hex> / RUNTIME_PACK_SHA256=<hex>  (released artifact: $SHA)" >&2
        echo "  a locally built artifact is admitted once with --record-sha256" >&2
        exit 1
    fi
    _got="$(digest_artifact "$_file")"
    if [ "$_got" != "$EXPECT_SHA" ]; then
        echo "sha256 mismatch for $_file" >&2
        echo "  expected $EXPECT_SHA" >&2
        echo "  actual   $_got" >&2
        exit 1
    fi
    echo "   sha256 OK ($_label) $_got"
}

echo "== 0/2 RID graph single source =="
# The pack ridgraph copies are generated from the canonical sdk-ohos/eng graph (byte-identical);
# without the sibling checkout the recorded digest still guards against hand edits. A drift is a
# hard failure: the SDK and the workload would resolve different RID sets.
sh "$W/scripts/sync-ridgraph.sh"

echo "== 0b/2 ICU assets =="
# ICU binaries are verified against their tracked manifests; when the sibling asset checkout is
# available materialize/refresh them, otherwise verify the already-materialized pack copies.
if [ -d "${ICU_ASSET_ROOT:-$W/../dotnet-harmonyos/src/icu-harmonyos/assets}" ]; then
    sh "$W/scripts/sync-icu-assets.sh"
else
    sh "$W/scripts/sync-icu-assets.sh" --check || {
        echo "ICU assets missing; set ICU_ASSET_ROOT=/path/to/icu/assets and re-run" >&2
        exit 1
    }
fi

echo "== 0c/2 generated BundledVersions =="
sh "$W/scripts/generate-bundled-versions.sh"

echo "== 1/2 platform ref assembly =="
"$DOTNET" build "$W/src/Microsoft.OpenHarmony.Ref/Microsoft.OpenHarmony.Ref.csproj" -c Release -v:q --nologo -p:OpenHarmonyTargetFramework="$TFM" $EXTRA_DOTNET_ARGS
REFDLL="$W/src/Microsoft.OpenHarmony.Ref/bin/Release/$TFM/Microsoft.OpenHarmony.dll"
for API in 20.0 26.0; do
  REF_VER="$(ref_pack_version "$API")"
  RT_VER="$(runtime_pack_version "$API")"
  mkdir -p "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/ref/$TFM"
  mkdir -p "$W/packs/Microsoft.OpenHarmony.Runtime.$API.openharmony-arm64/$RT_VER/runtimes/openharmony-arm64/lib/$TFM"
  cp "$REFDLL" "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/ref/$TFM/"
  cp "$REFDLL" "$W/packs/Microsoft.OpenHarmony.Runtime.$API.openharmony-arm64/$RT_VER/runtimes/openharmony-arm64/lib/$TFM/"
done
echo "   placed into Ref.20.0 / Ref.26.0 and the two platform runtime packs"

echo "== 1b/2 managed hosting bootstrap =="
"$DOTNET" build "$W/src/Microsoft.OpenHarmony.Hosting/Microsoft.OpenHarmony.Hosting.csproj" -c Release -v:q --nologo -p:OpenHarmonyTargetFramework="$TFM" $EXTRA_DOTNET_ARGS
HOSTING="$W/src/Microsoft.OpenHarmony.Hosting/bin/Release/$TFM/Microsoft.OpenHarmony.Hosting.dll"
for API in 20.0 26.0; do
  REF_VER="$(ref_pack_version "$API")"
  RT_VER="$(runtime_pack_version "$API")"
  P="$W/packs/Microsoft.OpenHarmony.Runtime.$API.openharmony-arm64/$RT_VER"
  mkdir -p "$P/runtimes/openharmony-arm64/lib/$TFM"
  cp "$HOSTING" "$P/runtimes/openharmony-arm64/lib/$TFM/"
  # Compile-time surface: the bridge API ships in the ref pack too.
  R="$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/ref/$TFM"
  mkdir -p "$R"
  cp "$HOSTING" "$R/"
  mkdir -p "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/data"
  cat > "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/data/FrameworkList.xml" <<XML
<FileList TargetFrameworkIdentifier=".NETCoreApp" TargetFrameworkVersion="$TFMVER" FrameworkName="Microsoft.OpenHarmony" Name="Microsoft OpenHarmony">
  <File Type="Managed" Path="ref/$TFM/Microsoft.OpenHarmony.dll" AssemblyName="Microsoft.OpenHarmony" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="ref/$TFM/Microsoft.OpenHarmony.Hosting.dll" AssemblyName="Microsoft.OpenHarmony.Hosting" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="ref/$TFM/Microsoft.OpenHarmony.Maui.Graphics.dll" AssemblyName="Microsoft.OpenHarmony.Maui.Graphics" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
</FileList>
XML
  mkdir -p "$P/data"
  cat > "$P/data/RuntimeList.xml" <<XML
<FileList TargetFrameworkIdentifier=".NETCoreApp" TargetFrameworkVersion="$TFMVER" FrameworkName="Microsoft.OpenHarmony" Name="Microsoft OpenHarmony">
  <File Type="Managed" Path="runtimes/openharmony-arm64/lib/$TFM/Microsoft.OpenHarmony.dll" AssemblyName="Microsoft.OpenHarmony" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="runtimes/openharmony-arm64/lib/$TFM/Microsoft.OpenHarmony.Hosting.dll" AssemblyName="Microsoft.OpenHarmony.Hosting" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
</FileList>
XML
done
echo "   hosting bootstrap placed into the two platform runtime packs"

echo "== 1c/2 managed MauiGraphics backend =="
"$DOTNET" build "$W/src/Microsoft.OpenHarmony.Maui.Graphics/Microsoft.OpenHarmony.Maui.Graphics.csproj" -c Release -v:q --nologo -p:OpenHarmonyTargetFramework="$TFM" $EXTRA_DOTNET_ARGS
MAUI_GFX="$W/src/Microsoft.OpenHarmony.Maui.Graphics/bin/Release/$TFM/Microsoft.OpenHarmony.Maui.Graphics.dll"
for API in 20.0 26.0; do
  REF_VER="$(ref_pack_version "$API")"
  RT_VER="$(runtime_pack_version "$API")"
  P="$W/packs/Microsoft.OpenHarmony.Runtime.$API.openharmony-arm64/$RT_VER"
  mkdir -p "$P/runtimes/openharmony-arm64/lib/$TFM"
  cp "$MAUI_GFX" "$P/runtimes/openharmony-arm64/lib/$TFM/"
  mkdir -p "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/ref/$TFM"
  cp "$MAUI_GFX" "$W/packs/Microsoft.OpenHarmony.Ref.$API/$REF_VER/ref/$TFM/"
  mkdir -p "$P/data"
  cat > "$P/data/RuntimeList.xml" <<XML
<FileList TargetFrameworkIdentifier=".NETCoreApp" TargetFrameworkVersion="$TFMVER" FrameworkName="Microsoft.OpenHarmony" Name="Microsoft OpenHarmony">
  <File Type="Managed" Path="runtimes/openharmony-arm64/lib/$TFM/Microsoft.OpenHarmony.dll" AssemblyName="Microsoft.OpenHarmony" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="runtimes/openharmony-arm64/lib/$TFM/Microsoft.OpenHarmony.Hosting.dll" AssemblyName="Microsoft.OpenHarmony.Hosting" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="runtimes/openharmony-arm64/lib/$TFM/Microsoft.OpenHarmony.Maui.Graphics.dll" AssemblyName="Microsoft.OpenHarmony.Maui.Graphics" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
</FileList>
XML
done
echo "   MauiGraphics backend placed into the two platform runtime packs"

X64_RT_VER="$(runtime_pack_version_rid 26.0 openharmony-x64 || true)"
if [ -n "$X64_RT_VER" ]; then
  echo "== 1c-x64/2 mirrored OpenHarmony x86_64 managed runtime pack =="
  RT_VER_26="$(runtime_pack_version 26.0)"
  SRC_RT="$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-arm64/$RT_VER_26/runtimes/openharmony-arm64/lib/$TFM"
  for _x64rt_dll in Microsoft.OpenHarmony.dll Microsoft.OpenHarmony.Hosting.dll Microsoft.OpenHarmony.Maui.Graphics.dll; do
    [ -f "$SRC_RT/$_x64rt_dll" ] || { echo "arm64 managed runtime pack payload is missing: $SRC_RT/$_x64rt_dll" >&2; exit 1; }
  done
  X64_RT="$W/packs/Microsoft.OpenHarmony.Runtime.26.0.openharmony-x64/$X64_RT_VER"
  mkdir -p "$X64_RT/runtimes/openharmony-x64/lib/$TFM" "$X64_RT/data"
  cp -f "$SRC_RT/Microsoft.OpenHarmony.dll" "$SRC_RT/Microsoft.OpenHarmony.Hosting.dll" "$SRC_RT/Microsoft.OpenHarmony.Maui.Graphics.dll" \
      "$X64_RT/runtimes/openharmony-x64/lib/$TFM/"
  cat > "$X64_RT/data/RuntimeList.xml" <<XML
<FileList TargetFrameworkIdentifier=".NETCoreApp" TargetFrameworkVersion="$TFMVER" FrameworkName="Microsoft.OpenHarmony" Name="Microsoft OpenHarmony">
  <File Type="Managed" Path="runtimes/openharmony-x64/lib/$TFM/Microsoft.OpenHarmony.dll" AssemblyName="Microsoft.OpenHarmony" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="runtimes/openharmony-x64/lib/$TFM/Microsoft.OpenHarmony.Hosting.dll" AssemblyName="Microsoft.OpenHarmony.Hosting" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
  <File Type="Managed" Path="runtimes/openharmony-x64/lib/$TFM/Microsoft.OpenHarmony.Maui.Graphics.dll" AssemblyName="Microsoft.OpenHarmony.Maui.Graphics" PublicKeyToken="" AssemblyVersion="1.0.0.0" FileVersion="1.0.0.0" />
</FileList>
XML
  echo "   placed x86_64 OpenHarmony.Runtime.26.0 managed assemblies into $X64_RT"

  # The x86_64 native host is git-ignored. Seed it from X64_HOST_SO on a clean
  # checkout (with optional X64_HOST_SHA256 verification) and fail closed if both
  # the pack and the override are absent instead of emitting an incomplete bundle.
  HOST_X64="$W/packs/Microsoft.OpenHarmony.Sdk/$VER/hosts/x86_64/libopenharmonyhost.so"
  if [ -n "${X64_HOST_SO:-}" ]; then
    [ -f "$X64_HOST_SO" ] || { echo "X64_HOST_SO not found: $X64_HOST_SO" >&2; exit 1; }
    if [ -n "${X64_HOST_SHA256:-}" ]; then
      _host_got="$(digest_artifact "$X64_HOST_SO")"
      [ "$_host_got" = "$X64_HOST_SHA256" ] || {
        echo "sha256 mismatch for $X64_HOST_SO: expected $X64_HOST_SHA256, got $_host_got" >&2
        exit 1
      }
    fi
    mkdir -p "$(dirname "$HOST_X64")"
    cp -f "$X64_HOST_SO" "$HOST_X64"
    echo "   staged x86_64 host from $X64_HOST_SO"
  fi
  [ -f "$HOST_X64" ] || {
    echo "missing x86_64 native host: $HOST_X64" >&2
    echo "  set X64_HOST_SO=/path/to/hosts/x86_64/libopenharmonyhost.so (or run scripts/fetch-x64-workload-assets.sh / scripts/build-host.sh --arch x64 --version $VER)" >&2
    exit 1
  }
fi

echo "== 1d/2 packaging task assembly =="
# The hap-packaging tasks are compiled once and shipped in every SDK pack's tools/ (the pack
# targets load them with UsingTask AssemblyFile; scripts/selftest-tasks.sh asserts both the build
# and the committed copies stay byte-identical).
"$DOTNET" build "$W/src/Microsoft.OpenHarmony.Tasks/Microsoft.OpenHarmony.Tasks.csproj" -c Release -v:q --nologo
TASKS_DLL="$W/src/Microsoft.OpenHarmony.Tasks/bin/Release/netstandard2.0/Microsoft.OpenHarmony.Tasks.dll"
for P in "$W"/packs/Microsoft.OpenHarmony.Sdk/*/; do
  mkdir -p "$P/tools"
  cp "$TASKS_DLL" "$P/tools/"
done
echo "   placed tools/Microsoft.OpenHarmony.Tasks.dll into every Microsoft.OpenHarmony.Sdk pack"

echo "== 1e/2 test host proxy + device test host =="
# The test host is a framework-dependent .NET tool: it must match the target framework of the
# runtime shared framework that installs this SDK pack (net11.0 / net12.0). All four projects
# inherit OpenHarmonyTargetFramework so the ProjectReferences negotiate the same TFM.
if [ "${PREPARE_PACKS_SKIP_TESTHOST:-0}" != "1" ]; then
  "$DOTNET" build "$W/src/Microsoft.OpenHarmony.TestHost/Microsoft.OpenHarmony.TestHost.csproj" -c Release -v:q --nologo -p:OpenHarmonyTargetFramework="$TFM" $EXTRA_DOTNET_ARGS
  "$DOTNET" build "$W/src/Microsoft.OpenHarmony.Testing.Xunit.V3/Microsoft.OpenHarmony.Testing.Xunit.V3.csproj" -c Release -v:q --nologo -p:OpenHarmonyTargetFramework="$TFM" $EXTRA_DOTNET_ARGS
  TESTHOST="$W/src/Microsoft.OpenHarmony.TestHost/bin/Release/$TFM"
  DEVICEHOST="$W/src/Microsoft.OpenHarmony.Testing.Xunit.V3/bin/Release/$TFM"
  P="$W/packs/Microsoft.OpenHarmony.Sdk/$VER"
  mkdir -p "$P/tools/testing" "$P/tools/testing/device"
  for _th in Microsoft.OpenHarmony.TestHost.dll Microsoft.OpenHarmony.TestHost.runtimeconfig.json \
             Microsoft.OpenHarmony.TestHost.deps.json Microsoft.OpenHarmony.Testing.Protocol.dll \
             Microsoft.Testing.Platform.dll; do
    [ -f "$TESTHOST/$_th" ] && cp -f "$TESTHOST/$_th" "$P/tools/testing/"
  done
  for _dh in Microsoft.OpenHarmony.TestHost.Device.dll Microsoft.OpenHarmony.Testing.Protocol.dll \
             Microsoft.OpenHarmony.Testing.Xunit.V3.dll; do
    cp -f "$DEVICEHOST/$_dh" "$P/tools/testing/device/"
  done
  echo "   placed tools/testing/Microsoft.OpenHarmony.TestHost.dll ($TFM) and tools/testing/device/ into Microsoft.OpenHarmony.Sdk/$VER"
else
  echo "   skipped test host build (PREPARE_PACKS_SKIP_TESTHOST=1)"
fi

echo "== 2/2 BCL runtime pack =="
ASPNET="$W/packs/Microsoft.AspNetCore.App.Runtime.openharmony-arm64/$RTV"
if [ -n "${ASPNETCORE_PACK_PATH:-}" ] && [ ! -f "$ASPNET/data/RuntimeList.xml" ]; then
  [ -f "$ASPNETCORE_PACK_PATH" ] || { echo "ASPNETCORE_PACK_PATH not found: $ASPNETCORE_PACK_PATH" >&2; exit 1; }
  if [ -n "${ASPNETCORE_PACK_SHA256:-}" ]; then
    _got="$(digest_artifact "$ASPNETCORE_PACK_PATH")"
    [ "$_got" = "$ASPNETCORE_PACK_SHA256" ] || { echo "sha256 mismatch for $ASPNETCORE_PACK_PATH: expected $ASPNETCORE_PACK_SHA256, got $_got" >&2; exit 1; }
  fi
  mkdir -p "$ASPNET"
  python3 - "$ASPNETCORE_PACK_PATH" "$ASPNET" <<'PY'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PY
  echo "   laid out $ASPNET"
fi

# Materialize the x86_64 packs before the arm64 "already laid out" shortcut, so a tree
# carrying only tracked pack metadata still fails closed (or derives/extracts the payload)
# instead of silently leaving stub x64 packs behind.
X64_ASPNET_VER="$(manifest_pack_version "Microsoft.AspNetCore.App.Runtime.openharmony-x64" 2>/dev/null || true)"
if [ -n "$X64_ASPNET_VER" ]; then
  echo "== 2-x64a/2 derived OpenHarmony x86_64 ASP.NET Core runtime pack =="
  X64_ASPNET="$W/packs/Microsoft.AspNetCore.App.Runtime.openharmony-x64/$X64_ASPNET_VER"
  python3 "$W/scripts/mirror-aspnetcore-pack-x64.py" "$ASPNET" "$X64_ASPNET" \
    || { echo "failed to derive $X64_ASPNET from $ASPNET" >&2; exit 1; }
fi
X64_RTV="$(manifest_pack_version "Microsoft.NETCore.App.Runtime.openharmony-x64" 2>/dev/null || true)"
if [ -n "$X64_RTV" ]; then
  echo "== 2-x64b/2 OpenHarmony x86_64 BCL runtime pack =="
  X64_BCL="$W/packs/Microsoft.NETCore.App.Runtime.openharmony-x64/$X64_RTV"
  if [ -f "$X64_BCL/runtimes/openharmony-x64/native/libcoreclr.so" ]; then
    echo "   x86_64 BCL runtime pack already laid out"
  else
    [ -n "${OPENHARMONY_X64_RUNTIME_NUPKG:-}" ] || {
      echo "x86_64 BCL runtime pack payload is missing under $X64_BCL" >&2
      echo "  set OPENHARMONY_X64_RUNTIME_NUPKG=/path/to/Microsoft.NETCore.App.Runtime.openharmony-x64.$X64_RTV.nupkg" >&2
      exit 1
    }
    [ -f "$OPENHARMONY_X64_RUNTIME_NUPKG" ] || { echo "OPENHARMONY_X64_RUNTIME_NUPKG not found: $OPENHARMONY_X64_RUNTIME_NUPKG" >&2; exit 1; }
    if [ -n "${OPENHARMONY_X64_RUNTIME_SHA256:-}" ]; then
      _x64_got="$(digest_artifact "$OPENHARMONY_X64_RUNTIME_NUPKG")"
      [ "$_x64_got" = "$OPENHARMONY_X64_RUNTIME_SHA256" ] || {
        echo "sha256 mismatch for $OPENHARMONY_X64_RUNTIME_NUPKG: expected $OPENHARMONY_X64_RUNTIME_SHA256, got $_x64_got" >&2
        exit 1
      }
    fi
    mkdir -p "$X64_BCL"
    python3 - "$OPENHARMONY_X64_RUNTIME_NUPKG" "$X64_BCL" <<'PY'
import sys, zipfile
zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])
PY
    [ -f "$X64_BCL/runtimes/openharmony-x64/native/libcoreclr.so" ] || {
      echo "$OPENHARMONY_X64_RUNTIME_NUPKG did not contain the openharmony-x64 native runtime payload" >&2
      exit 1
    }
    echo "   laid out $X64_BCL"
  fi
fi

if [ -f "$BCL/data/RuntimeList.xml" ]; then echo "   already laid out"; exit 0; fi
if [ -z "$NPKG" ]; then
  NPKG="${RUNTIME_PACK_PATH:-/data/storage/el2/base/tmp/opencode/ohos-runtime-pack.nupkg}"
  [ -n "$EXPECT_SHA" ] || EXPECT_SHA="$SHA"
  # A full-size stale/corrupt file would defeat `curl -C -`; drop it once before resuming.
  if [ -f "$NPKG" ] && [ "$(digest_artifact "$NPKG")" != "$EXPECT_SHA" ]; then
    echo "   removing stale $NPKG (sha256 mismatch)"
    rm -f "$NPKG"
  fi
  i=0
  while [ $i -lt 60 ]; do
    i=$((i+1))
    [ -s "$NPKG" ] && [ "$(digest_artifact "$NPKG")" = "$EXPECT_SHA" ] && break
    curl -sL -C - --retry 2 --retry-delay 3 --speed-limit 2048 --speed-time 30 -o "$NPKG" "${RUNTIME_PACK_URL:-$URL}" 2>/dev/null || true
  done
else
  # Re-use of a path artifact requires the digest recorded when it was admitted. The
  # sidecar only fills a gap: an explicit --sha256 / RUNTIME_PACK_SHA256 always wins, so a
  # tampered artifact plus a matching tampered sidecar cannot bypass the caller's digest.
  if [ -z "$EXPECT_SHA" ] && [ -f "$NPKG.sha256" ]; then
    EXPECT_SHA="$(cut -d' ' -f1 < "$NPKG.sha256")"
    EXPECT_SHA_SRC=sidecar
    echo "   recorded digest from $NPKG.sha256: $EXPECT_SHA"
  fi
  if [ "$EXPECT_SHA_SRC" = explicit ] && [ -f "$NPKG.sha256" ]; then
    _recorded="$(cut -d' ' -f1 < "$NPKG.sha256")"
    if [ "$_recorded" != "$EXPECT_SHA" ]; then
      echo "   note: $NPKG.sha256 records $_recorded; the explicit digest wins" >&2
    fi
  fi
  if [ -z "$EXPECT_SHA" ] && [ "$RECORD_SHA256" = 1 ]; then
    [ -f "$NPKG" ] || { echo "artifact not found: $NPKG" >&2; exit 1; }
    EXPECT_SHA="$(digest_artifact "$NPKG")"
    printf '%s  %s\n' "$EXPECT_SHA" "$(basename "$NPKG")" > "$NPKG.sha256"
    echo "   recorded sha256 to $NPKG.sha256: $EXPECT_SHA"
  fi
fi
check_artifact "$NPKG" "BCL runtime pack"
mkdir -p "$BCL"
python3 - "$NPKG" "$BCL" <<'PY'
import os, shutil, sys, zipfile
nupkg, dest = sys.argv[1], sys.argv[2]
zipfile.ZipFile(nupkg).extractall(dest)
old, new = os.path.join(dest,'runtimes','ohos-arm64'), os.path.join(dest,'runtimes','openharmony-arm64')
if os.path.isdir(old): shutil.move(old, new)
rl = os.path.join(dest,'data','RuntimeList.xml')
s = open(rl, encoding='utf-8-sig').read().replace('runtimes/ohos-arm64/','runtimes/openharmony-arm64/')
open(rl,'w',encoding='utf-8').write(s)
PY
echo "   laid out $BCL"

echo "== 2/2 normalize the runtime pack deps.json (RID rename) =="
python3 - "$BCL" <<'PY'
import glob, os, sys
root = sys.argv[1]
count = 0
for path in glob.glob(os.path.join(root, '**', '*.deps.json'), recursive=True):
    with open(path, encoding='utf-8-sig') as handle:
        text = handle.read()
    if 'ohos-arm64' in text:
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(text.replace('ohos-arm64', 'openharmony-arm64'))
        count += 1
print(f"   rewrote {count} deps.json files under {root}")
PY
