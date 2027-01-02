# OpenHarmony x64 KVM safe-input 1.0.25 / Sdk 1.0.12 复跑结果（2027-01-02）

**状态：** 在 WSL2 嵌套虚拟化 + Docker QEMU 的 KVM 轮次中，使用 safe-input overlay
（Entry focus 后 `uitest uiInput text x64probe`）完成完整 V0–V7：**V0–V7 全部 PASS**，
V3 精确 `entry-text:x64probe`、无前导 `3`。本轮验证了 2027-01-02 诊断的根因修复；但
环境不是安静原生 Linux KVM，也不是 bare-metal，且仅单次运行，**门槛 1 的最终性能/时序
与 bare-metal 确认仍未关闭**。x64 仍为 bounded feasibility，不构成发布/GA 声明。

## 1. 输入与证据

- 回传 ZIP：`x64-kvm-safe-input-1.0.25-20270102.zip`
  - SHA256 `d2b015399d0d9835a32f0018891eeec29185e62a033700bc899f54ad1f05c141`
  - 2,644,239 B，81 个 zip 条目 / 72 个常规文件；内部 `SHA256SUMS` 70 项通过。
- 结果 tar：`x64-kit-results-20270102-150635.tar.gz`
  - SHA256 `26c8629597279d25bc6834579e67afc4080f3d6d024ad11ca90cb3b2d60d92fa`
  - 解压树与 ZIP 内 `extracted/` 一致。
- 运行日志：`regression-1.0.25-safe-input.log`
  - SHA256 `4190cccc1d5908731b3488832781126b0647b99785627e2a71c4cbd74569f022`
- overlay：`overlay/run-x64-regression.sh` SHA256
  `54d36cf5ccb3d69df9edd8da8a7dbcb73b4a322df5ca2782a62dafe5ff422a51`
  （对应 `x64-kvm-safe-input-rerun-20270102.zip` sha256 `3aa07446...`）。
- 证据存档：
  `/storage/Users/currentUser/ohos-evidence/openharmony-workload-1.0.25-1.0.12-20270101/evidence/x64-kvm-safe-input-20270102/`
  （`VERIFICATION.md`、原始 ZIP、完整解压、`SHA256SUMS`）。

## 2. 环境

- 宿主机：WSL2 Linux `6.18.64.2-microsoft-standard-WSL2` x86_64，i7-12700H；
  `/dev/kvm`、`kvm_intel`/`kvm`、`nested=Y`、`vmx` 40；QEMU 10.0.13 在 Debian 13 Docker
  （`--device /dev/kvm --network host`）。
- QEMU：`-enable-kvm -machine q35 -cpu host -smp 4 -m 8192`、OVMF 4M、virtio 磁盘/网络/
  输入、`virtio-vga,xres=1280,yres=800`、VNC、user-mode NAT 10178；非 TCG。
- 镜像：`kaihong-installer-V6.1.2.00.iso`（SHA256 `cffc8420...`）；沿用此前用该 ISO
  全新建盘的 stock 6.1.2.00 qcow2 复跑，未修改系统分区/权限/证书。
- 目标机：KaihongOS `6.1.2.00` / API 23 / `OpenHarmony-6.1.0.35` / `x86_64_system`；
  HDC TCP `enable`、port 10178；`verify-x64-kit.sh` 两次全部 `OK`；4 个 HAP 哈希按报告与
  预期一致（回传 ZIP 不含 HAP 二进制，未本机重算 HAP 字节）。
- 负载：`host-env.txt` 运行前 load `2.81/5.23/6.67`，`arm64-run`（Lean）约 83% 单核；
  运行后 `15:07:23` load `26.77/10.80/7.31`、CPU 约 76–83% 忙；无运行中独立采样。

## 3. 结果矩阵（原始结果独立复核）

| 编号 | 结果 | 关键证据 |
| --- | --- | --- |
| V0 | **PASS（目标机侧）** | `verify-x64-kit.sh` 全 OK；4 HAP 安装成功；bm-dump release/os_integration；回传无 HAP 二进制，哈希按目标机校验输出/报告记录 |
| V1 | **PASS** | `cultures=860`、custom chain/TLS1.3、self/expired/wrong_host 拒绝、CRL good/revoked、`zones=419`、Berlin jan/jul、`CREATEDUMP exit=255 exists=False`、`PROCBLOCK dumpable_before=0` |
| V2 | **PASS** | webfull run1/run2 均 `passed=23 failed=0`、`dp-persist` new→reused、`https-h3`/`quic-loopback`/`quic-kestrel`、两次 `run_app exited: 0` |
| V3 | **PASS** | safe-input `uiInput text x64probe`，`PASS entry-text:x64probe exact`；原始事件 `entry-text:x` → … → **`entry-text:x64probe`**（无 `3`），layout TextInput `x64probe`；`uitest.log` 全 `No Error`；`state=drawn draws=2`（满足 `draws>=1`）、`nodes=9`、roles、`announce=True`、`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`、`display=1280x800@1.00`；tapped/swiped:Left/button-clicked 通过；最终 `draws=16671`；MAUI origin `211,146`、Entry `(277,486)`（默认窗口位置） |
| V4 | **PASS** | a11y provider `status=1` 与 per-window action listener registered |
| V5 | **PASS** | subwindow `code=801`；无异常/崩溃 |
| V6 | **PASS** | soak 600 s（epoch 1798872943→1798873545，602 s）、PID 4189 alive、draws 16671；hilog 6159 行 fatal 0；capture `screen.png`（1280×800 RGBA）、`snapshot.jpeg`（1280×800 JPEG）、`layout.json` TextInput `x64probe` 齐全；`snapshot_display` 成功 |
| V7 | **PASS** | 离线 `V7-HTML-OK`/`V7_offline_HtmlWebViewSource`；最终 `phase=done offline=ok https=ok done=True`、`Example_Domain`/`https://example.com/`、`final:offline=ok;https=ok`；a11y status=1；bm-dump `INTERNET`+`GET_NETWORK_INFO` 且 release |

## 4. 时序与门槛判定

- 独立从日志时间戳计算：START 14:54:07 → END 15:06:36 = **749 s**；VMware 基线 766 s
  → **-17 s / -2.2%**（在建议 `<=5%` 内）。
- 阶段：step1 38 s（基线 32）、MAUI 初始 35 s（34）、输入 20 s（52，无 root-tap 重试且无
  旧 45 s entry 等待）、soak 602 s（601）、capture+V7/收尾 50 s（46）。
- **门槛 1 仍 OPEN**：本轮为 WSL2 嵌套 + Docker QEMU、存在 Lean 背景任务（运行前 83%
  单核、运行后 load 26.77）、单次运行、无运行中 host 采样、bare-metal 未执行。749 s /
  -2.2% 是积极参考，但不能替代安静原生 Linux KVM 与 bare-metal 的最终时序/性能确认。
- 原 KVM 轮 V3 严格 FAIL 记录保留；safe-input overlay 只修改测试脚本 Entry 输入路径，
  未修改已交付 kit/HAP、旧 handoff ZIP、冻结分支或原始结果。

## 5. 限制

1. 回传 ZIP 不含 HAP 二进制，V0 HAP 哈希未本机重算（目标机 `verify-x64-kit.sh` 记录 OK）。
2. 环境信息来自执行人原始采集；本机无法远程复查 WSL2 主机。
3. 运行时背景负载/load 较高，且无运行中采样；性能结论需安静环境复跑。
4. bare-metal 物理机未执行；API 26 通用镜像、官方/社区 x64 MAUI pack 与平台限制产品确认
   仍为其余开放门槛。
