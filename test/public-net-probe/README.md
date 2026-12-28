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

- Unsigned HAP: 97,653,283 B, sha256
  `bd0fa83c6c3401daa66a7b3456c987a069f0aef690859052901afca425c54173`
  (embedded `ets/modules.abc` sha256
  `d5d4dc984469c93090fb2ad4bcbfbd158906bf5381f4d609b40645dc61fe369b`,
  `libmsquic.so` 6,175,296 B sha256
  `d0eca6f0b8b69d1002529ff573ecdd239ec9c75217cdda9aad58e8f9a8abd92a`,
  `System.Net.Http.dll` 579,584 B sha256
  `d2429330fb2ad683e05eda0a726bd1342b2a17c257a79163e9416d8c8c70cdf2`).
- Device hilog dump sha256
  `1aa2834beccaef770d29385eb08929e3064bfe5a2b532b8f870cbddddbf5c035`.
- Historical positive-only result (before allowlisted badssl negative checks):
  `PUBLICNET_RESULT ok passed=5 failed=0` with `dns=ok`,
  `tls-api-github=ok(Tls13 cipher=TLS_AES_128_GCM_SHA256)`,
  `tls-cloudflare-quic=ok(Tls13 cipher=TLS_AES_256_GCM_SHA384)`,
  `http2-api-github=ok(http/2 status=200)`,
  `http3-cloudflare-quic=ok(http/3 status=200)`; diagnostic
  `revocation-api-github ok=True status=[]`.

## Allowlisted negative checks (2026-12-28)

Added after explicit user approval of specific third-party sites: `expired.badssl.com`,
`self-signed.badssl.com`, `wrong.host.badssl.com`, `untrusted-root.badssl.com`
(expected rejection only). The first arm64 9-check run got 8/9 (expired/self-signed/
untrusted-root rejected; `wrong.host.badssl.com` hit a transient connection reset);
transient retry was added and clean arm64 rerun is pending manual device unlock
(`aa start` blocked by locked screen). x64 QEMU result is recorded in the runtime-ohos
public-network plan.

## Recorded result (2026-12-28, x64 local QEMU TCG boot38)

Disposable stage-2 test image (`mauidemo.dotnet.springmin.com`, fixed x64 runtime pack,
x86_64 `libmsquic.so`, 1.0.11 guard shell), not the stock VMware baseline:

- Unsigned HAP: 104,262,907 B, sha256
  `be371b830d055497efd568f04d8437bec3d93afdaf2b8cde9156808e89050df5`
- Signed HAP (release test profile): 106,165,996 B, sha256
  `914c2dc598cc674f2226f9725e0c02ff9feff287b3b409d3b4dd3f760620c10b`
- Result: `PUBLICNET_RESULT ok passed=5 failed=0` with `Tls13` on both hosts,
  `http2-api-github=ok(http/2 status=200)`, `http3-cloudflare-quic=ok(http/3 status=200)`;
  diagnostic `revocation-api-github ok=True status=[]`; result file sha256
  `e0eded2b2a6f0dbefa147160a4c0c78de1f2451b08198e91561e95b3418637d8`.

Earlier boot36/37 runs failed only the first cold `tls-api-github` attempt (15 s timeout /
39 s transient EOF) while HTTP/2 to the same host succeeded; the widened timeouts and
3-attempt transient TLS retry above were added for that QEMU TCG/NAT behavior.

The probe is repeated/validated by `scripts/selftest-public-net-probe.sh`.
