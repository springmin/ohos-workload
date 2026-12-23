# hello-web — OpenHarmony ASP.NET Core/Kestrel device test

A minimal `Microsoft.NET.Sdk.Web` app packaged as a HAP. It is the device
end-to-end test for the `Microsoft.AspNetCore.App.Runtime.openharmony-arm64`
pack:

- `GET /` → `Hello Web!`
- `GET /health` → `ok`
- `GET /api/ping` → `pong` (MVC controller path; JIT only — MVC is not AOT-compatible)
- `GET /razor` → HTML rendered through the Razor view engine (JIT only)
- `GET /hub` → SignalR JSON hub (`Echo`/`Add`), negotiated and invoked over WebSocket (JIT only)
- `GET /blazor` → Blazor Server hub negotiate endpoint (JIT only)
- `GET /blazor/render` → a Razor component rendered through `HtmlRenderer` (JIT only)
- `GET /login`, `/logout`, `/secure` → cookie authentication (JIT only; `/secure` is 401
  before login and 200 after)
- `GET /dp/protect?value=...`, `/dp/unprotect?token=...` → DataProtection round-trip; keys
  persist under the HAP files dir, so a token survives a force-stop/restart (JIT only)
- `GET /ws` → WebSocket text echo
- `GET /sha1` → SHA-1 of `ping`; also exercises the crypto stack that the
  WebSocket handshake uses
- `GET /diagnostics` → JSON with the RID, invariant globalization state, and
  `System.Net.Quic` / HTTP/3 availability.
- Cleartext HTTP/2 (h2c) on `127.0.0.1:5081` and HTTPS with HTTP/1.1 + HTTP/2
  (ALPN) + HTTP/3 (QUIC, via `libmsquic`) on `127.0.0.1:5443`, using a
  self-signed certificate generated at startup, alongside the HTTP/1.1 listener
  from `hello-web-url.txt`.

The app targets `net11.0-openharmony26.0`, so the workload's
`KnownFrameworkReference` selects the OpenHarmony ASP.NET Core runtime pack
(11.0.1 in workload 1.0.6) rather than the SDK-band `net11.0` pack. The HAP
packaging stages the shared framework into `libs/arm64-v8a` and `dotnet.zip`.

## Build only

```sh
dotnet publish hello-web.csproj -c Release -r openharmony-arm64 \
  -p:OpenHarmonyHapPackage=true -p:OpenHarmonyHapSigning=false \
  -p:OpenHarmonyBundleName=mauidemo.dotnet.springmin.com \
  -p:OpenHarmonyRuntimeMode=jit -p:OpenHarmonyFeatures=network
```

The unsigned HAP is under
`bin/Release/net11.0-openharmony26.0/openharmony-arm64/hello-web-unsigned.hap`.
The `network` feature declares `ohos.permission.INTERNET` with reason/usedScene.

## Device run

```sh
sh run-device.sh --mode jit --device <hdc-target>
# AOT needs the NativeAOT packs (fetch into a local feed first):
sh ../sdk-ohos/eng/ohos-install/fetch-nativeaot-packs.sh /tmp/ohos-aot-feed
AOT_PACKS_FEED=/tmp/ohos-aot-feed sh run-device.sh --mode aot --device <hdc-target>
# The AOT variant drops Controllers/, Hubs/, Views/ and Components/ and checks the
# minimal API + WebSocket only.

# AOT WebSocket/SHA-1 needs static OpenSSL on OpenHarmony (the pack shim tries to
# dlopen libssl.so.3, which the image does not have). Build the direct archive once:
runtime-ohos/scripts/build-ohos-aot-static-openssl.sh \
  --openssl-dir $HOME/.harmonybrew/Cellar/openssl@3/3.5.10 \
  --icu-dir $HOME/.harmonybrew/Cellar/icu4c@79/79.1 \
  --out-dir /tmp/ohos-aot-static-openssl
AOT_STATIC_OPENSSL_DIR=/tmp/ohos-aot-static-openssl \
AOT_PACKS_FEED=/tmp/ohos-aot-feed sh run-device.sh --mode aot --device <hdc-target>

# createdump gate (JIT only; NativeAOT has no CoreCLR/DAC). The listener receives
# the DiagClient status + dump on 127.0.0.1:5090 and writes a ~2 GB file to out/.
sh run-device.sh --mode jit --device <hdc-target> --dump

# AOT negative control: expect DiagClient to report createdump missing without crashing.
sh run-device.sh --mode aot --device <hdc-target> --diag-status

# auth + DataProtection gate: cookie login, protected key round-trip, then a
# force-stop/start and a second unprotect to prove the key ring persisted.
sh run-device.sh --mode jit --device <hdc-target> --auth
```

The script publishes, signs, installs, starts the ability, forwards
`tcp:5080`/`tcp:5081`/`tcp:5443` with `hdc fport` **unless the hdc target is the
local host** (`127.0.0.1`/`localhost`/`::1`), and polls `/health`, `/`,
`/api/ping`, `/ws`, `/razor`, `/blazor/render`, `/hub`, `/blazor`,
`/diagnostics`, the h2c port, HTTPS/HTTP/2, and HTTP/3 (local target only;
`hdc fport` cannot forward UDP). When the app
and the host are the same machine, the app already listens on host loopback;
adding `fport` would bind `127.0.0.1:5080` first and make Kestrel fail with
`address already in use`.

Signing is the usual device trust gate:

- `SIGN_MODE=device` (default) uses the SDK debug profile/test keystore. A
  retail/consumer device may reject it with `fail to verify pkcs7 file`
  (code 9568257); that is a trust problem, not a Kestrel failure.
- `SIGN_MODE=huawei` uses the DevEco auto-signing config and `OHOS_ENC_PWD`.
  The sign-for-device default config dir is `$HOME/Documents/ohos/config`; pass
  the real one with `SIGN_ARGS`, e.g.
  `SIGN_MODE=huawei SIGN_ARGS="$HOME/.ohos/config" OHOS_ENC_PWD=...`.
- `SIGN_MODE=release` uses AGC release material (or `OHOS_RELEASE_*`).

The script fails fast on install/signature errors and only uninstalls the app
when `--uninstall` is passed. The HAP uses the SDK pack's default
`mauidemo.dotnet.springmin.com` bundle because the bundled ArkTS shell is
compiled for that bundle; a custom bundle requires rebuilding the shell with
`scripts/build-arkts-shell.sh`.

## Diagnostics contract

`/diagnostics` returns a JSON object with:

```json
{"rid":"openharmony-arm64","framework":".NET 11.0.x","invariant":true,
 "culture":"","quic":false,"http3":false}
```

`quic`/`http3` are `false` unless the HAP carries an OHOS-built
`libmsquic.so` (pass `MSQUIC_LIB=<path>/libmsquic.so` to `run-device.sh`; the
`msquic-ohos` build embeds OpenSSL statically). The test only fails on a
mismatch when `--expect-quic` is passed; otherwise it logs a note.
