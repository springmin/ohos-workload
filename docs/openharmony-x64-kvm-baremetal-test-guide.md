# OpenHarmony x64 KVM / bare-metal 验证操作手册（1.0.25 / Sdk 1.0.12）

**状态（2027-01-02）：** 用于关闭 x64 中期发布门槛中的
**bare-metal/KVM x86_64 时序、性能、长稳** 门槛；本手册不构成 x64 发布/GA 声明。
目标环境是 **stock KaihongOS 6.1.2.00 x86_64 / API 23**，与已归档 VMware VM V0–V7
回归保持同一镜像/同一 kit，以便对比；API 26 通用镜像验证另行执行。

配套文档：

- 结果回传模板：`docs/openharmony-x64-kvm-baremetal-result-template.md`（随本手册交给测试机操作人填写）
- 已归档 1.0.25 回归：`docs/openharmony-x64-1.0.25-regression-validation.md`
- 中期门槛定义：`runtime-ohos/docs/plans/2027-01-02-ohos-x64-release-gates.md`
- 原 VMware/物理机手册：`docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md`
  （镜像安装、shell/HDC、系统参数等细节可参照；本手册仅覆盖 KVM/bare-metal 差异与本次 kit）

> 约束：不修改 stock 系统分区/权限/证书，不使用 debug profile 或
> `PR_SET_DUMPABLE` 绕过 sandbox，不修改已交付的 1.0.25 handoff ZIP。V0–V6 离线/loopback；
> V7 HTTPS 阶段会访问 `https://example.com/`，需单独记录公网条件。

---

## 1. 资源准备

### 1.1 两种执行环境

| 环境 | 用途 | 要求 |
| --- | --- | --- |
| **KVM 虚拟机** | 先做可重复验证；有硬件虚拟化时优先 | x86_64 Linux 主机，`/dev/kvm` 可用，`-enable-kvm -cpu host`；不能用 TCG |
| **bare-metal 物理机** | 最终时序/性能确认（排除虚拟化层） | 真实 x86_64 PC/迷你主机；物理显示输出或 dummy plug+远程输入；可用时再准备 |

### 1.2 镜像

使用与已归档 VMware 回归一致的官方镜像：

- 文件名：`kaihong-installer-V6.1.2.00.iso`
- 大小：4,416,864,256 字节
- SHA256：`cffc8420e6a0357ccb252349dd99e5f7f9af7479405500f691b37da3734507d2`
- CRC32：`4be49973`

下载/获取后先在宿主机校验 SHA256，并在回传模板中记录实际文件 hash。若来源/版本不同，
记录实际版本与 hash，并明确不能与 1.0.25 VMware 基线的结果混为同一镜像结论。
**不要修改镜像内系统文件、系统证书库或权限策略。**

### 1.3 KVM 主机准备

KVM 主机需为 x86_64 Linux，CPU 支持 Intel VT-x 或 AMD-V，BIOS/UEFI 开启虚拟化；
建议 4–8 核、8–16 GB 内存、100 GB+ SSD。共享云主机通常没有嵌套 KVM 或 CPU steal
偏高，优先使用物理服务器/工作站或支持嵌套虚拟化的裸金属云实例。

检查：

```sh
uname -a
lscpu | grep -E 'Model name|Virtualization|Flags'
grep -Eoc '(vmx|svm)' /proc/cpuinfo
ls -l /dev/kvm
qemu-system-x86_64 --version
qemu-system-x86_64 -accel help
```

若缺少 `/dev/kvm`：

```sh
# Debian/Ubuntu（示例；按发行版包名调整）
sudo apt-get install qemu-system-x86 qemu-utils libvirt-daemon-system virt-manager ovmf
sudo modprobe kvm_intel    # 或 kvm_amd
sudo usermod -aG kvm,libvirt "$USER"
# 重新登录后确认
ls -l /dev/kvm
```

云主机没有 `/dev/kvm` 时检查实例是否支持嵌套虚拟化；不支持则更换主机，不要用 TCG
作为性能/时序结论。记录主机 CPU 型号、内核、QEMU 版本、KVM 模块和 `/dev/kvm` 状态。

### 1.4 bare-metal 准备

- x86_64 PC/迷你主机，8 核左右、8–16 GB 内存、SSD、有线网卡；
- 有物理显示器+键鼠，或 HDMI dummy plug + 远程桌面/串口控制台；
- 固件启动模式（UEFI/Legacy）与 ISO 匹配；建议按官方说明使用 UEFI；
- 建议关闭不必要的省电/降频，记录 BIOS 版本、CPU 型号、内核、显卡/显示连接方式；
- 从同一 ISO 安装 stock KaihongOS，不要套用 VMware 专用额外配置；若硬件驱动/显示不兼容，
  记录现象并反馈，不要修改系统镜像规避。

---

## 2. KVM 虚拟机创建与启动

### 2.1 UEFI 固件

官方 KaihongOS x86 镜像按 VMware 文档要求使用 **UEFI**。QEMU 需提供 OVMF 固件：

```sh
# 路径按发行版实际包位置调整（常见 /usr/share/OVMF/OVMF_CODE*.fd 或 /usr/share/edk2/x64/...）
ls /usr/share/OVMF /usr/share/edk2/x64 2>/dev/null
```

安装时和安装后都使用同一 UEFI NVRAM 文件，避免启动项丢失。

### 2.2 磁盘与安装（示例）

以下为参考命令，镜像/固件路径替换为实际值；若 virtio 驱动在 stock 镜像中不可用，
再退回 IDE/SATA 或标准 VGA/e1000 并记录实际使用设备。

```sh
qemu-img create -f qcow2 kaihong-x64-kvm.qcow2 80G

# 首次安装（挂 ISO）
qemu-system-x86_64 \
  -name kaihong-x64-kvm \
  -enable-kvm -machine q35 -cpu host \
  -smp 4 -m 8192 \
  -drive if=pflash,format=raw,readonly=on,file=/path/to/OVMF_CODE.fd \
  -drive if=pflash,format=raw,file=./OVMF_VARS.fd \
  -drive file=kaihong-x64-kvm.qcow2,if=virtio,format=qcow2 \
  -cdrom /path/to/kaihong-installer-V6.1.2.00.iso -boot d \
  -device virtio-net-pci,netdev=n0 \
  -netdev user,id=n0,hostfwd=tcp::10178-:10178 \
  -device virtio-tablet-pci -device virtio-keyboard-pci \
  -vga virtio -display gtk,zoom-to-fit=on
```

- 显示分辨率目标 1280×800；若实际为其他分辨率，记录实际值并在 `env.txt` 中核对。
- 图形异常时可尝试 `-vga std` 或 `-vga vmware`，但必须记录实际设备并确认 V3 像素/绘制仍通过；
  不得把图形失败当作通过。
- 网络可用 user-mode hostfwd 或桥接；HDC TCP 端口以目标机 `param get persist.hdc.port`
  为准（原 VMware 手册记录默认参考端口 10178），不要硬编码错误端口。
- 安装完成后去掉 `-cdrom`/`-boot d`，从磁盘启动；GRUB 选择已安装系统正常启动项
  （不要选安装器/live）。
- 不要使用 `-accel tcg`、`-cpu max` 以外的无硬件加速选项；性能测试必须确认
  `-enable-kvm -cpu host` 生效。

安装后的启动命令示例：

```sh
qemu-system-x86_64 \
  -name kaihong-x64-kvm \
  -enable-kvm -machine q35 -cpu host \
  -smp 4 -m 8192 \
  -drive if=pflash,format=raw,readonly=on,file=/path/to/OVMF_CODE.fd \
  -drive if=pflash,format=raw,file=./OVMF_VARS.fd \
  -drive file=kaihong-x64-kvm.qcow2,if=virtio,format=qcow2 \
  -device virtio-net-pci,netdev=n0 \
  -netdev user,id=n0,hostfwd=tcp::10178-:10178 \
  -device virtio-tablet-pci -device virtio-keyboard-pci \
  -vga virtio -display gtk,zoom-to-fit=on
```

如需把 VMware 虚拟磁盘转换到 KVM：

```sh
qemu-img convert -p -f vmdk -O qcow2 old-vmware.vmdk kaihong-x64-kvm.qcow2
```

转换盘可能仍假设 VMware 虚拟硬件；必须记录转换来源/hash 与实际虚拟设备，结果只能作为
KVM 参考，不能标为 bare-metal 或原始 stock 镜像验证。能重新用 ISO 安装时优先重新安装。

### 2.3 bare-metal 安装

1. 将 `kaihong-installer-V6.1.2.00.iso` 校验后写入 U 盘/启动介质；
2. 按 UEFI（或镜像实际要求）启动安装器，安装到本机磁盘；
3. 首次重启进入已安装系统（不进入 live/安装器）；
4. 连接网络，准备 shell（目标机本地终端或 HDC TCP；见下节）；
5. 记录硬件型号、BIOS 版本、启动模式、显示输出方式和镜像 SHA256。

---

## 3. 目标机 shell、HDC 与基线环境

### 3.1 Shell / HDC

优先用目标机本地终端（root/developer shell 或串口 shell）；需要从宿主机传文件时用 HDC：

```sh
# 在目标机参数查询/开发调试环境开启（记录原值与修改值，仅记录环境变量类参数）
param get persist.hdc.mode.tcp
param get persist.hdc.port
# 若 tcp=disable 且开发调试需要，可开启并记录：
# param set persist.hdc.mode.tcp enable
# 确认 hdcd 运行
ps -ef | grep hdcd
```

宿主机连接（端口以目标机 `param get persist.hdc.port` 为准，原手册默认参考 10178）：

```sh
hdc tconn <target-ip>:10178
hdc list targets
hdc shell "param get const.product.software.version"
```

也可以直接把 kit 文件通过共享目录/U 盘/`hdc file send` 传送到
`/data/local/tmp/x64-kit-1.0.25/`。

### 3.2 记录环境基线

在目标机执行并保存输出（模板中有对应记录项）：

```sh
uname -a
id
cat /proc/mounts | grep -E ' /proc | /data | / '
for p in const.product.software.version const.ohos.version const.ohos.apiversion \
         const.ohos.fullname const.ohos.releasetype const.product.model \
         const.product.devicetype const.product.brand persist.hdc.mode.tcp persist.hdc.port; do
  echo "$p=$(param get $p)"
done
getprop 2>/dev/null | grep -Ei 'resolution|density' | head -20 || true
df -h /data
```

同时采集宿主机环境到 `host-env.txt`：

- KVM：`uname -a`、`lscpu`、`grep vmx|svm /proc/cpuinfo`、`ls -l /dev/kvm`、
  `lsmod | grep kvm`、`qemu-system-x86_64 --version`、`qemu-img info`、完整 QEMU 命令行
  （`tr '\0' ' ' </proc/<qemu-pid>/cmdline`）、镜像/磁盘 SHA256、vCPU/RAM/磁盘/显示/网络配置；
  如用 libvirt，另记录 `virsh dominfo`/`domstats`。
- bare-metal：CPU/主板/BIOS、内存/磁盘、GPU/显示输出、内核、`uname -a`、镜像 SHA256。

---

## 4. 测试 kit 与执行

### 4.1 使用已归档验证的 kit

优先使用 1.0.25 完整提交中已设备验证的 kit：

`evidence/x64-1.0.25-regression-20270102/full/extracted/x64-1.0.25-regression-20270102/build/x64-kit-1.0.25/`

（位于 1.0.25 完整提交 ZIP 的
`x64-1.0.25-regression-20270102/build/x64-kit-1.0.25/`；如交付方另行提供
`x64-kit-1.0.25/` 目录，请先核对以下哈希）。

预期 4 个 signed HAP：

| 文件 | SHA256 |
| --- | --- |
| `x64hap-webfull.hap` | `49db441ab0f74a0e4a76d9c0318802fda925246816737ff41f2a4c8b2ce6f5b0` |
| `x64hap-tlsdiag.hap` | `9a5fc15693040908dd8a5f3ce8e60ebf5b4a54e334125dda622f55a2bfd89528` |
| `x64hap-maui.hap` | `40084f9a5e07b2cbc965919aaa51024d68b74326414c84909397bcc72e88771d` |
| `x64hap-webview.hap` | `f013a6fc360211ef1d334ec1c17a22416cef005a920785ad87a5bf583af91dec` |

传到目标机 `/data/local/tmp/x64-kit-1.0.25/` 后：

```sh
cd /data/local/tmp/x64-kit-1.0.25
sh verify-x64-kit.sh
```

如现场需要重新构建 kit，使用修正后的 `ohos-workload/scripts/build-x64-probes-1.0.12.sh`
（`b21d838` 及之后的仓库版本），不要使用旧 handoff ZIP 中未修复的脚本，也不要覆盖已交付的
`x64-regression-handoff-1.0.25.zip`。重建脚本运行后仍需 `verify-x64-kit.sh`。

### 4.2 执行 V0–V7 回归

目标机保持屏幕点亮，在 `/data/local/tmp/x64-kit-1.0.25` 执行并保存日志：

```sh
cd /data/local/tmp/x64-kit-1.0.25
sh run-x64-regression.sh 2>&1 | tee /data/local/tmp/regression-1.0.25-run.log
```

- 预计 16–22 分钟；V6 soak 600 秒，V7 HTTPS 阶段访问 `https://example.com/`（VM NAT/桥接/
  物理机网络需可达；若公网不可达，记录 V7 网络原因并至少保留 V0–V6 结果，不要把 V7 记为 PASS）。
- 确认脚本末尾 `RC=0` 和 `REGRESSION COMPLETE (V0-V7)`，并记录结果 tar 路径
  `/data/local/tmp/x64-kit-results-<timestamp>.tar.gz`。
- 如自动交互某一步未命中，按脚本打印的 WARN/提示使用 `run-x64-probes.sh maui-collect`、
  `capture` 等补采集，并在模板记录偏差；不要伪造结果。
- **软键盘坐标提示（2027-01-02 诊断）：** `uitest uiInput inputText <x> <y> <text>` 会先
  在坐标点击；若窗口原点变化使 Entry 屏幕坐标落入已弹出的软键盘区域，可能先注入额外
  字符（如 KVM 的 `3`）。Entry focus 后优先使用 `uitest uiInput text x64probe`，或确认
  Entry 坐标位于软键盘上方；参见 `docs/openharmony-x64-v3-entry-diagnostic.md`。
- **safe-input 复跑 driver（2027-01-02）：** 仓库 `test/x64-probes/kit/run-x64-regression.sh`
  已改为 focus 后 `uiInput text x64probe`；使用归档 `x64-kvm-safe-input-rerun-20270102.zip`
  overlay 替换既有 kit 副本的 `run-x64-regression.sh` + `SHA256SUMS` 后
  `sh verify-x64-kit.sh` 通过即可复跑（不改原归档 kit/旧 ZIP）。2027-01-02 safe-input
  overlay KVM（WSL2+Docker）复跑已 V0–V7 PASS（749 s vs 766 s，-2.2%）；最终性能/
  bare-metal 确认仍需安静原生 KVM 或 bare-metal，见
  `docs/openharmony-x64-kvm-safe-input-1.0.25-validation.md`。
- **不要**在 soak 期间进行其他重负载测试/桌面操作；保持环境安静以便时序比较。

### 4.3 取回结果

```sh
# 宿主机
hdc file recv /data/local/tmp/x64-kit-results-<timestamp>.tar.gz .
hdc file recv /data/local/tmp/regression-1.0.25-run.log .
# 或目标机复制到共享目录/U 盘
```

同时保存目标机完整 hilog（脚本会收集 `hilog-session.txt`；如需要可另存 `hdc shell hilog > hilog-full.txt`），
以及 `env.txt`、`soak-metadata.txt`、`capture/`、`webview-*` 等原始文件（结果 tar 内已有）。

---

## 5. 时序/性能采集与对比

本手册的 V0–V7 主要验证功能/稳定性/平台边界；为关闭门槛 1，还需记录可比较的时序数据：

1. 从 `regression-1.0.25-run.log` 保存关键阶段时间戳（env/tls/webfull、MAUI 初始
   `pixels:ok` 等待、输入各步、600 s soak、capture、V7 完成、总耗时）。
2. 同一台 KVM/bare-metal 机器建议至少完成 **1 次完整 V0–V7**；做性能对比时建议在重启后
   再跑 2 次（共 2–3 次）并全部保留结果，避免把单次抖动当结论。
3. 记录测试时宿主机负载（不要在并行编译/下载/渲染时测）：
   - KVM：`uptime`、`vmstat 1 5`、`top -b -n1 | head -20`；如用 libvirt 记录
     `virsh domstats --state --cpu-total <vm>`；
   - bare-metal：`uptime`、CPU 频率/governor（如 `cpupower frequency-info` 或
     `/sys/devices/system/cpu/cpu*/cpufreq/scaling_governor`）、桌面/probe 以外的后台负载。
4. 与已归档 1.0.25 VMware VM 基线比较：记录总耗时和关键阶段耗时、是否超出回归边界
   （建议沿用 L7 的 `<=5%` 阈值，最终以产品确认口径为准），并解释任何差异（显示/设备驱动、
   CPU 型号、镜像、电源模式、KVM steal 等）。
5. 记录 soak 的 `maui_pid`、起止 epoch、PID 存活、draws、hilog 行数/fatal 标记、capture
   三件套分辨率；这些必须保持 PASS。

---

## 6. 验收判据与常见问题

### 6.1 必须满足

- [ ] 使用 stock KaihongOS 6.1.2.00 x86_64/API 23 镜像，镜像 SHA256/硬件/虚拟化配置已记录；
- [ ] KVM 使用 `-enable-kvm -cpu host`（非 TCG），或明确为 bare-metal；
- [ ] `verify-x64-kit.sh` 全部 OK，4 个 HAP 哈希与上表一致；
- [ ] V0–V7 全部 PASS（V7 公网不可达时单独标注，不伪造 PASS）；
- [ ] 600 s soak 后 PID 存活，无 `APP_FREEZE`/`CppCrash`/`JsError`/`THREAD_BLOCK`/
      `LIFECYCLE_TIMEOUT`/`FATAL`/`SIGSEGV`/`SIGABRT` 类 hilog，capture 三件套/布局完整；
- [ ] `createdump` 仍为预期平台限制（exit 255 / dumpable 0），多窗口 fail-closed `code=801`
      （或记录实际差异），无未捕获异常/崩溃；
- [ ] 未修改系统镜像/权限/证书，未使用 debug profile / `PR_SET_DUMPABLE` 绕过；
- [ ] 返回完整结果 tar、日志、环境信息、时序记录与填写好的结果模板。

### 6.2 常见问题

| 现象 | 处理 |
| --- | --- |
| `/dev/kvm` 不存在 | 检查 BIOS 虚拟化、`kvm_intel`/`kvm_amd` 模块、云主机嵌套虚拟化；仍无则更换主机 |
| 虚拟机黑屏/图形异常 | 确认 UEFI/OVMF 与启动项；尝试 `virtio`/`std`/`vmware` VGA 并记录；不要修改 stock 系统 |
| 无法启动 UEFI | 检查 OVMF 路径、firmware 与 NVRAM；ISO 磁盘与启动模式（UEFI）匹配 |
| HDC 连不上 | 检查网络可达、`persist.hdc.mode.tcp`、`persist.hdc.port`、防火墙/端口转发；用 `hdc list targets` |
| `bm install` 失败/磁盘不足 | 检查 `/data` 空间（错误 `9568288`），清理/扩容后重试；记录原始错误码 |
| Uinput/交互失败 | 确保窗口可见、分辨率和输入设备正常；按脚本提示手动重试并保存 `uitest.log`；不要修改结果 |
| 性能异常偏慢 | 确认不是 TCG、主机 CPU steal/overcommit 或后台负载；记录 `lscpu`/`vmstat`/`domstats` 并重跑 |
| V7 无法访问 example.com | 检查 NAT/桥接/DNS/防火墙；记录网络条件；V7 单独标注，不把离线结果混充 V7 |

---

## 7. 回传清单

将以下内容放入一个目录（建议命名 `x64-kvm-baremetal-<env>-<yyyymmdd>/`）并计算
`SHA256SUMS`：

- [ ] 填写的 `RESULT-TEMPLATE.md`（重命名为 `RESULT.md`）；
- [ ] `host-env.txt`（KVM 主机/bare-metal 硬件与虚拟化配置、QEMU 命令行、镜像 hash）；
- [ ] 目标机 `env.txt`、完整 `regression-1.0.25-run.log`；
- [ ] `x64-kit-results-<timestamp>.tar.gz`（含原始结果、hilog、capture、webview 文件）；
- [ ] 如单独采集：完整 hilog、时序数据/`vmstat`/`domstats` 输出；
- [ ] kit `verify-x64-kit.sh` 输出或确认记录；
- [ ] 偏差/失败说明（如有）与原始错误输出，不得删改原始结果。
