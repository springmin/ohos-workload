# DevEco Studio local emulator validation runbook (API 20/23)

Use this on a Windows/macOS/Linux machine with a full DevEco Studio installation when physical API 20
or API 23 devices are unavailable. The in-tree validation host is a HarmonyOS PC with the
HarmonyOS-native DevEco Studio Beta (`26.0.1.222`) installed and running; its device selector offers
only `此电脑`, `多设备预览器` and `无线连接`, and its HNP package/SDK set (`hmos-clt` SDK
`26.0.0.105`) has no emulator binary or image store. Therefore this local-emulator runbook must run
on a Windows/macOS/Linux desktop DevEco host.

### Connecting physical devices to the HarmonyOS-native Beta

On the HarmonyOS-native host, enable Developer options + wireless debugging on an API 20/23
device on the same network, then use `DevEco Studio > device dropdown > 无线连接` or:

```sh
hdc tconn <device-ip>:<port>
hdc list targets
```

Run the smoke against that serial with `DEVICE=<serial> HOSTAPP_API=20|23` as in section 4; the
existing signed HAPs can also be installed manually with `hdc install` and started with
`aa start -a EntryAbility -b demo.example.com --ps mauiProductSmoke 1 --ps mauiProductBench 1`.
Static ArkTS API checks can be run from the IDE's DevEco Code/CLI (`devecocli check compat
versions`), but they do not execute the .NET NativeAOT payload and do not replace runtime tests.

The emulator is an additional runtime check; final release approval still requires physical API 20/23
device validation.

## 1. Locate tools and accept the emulator license

```sh
# Windows example:
#   set DEVECO_STUDIO_PATH=C:\Program Files\Huawei\DevEco Studio
# macOS example:
#   export DEVECO_STUDIO_PATH="/Applications/DevEco-Studio.app/Contents"
# Linux example:
#   export DEVECO_STUDIO_PATH="$HOME/Huawei/DevEco Studio"
export EMULATOR="$DEVECO_STUDIO_PATH/tools/emulator/emulator"
export HDC="$DEVECO_STUDIO_PATH/sdk/default/openharmony/toolchains/hdc"
"$EMULATOR" -license accept
```

On Windows use `emulator.exe`; the same commands work from PowerShell/CMD.

## 2. List images and create API 20 / API 23 instances

```sh
"$EMULATOR" -imageList
"$EMULATOR" -imageList -downloaded true
"$EMULATOR" -list -details
```

Install a Release image matching the API band (use the exact `osVersion` string reported by
`-imageList`; Beta images must be launched from the DevEco Studio GUI instead of `-start`):

```sh
# Replace the osVersion values with the Release image strings actually offered by -imageList.
"$EMULATOR" -install -deviceType Phone -osVersion "HarmonyOS 6.0.0(20)"
"$EMULATOR" -install -deviceType Phone -osVersion "HarmonyOS 6.1.0(23)"

"$EMULATOR" -create API20Phone -deviceType Phone -osVersion "HarmonyOS 6.0.0(20)"
"$EMULATOR" -create API23Phone -deviceType Phone -osVersion "HarmonyOS 6.1.0(23)"
```

## 3. Boot an emulator and confirm hdc

```sh
"$EMULATOR" -start API20Phone
# Wait 30-60 s for the first boot, then list targets:
"$HDC" list targets
"$HDC" -t <serial> shell param get const.ohos.apiversion   # expect 20
```

Repeat with `API23Phone` and expect `23`.

## 4. Run the existing HostApp smoke script against the emulator

The script builds/signs the HAP, installs it on the selected hdc serial, launches
`--ps mauiProductSmoke 1`, asserts EXIF/orientation/metadata/Maps/Blazor results and captures a
screenshot. Use the Huawei signing profile bound to `demo.example.com` (or `SIGN_MODE=device` with
material valid for the emulator):

```sh
cd /path/to/ohos-workload
DOTNET=/path/to/dotnet \
HDC="$HDC" DEVICE=<serial> \
MAUI_REPO=/path/to/maui-ohos \
HOSTAPP_API=20 RUN_BENCH=1 \
STATIC_OPENSSL_DIR=/path/to/ohos-aot-static-openssl-12.0.0-3.5.10-pic \
ARKTS_ABC=/path/to/demo-shell/ets/modules.abc \
SIGN_MODE=huawei SIGN_CONFIG=/path/to/.ohos/config OHOS_ENC_PWD=<studio-encrypted-p12-password> \
sh test/hostapp-api26/run-device.sh
```

For API 23 repeat with `HOSTAPP_API=23`. The script accepts `--api`/`--tfm`, and tags output under
`test/hostapp-api26/out/api20` or `out/api23`.

Expected markers in `device-hilog.txt`:

```text
[PRODUCTSMOKE] summary image=True maps=True blazor=True draw=True
  image[source=2x3 ... alpha=2x2 pixels=ok validation=ok metadata=ok]
  maps[handler=MapHandler pin=1 region=10km]
  blazor[handler=OpenHarmonyBlazorWebViewHandler hostPage=OpenHarmonyBlazorSmoke/index.html component=initialized]
[PRODUCTBENCH] ... overall=ok
```

Record the emulator `osVersion`, HAP SHA-256 and summary in the validation log.

## 5. Cleanup

```sh
"$EMULATOR" -stop API20Phone || true
"$HDC" -t <serial> shell aa force-stop demo.example.com || true
"$HDC" -t <serial> uninstall demo.example.com || true
# Optional: remove instances/images after collecting evidence:
"$EMULATOR" -delete API20Phone -force
```

Also remember to restore any screen-timeout override on physical devices with
`hdc shell power-shell timeout -r`.

## Related DevEco validation capabilities

- `devecocli check compat versions` / `devecocli check compat --source-version ... --target-version ...`
  (from full DevEco Studio CLI) scans ArkTS/C/C++ API changes between SDK versions; static check only.
- `compatibleSdkVersion`/`targetSdkVersion` and C API weak-reference checks
  (`-DOHOS_COMPATIBLE_SDK_VERSION`) plus App Analyzer catch source/API-level compatibility statically.
- The ArkUI Previewer does not execute the .NET NativeAOT payload and cannot replace HAP runtime tests.
  On this HarmonyOS-native Beta, custom multi-device previewer profiles `API20` and `API23`
  (Phone, 1280x2832, DPI 560) are available in `多设备预览器` and were verified to launch the demo
  ArkUI page; they are screen profiles bound to the bundled API 26 previewer/SDK only and do not
  switch the API runtime.
