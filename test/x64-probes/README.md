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
  assets (`_framework/blazor.web.js` via `MapStaticAssets`), SHA1 and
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
  TZDIR lookup, `createdump -d -n -f` invocation and `/proc` diagnostics. It
  writes `X64_HAP_TLS_DIAG_RESULT ...`; `X64_TZDATA_DIR` optionally bundles the
  tzdata zoneinfo tree.
- `maui-graphics/` (`x64hap-maui`): minimal MAUI `ContentPage` with a custom
  `GraphicsView`/`IDrawable`, `BoxView`, `Button`, root `TapGestureRecognizer`,
  window lifecycle/accessibility/draw telemetry via `OpenHarmonyMauiAppHost`.
  It writes `X64_HAP_MAUI_RESULT ...`; `uitest uiInput click` injects taps.
  Requires a prebuilt `net12.0-openharmony23.0` MAUI slice assemblies directory
  passed as `X64_MAUI_LIBS` (currently from the `maui-ohos` proposal checkout;
  no official x64 MAUI workload pack exists yet).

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

## Runtime expectations

On the KaihongOS 6.1 x86 QEMU TCG test image (test-image-only timing
accommodations; see the runtime-ohos stage-2 plan):

- `web-full`: `X64_HAP_WEB_FULL_RESULT ok passed=18 failed=0 ...` on both runs;
  `static-web-assets=ok(len=250527)`, run 1 `dp-persist=ok(new)`, run 2
  `dp-persist=ok(reused)` (keys/token under `files/dp-keys` + `files/dp-token.txt`);
  host `run_app exited: 0` both runs (verified boot24).
- `tls-diag`: TLS custom/system `ok=True detail=Tls13`, self/expired/wrong_host
  rejected, TZDIR `zones=419`, `createdump` launch reaches the app-sandbox
  procfs limitation (`open(/proc/<parent>/mem)` fails, no dump artifact).
- `maui-graphics`: `state=drawn draws=2 ... drawn:rect=420x140,settled` plus
  `tapped` after `uitest uiInput click`; `canvas 857x499 ready`/`presented`,
  `accessibility provider status=1` and per-window action listener registered.
  Pixel readback is currently unavailable: guest `snapshot_display` fails JPEG
  write, QEMU monitor `screendump` shows the VGA console "Guest has not
  initialized the display (yet)" (the ArkUI surface is not on VGA), and
  `uitest dumpLayout` timed out.

Runtime execution on the QEMU TCG guest is driven by the disposable
vendor-service scripts described in the stage-2 plan; these probe sources and
the build/contract script are the durable repo-side gate.
