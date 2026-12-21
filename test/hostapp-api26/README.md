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
| `PlatformImage` | PNG/JPEG decode, PNG header dimensions, same-format byte identity, `Downsize` (no upscale, aspect ratio), `Resize` Fit/Bleed/Stretch, sync/async PNG↔JPEG conversion, transparent-alpha exact-pixel check, PNG pixel probe for Fit transparency/Bleed/Stretch/JPEG round-trip, `Draw` through a `GraphicsView`, constructor/parameter/quality/unsupported-format validation, `ImageSaveOptions` pass-through; EXIF orientation normalization and `DisableRotationNormalization` with all 8 orientations built from a distinct-color 2×3-block fixture (pixel probe checks block colors and swapped dimensions), JPEG EXIF capture via `ImageLoadOptions.PreserveMetadata`, metadata round-trip across `Resize`, sync/async metadata embed on save and stripping with `PreserveMetadata=false`, plain vs options `PlatformImageLoadingService` loading, and loading options validation |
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
- **Large-image memory/time**: downscale requests use
  `OH_DecodingOptions_SetDesiredSize` so ImageKit decodes at the resized dimensions
  (`PlatformImage.ComputeDecodeSize` keeps full decode for upscales/near-1:1).
  Tight RGBA decodes read directly into the final buffer and unpremultiply in place;
  encoding from managed pixels swaps RGBA→BGRA in place and starts with a smaller
  packer output buffer that grows on failure. Format-conversion saves encode directly
  from an ImageSource-owned PixelMap (`ImagePacker` unpremultiplies its alpha itself,
  verified with a transparent-PNG probe), avoiding the managed `ReadPixels` copy
  entirely. Measured on device for the 12 MP benchmark: downsize 3,489,136 B / 55 ms
  (earlier double-buffer path 13,647,248 B), resize 8,982,848 B / 108 ms (earlier
  34,265,184 B), PNG→JPEG save 3,273,864 B / 110 ms (earlier full managed decode
  51,273,920 B / 169 ms), 12 MP JPEG→PNG conversion 3,565,520 B / 393 ms.

## Prerequisites

- A `.NET 12` SDK with the OpenHarmony workload `1.0.21` / Sdk pack `1.0.8`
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
[PRODUCTBENCH] source=4000x3000 png=216647 downsize=55ms alloc=3489136 dims=1024x768
  resize=108ms alloc=8982848 dims=1920x1080 saveJpeg=110ms alloc=3273864 bytes=71262
  jpeg=71262 jpegDownsize=39ms jpegAlloc=3490024 jpegDims=1024x768 jpegPng=393ms
  jpegPngAlloc=3565520 jpegPngBytes=216647 wsDelta=12185600 overall=ok
```

The screenshot showed the drawn orange PlatformImage, the Blazor component text
("OpenHarmony BlazorWebView smoke component") and the green smoke summary.
Final API 26 artifacts from that run (under `test/hostapp-api26/out`):

- unsigned HAP 85,956,657 B SHA-256
  `b3831b699b696337bb621d2bfebb3cbfb9b0d1ce6ff5e8b0e2eb835d21b55f87`
- Huawei-signed HAP 86,602,306 B SHA-256
  `208cec89e5fbfc43eb89e62011e5a67e1b954edf1b883e2551ce8018478d9b3d`
- screenshot 287,336 B SHA-256
  `4f44993e94e6d07b1494b6ba8881f5ca3422122bd04b549b98df8ac9820d0af0`

API 20 and API 23 build-only validation succeeded end-to-end through publish,
NativeAOT, signing and AOT HAP checks (`hostapp api20 product smoke build: OK`,
`hostapp api23 product smoke build: OK`):

- API 20 unsigned HAP 88,800,078 B SHA-256
  `d6a2eebc273f902a79d2149abae7f285a203256adc2e3e860db7245c30722581`
- API 20 Huawei-signed HAP 89,454,763 B SHA-256
  `e9083dc15ac7b24e8995e04994af56352877b6a4e50abe7d18bc1ea8639c88fc`
- API 23 unsigned HAP 85,955,774 B SHA-256
  `b952fe40d7b8c1bffb24fde1e9a9be6017c555a70ee4c28d46c03c75110aa9cd`
- API 23 Huawei-signed HAP 86,594,852 B SHA-256
  `9b4987bbccc640af36d2e111a9db7b26629312be0ca761234ef2201fcf0f1579`

API 20 module metadata keeps `minAPIVersion=60000020` /
`targetAPIVersion=60000020`; API 23 and API 26 target `60101024` with
`compileSdkType=HarmonyOS`, `compileSdkVersion=6.0.2.130`. Only an API 26 HDC
serial is attached, so physical API 20/23 device validation remains a release
gate.

Host-side `Graphics.Tests` (non-OpenHarmony net12 build):

- `PlatformImageTests`: 13/13 passed (validation, JPEG SOF parser, resampler
  Fit/Bleed/Stretch/alpha, decode-size math, all 8 EXIF orientation mappings,
  EXIF extract/patch/inject round-trip).
- All non-Skia tests on the OpenHarmony host: 438/438 passed with ICU data.
- The unfiltered 519-test run had 79 environment failures (77 Skia native tests
  because the bundled `libSkiaSharp.so` needs `libstdc++.so.6`, absent on the
  host, and 2 `fr-FR` parse tests under `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`);
  none are in the PlatformImage/helper paths. The non-Skia 438/438 run above
  passes with `ICU_DATA` set and invariant globalization unset.

The pixel checks on device also caught and fixed an ImageKit encoder detail:
`OH_PixelmapNative_CreatePixelmap` expects its input buffer in BGRA_8888 order, so
`PlatformImage` converts straight RGBA to BGRA before packing. Pixel checks cover
exact transparent red `(255,0,0,128)`, transparent/opaque alpha values, Fit
transparent borders and orange center, Bleed and Stretch full coverage, and JPEG
round-trip color within tolerance.
