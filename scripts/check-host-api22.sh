#!/bin/sh
# Verify a packaged libopenharmonyhost.so can load on API 22.
#
# API 22 libace_ndk.z.so does not export
# OH_ArkUI_NativeModule_GetNativeAccessibilityProvider; the host must resolve
# that optional symbol with dlsym (host_napi.cpp) and degrade only the
# custom-node accessibility provider. Fail closed when no nm/llvm-nm can
# inspect the ELF, so a clean bundle cannot silently ship the old host.
#
# Usage: sh scripts/check-host-api22.sh <libopenharmonyhost.so>
set -eu

host_so="${1:?usage: check-host-api22.sh <libopenharmonyhost.so>}"
[ -f "$host_so" ] || { echo "ERROR: host library not found: $host_so" >&2; exit 1; }

for candidate in ${NM:-} nm llvm-nm; do
    command -v "$candidate" >/dev/null 2>&1 || continue
    out="$("$candidate" -D -u "$host_so" 2>/dev/null)" || continue
    if printf '%s\n' "$out" | grep -q 'OH_ArkUI_NativeModule_GetNativeAccessibilityProvider'; then
        echo "ERROR: $host_so directly imports OH_ArkUI_NativeModule_GetNativeAccessibilityProvider (API 22 load failure); rebuild with scripts/build-host.sh (HOST_PACK_VERSION=<sdk-pack>) or use the pinned workload-host-11.0.2 host archive" >&2
        exit 1
    fi
    exit 0
done

echo "ERROR: no nm/llvm-nm found to verify $host_so" >&2
exit 1
