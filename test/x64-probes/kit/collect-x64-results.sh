#!/system/bin/sh
# Packages the collected result directory for returning to the test owner.
set -u
export PATH=/system/bin:/vendor/bin:/bin:$PATH
OUT_BASE="${X64_RESULTS_DIR:-/data/local/tmp/x64-kit-results}"
[ -d "$OUT_BASE" ] || { echo "ERROR: no results directory $OUT_BASE" >&2; exit 1; }
find "$OUT_BASE" -maxdepth 2 -type f | sort
if command -v tar >/dev/null 2>&1; then
    TAR="/data/local/tmp/x64-kit-results-$(date +%Y%m%d-%H%M%S).tar.gz"
    tar -czf "$TAR" -C "$OUT_BASE" . && echo "archive=$TAR"
else
    echo "tar not found; copy the results directory manually"
fi
