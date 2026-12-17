#!/bin/sh
# run-ohos-tests.sh - build, sign and run an OpenHarmony test project.
#
# The OpenHarmony sandbox refuses to execute a native apphost unless it carries
# a .codesign entry. The workload's Microsoft.OpenHarmony.Sdk signs apphosts on
# an OpenHarmony host, but plain-TFM (net11.0) test projects and CI builds may
# be outside that path. This wrapper builds, signs the apphost when needed, and
# runs the tests through Microsoft.Testing.Platform (MTP).
#
# The project must use xUnit v3 + MTP and a global.json with
#   { "test": { "runner": "Microsoft.Testing.Platform" } }
# (the template writes the runner instructions; see the MSBuild analysis doc).
#
# Usage: sh scripts/run-ohos-tests.sh [project-dir]
# Env: DOTNET, CONFIG (default Release), DOTNET_SYSTEM_GLOBALIZATION_INVARIANT
set -eu

DIR="${1:-$PWD}"
DOTNET="${DOTNET:-dotnet}"
CONFIG="${CONFIG:-Release}"

[ -d "$DIR" ] || { echo "run-ohos-tests: no such directory: $DIR" >&2; exit 2; }
cd "$DIR"

case "$DOTNET" in
    */*) [ -x "$DOTNET" ] || { echo "run-ohos-tests: $DOTNET is not executable" >&2; exit 2; } ;;
    *) command -v "$DOTNET" >/dev/null 2>&1 || { echo "run-ohos-tests: dotnet not found" >&2; exit 2; } ;;
esac

echo "==> build ($CONFIG)"
"$DOTNET" build -c "$CONFIG"

# Project assembly name (explicit <AssemblyName>, else the first csproj name).
csproj="$(ls -1 *.csproj 2>/dev/null | head -1 || true)"
[ -n "$csproj" ] || { echo "run-ohos-tests: no csproj in $DIR" >&2; exit 2; }
name="$(sed -n 's/.*<AssemblyName>\([^<]*\)<\/AssemblyName>.*/\1/p' "$csproj" | head -1)"
[ -n "$name" ] || name="${csproj%.csproj}"

apphost="$(find "bin/$CONFIG" -maxdepth 3 -type f -name "$name" 2>/dev/null | head -1 || true)"

if [ -n "$apphost" ] && [ -x "$apphost" ]; then
    host_rid="$("$DOTNET" --info 2>/dev/null | sed -n 's/^ *RID: *//p' | head -1)"
    if [ "$host_rid" = "openharmony-arm64" ] || [ -n "${OHOS_SELFSIGN:-}" ]; then
        echo "==> selfsign apphost ($apphost)"
        "$DOTNET" selfsign "$apphost" || echo "run-ohos-tests: WARN selfsign failed" >&2
    fi
else
    echo "==> no apphost (apphost-less layout); MTP will run the test dll"
fi

if [ ! -f global.json ] || ! grep -q 'Microsoft.Testing.Platform' global.json; then
    echo "run-ohos-tests: WARN global.json does not select the MTP runner;" >&2
    echo "  add {\"test\":{\"runner\":\"Microsoft.Testing.Platform\"}} (VSTest testhost is not usable on OHOS)" >&2
fi

echo "==> test (MTP)"
# Full globalization is the default; only pass through an explicit invariant opt-out.
if [ -n "${DOTNET_SYSTEM_GLOBALIZATION_INVARIANT:-}" ]; then
    export DOTNET_SYSTEM_GLOBALIZATION_INVARIANT
fi
"$DOTNET" test --no-build -c "$CONFIG"
