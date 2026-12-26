#!/bin/sh
# selftest-x64-probes.sh - offline contract checks for test/x64-probes.
#
# Verifies the durable x64 feasibility probe sources and build script stay
# aligned with the active Sdk pack 1.0.10 shell, the offline ASP.NET Core
# Internal.Assets feed flow, and the expanded web/MAUI coverage probes.
set -u
W="$(cd "$(dirname "$0")/.." && pwd)"
CHECKS=0
FAILED=0
pass_() { CHECKS=$((CHECKS + 1)); printf '  [PASS] %s\n' "$*"; }
fail_() { CHECKS=$((CHECKS + 1)); FAILED=$((FAILED + 1)); printf '  [FAIL] %s\n' "$*" >&2; }

P="$W/test/x64-probes"
for rel in \
    README.md \
    build-probes.sh \
    web-full/x64hap-webfull.csproj \
    web-full/Program.cs \
    web-full/Controllers/PingController.cs \
    web-full/Controllers/HomeController.cs \
    web-full/Hubs/EchoHub.cs \
    web-full/Views/Home/Index.cshtml \
    web-full/Components/StaticGreeting.razor \
    web-full/Pages/Probe.cshtml \
    tls-diag/x64hap-tlsdiag.csproj \
    tls-diag/Program.cs \
    maui-graphics/x64hap-maui.csproj \
    maui-graphics/Program.cs \
    maui-graphics/App.cs \
    maui-graphics/PixelProbe.cs \
    maui-graphics/resources/rawfile/app.json; do
    if [ -f "$P/$rel" ]; then pass_ "x64 probe file present: $rel"; else fail_ "missing x64 probe file: $rel"; fi
done
for cert in custom-leaf.pem custom-leaf.key custom-root.pem system-leaf.pem system-root.pem self-signed.pem custom-expired.pem custom-wrong-host.pem revoc-root.pem revoc-good-leaf.pem revoc-good-leaf.key revoc-revoked-leaf.pem revoc-revoked-leaf.key revoc-good.crl revoc-revoked.crl; do
    if [ -f "$P/tls-diag/certs/$cert" ]; then pass_ "tls-diag fixture present: $cert"; else fail_ "missing tls-diag fixture: $cert"; fi
done

check_contains() { # file text description
    if grep -Fq "$2" "$1"; then pass_ "$3"; else fail_ "$3"; fi
}
check_not_contains() {
    if grep -Fq "$2" "$1"; then fail_ "$3"; else pass_ "$3"; fi
}

for proj in "$P/web-full/x64hap-webfull.csproj" "$P/tls-diag/x64hap-tlsdiag.csproj" "$P/maui-graphics/x64hap-maui.csproj"; do
    check_contains "$proj" "<TargetFramework>net12.0-openharmony23.0</TargetFramework>" "$(basename "$proj"): net12.0-openharmony23.0 TFM"
    check_contains "$proj" "<RuntimeIdentifier>openharmony-x64</RuntimeIdentifier>" "$(basename "$proj"): openharmony-x64 RID"
    check_contains "$proj" "<OpenHarmonyAbi>x86_64</OpenHarmonyAbi>" "$(basename "$proj"): x86_64 ABI"
    check_contains "$proj" "<OpenHarmonyHapPackage>true</OpenHarmonyHapPackage>" "$(basename "$proj"): HAP packaging"
done
check_not_contains "$P/web-full/x64hap-webfull.csproj" "RequiresAspNetWebAssets>false" "web-full exercises default ASP.NET static web assets"
check_contains "$P/web-full/Program.cs" "MapStaticAssets" "web-full maps static web assets"
check_contains "$P/web-full/Program.cs" "ContentRootPath = AppContext.BaseDirectory" "web-full sets content root to the payload directory"
check_contains "$P/web-full/Program.cs" "WebRootPath = \"wwwroot\"" "web-full sets web root to the published wwwroot"
check_contains "$P/web-full/Program.cs" "detail.StartsWith(\"ok(\"" "web-full Check treats non-ok details as failures"
check_contains "$P/web-full/Program.cs" "MapRazorPages" "web-full maps Razor Pages"
check_contains "$P/web-full/Program.cs" "dp-persist" "web-full tests DataProtection restart persistence"
check_contains "$P/web-full/Program.cs" "signalr-negotiate" "web-full probes SignalR hub"
check_contains "$P/web-full/Program.cs" "https-h2" "web-full probes HTTPS HTTP/2"
check_contains "$P/web-full/Program.cs" "http-proxy" "web-full probes local HTTP proxy"
check_contains "$P/web-full/Program.cs" "SocketsHttpHandler" "web-full proxy check uses SocketsHttpHandler"
check_contains "$P/web-full/Program.cs" "https-proxy" "web-full probes local HTTPS CONNECT proxy"
check_contains "$P/web-full/Program.cs" "CONNECT" "web-full HTTPS proxy uses CONNECT tunneling"
check_contains "$P/web-full/Program.cs" "https-h3" "web-full probes HTTP/3 when QUIC is available"
check_contains "$P/web-full/Program.cs" "skipped:quic-unsupported" "web-full reports HTTP/3 skip when libmsquic is absent"
check_contains "$P/web-full/Program.cs" "quic-loopback" "web-full probes direct QUIC loopback echo"
check_contains "$P/web-full/Program.cs" "quic-kestrel" "web-full probes direct QUIC handshake to the Kestrel h3 listener"
check_contains "$P/web-full/Program.cs" "IsOSPlatform(\"openharmony\")" "web-full diagnostics report OpenHarmony platform detection"
check_contains "$P/web-full/Program.cs" "h2c" "web-full probes cleartext HTTP/2"
check_contains "$P/web-full/Pages/Probe.cshtml" "@page" "web-full includes a Razor Page"
check_contains "$P/tls-diag/Program.cs" "SslStream" "tls-diag uses SslStream"
check_contains "$P/tls-diag/Program.cs" "TRUSTPROBE tls" "tls-diag reports TLS handshakes"
check_contains "$P/tls-diag/Program.cs" "REVOCATION" "tls-diag reports offline CRL revocation probe"
check_contains "$P/tls-diag/Program.cs" "X509RevocationMode.Online" "tls-diag uses online revocation with local CRL server"
check_contains "$P/tls-diag/Program.cs" "revocation-revoked.crl" "tls-diag uses distinct CRL distribution URLs per leaf"
check_contains "$P/tls-diag/Program.cs" "Assembly.GetExecutingAssembly().Location" "tls-diag locates createdump via assembly location"
check_contains "$P/tls-diag/Program.cs" "PROCDIAG" "tls-diag records procfs diagnostics"
check_contains "$P/tls-diag/Program.cs" "PROCBLOCK" "tls-diag records dumpable/prctl procfs diagnostics"
check_contains "$P/tls-diag/Program.cs" "Prctl" "tls-diag probes PR_SET_DUMPABLE after the fail-fast createdump attempt"
check_contains "$P/maui-graphics/App.cs" "GraphicsView" "maui-graphics uses GraphicsView"
check_contains "$P/maui-graphics/App.cs" "TapGestureRecognizer" "maui-graphics has tap input probe"
check_contains "$P/maui-graphics/App.cs" "SwipeGestureRecognizer" "maui-graphics has swipe input probe"
check_contains "$P/maui-graphics/App.cs" "button-clicked" "maui-graphics reports button click"
check_contains "$P/maui-graphics/App.cs" "entry-text" "maui-graphics reports Entry text input"
check_contains "$P/maui-graphics/App.cs" "OpenHarmonyAccessibility.Nodes" "maui-graphics reads accessibility shadow nodes"
check_contains "$P/maui-graphics/App.cs" "OpenWindow" "maui-graphics opens a secondary window"
check_contains "$P/maui-graphics/App.cs" "PixelProbe.Run" "maui-graphics runs app-side pixel readback"
check_contains "$P/maui-graphics/Program.cs" "UseOpenHarmony" "maui-graphics uses UseOpenHarmony"
check_contains "$P/maui-graphics/Program.cs" "OpenHarmonyMauiAppHost" "maui-graphics uses OpenHarmonyMauiAppHost"
check_contains "$P/maui-graphics/Program.cs" "OpenHarmonySubWindow.Changed" "maui-graphics reports subwindow events"
check_contains "$P/maui-graphics/Program.cs" "touch-up" "maui-graphics reports touch coordinates for calibration"
check_contains "$P/maui-graphics/App.cs" "display=" "maui-graphics reports display info"
check_contains "$P/maui-graphics/PixelProbe.cs" "OH_Drawing_BitmapGetPixels" "pixel probe reads Drawing bitmap pixels"
check_contains "$P/maui-graphics/resources/rawfile/app.json" '"assembly":"x64hap-maui.dll"' "maui-graphics app.json names x64hap-maui.dll"
check_contains "$P/Directory.Build.targets" "OpenHarmonyNetCoreRuntimePackVersion" "probe Directory.Build.targets aligns runtime pack version for Linux SDK builds"

check_contains "$P/build-probes.sh" "packs/Microsoft.OpenHarmony.Sdk/\$SDK_PACK_VERSION/templates/ets/modules.ui.abc" "build-probes verifies the active UI shell abc"
check_contains "$P/build-probes.sh" "Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg" "build-probes requires the offline Internal.Assets package"
check_contains "$P/build-probes.sh" "libs/x86_64/.dotnet-payload.json" "build-probes verifies x86_64 payload-in-libs marker"
check_contains "$P/build-probes.sh" "X64_MAUI_LIBS" "build-probes supports optional MAUI probe input"
check_contains "$P/build-probes.sh" "X64_MSQUIC_LIB" "build-probes supports optional x64 libmsquic input"
check_contains "$P/build-probes.sh" "libs/x86_64/libmsquic.so" "build-probes verifies bundled x64 libmsquic"
check_contains "$P/build-probes.sh" "X64_ARKTS_SHELL_ABC" "build-probes supports optional UI shell abc override"
check_contains "$P/build-probes.sh" "OpenHarmonyArktsModulesAbc" "build-probes passes explicit shell abc override to packaging"
check_contains "$P/web-full/x64hap-webfull.csproj" "X64MsquicLib" "web-full stages optional libmsquic.so into publish"
check_contains "$P/build-probes.sh" "OpenHarmonyCaBundle" "build-probes wires tls-diag custom CA fixture"
check_contains "$P/build-probes.sh" "OpenHarmonyTzDataDir" "build-probes supports tzdata probe option"
check_contains "$W/.github/workflows/ohos-dockerharmony-matrix.yml" "x64 probe HAP build gate" "matrix workflow defines the x64 probe HAP build gate"
check_contains "$W/.github/workflows/ohos-dockerharmony-matrix.yml" "OpenHarmony 7.0 public SDK x64 packaging toolchain" "x64 probe build gate installs the native x64 packaging toolchain"
check_contains "$W/.github/workflows/ohos-dockerharmony-matrix.yml" "sh test/x64-probes/build-probes.sh" "x64 probe build gate runs build-probes.sh"
check_contains "$W/.github/workflows/ohos-dockerharmony-matrix.yml" "ohos-x64-probe-haps" "x64 probe build gate uploads unsigned HAPs"
check_contains "$W/.github/workflows/ohos-workload-selftest.yml" "selftest-x64-probes.sh" "selftest workflow runs x64 probe contract"

printf '\nselftest-x64-probes: checks: %d, failed: %d\n' "$CHECKS" "$FAILED"
[ "$FAILED" -eq 0 ]
