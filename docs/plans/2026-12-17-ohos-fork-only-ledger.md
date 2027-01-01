# ohos-workload fork-only ledger (2026-12-17)

See runtime-ohos `docs/plans/2026-12-17-ohos-fork-only-ledger.md` for the consolidated table.
All workload items are platform-layer capabilities (host contract, HAP packaging/signing, ICU
transport/staging, templates, test host, SDK normalization targets) and stay out of upstream
runtime/sdk generic code (dotnet/sdk#56732/#56733; NativeAOT gate dotnet/runtime#137243).

## ICU assets and device gate

- `scripts/sync-icu-assets.sh` materializes/validates `libhmicuuc.z.so`, `libhmicui18n.z.so`
  and the matching `icudt*.dat` for both API bands and now derives the target
  `Microsoft.OpenHarmony.Sdk` pack version from the workload manifest instead of a hard-coded
  `1.0.3` default. SHA-256, size and ELF64 AArch64 metadata stay pinned in the tracked
  `manifest.txt` files.
- `scripts/selftest-icu-assets.sh` is the offline regression gate (7 checks; wired into
  `.github/workflows/ohos-workload-selftest.yml`).
- SDK distribution consumes the pinned workload bundle via
  `sdk-ohos/eng/ohos-install/build/sdk-icu-layout.py`; the workload keeps asset ownership and
  the SDK keeps host installation/profile selection.
- `test/icu-probe/run-device.sh` publishes/signs/runs the no-compat ICU probe HAP for API 20 and
  26, validating that the HAP carries only the manifest-staged ICU libraries/data and asserting
  full culture/date/number/currency/casing/normalization/IDN output plus host
  `invariant=0 icu=1 data=app`.
- `WorkloadDependencies.json` uses the toolchain dependency key `openharmonysdk` (renamed from
  `ohossdk` to follow the full `OpenHarmony` platform identity and the upstream `androidsdk`
  naming precedent; the repacked `workload-1.0.14`/`1.0.15` bundles (2026-12-18) now carry
  `openharmonysdk`). `scripts/selftest-p1-contracts.sh` pins the `workload.version` to the
  manifest, requires `openharmonysdk.version`/`recommendedVersion`, rejects `description`, rejects
  the old `ohossdk` key and verifies the key stays `openharmonysdk`. StaticOpenSSL validation now
  maps `OpenHarmonyStaticCryptoArchive` independently of `OpenHarmonyStaticOpenSslDir`, reports
  the missing Dir/archive separately, and honors an explicit `OpenHarmonyStaticOpenSsl=false` over
  stale paths.
- MTP device test host implemented (`src/Microsoft.OpenHarmony.Testing.Protocol`,
  `src/Microsoft.OpenHarmony.TestHost.Device`, `src/Microsoft.OpenHarmony.Testing.Xunit.V3`,
  updated `src/Microsoft.OpenHarmony.TestHost`, `OpenHarmony.Testing.targets`, generated device
  entry point template): device-side loopback TCP server + xunit-v3 adapter, host-side MTP
  framework bridge over `hdc fport`, API/arch validation, lease, install/start/cleanup and a real
  `dotnet test` run on the API 26 device (`total: 2, succeeded: 2`). xunit-v2 device adapter is
  not shipped (rejected with an actionable error); device test port fixed at 27183; the test HAP
  still requires a prior `dotnet publish` (manifest written after publish).

Exit conditions:

- Move the workload packs/feed to OpenHarmony organization ownership when published there.
- Replace pack-local ICU assets with the official ICU transport package when available, keeping
  the version/ELF/SHA-256 manifest checks and SDK host layout validation.
- Remove the legacy `OpenHarmonyStaticOpenSsl*` property aliases after consumers migrate to
  `StaticOpenSslLinking` + `StaticOpenSslCryptoArchive`/`StaticSslLibs`; 11.x stays static
  OpenSSL 3.5.10 LTS + `OPENSSL_PIC` per runtime
  `docs/plans/2026-12-17-ohos-openssl-boundary-decision.md`.
- Remove the `NativeAotSupported=false` gate after upstream NativeAOT runtime packs publish
  (dotnet/runtime#137243).

## Local validation (2026-12-17)

- `selftest-icu-assets.sh`: 7 checks pass on all three lines.
- Existing host/contract suites: `selftest-host-environment.sh` (12), `selftest-host-icu.sh` (9),
  `selftest-nativeaot-wiring.sh` (31), `selftest-p1-contracts.sh` (62), `selftest-packs.sh` (30)
  and make-kit suites pass after the ICU changes.
- Real-target no-compat probe passed on API 26 (HarmonyOS 7.0.0.130): `test/icu-probe/run-device.sh
  --api 26` installed/launched HAP `03619c1e...` with the rebuilt coreclr/glib and clean ICU
  74.2 assets (no compat aliases), producing
  `GLOBPROBE ... invariant=False cultures=860 ... idn=xn--mnchen-3ya.example` and
  `ICU probe API 26 OK`. An ICU 72.1-only asset HAP (`25bf13b5...`, `icudt72l.dat`) also passed
  on the same device with `cultures=819` and full globalization output. API 20-target HAP
  installs are rejected by the API 26 device (`code:9568297`), so a physical API 20 device is
  still required for that axis. The probe script supports custom shell ABC and Huawei signing
  for this device (`SIGN_MODE=huawei`, `OPENHARMONY_ARKTS_MODULES_ABC`, `OPENHARMONY_ICU_ASSET_DIR`).
  See runtime `docs/plans/2026-12-17-ohos-target-icu-e2e.md`.

## Closeout validation (2026-12-18)

- Refreshed workload bundles published with ICU assets and mirrored:
  - dev `workload-1.0.14` (`openharmony-workload-1.0.14.tar.gz`, SHA-256
    `f6fd9c982c44a2f9984a236ae0c59b4bd699cd080a240c842c83d6c98a5eadd4`) on
    `sdk-ohos` and `ohos-workload`;
  - r8 `workload-1.0.15` (`openharmony-workload-1.0.15.tar.gz`, SHA-256
    `598727fa095e526582ea10ba0efd4ab48d888cdba3603bbb4e22a10a870758ce`) on
    `sdk-ohos` and `ohos-workload`, and `workload-latest` refreshed to 1.0.15.
  Both bundles were built with `prepare-servicing-packs.sh` (Sdk pack 1.0.4,
  runtime 11.0.1) and verified to carry the 6 ICU binary/data entries, the
  prebuilt host, the device/MTP test host and the updated templates/targets.
  The ICU asset tarball is published as `workload-icu-assets-1` on `sdk-ohos`
  (SHA-256 `68587edf23be342038698cb37aa7b76216e5869e43b51fc6d980b3498b4d8836`);
  `ohos-workload-bundle.yml` downloads/verifies it, fails closed without it,
  and can mirror the resulting release to `sdk-ohos`.
- `selftest-icu-assets.sh` 7/7, `selftest-nativeaot-wiring.sh` 41/41,
  `selftest-p1-contracts.sh` 71/71 (M4 includes the new device-host checks; M5 asserts the packed HAP carries ICU assets + payload marker) on
  all three workload lines; `selftest-packs.sh` 30/30, `selftest-tasks.sh`
  9 checks (221 task checks, 0 failed), `selftest-hap-targets.sh` 138/0
  (1 device-only skip), `selftest-host-icu.sh` 9/9,
  `selftest-host-environment.sh` 12/12.
- Real MTP `dotnet test` validation on API 26 (`HAD-W32`, HarmonyOS 7.0.0.130):
  a two-test xunit-v3 test project (`demo.example.com`, Huawei-signed) was
  published and run with `dotnet test -c Release --no-build -v:n`; the proxy
  installed the HAP, forwarded port 27183, ran both tests on device and
  reported `total: 2, failed: 0, succeeded: 2` (the direct proxy console run
  also passed 2/2). The 11.0.2 bundle remains blocked on the official .NET
  11.0.2 runtime/aspnetcore packs; no 11.0.2 bundle was published.
- SDK full-build validation run `50200969199` (dispatched by the SDK repo for
  r8) completed successfully with the pinned `workload-1.0.15` bundle; its SDK
  artifact gate (`verify-sdk-artifact.sh`) passed. The preceding run
  `50193829502` reached the SDK stage and exposed the signed-ICU manifest drift
  (fixed in sdk-ohos by `sdk-icu-layout.py refresh-signed` after pre-signing).

- Intermediate API support (2026-12-18): added `TargetPlatformVersion` 21.0-25.0 (supported range 20.0-26.0). API 20-22 map to the 20.0 platform pack band and ICU 72.1 (`OpenHarmony-v6.0.0.1-Release`); API 23+ map to the 26.0 platform pack band and ICU 74.2 (`OpenHarmony-v6.1-Release`). ICU/platform/HAP band checks now use the API 23 boundary instead of `TargetPlatformVersion == '20.0'`.

- Extensibility cleanup (2026-12-18): API-level parsing and the API 23 boundary moved to shared `targets/OpenHarmony.ApiBands.props`; ICU band selection is expressed as ordered `_OpenHarmonyIcuBand`/expected-release mapping, and the SDK shell profiles now scan `icu/*` / `icudt*.dat` generically. Added `docs/openharmony-api-icu-extension.md` as the maintenance checklist for future API/ICU upgrades.

- Repacked workload bundles (2026-12-18): `workload-1.0.14` now SHA-256
  `f6fd9c982c44a2f9984a236ae0c59b4bd699cd080a240c842c83d6c98a5eadd4` and `workload-1.0.15` now SHA-256 `598727fa095e526582ea10ba0efd4ab48d888cdba3603bbb4e22a10a870758ce`, mirrored to
  `ohos-workload` and `sdk-ohos`, with `workload-latest` refreshed to the rebuilt
  1.0.15. Built from the updated source with the `openharmonysdk` dependency key,
  API 20-26 support and API 23 ICU/platform band boundary, shared API band props,
  generic ICU profile lookup, and the extension guide.

- Test project/framework upgrade (2026-12-18): upgraded the device test template,
  the xunit-v3 adapter and `test/msbuild-gate/hello-test` to xUnit v3 4.0.4, and
  the host test proxy to Microsoft.Testing.Platform 2.5.3 (MTP v2); adapted the
  adapter to the xunit 4 `XunitTestAssembly` constructor and refreshed the
  committed SDK pack tools/template payload. Validation: the msbuild-gate app +
  MTP v2 `hello-test` run passed 2/2, the API 26 device (`HAD-W32`) ran an xUnit
  v3 4.0.4 test HAP through the MTP 2.5.3 proxy (`total: 2, failed: 0,
  succeeded: 2`), and the workload selftests (`selftest-p1-contracts.sh` 119/119
  on all three lines, `lint-packs.sh`, and `selftest-packs.sh` 30/30 on dev)
  passed; prep/r4 still only fail the pre-existing T9 11.0.2 AspNetCore
  mirror-pin check, unchanged by this work.

- CI contract closeout (2026-12-18): fixed the offline selftest on glibc runners by defining
  `_GNU_SOURCE` in `src/OpenHarmonyHost/host_icu.c` (for `dladdr`/`Dl_info`), synced the
  `1.0.0-preview.28` shell sources/abc/provenance with `preview.24` for the four-pack byte
  identity contract, updated the A7 native launch-guard path count to 8 (the sandbox
  environment failure path), and advanced `ridgraph-sync` to sdk-ohos
  `7c2fa259f18996c5cf3863b794c7ab5731b09ad7` (independent RID graph `9e44b8fa...`).
  Validation: `selftest-host-icu.sh` 9/9, `selftest-ridgraph.sh` 20/20,
  `selftest-build-arkts-shell.sh` 220/0 and the full interaction suite
  (`checks=826 total=829 floor=809 assert=True`, frame/a11y perf within budget) pass;
  `ohos-workload-selftest`, `interaction-regression`, `ridgraph-sync`,
  `host-export-contract`, `pixel-regression`, `p0-gate` and `markdownlint` are green on
  master and the branch aliases.
- Second workload bundle refresh (2026-12-18): repacked and republished
  `workload-1.0.14` (SHA-256
  `7ab6509383d7a674136fb34907c776a0c1113fca13a63deae6e83a62a56a613b`) and
  `workload-1.0.15` (SHA-256
  `dffe64364074f5c8e65226e7052b8d634bbd995e698e4be87f4a782c61ecb113`) on `ohos-workload`
  and `sdk-ohos`, with `workload-latest` refreshed to 1.0.15. The bundles carry the xUnit
  v3 4.0.4 / MTP 2.5.3 test host, adapter and `ohostest` template, the synced preview.28
  shell/abc templates, the rebuilt host library (`b84f3180ca21...`), and the API 20-26 /
  API 23 ICU band support; `sdk-ohos` dev/r8 pins were refreshed and validated
  (`test-sdk-icu-assets.sh` 57/57, `test-clean-machine-plan.sh` OK).

- Full-build validation (2026-12-18): `sdk-ohos` run `50229413714` on
  `release/ohos-11.0.101-r8` (`runtime_ref=release/ohos-11.0.1`,
  `aspnetcore_ref=release/ohos-11.0.1`, `skip_sdk=false`, `upload_release=false`) completed
  **success** using the repacked `workload-1.0.15` pin
  (`dffe64364074f5c8e65226e7052b8d634bbd995e698e4be87f4a782c61ecb113`). The OpenSSL runtime
  check and SDK ICU/invariant artifact gate passed (`sdk-artifact: PASS`); artifact
  `ohos-build-openharmony-arm64-50229413714` (528,358,256 bytes, SHA-256
  `841f64e6393e7282f58154b974b7e1494a2284cac6449f05ceea4d3f788faf54`) was uploaded. The
  earlier run `50200969199` had used the pre-repack 1.0.15 artifact.
- API 22 host dlsym backport (2026-12-31): cherry-picked `2102b2b` as `de51784` on
  `prep/11.0.102`; `host_napi.cpp` resolves
  `OH_ArkUI_NativeModule_GetNativeAccessibilityProvider` via dlsym and degrades only
  the custom-node a11y provider on API 22; `host-deps.conf` + `verify-kit.sh` embedded
  policy deny direct imports; `scripts/check-host-api22.sh` + `prepare-servicing-packs.sh`
  / `pack-workload-bundle.sh` guards fail closed on a stale host. Rebuilt host:
  392,016 B / sha256 `9680fd0d0e6d3da143e325b36d36bc2164a3134ddff39acf63a9cb71cfc54ffe`,
  all 167 exports, self-signed. Pinned archive `workload-host-11.0.2`
  (`openharmony-host-11.0.2-arm64.tar.gz`, sha256
  `55f525cf86a41cfcc68aa362526004376f90942ed6c1fc7c58ed5960cd07e751`) is now the
  workflow default host source. Verified rebuilt host + 11.0.2 shell abc on API 22
  (`DEL-AL20`, `canvas presented`, PID alive, present 479 ms) and selftests
  (verify-kit 135/135, host-environment 12/12, host-icu 9/9, host-a11y-table 14/14,
  host-export 167/167). Bundle 1.0.8 remains awaiting official 11.0.2 packs.

## Cloud API 20/23 device validation (2026-12-31)

- The release gate accepts a cloud physical device with AGC Cloud Debug logs/screenshots and
  signed HAP SHA-256 hashes as physical-device validation. AGC Cloud Debugging on API 20/23
  physical devices with registered `mauidemo.dotnet.springmin.com` debug-signed HAPs passed
  HostApp AOT product smoke+benchmark (`image/maps/blazor/draw` all true, PlatformImage benchmark
  `overall=ok`), ICU 72.1/74.2 (`cultures=819`/`860`), TZDIR (`Europe/Berlin` offsets, 419 zones),
  trust/TLS `app`/`both` (API 23 `both` uses `/system/etc/security/certificates` and public HTTPS
  returned 200; API 20 image has no app-visible system CA directory so `both` degrades to app CA),
  and L7 baseline vs in-tree R2R (181/246 vs 101/246; Main→present medians 451.0→459.5 ms +1.9%
  API 20 and 501.0→506.5 ms +1.1% API 23, all `canvas presented`, within 5%).
- Evidence: runtime-ohos `docs/plans/2026-12-31-ohos-api20-api23-device-results.md`; archive
  `runtime-ohos/artifacts/evidence/cloud-api20-api23-20261231/cloud-api20-api23-evidence-20261231.tar.gz`
  (SHA-256 `c87414bab10c5175b350e8faaddea6c526ba2e1ef7048d1dee49d8fcbf55591d`), with
  `haps-final.json`, `SIGNED-HAPS.sha256` and the 12 final signed HAPs preserved under `haps/`.
  Ten old/failed cloud test cards were removed and the 12 final cards retained; all sessions were
  released (remaining quota 339 minutes).
- Bundle 1.0.8 still awaits official 11.0.2 runtime/aspnetcore packs (expected 2027-01-12; tags
  `v11.0.2`/`v11.0.102`/`v11.0.2-openharmony` returned 404 on 2026-12-31). The pinned host archive
  `workload-host-11.0.2` (`55f525cf...`, host `9680fd0d...`) is unchanged, the bundle must be
  rebuilt/repinned and API 20/23 revalidated after official packs; L7 cleanup gate remains
  unchanged. Extended cloud-untested matrices (Controls UI/Appium, a11y, clipboard, permissions,
  persistence, soak, hello-web) remain unmeasured rather than assumed passed.


## 2027-01-01 staged L7 cleanup (independent branch only)

- Branch `prep/l7-cleanup-11.0.102` removes the fork RID graph mirrors and the pack
  `RuntimeIdentifierGraphPath` overrides (`packs/Microsoft.OpenHarmony.Sdk/*/ridgraph/`,
  `scripts/sync-ridgraph.sh`, `scripts/selftest-ridgraph.sh`,
  `packs/ridgraph-canonical.sha256`, `.github/workflows/ridgraph-sync.yml`,
  `scripts/prepare-packs.sh`/`scripts/preflight.sh`/`scripts/cut-kit.sh` references).
- The workload relies on the installed SDK's bundled portable RID graph (upstream
  `openharmony-*` entries). `scripts/sync-icu-assets.sh` now uses the SDK pack tree as its
  checkout marker instead of the removed RID graph digest.
- This patch is **staged only**: do not merge/apply until official 11.0.2 packs publish and the
  formal 11.0.2 in-tree R2R full build plus API 20/22/23/26/container validation passes.
  Active `prep/11.0.102` and `feature/openharmony-12` branches remain untouched.
