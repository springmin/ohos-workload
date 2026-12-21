# API 26 HostApp product smoke (PlatformImage + Maps + BlazorWebView)

`run-device.sh` publishes the real `Controls.TestCases.HostApp` as a NativeAOT
HAP for `net12.0-openharmony26.0`, signs it, installs and launches it with the
cold-start want parameter `mauiProductSmoke=1`, waits for the smoke summary and
asserts the product paths on device. The default root page stays the Controls
TestCases gallery; the product smoke page is opt-in through that want parameter.

The smoke page builds its controls before the page handler connects and checks the
following (the pixel probe decodes the PNGs produced by `PlatformImage.Save` with
a managed PNG reader, so red/blue channel order and alpha values are asserted
directly):

| Area | Cases / assertions |
| --- | --- |
| `PlatformImage` | PNG/JPEG decode, PNG header dimensions, same-format byte identity, `Downsize` (no upscale, aspect ratio), `Resize` Fit/Bleed/Stretch, sync/async PNG↔JPEG conversion, transparent-alpha exact-pixel check, PNG pixel probe for Fit transparency/Bleed/Stretch/JPEG round-trip, `Draw` through a `GraphicsView`, constructor/parameter/quality/unsupported-format validation, `ImageSaveOptions` pass-through and null metadata contract |
| Maps | `UseMauiMaps()` registration, `MapHandler` platform view connected, `Pin` collection, `MoveToRegion` command on the live handler (non-throwing placeholder handlers on the stock shell) |
| BlazorWebView | `AddMauiBlazorWebView()` registration, `OpenHarmonyBlazorWebViewHandler` connected, shell `blazor` command serves the staged `OpenHarmonyBlazorSmoke/index.html` + canonical `blazor.webview.js`, ArkWeb `AttachPage`, Blazor component `OnInitialized` + `RenderBatch` delivered back with `"ok"` |

The HostApp build stages the minimal host page from
`Controls.TestCases.HostApp/Resources/Raw/OpenHarmonyBlazorSmoke/index.html`
together with `Microsoft.AspNetCore.Components.WebView`'s canonical
`staticwebassets/blazor.webview.js` and `build/blazor.modules.json` into the
payload, so the smoke mounts a real component instead of an empty control. The
HostApp also enables `JsonSerializerIsReflectionEnabledByDefault` for
OpenHarmony AOT, matching the documented `hello-maui-app` Blazor AOT setup.

## Prerequisites

- A `.NET 12` SDK with the OpenHarmony workload `1.0.21` / Sdk pack `1.0.8`
  (the r7 bundle); `DOTNET` points at that SDK's `dotnet`.
- A device reachable through `HDC` (set `DEVICE` to the `hdc -t` serial). The
  script assumes an API 26 device for the `net12.0-openharmony26.0` HAP.
- Static OpenSSL 3.5.10 LTS + PIC assets in `STATIC_OPENSSL_DIR`, containing
  `libSystem.Security.Cryptography.Native.OpenSsl.a` (passed as
  `OpenHarmonyStaticCryptoArchive` so ILCompiler does not build OpenSSL from
  source). `libssl.a` / `libcrypto.a` stay in the same directory.
- A UI shell abc matching the HAP bundle. Pass `ARKTS_ABC` to reuse a prebuilt
  one, or leave it empty and the script builds it with
  `scripts/build-arkts-shell.sh` using
  `ARKTS_TEMPLATE_PACK_VERSION=1.0.8 ARKTS_SHELL_VARIANT=ui` and
  `ARKTS_SHELL_BUNDLE_NAME=$BUNDLE`.
- Signing material bound to the HAP bundle. `SIGN_MODE=huawei` (default)
  requires `SIGN_CONFIG` (default `$HOME/.ohos/config`) and `OHOS_ENC_PWD`
  (the DevEco Studio-encrypted p12 password). `SIGN_MODE=device` uses the SDK
  debug profile keyed to `UDID`; current API 26 images reject the SDK test
  certificate chain at install (`code:9568257`), so the default
  `demo.example.com` validation uses the Huawei device-profile material.

## Usage

```sh
DOTNET=<sdk12-r7>/dotnet \
DEVICE=<device-serial> \
MAUI_REPO=<path>/maui-ohos \
OHOS_SDK_ROOT=$HOME/.harmonybrew/opt/ohos-sdk \
STATIC_OPENSSL_DIR=<ohos-aot-static-openssl-12.0.0-3.5.10-pic> \
ARKTS_ABC=<demo-shell>/ets/modules.abc \
SIGN_MODE=huawei SIGN_CONFIG=$HOME/.ohos/config \
OHOS_ENC_PWD=<studio-encrypted-p12-password> \
sh test/hostapp-api26/run-device.sh
```

Useful optional variables: `OUT` (output directory, default
`test/hostapp-api26/out`), `BUNDLE` (default `demo.example.com`),
`HOSTAPP_NO_RESTORE=1` (pass `--no-restore` to publish when restore is already
up to date), `WAIT_SECONDS` (summary wait budget, default 20s),
`KEEP_APP=1` (leave the app installed after validation).

The script wakes the screen and sets a 6-hour screen-off override before
installing, because the device auto-lock rejects `aa start` with `10106102`
(`The device screen is locked during the application launch`). If the screen
is already locked with a password, unlock it manually before running: the script
prints that hint and exits when `aa start` reports `10106102`.

On the OpenHarmony device host, run the SDK with its runtime environment (for
example `DOTNET_ROOT`, `ICU_DATA`, and `LD_LIBRARY_PATH` pointing at the .NET 12
SDK + `OpenHarmony-v6.1-Release` ICU data).

## Outputs and assertions

The script writes `publish.log`, `sign.log`, `install.log`, `start.log`,
`device-hilog.txt` and (when available) `device-screenshot.jpeg` under `OUT`.
It fails unless the device log contains all of:

- `[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True` and its
  detailed `image[...] maps[...] blazor[...]` fields
- `mapHandler=MapHandler`, `blazorHandler=OpenHarmonyBlazorWebViewHandler`,
  `component=initialized`
- `BlazorWebHost: marker: BLZ_DIAG start hostPage=OpenHarmonyBlazorSmoke/index.html`,
  `page-attached=True` and a direct `RenderBatch` eval with `result="ok"`

and it checks host-side that the signed HAP carries `runtime-mode.txt=aot` and
the NativeAOT app library. It fails on `platformimage fail`, `maps fail`,
`maps move fail`, `blazor fail` or `Unhandled exception`. This assertion set
relies on the smoke summary and the direct ArkWeb `BlazorWebHost` diagnostics
rather than the startup status-file lines, which the native web engine logs can
trim from the bounded `dotnet-status.txt` before the shell flushes them. On
success (or failure) the app is force-stopped and uninstalled unless
`KEEP_APP=1`.

## Validated environment

On 2026-12-21 `run-device.sh` passed end-to-end against the HAD-W32 API 26 /
HarmonyOS 7.0.0.130 device (`demo.example.com`, Huawei device-profile signing,
Sdk pack 1.0.8 shell abc `c34932b4...`, static OpenSSL 3.5.10 PIC asset):

```text
[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True
  image[source=2x3 identity=ok down=1x2 noUpscale=2x3 fit=4x4 bleed=4x4 stretch=4x4
        jpeg=762 asyncJpeg=761 png=108 alpha=2x2 pixels=ok validation=ok]
  maps[handler=MapHandler pin=1 region=10km]
  blazor[handler=OpenHarmonyBlazorWebViewHandler
         hostPage=OpenHarmonyBlazorSmoke/index.html component=initialized]
```

The screenshot showed the drawn orange PlatformImage, the Blazor component text
("OpenHarmony BlazorWebView smoke component") and the green smoke summary.
Final artifacts from that run: unsigned HAP 85,900,426 B SHA-256
`b8cabcf5b03ae0c2419d755fd0495ef47aa6565dff22a470682b36788b45417f`;
Huawei-signed HAP 86,545,759 B SHA-256
`058a619a5518d2c0fdde815bc1640975a723b99d94eec0e02c7767070246e317`;
screenshot 289,958 B SHA-256
`e038bdcd1abe375f4723e2b9019eff3397e6eddf770bfa3c2ed03a7cadcb3e63`.

The pixel checks caught and fixed an ImageKit encoder detail: `OH_PixelmapNative_CreatePixelmap`
expects its input buffer in BGRA_8888 order, so `PlatformImage` now converts straight
RGBA to BGRA before packing. Pixel checks cover exact transparent red `(255,0,0,128)`,
transparent/opaque alpha values, Fit transparent borders and orange center, Bleed
and Stretch full coverage, and JPEG round-trip color within tolerance. Validation
checks cover null/empty/bad headers, unsupported Gif/Tiff/Bmp formats, null streams,
out-of-range quality, non-finite resize/downsize arguments, `ImageSaveOptions`
same-format bytes, and the documented null `Metadata` (PreserveMetadata is a no-op
without an ImageKit `PictureNative` metadata integration).
