# OpenHarmony x64 KVM（WSL2 嵌套 + Docker QEMU）回归验证结果（2027-01-02）

**状态：** KVM 轮次完成了 stock KaihongOS `6.1.2.00` x86_64/API 23 的 V0–V7 尝试：
**V0、V1、V2、V4、V5、V6、V7 PASS；V3 严格判据 FAIL（Entry 文本为 `3x64probe`）**。
2027-01-02 诊断已确认 `3` 是测试输入坐标点击命中软键盘 `3` 键造成的污染（见
`docs/openharmony-x64-v3-entry-diagnostic.md`），不是产品逻辑回归；原轮次严格 FAIL
记录保留，完整复跑需改用安全输入路径。后续 safe-input overlay 复跑结果见
`docs/openharmony-x64-kvm-safe-input-1.0.25-validation.md`：KVM（WSL2+Docker）轮次
**V0–V7 全部 PASS**，V3 精确 `entry-text:x64probe`，749 s vs 766 s（-2.2%），但
WSL2 嵌套/Docker/背景负载/单次/无 bare-metal，门槛 1 仍待安静原生 KVM 与 bare-metal
最终确认。
KVM 硬件加速已确认（`-enable-kvm -cpu host`），但环境是 **WSL2 嵌套虚拟化 + Docker
容器内 QEMU**，不是原生 Linux KVM 宿主机，也不是 bare-metal。性能/时序门槛未关闭；
bare-metal 未执行。x64 仍为 bounded feasibility，不构成发布/GA 声明。

## 1. 输入与存档

- 完整回传 ZIP：`x64-kvm-baremetal-kvm-20270102.zip`
  - SHA256 `fdcb5455b6ad959d7017b4b1e5e749e33e7d18419a107aa0d4e57115adf97545`
  - 29,320,736 B，236 个 zip 条目 / 214 个常规文件；内部 `SHA256SUMS` 213 项通过。
- 主轮次（6.1.2.00）：
  - 结果 tar `x64-kit-results-20270102-133155.tar.gz` SHA256
    `8bbf28450822c5f9a5f6d3326702292f1dd779af75ddfd4e303555f55c8d877a`
  - 运行日志 `regression-1.0.25-6.1.2.00.log` SHA256
    `6c9b0328b01b841d6d034031b6b447d248c7ed433e2368011796113a43fb92e7`
  - V7 截图 `x64-v7-6.1.2.00-screen.png`（1,020,924 B，1280×800，sha256
    `f379f13d165eba1426c1a5d3dd1ce39c89601bda9c07b8e2ab1e81fb67666059`；已查看确认
    `x64hap-webview` 显示 example.com 多语言页面）
- 预升级试用轮（6.1.1.17，非手册期待 6.1.2.00 ISO；仅旁证）：
  - 结果 tar SHA256 `1578626d790eded12762098ef7086717d178022a5ee67e641bc755ce96b921af`
  - 日志 SHA256 `9b643f4aeb9499adc800967157a34d56cc33e0300475c8eb495f4d23c4f41fa7`
- 存档目录：
  `/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.25-1.0.12-20270101/evidence/x64-kvm-6.1.2.00-20270102/`
  （`VERIFICATION.md`、原始 ZIP、完整解压、`SHA256SUMS`）。

## 2. 环境

- 宿主机：`Linux springmin-p1gen5 6.18.64.2-microsoft-standard-WSL2 x86_64`，
  `12th Gen Intel(R) Core(TM) i7-12700H`，`/dev/kvm` 存在，`kvm_intel`/`kvm`，`nested=Y`，
  `vmx` 计数 40；QEMU 10.0.13 在 Debian 13 Docker 容器（`--device /dev/kvm --network host`）。
- QEMU：`-enable-kvm -machine q35 -cpu host -smp 4 -m 8192`、OVMF 4M、virtio 磁盘/网络/
  输入、`virtio-vga,xres=1280,yres=800`、VNC、user-mode NAT `10178→10178`；**非 TCG**。
- 主镜像：`kaihong-installer-V6.1.2.00.iso`（4,416,864,256 B，SHA256
  `cffc8420e6a0357ccb252349dd99e5f7f9af7479405500f691b37da3734507d2`，与手册一致），
  全新安装到 80 GiB qcow2；未使用 OTA 升级（6.1.1.17 的 OTA 尝试失败，最终用 6.1.2.00
  ISO 全新安装）。
- 目标机：`KaihongOS 6.1.2.00` / API 23 / `OpenHarmony-6.1.0.35` / `x86_64_system` /
  `hidepid=invisible`；`persist.hdc.mode.tcp` 原 disable，按手册在目标机开启并确认 HDC
  授权（port 10178）；未修改系统分区/证书/权限，未使用 debug profile。

## 3. 结果矩阵（基于原始结果文件独立复核）

| 编号 | 结果 | 关键证据 |
| --- | --- | --- |
| V0 | **PASS（目标机侧）** | `verify-x64-kit.sh` 全部 OK，4 个 HAP 安装成功；bm-dump 记录 `appDistributionType=os_integration`、`appProvisionType=release`。回传 ZIP 不含 HAP 二进制，HAP 哈希按目标机校验输出/报告记录，未本机重算字节。 |
| V1 | **PASS** | `X64_HAP_TLS_DIAG_RESULT ok`、`cultures=860`、custom chain/TLS1.3、self/expired/wrong_host 拒绝、stock system `PartialChain` 预期负向、CRL good/revoked、`zones=419`、Berlin jan/jul、`CREATEDUMP exit=255 exists=False`、`PROCBLOCK dumpable_before=0` |
| V2 | **PASS** | webfull run1/run2 均 `passed=23 failed=0`，`dp-persist` new→reused，`https-h3=ok(ok(http/3))`、`quic-loopback`、`quic-kestrel`，两次 `run_app exited: 0` |
| V3 | **FAIL（严格 entry 判据；其余子项通过；根因已诊断为测试输入坐标污染）** | 初始 `state=drawn draws=2`（满足 `draws>=1`；VMware 历史为 6）、`nodes=9`/roles/`announce=True`/`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`/`display=1280x800@1.00`；`tapped`/`swiped:Left`/`button-clicked` 首次通过；但 Entry 实际为 `entry-text:3x64probe`（逐步为 `entry-text:3`、`3x`…`3x64probe`），`layout.json` 文本也是 `3x64probe`；脚本 `WARN entry-text:x64probe exact not observed in 45s`，`uitest.log` 各输入均 `No Error`；最终 `draws=15337`。2027-01-02 诊断：回归窗口 origin 211,169 → Entry 屏幕 (277,509) 落在软键盘键 `3` 区域；同 KVM 默认窗口 (277,486) 下 `inputText` 与 `text` 均精确 `x64probe`；`focus-keyboard.png`/hilog 证实 `3` 来自 `inputText` 坐标点击软键盘，不是产品逻辑回归 |
| V4 | **PASS** | `accessibility provider status=1 (1=attached...)` 与 per-window action listener registered |
| V5 | **PASS** | `subwindow-open:requested` → `returned` → `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`；无未捕获异常 |
| V6 | **PASS** | 600 s soak（epoch 差 601 s），`maui_pid=4723` alive，`draws=15337`；hilog 6,178 行 fatal/crash/ANR 标记 0；capture `screen.png`（1280×800 RGBA，974,944 B）、`snapshot.jpeg`（1280×800 JPEG，109,752 B）、`layout.json` 三件套齐全；`snapshot_display` 成功 |
| V7 | **PASS** | 离线 `V7-HTML-OK`/`V7_offline_HtmlWebViewSource`；`phase=done offline=ok https=ok done=True`、`Example_Domain`/`https://example.com/`、`final:offline=ok;https=ok`；a11y status=1；bm-dump 权限 `INTERNET`+`GET_NETWORK_INFO`；V7 截图已查看确认 example.com 页面 |

预升级 6.1.1.17 轮：V0/V1/V2/V4/V5/V6/V7 PASS，V3 同样为 `3x64probe`；root-tap 首次
25 s 未命中后重试成功；hilog 6,256 行 fatal 0；使用旧 ISO（`033d9fc7...`，非 6.1.2.00），
仅作旁证；首次锁屏失败尝试日志记录超时/`RC=1`（日志文本未含 `10106102`/锁屏错误字样，
原因为操作人报告）。

## 4. 时序/性能与门槛判定

- 独立从日志时间戳计算：VMware 基线 766 s（06:31:41→06:44:27）；KVM 6.1.2.00 809 s
  （13:18:26→13:31:55，+43 s/+5.6%）；KVM 6.1.1.17 820 s（+54 s/+7.0%）。
- 6.1.2.00 输入步骤多出约 45 s 精确 entry 等待（13:20:08 inputText → 13:20:57 WARN）；
  若只减去 45 s 约 764 s（-0.3%），但这不是有效性能结论：V3 严格判据失败、输入口径不同、
  单次运行、宿主机存在 `arm64-run`/Lean 100% CPU 背景负载、QEMU 在 WSL2 嵌套虚拟化 +
  Docker 中运行，且两轮全新安装盘不同。
- **门槛 1（bare-metal/KVM 时序/性能/长稳）仍 OPEN**：KVM 功能性参考有价值（除 V3 外
  PASS），但不满足全量 V0–V7 PASS 与严格性能对比；bare-metal 未执行；原生 KVM 安静环境
  仍需复跑并排查 `3x64probe` 偏差。

## 5. 限制

1. 回传 ZIP 不含 HAP 二进制，V0 HAP 哈希未在本机重算（目标机 `verify-x64-kit.sh` 记录 OK）。
2. 宿主机环境/负载/OTA 尝试来自执行人采集的原始文本与截图；本机无法远程复查 WSL2 主机。
3. 6.1.1.17 OTA 失败无云端响应原文日志（仅有截图/`RESULT.md`）；首次失败尝试日志未含
   锁屏错误文本。
4. KVM 为 WSL2 嵌套 + Docker，不是原生 Linux KVM 或 bare-metal。
5. V3 `entry-text:3x64probe` 根因已由 2027-01-02 诊断确认：回归窗口下移 23 px 使
   `uitest uiInput inputText` 坐标 (277,509) 命中软键盘 `3` 键，先写入 `3`；同 KVM
   默认窗口坐标 (277,486) 下 `inputtext` 与 `text` 均精确 `x64probe`（证据见
   `.../evidence/x64-v3-entry-diagnostic-20270102/VERIFICATION.md` 与
   `docs/openharmony-x64-v3-entry-diagnostic.md`）。原轮次严格 FAIL 记录保留，不改为
   PASS；23 px 下移的具体窗口管理器触发序列未在诊断中独立复现（仅该触发条件仍属推断），
   完整复跑应使用 focus 后 `uiInput text x64probe` 或确认坐标位于软键盘上方。
   新 safe-input 回归驱动已加入 `test/x64-probes/kit/run-x64-regression.sh`，对应
   overlay 小包 `x64-kvm-safe-input-rerun-20270102.zip`（应用到既有 kit 副本，不改旧
   归档）。

本结果不改变 11.0.2 发布顺序与 x64 合并顺序；未修改任何代码、冻结/11.0.2/cleanup 分支或
已交付 1.0.25 handoff ZIP（`9ff21909...`）。
