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
- Real-target no-compat probe is prepared; execution is blocked until `hdc list targets`
  reconnects (the local hdc server cannot restart due to HDC key/HUKS state). Prior target HAP
  evidence used the released coreclr plus compat `.74` aliases.
