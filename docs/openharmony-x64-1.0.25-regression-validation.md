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
- 测试报告：`x64-1.0.25-regression-report.md`（sha256
  `a7565859531b81afe9b88aa40b1cb5789f7b8180235425cf25bde97cdeae0e4d`）
- 结果包：`x64-kit-results-20270102-064427.tar.gz`（2,739,638 B，sha256
  `14e5a3617c8b1d114e6423c3de82de155d7b3d74013438c2f79ddd4e68462420`，69 个文件）
- 本地证据归档：
  `/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.25-1.0.12-20270101/evidence/x64-1.0.25-regression-20270102.tar.gz`
  （sha256 `d0072554e6f97369796e5246da6479aa6a1022bc89a7471997befd7d9d20363e`）；
  解包目录及独立复核 `VERIFICATION.md` 位于同级
  `evidence/x64-1.0.25-regression-20270102/`。
- 环境：`KaihongOS 6.1.2.00` / `OpenHarmony-6.1.0.35` / API `23` / `x86_64_system` /
  kernel `6.6.101` / 1280×800 / VMware VM。
- 构建机：x86_64 Linux，`.NET SDK 12.0.100-alpha.1.26615.101` + OpenHarmony 7.0-Release
  public SDK `26.0.0.38` x64 + `/usr/share/zoneinfo`；4 个 HAP 由 handoff
  `scripts/build-x64-probes-1.0.12.sh` 构建，SDK 测试证书 release profile 签名
  （`verify-app success`）。

## 2. 结果矩阵（基于结果包原始文件独立复核）

| 编号 | 项目 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| V0 | 版本/哈希/权限/API 契约 | **PASS（目标机侧独立复核；构建侧 report-attested）** | 报告记录 bundle/Sdk 1.0.12/host/abc 全部匹配、MinApi guard 存在、API22 x64 失败并报 `requires API 23 or later`、API23 x64 构建成功、4 个 HAP release-profile 签名并通过 `verify-app`/`verify-x64-haps.py`；结果包验证 `env.txt` 设备 API 23/OpenHarmony 6.1.0.35、`.NET 12.0.0-dev` 运行结果、bm-dump 权限含 `INTERNET`+`GET_NETWORK_INFO`。构建机 HAP 二进制/日志/provenance 未随结果包回传，哈希按报告记录。 |
| V1 | host/TZDIR/TLS | **PASS** | `X64_HAP_TLS_DIAG_RESULT ok`、`cultures=860`；custom chain/TLS1.3 通过；self/expired/wrong_host 拒绝；stock system `PartialChain`/`AuthenticationException` 预期负向；`REVOCATION ok=True`、`status_revoked=[Revoked]`、`crl_requests=good=1,revoked=1`；`zones=419`、Berlin `jan=01:00:00,jul=02:00:00`；`CREATEDUMP exit=255 exists=False`（`open(/proc/14762/mem)` ENOENT）；`PROCBLOCK dumpable_before=0`；`tlsdiag-status` `run_app exited: 0` |
| V2 | ASP.NET Core loopback | **PASS** | webfull run1/run2 均 `ok passed=23 failed=0`；`dp-persist=ok(ok(new))` → `ok(ok(reused))`；`https-h3=ok(ok(http/3))`、`quic-loopback=ok(ok(loopback))`、`quic-kestrel=ok(ok(alpn=h3))`；diagnostics `quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true`；两次 `run_app exited: 0` |
| V3 | MAUI 图形/a11y/输入 | **PASS** | 初始 `state=drawn draws=6`、`nodes=9`、`roles=button=1+group=5+text=2+textInput=1`、`button=82,390`、`entry=66,340`、`display=1280x800@1.00`、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`；交互含 `tapped`、`swiped:Left`、`button-clicked`、逐字符 `entry-text` 最终 `entry-text:x64probe`；最终 `draws=14235`；`uitest.log` 全部 `No Error` |
| V4 | host a11y 策略 | **PASS** | `accessibility provider status=1 (1=attached, 2=frame node, 3=node content)`；`per-window action listener registered`；webfull/maui/webview 无崩溃 |
| V5 | 子窗口 guard | **PASS** | `subwindow-open:requested` → `subwindow-open:returned` → `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`；无未捕获 TypeError/崩溃 |
| V6 | 采集/长稳 | **PASS** | `soak_seconds=600`（epoch `1798842819` → `1798843420`，601 s），`maui_pid=28622`、`maui_pid_alive=1`、`draws=14235`；`hilog-session.txt` 6,906 行，fatal/crash/ANR 标记 0 行；`capture/screen.png`（1280×800 RGBA PNG）、`capture/snapshot.jpeg`（1280×800 JPEG）、`capture/layout.json`（含 `x64hap-maui`/`XComponent`/`x64probe`）三件套齐全；`snapshot_display` 成功（stock 镜像） |
| V7 | durable WebView 冒烟 | **PASS** | `webview-offline-result.txt`/`webview-html-result.txt`：`phase=offline-hold offline=ok`、`html-read` 标题 `V7-HTML-OK`/正文 `V7_offline_HtmlWebViewSource`；`webview-final-result.txt`：`phase=done offline=ok https=ok done=True`、`https-read` 标题 `Example_Domain`/href `https://example.com/`、`final:offline=ok;https=ok`；`webview-status.txt` a11y status=1；`webview-bm-dump.txt` 权限 `INTERNET`+`GET_NETWORK_INFO`；无崩溃；HTTPS 阶段访问 `https://example.com/` 属公网例外 |

## 3. 偏差、限制与后续建议

1. **构建脚本 API 契约测试首次 NU1102**：报告记录 `scripts/build-x64-probes-1.0.12.sh` 在
   stock Linux x86 `.NET 12.0.100-alpha.1.26615.101` SDK 上对临时 API22/API23 契约项目
   restore 时默认请求 `Microsoft.NETCore.App.Runtime.openharmony-x64.12.0.0-alpha.1.26615.101`
   而候选 feed 为 fork 的 `12.0.0-dev`。x86 机使用 `DirectoryBuildTargetsPath` 指向最小
   `KnownFrameworkReference` 版本对齐文件后重跑通过，未修改候选 bundle、Sdk nupkg、probe
   源码或签名材料。**后续 handoff 构建脚本应把版本对齐 targets 直接放入契约临时项目**，
   避免依赖外部环境变量。
2. **root-tap 自动重试一次**：`uiInput root-tap` 首次返回 `No Error`，但 25 秒内未观察到
   `tapped`；脚本自动重试后成功记录 `tapped`；其余输入首次成功。最终结果包含完整交互
   事件，属输入时序偏差。
3. **webfull console 有 QUIC 停止清理 debug 栈**：两次运行 console.log 在关闭/停止
   Kestrel/QUIC 时出现 `Unexpected error when initializing outbound control stream` /
   `Connection aborted by peer` debug 栈；结果行 `passed=23 failed=0` 且 `run_app exited: 0`，
   无应用崩溃/无 fatal hilog。
4. **V7 额外手动截图未随结果包提供**：报告提及包外截图 `x64-v7-1.0.25-screen.png`
   （sha256 `23ef4ab6...`），不在本次收到的结果 tar 内，未独立复核；V7 结果文件、状态、
   权限和 hilog 已独立复核。
5. **V0 构建侧资料未随结果包提供**：`build/`（provenance、api22/api23 日志、
   `x64-kit-1.0.25`、signed HAP 二进制）与 `regression-1.0.25-run.log` 未随结果包回传；
   V0 的构建完整性按报告记录，不能独立重算。目标机侧证据已独立核对。
6. `hilog-session.txt` 有 36 行平台既有 `Ace SegmentButton`/`Cannot read property
   resourceManager of undefined` 噪声（不计入 fatal markers）。
7. createdump/多窗口等平台边界结论不变：stock x64 API23 上 `createdump` 仍因
   procfs/hidepid/dumpable=0 失败（`exit=255`），多窗口仍受控返回 `code=801`；见
   `docs/openharmony-x64-support-matrix.md`。

本结果使 1.0.25 / Sdk 1.0.12 候选具备与 1.0.24/1.0.11 历史候选同等的 stock VM V0–V7
bounded feasibility 记录；bare-metal/KVM 时序、API 26 通用 x64 镜像、官方/社区 x64 MAUI
workload pack、11.0.2 主发布线仍独立推进；未发布 workload release/tag、未改 CI pin。
