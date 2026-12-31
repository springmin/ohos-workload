# OpenHarmony workload bundle 11.0.2 — runner checklist

**Date:** 2026-12-08
**Updated:** 2026-12-31 (candidate branch `prep/11.0.102` prepared from frozen
`prep/11.0.2`; sdk-ohos candidate `prep/11.0.102` referenced; ICU asset step and
offline selftest evidence recorded; 2026-12-31 AGC cloud physical API 20/23 core
device validation passed and gate policy accepts cloud physical-device evidence;
official 11.0.2 packs still awaited)
**Scope:** build and publish the `openharmony-workload-1.0.8.tar.gz` bundle that
carries the 11.0.2 runtime/ASP.NET Core packs and the Sdk pack 1.0.4.

This is the release step that runs **after** the runtime/ASP.NET Core 11.0.2
packs exist. It runs on a GitHub-hosted `ubuntu-latest` runner (Linux x64); the
OHOS device is only used for the final device gates.

## 0. Prerequisites

- `runtime-ohos` `release/ohos-11.0.2` pushed (`b8fcf6bace5` or later).
- `aspnetcore-ohos` `release/ohos-11.0.2` pushed (`2118847042` or later).
- `ohos-workload` `prep/11.0.102` pushed (candidate branch from frozen
  `prep/11.0.2`; prepared manifest 1.0.8, Sdk pack 1.0.4, runtime/aspnetcore
  11.0.2).
- `sdk-ohos` `prep/11.0.102` pushed (`RT_VERSION=11.0.2`,
  `WORKLOAD_RUNTIME_VERSION=11.0.2`, with the CVE-rehearsal fixes and candidate
  dispatch defaults) for the runtime/aspnetcore pack build. Frozen
  `sdk-ohos release/ohos-11.0.102` remains untouched until official packs.
- `sdk-ohos` `release/ohos-11.0.102` pushed for the SDK redist (upstream pairs
  11.0.2 with SDK 11.0.102; the branch tracks `dotnet/sdk release/11.0.1xx`).
- Runtime/ASP.NET Core 11.0.2 releases exist **under the exact tag
  `v11.0.2-openharmony`**:
  - `springmin/runtime-ohos` release `v11.0.2-openharmony` with
    `Microsoft.NETCore.App.Runtime.openharmony-arm64.11.0.2.nupkg`
  - `springmin/aspnetcore-ohos` release `v11.0.2-openharmony` with
    `Microsoft.AspNetCore.App.Runtime.openharmony-arm64.11.0.2.nupkg`
  - The historical 11.0.1 runtime tag `v11.0.1-openharmony-r2` is not the
    convention; `prepare-servicing-packs.sh` hardcodes
    `v${NEW_RUNTIME_VERSION}-openharmony`, and `ohos-full-build` publishes
    `v$RT_VERSION-openharmony`. Do not reuse the 11.0.1 tag for 11.0.2.

`ohos-workload/scripts/prepare-servicing-packs.sh` downloads exactly those two
assets from those URLs. If the 11.0.2 packs are only workflow artifacts, upload
them to the two releases first (or run `ohos-full-build` with
`upload_release=true` and an `OHOS_RELEASE_TOKEN` that can write to both repos).

## 1. Build the runtime and ASP.NET Core 11.0.2 packs

In `springmin/sdk-ohos` → Actions → **ohos-full-build** → Run workflow:

| Input | Value |
|---|---|
| Branch | `prep/11.0.102` |
| `runtime_ref` | `release/ohos-11.0.2` |
| `aspnetcore_ref` | `release/ohos-11.0.2` |
| `sdk_ref` | `prep/11.0.102` for the pack-only run; `release/ohos-11.0.102` for the SDK redist |
| `buildid` | `20261208.1` |
| `rid` | `openharmony-arm64` |
| `skip_sdk` | `true` for the pack/validation run; `false` for the SDK redist |
| `upload_release` | `true` only if `OHOS_RELEASE_TOKEN` is configured; otherwise `false` and upload the artifacts manually |
| `sdk_release_tag` | empty for the pack-only run; for the SDK redist use `v11.0.102-openharmony` (`-rN` only if that release already exists) |
| `in_tree_r2r` | `false` |
| `publish_aot_mirror` | `false` |
| `crossgen2_version` | empty |
| `aspnetcore_prerelease_iteration` / `sdk_prerelease_iteration` | empty |
| `*_sha256` | empty |

The workflow runs on `ubuntu-24.04`, applies the R2R/signing steps, and uploads
the runtime/ASP.NET Core nupkgs and tarballs. Check the artifact (or the
`-openharmony` releases) for the two nupkgs listed in section 0 before continuing.

For the 11.0.2 runtime/ASP.NET Core release use `skip_sdk=true`,
`upload_release=true`: the publish step now skips the SDK redist when no
`dotnet-sdk-*` tarball exists.

The packaging path can be rehearsed before the official 11.0.2 packs with
`ohos-sdk-pack-selftest` (default branch workflow): it builds the 11.0.102
redist from the published 11.0.1 Host/Runtime/Ref/AspNetCore feed. Run
`47994734101` passed the MSBuild/Roslyn pipe patch (17 DLLs), the static
OpenSSL 3.6.5 shim check, signed 27 ELF and produced
`dotnet-sdk-11.0.102-openharmony-arm64.tar.gz`.

The installer (`install-dotnet-ohos.sh`) now runs the workload step from the
SDK root, so a repo cwd with a different `global.json` no longer breaks it
(fix `876b59b111`). The same tarball was installed on the OHOS device (scratch
release `sdk-selftest-11.0.102`): SDK 11.0.102, runtime 11.0.1, workload 1.0.6 packs;
it built and ran a `net11.0-openharmony26.0` app with 0 warnings. Device-side
`dotnet build` works. `dotnet test` uses xUnit v3/MTP
(`scripts/run-ohos-tests.sh`); VSTest's testhost path is not usable on OHOS
(see `sdk-ohos/docs/plans/2026-12-08-msbuild-openharmony-support.md`).

For the upstream-consistent SDK redist, run with `sdk_ref=release/ohos-11.0.102`,
`skip_sdk=false`, `upload_release=true` and
`sdk_release_tag=v11.0.102-openharmony`. Upstream versions 11.0.2 as SDK
11.0.102 on `release/11.0.1xx` (the patch digit increments on the same band
branch). `sdk-ohos prep/11.0.102` is the non-frozen 11.0.2 candidate branch;
the older divergent `prep/11.0.2` branch must not be used. The publish step
fails closed if the tarball is not 11.0.102.

## 2. Build the workload bundle

In `springmin/ohos-workload` → Actions → **ohos-workload-bundle** → Run workflow:

| Input | Value |
|---|---|
| Branch | `prep/11.0.102` |
| `workload_version` | `1.0.8` |
| `sdk_pack_version` | `1.0.4` |
| `old_sdk_pack` | `1.0.3` |
| `internal_pack_version` | `1.0.0` |
| `runtime_version` | `11.0.2` |
| `release_tag` | empty for a validation artifact, or a release tag (see below) |

What the workflow does:

1. Downloads the GA 1.0.0 bundle from
   `sdk-ohos/releases/download/v11.0.100-openharmony/openharmony-workload-1.0.0.tar.gz`
   and extracts the Ref/Runtime 1.0.0 packs.
2. Copies the repo's `packs/Microsoft.OpenHarmony.Sdk/1.0.3` to
   `packs/Microsoft.OpenHarmony.Sdk/1.0.4`.
3. Downloads the two 11.0.2 runtime/ASP.NET Core nupkgs from the `v11.0.2-openharmony`
   releases.
4. Patches `OpenHarmony.PlatformItems.targets` (idempotent for the 11.0.2
   tokens) and the workload manifest.
5. Downloads the pinned ICU asset tarball (`workload-icu-assets-1`, SHA-256
   `68587edf...b4d8836`), verifies it, and materializes the ICU assets with
   `scripts/sync-icu-assets.sh` before packing.
6. Produces `dist/openharmony-workload-1.0.8.tar.gz` and `dist/SHA256SUMS`.

`release_tag` publishes the tarball + `SHA256SUMS` to the **ohos-workload**
repo. The SDK installer (`sdk-ohos/eng/ohos-install/install-dotnet-ohos.sh`)
looks for the bundle in the **sdk-ohos** repo:

```text
https://github.com/springmin/sdk-ohos/releases/download/workload-1.0.8/openharmony-workload-1.0.8.tar.gz
```

So either:

- run the workflow with `release_tag` empty, download the artifact, and mirror
  it to `sdk-ohos` (recommended for the first release), or
- run it with a tag in `ohos-workload`, then mirror/upload the same bytes to
  `sdk-ohos` release `workload-1.0.8`.

Mirror commands (needs a token with `contents: write` on `sdk-ohos`):

```bash
gh release create workload-1.0.8 --repo springmin/sdk-ohos \
  --title "OpenHarmony workload 1.0.8 (11.0.2)" \
  --notes "Sdk pack 1.0.4; runtime/aspnetcore 11.0.2; built from ohos-workload prep/11.0.102."
gh release upload workload-1.0.8 --repo springmin/sdk-ohos \
  openharmony-workload-1.0.8.tar.gz SHA256SUMS
```

## 3. Pin the bundle in the SDK installer

In `sdk-ohos` `prep/11.0.102`, update
`eng/ohos-install/versions.env`:

```bash
WORKLOAD_BUNDLE_VERSION=1.0.8
WORKLOAD_BUNDLE_SHA256=<the sha256 line for openharmony-workload-1.0.8.tar.gz>
WORKLOAD_RUNTIME_VERSION=11.0.2
```

`WORKLOAD_BUNDLE_VERSION` is the **bundle/manifest asset version** (1.0.8), not
the Sdk pack version (1.0.4). Commit and push. The installer verifies the
tarball against `WORKLOAD_BUNDLE_SHA256`; an unpinned bundle is refused unless
`ALLOW_UNVERIFIED=1`.

## 4. Update the workload repo manifest (already in the branch)

`ohos-workload` `prep/11.0.102` (from frozen `prep/11.0.2`) has:

- `WorkloadManifest.json` checked-in version `1.0.7`; the workflow rewrites it
  to `1.0.8` via `prepare-servicing-packs.sh` (`NEW_WORKLOAD_VERSION=1.0.8`)
- `Microsoft.OpenHarmony.Sdk` version target `1.0.4` (source pack `1.0.3`
  is present in the checkout)
- `Microsoft.NETCore.App.Runtime.openharmony-arm64` = `11.0.2`
- `Microsoft.AspNetCore.App.Runtime.openharmony-arm64` = `11.0.2`
- `OpenHarmony.PlatformItems.targets` `Default/LatestRuntimeFrameworkVersion`
  = `11.0.2`; `TargetingPackVersion` remains the published `11.0.0` ref.

The 1.0.4 Sdk pack is generated by the workflow from 1.0.3; do not commit a
generated `packs/Microsoft.OpenHarmony.Sdk/1.0.4` directory.

## 4b. Local validation fallback (no 11.0.2 releases yet)

For a validation bundle built from local artifacts, skip the release downloads:

```bash
export NEW_WORKLOAD_VERSION=1.0.8
export NEW_SDK_PACK=1.0.4
export OLD_SDK_PACK=1.0.3
export OLD_INTERNAL_VERSION=1.0.0
export NEW_INTERNAL_PACK=1.0.0
export NEW_RUNTIME_VERSION=11.0.2
export RUNTIME_NUPKG=/path/to/Microsoft.NETCore.App.Runtime.openharmony-arm64.11.0.2.nupkg
export ASPNETCORE_NUPKG=/path/to/Microsoft.AspNetCore.App.Runtime.openharmony-arm64.11.0.2.nupkg
sh scripts/prepare-servicing-packs.sh
sh scripts/pack-workload-bundle.sh dist
```

The script then uses the local nupkgs instead of the `v11.0.2-openharmony`
releases. This still downloads the GA 1.0.0 bundle for the Ref/Runtime 1.0.0
packs; pre-place `.ga-workload-1.0.0.tar.gz` to make it fully offline.

The 1.0.4 Sdk pack also needs `hosts/arm64-v8a/libopenharmonyhost.so`. That
binary is gitignored, so a clean checkout does not carry it and a bundle built
without it installs fine but every HAP build stops with

```text
error : Missing libopenharmonyhost.so in the platform SDK pack
```

`prepare-servicing-packs.sh` now seeds the file from the previous published
bundle (`workload-1.0.6`, sha256
`da143c97…`) before copying 1.0.3 to 1.0.4, and fails closed if it is still
missing. Set `PREVIOUS_BUNDLE_URL`/`PREVIOUS_BUNDLE_SHA256` for a different
source. `scripts/build-host.sh` (with `HOST_PACK_VERSION=1.0.4`) is the
regeneration path; it now re-signs an already-signed link output.

## 4c. Release helper

`sdk-ohos/eng/ohos-install/release-11.0.2.sh` automates the mechanical
post-release steps:

```bash
GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh --preflight  # readiness check (runnable now)
GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh          # dry run
GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh --apply  # update bootstrap pins
GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh --dispatch --validation
GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh --verify
```

The candidate branch `sdk-ohos prep/11.0.102` defaults validation dispatch to
workflow ref and `sdk_ref` `prep/11.0.102` (commit `e60834878e`), while the
release shape keeps `sdk_ref=release/ohos-11.0.102`; `WORKFLOW_REF`,
`CANDIDATE_REF`, and `SDK_REF` remain overrideable. Push the pin change first.
Use the `--validation` shape (`skip_sdk=true`, `upload_release=false`) for a
pack-only check, or the default full/upload shape with the repository's
`OHOS_RELEASE_TOKEN` secret for release assets. The script prints the
workload-bundle inputs and the remaining host/ref SHA pins.

## 5. Verify

The 2026-12-09 JIT baseline used SDK 11.0.101 + bundle 1.0.7 (11.0.1
released packs) with the DevEco demo profile for this device. It passed
`/health`, `/`, h2c, TLS+HTTP/2, `/exec`, MVC/Razor/Blazor/SignalR and the
WebSocket echo. The `ohos-aspnetcore-device` workflow now downloads
`msquic-ohos-2.6.4` (sha256 `d0eca6f0…`), builds the demo ArkTS shell, and
runs with `--expect-quic`; JIT run `48226244622` is green (`quic:true`,
`http_version=3`). AOT is gated on `aot-packs-11.0.2`; `runtime-ohos`
`release/ohos-11.0.2` now carries a GSSAPI stub (`a0a870414d6`) so the
NativeAOT pack resolves the `NetSecurityNative_*` entry points.

1. Install the SDK + bundle with `sdk-ohos/eng/ohos-install/install-dotnet-ohos.sh`
   (or unpack the bundle and run `install-ohos-workload.sh`).
2. `dotnet workload list` shows `openharmony`; a `net11.0-openharmony26.0`
   project restores `Microsoft.AspNetCore.App.Runtime.openharmony-arm64`
   11.0.2.
3. Re-run the `ohos-workload-selftest` workflow (script contracts) and the
   `ohos-aspnetcore-device`/`hello-web` device gates for JIT and AOT. The
   `hello-web` gate now includes `/exec` (`Process.Start`), which must return
   `exec-ok|0` and covers the OpenHarmony `pal_process.c` fallback.
4. Confirm `/diagnostics` and the transport matrix (HTTP/1.1, h2c,
   HTTPS/HTTP/2, HTTP/3) still pass with the 11.0.2 runtime pack.

## 6. Release notes

Record:

- bundle version 1.0.8, Sdk pack 1.0.4
- runtime/ASP.NET Core 11.0.2
- the `sdk-ohos` release tag `workload-1.0.8` and SHA256
- the device gate result and the source commits
  (`runtime 7515360be92`/`b8fcf6bace5`, `aspnetcore 2118847042`,
  `ohos-workload` `prep/11.0.102`, `sdk-ohos` `prep/11.0.102`).

## 7. Release-day pin checklist

Order matters; each row is a commit/push before the next dispatch.

| Step | Where | What |
|---|---|---|
| 1 | `sdk-ohos` `release/ohos-11.0.102` | Merge `dotnet/sdk release/11.0.1xx` at `VersionSDKMinorPatch=2` (upstream 11.0.2 SDK sources); keep the branch's ported tooling |
| 2 | same | `GH_TOKEN=... sh eng/ohos-install/release-11.0.2.sh --preflight` (must pass) |
| 3 | same | `--apply` sets `BOOTSTRAP_SDK_VERSION`/`BOOTSTRAP_RUNTIME_VERSION` from the official 11.0.2 metadata; review the backup |
| 4 | same `versions.env` | Before the first dispatch: set `HOST_PACK_DNCENG_DOTNET11_VERSION`/`_SHA256` to the official 11.0.2 dnceng host pack (it must match the `BOOTSTRAP_RUNTIME_VERSION` that `--apply` sets). Keep `HOST_PACK_BRANCH_VERSION`/`REFERENCE_RUNTIME_PACK_VERSION` at rc.1; the 11.0.2 fork packs are the build output. |
| 5 | `release-11.0.2.sh` | `--print-dispatch` check, then `--validation` (workflow ref and sdk_ref=prep/11.0.102, skip_sdk=true, upload_release=false) |
| 6 | `release-11.0.2.sh` | `--dispatch` (sdk_ref=release/ohos-11.0.102, skip_sdk=false, upload_release=true, sdk_release_tag=v11.0.102-openharmony, publish_aot_mirror=true) |
| 7 | `ohos-workload` | Bundle 1.0.8 (Sdk 1.0.4), mirror to `sdk-ohos` release `workload-1.0.8` |
| 8 | `sdk-ohos` | `WORKLOAD_BUNDLE_VERSION=1.0.8` + SHA, `WORKLOAD_RUNTIME_VERSION=11.0.2` |
| 9 | `sdk-ohos` | `release-11.0.2.sh --finalize-sdk` (bumps `SDK_RELEASE_TAG`/`SDK_VERSION`), then `refresh-release-anchors.sh` and update `SDK_TARBALL_SHA256`/`RUNTIME_TARBALL_SHA256`/`SELFSIGN_SHA256` |
| 10 | `sdk-ohos` | Publish `aot-packs-11.0.2`, then run `eng/ohos-install/update-aot-pins-11.0.2.sh` (discovers the ILLink asset, writes the four SHA pins, sets `AOT_PACKS_VERSION=11.0.2`) |
| 11 | device | Re-run the JIT/AOT matrix (Kestrel/MVC/SignalR/Blazor, h2c, TLS/HTTP2, HTTP/3, `/exec`) |

Three constraints the table cannot express:

- Update `HOST_PACK_DNCENG_DOTNET11_VERSION`/`_SHA256` before the first
  dispatch: `--apply` moves `BOOTSTRAP_RUNTIME_VERSION` to 11.0.2, and the
  host-pack install step needs the matching linux-x64 pack from dnceng.
- Keep `REFERENCE_RUNTIME_PACK_VERSION`/`HOST_PACK_BRANCH_VERSION` at the
  current rc.1 pins for the first dispatch. The 11.0.2 Ref/host packs are
  produced by that build; bumping those pins first makes the host-pack install
  step 404. Refresh them only after the release exists.
- `--validation` is intentionally blocked until the official runtime exists:
  the workflow's "build tooling runtime for the requested patch" preflight
  requires `Microsoft.NETCore.App 11.0.2`. Do not dispatch it early. The
  validation shape reads its pins from `prep/11.0.102`, so run `--apply`
  there before using `--validation`.
- `--preflight` now derives the SDK version from `sdk_release_tag` and fails
  when upstream `VersionSDKMinorPatch` implies a different SDK (for example
  `11.0.103`), instead of publishing the wrong redist.

The `OHOS_RELEASE_TOKEN` secret is exercised by
`.github/workflows/ohos-release-token-check.yml` (draft create/upload/list/delete
in runtime-ohos, aspnetcore-ohos and sdk-ohos). Run it after any token rotation;
the 2026-12-08 check found the old secret invalid (401) and the secret was
refreshed.

The anchor/AOT pin scripts need `gh`; Harmonybrew's `arm64_ohos` bottle works
(`brew install gh`). `refresh-release-anchors.sh` accepts both `SHA256SUMS`
and `RUNTIME-SHA256SUMS`, and accepts explicit tags for a read-only rehearsal.

Rollback: the `-openharmony` tags are new for 11.0.2; deleting and re-creating them is
safe until the anchors in step 9 are published. The SDK 11.0.102 release is independent
of the runtime/aspnetcore tags, so a failed SDK packaging run does not block them.

### Host/ref pin sources

| Variable | Source |
|---|---|
| `BOOTSTRAP_SDK_VERSION` / `BOOTSTRAP_RUNTIME_VERSION` | official 11.0.2 `releases.json` (`latest-sdk`, `latest-runtime`); `--apply` writes them |
| `HOST_PACK_DNCENG_DOTNET11_VERSION` | dnceng `dotnet11` flat2 (linux-x64 host packs / crossgen2) |
| `HOST_PACK_BRANCH_VERSION` | fork `host-runtime-packs` release |
| `REFERENCE_RUNTIME_PACK_VERSION` | runtime-ohos R2R-PGO release (historical `-ohos` fallback for that asset) |
| `SDK_TARBALL_SHA256` / `RUNTIME_TARBALL_SHA256` / `SELFSIGN_SHA256` | `refresh-release-anchors.sh` after the release |
| `WORKLOAD_BUNDLE_SHA256` | `workload-1.0.8` `SHA256SUMS` |

### Device matrix baseline

| Gate | Evidence |
|---|---|
| Build/test gate (MTP) | `ohos-device-round` `msbuild_gate` / `ohos-msbuild-gate` |
| Bundle 1.0.8 dry-run | 1.0.8 + Sdk 1.0.4 installed into SDK 11.0.102; MTP gate 2/2, auto-signed |
| Stage-4 packaging | run `47994734101` (11.0.1 feed; `dotnet-sdk-11.0.102`) |
| Final-branch packaging | run `48200754351` (`release/ohos-11.0.102` at `31276ab956`, success) |
| HttpListener targeted | run `47998696463` (673/0/18) |
| JIT matrix | 2026-12-09 local PASS: SDK 11.0.102 + bundle 1.0.8, DevEco demo profile, `demo.example.com` |
| AOT matrix | pending `aot-packs-11.0.2` (11.0.1 ILCompiler rejects `TargetOS=openharmony`); runtime stub `a0a870414d6` |
| `/exec` | JIT PASS (`exec-ok||0`) |
| HTTP/3 | JIT PASS: run `48226244622`, `quic:true`, HTTP/3 `http_version=3` |

## Pitfalls

- **Wrong release host:** the bundle workflow publishes to `ohos-workload`;
  `install-dotnet-ohos.sh` reads `sdk-ohos`. Mirror the asset or update the
  installer URL intentionally.
- **Wrong runtime tag:** the 11.0.2 runtime/aspnetcore releases must be
  `v11.0.2-openharmony`; the 11.0.1 runtime's `v11.0.1-openharmony-r2` tag is a
  historical exception. `prepare-servicing-packs.sh` will 404 on the wrong
  tag.
- **Pre-release dry run:** the local 1.0.8 bundle built with the published
  11.0.1 nupkgs (51 MB, sha256 `4f5215b0...`) validates the Sdk 1.0.4 copy,
  idempotent patch and packing path; it is not an 11.0.2 artifact.
- **Sdk pack content:** `prepare-servicing-packs.sh` must use
  `OLD_SDK_PACK=1.0.3` (the repo's current pack), not the GA 1.0.0 default;
  otherwise the 1.0.4 pack loses the static OpenSSL relink/GC/11.0.2 target
  changes.
- **Idempotent patch:** the 1.0.3 `PlatformItems.targets` already carries
  `Default/LatestRuntimeFrameworkVersion="11.0.2"`; the script skips no-op
  replacements instead of failing on missing `11.0.0` tokens.
- **Targeting pack:** `NEW_ASPNETCORE_REF_VERSION` stays `11.0.0` unless the
  ASP.NET Core 11.0.2 build publishes a new ref pack.
- **Host packs:** the linux-x64 host packs are not in the post-rename
  `runtime-ohos` release; they live in `sdk-ohos` `host-runtime-packs`.
  `ohos-full-build` now selects that release for versions listed in
  `HOST_PACK_GITHUB_VERSIONS` (previously the `-openharmony` URL 404'd).
- **Upstream merge conflict:** `release/ohos-11.0.102` is 35 commits behind
  `dotnet/sdk release/11.0.1xx`; merging the current tip conflicts in
  `eng/Versions.props`, `eng/Version.Details.props` and
  `eng/Version.Details.xml`. Resolve the version files in a dedicated commit
  (keep `VersionSDKMinorPatch=2` and the OpenHarmony resolver pin), then rerun
  the packaging selftest before dispatching. `runtime-ohos` is one Windows-only
  commit behind; `aspnetcore-ohos` is current.
- **Official release:** the public 11.0.2 stable release is still waiting for
  the upstream .NET 11.0.2 tag; this checklist is for the fork's validation and
  release preparation, not a reason to publish ahead of upstream.

## 2026-12-23 local candidate prep (non-frozen)

- Created non-frozen candidate branch `ohos-workload:prep/11.0.102` from frozen
  `prep/11.0.2` (`b670ce2`); frozen branch left untouched.
- Updated this checklist to reference `sdk-ohos:prep/11.0.102` (the non-frozen
  SDK candidate carrying `REF_PACK_SHA256`, bootstrap RID-graph injection, and
  candidate dispatch defaults) instead of the older divergent
  `sdk-ohos:prep/11.0.2` branch.
- Verified the branch's build inputs offline:
  - `ohos-workload-bundle.yml` defaults: `workload_version=1.0.8`,
    `sdk_pack_version=1.0.4`, `old_sdk_pack=1.0.3`, `internal_pack_version=1.0.0`,
    `runtime_version=11.0.2`; pinned ICU asset URL/SHA present;
  - source Sdk pack `packs/Microsoft.OpenHarmony.Sdk/1.0.3` present; checked-in
    manifest `1.0.7` is rewritten to `1.0.8` by `prepare-servicing-packs.sh`;
  - `sh scripts/selftest-icu-assets.sh`: checks=7 failed=0;
  - `sh scripts/selftest-repo-hygiene.sh`: checks=25 failed=0.
- Bundle build remains blocked until runtime/aspnetcore `v11.0.2-openharmony`
  releases exist (expected 2027-01-12); do not dispatch the workflow early.

## 2026-12-31 API 22 host dlsym backport (bundle 1.0.8)

- Backported the API 22 host compatibility fix to `prep/11.0.102`: cherry-picked
  `2102b2b` as local commit `de51784` (`fix: resolve optional ArkUI accessibility
  provider at runtime`). `host_napi.cpp` now resolves
  `OH_ArkUI_NativeModule_GetNativeAccessibilityProvider` with
  `dlsym(RTLD_DEFAULT, ...)` and degrades only the custom-node accessibility provider
  when API 22 `libace_ndk.z.so` lacks the newer symbol. Added the symbol to
  `src/OpenHarmonyHost/host-deps.conf` and the embedded copy in
  `scripts/verify-kit.sh` so `scripts/build-host.sh` fails closed if a direct import
  returns.
- Rebuilt the source pack host from `prep/11.0.102` with
  `HOST_PACK_VERSION=1.0.3 sh scripts/build-host.sh` (OpenHarmony NDK 6.0.0.1):
  `libopenharmonyhost.so` 392,016 B / sha256
  `9680fd0d0e6d3da143e325b36d36bc2164a3134ddff39acf63a9cb71cfc54ffe`;
  DT_NEEDED whitelist clean, `nm -D -u` has no direct accessibility-provider import,
  all 167 host exports present and the ELF is self-signed.
- Published the pinned fixed-host archive on `sdk-ohos` release
  `workload-host-11.0.2`: `openharmony-host-11.0.2-arm64.tar.gz` sha256
  `55f525cf86a41cfcc68aa362526004376f90942ed6c1fc7c58ed5960cd07e751` (contains
  `hosts/arm64-v8a/libopenharmonyhost.so`). `ohos-workload-bundle.yml` now has
  `host_asset_url`/`host_asset_sha256` inputs defaulting to it;
  `scripts/prepare-servicing-packs.sh` seeds the ignored source pack host from this
  archive instead of the historical workload-1.0.6 host, and
  `scripts/check-host-api22.sh` fails closed when the host directly imports the
  symbol. `scripts/pack-workload-bundle.sh` rechecks the final Sdk pack host.
- API 22 validation (`DEL-AL20`, OpenHarmony-6.0.2.130): the existing invariant-mode
  20-band JIT test HAP with the rebuilt host and 11.0.2 shell abc (`e12f5535...`)
  installed and started; `canvas presented`, PID alive, managed Main→present 479 ms,
  no module-load error. The pre-fix host fails to load on the same device with
  `OH_ArkUI_NativeModule_GetNativeAccessibilityProvider: symbol not found`.
  Selftests: `selftest-verify-kit.sh` 135/135, `selftest-host-environment.sh` 12/12,
  `selftest-host-icu.sh` 9/9, `selftest-host-a11y-table.sh` 14/14, host-export gate
  167/167.
- Bundle 1.0.8 was not built or published in this pass; it waits for official
  runtime/aspnetcore `v11.0.2-openharmony` packs (expected 2027-01-12). Build it from
  this branch so the pinned fixed host is included in Sdk pack 1.0.4.


## 2026-12-31 device-gate status

- The release gate accepts a cloud physical device with AGC Cloud Debug logs/screenshots and
  signed HAP SHA-256 hashes as physical-device validation. On 2026-12-31 the registered app
  `mauidemo.dotnet.springmin.com` (debug-signed with `maui demo` cert/profile) passed the API 20
  and API 23 cloud physical-device core checks: HostApp AOT product smoke+benchmark
  (`image/maps/blazor/draw` all true, PlatformImage `overall=ok`), ICU 72.1/74.2
  (`cultures=819`/`860`), TZDIR (`Europe/Berlin`, 419 zones), trust/TLS `app`/`both`
  (API 23 `both` uses the system CA dir and public HTTPS returned 200; API 20 has no app-visible
  system CA dir so `both` degrades to app CA), and L7 baseline vs in-tree R2R (181/246 vs
  101/246; startup medians +1.9% API 20 / +1.1% API 23, within 5%).
- Evidence and signed HAP hashes: runtime-ohos
  `docs/plans/2026-12-31-ohos-api20-api23-device-results.md` and archive
  `runtime-ohos/artifacts/evidence/cloud-api20-api23-20261231/cloud-api20-api23-evidence-20261231.tar.gz`
  (SHA-256 `c87414bab10c5175b350e8faaddea6c526ba2e1ef7048d1dee49d8fcbf55591d`).
- This run used SDK/workload 12.0.100 (Sdk pack 1.0.10) for probes/HostApp and 11.0.1 packs for
  L7; it does not replace the official 11.0.2 artifact revalidation. Official 11.0.2 packs remain
  awaited (expected 2027-01-12; official tags `v11.0.2`/`v11.0.102` returned 404 on 2026-12-31);
  after publishing, rebuild workload 1.0.8 with the pinned API 22-compatible host
  (`workload-host-11.0.2`, host sha256 `9680fd0d...`), refresh the bundle digest in
  `sdk-ohos/prep/11.0.102`, and re-run API 20/23 cloud, API 22/26 local and container validation.


## 2027-01-01 pre-release refresh (bundle 1.0.8 still blocked on official packs)

- Checked `https://api.github.com/repos/springmin/runtime-ohos/releases/tags/v11.0.2-openharmony`
  and the matching `aspnetcore-ohos` tag on 2027-01-01: both still return 404; official 11.0.2
  runtime/ASP.NET Core packs are still awaited (expected 2027-01-12). Do not dispatch the
  bundle workflow or publish/tag yet.
- Source `packs/Microsoft.OpenHarmony.Sdk/1.0.3` is refreshed with the final API 26/22 fixes:
  - host `hosts/arm64-v8a/libopenharmonyhost.so` sha256
    `714d4e685f4a60ba23b2c709a152a1e24deef306b71619e60ee6effc6c7d90c1` (RTLD_NOLOAD-only
    accessibility provider lookup; API 22 ArkWeb-safe);
  - UI `templates/ets/modules.ui.abc` sha256
    `f31060d65e6cd86aeec4163ef2343e6e0b0d06fa3e95829f4b65a5d376d199f4` (print URI +
    accessibility diagnostic; lazy imports);
  - headless `templates/ets/modules.abc` sha256
    `79d6ac15ec7dc1b9354ad756744689dca51926db6e6d6aa237dcd40246f37d8a`;
  - `targets/OpenHarmony.Hap.targets` default `network` feature declares `INTERNET` +
    `GET_NETWORK_INFO`, with `$string:permission_reason_network_info` in the template strings.
- Verified the release packaging path locally without committing generated 1.0.4: copied 1.0.3
  to a temp 1.0.4, ran `scripts/pack-local-workload.sh`, and confirmed the generated
  `Microsoft.OpenHarmony.Sdk.1.0.4.nupkg` (47,718,621 B) carries the final host, both abc files,
  GET_NETWORK_INFO matrix and reason string; removed the temp 1.0.4 dir/feed afterwards.
- Item-4 regression pins added: `build-arkts-shell.sh --check-sources` now enforces the
  `printUri = fileUri.getUriFromPath(path)` contract and rejects raw-path `print.print([path])`
  with T20 red controls in `selftest-build-arkts-shell.sh` (233/0);
  `selftest-hap-targets.sh` pins GET_NETWORK_INFO in all four packs' matrix/string and resolves
  it in T5 (139/0, 1 skip).
- MTP device test host rebuilt with final host/abc and externally signed:
  `OpenHarmonyTest1.hap` sha256
  `f48d33ccbf657baa41bb6b38239cc23ce35466632649b440ad144b1110e9f1ce`; PASS 2/2 on API 26 PC
  (`mtp-final-pc.log`, 5.8 s) and API 22 phone (`mtp-final-phone.log`, 9.2 s).
- After official 11.0.2 packs arrive:
  1. fetch the two assets from `v11.0.2-openharmony` on runtime-ohos/aspnetcore-ohos and record
     the AspNetCore nupkg sha256; add the `Microsoft.AspNetCore.App.Runtime.openharmony-arm64/11.0.2`
     tag `v11.0.2-openharmony` + sha256 row to `scripts/cut-kit.sh`
     (`known_payload_release_tag` / `known_payload_release_sha256`);
  2. run `scripts/selftest-packs.sh` (T9 must pass);
  3. build the 1.0.8 bundle via `scripts/prepare-servicing-packs.sh` (with `NEW_WORKLOAD_VERSION=1.0.8`,
     `NEW_SDK_PACK=1.0.4`, `OLD_SDK_PACK=1.0.3`) then `scripts/pack-workload-bundle.sh` and
     `scripts/release-checksums.sh`; verify the Sdk 1.0.4 nupkg host/abc/targets/strings and run
     `selftest-verify-kit.sh`;
  4. only after review/approval publish or create tags; do not alter frozen `prep/11.0.2`.
