# OpenHarmony x64 / KaihongOS 6.1：12.0 / Sdk 1.0.11 同步候选回归验证单

> **2027-01-01 后续更新：** 本文记录历史候选 `1.0.24` / Sdk `1.0.11`（bundle
> `f8c5b334...`，Sdk nupkg `23eef502...`）的 V0–V7 设备回归证据。包含 x64 API<23
> fail-closed 的重建候选已升版为 workload manifest `1.0.25` / Sdk `1.0.12`
> （bundle `cc04d93d...`，Sdk nupkg `eb250114...`），已通过
> `verify-x64-workload-bundle.sh --require-x64`、安装升级（1.0.24/1.0.11 ->
> 1.0.25/1.0.12）与 API 22 失败/API 23 成功构建验证，并于 2027-01-02 在 stock
> KaihongOS 6.1.2.00 x86_64/API 23 VM 完成 **V0–V7 PASS**（结果包 `14e5a361...`、
> 报告 `a7565859...`）；详见 `docs/openharmony-x64-1.0.25-regression-validation.md`。

**状态：** 已完成 — 2027-01-01 x86_64 / KaihongOS 6.1.2.00 VMware handoff 补跑，
**V0–V7 全部 PASS**（V7 为可选补充项；结果与证据见第 6 节）。
本文档提交到 `ohos-workload` `feature/openharmony-12`；原为 x86 机器执行清单。
**目的：** 验证 12.0 / 1.0.24 发布线同步后的 **x64 host / UI shell / targets**
在 x64 运行时没有回归。
**范围说明：** 这是一次 bounded x64 feasibility 回归，不是 x64 发布/GA 声明；
arm64 API 20/23/26 的本地双设备验证已完成，见
`runtime-ohos/docs/plans/2026-12-31-ohos-local-pc-phone-test-results.md`。

详细的环境准备（VMware/UEFI/3D/KaihongOS 6.1 安装、HDC/串口、测试包校验、结果采集）
沿用 `docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md`；本文档只给出
**1.0.11 同步候选的增量输入、构建命令、回归矩阵和验收记录**。

---

## 1. 本次同步改了什么（需要 x64 回归覆盖的点）

2027-01-01 将 11.0.2 batch 2/3 修复同步到 12.0 / `1.0.24` / Sdk `1.0.11`：

- x64 host `libopenharmonyhost.so` 重建：`466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077`
  （404,304 B）。包含：
  - 同 JS 线程 `HostCallJs` 直接回调（避免回调自锁/输入冻结）；
  - 仅 `RTLD_NOLOAD` 的 a11y provider 解析（`dlsym(RTLD_DEFAULT, ...)` 后只查已加载
    `libace_ndk.z.so`，不 fresh-load）；
  - 12.0 分支自身的 TZDIR 环境契约（`TZDIR=<filesDir>/tzdata`）。
- UI shell `modules.ui.abc` 重建：`0a72c956e3d167275c2b06379ef8b9c2992e2f82838c61614437acbae78e994d`
  （647,516 B），包含 `createShellSubWindow` guard、`import lazy` 可选 Kit、print URI
  转换（`fileUri.getUriFromPath`）和 `accessibilityDiagnostic` 显示。
- Headless shell 未变：`51ebc414d4de1db478478ff050751431c6b1d697cd13efb85c6c3923137d3891`
  （32,908 B）。
- `OpenHarmony.Hap.targets` / `string.json` 网络 feature 增加 `GET_NETWORK_INFO` 与
  `permission_reason_network_info`（默认 `OpenHarmonyFeatures=network` 应包含两权限）。

x64 侧需要确认：新的 host 能加载、TZDIR/环境/回调/a11y 路径无回归，
新 UI shell 在 x64 上绘制/输入/无障碍/子窗口 guard 行为正常，打包出的 HAP 含新 host/abc
和正确权限。

---

## 2. 输入产物

### 2.1 源码

- 仓库：`ohos-workload`
- 分支：`feature/openharmony-12`
- 需要包含：`334d582`（fix）、`436379b`/`25ef337`（docs）以及本验证文档；
  `git log --oneline -5` 确认最新提交包含本文件。

### 2.2 候选 bundle（本地未发布 dev repack）

- 文件：`openharmony-workload-1.0.24.tar.gz`
- 大小：93,647,456 B
- SHA256：`f8c5b3349c3955c583dd3833a3aa1ff17490cfef6955e06ca22d62b7329bf10f`
- 说明：该 bundle 已在原开发机归档（同时含 `Microsoft.OpenHarmony.Sdk.1.0.11.nupkg`
  与证据包）；**不是**已发布的 GitHub release。x86 机器通过共享目录/U盘/`scp` 等方式取得
  压缩包后，按下面校验值核对即可，不要从旧 `1.0.23` bundle 取 1.0.10 包代替。
- 包内相关文件（供核对）：
  - Sdk 1.0.11 nupkg（47,877,299 B）SHA256
    `23eef502850fa0b159d06b213e9bb8e919cbbea325f50b47ffe936a1f94a3110`
  - `Microsoft.NETCore.App.Runtime.openharmony-x64` /
    `Microsoft.AspNetCore.App.Runtime.openharmony-x64` 仍为 `12.0.0-dev`
    （含 HTTP/3 客户端修复的 `System.Net.Http.dll`；不要用旧缓存包替换）。
  - feed 中包含 `Microsoft.AspNetCore.App.Internal.Assets.12.0.0-dev.nupkg`
    （离线静态 Web 资源还原所需）。

### 2.3 校验与安装到测试 SDK（Linux x64 构建机）

```sh
sha256sum openharmony-workload-1.0.24.tar.gz
# 期望 f8c5b3349c3955c583dd3833a3aa1ff17490cfef6955e06ca22d62b7329bf10f

tar -xzf openharmony-workload-1.0.24.tar.gz
./openharmony-workload-1.0.24/install-ohos-workload.sh \
  --dotnet <sdk12-x64-root>/dotnet \
  ./openharmony-workload-1.0.24

<dotnet> workload list
# 期望：openharmony 1.0.24/12.0.100；Sdk 1.0.10 被 1.0.11 替换/回收
```

安装后核对安装包内关键文件（必须全部匹配）：

```sh
SDK=<sdk12-x64-root>/packs/Microsoft.OpenHarmony.Sdk/1.0.11
sha256sum "$SDK/hosts/x86_64/libopenharmonyhost.so"
# 466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077
sha256sum "$SDK/hosts/arm64-v8a/libopenharmonyhost.so"
# 44020cab58e11d3011454dc7551a18f50bc5de74a35238a56764e0d64e3fc823
sha256sum "$SDK/templates/ets/modules.ui.abc"
# 0a72c956e3d167275c2b06379ef8b9c2992e2f82838c61614437acbae78e994d
sha256sum "$SDK/templates/ets/modules.abc"
# 51ebc414d4de1db478478ff050751431c6b1d697cd13efb85c6c3923137d3891
grep -Fq 'Include="ohos.permission.GET_NETWORK_INFO"' "$SDK/targets/OpenHarmony.Hap.targets" && echo OK
grep -Fq 'permission_reason_network_info' "$SDK/templates/resources/base/element/string.json" && echo OK
```

---

## 3. 构建新的 x64 探针（使用 Sdk 1.0.11）

前提：Linux x64 构建机已安装上面的 12.0 测试 SDK/workload、OpenHarmony SDK/NDK
（`OpenHarmonySdkRoot` 或 `OHOS_SDK_ROOT`）、本地 feed（即解包后的 bundle `feed/`），
以及可选的 tzdata 目录和 x86_64 `libmsquic.so`。

> 注意：`test/x64-probes/build-probes.sh` 的默认 `OPENHARMONY_SDK_PACK_VERSION` 仍为
> `1.0.10`（服务已发布 r9/CI 兼容）；本次验证 1.0.11 **必须显式指定**版本和 abc 路径，
> 否则脚本的 abc 校验会故意失败，防止把旧 shell 当新 shell 测。

在 `ohos-workload` 仓库根目录执行：

```sh
BUNDLE_DIR=<解包目录>/openharmony-workload-1.0.24
OPENHARMONY_SDK_PACK_VERSION=1.0.11 \
X64_ARKTS_SHELL_ABC="$PWD/packs/Microsoft.OpenHarmony.Sdk/1.0.11/templates/ets/modules.ui.abc" \
X64_DOTNET=<sdk12-x64-root>/dotnet \
X64_LOCAL_FEED="$BUNDLE_DIR/feed" \
X64_TZDATA_DIR=<tzdata/zoneinfo目录> \
X64_MSQUIC_LIB=<x86_64 libmsquic.so> \
X64_PROBE_OUT=dist/x64-probes-1.0.11 \
sh test/x64-probes/build-probes.sh --sign
```

- 如果没有 `libmsquic.so`，可去掉 `X64_MSQUIC_LIB`，但需在结果中如实记录
  `diagnostics=ok(quic=false)` / `https-h3=ok(skipped:quic-unsupported)`；
  本回归建议带 `libmsquic.so` 以覆盖 1.0.24 的 HTTP/3 客户端修复路径。
- 没有 `tzdata` 时不能完整验证 TZDIR 回归，建议从目标镜像 `/usr/share/zoneinfo` 或已有
  tzdata 包提供 `X64_TZDATA_DIR`。
- MAUI 探针：增加 `--with-maui`，并设置 `X64_MAUI_LIBS=<net12.0-openharmony23.0 MAUI
  slice 程序集目录>`（或按 `test/x64-probes/README.md` 的本地 `UseMaui=true` 路径构建
  后取得 `x64hap-maui` HAP）。MAUI 探针是验证新 UI abc 绘制/输入/a11y/子窗口 guard 的
  必选项；若构建机确实没有 MAUI 库，请明确记录该项未执行，不要用旧 2026-12-28 kit 的
  `x64hap-maui.hap` 冒充新 shell 结果。
- V7 WebView 补充探针：同一 `X64_MAUI_LIBS` 下增加 `--with-webview` 构建
  `x64hap-webview.hap`；目标机用 `sh run-x64-probes.sh webview` 运行（离线
  `HtmlWebViewSource` 后访问 `https://example.com/`，单独记录，不并入离线 `all`）。
- 构建完成后核对新 HAP 内嵌信息（每个 HAP 都应一致）：
  ```sh
  unzip -p dist/x64-probes-1.0.11/x64hap-webfull.hap libs/x86_64/libopenharmonyhost.so | sha256sum
  # 期望 466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077
  unzip -p dist/x64-probes-1.0.11/x64hap-webfull.hap ets/modules.abc | sha256sum
  # 期望 0a72c956e3d167275c2b06379ef8b9c2992e2f82838c61614437acbae78e994d
  unzip -p dist/x64-probes-1.0.11/x64hap-webfull.hap module.json | python3 -c \
    'import json,sys; d=json.load(sys.stdin); print([p["name"] for p in d["module"]["requestPermissions"]])'
  # 期望含 ohos.permission.GET_NETWORK_INFO（默认 network feature）
  ```
- 旧 2026-12-28 `x64-kaihongos-test-kit` 内的 HAP 使用旧 shell `32e40841...`，
  不能作为本次 1.0.11 回归证据。

---

## 4. 在 x86-64 / KaihongOS 6.1 目标上执行

1. 按主手册准备官方 KaihongOS 6.1 x86 镜像/VMware（或等价 OpenHarmony x64 API 23 设备），
   不要修改系统分区、不要注入测试权限/根证书、不要设置 `DOTNET_*`/`COMPlus_*` 绕过项。
2. 将新构建的探针 HAP 与 `test/x64-probes/kit/` 的脚本
   （`run-x64-probes.sh`、`collect-x64-results.sh`、`verify-x64-kit.sh`、
   `verify-x64-kit.ps1`）放入同一 kit 目录，生成 `SHA256SUMS` 后传到目标机。
3. 可只跑本次回归需要的模式（不需要把旧 console AOT HAP 混进来）：
   ```sh
   sh run-x64-probes.sh env
   sh run-x64-probes.sh tls
   sh run-x64-probes.sh webfull
   sh run-x64-probes.sh maui
   # 按手册交互/等待 300 s 后：
   sh run-x64-probes.sh maui-collect
   sh run-x64-probes.sh capture
   sh collect-x64-results.sh
   ```
   若 kit 目录也包含与新 pack 一起重建的 `x64hap-console-jit.hap` /
   `x64hap-console-aot.hap`，可额外运行 `sh run-x64-probes.sh baseline`。

### 4.1 通过/记录矩阵（本次 1.0.11 回归）

| 编号 | 项目 | 预期/判定 |
| --- | --- | --- |
| V0 | 版本/哈希/权限 | bundle、Sdk 1.0.11、x64 host `466297ea...`、UI abc `0a72c956...`、headless `51ebc414...` 完全匹配；HAP manifest 含 `GET_NETWORK_INFO` |
| V1 | x64 host 加载 / TZDIR / TLS | `tlsdiag` 结果文件生成；`X64_HAP_TLS_DIAG_RESULT` 带 `zones=419`、Europe/Berlin 时差正确；custom TLS 1.3 正向、self/expired/wrong_host 拒绝；CRL good/revoked 正确；stock 镜像 system 夹具 `PartialChain`/`AuthenticationException` 记录为预期负向；`PROCDIAG`/`CREATEDUMP`/`PROCBLOCK` 如实记录 |
| V2 | x64 host + ASP.NET Core loopback | `webfull` 连续两次（不卸载、`force-stop` 后重跑）：两次 `passed=23 failed=0`，run1 `dp-persist=ok(new)`、run2 `dp-persist=ok(reused)`；带 libmsquic 时 `https-h3=ok(http/3)`、`quic-loopback=ok(loopback)`、`quic-kestrel=ok(alpn=h3)`；无 `THREAD_BLOCK`/崩溃 |
| V3 | 新 UI abc / MAUI 图形/a11y/像素 | `state=drawn` / canvas present；无障碍 `nodes=9` 与 roles 正常、announce 正常；`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`；Tap/Swipe/Button/Entry（输入 `x64probe`）上报正常 |
| V4 | 新 host a11y 策略 | 记录 `accessibilityStatus` 与 provider 诊断：若 API 23 镜像导出 provider 且 attach 成功应为 status 1/provider attached；若 API 23 缺符号/拒绝则为 status 4 + 明确 `provider API unavailable/refused`（fail-closed，不得崩溃/不得影响 WebView）；同时 `webfull` 正常证明未引入新故障 |
| V5 | 子窗口 guard | 约 300 s 后 `OpenWindow` 不崩溃；已知 KaihongOS 6.1 x86 镜像预期 `subwindow:Failed:...code=801`（`createSubWindowWithOptions` 返回 undefined、`window.findWindow` 失败）；如当前镜像已支持则如实记录成功行为 |
| V6 | 采集/长稳 | 无本应用 `APP_FREEZE`/`CppCrash`/`JsError`/`THREAD_BLOCK`/`LIFECYCLE_TIMEOUT`；10 分钟运行稳定；`snapshot_display`/`uitest dumpLayout`/`screenCap` 基线如实记录；结果包可回传 |
| V7 | 离线/联网 WebView 冒烟（可选补充） | 可在 x64 上确认离线 `HtmlWebViewSource` 与 HTTPS WebView 正常；**2027-01-01 起已有 durable 探针** `test/x64-probes/webview/`（`build-probes.sh --with-webview`，kit `webview` 模式，HTTPS 阶段访问 `https://example.com/` 属公网例外，不纳入离线 `all`）；未执行时明确标注 |

### 4.2 结果回传格式

回传 `collect-x64-results.sh` 生成的 `x64-kit-results-<timestamp>.tar.gz`（内含
`env.txt`、`tlsdiag-result.txt`、`webfull-run1/2-result.txt`、`maui-result-*.txt`、
`webview-offline-result.txt`/`webview-final-result.txt`（执行 V7 时）、
`*-status.txt`、`capture/`、失败日志等），并在记录中填写：

- 测试机信息、KaihongOS 镜像版本/SHA256、内核/API/型号；
- 候选 bundle / Sdk 1.0.11 / 新 host/abc 的校验结果；
- 每个 V0–V7 的 PASS/FAIL/记录、原始结果行与证据文件路径；
- 任何偏差（包括 a11y status 数值、子窗口 `801` 或成功、`https-h3` 是否跳过、
  `snapshot_display` 基线结果）。

---

## 5. 失败即停/不要做的事

- 哈希不一致：停止测试，重新传输/构建，不要改 `SHA256SUMS` 或用旧 1.0.10 包替代。
- 不要修改 stock 镜像系统分区、权限策略、系统根证书库，也不要为 createdump 设置
  `PR_SET_DUMPABLE`；按主手册分节记录平台预期边界。
- 不要把这个候选包当作已发布产物或 x64 GA/商店支持结论；V0–V6 离线基线不访问公共互联网
  （V7 可选补充按第 6 节记录使用 `https://example.com/` 的公网例外）。
- 若发现新 host/abc 的 x64 回归，请保留完整 hilog/结果文件并反馈，不自行覆盖已归档的
  1.0.24/1.0.11 产物（下次修复应进入新版本号）。

---

## 6. 执行结果（2027-01-01 handoff 补跑，V0–V7 PASS）

**测试环境：** stock KaihongOS 6.1.2.00 x86_64（OpenHarmony-6.1.0.35，API 23，Release，
`x86_64_system`），VMware Workstation VM，8 vCPU / 16 GB，1280×800，NAT。

**输入与产物：**

- handoff 包：`x64-regression-handoff-20270101.zip`（98,485,926 B，SHA256
  `ca8ae44d9b6f4da6c7b047f9d72ead6241bf7d7c58966f95a747c486aea317b5`）；内含精确候选
  bundle `openharmony-workload-1.0.24.tar.gz`（`f8c5b334...`，Sdk 1.0.11 nupkg
  `23eef502...`）、27 个 MAUI x64 slice DLL、`libmsquic.so`（`ff9d6417...`）、probe 源
  （仅额外 patch `maui-soak-wait-15m.patch`）、release-profile 签名脚本与目标机一键脚本。
- x86 构建机重新构建并 release-profile 签名 webfull/tlsdiag/maui 三个 HAP：
  `verify-x64-haps.py` 全部 PASS、`verify-x64-kit.sh` OK；x64 host `466297ea...`、
  arm64 host `44020cab...`、UI abc `0a72c956...`、headless abc `51ebc414...`、
  `INTERNET` + `GET_NETWORK_INFO`、webfull `libmsquic.so ff9d6417...`、tlsdiag
  `tzdata.zip`（UTC/Etc/UTC/Europe/Berlin）均匹配；MAUI HAP 含全部 27 个 MAUI DLL（7 个
  核心程序集精确哈希）。
- 外部更新版报告：`x64-1.0.11-regression-handoff-report.md`（含 V0–V7），SHA256
  `fb95f363b512f320c16c3e13b35b37ab4c4f73b07db50723922501fc03aeb7e8`（替代此前 V0–V6
  版 `e5f8c335...`）。
- V0–V6 结果包：`x64-kit-results-20270101-175318.tar.gz`，SHA256
  `81b9b9ef6262fc4556e9f9b1347714efddf9e5876ad82c83b722e50919033a8b`。
- V7 结果包：`x64-v7-results-20270101.tar.gz`，SHA256
  `f5d5b049c5390933207fc3981bb3c9c0fca0b85363264ffac9f88cd26f264343`。
- 本地持久归档：`/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.24-1.0.11-20270101/evidence/x64-handoff-20270101.tar.gz`，
  SHA256 `fa917e927bfee0ffd0f33244900b3614708e7aa36db76eb6d571ddeb9c8d0a1a`（含报告、
  两份结果包、两份解压结果与独立复核 `VERIFICATION.md`）。

**结果矩阵：**

| 编号 | 项目 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| V0 | 版本/哈希/权限 | **PASS** | 报告记录以上 bundle/Sdk/host/abc/权限/MAUI DLL/msquic/tzdata 校验、三个 HAP release-profile 签名 + `verify-app`、`verify-x64-haps.py`/`verify-x64-kit.sh` 全通过 |
| V1 | x64 host / TZDIR / TLS | **PASS** | `X64_HAP_TLS_DIAG_RESULT ok`、`cultures=860`；custom chain/TLS1.3 通过；stock system `PartialChain`/`AuthenticationException` 预期负向；self/expired/wrong_host 拒绝；`REVOCATION ok=True good=1,revoked=1`；`zones=419`，Berlin `jan=01:00:00,jul=02:00:00`；`PROCDIAG self_mem open=False`；`CREATEDUMP exit=255 exists=False`；`PROCBLOCK dumpable_before=0`；`run_app exited: 0` |
| V2 | x64 host + ASP.NET Core loopback | **PASS** | 两次 `passed=23 failed=0`；`dp-persist=ok(ok(new))` → `ok(ok(reused))`；`https-h3=ok(ok(http/3))`；`quic-loopback=ok(ok(loopback))`；`quic-kestrel=ok(ok(alpn=h3))`；diagnostics `quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true`；两次 `run_app exited: 0` |
| V3 | 新 UI abc / MAUI 图形/a11y/像素/输入 | **PASS** | `state=drawn`、`nodes=9`、`roles=button=1+group=5+text=2+textInput=1`、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`、`display=1280x800@1.00`；`tapped`、`swiped:Left`、`button-clicked`、逐字符输入最终精确 `entry-text:x64probe`；最终 `draws=16942` |
| V4 | host a11y 策略 | **PASS** | `[maui] accessibility provider status=1 (1=attached, ...)` 与 `[maui] accessibility: per-window action listener registered`；webfull 无新增故障/崩溃 |
| V5 | 子窗口 guard | **PASS** | `subwindow-open:requested` → `subwindow-open:returned` → `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`；无未捕获 shell/subwindow 异常或崩溃 |
| V6 | 采集/长稳 | **PASS** | 输入后 600 秒 soak（实际 601 s，`maui_pid=19092` 存活，`draws` 2→16942）；hilog 6751 行，`APP_FREEZE/CppCrash/JsError/THREAD_BLOCK/LIFECYCLE_TIMEOUT/FATAL/SIGSEGV/SIGABRT/jscrash/cppcrash` 均 0；capture JPEG/PNG 1280×800、layout title `x64hap-maui` + XComponent `[211,146][1068,645]` + TextInput `x64probe`；`soak-metadata.txt`/`hilog-session.txt`/结果 tar 齐全 |
| V7 | 离线/联网 WebView 冒烟（可选补充） | **PASS** | 自建补充探针 `x64hap-webview.hap`（sha256 `95a52c6ad97e16caecf3ac458d92f8afa630ba8280fd0f8ae998130128d44cb0`，复用精确 Sdk 1.0.11/exact host `466297ea...`/UI abc `0a72c956...`/27 个 MAUI DLL，release-profile 签名 `verify-app success`）；离线 `HtmlWebViewSource` `result=Success`，DOM `V7-HTML-OK`/`V7_offline_HtmlWebViewSource`；随后 `https://example.com/` `result=Success`，DOM `Example_Domain`/`https://example.com/`，`https-ok`、`final offline=ok;https=ok`；离线/在线截图 1280×800、`online-layout.json` Web 正文、a11y status=1、`bm-dump.txt` 含 `INTERNET`+`GET_NETWORK_INFO`、hilog 6709 行 fatal/crash/ANR 类标记均 0 |

**偏差与说明：**

- 本次外部回传仅含报告与结果 tar，未含 x86 构建侧 `build-provenance.txt`/HAP 二进制；
  V0 以及 V7 HAP 的哈希按报告与 fail-closed 构建脚本/校验记录复核（V7 结果包提供
  result/DOM/截图/layout/status/hilog/bm-dump 证据）。
- V7 是 handoff 未自带 probe 的可选补充项，使用自建 `x64hap-webview.hap`；为验证联网
  HTTPS WebView，通过 VM NAT 访问了 `https://example.com/`，属公网冒烟，超出 V0–V6 的
  离线范围；V0–V6 期间未访问公网。
- 本次 handoff 使用 release-profile 签名（`sign-hap-release.sh`）；未使用
  `build-probes.sh --sign` 的 debug profile（其 `dumpable=1` 会导致 createdump/tlsdiag
  挂起）。
- 目标机缺少 `tr` 导致 live `dumpLayout` 自动原点解析出现非致命 WARN，回退默认
  `(211,146)`；实际保存的 `layout-maui-input.json` 证明 XComponent 原点就是
  `(211,146)`，所有 `uitest` 命令 rc=0、交互命中。
- hilog 中平台 `Ace SegmentButton getAccessibilityDescription` 的已有 `TypeError` 噪声在
  tlsdiag/webfull/maui/v7 启动时均出现，与 V5 子窗口 guard 无关；guard 本身为受控
  `code=801` 无异常。
- V7 当时为自建补充探针；2027-01-01 已将源码/构建/kit 模式固化到
  `test/x64-probes/webview/`（`--with-webview` / kit `webview`），并用离线契约测试与
  bundle/API 契约测试固定（见 `docs/openharmony-x64-support-matrix.md`）。
- 范围仍为 bounded x64 feasibility 回归，不构成 x64 发布/GA 声明；官方 11.0.2 packs 仍按
  计划等待（预计 2027-01-12），冻结分支与已发布资产未改动。
