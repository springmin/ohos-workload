# OpenHarmony x64 KVM / bare-metal 结果回传模板

> 填写者：测试机操作人。请把本文件重命名为 `RESULT.md` 与原始日志/结果一起回传；
> 所有 `[ ]` 勾选和数值必须基于实际运行填写，不得估算或伪造。结果目录附 `SHA256SUMS`。

## 1. 提交信息

- 执行人 / 日期：
- 环境类型（勾选）：`[ ] KVM 虚拟机` / `[ ] bare-metal 物理机`
- 候选版本：`openharmony-workload` 1.0.25 / Sdk 1.0.12（kit 已归档验证版本）
- kit 来源（勾选）：
  - `[ ]` 归档 `x64-kit-1.0.25`（4 HAP 哈希应与手册一致）
  - `[ ]` 用 `scripts/build-x64-probes-1.0.12.sh`（`b21d838` 或之后）重新构建
- kit 校验：`sh verify-x64-kit.sh` 结果：`[ ] PASS` / `[ ] FAIL`（附输出）
- 已交付 handoff ZIP 是否被修改：`[ ] 否` / `[ ] 是`（应为否）
- 本次是否运行公网检查：V7 `https://example.com/` `[ ] 可达且 PASS` / `[ ] 不可达（原因见偏差）`

## 2. 宿主机 / 虚拟化环境

### 2.1 KVM（如适用）

- 宿主机 `uname -a`：
- CPU 型号 / 核数：
- 虚拟化标志：`vmx` / `svm` 数量（命令 `grep -Eoc '(vmx|svm)' /proc/cpuinfo`）：
- `/dev/kvm` 状态（`ls -l /dev/kvm`）：
- KVM 模块（`lsmod | grep kvm`）：
- QEMU 版本（`qemu-system-x86_64 --version`）：
- 是否启用嵌套虚拟化（如适用）：
- 虚拟机配置：vCPU ___ / 内存 ___ GiB / 磁盘 ___ GiB / 磁盘接口 ___ /
  显示设备 ___ / 网络模式 ___ / 分辨率 ___×___
- 实际 QEMU 关键参数（确认含 `-enable-kvm -cpu host`）：
  ```text
  <粘贴完整 QEMU 命令行或关键参数>
  ```
- 完整 `host-env.txt` 已附加：`[ ]` 是
- 宿主机负载/steal（`uptime`、`vmstat 1 5`、`top`、`virsh domstats` 如适用）：
  ```text
  <粘贴关键输出>
  ```

### 2.2 bare-metal（如适用）

- 设备厂商/型号：
- CPU 型号/核数：
- BIOS/UEFI 版本与启动模式：
- 内存/磁盘：
- 显卡/显示输出/分辨率：
- 内核 `uname -a`：
- 电源/频率配置（如可获取）：
- 完整 `host-env.txt` 已附加：`[ ]` 是

## 3. 镜像与目标机基线

- 镜像文件名：
- 镜像 SHA256（实测）：
- 镜像来源/获取方式：
- 是否重新用 ISO 安装：`[ ] 是` / `[ ] 否（转换/复用既有盘，说明）：`
- 目标机 `uname -a`：
- 目标机参数：
  - `const.product.software.version`：
  - `const.ohos.version`：
  - `const.ohos.apiversion`：
  - `const.ohos.fullname`：
  - `const.product.model`：
  - `const.product.devicetype`：
  - `const.product.brand`：
  - `persist.hdc.mode.tcp`：___；`persist.hdc.port`：___
- `/proc` 挂载（`hidepid` 等）：
- 桌面分辨率/缩放：
- `/data` 可用空间：
- 目标机 shell/连接方式：`[ ] 本地/串口` / `[ ] hdc tcp` / `[ ] 其他：`
- 目标机是否修改系统分区/证书/权限：`[ ] 否` / `[ ] 是（说明）`（应为否）

## 4. 执行与结果

- 目标机工作目录：`/data/local/tmp/x64-kit-1.0.25`
- 执行命令：`sh run-x64-regression.sh 2>&1 | tee /data/local/tmp/regression-1.0.25-run.log`
- 使用 safe-input overlay（`uiInput text x64probe`）：`[ ] 是` / `[ ] 否`
- MAUI 窗口 origin（日志 `MAUI origin auto-detected from XComponent bounds: ...`）：
- 开始时间 / 结束时间（含时区）：
- 总耗时：
- 末尾 `RC=`：___；`REGRESSION COMPLETE (V0-V7)`：`[ ] 是` / `[ ] 否`
- 结果 tar 路径与 SHA256：
- 完整运行日志文件与 SHA256：
- hilog `hilog-session.txt` 行数 / fatal/crash/ANR 标记行数：
- 主要文件哈希（如与 kit 预期不同请说明）：

| HAP/文件 | 实测 SHA256 | 预期 | 结果 |
| --- | --- | --- | --- |
| `x64hap-webfull.hap` | | `49db441a...6f5b0` | `[ ] 匹配` |
| `x64hap-tlsdiag.hap` | | `9a5fc156...89528` | `[ ] 匹配` |
| `x64hap-maui.hap` | | `40084f9a...8771d` | `[ ] 匹配` |
| `x64hap-webview.hap` | | `f013a6fc...1dec` | `[ ] 匹配` |

## 5. V0–V7 结果（按原始结果核对）

| 编号 | 项目 | 期望摘要 | 实测/证据 | 结果 |
| --- | --- | --- | --- | --- |
| V0 | 版本/哈希/权限/API 契约 | Sdk 1.0.12、host `466297ea...`、UI abc `0a72c956...`、`INTERNET`+`GET_NETWORK_INFO`、API22 fail/API23 pass（构建侧） | | `[ ] PASS` `[ ] FAIL` |
| V1 | host/TZDIR/TLS | `X64_HAP_TLS_DIAG_RESULT ok`、`cultures=860`、custom TLS1.3、self/expired/wrong_host 拒绝、CRL good/revoked、`zones=419`、Berlin jan/jul、`CREATEDUMP exit=255 exists=False`、`PROCBLOCK dumpable_before=0` | | `[ ] PASS` `[ ] FAIL` |
| V2 | ASP.NET Core loopback | 两次 `passed=23 failed=0`、`dp-persist=ok(new)`→`ok(reused)`、`https-h3`、`quic-loopback`、`quic-kestrel`、`run_app exited: 0` | | `[ ] PASS` `[ ] FAIL` |
| V3 | MAUI 图形/a11y/输入 | `state=drawn`、`draws>=1`（历史 VMware 初始 6；KVM 可较少）、`nodes=9`、roles、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`、`tapped`/`swiped:Left`/`button-clicked`/精确 `entry-text:x64probe`（safe-input driver 使用 focus 后 `uiInput text x64probe`，窗口下移不应再导致 `3x64probe`）、最终 draws ___ | | `[ ] PASS` `[ ] FAIL` |
| V4 | host a11y 策略 | `accessibility provider status=1` 与 per-window action listener（或明确 fail-closed） | | `[ ] PASS` `[ ] FAIL` |
| V5 | 子窗口 guard | `subwindow-open:requested`→`returned`→`Failed:...code=801`（若平台行为不同，记录原文） | | `[ ] PASS` `[ ] FAIL` |
| V6 | 采集/长稳 | 600 s soak、PID ___ 存活、draws ___、hilog ___ 行 fatal 0、capture 三件套 1280×800 + layout；`snapshot_display` 结果 | | `[ ] PASS` `[ ] FAIL` |
| V7 | durable WebView | 离线 `V7-HTML-OK`/`V7_offline_HtmlWebViewSource`；HTTPS `phase=done offline=ok https=ok done=True`、`Example_Domain`/`https://example.com/`、`final:offline=ok;https=ok`；a11y status=1；权限 `INTERNET`+`GET_NETWORK_INFO` | | `[ ] PASS` `[ ] FAIL` |

结果 tar 内关键文件是否齐全（勾选）：`env.txt`、`regression-1.0.25-run.log`、
`hilog-session.txt`、`maui-steps-.../soak-metadata.txt`、`capture/screen.png`、
`capture/snapshot.jpeg`、`capture/layout.json`、`webview-*-result.txt`、`webview-status.txt`、
`webview-bm-dump.txt`。

## 6. 时序与性能对比（门槛 1）

记录本次运行的关键阶段耗时（如日志无直接阶段时长，可从时间戳/开始结束时间计算）：

| 指标 | VMware 基线（1.0.25 归档） | 本次运行 1 | 本次运行 2（如做） | 差异/备注 |
| --- | --- | --- | --- | --- |
| 总耗时（V0–V7） | | | | |
| env+tls+webfull | | | | |
| MAUI 初始就绪（等待 `pixels:ok`） | | | | |
| 输入步骤（tap/swipe/button/entry） | | | | |
| 600 s soak 实际墙钟 | | | | |
| capture + V7 | | | | |
| V6 PID/存活/draws | | | | |

- 是否超出建议 `<=5%` 回归边界：`[ ] 否` / `[ ] 是` / `[ ] 仅单次/无法比较`
- 差异原因分析（CPU/显示驱动/虚拟化/电源/后台负载等）：
- 宿主机是否有其他重负载：`[ ] 否` / `[ ] 是（说明）`

## 7. 偏差、失败与平台边界记录

- `createdump`：`[ ] exit=255 / dumpable_before=0（预期平台限制）` / `[ ] 其他：`
- 多窗口：`[ ] code=801（预期 fail-closed）` / `[ ] 其他：`
- 自动交互重试/WARN：
- V7 公网网络情况：
- 其他失败/偏差（附原始错误文本，不改写结果）：
- 是否使用了 debug profile / `PR_SET_DUMPABLE` 绕过：`[ ] 否` / `[ ] 是（不应为是）`

## 8. 回传文件清单与签名

- [ ] `RESULT.md`（本文件）
- [ ] `host-env.txt`
- [ ] `regression-1.0.25-run.log`
- [ ] `x64-kit-results-<timestamp>.tar.gz`
- [ ] `env.txt` / 关键结果文本（可包含在结果 tar 中，如单独提供请列出）
- [ ] 完整 hilog / 时序数据 / `vmstat` / `domstats`（如有）
- [ ] `verify-x64-kit.sh` 输出
- [ ] `SHA256SUMS`（覆盖以上所有回传文件）

操作人签名/日期：____________________
复核联系人/备注：____________________
