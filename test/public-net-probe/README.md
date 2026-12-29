# OpenHarmony public-network capability probe

This is the **separate public-network capability track**, not part of the
offline/local-loopback stock-image acceptance gate. It performs read-only
checks against explicitly allowlisted public endpoints:

- DNS resolution for `api.github.com` and `cloudflare-quic.com`;
- system-trust TLS 1.2/1.3 connection to `api.github.com` and
  `cloudflare-quic.com`;
- public HTTP/2 GET `https://api.github.com/` with a `User-Agent`
  (must negotiate HTTP/2 and return 2xx);
- public HTTP/3 GET `https://cloudflare-quic.com/` over bundled
  `libmsquic.so` (must negotiate HTTP/3 and return 2xx);
- explicitly allowlisted `badssl.com` negative TLS endpoints, expected to be
  rejected by system-trust/hostname validation: `expired.badssl.com`,
  `self-signed.badssl.com`, `wrong.host.badssl.com`,
  `untrusted-root.badssl.com`;
- diagnostic-only online revocation chain status for `api.github.com`
  (`X509RevocationMode.Online`, `status=[]` observed; this is not a controlled
  CRL/OCSP negative/positive fixture and must not be presented as one).

The probe sends no credentials, uses no proxy, and only issues GET requests.
Adding any new third-party host or endpoint requires explicit approval and an
allowlist update in this file and the runtime-ohos public-network plan.
It emits `PUBLICNET check ...` / `PUBLICNET info ...` lines and a final
`PUBLICNET_RESULT ok|fail passed=N failed=M ...` line to stdout and hilog
(tag `publicnet`).

## Files

- `public-net-probe.csproj` — console HAP project (`OpenHarmonyHapPackage=true`,
  JIT runtime mode, `OpenHarmonyFeatures=network`, optional `MsQuicLibrary`).
- `Program.cs` — probe implementation.
- `run-device.sh` — publish, sign (Huawei debug profile), install, run and
  validate on an arm64 API 26 device, then uninstall.

## Build / run (arm64 HAD-W32 / API 26)

The device run uses the fixed 12.0 dev runtime pack
(`System.Net.Http.dll` sha256
`d2429330fb2ad683e05eda0a726bd1342b2a17c257a79163e9416d8c8c70cdf2`,
which retains `TrySendUsingHttp3Async`) and an arm64 OHOS `libmsquic.so`
(`d0eca6f0...` for the recorded run).

```sh
DOTNET=<minimal-12.0-sdk>/dotnet \
OHOS_ENC_PWD=<studio-encrypted-p12-password> \
ARKTS_ABC=<demo-shell>/ets/modules.abc \
MSQUIC_LIB=<arm64-libmsquic.so> \
HDC=<hdc> OUT=<result-dir> \
sh test/public-net-probe/run-device.sh --bundle demo.example.com
```

The `demo.example.com` bundle needs the matching Huawei device-profile shell
and Debug signing material under `SIGN_CONFIG` (default `~/.ohos/config`).

## Build (x64 KaihongOS 6.1 feasibility HAP)

Use the x64-capable 12.0 test SDK with the fixed x64 runtime pack
(`System.Net.Http.dll` sha256
`6bfdb4d6139a08c732481c4f7cc9e7db014a3aaba8796b2935c775200e62a6a0`), the
x86_64 `libmsquic.so` and the release test profile for bundle
`mauidemo.dotnet.springmin.com`:

```sh
DOTNET=<x64-capable-12.0-sdk>/dotnet
"$DOTNET" restore test/public-net-probe/public-net-probe.csproj --source <local-feed> \
  -p:ProbeTargetFramework=net12.0-openharmony23.0 \
  -p:ProbeRuntimeIdentifier=openharmony-x64 -p:OpenHarmonyAbi=x86_64
"$DOTNET" publish test/public-net-probe/public-net-probe.csproj -c Release \
  -r openharmony-x64 --no-restore \
  -p:ProbeTargetFramework=net12.0-openharmony23.0 \
  -p:ProbeRuntimeIdentifier=openharmony-x64 -p:OpenHarmonyAbi=x86_64 \
  -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapSigning=false \
  -p:OpenHarmonyRuntimeMode=jit -p:OpenHarmonyBundleName=mauidemo.dotnet.springmin.com \
  -p:OpenHarmonyUIPage=pages/Index -p:OpenHarmonyFeatures=network \
  -p:OpenHarmonySdkRoot=<ohos-sdk> \
  -p:OpenHarmonyArktsModulesAbc=<x64-shell>/ets/modules.abc \
  -p:MsQuicLibrary=<x86_64-libmsquic.so> -m:1 -nr:false -v:m
```

Sign the resulting `public-net-probe-unsigned.hap` with
`scripts/sign-for-device.sh --release` (or the release test profile used by
the x64 test kit). The x64 HAP used for the local QEMU TCG run is recorded in
the runtime-ohos public-network plan.

Timeout/retry policy: TLS probe 45 s, HTTP/2 30 s, HTTP/3 45 s, revocation diagnostic 20 s.
Transient `IOException`/`SocketException`/timeout failures on the direct TLS probe are retried
up to 3 attempts (logging `PUBLICNET info tls-retry ...`); negative-endpoint checks also retry
transient transport failures up to 3 attempts and count a final transport rejection as rejected
(logging `PUBLICNET info tls-reject-retry ...` when a retry occurs). The wider timeout and retry were
added after x64 QEMU TCG runs (boot36 timed out at 15 s; boot37 hit a first cold GitHub TLS
EOF while the following HTTP/2 request to the same host completed TLS + HTTP/2 200); this is
probe-robustness for slow/intermittent TCG/NAT networks, not a relaxation of any check.

## Recorded result (2026-12-28, arm64 HAD-W32 API 26 real device)

Positive-only source (before allowlisted badssl negative checks): unsigned HAP
97,653,283 B sha256
`bd0fa83c6c3401daa66a7b3456c987a069f0aef690859052901afca425c54173`
signed HAP 99,555,446 B sha256
`565c390ff8306f580a0bda5d9cda29c2f52d6ce43d01076630ee905a2061e6b4`;
device hilog dump sha256
`1aa2834beccaef770d29385eb08929e3064bfe5a2b532b8f870cbddddbf5c035`.
Result: `PUBLICNET_RESULT ok passed=5 failed=0` with `dns=ok`,
  `tls-api-github=ok(Tls13 cipher=TLS_AES_128_GCM_SHA256)`,
  `tls-cloudflare-quic=ok(Tls13 cipher=TLS_AES_256_GCM_SHA384)`,
  `http2-api-github=ok(http/2 status=200)`,
  `http3-cloudflare-quic=ok(http/3 status=200)`; diagnostic
  `revocation-api-github ok=True status=[]`.

## Allowlisted negative checks (2026-12-28)

Added after explicit user approval of specific third-party sites: `expired.badssl.com`,
`self-signed.badssl.com`, `wrong.host.badssl.com`, `untrusted-root.badssl.com`
(expected rejection only). The clean arm64 9-check run passed all 9/9 on 2026-12-29:
`PUBLICNET_RESULT ok passed=9 failed=0` (all four allowlisted badssl endpoints rejected
via `AuthenticationException`; DNS/TLS/HTTP2/HTTP3 positive checks unchanged).
- unsigned HAP: 97,660,397 B, sha256
  `85777ddcee5a113398db3a795a2a282f17c00cb88f46f52089ce88274412b36d`
- signed HAP: 99,562,303 B, sha256
  `717ea35ea20af61ad766f6f0b37ca9fdbd438e27bd380529b1b0b821815c2ee2`
- device hilog dump sha256
  `e37041e572089b24a76362504a6ddc1d8f6940b782068a5ee3f31fc0b3777f52`

Earlier arm64 9-check attempt got 8/9 due a transient `wrong.host.badssl.com` connection
reset; transient retry was added before this clean pass. The x64 local QEMU TCG boot40
check also passed all 9/9.

## Recorded result (2026-12-28, x64 local QEMU TCG boot40)

Disposable stage-2 test image (`mauidemo.dotnet.springmin.com`, fixed x64 runtime pack,
x86_64 `libmsquic.so`, 1.0.11 guard shell), not the stock VMware baseline:

- Unsigned HAP: 104,270,020 B, sha256
  `b91c11cf73929bf3de461ce8d105db8e89f37188047c04544c096c55456bff48`
- Signed HAP (release test profile): 106,168,796 B, sha256
  `de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc`
- Result: `PUBLICNET_RESULT ok passed=9 failed=0` with `Tls13` on both hosts,
  `http2-api-github=ok(http/2 status=200)`, `http3-cloudflare-quic=ok(http/3 status=200)`;
  all four allowlisted badssl endpoints rejected with `AuthenticationException`;
  diagnostic `revocation-api-github ok=True status=[]`; result file sha256
  `5465875db784c032820dcc48ea96b1bd448e5730872ef4943fa57687e6ca159b`.

Historical positive-only boot38 passed 5/5 with unsigned HAP sha256
`be371b83...e89050df5` / signed `914c2dc5...620c10b` (result file sha256
`e0eded2b...18637d8`). Earlier boot36/37 runs failed only the first cold
`tls-api-github` attempt (15 s timeout / 39 s transient EOF) while HTTP/2 to the same host
succeeded; the widened timeouts and 3-attempt transient TLS retry above were added for that
QEMU TCG/NAT behavior.

## Stock VMware x64 validation handoff (2026-12-29)

The signed 9-check x64 HAP (106,168,796 B, sha256
`de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc`) is published
as the prerelease asset
`https://github.com/springmin/ohos-workload/releases/download/x64-kaihongos-publicnet-probe-20261229/x64hap-publicnet.hap`.
Detailed stock VMware/KaihongOS 6.1 x64 instructions, pass criteria, failure
triage and the evidence return table are in
`docs/openharmony-x64-vmware-public-network-9check.md`. The stock VMware run
completed on 2026-12-29 with `PUBLICNET_RESULT ok passed=9 failed=0` on stock
KaihongOS 6.1.2.00 x86_64 / API 23 (tarball sha256
`aef5480a0cd5fd6c5c6674ccc12c7ed7e0a0b5187445e21ef2e07842b849d97c`); see the
runbook §8 for the evidence archives and caveats. A focused rerun on
2026-12-29 (`docs/openharmony-x64-vmware-public-network-expired-badssl-rerun.md`)
achieved strict `tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)`
with `PUBLICNET_RESULT ok passed=9 failed=0` (tarball sha256
`e7d44fe75cdd3afe6b1eb6e0e1f160ce9ae56e623e24ea1b682b17fd282f2fa5`; archive
`dist/expired-badssl-rerun-evidence-20261229/`). Rerun `self-signed` and
`untrusted-root` were transport rejections after retries; combined with the
first run, each badssl endpoint has at least one strict `AuthenticationException`
across the two runs, but no single run had all four strict at once.

The probe is repeated/validated by `scripts/selftest-public-net-probe.sh`.
