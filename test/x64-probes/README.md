# x64 feasibility probes

Durable sources for the bounded OpenHarmony x64 / KaihongOS 6.1 x86
feasibility probes recorded in
`runtime-ohos/docs/plans/2026-12-26-ohos-x64-qemu-tcg-kaihongos-stage2.md`.
These are feasibility probes, not shipped product tests; the arm64 API
20/23/26 line remains the primary release gate.

## Probes

- `web-full/` (`x64hap-webfull`): self-contained local-loopback ASP.NET Core
  suite. It binds Kestrel on loopback HTTP/1.1, h2c HTTP/2 and HTTPS
  HTTP/1.1+HTTP/2 (generated self-signed cert), then self-tests MVC API/views,
  Razor Pages, Razor view, Blazor negotiate + `HtmlRenderer`, SignalR negotiate +
  JSON hub invoke over WebSocket, raw WebSocket echo, cookie auth,
  DataProtection protect/unprotect plus restart persistence, Blazor static web
  assets (`_framework/blazor.web.js` via `MapStaticAssets`), SHA1, an explicit
  local loopback HTTP proxy (`SocketsHttpHandler` + `WebProxy`, checking the
  absolute-form request and forwarding through a one-shot loopback proxy), and
  diagnostics. It writes `X64_HAP_WEB_FULL_RESULT ...` to the app temp dir.
  Run it twice without reinstall (force-stop between runs, removing all result
  files in both temp and files dirs) to see `dp-persist=ok(new)` then
  `dp-persist=ok(reused)`. It sets `ContentRootPath=AppContext.BaseDirectory` and
  `WebRootPath=wwwroot` because the HAP host cwd is not the payload directory, and
  uses explicit `HOME/files/dp-keys` because `LocalApplicationData` is empty.
  Requires `Microsoft.AspNetCore.App.Internal.Assets 12.0.0-dev` in the local
  feed; stage it with `scripts/fetch-aspnetcore-internal-assets.sh` (included
  in 12.0 x64 workload bundle feeds by `pack-workload-bundle.sh`).
- `tls-diag/` (`x64hap-tlsdiag`): local `SslStream` TLS 1.3 handshake probes
  (custom/system positive; self/expired/wrong-host negative), chain checks,
  offline CRL revocation checks, TZDIR lookup, `createdump -d -n -f` invocation
  and `/proc` diagnostics. The revocation fixture serves good and revoked CRLs
  from a loopback HTTP server (port 58080) with distinct CDP URLs per leaf
  (`/revocation-good.crl` and `/revocation-revoked.crl`) so no process-wide CRL
  cache masks the revoked case; it exercises `X509ChainPolicy` with
  `CustomRootTrust` and `X509RevocationMode.Online` for both chain building and
  `SslStream`. It writes `X64_HAP_TLS_DIAG_RESULT ...`; `X64_TZDATA_DIR`
  optionally bundles the tzdata zoneinfo tree.
- `maui-graphics/` (`x64hap-maui`): minimal MAUI `ContentPage` with a custom
  `GraphicsView`/`IDrawable`, `BoxView`, `Entry`, `Button`, root
  `TapGestureRecognizer` and left `SwipeGestureRecognizer`, window
  lifecycle/accessibility/draw telemetry via `OpenHarmonyMauiAppHost`, and
  `OpenHarmonyBridge.Touch` coordinate logging. After settle it snapshots the
  published accessibility shadow tree (`OpenHarmonyAccessibility.Nodes`: 9 nodes,
  roles `button=1+group=5+text=2+textInput=1`, node-center coordinates, display
  info, `Announce`), runs an app-side native drawing pixel readback
  (`PixelProbe`: 32x16 RGBA_8888 `OH_Drawing_Bitmap`, white clear + orange-red
  rect, then `OH_Drawing_BitmapGetPixels` -> `pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`),
  and after 300 s requests a secondary window through
  `Application.OpenWindow` to exercise the shell subwindow path.
  It writes `X64_HAP_MAUI_RESULT ...`; `uitest uiInput` clicks/swipes/inputText
  drive real system input (the QEMU window is `[211,132,857,536]`, content
  offset `(211,169)`, so tests calibrate surface->screen coordinates from the
  touch events). Requires a prebuilt `net12.0-openharmony23.0` MAUI slice
  assemblies directory passed as `X64_MAUI_LIBS` (currently from the
  `maui-ohos` proposal checkout; no official x64 MAUI workload pack exists yet).

## Build

Prerequisites: a 12.0 SDK with the OpenHarmony x64-capable workload installed
(current dev pack 1.0.10 / workload 1.0.23), an OpenHarmony NDK/toolchain
(`OpenHarmonySdkRoot` or `OHOS_SDK_ROOT`), and a local NuGet folder feed with
`Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg` (the workload
bundle's `feed/` directory works).

```sh
sh scripts/fetch-aspnetcore-internal-assets.sh .feed-extra
# or use the feed from a built bundle:
#   X64_LOCAL_FEED=<bundle>/openharmony-workload-1.0.23/feed
X64_LOCAL_FEED=.feed sh test/x64-probes/build-probes.sh
# native tzdata tree for the TZDIR probe:
X64_TZDATA_DIR=/path/to/tzdata/zoneinfo X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh
# optional MAUI probe and HAP signing:
X64_MAUI_LIBS=/path/to/maui-net12-openharmony23.0-libs X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh --with-maui --sign
```

The script restores against `X64_LOCAL_FEED`, publishes each probe as an x64
HAP, verifies that `ets/modules.abc` matches the active Sdk pack 1.0.10 UI
shell (sha256 `c846762b6984ace947ac6bf2a99e852bbb783cfa0cee638d78a8176b3c2dcc96`)
and that `libs/x86_64/.dotnet-payload.json` is present, then writes unsigned
HAPs to `dist/x64-probes/` (or `X64_PROBE_OUT`). Add `--sign` with
`X64_SIGN_TOOLCHAIN` (default `$OpenHarmonySdkRoot/toolchains/lib`) to sign
through the SDK pack's `sign-hap.sh`.

`Directory.Build.targets` aligns the net12.0 `KnownFrameworkReference`
runtime-pack versions to the workload's `12.0.0-dev` packs when building on a
stock Linux x64 .NET 12 SDK (the OpenHarmony SDK already carries matching
versions).

### CI build gate

`.github/workflows/ohos-dockerharmony-matrix.yml` has an `x64-probe-build` job
that downloads the pinned workload bundle and Linux x64 .NET 12 SDK
(`12.0.100-alpha.1.26615.101`, sha256
`776828e647e4308eafef8f26f551d265ba019b58c23dd15689d5f5f4163a5731`), installs
workload 1.0.23, downloads the pinned OpenHarmony 7.0 public SDK
(`26.0.0.38`, tar sha256
`6bf6ae1efe8de0e8bd15ddbd7fac58bcb54d9620262a541b9b219439317a4c42`), and shims
`ohos_packing_tool` / `hap-sign-tool` onto the SDK's `app_packing_tool.jar` /
`hap-sign-tool.jar` with JDK 17 (the public SDK no longer ships the native
packaging binaries). It builds `web-full` and `tls-diag` (no MAUI libs in CI)
with `build-probes.sh` and uploads the unsigned HAPs as
`ohos-x64-probe-haps`. Verified on 2026-12-26 by runs `51901483510`,
`51903861961` and `51913767488`; the latest uploaded three unsigned HAPs as
artifact id `17899081147` (100,573,795 B, zip sha256
`6ae272b44c889c959c4e37c73006d7dd0baaf285e2942b55381a801cbb7dc788`).

`scripts/selftest-x64-probes.sh` is the offline contract gate wired into
`ohos-workload-selftest` (91 checks).

## Runtime expectations

On the KaihongOS 6.1 x86 QEMU TCG test image (test-image-only timing
accommodations; see the runtime-ohos stage-2 plan):

- `web-full` release 5 (`x64hap-webfull-release5.hap`, 122,306,553 B, sha256
  `bc4dfa76bb962a288c83f3d1836365ae63277e8a89e31824ce2560d2d42fc689`, boot25):
  `X64_HAP_WEB_FULL_RESULT ok passed=19 failed=0 ...` with
  `static-web-assets=ok(len=250527)`, `razor-page=ok`, `dp-persist=ok(new)`,
  `h2c=ok(http/2)`, `https-h1=ok(tls)`, `https-h2=ok(tls-http/2)`,
  `http-proxy=ok(hits=1)`, `diagnostics=ok(quic=false)`; host
  `run_app exited: 0`. Boot24 verified two-run `dp-persist=ok(new)` ->
  `ok(reused)` with release4; loopback only, no public network.
- `tls-diag` release 6 (`x64hap-tlsdiag-release6.hap`, 99,716,137 B, sha256
  `34ad5071e214501ebe2da958f982a01cbe5c664e315cc283e91a3a7ac27b5b8f`, boot26):
  TLS custom/system `ok=True detail=Tls13`, self/expired/wrong_host rejected;
  `REVOCATION ok=True chain_good=True status_good=[] tls_good=True:Tls13
  chain_revoked=False status_revoked=[Revoked] tls_revoked=False:...` with
  `crl_requests=good=1,revoked=1`; TZDIR `zones=419`; `createdump` launch
  reaches the app-sandbox procfs limitation (`open(/proc/<parent>/mem)` fails,
  no dump artifact). Boot25 release5 showed the same TLS/trust/TZDIR results
  and demonstrated why distinct CDP URLs are required (a second leaf with the
  same CDP URL reused the first downloaded CRL).
- `maui-graphics` release 6/7 (107,711,726/107,711,727 B, sha256
  `41a9c59a...d70e86` / `938445a9...54e9d`, boots26-28):
  `state=drawn draws=2 ... settled`, accessibility
  `nodes=9;roles=button=1+group=5+text=2+textInput=1;button=82,390;entry=66,340;display=1280x800@1.00;announce=True`,
  `pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`; calibrated screen coordinates
  (`[211,132,857,536]` window, content offset `(211,169)`) delivered
  `touch-down:82/390`, `button-clicked`, `tapped`, `touch-down:66/340`,
  `entry-text:x64probe`, `entry-text:x64typed...` via `uitest uiInput` on
  boot26. Boot29 (desktop-settle wait) additionally covers the root
  `SwipeGestureRecognizer` (`swiped:Left`) and root tap before Entry input; Entry
  `uiInput inputText` delivered full `x64probe` on both boots, while `uiInput text typed`
  delivered `x64typed` fully on boot26 and partially `ty` before the 30 s TCG timeout on
  boot29.
  The secondary-window request reached the shell (`OpenWindow requested
  subwindow surface 'sub-1'`) but the shell `SubWindow.ets` failed with
  `Cannot read property getWindowProperties of undefined`, emitting
  `subwindow:Failed:...code=-1`; multi-window remains a shell/platform
  limitation on this image.
- Pixel/capture limits on the QEMU TCG test image: `uitest dumpLayout -p ... -b
  ...` fails (`DumpLayout failed:Wait for subscribe uitest.broadcast.command.reply
  timeout`; hilog shows the accessibility UI-test ability permission check
  failing), `uitest screenCap -p ...` fails (`Failed to get display pixelMap`),
  `snapshot_display -f ...` exits 255 (`write ... as jpeg failed`) even with
  `const.security.developermode.state=true`, and QEMU monitor `screendump` shows
  the unused VGA console ("Guest has not initialized the display (yet)").
  App-side pixel readback (`PixelProbe` via `OH_Drawing_BitmapGetPixels`) is the
  working pixel assertion path; presented-surface screenshot readback remains
  open.
- Non-fatal shell chrome gaps recorded in hilog: `bundle info read failed:
  ... getBundleInfoForSelfSync of undefined`, `window decor window unavailable:
  Capability not supported`, and `set window title failed: ... setWindowTitle
  Capability not supported`; these degrade to managed fallbacks without
  blocking window creation, draw, input, or accessibility.

Runtime execution on the QEMU TCG guest is driven by the disposable
vendor-service scripts described in the stage-2 plan; these probe sources and
the build/contract script are the durable repo-side gate.
