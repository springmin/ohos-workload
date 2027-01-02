# x64 feasibility probes

Durable sources for the bounded OpenHarmony x64 / KaihongOS 6.1 x86
feasibility probes recorded in
`runtime-ohos/docs/plans/2026-12-26-ohos-x64-qemu-tcg-kaihongos-stage2.md`.
These are feasibility probes, not shipped product tests; the arm64 API
20/23/26 line remains the primary release gate. See
`docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md` and
`test/x64-probes/kit/` for the detailed KaihongOS 6.1 VMware/physical-machine
test guide, kit verification, probe runner and result collector.

## Probes

- `web-full/` (`x64hap-webfull`): self-contained local-loopback ASP.NET Core
  suite. It binds Kestrel on loopback HTTP/1.1, h2c HTTP/2 and HTTPS
  HTTP/1.1+HTTP/2 (generated self-signed cert), then self-tests MVC API/views,
  Razor Pages, Razor view, Blazor negotiate + `HtmlRenderer`, SignalR negotiate +
  JSON hub invoke over WebSocket, raw WebSocket echo, cookie auth,
  DataProtection protect/unprotect plus restart persistence, Blazor static web
  assets (`_framework/blazor.web.js` via `MapStaticAssets`), SHA1, an explicit
  local loopback HTTP proxy (`SocketsHttpHandler` + `WebProxy`, checking the
  absolute-form request and forwarding through a one-shot loopback proxy), an
  explicit local loopback HTTPS `CONNECT` tunnel proxy to the Kestrel HTTPS
  endpoint, HTTP/3 (`https-h3`) when `System.Net.Quic`/libmsquic is available
  (otherwise `ok(skipped:quic-unsupported)`), direct QUIC loopback
  (`quic-loopback`), a direct QUIC h3 handshake to the Kestrel listener
  (`quic-kestrel`), and diagnostics (`quic`, `allowHttp3`, `isLinux`,
  `isOpenHarmony`). It writes
  `X64_HAP_WEB_FULL_RESULT ...` to the app temp dir.
  Run it twice without reinstall (force-stop between runs, removing all result
  files in both temp and files dirs) to see `dp-persist=ok(new)` then
  `dp-persist=ok(reused)`. It sets `ContentRootPath=AppContext.BaseDirectory` and
  `WebRootPath=wwwroot` because the HAP host cwd is not the payload directory, and
  uses explicit `HOME/files/dp-keys` because `LocalApplicationData` is empty.
  Requires `Microsoft.AspNetCore.App.Internal.Assets 12.0.0-dev` in the local
  feed; stage it with `scripts/fetch-aspnetcore-internal-assets.sh` (included
  in 12.0 x64 workload bundle feeds by `pack-workload-bundle.sh`).
- `tls-diag/` (`x64hap-tlsdiag`): local `SslStream` TLS 1.3 handshake probes
  (custom/system positive; self/expired/wrong-host negative), chain checks,
  offline CRL revocation checks, TZDIR lookup, `createdump -d -n -f` invocation,
  `/proc` diagnostics and a `PROCBLOCK` line that records `PR_GET_DUMPABLE` /
  `PR_SET_DUMPABLE` (`prctl`), self/parent `/proc/.../mem` access, `/proc/self/maps`,
  core pattern and ptrace scope after the dump attempt (keeping `createdump` fail-fast
  before any dumpable change). The revocation fixture serves good and revoked CRLs
  from a loopback HTTP server (port 58080) with distinct CDP URLs per leaf
  (`/revocation-good.crl` and `/revocation-revoked.crl`) so no process-wide CRL
  cache masks the revoked case; it exercises `X509ChainPolicy` with
  `CustomRootTrust` and `X509RevocationMode.Online` for both chain building and
  `SslStream`. It writes `X64_HAP_TLS_DIAG_RESULT ...`; `X64_TZDATA_DIR`
  optionally bundles the tzdata zoneinfo tree.
- `maui-graphics/` (`x64hap-maui`): minimal MAUI `ContentPage` with a custom
  `GraphicsView`/`IDrawable`, `BoxView`, `Entry`, `Button`, root
  `TapGestureRecognizer` and left `SwipeGestureRecognizer`, window
  lifecycle/accessibility/draw telemetry via `OpenHarmonyMauiAppHost`, and
  `OpenHarmonyBridge.Touch` coordinate logging. After settle it snapshots the
  published accessibility shadow tree (`OpenHarmonyAccessibility.Nodes`: 9 nodes,
  roles `button=1+group=5+text=2+textInput=1`, node-center coordinates, display
  info, `Announce`), runs an app-side native drawing pixel readback
  (`PixelProbe`: 32x16 RGBA_8888 `OH_Drawing_Bitmap`, white clear + orange-red
  rect, then `OH_Drawing_BitmapGetPixels` -> `pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`),
  and after 300 s requests a secondary window through
  `Application.OpenWindow` to exercise the shell subwindow path.
  It writes `X64_HAP_MAUI_RESULT ...`; `uitest uiInput` clicks/swipes/inputText
  drive real system input (the QEMU window is `[211,132,857,536]`, content
  offset `(211,169)`, so tests calibrate surface->screen coordinates from the
  touch events). Requires a prebuilt `net12.0-openharmony23.0` MAUI slice
  assemblies directory passed as `X64_MAUI_LIBS` (currently from the
  `maui-ohos` proposal checkout; no official x64 MAUI workload pack exists yet).
  Alternative local experimental path: build the slice and `.buildtasks` with
  `scripts/build-maui-x64-slice.sh`, generate the unpublished
  `maui-openharmony` workload bundle with `scripts/make-maui-x64-workload-pack.py`,
  install it, and build the same probe through
  `scripts/build-maui-x64-workload-smoke.sh` (`<UseMaui>true</UseMaui>`, no
  `X64_MAUI_LIBS`). That pack contains no templates and is not published, tagged,
  CI-pinned or an official MAUI workload pack.
- `webview/` (`x64hap-webview`): durable form of the V7 supplemental WebView
  smoke probe. It uses the same MAUI host wiring and resources as
  `maui-graphics`, first loads an inline `HtmlWebViewSource`
  (`V7-HTML-OK` / `V7_offline_HtmlWebViewSource`), reads the DOM back with
  `EvaluateJavaScriptAsync`, holds the offline document for ~20s for
  screenshots, then switches to `UrlWebViewSource https://example.com/` and
  reads title/href/body back. It writes
  `X64_HAP_WEBVIEW_RESULT phase=offline-hold ...` and a final
  `phase=done offline=ok https=ok done=True` line to
  `x64hap-webview-result.txt` (plus `x64hap-webview-html-result.txt` for the
  offline snapshot). **The HTTPS phase accesses the public network
  (`https://example.com/`), so the kit keeps `webview` as a separate mode
  outside the offline `all` run.**

## Build

Prerequisites: a 12.0 SDK with the OpenHarmony x64-capable workload installed
(published r9 dev pack 1.0.10 / workload 1.0.23, the historical V0–V7 synced
1.0.11 pack under manifest 1.0.24, or the current rebuilt 1.0.12 pack under
manifest 1.0.25 which adds the x64 API<23 MinApi fail-closed guard), an
OpenHarmony NDK/toolchain (`OpenHarmonySdkRoot` or `OHOS_SDK_ROOT`), and a local
NuGet folder feed with `Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg`
(the workload bundle's `feed/` directory works).

For the 12.0 / 1.0.24 historical synced 1.0.11 x64 regression handoff (x64 host
`466297ea...`, UI abc `0a72c956...`), follow
`docs/openharmony-x64-1.0.11-regression-validation.md`; set
`OPENHARMONY_SDK_PACK_VERSION=1.0.11` and pass the 1.0.11 UI abc explicitly as
shown there. For the rebuilt 1.0.25 / Sdk 1.0.12 candidate use
`OPENHARMONY_SDK_PACK_VERSION=1.0.12` and
`packs/Microsoft.OpenHarmony.Sdk/1.0.12/templates/ets/modules.ui.abc` (same UI
abc `0a72c956...`).

```sh
sh scripts/fetch-aspnetcore-internal-assets.sh .feed-extra
# or use the feed from a built bundle:
#   X64_LOCAL_FEED=<bundle>/openharmony-workload-1.0.23/feed
X64_LOCAL_FEED=.feed sh test/x64-probes/build-probes.sh
# native tzdata tree for the TZDIR probe:
X64_TZDATA_DIR=/path/to/tzdata/zoneinfo X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh
# optional MAUI probe and HAP signing:
X64_MAUI_LIBS=/path/to/maui-net12-openharmony23.0-libs X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh --with-maui --sign
# optional durable V7 WebView probe (also requires X64_MAUI_LIBS):
X64_MAUI_LIBS=/path/to/maui-net12-openharmony23.0-libs X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh --with-webview --sign
# optional x86_64 libmsquic.so for QUIC/HTTP3 in web-full:
X64_MSQUIC_LIB=/path/to/x86_64/libmsquic.so X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh
# optional pre-pack UI shell abc (e.g. validating a shell fix before a Sdk pack bump):
X64_ARKTS_SHELL_ABC=/path/to/modules.abc X64_LOCAL_FEED=.feed \
  sh test/x64-probes/build-probes.sh
```

The script restores against `X64_LOCAL_FEED`, publishes each probe as an x64
HAP, verifies that `ets/modules.abc` matches the default Sdk pack 1.0.10 UI
shell (published r9, sha256 `c846762b6984ace947ac6bf2a99e852bbb783cfa0cee638d78a8176b3c2dcc96`;
override the pack version with `OPENHARMONY_SDK_PACK_VERSION` or pass an explicit
`X64_ARKTS_SHELL_ABC` hash/path when validating the synced 1.0.11 shell
`0a72c956...8e994d`; the pre-sync 1.0.11 guard shell was `32e40841...80979`)
and that `libs/x86_64/.dotnet-payload.json` is present, then writes unsigned HAPs to
`dist/x64-probes/` (or `X64_PROBE_OUT`). When `X64_MSQUIC_LIB` is set, the
web-full HAP is checked for an x86-64 ELF `libs/x86_64/libmsquic.so`; the x64
libmsquic build recipe is in `msquic-ohos/README-ohos.md` (artifact cached at
`/storage/Users/currentUser/ohos-x64-assets/msquic/lib/libmsquic.so`). Add
`--sign` with `X64_SIGN_TOOLCHAIN` (default
`$OpenHarmonySdkRoot/toolchains/lib`) to sign through the SDK pack's
`sign-hap.sh`.

`Directory.Build.targets` aligns the net12.0 `KnownFrameworkReference`
runtime-pack versions to the workload's `12.0.0-dev` packs when building on a
stock Linux x64 .NET 12 SDK (the OpenHarmony SDK already carries matching
versions).

For future x64 handoff builds, the repository copy
`scripts/build-x64-probes-1.0.12.sh` embeds the same
`KnownFrameworkReference` runtime-pack version alignment directly into the
temporary API22/API23 contract projects (`Directory.Build.targets`) and unsets
any inherited `DirectoryBuildTargetsPath`, so stock Linux SDK hosts do not need
an external workaround. The already-delivered 2027-01-01 1.0.25 handoff ZIP
(sha256 `9ff21909e4b22599ff397c11377d5bf5a8f015136278ab5a11d22852c0355306`)
is intentionally unchanged. The fixed script completed an end-to-end local rehearsal on
2027-01-02 (API22 fail/API23 pass, four HAPs built/signed/verified, kit self-check).

### CI build gate

`.github/workflows/ohos-dockerharmony-matrix.yml` has an `x64-probe-build` job
that downloads the pinned workload bundle and Linux x64 .NET 12 SDK
(`12.0.100-alpha.1.26615.101`, sha256
`776828e647e4308eafef8f26f551d265ba019b58c23dd15689d5f5f4163a5731`), installs
workload 1.0.23, downloads the pinned OpenHarmony 7.0 public SDK
(`26.0.0.38`, tar sha256
`6bf6ae1efe8de0e8bd15ddbd7fac58bcb54d9620262a541b9b219439317a4c42`), and shims
`ohos_packing_tool` / `hap-sign-tool` onto the SDK's `app_packing_tool.jar` /
`hap-sign-tool.jar` with JDK 17 (the public SDK no longer ships the native
packaging binaries). It builds `web-full` and `tls-diag` (no MAUI libs in CI)
with `build-probes.sh` and uploads the unsigned HAPs as
`ohos-x64-probe-haps`. Verified on 2026-12-26 by runs `51901483510`,
`51903861961` and `51913767488`; the latest uploaded three unsigned HAPs as
artifact id `17899081147` (100,573,795 B, zip sha256
`6ae272b44c889c959c4e37c73006d7dd0baaf285e2942b55381a801cbb7dc788`).

`scripts/selftest-x64-probes.sh` is the offline contract gate wired into
`ohos-workload-selftest` (now 137 checks, including the durable V7 WebView
probe source and kit mode).

## Runtime expectations

On the KaihongOS 6.1 x86 QEMU TCG test image (test-image-only timing
accommodations; see the runtime-ohos stage-2 plan):

- `web-full` release 5 (`x64hap-webfull-release5.hap`, 122,306,553 B, sha256
  `bc4dfa76bb962a288c83f3d1836365ae63277e8a89e31824ce2560d2d42fc689`, boot25):
  `X64_HAP_WEB_FULL_RESULT ok passed=19 failed=0 ...` with
  `static-web-assets=ok(len=250527)`, `razor-page=ok`, `dp-persist=ok(new)`,
  `h2c=ok(http/2)`, `https-h1=ok(tls)`, `https-h2=ok(tls-http/2)`,
  `http-proxy=ok(hits=1)`, `diagnostics=ok(quic=false)`; host
  `run_app exited: 0`. Boot24 verified two-run `dp-persist=ok(new)` ->
  `ok(reused)` with release4; loopback only, no public network.
- `web-full` release 6 (`x64hap-webfull-release6.hap`, 122,324,143 B, sha256
  `b7a17cb80f789b82efcf02982618b2d8845920ce50ce745594fbe59c5232a79c`, boot30):
  `X64_HAP_WEB_FULL_RESULT ok passed=21 failed=0` with all release5 checks plus
  `https-proxy=ok(connect=1)` (explicit `SocketsHttpHandler` + `WebProxy`, local
  loopback `CONNECT 127.0.0.1:5443` tunnel to Kestrel HTTPS, self-signed cert
  accepted by the probe handler) and
  `https-h3=ok(skipped:quic-unsupported)` / `diagnostics=ok(quic=false)`.
  This HAP omitted `libmsquic.so`; release 7 bundles the x86_64 `libmsquic.so`
  (below). Loopback only.
- `web-full` release 7 (`x64hap-webfull-release7.hap`, 129,098,572 B, sha256
  `97d5d19364f8ca45602ca5fab358ca84176663466c116325fae91897426e1570`, boot31,
  x86_64 MsQuic v2.6.4 `libmsquic.so` built with static OpenSSL 3.5.10):
  `X64_HAP_WEB_FULL_RESULT fail passed=20 failed=1`; `diagnostics=ok(quic=true)`
  (libmsquic loaded, `System.Net.Quic` available), but
  `https-h3=fail(... unable to establish HTTP/3 connection)`.
- `web-full` release 8 (`x64hap-webfull-release8.hap`, 129,110,435 B, sha256
  `b752f5852e8861ddd9bb46bfecfe93f07f1ad877d558dbef6681d44353191b67`, boot32,
  same libmsquic): probe sets the documented
  `System.Net.SocketsHttpHandler.Http3Support=true` AppContext switch and adds a
  direct `quic-loopback` check. Result `passed=20 failed=2`:
  `diagnostics=ok(quic=true)`,
  `quic-loopback=fail(AuthenticationException:Authentication failed because the
  remote party sent a TLS alert: 'UserCanceled'.)` and
  `https-h3=fail(... unable to establish HTTP/3 connection)`. The direct probe
  server options were missing the mandatory `DefaultCloseErrorCode` /
  `DefaultStreamErrorCode` (default `-1` fails validation), fixed in release 9.
- `web-full` release 9 (`x64hap-webfull-release9.hap`, 129,116,095 B, sha256
  `969eb0e726c04127a49f8448edf1be06f063176a582a3e2639996494e92b418a`, boot33,
  same libmsquic; probe fixes direct server error codes, adds exception-chain
  reporting and logs to `<temp>/x64hap-webfull-console.log` 17,971 B):
  `X64_HAP_WEB_FULL_RESULT fail passed=21 failed=1` with
  `quic-loopback=ok(ok(loopback))` and
  `diagnostics=ok(ok(quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true))`.
  Only Kestrel `https-h3` failed:
  `fail(HttpRequestException:Requesting HTTP version 3.0 with version policy
  RequestVersionExact while unable to establish HTTP/3 connection.)` with no inner
  exception. `isLinux=true` shows `OperatingSystem.IsLinux()` is true on OHOS
  (`TargetsLinux` includes `openharmony`), so `AllowHttp3` already defaults true and
  `msquic.cs` already uses Linux constants; no runtime predicate change is needed.
- `web-full` release 10 (`x64hap-webfull-release10.hap`, 129,120,701 B, sha256
  `a92a3b6c4453212fbfbb5c2e1c02444c8e232553bd92f1689d5be68f6ffc91bd`, boot34, same
  libmsquic): removes the forced AppContext switch (verifies default), adds a direct
  `quic-kestrel` QUIC handshake to Kestrel port 5443 with ALPN `h3`, and enables
  `System.Net.Http`/`System.Net.Quic` EventSource plus Kestrel Debug/Trace logging.
  Result `X64_HAP_WEB_FULL_RESULT fail passed=22 failed=1`:
  `quic-loopback=ok(ok(loopback))`, `quic-kestrel=ok(ok(alpn=h3))`,
  `diagnostics=ok(ok(quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true))`, and only
  `https-h3=fail(HttpRequestException:Requesting HTTP version 3.0 with version policy
  RequestVersionExact while unable to establish HTTP/3 connection.)`. The 163,988 B
  console log shows the Kestrel QUIC listener starting on `127.0.0.1:5443` and the direct
  h3 handshake connecting, but HttpClient never attempts QUIC for `https-h3`. IL inspection
  of the runtime-pack `System.Net.Http.dll` shows the HTTP/3 client path was trimmed at
  build time: `HttpConnectionPool.SendWithVersionDetectionAndRetryAsync` has no call to
  `TrySendUsingHttp3Async` (absent from the assembly) and treats
  `QuicConnection.IsSupported` as constant false (`ldc.i4.0`), clearing `_http3Enabled`;
  `System.Net.Quic.dll` works (direct QUIC tests pass). The arm64 12.0.0-dev feasibility
  `System.Net.Http.dll` has the same trimmed path. This is a runtime-pack build/ILLink
  trimming blocker requiring rebuilt runtime packs, not a KaihongOS or probe issue.
  Loopback only; public-network TLS/QUIC not run.
- `tls-diag` release 6 (`x64hap-tlsdiag-release6.hap`, 99,716,137 B, sha256
  `34ad5071e214501ebe2da958f982a01cbe5c664e315cc283e91a3a7ac27b5b8f`, boot26):
  TLS custom/system `ok=True detail=Tls13`, self/expired/wrong_host rejected;
  `REVOCATION ok=True chain_good=True status_good=[] tls_good=True:Tls13
  chain_revoked=False status_revoked=[Revoked] tls_revoked=False:...` with
  `crl_requests=good=1,revoked=1`; TZDIR `zones=419`; `createdump` launch
  reaches the app-sandbox procfs limitation (`open(/proc/<parent>/mem)` fails,
  no dump artifact). Boot25 release5 showed the same TLS/trust/TZDIR results
  and demonstrated why distinct CDP URLs are required (a second leaf with the
  same CDP URL reused the first downloaded CRL).
- `tls-diag` release 8 (`x64hap-tlsdiag-release8.hap`, 99,408,916 B, sha256
  `7b722dbf1e013bb0dd2fb5cdaba0f4ba903bef2d1b2747c6742dfbeb1b598a72`, boot31;
  built without `X64_TZDATA_DIR`, so TZPROBE reports `tzdir=<unset>` and
  `zones=1`): TLS/trust/revocation results are unchanged; `createdump` runs
  **before** the dumpable probe and fails fast with
  `CREATEDUMP exit=255 ... open(/proc/4762/mem) FAILED No such file or directory
  (2) ... Failure took 3ms`; then
  `PROCBLOCK gid=20020058 dumpable_before=0 prctl_set_rc=0 errno=0
  dumpable_after=1 restore_rc=0 self_mem_after=exists=True open=True
  parent_mem_after=exists=False self_maps=ok(lines=4652,bytes=509831)
  core_pattern=core ptrace_scope=<absent>`. `PROCDIAG` confirms `/proc` mounted
  `hidepid=invisible,gid=3009`, app dumpable=0, and `SHELLDIAG` shows a child
  shell cannot see `/proc/4762/mem` or `/proc/4762/status` while
  `/proc/self/mem` exists. This localizes the dump block to procfs visibility /
  dumpable state; setting `PR_SET_DUMPABLE=1` opens `/proc/self/mem` but the
  app-sandbox child still cannot see the parent proc entries. A boot30 build
  that called `prctl(PR_SET_DUMPABLE,1)` before `createdump` made the app stop
  producing its result for the full 900 s poll (createdump reaches the
  ptrace-attach/suspend path); the probe therefore keeps the fail-fast path and
  leaves the auto-dump/privileged-helper decision to the platform support
  matrix. A privileged test service with gid `readproc` can read the app's
  `/proc/<pid>/mem` and maps (verified in boot31), which is the viable external
  helper direction.
- `maui-graphics` release 6/7 (107,711,726/107,711,727 B, sha256
  `41a9c59a...d70e86` / `938445a9...54e9d`, boots26-28):
  `state=drawn draws=2 ... settled`, accessibility
  `nodes=9;roles=button=1+group=5+text=2+textInput=1;button=82,390;entry=66,340;display=1280x800@1.00;announce=True`,
  `pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`; calibrated screen coordinates
  (`[211,132,857,536]` window, content offset `(211,169)`) delivered
  `touch-down:82/390`, `button-clicked`, `tapped`, `touch-down:66/340`,
  `entry-text:x64probe`, `entry-text:x64typed...` via `uitest uiInput` on
  boot26. Boot29 (desktop-settle wait) additionally covers the root
  `SwipeGestureRecognizer` (`swiped:Left`) and root tap before Entry input; Entry
  `uiInput inputText` delivered full `x64probe` on both boots, while `uiInput text typed`
  delivered `x64typed` fully on boot26 and partially `ty` before the 30 s TCG timeout on
  boot29.
  The secondary-window request reached the shell (`OpenWindow requested
  subwindow surface 'sub-1'`) but the boot25-29 shell (without the guard) failed
  with `Cannot read property getWindowProperties of undefined`, emitting
  `subwindow:Failed:...code=-1`; multi-window remains a shell/platform
  limitation on this image.
- `maui-graphics` release 8 (`x64hap-maui-release8.hap`, 107,717,900 B, sha256
  `061198feeaf21ea9feb7a192e1c3021880f955f7b64083b0cf91316c55566d8a`, boot30,
  built with the pre-pack shell guard abc
  `32e4084104f982626a07683543b5d88fe8ebfa15df20d19d5a298110b7980979`):
  a11y shadow nodes and app-side pixels unchanged
  (`nodes=9;roles=button=1+group=5+text=2+textInput=1;...;pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`).
  `OpenWindow` still failed, but the shell guard replaced the `TypeError` with
  `window.findWindow(ohos_dotnet_subwindow__sub-1.g1) failed: ... The window is
  not created or destroyed.` and `subwindow:Failed:...code=801`; the
  KaihongOS 6.1 x86 runtime neither creates nor returns a child window
  (`createSubWindowWithOptions` resolves `undefined`), so x64 multi-window is
  recorded as unsupported on this image.
- Presented-surface capture on the QEMU TCG test image after adding the
  `ohos.permission.ACCESSIBILITY_EXTENSION_ABILITY` and
  `ohos.permission.CAPTURE_SCREEN` permissions to the disposable root test
  service (test-image-only accommodation, not a product change):
  - `uitest dumpLayout -p /data/local/tmp/x64test30-layout.json -b
    mauidemo.dotnet.springmin.com` succeeded (`rc=0`), saving 14,654 B JSON with
    23 nodes: root window `[211,132][1068,668]`, title bar `DecorBar`, title
    `Text` `x64hap-maui`, `XComponent` `[211,169][1068,668]`, `A11Y` button,
    and system buttons; the MAUI content is an `XComponent`, with its 9-node
    managed accessibility shadow tree reported separately by `OpenHarmonyAccessibility`.
  - `uitest screenCap -p /data/local/tmp/x64test30-screen.png` and `...jpeg`
    both succeeded (`rc=0`, 267,777 B each); both files are the same 1280x800
    8-bit RGBA PNG (`sha256
    37a9f17bbdb5e22a53bdf64d9b263993beafa527770e5bd2e205ffa7c83c0ae8`), with
    decoded pixels matching the MAUI app palette and geometry: `#FF6B35`
    GraphicsView fill `[219,177]-[622,300]`, `#FF4500` BoxView
    `[227,403]-[526,482]`, `#4169E1` Button `[227,535]-[359,582]`, title/content
    over window `[211,132]-[1067,667]`.
  - `snapshot_display` still fails: `.png` is rejected (`suffix must be .jpeg`)
    and `.jpeg` exits 255 (`write ... as jpeg failed`) while DMS hilog reports
    `GetScreenSnapshot: Failed to get pixelmap from RS, return nullptr!` and
    `GetDisplaySnapshot failed, displayId: 0`; app-side pixel readback
    (`PixelProbe` via `OH_Drawing_BitmapGetPixels`) remains the direct native
    drawing assertion, and `uitest screenCap` is now the working
    presented-surface capture path on the test image.
- Earlier capture limits (without the two test-service permissions) were
  `uitest dumpLayout` broadcast reply timeout / accessibility UI-test ability
  permission failure and `uitest screenCap` `Failed to get display pixelMap`;
  `snapshot_display` and QEMU monitor `screendump` remain unavailable as above
  (VGA console uninitialized).
- Non-fatal shell chrome gaps recorded in hilog: `bundle info read failed:
  ... getBundleInfoForSelfSync of undefined`, `window decor window unavailable:
  Capability not supported`, and `set window title failed: ... setWindowTitle
  Capability not supported`; these degrade to managed fallbacks without
  blocking window creation, draw, input, or accessibility.

The V7 supplemental WebView smoke (`x64hap-webview` on the stock KaihongOS
6.1.2.00 VMware VM: offline `V7-HTML-OK` / `V7_offline_HtmlWebViewSource`
success, HTTPS `https://example.com/` title/href/DOM readback success,
`offline=ok;https=ok`, fatal/crash/ANR markers 0) is now reproducible from the
durable `webview/` source above; run it with the kit's separate `webview` mode
(`sh run-x64-probes.sh webview`) because it uses the documented public-network
exception.

Runtime execution on the QEMU TCG guest is driven by the disposable
vendor-service scripts described in the stage-2 plan; these probe sources and
the build/contract script are the durable repo-side gate.
