# CA trust probe (`OpenHarmonyTrustMode`)

Validates the host trust policy (`trust.json` → `SSL_CERT_FILE`/`SSL_CERT_DIR`)
and the managed OpenSSL trust-store outcome for `app` and `both` modes:

| mode | host env | expected TLS / chain result |
| --- | --- | --- |
| `app` | `SSL_CERT_FILE=<bundle>/trust-ca.pem`, `SSL_CERT_DIR=""` | custom root trusted; system/public, self-signed, expired, wrong-host rejected |
| `both` | `SSL_CERT_FILE=<bundle>/trust-ca.pem`, `SSL_CERT_DIR=/system/etc/security/certificates` | custom root + public/system trust; self-signed, expired, wrong-host rejected |

The probe embeds test-only certificate/key fixtures from `certs/` (custom
root/leaf/wrong-host/expired, system root/leaf, self-signed, plus controlled
revocation fixtures): a CRL root with good/revoked leaves and distinct CDPs on
loopback port 58080, and a missing/timeout/OCSP root with leaves whose CDP or
AIA endpoints are loopback port 58081 (404/OCSP responder) or 58082 (stalled,
no response). It runs an in-process TLS server for each local fixture and, on
the HAP, checks:
- `revoc_good` chain/TLS pass and `revoc_revoked` chain/TLS fail with `[Revoked]`,
  with `revocation crl_requests good=1 revoked=1`;
- missing CRL (404) rejects with `[RevocationStatusUnknown,OfflineRevocation]`;
- stalled CRL endpoint rejects bounded by the 5 s `UrlRetrievalTimeout` with
  `timeout_accepts=1` and the same offline status;
- OCSP-only leaf actually issues an OCSP request (`ocsp_requests=1`); the
  configured 404 response makes the chain reject with
  `[RevocationStatusUnknown,OfflineRevocation]`;
- positive OCSP leaf (`revoc-ocsp-good-leaf`, AIA loopback port 58083) fetches
  an embedded signed OCSP `good` response and passes both chain and TLS
  revocation checks (`revoc_ocsp_good`, `ocsp_good_requests>=1`), alongside the
  existing CRL positive/negative and missing/stalled endpoint cases.

Set `TRUSTPROBE_CHAIN_ONLY=1` to run the X.509 chain matrix without sockets
(used in containers); the positive OCSP responder fixture is port 58083 and
is embedded as `revoc-ocsp-good.ocsp`.

## API 26 device validation

The device script builds `app` and `both` HAPs with `OpenHarmonyCaBundle`
pointing at `certs/custom-root.pem`, signs them, installs and launches each,
then asserts both the host `trust: mode=...` log line and the
`TRUSTPROBE` results:

```sh
# demo.example.com is the Huawei device-profile identity available in this
# environment; build its matching UI shell first:
(cd /path/to/ohos-workload &&
 OHOS_SDK_ROOT=$HOME/.harmonybrew/opt/ohos-sdk \
 ARKTS_TEMPLATE_PACK_VERSION=1.0.8 \
 ARKTS_SHELL_BUNDLE_NAME=demo.example.com \
 ARKTS_SHELL_VARIANT=ui OUT_DIR=/path/to/demo-shell/ets \
 sh scripts/build-arkts-shell.sh)

DOTNET=<sdk-with-openharmony-12-workload>/dotnet \
DEVICE=127.0.0.1:44041 \
ARKTS_ABC=/path/to/demo-shell/ets/modules.abc \
SIGN_MODE=huawei SIGN_CONFIG=$HOME/.ohos/config \
OHOS_ENC_PWD=<studio-encrypted-p12-password> \
sh test/trust-probe/run-device.sh --mode all --bundle demo.example.com
```

Validated on 2026-12-21 against HAD-W32 API 26 / HarmonyOS 7.0.0.130:
`app` logged `trust: mode=app ca=.../trust-ca.pem app=1 system=0` and exposed
`cert_dir=<empty>`; custom root/HostName chain passed, public/self/expired/
wrong-host failed. `both` logged `trust: mode=both ... app=1 system=1` and
exposed `/system/etc/security/certificates`; custom and public passed, while
self/expired/wrong-host failed.

Positive OCSP fixture validated on 2026-12-29 against the same HAD-W32 API 26
device in both `app` and `both` modes (`trust-probe matrix (app both) OK`):
`TRUSTPROBE chain revoc_ocsp_good ok=True status=[] ... ocsp_good_requests=1`,
`TRUSTPROBE case revoc_ocsp_good ok=True err=-`, and
`TRUSTPROBE revocation extended missing_crl_requests=1 timeout_accepts=1
ocsp_requests=1 ocsp_good_requests=1`. The embedded positive response
`revoc-ocsp-good.ocsp` is valid through 2036 (leaf serial
`3A578320D7C214457E519D720A3ACAD3B07FE4B3`); the existing 404 OCSP leaf remains
on port 58081 and the positive responder is on loopback port 58083.

## API 20/23/26 container env validation

`run-container-cases.sh` drives the same probe on the DockerHarmony API 20/23/
26 userlands with a hashed system-root directory to simulate the host
environment:

```text
API 20 (ghcr.io/hqzing/dockerharmony:6.0): app PASS, both PASS
API 23 (ghcr.io/hqzing/dockerharmony:6.1): app PASS, both PASS
```

`app`: custom root accepted; system-root/self/expired rejected.
`both` with `SSL_CERT_DIR=<hashed system-root dir>`: custom and system roots
accepted; self/expired rejected. The container run uses `TRUSTPROBE_CHAIN_ONLY=1`
because minimal container userlands do not provide the HAP host/TLS network
path; `selftest-host-trust.sh` covers the host policy translation itself.
The hosted `ohos-dockerharmony-matrix` workflow runs this matrix for API 20/23/26
on `ubuntu-24.04-arm` using `test/trust-probe/container/Container.csproj`.
Run `50788219650` (commit `45a9cfd`, 2026-12-21) completed **success** with the
ICU/loader, TZDIR and trust `app`/`both` chain checks across all three API bands.
