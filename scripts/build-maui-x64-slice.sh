#!/bin/sh
# Build the maui-ohos OpenHarmony x64 MAUI slice assemblies and regenerate
# .buildtasks from source.
#
# Usage:
#   DOTNET=<dotnet-with-openharmony-workload>/dotnet \
#   MAUI_ROOT=<maui-ohos checkout> \
#   sh scripts/build-maui-x64-slice.sh [--clean]
#
# Outputs (inside MAUI_ROOT):
#   artifacts/bin/{Graphics,Essentials,Core,Controls.Core,Controls.Xaml,
#                  Microsoft.AspNetCore.Components.WebView.Maui}/Release/<TFM>/
#   artifacts/bin/{Controls.BindingSourceGen,Core.HybridWebViewSourceGen,
#                  Controls.SourceGen,Controls.SourceGen.CodeFixes,
#                  Controls.Build.Tasks,Resizetizer}/Release/netstandard2.0/
#   .buildtasks/ (replaced atomically from a fresh staging directory)
#
# The build is local/offline-friendly (cached NuGet packages) and does not
# publish, tag, or modify tracked files.
set -eu

W="$(cd "$(dirname "$0")/.." && pwd)"
MAUI_ROOT="${MAUI_ROOT:-$(cd "$W/../maui-ohos" 2>/dev/null && pwd || true)}"
DOTNET="${DOTNET:-dotnet}"
TFM="${MAUI_TFM:-net12.0-openharmony23.0}"
CONFIGURATION="${CONFIGURATION:-Release}"
CLEAN=0

case "${1:-}" in
    "") ;;
    --clean) CLEAN=1 ;;
    *) printf 'usage: %s [--clean]\n' "$0" >&2; exit 2 ;;
esac

[ -n "$MAUI_ROOT" ] && [ -f "$MAUI_ROOT/src/Core/src/Core.csproj" ] || {
    printf 'build-maui-x64-slice: MAUI_ROOT is not a maui-ohos checkout: %s\n' "${MAUI_ROOT:-<unset>}" >&2
    exit 1
}
REAL_DOTNET="$(readlink -f "$DOTNET" 2>/dev/null || printf '%s' "$DOTNET")"
[ -x "$REAL_DOTNET" ] || {
    printf 'build-maui-x64-slice: dotnet not executable: %s\n' "$DOTNET" >&2
    exit 1
}
case "$TFM" in
    net*-openharmony*) ;;
    *) printf 'build-maui-x64-slice: unsupported TFM: %s\n' "$TFM" >&2; exit 2 ;;
esac
API_VERSION="${OpenHarmonyTargetFrameworkVersion:-${TFM#*-openharmony}}"
[ -n "$API_VERSION" ] || {
    printf 'build-maui-x64-slice: cannot derive OpenHarmony API version from %s\n' "$TFM" >&2
    exit 2
}

unset DOTNET_ROOT || true
export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT="${DOTNET_SYSTEM_GLOBALIZATION_INVARIANT:-1}"
export MSBUILDDISABLENODEREUSE=1 DOTNET_CLI_DO_NOT_USE_MSBUILD_SERVER=1 DOTNET_CLI_TELEMETRY_OPTOUT=1
if [ -z "${OPENSSL_CONF:-}" ] && [ -f "$HOME/.harmonybrew/etc/openssl@3/openssl.cnf" ]; then
    export OPENSSL_CONF="$HOME/.harmonybrew/etc/openssl@3/openssl.cnf"
    export DOTNET_SYSTEM_CRYPTOGRAPHY_OPENSSL_NO_LOCKING="${DOTNET_SYSTEM_CRYPTOGRAPHY_OPENSSL_NO_LOCKING:-1}"
fi

TASKS_PROJECTS="
src/Controls/src/BindingSourceGen/Controls.BindingSourceGen.csproj
src/Core/src/HybridWebViewSourceGen/Core.HybridWebViewSourceGen.csproj
src/Controls/src/SourceGen/Controls.SourceGen.csproj
src/Controls/src/SourceGen.CodeFixes/Controls.SourceGen.CodeFixes.csproj
src/Controls/src/Build.Tasks/Controls.Build.Tasks.csproj
src/SingleProject/Resizetizer/src/Resizetizer.csproj
"
SLICE_PROJECTS="
src/Graphics/src/Graphics/Graphics.csproj
src/Essentials/src/Essentials.csproj
src/Core/src/Core.csproj
src/Controls/src/Core/Controls.Core.csproj
src/Controls/src/Xaml/Controls.Xaml.csproj
src/BlazorWebView/src/Maui/Microsoft.AspNetCore.Components.WebView.Maui.csproj
"

if [ "$CLEAN" = 1 ]; then
    for proj in $TASKS_PROJECTS; do
        rm -rf "$MAUI_ROOT/artifacts/bin/$(basename "$proj" .csproj)"
    done
    for proj in $SLICE_PROJECTS; do
        rm -rf "$MAUI_ROOT/artifacts/bin/$(basename "$proj" .csproj)"
    done
fi

STAGE="$(mktemp -d "$MAUI_ROOT/.buildtasks.stage.XXXXXX")"
LOG="$(mktemp "${TMPDIR:-/tmp}/maui-slice-build.XXXXXX")"
cleanup() {
    [ -z "${STAGE:-}" ] || rm -rf "$STAGE"
    [ -z "${LOG:-}" ] || rm -f "$LOG"
}
trap cleanup EXIT INT TERM

COMMON_OPTS="-p:_MauiBuildTasksLocation=$STAGE/ -p:RestoreIgnoreFailedSources=true -p:NuGetAudit=false -p:UseSharedCompilation=false -p:BuildInParallel=false -nr:false -m:1 -v:m --nologo"
TASK_OPTS="-c $CONFIGURATION -p:TargetFramework=netstandard2.0 -p:BuildTaskOnlyBuild=true"
SLICE_OPTS="-c $CONFIGURATION -p:TargetFramework=$TFM -p:MauiPlatforms=$TFM -p:OpenHarmonyTargetFrameworkVersion=$API_VERSION"

build_one() {
    proj="$1"
    label="$2"
    opts="$3"
    printf '== build %s (%s) ==\n' "$label" "$proj"
    if ! "$REAL_DOTNET" build "$MAUI_ROOT/$proj" $opts $COMMON_OPTS >"$LOG" 2>&1; then
        printf 'build-maui-x64-slice: FAILED: %s\n' "$proj" >&2
        tail -60 "$LOG" >&2
        exit 1
    fi
}

printf '== maui-ohos OpenHarmony x64 slice ==\n'
printf 'maui root: %s\n' "$MAUI_ROOT"
printf 'dotnet:    %s\n' "$REAL_DOTNET"
printf 'tfm:       %s\n' "$TFM"
printf 'buildtasks stage: %s\n' "$STAGE"

for proj in $TASKS_PROJECTS; do
    build_one "$proj" "build-tasks" "$TASK_OPTS"
done
for proj in $SLICE_PROJECTS; do
    build_one "$proj" "slice" "$SLICE_OPTS"
done

for required in \
    Microsoft.Maui.Core.BundledVersions.targets \
    Microsoft.Maui.Controls.Build.Tasks.dll \
    Microsoft.Maui.Controls.SourceGen.dll \
    Microsoft.Maui.Controls.BindingSourceGen.dll \
    Microsoft.Maui.Core.HybridWebViewSourceGen.dll \
    Microsoft.Maui.Resizetizer.dll; do
    [ -f "$STAGE/$required" ] || {
        printf 'build-maui-x64-slice: buildtasks staging missing %s\n' "$required" >&2
        exit 1
    }
done
for project in Graphics Essentials Core Controls.Core Controls.Xaml Microsoft.AspNetCore.Components.WebView.Maui; do
    [ -d "$MAUI_ROOT/artifacts/bin/$project/Release/$TFM" ] || {
        printf 'build-maui-x64-slice: slice output missing: %s/Release/%s\n' "$project" "$TFM" >&2
        exit 1
    }
done

OLD="$MAUI_ROOT/.buildtasks.old.$$"
rm -rf "$OLD"
if [ -d "$MAUI_ROOT/.buildtasks" ]; then
    mv "$MAUI_ROOT/.buildtasks" "$OLD"
fi
mv "$STAGE" "$MAUI_ROOT/.buildtasks"
STAGE=""
rm -rf "$OLD"

COMMIT="$(git -C "$MAUI_ROOT" rev-parse HEAD 2>/dev/null || printf 'unknown')"
if [ -n "$(git -C "$MAUI_ROOT" status --porcelain 2>/dev/null || true)" ]; then
    DIRTY=true
else
    DIRTY=false
fi
BT_COUNT="$(find "$MAUI_ROOT/.buildtasks" -type f | wc -l | tr -d ' ')"
printf 'maui-slice-build: OK maui_commit=%s maui_dirty=%s tfm=%s buildtasks_files=%s\n' \
    "$COMMIT" "$DIRTY" "$TFM" "$BT_COUNT"
for rel in \
    "artifacts/bin/Graphics/Release/$TFM/Microsoft.Maui.Graphics.dll" \
    "artifacts/bin/Essentials/Release/$TFM/Microsoft.Maui.Essentials.dll" \
    "artifacts/bin/Core/Release/$TFM/Microsoft.Maui.dll" \
    "artifacts/bin/Controls.Core/Release/$TFM/Microsoft.Maui.Controls.dll" \
    "artifacts/bin/Controls.Xaml/Release/$TFM/Microsoft.Maui.Controls.Xaml.dll" \
    "artifacts/bin/Microsoft.AspNetCore.Components.WebView.Maui/Release/$TFM/Microsoft.AspNetCore.Components.WebView.Maui.dll" \
    ".buildtasks/Microsoft.Maui.Controls.SourceGen.dll" \
    ".buildtasks/Microsoft.Maui.Controls.BindingSourceGen.dll" \
    ".buildtasks/Microsoft.Maui.Core.HybridWebViewSourceGen.dll" \
    ".buildtasks/Microsoft.Maui.Resizetizer.dll"; do
    [ -f "$MAUI_ROOT/$rel" ] || continue
    sha256sum "$MAUI_ROOT/$rel" | sed "s|  $MAUI_ROOT/|  |"
done
