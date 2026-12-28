#!/bin/sh
# Offline contract checks for the local x64 MAUI workload pack generator,
# installer bundle layout and smoke-build helper.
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
check_contains "$B" "<UseMaui>true</UseMaui>" "smoke helper enables UseMaui"
check_contains "$B" "assert '<UseMaui>true</UseMaui>' in s and 'MauiLibsDir' not in s" "smoke helper removes direct MauiLibsDir references"
check_contains "$B" "library-packs" "smoke helper restores from workload library-packs"
check_contains "$D" "make-maui-x64-workload-pack.py" "workload docs document the generator"
check_contains "$D" "maui-openharmony" "workload docs document the local workload id"
check_contains "$D" "12.0.0-dev" "workload docs document the local pack version"

printf '\nselftest-maui-x64-workload: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
