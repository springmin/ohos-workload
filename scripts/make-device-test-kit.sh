#!/bin/sh
# Builds and assembles the OpenHarmony MAUI device-test kit (the "delivery kit"):
#   4 self-signed haps  hello-maui-app.hap, hello-maui-app-permissions.hap,
#     hello-maui-app-api20.hap, hello-maui-app-api20-permissions.hap (26.0/20.0 band x optional
#     OpenHarmonyExtraPermissions), signed with OUR debug material only (profile bound to the
#     example UDID): a real device rejects them (9568257/9568344), and the kit-root 签名说明.txt
#     states this. tester-run.sh and the shipped docs address these names - keep them.
#   1 unsigned hap      hello-maui-app-unsigned.hap (26.0, re-sign-then-install variant)
#   0/2 blazor haps     hello-blazorwasm-host-unsigned.hap and its no-CSP A/B twin
#                       hello-blazorwasm-host-nocsp-unsigned.hap only with --with-blazor
#                       (Blazor WASM site embedded into the ArkTS ArkWeb host; bundle
#                       com.example.opendotnet; unsigned like the variant above; FIX-BLZ-PATH
#                       added the twin so one device run can A/B the CSP header)
#   9 docs             验收说明.md 快速开始.md 真机操作手册.md 文档索引.md 签名与UDID指南.md
#                       自签说明.md 最终状态.md README-交付说明.md + 签名说明.txt (generated here
#                       from the heredoc, so it always matches the kit's actual hap names)
#   0/1 meta           目标设备.txt only with --sign-external (UDID + profile sha256 + method)
#   runtime-mode.txt (kit root; the whole-kit MS-MODE annotation, see --runtime-mode below)
#   verify-kit.sh + SHA256SUMS (every hap/doc/script) + <out>.tar.gz (kit root, packed flat)
# The haps are (re)published from test/hello-maui-app for both API bands with and without
# OpenHarmonyExtraPermissions, using <dist-dir>/ets/modules.abc as the ArkTS shell (the 20.0
# publishes use the TargetFrameworks/TargetFramework override from the acceptance doc); each
# publish lands in test/hello-maui-app/bin/Release/<tfm>/openharmony-arm64/ and is copied into
# the kit right away. Signing embeds a timestamp, so SHA256SUMS is always regenerated, never
# carried over.
# Usage: scripts/make-device-test-kit.sh [--runtime-mode aot|jit|interp] [--kit-dir <dir>]
#          [--dist-dir <dir>] [--out <tar.gz>] [--skip-tar] [--publish] [--dry-run]
#          [--with-blazor] [--blazor-bundle <name>]
#          [--sign-external <profile> <key> <alias> <expect-udid>]
#   see usage() for defaults (kit dir $DEVICE_TEST_KIT_DIR or the approved opencode tmp dir,
#   dist dir <repo>/dist, out <kit-dir>.tar.gz) and the full option text.
#   --runtime-mode is the MS-MODE switch for the whole kit (AOT-DEFAULT, 2026-10-03):
#   aot (the default) publishes the 5 MAUI haps with the NativeAOT recipe
#   (-p:PublishAot=true -p:PublishAotUsingRuntimePack=true -p:NativeLib=Shared +
#   -p:OpenHarmonyRuntimeMode=aot + OpenHarmonyUIPage; the DEVCOMPAT payload staging and the
#   static-web-asset/hybrid staging stay at their defaults) and writes runtime-mode.txt=aot;
#   jit keeps the previous JIT publish and gets the -jit suffix on the default kit dir/out so
#   both shapes can sit next to each other; interp is refused here because the interpreter is
#   an independent pack (ohos-interpreter-pack-*.tar.gz asset + scripts/make-mode-kit.sh
#   --mode interp) and never rides the main delivery kit.
#   --dry-run prints the publish commands (including the mode-specific properties) without
#   requiring a dotnet/SDK/device; the actual kit assembly is never reached.
#   --with-blazor adds the optional Blazor WASM ArkWeb host hap: the recipe gate is a
#   `run-smoke.sh --require --slim` publish (x64 only, no device/SDK needed) whose output the
#   host packer embeds; it needs the hvigor toolchain from scripts/build-arkts-shell.sh
#   (<repo>/.arkts-build) and ships the UNSIGNED hap only (tester re-signs, like the unsigned
#   MAUI variant). --blazor-bundle overrides the default bundle com.example.opendotnet.
#   --sign-external pre-signs every hap (unsigned variant included) with an external debug
#   profile/key for one UDID via sign-for-device.sh --external: the p7b must list the UDID
#   (fail closed), the app cert chain (*.cer next to the p7b, or OHOS_EXT_CERT) is required,
#   and the password comes from the terminal or OHOS_KEY_PWD_FILE / stdin.
# Env: DOTNET, RUNTIME_OHOS_PLANS (runtime-ohos docs/plans), OHOS_EXT_CERT, OHOS_KEY_PWD_FILE,
#      DEVICE_TEST_KIT_RUNTIME_MODE (same as --runtime-mode, default aot),
#      DEVICE_TEST_KIT_INVARIANT_GLOBALIZATION (default on; 0/false/no/off drops the AOT
#      -p:InvariantGlobalization=true - this image's AOT runtime has no system ICU and the
#      first hosting call FailFasts without it), OHOS_AOT_HOOKS
#      (optional CustomAfterMicrosoftCommonTargets hook for the rc.2 Exec workaround on
#      HarmonyOS hosts; see test/hello-maui-app/publish-aot.sh).
#      DEVICE_TEST_KIT_WEBAUTH_PROBE=1 adds -p:WebAuthProbe=true to every MAUI publish, which
#      compiles only the app://webauth/* device probe triggers/UI into the sample (kit #54 rev2
#      shape). The myapp://callback module.json route is declared by hello-maui-app.csproj
#      unconditionally (WEBAUTH-DECOUPLE, 2026-10-11) and ships in every kit; check_webauth
#      fails assembly if a hap ever loses it again.
# The kit dir is rebuilt from scratch in a staging dir and swapped in, so stale files cannot
# leak into SHA256SUMS. verify-kit.sh always comes from the repo; 自签说明.md and
# README-交付说明.md come from runtime-ohos docs/plans (2026-09-21-ohos-tester-selfsign.md,
# 2026-09-21-ohos-delivery-kit-readme.md) and 真机操作手册.md / 最终状态.md from
# 2026-09-21-openharmony-device-run-playbook.md / 2026-09-21-ohos-final-status.md, when that checkout
# exists (updated repo docs are never shadowed by stale kit copies), else from a previous kit
# run; the SHA256SUMS *.md glob picks every shipped doc up.
# --publish passes DEVICE_TEST_KIT_SHA256 (plus the bundle's digest) and
# --allow-clobber-mismatch (a rebuilt kit intentionally replaces the previous assets;
# publish-workload-release.sh still verifies each local file against the supplied digest and
# compares it with the published asset digest) and --kit-tree-digest, so the release notes
# carry the digest a tester binds with `sh verify-kit.sh --expect-tree-digest <hex>`. The tree
# digest (verify-kit.sh --tree-digest) is a sha256 over the sorted relative paths + per-file
# sha256 of the assembled kit (no modes/mtimes/owners) that ignores the kit's root-level
# transport archive and checksum sidecar, so an extract-in-place tester computes the same
# value this build did on the clean kit directory.
set -e

log()  { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
warn() { printf '[%s] WARN: %s\n' "$(date '+%H:%M:%S')" "$*" >&2; }

W="$(cd "$(dirname "$0")/.." && pwd)"
PROJ="$W/test/hello-maui-app"
DOTNET="${DOTNET:-dotnet}"
# Shared, overridable dotnet environment (MSBuild server/node reuse off, a TMPDIR that can host
# the server socket) for the publishes below; see "Known environment quirks" in
# docs/openharmony-hap-packaging.md.
. "$W/scripts/lib-dotnet-env.sh" "$W"
DEFAULT_KIT_DIR=/data/storage/el2/base/tmp/opencode/device-test-kit
KIT_DIR="${DEVICE_TEST_KIT_DIR:-$DEFAULT_KIT_DIR}"
DIST_DIR="$W/dist"
RUNTIME_PLANS="${RUNTIME_OHOS_PLANS:-$(dirname "$W")/runtime-ohos/docs/plans}"
VERIFY_KIT_SRC="$W/scripts/verify-kit.sh"
RUNTIME_MODE="${DEVICE_TEST_KIT_RUNTIME_MODE:-aot}"
OUT=""
SKIP_TAR=0
PUBLISH=0
DRY=0
KIT_DIR_SET=0
WITH_BLAZOR=0
BLAZOR_BUNDLE=""
SIGN_EXTERNAL=0
EXT_PROFILE=""
EXT_KEY=""
EXT_ALIAS=""
EXT_UDID=""

# Delivery permissions for the two "permissions" variants (acceptance doc 1b).
PERMS="ohos.permission.ACCESS_BLUETOOTH;ohos.permission.PRINT;ohos.permission.READ_CONTACTS;ohos.permission.READ_CALENDAR;ohos.permission.WRITE_CALENDAR"

usage() {
    cat <<EOF
usage: $0 [--runtime-mode aot|jit|interp] [--kit-dir <dir>] [--dist-dir <dir>]
          [--out <tar.gz>] [--skip-tar] [--publish] [--dry-run]
          [--with-blazor] [--blazor-bundle <name>]
          [--sign-external <profile> <key> <alias> <expect-udid>]

Builds the 4 self-signed + 1 unsigned demo haps, copies the acceptance/signing/operator docs,
the self-signed status page (签名说明.txt) and the tester self-check script, writes SHA256SUMS
and packs the kit tarball.

--runtime-mode (default aot; env DEVICE_TEST_KIT_RUNTIME_MODE) selects the MS-MODE shape of the
whole kit: aot publishes the 5 MAUI haps with the NativeAOT recipe (lib<stem>.so in the hap,
marker libs/<abi>/runtime-mode.txt=aot, JIT runtime natives absent; the recipe injects
-p:InvariantGlobalization=true by default because this image has no system ICU - explicit
opt-out: DEVICE_TEST_KIT_INVARIANT_GLOBALIZATION=0) and keeps the canonical kit
name; jit keeps the JIT publish and appends -jit to the default kit dir/out. interp is refused
here: the interpreter ships as an independent pack (ohos-interpreter-pack-*.tar.gz + scripts/
make-mode-kit.sh --mode interp --interp-pack <dir>), never inside the main delivery kit. The kit
root carries runtime-mode.txt so a tester can tell the two shapes apart.

--dry-run prints the four publish commands of the selected mode (mode-specific properties
included) and exits without needing dotnet, an SDK or the project tree.

The 4 default haps are self-signed with our own debug material, so a real device rejects them
(9568257 / 9568344): only the re-signed hello-maui-app-unsigned.hap (or a --sign-external kit)
is installable. 签名说明.txt states this in the kit root.

--with-blazor additionally publishes the Blazor WASM smoke site (recipe gate:
run-smoke.sh --require --slim) and packs it into the ArkTS ArkWeb host as TWO extra UNSIGNED
haps: hello-blazorwasm-host-unsigned.hap and the no-CSP A/B twin
hello-blazorwasm-host-nocsp-unsigned.hap (bundle com.example.opendotnet; re-sign before
install). Needs the hvigor toolchain from scripts/build-arkts-shell.sh (<repo>/.arkts-build).

--sign-external pre-signs every hap (including the unsigned variant and the --with-blazor
hap) for one device UDID with the tester's own debug profile/key; the kit then also carries
目标设备.txt.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --runtime-mode)
            shift
            [ $# -ge 1 ] || { warn "--runtime-mode needs aot|jit|interp"; usage >&2; exit 2; }
            RUNTIME_MODE="$1" ;;
        --kit-dir)  shift; KIT_DIR="$1"; KIT_DIR_SET=1 ;;
        --dist-dir) shift; DIST_DIR="$1" ;;
        --out)      shift; OUT="$1" ;;
        --sign-external)
            [ $# -ge 5 ] || { warn "--sign-external needs <profile> <key> <alias> <expect-udid>"; usage >&2; exit 2; }
            EXT_PROFILE="$2"; EXT_KEY="$3"; EXT_ALIAS="$4"; EXT_UDID="$5"
            SIGN_EXTERNAL=1
            shift 4 ;;
        --skip-tar) SKIP_TAR=1 ;;
        --publish)  PUBLISH=1 ;;
        --dry-run)  DRY=1 ;;
        --with-blazor) WITH_BLAZOR=1 ;;
        --blazor-bundle)
            shift
            [ $# -ge 1 ] || { warn "--blazor-bundle needs <name>"; usage >&2; exit 2; }
            BLAZOR_BUNDLE="$1" ;;
        -h|--help)  usage; exit 0 ;;
        *) warn "unknown argument: $1"; usage >&2; exit 2 ;;
    esac
    shift
done

# The MS-MODE switch: aot is the distribution default (AOT-DEFAULT, 2026-10-03); the JIT shape
# stays available for the debug/ACL domain; the interpreter shape is an independent pack and is
# refused here so it can never leak into the main kit.
case "$RUNTIME_MODE" in
    aot|jit|interp) ;;
    *) warn "unknown --runtime-mode: $RUNTIME_MODE (use aot, jit or interp)"; exit 2 ;;
esac
# AOT publishes inject -p:InvariantGlobalization=true by default: this image's AOT runtime cannot
# resolve an ICU provider and the first hosting call FailFasts without invariant mode (KIT54).
# Any value except 0/false/no/off keeps the default; the opt-out drops the property entirely so
# an ICU-carrying shape can be built deliberately.
INVARIANT_GLOBALIZATION=1
case "$(printf '%s' "${DEVICE_TEST_KIT_INVARIANT_GLOBALIZATION:-1}")" in
    0|[Ff]alse|[Nn]o|[Oo]ff) INVARIANT_GLOBALIZATION=0 ;;
esac
if [ "$RUNTIME_MODE" = interp ]; then
    warn "--runtime-mode interp 不随主交付包：解释器以独立 pack 分发"
    warn "  资产: ohos-interpreter-pack-*.tar.gz（release 并列件）；独立变体:"
    warn "    sh scripts/make-mode-kit.sh --project test/hello-maui-app/hello-maui-app.csproj \\"
    warn "        --tfm <tfm> --out-dir <dir> --mode interp --interp-pack <解包目录>"
    warn "  主 kit 只出 aot|jit（见 docs/openharmony-hap-packaging.md「Runtime mode kits」）"
    exit 2
fi
MODE_SUFFIX=""
[ "$RUNTIME_MODE" = jit ] && MODE_SUFFIX="-jit"
# The default kit dir/out get the -jit suffix so an AOT (default) kit and a JIT variant kit can
# coexist; an explicit --kit-dir/--out always wins verbatim.
if [ "$KIT_DIR_SET" = 0 ] && [ -z "${DEVICE_TEST_KIT_DIR:-}" ]; then
    DEFAULT_KIT_DIR="$DEFAULT_KIT_DIR$MODE_SUFFIX"
    KIT_DIR="$DEFAULT_KIT_DIR"
fi

case "$KIT_DIR" in
    ""|"/"|"."|"..") warn "invalid kit dir: '$KIT_DIR'"; exit 2 ;;
esac
[ -n "$OUT" ] || OUT="$(dirname "$KIT_DIR")/$(basename "$KIT_DIR").tar.gz"
if [ "$SKIP_TAR" = 1 ] && [ "$PUBLISH" = 1 ]; then
    warn "--publish needs a tarball (drop --skip-tar)"; exit 2
fi

if [ "$DRY" != 1 ]; then
    command -v "$DOTNET" >/dev/null 2>&1 || { warn "dotnet not found: $DOTNET (set DOTNET=)"; exit 1; }
    [ -d "$PROJ" ] || { warn "demo project not found: $PROJ"; exit 1; }
    [ -f "$DIST_DIR/ets/modules.abc" ] || {
        warn "ArkTS shell not found: $DIST_DIR/ets/modules.abc (run scripts/build-arkts-shell.sh or set --dist-dir)"
        exit 1
    }
    [ -f "$VERIFY_KIT_SRC" ] || {
        warn "kit verifier not found: $VERIFY_KIT_SRC (expected in a full checkout)"
        exit 1
    }
fi

if [ "$SIGN_EXTERNAL" = 1 ]; then
    [ -f "$W/scripts/sign-for-device.sh" ] || { warn "sign-for-device.sh not found under $W/scripts"; exit 1; }
    if [ "$DRY" != 1 ]; then
        [ -f "$EXT_PROFILE" ] || { warn "--sign-external profile not found: $EXT_PROFILE"; exit 1; }
        [ -f "$EXT_KEY" ] || { warn "--sign-external key not found: $EXT_KEY"; exit 1; }
        [ -z "${OHOS_EXT_CERT:-}" ] || [ -f "$OHOS_EXT_CERT" ] || { warn "OHOS_EXT_CERT not found: $OHOS_EXT_CERT"; exit 1; }
        [ -z "${OHOS_KEY_PWD_FILE:-}" ] || [ -f "$OHOS_KEY_PWD_FILE" ] || { warn "OHOS_KEY_PWD_FILE not found: $OHOS_KEY_PWD_FILE"; exit 1; }
    fi
    [ -n "$EXT_ALIAS" ] || { warn "--sign-external alias is empty"; exit 1; }
    [ -n "$EXT_UDID" ] || { warn "--sign-external expect-udid is empty"; exit 1; }
fi

# --with-blazor wiring: the recipe gate is the publish itself (run-smoke.sh --require --slim),
# x64-only, so a broken Blazor/WebAssembly restore aborts before any hap work. pack-host.sh
# consumes the hvigor toolchain that build-arkts-shell.sh installs once per build machine.
BLAZOR_SMOKE="$W/test/hello-blazorwasm/run-smoke.sh"
BLAZOR_PACK="$W/test/hello-blazorwasm/arkts-host/pack-host.sh"
BLAZOR_HVIGOR="$W/.arkts-build/hvigor/node_modules/@ohos/hvigor/bin/hvigor.js"
if [ "$WITH_BLAZOR" != 1 ] && [ -n "$BLAZOR_BUNDLE" ]; then
    warn "--blazor-bundle 只在 --with-blazor 下生效（未加 --with-blazor）"; exit 2
fi
if [ -n "$BLAZOR_BUNDLE" ]; then
    case "$BLAZOR_BUNDLE" in
        ''|*[!A-Za-z0-9._]*) warn "--blazor-bundle 只允许字母/数字/点/下划线，得到: '$BLAZOR_BUNDLE'"; exit 2 ;;
    esac
fi
if [ "$WITH_BLAZOR" = 1 ]; then
    [ -f "$BLAZOR_SMOKE" ] || { warn "Blazor smoke not found: $BLAZOR_SMOKE"; exit 1; }
    [ -f "$BLAZOR_PACK" ] || { warn "Blazor host packer not found: $BLAZOR_PACK"; exit 1; }
    if [ ! -f "$BLAZOR_HVIGOR" ]; then
        warn "hvigor toolchain not found: $BLAZOR_HVIGOR"
        warn "  run scripts/build-arkts-shell.sh once on this build host (installs .arkts-build),"
        warn "  or point HVIGOR_JS at an existing hvigor.js entry point"
        [ "$DRY" = 1 ] || exit 1
    fi
fi

# Kit-only docs: the repo source (docs/plans mirrors) wins so doc fixes always ship;
# a previous kit directory is only a fallback when the checkout is not available.
SELF_SIGN_SRC="$RUNTIME_PLANS/2026-09-21-ohos-tester-selfsign.md"
[ -f "$SELF_SIGN_SRC" ] || SELF_SIGN_SRC="$KIT_DIR/自签说明.md"
[ -f "$SELF_SIGN_SRC" ] || SELF_SIGN_SRC="$DEFAULT_KIT_DIR/自签说明.md"
KIT_README_SRC="$RUNTIME_PLANS/2026-09-21-ohos-delivery-kit-readme.md"
[ -f "$KIT_README_SRC" ] || KIT_README_SRC="$KIT_DIR/README-交付说明.md"
[ -f "$KIT_README_SRC" ] || KIT_README_SRC="$DEFAULT_KIT_DIR/README-交付说明.md"

need_file() {
    [ -f "$1" ] || { warn "missing input: $1${2:+ ($2)}"; exit 1; }
}

# The hap packaging targets resolve the toolchain explicitly (audit V5): OpenHarmonyToolchainDir
# or OpenHarmonySdkRoot (OHOS_SDK_ROOT) + toolchains/lib. Nothing under $HOME is probed by the
# pack, so this script resolves the local homebrew Cellar layout itself (or takes an explicit
# root) and exports the properties the targets consume. OHOS_NDK/c++ lookup then works too.
resolve_ohos_sdk_root() {
    if [ -n "${OpenHarmonySdkRoot:-}" ] || [ -n "${OHOS_SDK_ROOT:-}" ]; then
        return 0
    fi
    _candidate=""
    if [ -n "${OHOS_SDK:-}" ] && [ -x "${OHOS_SDK}/toolchains/lib/ohos_packing_tool" ]; then
        _candidate="$OHOS_SDK"
    else
        # Local dev convenience only; the resolution is explicit and logged, not a silent probe.
        for _dir in "$HOME"/.harmonybrew/Cellar/ohos-sdk/*/; do
            [ -x "${_dir}toolchains/lib/ohos_packing_tool" ] && _candidate="${_dir%/}"
        done
    fi
    if [ -z "$_candidate" ]; then
        warn "no OpenHarmony SDK root found: set OpenHarmonySdkRoot (or OHOS_SDK_ROOT/OHOS_SDK) to the SDK root that contains toolchains/lib and toolchains/restool"
        exit 1
    fi
    export OpenHarmonySdkRoot="$_candidate"
    export OHOS_SDK_ROOT="${OHOS_SDK_ROOT:-$_candidate}"
    export OHOS_NDK="${OHOS_NDK:-$_candidate/native}"
    log "OpenHarmony SDK root: $OpenHarmonySdkRoot"
}
if [ "$DRY" != 1 ]; then
    resolve_ohos_sdk_root
fi

# rc.2 Exec workaround (same plumb as test/hello-maui-app/publish-aot.sh): on HarmonyOS hosts the
# built-in Exec task becomes a Windows batch wrapper; an optional hook replaces it. Only needed
# for AOT publishes here, and only when the caller points OHOS_AOT_HOOKS at the targets file.
if [ "$RUNTIME_MODE" = aot ] && [ -n "${OHOS_AOT_HOOKS:-}" ]; then
    [ -f "$OHOS_AOT_HOOKS" ] || { warn "OHOS_AOT_HOOKS file not found: $OHOS_AOT_HOOKS"; exit 1; }
    export CustomAfterMicrosoftCommonTargets="$OHOS_AOT_HOOKS"
    export OhosTaskHostOverride=true
    log "AOT Exec hook: $OHOS_AOT_HOOKS"
fi

STAGE="$KIT_DIR.stage.$$"
LOG_DIR="$STAGE/.logs"
trap 'rm -rf "$STAGE"' 0 1 2 15
rm -rf "$STAGE"
mkdir -p "$STAGE" "$LOG_DIR"

print_cmd() {
    _line=""
    for _a in "$@"; do
        case "$_a" in
            *[!A-Za-z0-9_./:=+-]*) _q="'$(printf '%s' "$_a" | sed "s/'/'\\\\''/g")'" ;;
            *) _q="$_a" ;;
        esac
        _line="$_line $_q"
    done
    printf '+%s\n' "$_line"
}

# publish one band/permissions combination; output stays in the bin dir for copy_hap.
publish_variant() {
    _tfm="$1"; _perms="$2"
    if [ -n "$_perms" ]; then
        log "== publishing $_tfm with extra permissions =="
    else
        log "== publishing $_tfm =="
    fi
    # OpenHarmonyUIPage is required, not cosmetic: it selects the UI ArkTS shell (XComponent +
    # loadContent) and writes main_pages.json. Without it the hap carries the headless abc and
    # the window paints nothing (see docs/openharmony-hap-packaging.md "NativeAOT HAP variant").
    set -- "$PROJ" -c Release -r openharmony-arm64 -m:1 \
        -p:OpenHarmonyUIPage=pages/Index \
        -p:OpenHarmonyArktsModulesAbc="$DIST_DIR/ets/modules.abc" \
        -p:OpenHarmonyHapPackage=true
    if [ "$_tfm" = "net11.0-openharmony20.0" ]; then
        # documented repro for the API 20 band override (the project multi-targets)
        set -- "$@" -p:TargetFrameworks="net11.0-openharmony20.0" -p:TargetFramework="net11.0-openharmony20.0"
    else
        set -- "$@" -f "$_tfm"
    fi
    if [ -n "$_perms" ]; then
        set -- "$@" "-p:OpenHarmonyExtraPermissions=\"$_perms\""
    fi
    # MS-MODE: the mode switch goes last so it always wins over an inherited property. AOT uses
    # the verified publish-aot.sh/make-mode-kit recipe; the payload staging (payload-in-libs +
    # DEVCOMPAT rewrite + static-web-asset/hybrid staging) stays at its defaults.
    if [ "$RUNTIME_MODE" = aot ]; then
        set -- "$@" -p:PublishAot=true -p:PublishAotUsingRuntimePack=true -p:NativeLib=Shared \
            -p:CopyOutputSymbolsToPublishDirectory=false -p:CompressSymbols=false
        [ "$INVARIANT_GLOBALIZATION" = 0 ] || set -- "$@" -p:InvariantGlobalization=true
        set -- "$@" -p:OpenHarmonyRuntimeMode=aot
    else
        set -- "$@" -p:OpenHarmonyRuntimeMode=jit
    fi
    # WEB-AUTH (WEBAUTH-DECOUPLE, 2026-10-11): the myapp://callback route is unconditional in
    # hello-maui-app.csproj, so every kit hap routes the redirect (check_webauth below gates
    # it). This opt-in only compiles the app://webauth/* device probe triggers/UI for a round
    # that drives the flow from activations; the round docs' explicit `aa start -U
    # myapp://callback?...` step needs no flag any more.
    if [ "${DEVICE_TEST_KIT_WEBAUTH_PROBE:-0}" = 1 ]; then
        set -- "$@" -p:WebAuthProbe=true
    fi
    if [ "$DRY" = 1 ]; then
        print_cmd "$DOTNET" publish "$@"
        return 0
    fi
    _log="$LOG_DIR/publish-$_tfm${_perms:+_permissions}.log"
    if ! "$DOTNET" publish "$@" > "$_log" 2>&1; then
        warn "publish failed: $_tfm (log: $_log)"
        tail -20 "$_log" >&2
        exit 1
    fi
}

# The MS-MODE marker must be in the hap and the AOT shape must carry the NativeAOT application
# library (same contract scripts/make-mode-kit.sh asserts for a single mode kit).
check_mode_hap() { # <hap> <label>
    python3 - "$1" "$RUNTIME_MODE" <<'PY' || { warn "runtime-mode check failed: $1"; exit 1; }
import json, sys, zipfile
hap, mode = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(hap) as z:
    marker = z.read('libs/arm64-v8a/runtime-mode.txt').decode('utf-8', 'replace').strip()
    if marker != mode:
        print("runtime-mode.txt=%r, expected %r" % (marker, mode), file=sys.stderr)
        sys.exit(1)
    if mode == 'aot':
        app = json.loads(z.read('resources/rawfile/app.json'))
        asm = str(app.get('assembly', ''))
        stem = asm[:-4] if asm.endswith('.dll') else asm
        entry = 'libs/arm64-v8a/lib%s.so' % stem
        size = z.getinfo(entry).file_size
        if size <= 0:
            print("empty AOT application library: %s" % entry, file=sys.stderr)
            sys.exit(1)
        print("mode: %s (%s %d B)" % (mode, entry, size))
    else:
        print("mode: %s" % mode)
PY
}

# make sure the generated module.json really carries the requested permissions
check_permissions() {
    python3 - "$1" "$PERMS" <<'PY' || { warn "permission check failed: $1"; exit 1; }
import json, sys, zipfile
hap, want = sys.argv[1], sys.argv[2].split(';')
with zipfile.ZipFile(hap) as z:
    got = [p.get('name') for p in json.loads(z.read('module.json'))['module'].get('requestPermissions', [])]
missing = [p for p in want if p not in got]
if missing:
    print('missing permissions: ' + ', '.join(missing), file=sys.stderr)
    sys.exit(1)
PY
}

# LAUNCHER-IDENTITY / A (2026-10-12): the pack's default feature set is 'network', so every kit
# hap must declare ohos.permission.INTERNET with reason/usedScene; a kit built without it fails
# on the first real socket call (WebAuth/HTTP) with EPERM. The Blazor host hap is packed by
# hvigor (pack-host.sh), not by the pack targets, and is excluded here.
check_internet() { # <hap> <label>
    python3 - "$1" <<'PY' || { warn "internet permission check failed: $1"; exit 1; }
import json, sys, zipfile
hap = sys.argv[1]
with zipfile.ZipFile(hap) as z:
    perms = {p.get('name'): p for p in json.loads(z.read('module.json'))['module'].get('requestPermissions', [])}
entry = perms.get('ohos.permission.INTERNET')
if entry is None:
    print('module.json declares no ohos.permission.INTERNET', file=sys.stderr)
    sys.exit(1)
if entry.get('reason') != '$string:permission_reason_internet' or not entry.get('usedScene'):
    print('INTERNET declaration lacks reason/usedScene: %r' % (entry,), file=sys.stderr)
    sys.exit(1)
PY
}

# WEB-AUTH (WEBAUTH-DECOUPLE, 2026-10-11): the default haps must carry the myapp://callback
# route even without DEVICE_TEST_KIT_WEBAUTH_PROBE - the route ships from the sample csproj, so
# a kit that lost it fails assembly here instead of silently shipping a hap where the round
# docs' `aa start -U myapp://callback?...` step cannot complete (the kit #54 rev2 miss).
check_webauth() { # <hap> <label>
    python3 - "$1" <<'PY' || { warn "webauth route check failed: $1"; exit 1; }
import json, sys, zipfile
hap = sys.argv[1]
with zipfile.ZipFile(hap) as z:
    skills = json.loads(z.read('module.json'))['module']['abilities'][0].get('skills', [])
routes = [(u.get('scheme'), u.get('host')) for s in skills for u in s.get('uris', [])]
if ('myapp', 'callback') not in routes:
    print('module.json carries no myapp://callback skill: %r' % (routes,), file=sys.stderr)
    sys.exit(1)
PY
}

copy_hap() {
    need_file "$1"
    cp -f "$1" "$STAGE/$2"
    log "hap     $2  $(sha256sum "$1" | cut -d' ' -f1)"
}

copy_doc() {
    need_file "$1"
    cp -f "$1" "$STAGE/$2"
    log "doc     $2  <- $1"
}

copy_tool() {
    need_file "$1"
    cp -f "$1" "$STAGE/$2"
    log "script  $2  <- $1"
}

if [ "$DRY" = 1 ]; then
    log "dry run: runtime-mode=$RUNTIME_MODE kit-dir=$KIT_DIR out=$OUT"
    publish_variant net11.0-openharmony26.0 ""
    publish_variant net11.0-openharmony26.0 "$PERMS"
    publish_variant net11.0-openharmony20.0 ""
    publish_variant net11.0-openharmony20.0 "$PERMS"
    log "dry run: nothing published, nothing assembled (drop --dry-run for the real kit)"
    exit 0
fi

BIN26="$PROJ/bin/Release/net11.0-openharmony26.0/openharmony-arm64"
BIN20="$PROJ/bin/Release/net11.0-openharmony20.0/openharmony-arm64"
log "runtime-mode: $RUNTIME_MODE (kit-root runtime-mode.txt; haps carry libs/<abi>/runtime-mode.txt)"

# 26.0 default: also supplies the unsigned 26.0 default hap.
publish_variant net11.0-openharmony26.0 ""
copy_hap "$BIN26/hello-maui-app.hap" "hello-maui-app.hap"
check_mode_hap "$BIN26/hello-maui-app.hap"
check_webauth "$BIN26/hello-maui-app.hap"
check_internet "$BIN26/hello-maui-app.hap"
copy_hap "$BIN26/hello-maui-app-unsigned.hap" "hello-maui-app-unsigned.hap"
check_mode_hap "$BIN26/hello-maui-app-unsigned.hap"
check_webauth "$BIN26/hello-maui-app-unsigned.hap"
check_internet "$BIN26/hello-maui-app-unsigned.hap"

publish_variant net11.0-openharmony26.0 "$PERMS"
check_permissions "$BIN26/hello-maui-app.hap"
check_internet "$BIN26/hello-maui-app.hap"
copy_hap "$BIN26/hello-maui-app.hap" "hello-maui-app-permissions.hap"
check_mode_hap "$BIN26/hello-maui-app.hap"

publish_variant net11.0-openharmony20.0 ""
copy_hap "$BIN20/hello-maui-app.hap" "hello-maui-app-api20.hap"
check_mode_hap "$BIN20/hello-maui-app.hap"
check_internet "$BIN20/hello-maui-app.hap"

publish_variant net11.0-openharmony20.0 "$PERMS"
check_permissions "$BIN20/hello-maui-app.hap"
check_internet "$BIN20/hello-maui-app.hap"
copy_hap "$BIN20/hello-maui-app.hap" "hello-maui-app-api20-permissions.hap"
check_mode_hap "$BIN20/hello-maui-app.hap"

# Optional Blazor WASM ArkWeb host (--with-blazor): the smoke publish doubles as the offline
# recipe gate (--require: a restore-level SKIP becomes a failure) and its wwwroot is what the
# ArkTS host embeds. The UNSIGNED hap is what ships: our debug profile is bound to the example
# UDID, so a tester re-signs it exactly like hello-maui-app-unsigned.hap. Only the packed hap
# enters the kit stage; the site/hvigor scratch stays next to the stage (outside the kit root,
# so it can never leak into SHA256SUMS/tree digest).
if [ "$WITH_BLAZOR" = 1 ]; then
    BLAZOR_WORK="$STAGE.blazor"
    rm -rf "$BLAZOR_WORK"
    mkdir -p "$BLAZOR_WORK"
    log "== Blazor WASM publish + recipe gate (run-smoke.sh --require --slim) =="
    _blazor_rc=0
    DOTNET="$DOTNET" sh "$BLAZOR_SMOKE" --require --slim --out "$BLAZOR_WORK/site" \
        > "$BLAZOR_WORK/run-smoke.log" 2>&1 || _blazor_rc=$?
    if [ "$_blazor_rc" -ne 0 ]; then
        warn "Blazor publish/gate failed (rc=$_blazor_rc, log: $BLAZOR_WORK/run-smoke.log)"
        tail -20 "$BLAZOR_WORK/run-smoke.log" >&2
        exit 1
    fi
    tail -3 "$BLAZOR_WORK/run-smoke.log" | sed 's/^/   /'

    log "== packing the Blazor site into the ArkTS ArkWeb host (pack-host.sh --slim --unsigned-only) =="
    set -- "$BLAZOR_WORK/site/publish/wwwroot" --slim --unsigned-only \
        --out "$BLAZOR_WORK/hello-blazorwasm-host-unsigned.hap" \
        --work "$BLAZOR_WORK/host-work"
    [ -z "$BLAZOR_BUNDLE" ] || set -- "$@" --bundle "$BLAZOR_BUNDLE"
    _blazor_rc=0
    HVIGOR_JS="$BLAZOR_HVIGOR" sh "$BLAZOR_PACK" "$@" > "$BLAZOR_WORK/pack-host.log" 2>&1 || _blazor_rc=$?
    if [ "$_blazor_rc" -ne 0 ]; then
        warn "Blazor host pack failed (rc=$_blazor_rc, log: $BLAZOR_WORK/pack-host.log)"
        tail -25 "$BLAZOR_WORK/pack-host.log" >&2
        exit 1
    fi
    tail -5 "$BLAZOR_WORK/pack-host.log" | sed 's/^/   /'
    copy_hap "$BLAZOR_WORK/hello-blazorwasm-host-unsigned.hap" "hello-blazorwasm-host-unsigned.hap"

    # no-CSP A/B twin (FIX-BLZ-PATH): the same site packed from a staged host page without
    # the Content-Security-Policy header. Ships under an explicit nocsp name so a device A/B
    # is unambiguous; unsigned like the default and re-signed the same way.
    log "== packing the no-CSP A/B twin (pack-host.sh --no-csp --slim --unsigned-only) =="
    set -- "$BLAZOR_WORK/site/publish/wwwroot" --slim --unsigned-only --no-csp \
        --out "$BLAZOR_WORK/hello-blazorwasm-host-nocsp-unsigned.hap" \
        --work "$BLAZOR_WORK/host-work-nocsp"
    [ -z "$BLAZOR_BUNDLE" ] || set -- "$@" --bundle "$BLAZOR_BUNDLE"
    _blazor_rc=0
    HVIGOR_JS="$BLAZOR_HVIGOR" sh "$BLAZOR_PACK" "$@" > "$BLAZOR_WORK/pack-host-nocsp.log" 2>&1 || _blazor_rc=$?
    if [ "$_blazor_rc" -ne 0 ]; then
        warn "Blazor no-CSP twin pack failed (rc=$_blazor_rc, log: $BLAZOR_WORK/pack-host-nocsp.log)"
        tail -25 "$BLAZOR_WORK/pack-host-nocsp.log" >&2
        exit 1
    fi
    tail -5 "$BLAZOR_WORK/pack-host-nocsp.log" | sed 's/^/   /'
    copy_hap "$BLAZOR_WORK/hello-blazorwasm-host-nocsp-unsigned.hap" "hello-blazorwasm-host-nocsp-unsigned.hap"
    log "   Blazor scratch (logs/site/hvigor): $BLAZOR_WORK"
fi

# Optional: pre-sign every assembled hap (including the unsigned variant) for one tester
# device, so the kit is installable on their UDID without them self-signing. The external
# profile must list that UDID (sign-for-device.sh fails closed otherwise) and the app cert
# chain must sit next to the p7b or come from OHOS_EXT_CERT; the password comes from the
# terminal, a piped stdin (two lines) or OHOS_KEY_PWD_FILE. With --with-blazor the Blazor hap
# is in the stage too and is pre-signed the same way.
if [ "$SIGN_EXTERNAL" = 1 ]; then
    log "== external pre-signing for UDID $(printf '%s' "$EXT_UDID" | cut -c1-8)... =="
    set -- --external --pwd-input-mode \
        --profile "$EXT_PROFILE" --key "$EXT_KEY" --key-alias "$EXT_ALIAS" \
        --expect-udid "$EXT_UDID" --out-dir "$STAGE"
    [ -z "${OHOS_EXT_CERT:-}" ] || set -- "$@" --cert "$OHOS_EXT_CERT"
    [ -z "${OHOS_KEY_PWD_FILE:-}" ] || set -- "$@" --key-pwd-file "$OHOS_KEY_PWD_FILE"
    for _h in "$STAGE"/*.hap; do
        [ -f "$_h" ] || continue
        set -- "$@" --unsigned "$_h"
    done
    sh "$W/scripts/sign-for-device.sh" "$@"

    _profile_sha="$(sha256sum "$EXT_PROFILE" | cut -d' ' -f1)"
    {
        printf '目标设备 UDID: %s\n' "$EXT_UDID"
        printf '签名方式: 外部材料代签 (hap-sign-tool localSign, alias %s)\n' "$EXT_ALIAS"
        printf 'profile: %s\n' "$(basename "$EXT_PROFILE")"
        printf 'profile sha256: %s\n' "$_profile_sha"
        printf '签名时间: %s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')"
        printf '范围: 本包内全部 *.hap（含原 unsigned 变体）均已按上述 UDID 预签名\n'
        printf '说明: 直接按 快速开始.md 安装即可；本文件不含任何密钥、证书或密码\n'
    } > "$STAGE/目标设备.txt"
    log "目标设备.txt: UDID $(printf '%s' "$EXT_UDID" | cut -c1-8)..., profile sha256 $(printf '%s' "$_profile_sha" | cut -c1-16)..."
fi

log "== copying docs =="
copy_doc "$RUNTIME_PLANS/2026-09-19-ohos-hap-acceptance-for-testers.md" "验收说明.md"
copy_doc "$RUNTIME_PLANS/2026-09-20-ohos-tester-quickstart.md" "快速开始.md"
copy_doc "$RUNTIME_PLANS/2026-09-21-openharmony-device-run-playbook.md" "真机操作手册.md"
copy_doc "$RUNTIME_PLANS/README.md" "文档索引.md"
copy_doc "$RUNTIME_PLANS/2026-09-19-ohos-signing-and-udid-guide.md" "签名与UDID指南.md"
copy_doc "$SELF_SIGN_SRC" "自签说明.md"
copy_doc "$RUNTIME_PLANS/2026-09-21-ohos-final-status.md" "最终状态.md"
copy_doc "$KIT_README_SRC" "README-交付说明.md"

# Kit-root signing-status page. Written here (not copied from a repo doc) so it always matches
# the kit's actual hap names and stays covered by SHA256SUMS.
log "note    签名说明.txt (self-signed status; generated by the kit builder)"
cat > "$STAGE/签名说明.txt" <<'SIGNNOTE'
OpenHarmony MAUI 设备测试包 — 签名说明（务必先读）
=================================================

一、包内 4 个默认 hap 是【自签名】包
     hello-maui-app.hap
     hello-maui-app-permissions.hap
     hello-maui-app-api20.hap
     hello-maui-app-api20-permissions.hap
   它们用我方调试证书 / 调试 profile 签名（profile 只绑定示例设备 UDID），只证明包内自洽；
   真机安装会被系统拒绝，常见错误码：
     9568257 fail to verify pkcs7 file         —— 设备不信任该签名（含签名块缺失/无效的情况）
     9568344 install parse profile prop check  —— profile 未绑定你的设备 UDID
   这是【预期】结果，不是偶发故障：重试、换安装方式都不会成功。

二、唯一可安装的路径：重签未签名变体
     hello-maui-app-unsigned.hap（与默认包同一负载）
   → 用你自己的华为账号自动签名（完整步骤见 自签说明.md）；签名后的 hap 绑定你的证书与 UDID，
     才能在你的设备上安装。一行示例（路径/密码换成你的）：
       hap-sign-tool sign-app -keyAlias debugKey -signAlg SHA256withECDSA -mode localSign -signCode 1 \
         -appCertFile <你的>.cer -profileFile <你的>.p7b \
         -inFile hello-maui-app-unsigned.hap -outFile hello-maui-app-yourself.hap \
         -keystoreFile <你的>.p12 -keyPwd "<key密码>" -keystorePwd "<store密码>"
   也可以回传 UDID（hdc shell bm get -u）由我们重签，或改用发布方的预签包（含 目标设备.txt）。

三、重签安装成功后若“启动即退”（历史缺陷，已修复）
   早期 kit（PA1 重建壳之前）在重签安装后曾出现 约 1 秒退出、exit 254，hilog 报
     ReferenceError: Cannot find module 'ets/entryability/EntryAbility' , which is application Entry Point
   这是当时 ArkTS 壳 abc 的入口 record 缺陷（与宿主/缺库无关）。PA1 重建壳
   （useNormalizedOHMUrl=false）已修复，自 kit #10 起随包交付并已获真机确认；
   当前 kit 不再包含该缺陷，无需再按此条判读启动失败。
   详见交付方文档 docs/plans/2026-09-22-ohos-startup-crash-rootcause.md。
   若当前 kit 重签安装后仍报同一错误，请附本包 SHA256SUMS 与该错误的 hilog 回传，
   无需先跑 P1–P4 探针。

四、校验
   包内 SHA256SUMS 覆盖本文件；整包 sha256 与解压内容树摘要见 release 说明「## Integrity」小节
   （或 .tar.gz.sha256 sidecar）。哈希以发布说明为准，重签/重新打包后必然变化。
SIGNNOTE

# AOT-DEFAULT: the kit-root runtime-mode.txt is the whole-kit annotation (the per-hap marker
# stays libs/<abi>/runtime-mode.txt inside every hap). Covered by SHA256SUMS; verify-kit.sh
# cross-checks the kit value against every MAUI hap marker when the file is present.
printf '%s\n' "$RUNTIME_MODE" > "$STAGE/runtime-mode.txt"
{
    printf '\n五、运行时形态（%s 分发形态）\n' "$RUNTIME_MODE"
    printf '   本包 kit 根 runtime-mode.txt = %s；每个 hap 的 libs/arm64-v8a/runtime-mode.txt 同值。\n' "$RUNTIME_MODE"
    if [ "$RUNTIME_MODE" = aot ]; then
        printf '   AOT 为分发默认（NativeAOT：无动态码/JITFORT 依赖，坚盾模式与无 ACL 设备可用）；\n'
        printf '   启动日志应为 aot=1 且无 libcoreclr/libclrjit 加载。JIT 升级形态需 AGC ACL\n'
        printf '   （ohos.permission.kernel.ALLOW_WRITABLE_CODE_MEMORY）或厂商豁免，仅 debug/内测域免 ACL。\n'
    else
        printf '   JIT 形态：release/生产域需 AGC ACL（ALLOW_WRITABLE_CODE_MEMORY）或厂商豁免；\n'
        printf '   AOT 为分发默认，JIT 仅作性能/调试变体。\n'
    fi
    printf '   解释器（interp）不随主包分发，以独立 ohos-interpreter-pack 资产提供。\n'
} >> "$STAGE/签名说明.txt"
log "note    runtime-mode.txt ($RUNTIME_MODE)"

if [ "$SIGN_EXTERNAL" = 1 ]; then
    cat >> "$STAGE/签名说明.txt" <<'SIGNNOTE_EXT'

六、本包为预签包（--sign-external）
   全部 hap（含原 unsigned 变体）已按 目标设备.txt 中的 UDID 预签，可直接安装；
   其他设备仍会被拒（9568344）。本文件与 目标设备.txt 均不含密钥、证书或密码。
SIGNNOTE_EXT
fi

log "== copying the tester self-check =="
copy_tool "$VERIFY_KIT_SRC" "verify-kit.sh"

log "== generating SHA256SUMS =="
rm -rf "$LOG_DIR"
(
    cd "$STAGE"
    LC_ALL=C
    export LC_ALL
    sha256sum *.hap *.md verify-kit.sh 签名说明.txt runtime-mode.txt > SHA256SUMS
    if [ -f 目标设备.txt ]; then
        sha256sum 目标设备.txt >> SHA256SUMS
    fi
)
( cd "$STAGE" && sha256sum -c SHA256SUMS >/dev/null ) || { warn "SHA256SUMS self-check failed"; exit 1; }
log "SHA256SUMS: $(wc -l < "$STAGE/SHA256SUMS" | tr -d ' ') entries, sha256sum -c OK"

# swap the freshly assembled kit in (old kit removed only now)
rm -rf "$KIT_DIR"
mv "$STAGE" "$KIT_DIR"
trap - 0 1 2 15
log "kit directory: $KIT_DIR"

# Tree digest of the assembled contents, computed by the shipped verifier itself (so the
# value a tester compares is produced by the same code). --tree-digest also runs the
# in-place SHA256SUMS check; only the "tree sha256=" line is captured, and a failing
# self-check stops the build before anything is packed or published.
TREE_SHA=""
VERIFY_RC=0
VERIFY_OUT="$(sh "$VERIFY_KIT_SRC" --tree-digest "$KIT_DIR" 2>/dev/null)" || VERIFY_RC=$?
if [ "$VERIFY_RC" -eq 0 ]; then
    TREE_SHA="$(printf '%s\n' "$VERIFY_OUT" | sed -n 's/^.*tree sha256=//p' | head -n1)"
fi
[ -n "$TREE_SHA" ] || { warn "could not compute the kit tree digest (verify-kit.sh rc=$VERIFY_RC)"; exit 1; }
log "tree:   sha256=$TREE_SHA"

KIT_SHA=""
if [ "$SKIP_TAR" = 0 ]; then
    log "== packing the tarball =="
    rm -f "$OUT"
    tar -czf "$OUT" -C "$KIT_DIR" .
    log "tar:    $OUT"
    log "size:   $(wc -c < "$OUT" | tr -d ' ') bytes"
    # Computed once: the publish block below and the release notes reuse this value instead
    # of reading the freshly written ~90-120 MB tarball again in the same run.
    KIT_SHA="$(sha256sum "$OUT" | cut -d' ' -f1)"
    log "sha256: $KIT_SHA"
else
    log "tar skipped (--skip-tar)"
fi

if [ "$PUBLISH" = 1 ]; then
    log "== publishing the kit (scripts/publish-workload-release.sh) =="
    [ -n "$KIT_SHA" ] || KIT_SHA="$(sha256sum "$OUT" | cut -d' ' -f1)"
    BUNDLE_VER="$(python3 -c "import json;print(json.load(open('$W/manifests/${SDK_BAND:-11.0.100}/microsoft.net.sdk.openharmony/WorkloadManifest.json'))['version'])")"
    BUNDLE="$W/dist/openharmony-workload-$BUNDLE_VER.tar.gz"
    [ -f "$BUNDLE" ] || sh "$W/scripts/pack-workload-bundle.sh" >/dev/null
    BUNDLE_SHA="$(sha256sum "$BUNDLE" | cut -d' ' -f1)"
    log "kit    sha256=$KIT_SHA"
    log "bundle sha256=$BUNDLE_SHA"
    # The rebuild intentionally replaces the kit/bundle assets on the rolling releases;
    # the digests above are handed to the publisher as the expected ones, and the tree
    # digest lands in the kit release notes.
    DEVICE_TEST_KIT="$OUT" DEVICE_TEST_KIT_SHA256="$KIT_SHA" BUNDLE_SHA256="$BUNDLE_SHA" \
    DEVICE_TEST_KIT_TREE_DIGEST="$TREE_SHA" \
        sh "$W/scripts/publish-workload-release.sh" \
            --kit-sha256 "$KIT_SHA" --bundle-sha256 "$BUNDLE_SHA" \
            --kit-tree-digest "$TREE_SHA" --allow-clobber-mismatch
fi

log "== done =="
log "hint:   tester self-check inside the kit: (cd $KIT_DIR && sh verify-kit.sh)"
