# OpenHarmony x86_64 / KaihongOS 6.1 支持矩阵与平台边界

**状态（2027-01-02）：** bounded x86_64 feasibility 基线；**不是** x64 发布/GA/商店支持声明。
arm64 API 20/23/26 仍是主发布线；x64 目标固定为 **API 23 起**（`net12.0-openharmony23.0+`，
`RuntimeIdentifier=openharmony-x64`，`OpenHarmonyAbi=x86_64`）。现有实测基线是 stock
KaihongOS `6.1.2.00` x86_64 / OpenHarmony 6.1.0.35 / API 23（VMware VM）。

关联文档：

- `docs/12.0-openharmony-workload.md`（12.0 包、1.0.25/1.0.12 当前候选与 1.0.24/1.0.11 历史记录）
- `docs/openharmony-x64-1.0.25-regression-validation.md`（2027-01-02 当前 1.0.25/1.0.12 V0–V7 结果与偏差）
- `docs/openharmony-x64-kvm-6.1.2.00-validation.md`（2027-01-02 KVM WSL2+Docker 轮次：除 V3 entry 外 PASS，性能门槛未关闭）
- `docs/openharmony-x64-kvm-safe-input-1.0.25-validation.md`（2027-01-02 safe-input overlay KVM 复跑：V0–V7 PASS；性能/bare-metal 最终门槛仍 OPEN）
- `docs/openharmony-x64-v3-entry-diagnostic.md`（KVM V3 `3x64probe` 最小化排查操作单与诊断脚本）
- `docs/openharmony-x64-1.0.11-regression-validation.md`（2027-01-01 历史 1.0.24/1.0.11 V0–V7 回归单与结果）
- `docs/openharmony-x64-kvm-baremetal-test-guide.md`（KVM / bare-metal 操作手册与 1.0.25 kit）
- `docs/openharmony-x64-kvm-baremetal-result-template.md`（KVM / bare-metal 结果回传模板）
- `docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md`（stock VMware/物理机手册）
- `docs/openharmony-x64-vmware-public-network-9check.md`（独立公网能力 9 项检查）
- `runtime-ohos/docs/plans/2026-12-24-ohos-x64-kaihongos-api-support-assessment.md`
- `runtime-ohos/docs/plans/2027-01-02-ohos-x64-release-gates.md`（中期发布门槛与现状）
- `runtime-ohos/docs/plans/2026-12-23-ohos-diagnostics-revalidation.md`（arm64 API 26 诊断矩阵）

## 1. 目标与版本契约

| 项目 | 规则 |
| --- | --- |
| 架构 / RID / ABI | x86_64 / `openharmony-x64` / `x86_64` |
| 目标 API | **API 23+**（`TargetPlatformVersion` 23.0–26.0）；实测基线 API 23 |
| API 20–22 | **fail-closed**：`OpenHarmony.MinApi.targets` 在 restore/build/design-time 直接报错，说明 x64 无 API 20–22 runtime pack / ICU 72.1 资产；`OpenHarmony.Icu.targets` 保留第二道防线 |
| API 24/25 | 配置/平台版本映射存在，未做独立设备验证；不作为支持声明 |
| API 26 通用 x64 | 代码/资产按 API 23+ 同规则构建，但尚无通用 OpenHarmony 7.0 x64 实测环境；待补 |
| 版本号 | 与 arm64 同一发布线一致（当前本地候选 bundle `1.0.25` / Sdk `1.0.12`；历史 V0–V7 候选 `1.0.24`/`1.0.11`；runtime/ASP.NET Core `12.0.0-dev`）；不为 x64 引入 `-x64` 独立版本号 |
| 支持层级 | 当前仅 **bounded feasibility**：包/构建/运行实测通过；不承诺发布资产、商店上架、FIPS、性能对标或 bare-metal/KVM 结论 |

### API < 23 的 fail-closed 行为

`packs/Microsoft.OpenHarmony.Sdk/1.0.12/targets/OpenHarmony.MinApi.targets` 通过
`RuntimeIdentifier=openharmony-x64`、`RuntimeIdentifiers` 包含 `openharmony-x64` 或
`OpenHarmonyAbi=x86_64` 识别 x64 请求；当 `TargetPlatformVersion < 23` 时在
`_OpenHarmonyValidateMinimumApiVersion` 报错（`BeforeTargets="PrepareForBuild;
ProcessFrameworkReferences;DesignTimeBuild;_GenerateRestoreGraph"`）：

> OpenHarmony x86_64 (RID openharmony-x64 / ABI x86_64) requires API 23 or later ...
> There is no x86_64 API 20-22 runtime pack or ICU 72.1 asset band; target API 23.0+
> (for example net12.0-openharmony23.0) or use openharmony-arm64 for API 20-22.

`packs/Microsoft.OpenHarmony.Sdk/1.0.11` 及更早 pack 保持历史内容；该契约从 active 1.0.12
起生效（manifest/bundle 同步升级为 1.0.25，因 workload install 跳过替换同版本 pack），
并由 `scripts/selftest-12-workload.sh` 与 `scripts/verify-x64-workload-bundle.sh` 校验。
已在安装 1.0.25/1.0.12 的测试 SDK 上实测：x64 `net12.0-openharmony22.0` 构建在
`MinApi.targets` 报 API 23+ 错误，x64 `net12.0-openharmony23.0` 构建通过（0 warning/0 error）。

## 2. 能力支持矩阵（stock KaihongOS 6.1 x86_64 / API 23，2027-01-01）

| 能力 | 状态 | 边界 / 证据 |
| --- | --- | --- |
| Sdk/workload 安装、x64 host/ICU/TZDIR、HAP 打包签名 | **支持（bounded）** | 当前候选 bundle `cc04d93d...`（1.0.25）/ Sdk `1.0.12` nupkg `eb250114...` 已于 2027-01-02 在 stock KaihongOS 6.1.2.00 x86_64/API 23 VM 完成 **V0–V7 PASS**（结果包 `14e5a361...`、报告 `a7565859...`、完整提交 ZIP `07e64d0b...`、证据目录 `evidence/x64-1.0.25-regression-20270102/`，见 `docs/openharmony-x64-1.0.25-regression-validation.md`）；完整提交的构建侧 provenance/API22-23 日志/4 个 signed HAP/kit tar 与 V7 截图均已独立复核（本地 ARM64 `verify-app` extension 兼容性限制见验证文档）；`verify-x64-workload-bundle.sh --require-x64` PASS；历史 1.0.24/1.0.11 证据仍保留。host `466297ea...` / UI abc `0a72c956...` / headless `51ebc414...`、`GET_NETWORK_INFO` + `INTERNET` 已验证 |
| JIT 运行时（CoreCLR/JIT/GC/BCL） | **支持（bounded）** | V1/V2/V3 运行、TZDIR/Berlin `zones=419`、ASP.NET/MAUI 探针均通过；260+ 项 API 构建由既有自测与 V0 覆盖 |
| NativeAOT | **已实测（bounded）** | 早期 stock KaihongOS 6.1.2.00 验证中 signed AOT HAP clean install/launch 通过（`dynamicCode=False`）；未纳入本次 1.0.11 V0–V7 重跑，保持为已记录能力、release gate 仍需复核 |
| ASP.NET Core loopback / HTTP/2 / HTTP/3 / QUIC | **支持（bounded）** | V2 两次 `passed=23 failed=0`；`dp-persist` new→reused；`https-h3=ok(ok(http/3))`、`quic-loopback`、`quic-kestrel`；需使用含 HTTP/3 ILLink 修复的 `System.Net.Http.dll`（`6bfdb4d6...`）与 x86_64 `libmsquic.so` |
| SslStream / X.509 / CRL / trust / TZDIR | **支持（bounded）** | V1：custom chain/TLS 1.3 正通过，self/expired/wrong_host 拒绝，good/revoked CRL 正确；stock 上自建 system-root 夹具预期为 `PartialChain`/TLS reject（私有根不在系统库）；`PROCDIAG`/`PROCBLOCK` 如实记录 |
| MAUI 图形 / 输入 / a11y / 像素 / 子窗口事件 | **支持（bounded，多窗口除外）** | V3/V4：`state=drawn`、a11y `nodes=9`、`roles=button=1+group=5+text=2+textInput=1`、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`、`display=1280x800@1.00`、tap/swipe/button/entry 通过；provider status=1；见下文多窗口限制。注：2027-01-02 KVM（WSL2+Docker）旧轮 Entry 为 `3x64probe`（原轮严格 FAIL 保留）；诊断确认该 `3` 来自回归窗口下移 23 px 后 `uitest inputText` 坐标 (277,509) 点击命中软键盘键 `3`，默认窗口 (277,486) 下 `inputText`/`text` 均精确 `x64probe`，非产品逻辑回归；后续 safe-input overlay KVM 复跑 V3 精确 `entry-text:x64probe`（V0–V7 全 PASS） |
| WebView（`HtmlWebViewSource` + HTTPS） | **支持（bounded；HTTPS 需公网）** | V7 持久探针：2027-01-02 1.0.25 / Sdk 1.0.12 回归用 `test/x64-probes/webview/` 源码构建的 `x64hap-webview.hap` 在 stock VM 上离线 `V7-HTML-OK` / `V7_offline_HtmlWebViewSource` 成功，随后 `https://example.com/` DOM title/href/正文读回成功，`offline=ok;https=ok`，截图 `x64-v7-1.0.25-screen.png` 匹配并确认显示 example.com 页面；2027-01-01 历史 1.0.24 候选亦通过补充探针。kit `webview` 模式单独运行，不属于离线 `all` |
| 公开网络 TLS / HTTP2 / HTTP3 / badssl 负向 | **9/9 PASS（独立 track）** | `PUBLICNET_RESULT ok passed=9 failed=0`；与离线基线分开记录，不修改 stock 系统证书/权限；见公网手册 |
| 截屏 / layout 采集 | **可用（stock；视镜像而定）** | stock V0–V7：`uitest dumpLayout`、`uitest screenCap`、`snapshot_display` 三件套齐全（1280×800）；QEMU TCG 测试镜像上 `snapshot_display` 的 DMS/RS 失败属镜像限制，需测试服务权限的 `uitest` 路径可用 |
| `createdump` / app-internal 转储 | **不支持（平台限制，见 §3.1）** | stock API 23：`/proc` `hidepid=invisible`、`dumpable=0`、`open(/proc/<pid>/mem)` ENOENT，`CREATEDUMP exit=255 exists=False`；不用 debug profile / `PR_SET_DUMPABLE` 绕过；fallback 为外部 glibc runner + hilog/host log |
| 多窗口 / 子窗口（`OpenWindow`/`createSubWindowWithOptions`） | **不支持（平台限制，fail-closed code=801，见 §3.2）** | KaihongOS 6.1 x86：`createSubWindowWithOptions` 返回 `undefined`、`window.findWindow` 失败 `1300002`；1.0.11 shell guard 返回 `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`，主窗口/应用不崩溃 |
| 外部 attach / EventPipe / diagnostics IPC | **不支持（与 arm64 相同边界）** | 无 diagnostics IPC socket；见 `runtime-ohos/docs/plans/2026-12-23-ohos-diagnostics-revalidation.md`；外部 glibc runner + hilog 为 fallback |
| bare-metal / KVM 性能与时序 | **部分验证 / 未关闭（KVM 功能+长稳 PASS）** | 2027-01-02 safe-input overlay KVM（仍为 WSL2 嵌套 + Docker QEMU，`-enable-kvm -cpu host`）6.1.2.00 轮：**V0–V7 全部 PASS**，V3 精确 `entry-text:x64probe`；总耗时 **749 s vs VMware 766 s（-2.2%，在建议 <=5% 内）**；但宿主机存在 Lean `arm64-run` 背景任务（运行前 83% 单核、运行后 load 26.77）、单次运行、非安静原生 KVM/bare-metal，bare-metal 未执行；性能/时序最终确认仍 OPEN |
| 官方/社区 x64 MAUI workload pack | **待外部评审（本地实验包可用）** | 本地 `maui-openharmony` 12.0.0-dev pack 可由 `scripts/make-maui-x64-workload-pack.py` 构建并 `UseMaui=true` 冒烟；正式 pack 依赖 `dotnet/maui#42384` API board 决策，不是官方包 |
| x64 发布/商店/CI pin | **未发布** | 未发 release/tag、未改 11.0.2 冻结分支；x64 正式资产 set 2 与 bundle workflow 输入已准备，发布需确认 |

## 3. 平台限制决策

### 3.1 createdump（转储）

**现象与定位：** stock KaihongOS 6.1 x86 release profile 中 `/proc` 以
`hidepid=invisible,gid=3009` 挂载，应用 `dumpable=0`；`createdump` 尝试打开父进程
`/proc/<pid>/mem` 直接得到 ENOENT，`exit=255` 且无 dump 文件。该路径在 `.NET` 侧已按
正常应用内 `createdump -f` 调用，失败点是平台 procfs/dump 策略，不是缺少 x64 代码。
尝试在 release 应用中设置 `PR_SET_DUMPABLE=1` 会让 `createdump` 进入 ptrace
attach/suspend 路径，导致应用挂起/超时，因此不作为支持方案；debug profile 也不作为
release 证据。root/readproc helper 可以读 `/proc/<pid>/mem`，但现有 `createdump` 二进制
没有 target-PID 参数（固定 `getppid()`），无法由外部 helper 指定目标。

**决策：**

1. 在 stock KaihongOS 6.1 x86/API 23 release profile 上，`createdump` 标记为
   **unsupported platform limitation**；应用需 fail-fast，不得挂起，不提供
   `PR_SET_DUMPABLE`/debug profile 绕过。
2. 正式 fallback 保持为：外部 glibc runner + hilog/host log（必要时应用自写 crash
   report）；不声称与 arm64 API 26 等同。
3. 不把 arm64 API 26 的 scoped 结果外推到 x64 API 23：arm64 API 26 仅验证了 JIT
   app-internal `createdump -f`（2,049,306,624 B，`DUMP` 头、exit=0）；crash-time
   minidump、外部 attach、EventPipe 仍不可用，AOT HAP 无 `createdump`。
4. 复评条件：平台调整 dump/procfs 策略、提供受支持的转储机制，或拿到支持该路径的
   OpenHarmony 7.0/API 26 x86_64 镜像并复测；在此之前维持矩阵中的 unsupported 结论。

### 3.2 多窗口 / 子窗口

**现象与定位：** 同一套 1.0.11 shell/MAUI 代码在 arm64 API 26 2in1（HAD-W32/W24）上
验证了 N=2/4 managed 子窗口；在 stock KaihongOS 6.1 x86/API 23 上调用
`WindowStage.createSubWindowWithOptions` 返回 `undefined`，随后 `window.findWindow`
报 `1300002`/未创建，shell guard 受控返回 `code=801`。失败在平台子窗口 API 实现，不是
x64 架构 porting 差异，无法通过照搬 arm64 的 ArkTS/managed 代码解决。

**决策：**

1. KaihongOS 6.1 x86/API 23 上多窗口/应用内子窗口标记为 **unsupported**；保留
   `code=801` fail-closed 行为（不崩溃、主窗口可用）并作为兼容性限制记录，不把它算作
   PASS 功能。
2. 不通过 `TYPE_FLOAT`/特权窗口或 debug 系统补丁制造“支持”；若产品确需多窗口，另立
   平台级方案（如独立 UIAbility/multiton 或平台修复）并评估权限/架构成本，不等同于
   arm64 现有子窗口方案。
3. 复评条件：KaihongOS 6.1 x86 平台修复
   `createSubWindowWithOptions`/`findWindow`，或在 OpenHarmony 7.0/API 26 x86_64
   通用镜像上验证同一 shell 子窗口路径，以区分“API 23/KaihongOS 6.1 限制”与
   “x86_64 平台实现限制”。
4. arm64 API 26 的 N=2/4 结果继续作为 arm64 平台能力记录，不外推到 arm64 API 20/23
   或 x64 API 23。

### 3.3 其他边界（记录约定）

- **snapshot_display**：QEMU TCG 测试镜像的 DMS/RS `GetScreenSnapshot` 失败是镜像/环境
  限制，不作为产品失败；stock 回归以实际三件套结果为准。
- **T4 自建 system-root 夹具**：stock 镜像未注入私根，`PartialChain`/TLS reject 是预期
  负向；测试不得修改 stock 系统证书库或权限。
- **公网检查**：`https://example.com/`（V7）与 `test/public-net-probe` 9 项均属独立公网
  范围，不能与离线 V0–V6 基线混用；执行前确认授权与网络环境。

## 4. 尚未关闭的发布前门槛

> 现状、阻塞与逐项验收标准见
> `runtime-ohos/docs/plans/2027-01-02-ohos-x64-release-gates.md`；x64 仍为 bounded
> feasibility，本轮未新增硬件/镜像测试。

- bare-metal/KVM 或等价 x86_64 物理机时序/性能/长稳验证（safe-input overlay KVM WSL2+Docker 复跑已 **V0–V7 PASS**、749 s/-2.2%；但宿主机背景 Lean 负载、WSL2 嵌套/Docker、单次运行，且 bare-metal 未执行；需在安静原生 KVM 与 bare-metal 复跑最终确认性能/时序与 bare-metal）；
- API 26 通用 OpenHarmony 7.0 x86_64 镜像上的构建/运行/平台限制复评（createdump、
  多窗口、API 23–26 映射）；
- 官方/社区 x64 MAUI workload pack（`dotnet/maui#42384`）与正式 x64 bundle/feed/CI pin；
- x64 asset set 2 已发布为 prerelease `springmin/runtime-ohos@ci-x64-workload-assets-2`
  （`ohos-x64-workload-assets-2.tar.gz` sha256 `60fbd610...` + `SHA256SUMS`，由
  `scripts/pack-x64-workload-assets.sh` 确定性生成）；frozen 11.0.2 发布后按确认时机合入
  `feature/openharmony*` 仍待定；
- x64 产品发布/商店/签名策略与支持级别决策；
- 2027-01-02 1.0.25/Sdk 1.0.12 完整提交的构建侧与目标机侧资料均已归档并独立复核；仅剩
  本机 ARM64 `hap-sign-tool` 的 `verify-app` extension 兼容性限制（未本机重放签名校验，
  由构建日志 `verify-app success`、目标机安装与 `verify-x64-haps.py` 交叉覆盖）。首次
  NU1102 失败运行日志未随完整提交提供（成功重跑日志与对齐 targets 已提供）。
