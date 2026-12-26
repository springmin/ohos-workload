# Extending OpenHarmony API and ICU versions

This is the maintenance checklist for adding a new OpenHarmony API level or ICU
major band. Keep the layering strict:

- `runtime-ohos` owns only the generic versioned-symbol ICU loader; do not add an
  API-level mapping table there.
- `ohos-workload` owns API -> ICU/platform pack band defaults and API staging.
- `sdk-ohos` owns the installed host ICU layout and shell profile selection.

## Current mapping

| API range | Platform pack band | ICU release | ICU / data |
| --- | --- | --- | --- |
| 20.0-22.0 (API 11-22 family) | `Microsoft.OpenHarmony.Ref.20.0` / `Runtime.20.0` | `OpenHarmony-v6.0.0.1-Release` | 72.1 / `icudt72l.dat` |
| 23.0-26.0 (API >=23) | `Microsoft.OpenHarmony.Ref.26.0` / `Runtime.26.0` | `OpenHarmony-v6.1-Release` | 74.2 / `icudt74l.dat` |

The boundary is API 23: API `< 23` uses ICU 72.1; API `>= 23` uses ICU 74.2.
The minimum supported API floor remains 20 (`60000020`) unless that policy is
deliberately changed and validated with the resource compiler/tests.

### x86_64 ICU bundling (API 23+)

`arm64-v8a` HAPs keep the historical asset layout under
`packs/Microsoft.OpenHarmony.Sdk/<sdk-pack>/icu/<release>/` (manifest, two
system ICU libraries and the data file). `x86_64` HAPs use an ABI-specific
subdirectory under the same release:

```text
packs/Microsoft.OpenHarmony.Sdk/<sdk-pack>/icu/OpenHarmony-v6.1-Release/x86_64/
  manifest.txt
  libhmicuuc.z.so
  libhmicui18n.z.so
  libicudata.so.74
  icudt74l.dat
```

The three x86_64 libraries are OpenHarmony-style shared libraries built from
upstream ICU 74.2 by `runtime-ohos/scripts/build-ohos-icu-shared.sh` (patched
`SONAME`/`NEEDED`; `libc++_shared.so` comes from the SDK/HAP staging) and the
data file is the standard OpenHarmony 6.1 `icudt74l.dat`. The x86_64 manifest
records ELF class/machine `2/62`; `OpenHarmony.Icu.targets` selects the
subdirectory from `OpenHarmonyAbi`, rejects x86_64 API `< 23`, verifies the
manifest machine matches the ABI, and stages all three libraries into
`libs/x86_64/` plus the data into `resources/rawfile/icu/`. This is also a
KaihongOS compatibility requirement: the official KaihongOS 6.1.2.00 x86
system image ships `/system/lib64/platformsdk/libhmicui18n.z.so` missing 17
PAL-required ICU APIs (`ucol_open/closeElements`, `ucol_next/previous/getOffset/
getVersion`, `udatpg_*`, all `usearch_*`), so the HAP must carry the complete
OpenHarmony-style libraries in its signed `libs/x86_64/` instead of relying on
the vendor system pair.

`scripts/sync-icu-assets.sh` reads x86_64 sources from
`ICU_X64_ASSET_ROOT/<release>/x86_64/` (defaults to `ICU_ASSET_ROOT`) and data
from `<release>/icudt74l.dat`; pass `ICU_REQUIRE_X64=1` to fail closed when the
x64 assets are absent (the `.github/workflows/ohos-workload-bundle.yml` inputs
`icu_x64_asset_url`/`icu_x64_asset_sha256` materialize them for bundle builds).
The checked-in x86_64 manifests pin the hashes for SDK packs `1.0.3`, `1.0.9` and
`1.0.10`; binaries remain untracked and are materialized by the sync script.

## Adding a new ICU major band

1. Add the new validated ICU assets under
   `packs/Microsoft.OpenHarmony.Sdk/<sdk-pack>/icu/<release>/` with
   `libhmicuuc.z.so`, `libhmicui18n.z.so`, the `icudt*.dat` file and its
   `manifest.txt` (x86_64 uses `<release>/x86_64/` with the extra
   `libicudata.so.74`). Update the job lists in `scripts/sync-icu-assets.sh` and
   refresh the manifest with `ICU_ASSET_ROOT=... sh scripts/sync-icu-assets.sh`
   (and `ICU_X64_ASSET_ROOT=... ICU_REQUIRE_X64=1` when validating x86_64).
2. Update `packs/Microsoft.OpenHarmony.Sdk/1.0.3/targets/OpenHarmony.Icu.targets`:
   add the newer band condition before the older conditions in
   `_OpenHarmonyIcuBand`, map it in `_OpenHarmonyIcuExpectedRelease`, and extend
   the mismatch error text. Keep the shared boundary in
   `OpenHarmony.ApiBands.props` as the single source for API parsing.
3. Add the release to `REQUIRED_RELEASES` in
   `sdk-ohos/eng/ohos-install/build/sdk-icu-layout.py`.
4. Update the SDK shell selectors in `dotnet-ohos`, `install-dotnet-runtime.sh`
   and the embedded profile in `postinstall.sh` / `install-dotnet-ohos.sh`:
   add the next API threshold, and keep the generic `icu/*` directory scan and
   `icudt*.dat` detection intact so new release/data names need no hard-coded
   fallback lists.
5. Update the ICU asset bundle release (`workload-icu-assets-*`) and its pinned
   URL/SHA in `.github/workflows/ohos-workload-bundle.yml`; artifacts under
   `icu/<release>/` are not tracked in git.
6. Update `scripts/selftest-icu-assets.sh`, `scripts/selftest-p1-contracts.sh`
   and `eng/ohos-install/tests/test-sdk-icu-assets.sh` with the new release/data
   files and boundary API values.

## Adding a new API level

1. In `OpenHarmony.PlatformItems.targets`, add the new
   `SdkSupportedTargetPlatformVersion` item.
2. Decide its platform pack band:
   - If it reuses an existing band, extend the band condition in
     `OpenHarmony.PlatformItems.targets` and its version/pack ID mapping.
   - If it needs a new platform ref/runtime pack, add the pack IDs to the
     workload manifests, `scripts/prepare-packs.sh`,
     `scripts/prepare-servicing-packs.sh`, `scripts/generate-bundled-versions.sh`
     and `OpenHarmony.BundledVersions.in.targets`/`.targets`; also add the
     cut-kit known-payload row if the pack has binary payload.
3. Update `OpenHarmony.Hap.targets` defaults if the new API needs a new
   platform profile: module `minAPIVersion`/`targetAPIVersion`, release type,
   `compileSdkType`/`compileSdkVersion` and any numeric version encoding.
4. If the minimum supported API rises, update `OpenHarmony.MinApi.targets`
   validation/messages and the resource-index tests.
5. Extend the workload, SDK and HAP selftests with the new
   `TargetPlatformVersion`, pack mapping and HAP default assertions. Update
   `README.md`, `docs/openharmony-hap-packaging.md` and the current ledger.
6. Repack and publish a new workload bundle version, update
   `sdk-ohos/eng/ohos-install/versions.env` (`WORKLOAD_BUNDLE_VERSION` /
   `WORKLOAD_BUNDLE_SHA256`), then run the full SDK build validation
   (`ohos-full-build.yml`) and the device ICU probe for each affected API band.

## Runtime validation

Run the runtime ICU loader/device probe against the new assets before shipping:
versioned symbol probing in `System.Globalization.Native/pal_icushim.c` already
supports the 72/74 style suffixes and generic ICU fallback, including
`DOTNET_ICU_VERSION_OVERRIDE`. Only change runtime if library names, symbol
versioning or NDK contracts change; follow the upstream review rules for any
runtime PR.

## Required checks

- workload: `selftest-icu-assets.sh` (both `SDK_BAND`s, arm64+x64),
  `selftest-p1-contracts.sh` (M1c x86_64 selection/staging/ABI checks),
  `selftest-packs.sh`, `selftest-hap-targets.sh`
- x64 container runtime probe: `runtime-ohos/.github/workflows/ohos-x64-feasibility.yml`
  validates the bundled ICU 74.2 shared libraries against the x64 runtime pack
  (run `51731667021` PASS with the upstream-built pair).
- SDK: `test-sdk-icu-assets.sh`, `test-clean-machine-plan.sh`
- full build: `ohos-full-build.yml` with `sdk-artifact: PASS` and OpenSSL check
- device: `test/icu-probe/run-device.sh` for the added or changed API band
- keep old release buckets immutable; new release tags use `-openharmony`
