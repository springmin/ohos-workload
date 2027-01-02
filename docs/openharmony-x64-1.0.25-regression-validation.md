# OpenHarmony x64 / KaihongOS 6.1：1.0.25 / Sdk 1.0.12 候选回归验证结果

**状态（2027-01-02）：** stock KaihongOS `6.1.2.00` x86_64 / API 23 VMware VM 上完成
**V0–V7 PASS**（bounded x64 feasibility；不是 x64 发布/GA/商店支持声明）。这是 2027-01-01
1.0.24 / Sdk 1.0.11 历史 V0–V7 候选的重建后继版本，新增 x64 API<23 fail-closed
`OpenHarmony.MinApi.targets` guard。

## 1. 输入与证据

- handoff ZIP：`x64-regression-handoff-1.0.25.zip`（98,497,987 B，sha256
  `9ff21909e4b22599ff397c11377d5bf5a8f015136278ab5a11d22852c0355306`）
- 候选 bundle：`openharmony-workload-1.0.25.tar.gz`（93,648,308 B，sha256
  `cc04d93dbf42ad62fb1992e1b75f78fec5b32e1a1223573332dc0917ac19d56a`）
- Sdk 1.0.12 nupkg：`Microsoft.OpenHarmony.Sdk.1.0.12.nupkg`（47,877,616 B，sha256
  `eb2501143bddbb563cef3a2b00602fe7554ca6e3ee9e8a86a11a5cf44ed716c2`）
- x64 host `466297ea2383c90c8bef884d6fa8129a767a965dc231cd7f3df2d3f924e56077`；arm64
  host `44020cab58e11d3011454dc7551a18f50bc5de74a35238a56764e0d64e3fc823`；UI abc
  `0a72c956e3d167275c2b06379ef8b9c2992e2f82838c61614437acbae78e994d`；headless abc
  `51ebc414d4de1db478478ff050751431c6b1d697cd13efb85c6c3923137d3891`
- 完整提交 ZIP：`x64-1.0.25-regression-20270102.zip`（399,349,062 B，sha256
  `07e64d0b89fef8a922276839b1ee63e9f890dcf111e5e4ff0b514858588bcf48`，96 个 zip 条目，
  解压 85 个文件，含报告、结果包、V7 截图、运行日志与完整 `build/`）
- 测试报告：`x64-1.0.25-regression-report.md`（sha256
  `a7565859531b81afe9b88aa40b1cb5789f7b8180235425cf25bde97cdeae0e4d`）
- 结果包：`x64-kit-results-20270102-064427.tar.gz`（2,739,638 B，sha256
  `14e5a3617c8b1d114e6423c3de82de155d7b3d74013438c2f79ddd4e68462420`，69 个 tar 条目 /
  61 个常规文件）
- V7 补充截图：`x64-v7-1.0.25-screen.png`（1,057,224 B，1280×800 RGBA PNG，sha256
  `23ef4ab61b76761a48cad3d4cef87907456e0e3a1ac614ddc2cd1905d28cb90c`）；独立查看确认为
  `x64hap-webview` 窗口实际显示 example.com 多语言文档示例页面
- 构建侧原始资料：`build/build-provenance.txt`、`build/build-1.0.25.log`、
  `build/api22.log`、`build/api23.log`、`build/dir-runtime-align.targets`、
  `build/x64-kit-1.0.25/`、`build/x64-kit-1.0.25.tar`、`build/handoff-zip.sha256`；以及
  `regression-1.0.25-run.log`（全部随完整提交 ZIP 提供）
- 本地证据归档：
  `/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.25-1.0.12-20270101/evidence/x64-1.0.25-regression-20270102/`
  ——含完整提交 `full/x64-1.0.25-regression-20270102.zip`、完整解压树、独立复核
  `VERIFICATION.md` 与 `SHA256SUMS`；首次（部分）提交归档
  `evidence/x64-1.0.25-regression-20270102.tar.gz`（sha256 `d0072554...`）保留作历史记录。
- 环境：`KaihongOS 6.1.2.00` / `OpenHarmony-6.1.0.35` / API `23` / `x86_64_system` /
  kernel `6.6.101` / 1280×800 / VMware VM。
- 构建机：x86_64 Linux，`.NET SDK 12.0.100-alpha.1.26615.101` + OpenHarmony 7.0-Release
  public SDK `26.0.0.38` x64 + `/usr/share/zoneinfo`；4 个 HAP 由 handoff
  `scripts/build-x64-probes-1.0.12.sh` 构建，SDK 测试证书 release profile 签名
  （`verify-app success`）。

## 2. 结果矩阵（基于结果包原始文件独立复核）

| 编号 | 项目 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| V0 | 版本/哈希/权限/API 契约 | **PASS（构建侧与目标机侧原始资料均独立复核）** | 完整提交含构建侧原始资料：从 Sdk 1.0.12 nupkg 独立重算 x64/arm64 host 与 UI/headless abc 哈希匹配；MinApi guard 存在；`api22.log` 精确报 API 22 `requires API 23 or later` 失败，`api23.log` `Build succeeded. 0 Warning(s) 0 Error(s)`；`build-1.0.25.log` 显示安装 `openharmony 1.0.25`/Sdk `1.0.12`、4 个 HAP 构建与 `verify-app success`；4 个 signed HAP 哈希与报告/provenance/`SHA256SUMS` 一致，kit tar 与解压目录一致、脚本/文档与 handoff 原文件一致、11/11 `sha256sum -c` 通过；对 signed HAP 独立运行 `verify-x64-haps.py` 全部 PASS（host `466297ea...`、UI abc `0a72c956...`、权限 `INTERNET`+`GET_NETWORK_INFO`、msquic、tzdata、27 MAUI DLL）；目标机 4 次安装成功且 bm-dump 记录 `appDistributionType=os_integration`/`appProvisionType=release`，`env.txt` 设备 API 23/OpenHarmony 6.1.0.35、`.NET 12.0.0-dev` 已核对。本机 ARM64 `hap-sign-tool` 的 `verify-app` 因 extension 兼容性限制未能重放（见偏差 4）。 |
| V1 | host/TZDIR/TLS | **PASS** | `X64_HAP_TLS_DIAG_RESULT ok`、`cultures=860`；custom chain/TLS1.3 通过；self/expired/wrong_host 拒绝；stock system `PartialChain`/`AuthenticationException` 预期负向；`REVOCATION ok=True`、`status_revoked=[Revoked]`、`crl_requests=good=1,revoked=1`；`zones=419`、Berlin `jan=01:00:00,jul=02:00:00`；`CREATEDUMP exit=255 exists=False`（`open(/proc/14762/mem)` ENOENT）；`PROCBLOCK dumpable_before=0`；`tlsdiag-status` `run_app exited: 0` |
| V2 | ASP.NET Core loopback | **PASS** | webfull run1/run2 均 `ok passed=23 failed=0`；`dp-persist=ok(ok(new))` → `ok(ok(reused))`；`https-h3=ok(ok(http/3))`、`quic-loopback=ok(ok(loopback))`、`quic-kestrel=ok(ok(alpn=h3))`；diagnostics `quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true`；两次 `run_app exited: 0` |
| V3 | MAUI 图形/a11y/输入 | **PASS** | 初始 `state=drawn draws=6`、`nodes=9`、`roles=button=1+group=5+text=2+textInput=1`、`button=82,390`、`entry=66,340`、`display=1280x800@1.00`、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`；交互含 `tapped`、`swiped:Left`、`button-clicked`、逐字符 `entry-text` 最终 `entry-text:x64probe`；最终 `draws=14235`；`uitest.log` 全部 `No Error` |
| V4 | host a11y 策略 | **PASS** | `accessibility provider status=1 (1=attached, 2=frame node, 3=node content)`；`per-window action listener registered`；webfull/maui/webview 无崩溃 |
| V5 | 子窗口 guard | **PASS** | `subwindow-open:requested` → `subwindow-open:returned` → `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`；无未捕获 TypeError/崩溃 |
| V6 | 采集/长稳 | **PASS** | `soak_seconds=600`（epoch `1798842819` → `1798843420`，601 s），`maui_pid=28622`、`maui_pid_alive=1`、`draws=14235`；`hilog-session.txt` 6,906 行，fatal/crash/ANR 标记 0 行；`capture/screen.png`（1280×800 RGBA PNG）、`capture/snapshot.jpeg`（1280×800 JPEG）、`capture/layout.json`（含 `x64hap-maui`/`XComponent`/`x64probe`）三件套齐全；`snapshot_display` 成功（stock 镜像） |
| V7 | durable WebView 冒烟 | **PASS** | `webview-offline-result.txt`/`webview-html-result.txt`：`phase=offline-hold offline=ok`、`html-read` 标题 `V7-HTML-OK`/正文 `V7_offline_HtmlWebViewSource`；`webview-final-result.txt`：`phase=done offline=ok https=ok done=True`、`https-read` 标题 `Example_Domain`/href `https://example.com/`、`final:offline=ok;https=ok`；`webview-status.txt` a11y status=1；`webview-bm-dump.txt` 权限 `INTERNET`+`GET_NETWORK_INFO`；无崩溃；HTTPS 阶段访问 `https://example.com/` 属公网例外；补充截图 `x64-v7-1.0.25-screen.png` 哈希匹配并独立查看确认显示 example.com 页面 |

## 3. 偏差、限制与后续建议

1. **构建脚本 API 契约测试首次 NU1102**：报告记录 `scripts/build-x64-probes-1.0.12.sh` 在
   stock Linux x86 `.NET 12.0.100-alpha.1.26615.101` SDK 上对临时 API22/API23 契约项目
   restore 时默认请求 `Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-alpha.1.26615.101`
   而候选 feed 为 fork 的 `12.0.0-dev`。x86 机使用 `DirectoryBuildTargetsPath` 指向最小
   `KnownFrameworkReference` 版本对齐文件后重跑通过，未修改候选 bundle、Sdk nupkg、probe
   源码或签名材料。回传 `build/build-1.0.25.log` 为成功重跑后的日志（未含首次失败 NU1102
   栈）；`build/dir-runtime-align.targets` 与 handoff `Directory.Build.targets` 的对齐
   ItemGroup 语义一致。后续 handoff 源脚本已在仓库
   `scripts/build-x64-probes-1.0.12.sh` 中修复：临时 API22/API23 契约目录直接生成
   `Directory.Build.targets` 并 unset 继承的 `DirectoryBuildTargetsPath`，不再依赖外部
   环境变量；已交付的 1.0.25 handoff ZIP（`9ff21909...`）保持不变。
2. **root-tap 自动重试一次**：`uiInput root-tap` 首次返回 `No Error`，但 25 秒内未观察到
   `tapped`；脚本自动重试后成功记录 `tapped`；其余输入首次成功。最终结果包含完整交互
   事件，属输入时序偏差。
3. **webfull console 有 QUIC 停止清理 debug 栈**：两次运行 console.log 在关闭/停止
   Kestrel/QUIC 时出现 `Unexpected error when initializing outbound control stream` /
   `Connection aborted by peer` debug 栈；结果行 `passed=23 failed=0` 且 `run_app exited: 0`，
   无应用崩溃/无 fatal hilog。
4. **本机 `verify-app` 工具兼容性限制**：本机 ARM64 `hap-sign-tool`（oh-uni-package
   26.0.0.38）对 4 个新 HAP 运行 `verify-app` 报 `VERIFY_ERROR, code: -106`
   （`Invalid extensionNum of SignInfo: 2` / `Missing merkleTreeExtension`）；同一工具可成功
   验证 2027-01-01 历史 HAP，因此未能本机重放签名验证。交叉证据：`build-1.0.25.log` 记录
   x86 Linux 7.0 工具链对 4 个 HAP 的 `verify-app success`，目标机 4 次安装均
   `install bundle successfully.`，4 份 `bm-dump` 记录 `appProvisionType=release` /
   `appDistributionType=os_integration`，且对 signed HAP 独立运行 `verify-x64-haps.py`
   全部 PASS。不将本机工具失败表述为目标机/候选失败，也不表述为已在本机重放
   `verify-app`。
5. **构建日志预期告警**：`build-1.0.25.log` 有非致命 `NU1603`
   （`Microsoft.AspNetCore.App.Internal.Assets` 由 stock `12.0.0-alpha.1.26615.101` 解析到
   `12.0.0-dev`）与签名前 `Ohos BundleTool [Warning]: pack is invalid!`；无其他 error/failed。
6. `hilog-session.txt` 有 36 行平台既有 `Ace SegmentButton`/`Cannot read property
   resourceManager of undefined` 噪声（不计入 fatal markers）。
7. createdump/多窗口等平台边界结论不变：stock x64 API23 上 `createdump` 仍因
   procfs/hidepid/dumpable=0 失败（`exit=255`），多窗口仍受控返回 `code=801`；见
   `docs/openharmony-x64-support-matrix.md`。

## 4. 后续 handoff 脚本修复的端到端本地验证（2027-01-02）

- 修复后的仓库源脚本 `scripts/build-x64-probes-1.0.12.sh`（`ohos-workload@b21d838`，
  sha256 `d3806e32ff15a95812440ff1c31aa4590c24e9e7e6da7ccf912e9bc457ad325b`）在完整
  handoff 布局、隔离临时 SDK 副本（SDK `12.0.100`）与 OpenHarmony SDK 26.0.0.38
  toolchain 上完整重跑成功（约 108 s）。
- 环境说明：当前设备主机缺少 `/usr/share/zoneinfo`，因此 `X64_TZDATA_DIR` 使用从归档
  x86 构建 `x64hap-tlsdiag.hap` 的 `resources/rawfile/tzdata.zip` 解出的 506 条目
  tzdata 树（含 `UTC`/`Etc/UTC`/`Europe/Berlin`）；本机运行 .NET muxer 使用
  `DOTNET_SYSTEM_GLOBALIZATION_INVARIANT=1`（主机系统 ICU 符号缺失）。
- 结果：契约临时项目生成的 `Directory.Build.targets`（sha256 `f3eb17b9...`）与 x86
  回归的 `build/dir-runtime-align.targets` 字节一致；API22 x64 `requires API 23 or later`
  失败，API23 x64 `Build succeeded. 0 Warning(s) 0 Error(s)`（无 `NU1102`）；4 个 HAP
  完成构建/签名并通过 `verify-x64-haps.py` 与 `verify-x64-kit.sh`，日志记录 4 次
  `verify-app success`。本地新签名 HAP 哈希与 x86 kit 不同属预期（签名/时间差异）。
- 证据目录：
  `/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.25-1.0.12-20270101/evidence/handoff-script-fix-validation-20270102/`
  （`VALIDATION.md`、`build-validation.log` sha256 `2fb5b789...`、provenance
  `357a7e70...`、契约 logs/targets、kit SHA256SUMS 与 `SHA256SUMS`）。已交付
  `x64-regression-handoff-1.0.25.zip`（`9ff21909...`）未修改。

本结果使 1.0.25 / Sdk 1.0.12 候选具备与 1.0.24/1.0.11 历史候选同等的 stock VM V0–V7
bounded feasibility 记录；bare-metal/KVM 时序、API 26 通用 x64 镜像、官方/社区 x64 MAUI
workload pack 仍待关闭（见 `2027-01-02-ohos-x64-release-gates.md`）；11.0.2 主发布线独立
推进；未发布 workload release/tag、未改 CI pin。
