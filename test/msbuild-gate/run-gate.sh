#!/bin/sh
# run-gate.sh - device-side MSBuild build/test gate.
#
# 1. builds and runs a net11.0-openharmony26.0 app (workload TFM),
# 2. builds, signs and runs a net11.0 xUnit v3/MTP test project,
# 3. asserts the OpenHarmony + Linux platform probes and a passing test run.
#
# Runs on the OpenHarmony host with the installed .NET SDK/workload.
set -eu

DOTNET="${DOTNET:-dotnet}"
HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$HERE/hello-app"
TEST="$HERE/hello-test"
WRAPPER="$HERE/../../scripts/run-ohos-tests.sh"

command -v "$DOTNET" >/dev/null 2>&1 || { echo "run-gate: dotnet not found" >&2; exit 2; }
[ -f "$WRAPPER" ] || { echo "run-gate: missing $WRAPPER" >&2; exit 2; }

echo "== build the OpenHarmony TFM app =="
(cd "$APP" && "$DOTNET" build -c Release)

app_dll="$APP/bin/Release/net11.0-openharmony26.0/openharmony-arm64/hello-app.dll"
[ -f "$app_dll" ] || { echo "run-gate: app dll missing: $app_dll" >&2; exit 1; }
out="$("$DOTNET" "$app_dll")"
echo "$out"
echo "$out" | grep -q 'osplatform openharmony: True' || { echo "run-gate: openharmony probe failed" >&2; exit 1; }
echo "$out" | grep -q 'osplatform linux: True' || { echo "run-gate: linux probe failed" >&2; exit 1; }

echo "== build, sign and run the MTP test project =="
sh "$WRAPPER" "$TEST"

echo "== msbuild gate: OK =="
