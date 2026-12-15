# rc.2 线交接说明（2026-09-29）

> **2026-11-12 环境注记**：`26.0.0.18_1/18_2` 已从本机移除，当前唯一 SDK 为 38
> （`~/.harmonybrew/opt/ohos-sdk` -> `Cellar/ohos-sdk/26.0.0.38`）。本文以下出现的
> `Cellar/ohos-sdk/26.0.0.18_2` 等路径是当时的实测记录，仅作历史证据，不再是当前命令；
> 当前脚本默认 `opt/ohos-sdk`，签名统一走 `scripts/sign-for-device.sh`（已隔离宿主
> `OPENSSL_CONF`）。
>
> **2026-10-14 更新（官方 rc.2 重切 ✗）**：三仓推进到**官方 rc.2（`.105`）**并重发 ✗——
> SDK `11.0.100-rc.2.26504.105`、runtime/aspnetcore `11.0.0-rc.2.26504.105`（`-ohos`＋`-openharmony`
> 线均齐 ✗）；**workload bundle 重打为 `1.0.0-preview.29`**（packs 随动 `.105` ✗：BCL/Aspnet 均
> `.105` ✗；`.28` 保留历史 ✗）——**kit/测试方请把引用从 `preview.28` 更新到 `preview.29`** ✗。
> 锚：SDK `0f668e89…`／runtime `a228fa81…`／bundle `21e2d128…`（selfsign `a403a1b4…` 不变 ✓）。
> 设备实测 ✓：install rc=0；`dotnet --info`＝`.105`／`OS Platform: Linux`／workload `.29`；
> hello publish＋真机运行 rc=0 ✓。发布面：`workload-1.0.0-preview.29`✗／rolling `workload-latest`✗／
> SDK `.105` `-ohos` 附挂＋合并 SUMS✗／镜像 `-openharmony` 同步 ✓（kit 套件本轮未动 ✗，待窗口重出 ✗）。
>
> **2026-10-14 kit #57（RC2-OFFICIAL 重切）✓**：kit 按官方线重出——构建位 = `~/.dotnet.rc2-105`
> （SDK `.105` + workload `.29`），7 hap 全 AOT（`.105` BCL + `.105` AOT packs）；kit
> `70,428,755 B / bc0e8c47…`（tree `a1d72306…`），与已发布 `.29` bundle（`21e2d128…`，复用/三形态锚一致）
> 配对；JIT/interp 件（CG2-R2R / FIXRR 卡）与 AOT-STARTUP 卡随本刀补齐。判定点 =
> `runtime-ohos docs/plans/2026-10-14-ohos-tester-handoff-kit57.md`。
>
> 面向 kit/测试方与后续维护者。当前产品线 = **rc.2 官方戳（`.105`）**（SDK `11.0.100-rc.2.26504.105`，
> workload `1.0.0-preview.29`），与上游官方 rc.2（`.105`）对齐。
> rc.1 线（`11.0.100-rc.2.26451.109` / workload `preview.24`）仍在设备 `~/.dotnet` 保留作回滚。

## 安装（设备）

```sh
# 新目录安装（OHOS 不可覆盖已签名文件：避免复用旧目录）
INSTALL_DIR="$HOME/.dotnet.rc2" sh sdk-ohos/eng/ohos-install/install-dotnet-ohos.sh sdk
# 如需本地文件/离线：install-dotnet-ohos.sh <local.tar.gz>，并
#   TARBALL_SHA256=<sdk tar sha>  WORKLOAD_BUNDLE=<bundle.tar.gz>  WORKLOAD_SHA256=<bundle sha>
# 安装器会自动安装 workload（默认取最新 workload-* release；可用
#   WORKLOAD_BUNDLE / WORKLOAD_RELEASE_TAG 显式指定）
```

**已验证**（`~/.dotnet.rc2-112`，2026-09-29）：`dotnet --info` = `11.0.100-rc.2.26451.112` /
RID `openharmony-arm64`；workload `openharmony 1.0.0-preview.28/11.0.100-rc.2`；
`net11.0-openharmony20.0` build+publish、真机运行 `rc=0`。

## 发布面（sdk-ohos / runtime-ohos releases）

| 资产 | 说明 |
|---|---|
| `dotnet-sdk-11.0.100-rc.2.26451.112-openharmony-arm64.tar.gz` | SDK redist（锚 `c90f758e…`；每次发布重跑会重建 → 锚需重测） |
| `dotnet-runtime-11.0.0-rc.2.26451.112-openharmony-arm64.tar.gz` | runtime（锚 `1e068b05…`） |
| `openharmony-workload-1.0.0-preview.28.tar.gz` / `…-latest.tar.gz` | workload bundle（sha `155960f4…`；同字节，latest 滚动） |
| `selfsign-linux-x64` | 宿主预签工具（x64） |
| `-openharmony` 分发线 | `v11.0.0-rc.2.26451.112-openharmony`（runtime，19 资产）等，镜像自 `-ohos` 线 |

## 已知事项（使用注意）

1. **device selfsign：已重上（设备自建版）** ✓（2026-09-29）：跨构建版曾 SIGSEGV 被撤下；
   现资产 = 在设备上用修复版 SDK 本地 AOT 构建（未签名剥离版，6,321,296 B / `a403a1b4…`）——
   安装器会自动 `bootstrap_selfsign` 后用其签署整个安装树 ✓（端到端实测
   `signed=28 already_signed=1 failed=0`）。`SELFSIGN_SHA256` 已重锚（fail-closed 恢复 ✓）。
   `binary-sign-tool` 回退仍保留；设备上可用实例：
   `~/.harmonybrew/Cellar/ohos-sdk/26.0.0.18_2/bin/binary-sign-tool`
   （`~/.harmonybrew/bin` 的 shim 实测不可靠；安装时把 Cellar 目录前置到 `PATH` 即可）。
2. **publish 产物无 apphost**：OHOS 形态以 SDK muxer 启动：
   `dotnet <app>.dll`（或经工作负载的发布目标产出可执行形态）。
3. **AspNetCore 传递 pack**：`.27` 起 workload 已收编
   `Microsoft.AspNetCore.App.Runtime.openharmony-arm64`（`11.0.0-rc.1.26451.112`），
   纯应用 publish 不再需要 `-p:DisableTransitiveFrameworkReferenceDownloads=true`。
4. **设备侧下载**：直连 GitHub release 资产在部分网络会限速/挂起；优先用
   `https://gh-proxy.com/<url>`（安装器与 CI env 已内置镜像回退）。
   （通用约定（核验用 API/`gh release download`、CDN/proxy 按原 URL 缓存 ✗）见 sdk
   `documentation/ohos-install/README.md` 的"下载提速 / 核验约定"块 ✓。）
5. **构建参数**：rc.2 线派发 CI 时 buildid 会自动取上游 flight revision
   （`20260901.112`；workflow 已按 `runtime_ref` 判定，可省略显式输入）。
6. **设备上 MSBuild 的平台探测缺陷（影响设备本地 AOT/selfsign/打包）**：设备上
   `RuntimeInformation.IsOSPlatform(OSPlatform.Linux)` 为 **false**（fork 运行时把 OHOS 报为
   `OPENHARMONY`），导致 MSBuild 的 `IsUnixLike` 判定为假，所有 `Exec` 写成 **Windows 风格
   `.exec.cmd`**（`setlocal`/`%errorlevel%`），NativeAOT 链接器探针因此误报
   “linker not found”（而 `command -v` 与 NDK clang++ 本体都正常；`_WhereLinker=0`
   全局属性会被探针 Output 覆写）。**修复**：运行时保留规范名 `OPENHARMONY`
   （`IsOSPlatform("openharmony")` 语义不变），同时接受 **`LINUX` 别名**（macOS 同款手法），
   并令 `IsLinux()` 为真（`OperatingSystem.cs`，runtime `fix/ohos-rc2` = `417ab220532`，
   已随 rc.2 线并入 `feature/openharmony`（merge `9b31ed2d08a`）；
   MSBuild 侧 `s_isUnixLike = IsLinux || IsOSX || IsBSD || IsHaiku` 已源码核验）。
   CI 验证 run 36552629066 全绿（冷 57m33s）；**设备实证 ✓**：`OS Platform:
   Linux`、探针 `IsOSPlatform(Linux)=True`、`Exec` rc=0（基线为 False + MSB3073）。
   在此之前，设备本地 AOT 构建（selfsign/bundle 重打）不可用，请用**安装器回退签名**与
   **CI 侧**构建路径。
   **2026-09-29 晚更新**：平台修复已随新 SDK 落地，设备本地 AOT selfsign 构建**已打通**并通过
   安装器端到端验证（自建 selfsign 预置 → `signed=28 already_signed=1 failed=0`，install rc=0
   ✓✓）；配方固化为 sdk `eng/ohos-install/build/build-selfsign-device.sh`（含自检）。
   另修复安装器自签缺陷（`sign_all` 会把签名器自身拿去重签 → ETXTBSY ✗→✓，sdk `c1cd3d89c4`）。
   bundle 重打路径待复测。
   **2026-09-30 更新**：bundle 重打**全链复测通过** ✓✓（`prepare-packs` 15s + bundle 打包 5s；
   产物 `WorkloadManifest.json` 与发布版 `.28` **字节级一致** ✓）。构建环境提示（本机三处同源怪癖 ✗）：

   ① MSBuild server 握手挂起（`lib-dotnet-env.sh` 已挡 ✓）；② **Roslyn 编译器服务器握手挂起**
   （**已挡** ✓：`lib-dotnet-env.sh` 已默认 `UseSharedCompilation=false`，ohos-workload `e22aecd` ✓
   ——全新 checkout 开箱构建 4.9s ✓）；
   ③ **网络还原无超时会挂** ✗（需离线/最小 `RestoreConfigFile` ✓）。

7. **设备环境（2026-10-08 harmonybrew 升级）**：`ohos-sdk` 停在 `26.0.0.18_2`
   （`_3` 升级因与 `llvm` 的 clang 冲突被拒 ✗→**非破坏** ✓）；关键工具不变 ✓
   （`Cellar/ohos-sdk/26.0.0.18_2/{native/llvm/bin/clang++, native/sysroot, bin/binary-sign-tool}`
   ✓，`binary-sign-tool` 摘要仍 `c7d6575d…` ✓）。tap 新方向 = **拆分组件**：
   `ohos-sdk-native` 已装 ✓（其 `llvm/`+`sysroot/` 在**顶层** ✗——与旧包 `native/` 层不同 ⚠️）；
   `ohos-sdk-toolchains`（hdc/restool/**signing tools**）**keg-only 未装** ⚠️。
   **跟进**：安装器 `binary-sign-tool` 探测应扩展覆盖 `ohos-sdk-toolchains/*`
   （keg-only → PATH 探测会漏 ✗）；另 `ohos-selfsign`（第三方 0BSD）可作签名器备选评估 ✓。
   一般升级（openssl@3 3.6.5/node/git/python 等）对本移植无影响 ✓；`ohos-compat-shim`
   0.5→0.7 是唯一行为面变更 ⚠️（如设备端出现异常行为先查它 ✓）。
   **升级后冒烟（10-08）** ✓✓：`binary-sign-tool` **实签 rc=0 / 块 0→1** ✓；NDK `clang++` =
   `15.0.4`（target `aarch64-unknown-linux-ohos`）✓；`~/.dotnet.rc2-fix` 运行 = `11.0.100-rc.2.26451.112`
   / `OS Platform: Linux` ✓——**工具链功能完好** ✓。

- **发布重跑协议（第四锚）**：selfsign 已重上 ✓ → 发布面为**四锚**（SDK / runtime / workload /
  selfsign ✓，`SELFSIGN_SHA256=a403a1b4…` ✓）。CI `OHOS_SELFSIGN_PUBLISH` 门保持关闭 ✓；
  release 重跑若重建 SHA256SUMS 或覆盖资产，需按锚刷新协议重测并**重挂设备版 selfsign** ✓。

## 交接（kit/tester）

- 本线 bundle 的 manifest 版本 `1.0.0-preview.28`，manifest band 由安装器按 SDK 版本推导
  （`11.0.100-rc.2`）——bundle 内容与 band 目录名无关。
- 若测试流程引用旧版本号（`1.0.0-preview.24/25/26/27`），请更新到 `.28`；
  `.28` release 已取代 `.27`（`.25` 已删除；`.26`/`.27` 保留历史）。
- 设备冒烟基线（2026-09-29）：install `rc=0`、签名由回退工具完成、workload list 正确、
  workload-TFM publish + 真机运行通过。
- **rc.2 主线并入（2026-09-30）**：runtime / sdk / aspnetcore / maui-ohos 的 rc.2 线已并入各自
  `feature/openharmony`，本仓 `master` 同轮把 pin 指向新主线 tip（`MAUI_OHOS_REF=ebffdd787c`、
  `SDK_OHOS_REF=469eae2734`）；后续 kit/tester 直接取主线即可。
- **W9 并入（2026-09-30，承上）**：W9A/B/C/D 四线并入主线（maui `eec30c01cd`、本仓 `master`），
  三 workflow pin 指向 `eec30c01cd`（套件 **538/floor 518**、导出 **149/149**、切片 0 error/0 IL）；
  合并壳 abc **336148/22900**（sources `388db42b`），四包 `preview.22/23/24/28` 同步 + provenance；
  遗留：B2 托管入口缺口、T19 `delivered=0`、本机媒体镜像无 Media Kit。
- **rc.2 官方包监测（2026-10-04）**：`docs/rc2-official-watch.md` + `scripts/rc2-official-watch.sh`
  （CI 每周一 + 手动；2026-10-04 复核 nuget 仅 rc.1 → **WAIT**；官方 rc.2 一到，退出码 10 触发
  `2026-09-30-rc2-mainline-adoption.md` §8 换 pin 批次）。

## rc.2 官方包落地 + 换 pin（2026-10-13，RC2-ALIGN）

- **触发**：官方四包 Controls / Core / Graphics / AspNetCore.Components.WebView.Maui =
  `11.0.0-rc.2.26505.5`（nuget.org；rc2-watch trigger=yes，GitHub release 页滞后未作依据）；
  dnceng `dotnet11` daily `11.0.0-rc.2.26478.12` 正式退役。
- **maui 切片**：pin 提交 `1c5ff3cbeb`（`feature/openharmony`；四包引用 + docs/注释共 14 处 /
  8 文件）；切片编译门禁 **0 error / 0 IL**（Release，IsAotCompatible + EnableTrimAnalyzer +
  `warnaserror:IL2026,IL3050`；白名单告警 CS0618/CA2255/CS8604/CS8766/CS8613 + 官方包卫星资源
  的 NETSDK1188 提示）。
- **本仓 pin**：9 个工程（8 个 test + `src/Microsoft.OpenHarmony.Maui.Graphics`）→ `26505.5`；
  三 workflow（`interaction-regression` / `pixel-regression` / `host-export-contract`）的
  `MAUI_OHOS_REF` 与 dispatch 默认值 → `1c5ff3cbeb`；interaction/pixel 删 dnceng feed step。
- **Blazor 配方**：`test/hello-blazorwasm` flight → 官方 `11.0.0-rc.2.26504.105`（csproj 默认 +
  注释、`Directory.Build.targets`、`NuGet.config` 仅 nuget.org、`run-smoke.sh` 提示、README）；
  本地 publish 冒烟通过（642 文件 / 52 MB / 204 wasm payloads；assets 全部 `26504.105`，
  0 个旧 `26459.117`）。`blazor-recipe.yml` 头注随动。
- **rc2-watch**：排程停用（保留手动 dispatch 与脚本作记录）；状态页 `docs/rc2-official-watch.md`
  记触发与落地。
- **本地门禁**（worktree 对切片 `1c5ff3cbeb`）：交互套件 **810/813 floor 793 assert=True**
  （frame + a11y perf 全 within）、像素 **PIXEL ASSERTIONS PASSED**、宿主导出 **164/164**
  （`--cross-check`）、§2.2 packs **no-op**（ui `620908 / c473b7be…`、headless `24324 /
  798b2477…`，`--check-pack-abc` provenance gate passed）。
  **注**：TOUCH-PASTE 合并后壳 abc/套件数值随其值（**637,224/`8503a3c2…`**、814/817 floor 797；kit #56 `verify-kit` EXPECT 637224）；
  **2026-10-15 TOUCH-PASTE-DEFAULT（默认翻 ON + opt-out）**再锚为 **637,256/`ab02cc20…`**、816/819 floor 799（`verify-kit` EXPECT 637256）；
  **2026-10-15 BUNDLE-SWITCH（demo bundle → `mauidemo.dotnet.springmin.com`，随 AGC/发布 Profile）**
  再锚为 **637,300/`4070204a…`**（headless **24,340/`944529ae…`**），套件 **826/829 floor 809**（+1 bundle 默认值 pin；`verify-kit` EXPECT 637300,24340）；
  本文件该节记的是本切（未并其值）的复核基线。
