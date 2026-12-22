# OpenHarmony HostApp product smoke (PlatformImage/EXIF + Maps + BlazorWebView)

`run-device.sh` publishes the real `Controls.TestCases.HostApp` as a NativeAOT
OpenHarmony HAP, signs it, installs and launches it with the cold-start want
parameter `mauiProductSmoke=1`, waits for the smoke summary and asserts the
product paths on device. The default is API 26 (`net12.0-openharmony26.0`); the
same script accepts `HOSTAPP_API` / `HOSTAPP_TFM` (for example API 20) and can
build/sign without a device with `BUILD_ONLY=1`. The directory name is kept for
existing references. The default root page stays the Controls TestCases gallery;
the product smoke page is opt-in through that want parameter.

The smoke page builds its controls before the page handler connects and checks the
following (the pixel probe decodes the PNGs produced by `PlatformImage.Save` with
a managed PNG reader, so red/blue channel order and alpha values are asserted
directly):

| Area | Cases / assertions |
| --- | --- |
| `PlatformImage` | PNG/JPEG decode, PNG header dimensions, same-format byte identity, `Downsize` (no upscale, aspect ratio), `Resize` Fit/Bleed/Stretch, sync/async PNG↔JPEG conversion, transparent-alpha exact-pixel check, PNG pixel probe for Fit transparency/Bleed/Stretch/JPEG round-trip, `Draw` through a `GraphicsView`, constructor/parameter/quality/unsupported-format validation, `ImageSaveOptions` pass-through; EXIF orientation normalization and `DisableRotationNormalization` with all 8 orientations built from a distinct-color 2×3-block fixture (pixel probe checks block colors and swapped dimensions), aspect-preserving downsize block-color check, JPEG EXIF capture via `ImageLoadOptions.PreserveMetadata`, metadata round-trip across `Resize`, sync/async metadata embed on save and stripping with `PreserveMetadata=false`, plain vs options `PlatformImageLoadingService` loading, and loading options validation |
| Maps | `UseMauiMaps()` registration, `MapHandler` platform view connected, `Pin` collection, `MoveToRegion` command on the live handler (non-throwing placeholder handlers on the stock shell) |
| BlazorWebView | `AddMauiBlazorWebView()` registration, `OpenHarmonyBlazorWebViewHandler` connected, shell `blazor` command serves the staged `OpenHarmonyBlazorSmoke/index.html` + canonical `blazor.webview.js`, ArkWeb `AttachPage`, Blazor component `OnInitialized` + `RenderBatch` delivered back with `"ok"` |
| Benchmark (`RUN_BENCH=1`) | Generates a 4000×3000 (12 MP) PNG and JPEG, then times/measures managed allocations for PNG `Downsize(1024,1024)`, `Resize(1920,1080, Stretch)` (4K-scale output), PNG→JPEG save, JPEG `Downsize(1024,1024)`, and full 12 MP JPEG→PNG conversion |

The HostApp build stages the minimal host page from
`Controls.TestCases.HostApp/Resources/Raw/OpenHarmonyBlazorSmoke/index.html`
together with `Microsoft.AspNetCore.Components.WebView`'s canonical
`staticwebassets/blazor.webview.js` and `build/blazor.modules.json` into the
payload, so the smoke mounts a real component instead of an empty control. The
HostApp also enables `JsonSerializerIsReflectionEnabledByDefault` for
OpenHarmony AOT, matching the documented `hello-maui-app` Blazor AOT setup.

## Implementation notes

- **EXIF / `ImageLoadOptions` / `ImageSaveOptions`**: `PlatformImage.FromStream(Stream, ImageLoadOptions?)`
  and `PlatformImageLoadingService` now normalize JPEG EXIF orientation by default
  (decode → orientation mapping → PNG re-encode) unless `DisableRotationNormalization`
  is set. `PreserveMetadata` captures the JPEG EXIF APP1 payload; `Resize`/`Downsize`
  carry it forward (`Orientation=1` once normalized), and `Save`/`SaveAsync` with
  `ImageSaveOptions.PreserveMetadata=true` embeds it in JPEG output while
  `PreserveMetadata=false` strips it. All 8 EXIF orientations and the sync/async
  metadata paths are covered on device with real ImageKit decode/encode; the managed
  EXIF/orientation code is API-version independent so it runs on API 20/23/26.
- A probe of the API 26 ImageKit metadata APIs found that while
  `OH_PictureMetadata_GetBlobDataSize/GetBlobData` extract the EXIF blob (162 B for
  the test fixture), attaching it with `OH_PictureMetadata_SetBlobData` +
  `OH_PictureNative_SetMetadata` and packing with
  `OH_ImagePackerNative_PackToDataFromPicture` did not emit EXIF in the output
  (`packed contains Exif at=-1`; reparse returned `IMAGE_UNSUPPORTED_METADATA=7600202`).
  These blob APIs are also `@since 26.0.0`. The product path therefore uses the
  managed JPEG APP1 extract/inject/orientation code (covered by host tests) and does
  not depend on API 26-only symbols.
- **Large-image memory/time**: aspect-preserving `Stretch` resizes (including
  `Downsize`) now stay in ImageKit end-to-end: `OH_DecodingOptions_SetDesiredSize`
  decodes directly at the target size, then the native PixelMap is packed to PNG
  without a managed `ReadPixels` round trip. Fit/Bleed, aspect-changing Stretch and
  upscales keep the managed resampler. When managed pixels are needed (e.g. the
  resampler path), tight RGBA decodes read directly into the final buffer and
  unpremultiply in place; encoding from managed pixels swaps RGBA→BGRA in place with
  a grow-on-failure packer buffer. Format-conversion saves encode directly from an
  ImageSource-owned PixelMap (`ImagePacker` unpremultiplies its alpha itself, verified
  with a transparent-PNG probe). Measured on device for the 12 MP benchmark: PNG
  downsize 343,352 B / 35 ms (earlier direct-read path 3,489,136 B / 55 ms, earlier
  double-buffer 13,647,248 B), aspect-changing resize 8,982,848 B / 88 ms (earlier
  34,265,184 B), PNG→JPEG save 3,273,864 B / 71 ms (earlier full managed decode
  51,273,920 B / 169 ms), 12 MP JPEG→PNG conversion 3,565,520 B / 382 ms, JPEG
  downsize 344,240 B / 32 ms.

## Prerequisites

- A `.NET 12` SDK with the OpenHarmony workload `1.0.22` / Sdk pack `1.0.9`
  (the r7 bundle); `DOTNET` points at that SDK's `dotnet`.
- Matching OpenHarmony `Ref`/`Runtime` packs under `$DOTNET_ROOT/packs`. The
  workload bands this: API 20–22 resolve `Microsoft.OpenHarmony.Ref.20.0` /
  `Runtime.20.0.openharmony-arm64`, and API 23–26 resolve `Ref.26.0` /
  `Runtime.26.0.openharmony-arm64`. The validation SDK has both bands, so API 20,
  23, and 26 HAPs build; the script fails fast with the installed band list if a
  required band is absent.
- A device reachable through `HDC` for launch validation (set `DEVICE` to the
  `hdc -t` serial). The default `net12.0-openharmony26.0` HAP needs an API 26
  device; only an API 26 serial was attached during validation, so physical API
  20/23 device validation remains a release gate.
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

API 26 device smoke (with optional 12 MP/4K benchmark):

```sh
DOTNET=<sdk12-r7>/dotnet \
DEVICE=<device-serial> \
MAUI_REPO=<path>/maui-ohos \
OHOS_SDK_ROOT=$HOME/.harmonybrew/opt/ohos-sdk \
STATIC_OPENSSL_DIR=<ohos-aot-static-openssl-12.0.0-3.5.10-pic> \
ARKTS_ABC=<demo-shell>/ets/modules.abc \
SIGN_MODE=huawei SIGN_CONFIG=$HOME/.ohos/config \
OHOS_ENC_PWD=<studio-encrypted-p12-password> \
RUN_BENCH=1 \
sh test/hostapp-api26/run-device.sh
```

API 20 HostApp HAP build without device launch:

```sh
HOSTAPP_API=20 BUILD_ONLY=1 <same env> sh test/hostapp-api26/run-device.sh
```

Useful optional variables/arguments: `HOSTAPP_API` (default 26), `HOSTAPP_TFM`,
`--api <n>`, `--tfm <tfm>`, `BUILD_ONLY=1` / `--build-only`, `RUN_BENCH=1` /
`--bench`, `OUT` (default `test/hostapp-api26/out` for API 26 and
`test/hostapp-api26/out/api<api>` for other APIs), `BUNDLE` (default
`demo.example.com`), `HOSTAPP_NO_RESTORE=1` (pass `--no-restore` to publish when
restore is already up to date), `WAIT_SECONDS` (summary wait budget, default 20s,
90s with `RUN_BENCH=1`), `KEEP_APP=1` (leave the app installed after validation).

External profile signing and API 20-22 band compatibility overrides:

```sh
CERTDIR=/path/to/develop-cert
SIGN_MODE=external \
UDID=<device-udid> \
SIGN_PROFILE="$CERTDIR/maui demo profDebug.p7b" \
SIGN_KEY="$CERTDIR/flectar-debug.p12" SIGN_KEY_ALIAS=releasekey \
SIGN_CERT="$CERTDIR/maui demo.cer" SIGN_KEY_PWD_FILE="$CERTDIR/flectar-debug.pwd" \
COMPILE_SDK_TYPE=HarmonyOS COMPILE_SDK_VERSION=6.0.2.130 \
BUNDLE=mauidemo.dotnet.springmin.com \
ARKTS_ABC=packs/Microsoft.OpenHarmony.Sdk/1.0.9/templates/ets/modules.ui.abc \
HOSTAPP_API=20 DEVICE=<serial> RUN_BENCH=1 sh test/hostapp-api26/run-device.sh
```

The same `SIGN_MODE=external` variables are accepted by `test/icu-probe/run-device.sh`
(with `ICU_PROBE_TFM=net12.0-openharmony20.0 --api 20`) and
`test/trust-probe/run-device.sh` (with `--tfm net12.0-openharmony20.0`). The compileSdk
override is required for API 20-band HAP installs on HarmonyOS 6.0.2.130 retail
images (otherwise code 9568297); the script restores the device screen timeout in its
exit cleanup.

The script wakes the screen and sets a 6-hour screen-off override before
installing, because the device auto-lock rejects `aa start` with `10106102`
(`The device screen is locked during the application launch`). If the screen
is already locked with a password, unlock it manually before running: the script
prints that hint and exits when `aa start` reports `10106102`. After validation,
restore the device idle timeout with `hdc shell power-shell timeout -r` (done
after the final validation run).

On the OpenHarmony device host, run the SDK with its runtime environment (for
example `DOTNET_ROOT`, `ICU_DATA`, and `LD_LIBRARY_PATH` pointing at the .NET 12
SDK + `OpenHarmony-v6.1-Release` ICU data).

## DevEco Studio API-version validation options (checked 2026-12-22)

- **Local emulator / Device Manager**: DevEco Studio can create emulator instances for
  multiple device types and HarmonyOS/API images; `emulator -imageList` lists available
  images and `emulator -install -deviceType Phone -osVersion "HarmonyOS 6.0.0(20)"`
  downloads one (other catalog entries include 6.0.1(21)/6.0.2(22)/6.1.0(23)/26.0.0
  depending on the DevEco Studio release; Beta images must be launched from the GUI).
  Running the HAP on each emulator (hdc install/start) validates runtime behavior per API.
  Newer DevEco Studio releases also include a Linux emulator and gRPC automation service.
- **DevEco CLI API compatibility scan**: `devecocli check compat versions` lists SDK
  version pairs and `devecocli check compat --source-version <v> --target-version <v>`
  (based on `apkanalyzer-apiscan`) reports breaking API changes for `.ets`/C/C++ code.
  This is a static source scan, not HAP runtime validation, and requires a full DevEco
  Studio / apkanalyzer installation.
- **Build-time compatibility checks**: project `compatibleSdkVersion` /
  `targetSdkVersion` / `compileSdkVersion` and C API weak-reference checking
  (`-DOHOS_COMPATIBLE_SDK_VERSION`) flag APIs newer than the minimum supported version;
  App Analyzer performs additional static compatibility checks.
- **Previewer**: aimed at ArkUI/ArkTS page preview; it does not execute the .NET
  NativeAOT payload, so it cannot replace HAP runtime validation for this HostApp.
- **This HarmonyOS host**: HarmonyOS-native DevEco Studio Beta `26.0.1.222` is installed
  and running (bundle `com.huawei.devecostudio`), with bundled `hmos-clt` SDK `26.0.0.105`
  (`/data/service/hnp/hmos-clt.org/hmos-clt_1.0.0`) and DevEco Code/ACP processes. Its
  device selector exposes only `此电脑`, `多设备预览器` and `无线连接`; the HNP package list
  has no emulator package and the SDK has no emulator binary/image store, so this native
  Beta cannot run a local API 20/23 emulator. Use it to connect physical API 20/23 devices
  via `无线连接`/HDC, or use a Windows/macOS/Linux desktop DevEco Studio with local emulator
  images. Our API-band builds already exercise `net12.0-openharmony20.0`, `23.0`, `26.0`
  HAP generation/signing locally. The Beta's multi-device previewer now also has custom screen
  profiles `API20` and `API23` (Phone, 1280x2832, DPI 560, saved in
  `/storage/Users/currentUser/Documents/DevEcoStudioProjects/viewer_custom_product.json`);
  both were selected and launched, rendering the demo ArkUI page. They are previewer screen
  profiles only (bundled API 26 previewer/SDK), not API 20/23 runtimes, and cannot execute
  the .NET NativeAOT HAP.

See [DEVELOPER-EMULATOR.md](DEVELOPER-EMULATOR.md) for the step-by-step DevEco Studio local
emulator runbook for API 20/23 (image creation, hdc serial, `run-device.sh` invocation, cleanup).

## Outputs and assertions

The script writes `publish.log`, `sign.log`, `install.log`, `start.log`,
`device-hilog.txt` and (when available) `device-screenshot.jpeg` under `OUT`
(build-only writes publish/sign logs and the unsigned/signed HAPs). It fails
unless the device log contains all of:

- `[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True` and its
  detailed `image[...] maps[...] blazor[...]` fields
- `pixels=ok validation=ok metadata=ok`
- `mapHandler=MapHandler`, `blazorHandler=OpenHarmonyBlazorWebViewHandler`,
  `component=initialized`
- `BlazorWebHost: marker: BLZ_DIAG start hostPage=OpenHarmonyBlazorSmoke/index.html`,
  `page-attached=True` and a direct `RenderBatch` eval with `result="ok"`

and it checks host-side that the signed HAP carries `runtime-mode.txt=aot` and
the NativeAOT app library. With `RUN_BENCH=1` it also requires the
`[PRODUCTBENCH] source=4000x3000 ... overall=ok` summary. It fails on
`platformimage fail`, `maps fail`, `maps move fail`, `blazor fail` or `Unhandled
exception`. This assertion set relies on the smoke summary and the direct ArkWeb
`BlazorWebHost` diagnostics rather than the startup status-file lines, which the
native web engine logs can trim from the bounded `dotnet-status.txt` before the
shell flushes them. On success (or failure) the app is force-stopped and
uninstalled unless `KEEP_APP=1`.

## Validated environment

On 2026-12-22 `run-device.sh` passed end-to-end against the HAD-W32 API 26 /
HarmonyOS 7.0.0.130 device (`demo.example.com`, Huawei device-profile signing,
Sdk pack 1.0.8 shell abc `c34932b4...`, static OpenSSL 3.5.10 PIC asset), with
`RUN_BENCH=1`:

```text
[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True
  image[source=2x3 identity=ok down=1x2 noUpscale=2x3 fit=4x4 bleed=4x4 stretch=4x4
        jpeg=762 asyncJpeg=761 png=108 alpha=2x2 pixels=ok validation=ok metadata=ok]
  maps[handler=MapHandler pin=1 region=10km]
  blazor[handler=OpenHarmonyBlazorWebViewHandler
         hostPage=OpenHarmonyBlazorSmoke/index.html component=initialized]
[PRODUCTBENCH] source=4000x3000 png=216647 downsize=35ms alloc=343352 dims=1024x768
  resize=88ms alloc=8982848 dims=1920x1080 saveJpeg=71ms alloc=3273864 bytes=71262
  jpeg=71262 jpegDownsize=32ms jpegAlloc=344240 jpegDims=1024x768 jpegPng=382ms
  jpegPngAlloc=3565520 jpegPngBytes=216647 wsDelta=1667072 overall=ok
```

The screenshot showed the drawn orange PlatformImage, the Blazor component text
("OpenHarmony BlazorWebView smoke component") and the green smoke summary.
Final API 26 artifacts from that run (under `test/hostapp-api26/out`):

- unsigned HAP 85,956,872 B SHA-256
  `1638b595a5ba0bf1054a1b515b21570684f0dc937140b53994641c674a8c7063`
- Huawei-signed HAP 86,602,158 B SHA-256
  `8e0ad708f7c6540353d226bb234f75bb6454b221a0a3a144faf1b5054bee36de`
- screenshot 274,541 B SHA-256
  `ea1302656d54a3ea3a6bcb8cb9b0deb5fab582b0bbd970fff23580f401d5c388`

API 20 and API 23 build-only validation succeeded end-to-end through publish,
NativeAOT, signing and AOT HAP checks (`hostapp api20 product smoke build: OK`,
`hostapp api23 product smoke build: OK`):

- API 20 unsigned HAP 88,800,293 B SHA-256
  `9aced3648fd4b89b46f6f95d3c18b22fe92a30d446b376e4b2de9b8e85277b1b`
- API 20 Huawei-signed HAP 89,454,649 B SHA-256
  `440a6e28ab138eb44cee884281d3c979b96e4a985d8d72856c72f626ce74fd0f`
- API 23 unsigned HAP 85,955,980 B SHA-256
  `4fbd336e6c7b4c802db48eef3e566d15a3c1beb20ff9aeff65f546ebcde7ef36`
- API 23 Huawei-signed HAP 86,594,710 B SHA-256
  `0ec0f087e20550454bd315118cdb58163c8379027936e01ca193e10f4c05902d`

API 20 module metadata keeps `minAPIVersion=60000020` /
`targetAPIVersion=60000020`; API 23 and API 26 target `60101024` with
`compileSdkType=HarmonyOS`, `compileSdkVersion=6.0.2.130`. On the API 22
HarmonyOS 6.0.2.130 handset (`DEL-AL20`) the API 20-band smoke + benchmark also
passed with bundle `mauidemo.dotnet.springmin.com` and the external
`develop-cert/maui demo` debug profile, after passing
`OpenHarmonyCompileSdkType=HarmonyOS` / `OpenHarmonyCompileSdkVersion=6.0.2.130`
(the default empty API 20-band compileSdk fields fail install with `9568297`)
and using the host library that resolves
`OH_ArkUI_NativeModule_GetNativeAccessibilityProvider` via `dlsym` for API 22
system libraries. That device is API 22, so physical API 20/23 validation remains
the release gate.

Host-side tests (non-OpenHarmony net12 build):

- `PlatformImageTests`: 16/16 passed (validation, JPEG SOF parser, resampler
  Fit/Bleed/Stretch/alpha, decode-size math, all 8 EXIF orientation mappings,
  EXIF extract/patch/inject round-trip, big-endian EXIF, malformed/oversized EXIF
  handling, duplicate APP1 replacement preserving extra EXIF tags).
- New lightweight project `src/Graphics/tests/PlatformImage.Tests/PlatformImage.Tests.csproj`
  compiles that same test file against only `Graphics.csproj` + xunit (no SkiaSharp
  native assets); run it directly on an OpenHarmony host:
  `dotnet run --project src/Graphics/tests/PlatformImage.Tests/PlatformImage.Tests.csproj -c Release`
  (build output executable is `artifacts/bin/PlatformImage.Tests/Release/net12.0/Graphics.Tests`).
- All non-Skia tests on the OpenHarmony host: 441/441 passed with ICU data.
- The earlier unfiltered 519-test run had 79 environment failures (77 Skia native
  tests because the bundled `libSkiaSharp.so` needs `libstdc++.so.6`, absent on the
  host, and 2 `fr-FR` parse tests under `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`);
  none are in the PlatformImage/helper paths. The non-Skia 441/441 run above
  passes with `ICU_DATA` set and invariant globalization unset.

The pixel checks on device also caught and fixed an ImageKit encoder detail:
`OH_PixelmapNative_CreatePixelmap` expects its input buffer in BGRA_8888 order, so
`PlatformImage` converts straight RGBA to BGRA before packing. Pixel checks cover
exact transparent red `(255,0,0,128)`, transparent/opaque alpha values, Fit
transparent borders and orange center, Bleed and Stretch full coverage, and JPEG
round-trip color within tolerance.
