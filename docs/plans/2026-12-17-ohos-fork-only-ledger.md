# ohos-workload fork-only ledger (2026-12-17)

See runtime-ohos `docs/plans/2026-12-17-ohos-fork-only-ledger.md` for the consolidated table.
All workload items are platform-layer capabilities (host contract, HAP packaging/signing, ICU
transport/staging, templates, test host, SDK normalization targets) and stay out of upstream
runtime/sdk generic code (dotnet/sdk#56732/#56733; NativeAOT gate dotnet/runtime#137243).

Exit conditions:
- Move the workload packs/feed to OpenHarmony organization ownership when published there.
- Replace pack-local ICU assets with the official ICU transport package when available, keeping
  the version/ELF/SHA-256 manifest checks.
- Remove the legacy `OpenHarmonyStaticOpenSsl*` property aliases after consumers migrate to
  `StaticOpenSslLinking` + `StaticOpenSslCryptoArchive`/`StaticSslLibs`.
- Remove the `NativeAotSupported=false` gate after upstream NativeAOT runtime packs publish
  (dotnet/runtime#137243).
