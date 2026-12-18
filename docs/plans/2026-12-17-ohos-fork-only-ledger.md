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
- `WorkloadDependencies.json` keeps the toolchain-specific `ohossdk` dependency key (custom
  dependency keys are the schema extension point, like `androidsdk`/`jdk` or `sdk`/`xcode`;
  `sdk` is not reserved). `scripts/selftest-p1-contracts.sh` pins the `workload.version` to the
  manifest, requires `ohossdk.version`/`recommendedVersion`, rejects `description` and verifies
  the key stays `ohossdk`. StaticOpenSSL validation now maps `OpenHarmonyStaticCryptoArchive`
  independently of `OpenHarmonyStaticOpenSslDir`, reports the missing Dir/archive separately, and
  honors an explicit `OpenHarmonyStaticOpenSsl=false` over stale paths.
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
