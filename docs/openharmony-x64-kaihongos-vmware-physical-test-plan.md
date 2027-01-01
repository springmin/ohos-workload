# OpenHarmony x64 / KaihongOS 6.1（VMware 物理机）详细验证手册

**文档状态：** x64 bounded feasibility 验证手册（非 x64 发布/GA 声明）
**适用对象：** 在 x86_64 物理机上通过 VMware 安装 KaihongOS 桌面版（x86）6.1 社区版并执行测试的验证人员
**配套测试包：** `x64-kaihongos-test-kit.tar.gz`（本手册 + 签名 HAP + 校验与采集脚本）
**日期：** 2026-12-28（修订：明确 stock 官方镜像 T4 system 证书夹具为预期负向；HAP 与 2026-12-26 测试包相同）

> **2027-01-01 同步候选提示：** 本文档对应的 `x64-kaihongos-test-kit` 是 2026-12-28 的旧包（UI shell `32e40841...`）。验证 12.0 / 1.0.24 同步候选（Sdk 1.0.11，x64 host `466297ea...`、UI shell `0a72c956...`）请使用 `docs/openharmony-x64-1.0.11-regression-validation.md`；环境/安装/采集流程仍可沿用本文档。

> 本手册用于替换此前 QEMU TCG 测试镜像上的验证条件：**使用官方 KaihongOS 6.1 镜像正常安装的 VMware 虚拟机（或物理机）**，不施加 QEMU 测试镜像的临时补丁（不调整 ability 超时倍率、不关闭应用冻结看门狗、不追加 root test service/额外权限、不注入测试根证书）。所有测试流量均为本地 loopback 或本地文件夹具，**不访问公共互联网**。独立的公网能力 9 项检查请使用专用手册 `docs/openharmony-x64-vmware-public-network-9check.md`，与本离线门禁分开执行并单独记录，不混用结果。arm64 API 20/23/26 仍是主发布门槛，本手册不构成 x64 发布、GA 或产品支持承诺。

---

## 1. 测试目标与范围

### 1.1 必须验证的项目

| 编号 | 验证项 | 说明 |
| --- | --- | --- |
| T0 | 环境与镜像基线 | VMware/UEFI/3D 配置、KaihongOS 版本/API/型号参数、无系统镜像修改 |
| T1 | 测试包完整性与安装签名 | SHA256 校验、HAP 安装/卸载/启动、测试证书 release profile 是否被接受 |
| T2 | JIT Host/CLI/ICU/基线 | `x64hap-console-jit`：x64 host、JIT 启动、ICU 74.2 全球化、`BaseDirectory`/payload-in-libs、culture 数量 |
| T3 | NativeAOT Host | `x64hap-console-aot`：同镜像 NativeAOT 启动、`dynamicCode=False`、无 JIT 依赖 |
| T4 | TLS/信任链/CRL/TZDIR/诊断边界 | `x64hap-tlsdiag`：本地 X.509 链（custom 正向；stock 镜像 system 私有测试根预期拒绝；自签/过期拒绝）、TLS 1.3 握手、离线 CRL 吊销、TZDIR Europe/Berlin 与 zone 数量、`PROCDIAG`/`SHELLDIAG`/`CREATEDUMP`/`PROCBLOCK` |
| T5 | ASP.NET Core 本地 loopback 全套 | `x64hap-webfull`：Kestrel HTTP/1.1、h2c、HTTPS h1/h2、MVC/Razor/Blazor/SignalR/WebSocket/cookie auth/DataProtection/persist、静态 Web 资源、HTTP 代理、HTTPS CONNECT 代理、QUIC loopback、Kestrel h3 握手、SocketsHttpHandler HTTP/3、diagnostics |
| T6 | MAUI 图形/窗口/无障碍/像素 | `x64hap-maui`：窗口/ContentPage、GraphicsView 绘制/canvas present、生命周期、无障碍 shadow tree、native 位图像素回读 |
| T7 | MAUI 系统输入交互 | 点击空白区（tap）、左滑（swipe）、Probe Button 点击、Probe Entry 输入 `x64probe`、事件上报 |
| T8 | MAUI 子窗口行为 | 启动后约 300 秒请求 `Application.OpenWindow`；确认 1.0.11 shell guard 是否返回 `code=801`，或在当前镜像上实际创建成功 |
| T9 | 系统截图/布局能力（原样基线） | `snapshot_display`、`uitest dumpLayout`、`uitest screenCap` 在未加测试权限的镜像上的实际结果；记录，不修改镜像 |
| T10 | 安装/重启/长稳与日志 | force-stop/重启持久化（webfull 二次启动 `dp-persist=reused`）、长时运行、`hilog` 无致命崩溃/ANR/`THREAD_BLOCK`、启动耗时/稳定性记录 |
| T11 | 结果采集与回传 | 收集全部结果/日志/HAP 哈希并填写第 8 节记录表 |

### 1.2 明确不在本轮范围

- 不执行公共网络 TLS、公共证书吊销、公共 DNS/代理或真实互联网 QUIC/HTTP/3 测试。独立的公网能力 9 项检查另行按 `docs/openharmony-x64-vmware-public-network-9check.md` 执行，结果不混入离线 T0–T11。
- 不修改 KaihongOS 系统分区、不注入额外测试权限或根证书、不添加 QEMU 测试服务；仅使用包内签名 HAP 和文档中列出的命令。
- 不做 x64 产品发布/商店上架/FIPS/性能对标结论；arm64 API 20/23/26 与官方 11.0.2（等待官方 packs）不在本轮改动范围。
- 不使用 `DOTNET_*` 或 `COMPlus_*` 环境变量绕过运行时行为（除非文档明确要求记录默认值；不得作为通过依据）。

---

## 2. 测试包内容与校验

### 2.1 获取与校验测试包

测试包为 `x64-kaihongos-test-kit.tar.gz`，同目录提供 `x64-kaihongos-test-kit.tar.gz.sha256`（传输校验）和包内 `SHA256SUMS`（文件级校验）。

Windows 宿主机 PowerShell 校验示例：

```powershell
Get-FileHash -Algorithm SHA256 .\x64-kaihongos-test-kit.tar.gz
# 与 .sha256 文件中的值逐字符比对（不区分大小写）
```

在 Windows 宿主机解压（Windows 10 自带 `tar`）后也可先运行 PowerShell 校验：

```powershell
tar -xzf .\x64-kaihongos-test-kit.tar.gz
cd .\x64-kaihongos-test-kit
powershell -ExecutionPolicy Bypass -File .\verify-x64-kit.ps1
```

KaihongOS 内校验示例（解包后）：

```sh
cd /data/local/tmp/x64-kit
sh verify-x64-kit.sh
# 或
sha256sum -c SHA256SUMS
```

若 `sha256sum` 不可用，可在 Windows 上用 PowerShell 逐行核对 `SHA256SUMS`（文件格式：`<sha256>  <filename>`）。

### 2.2 测试包文件清单

| 文件 | 大小（字节） | SHA256 | 用途 |
| --- | ---: | --- | --- |
| `x64hap-console-jit.hap` | 99,365,658 | `83cb6359ab38c00bd8bf69e348daad9ec2cb0de31cfc1c91c0515bc1141de527` | T2：JIT Host/CLI/ICU/全球化基线（`X64_HAP_RESULT`） |
| `x64hap-console-aot.hap` | 51,125,655 | `15ffcf4f1faa90318379e8d28bc67ef3fcaf1974ab864f02f9c88545e25ee7e5` | T3：NativeAOT Host（`X64_HAP_AOT_RESULT`，既有已验证构建） |
| `x64hap-tlsdiag.hap` | 99,779,701 | `7ee1503292ef2b249c1a6aad01e57e25ca1d15daacc6b4c762fad686902d9cd5` | T4：本地 X.509/TLS 1.3/CRL/TZDIR/createdump 诊断 |
| `x64hap-webfull.hap` | 129,175,998 | `4e9da98757a923fd214fc38926570dd6e73af0fe935436c1c26fbf69de756283` | T5：ASP.NET Core 本地 loopback 全套（含 QUIC/HTTP/3） |
| `x64hap-maui.hap` | 107,773,197 | `e9a6acb30e0bfa95c6782441bf9f59e647b450bba64711d467d6cbdcc2d93b60` | T6–T8：MAUI 图形/无障碍/像素/输入/子窗口 guard |
| `TEST-PLAN.md` | - | 见 `SHA256SUMS` | 本详细验证手册 |
| `run-x64-probes.sh` | - | 见 `SHA256SUMS` | KaihongOS 内自动化执行与结果采集脚本 |
| `collect-x64-results.sh` | - | 见 `SHA256SUMS` | 结果打包脚本 |
| `verify-x64-kit.sh` | - | 见 `SHA256SUMS` | KaihongOS/宿主机 shell 校验脚本 |
| `verify-x64-kit.ps1` | - | 见 `SHA256SUMS` | Windows PowerShell 校验脚本 |
| `SHA256SUMS` | - | - | 除自身外全部文件 SHA256 清单 |

全部 HAP：

- 包名（bundleName）统一为 `mauidemo.dotnet.springmin.com`，应用名分别不同；安装新 HAP 前需先卸载/替换同一 bundle（测试脚本会自动 `aa force-stop` + `bm uninstall` + `bm install`）。
- 使用 OpenHarmony 测试证书 release profile 签名（`OpenHarmonyApplication.pem` + `OpenHarmonyProfileRelease.pem`/`release.p7b`，`app-distribution-type=os_integration`，不含设备 UDID 绑定），并已用 `hap-sign-tool verify-app` 验证。该签名仅用于测试，不是产品发布签名。
- 四个 JIT 探针 HAP（`x64hap-console-jit.hap`、`x64hap-tlsdiag.hap`、`x64hap-webfull.hap`、`x64hap-maui.hap`）均为 `net12.0-openharmony23.0`、`openharmony-x64`、`x86_64`、JIT，内嵌 x64 ICU 74.2 库与 `icudt74l.dat`，使用含 1.0.11 `createShellSubWindow` guard 的 x64 测试 UI shell（`ets/modules.abc` sha256 `32e4084104f982626a07683543b5d88fe8ebfa15df20d19d5a298110b7980979`，可在包内复查），并携带 2026-12-26 修复 HTTP/3 客户端裁剪后的 x64 runtime pack（`System.Net.Http.dll` 保留 `TrySendUsingHttp3Async` 路径）。
- `x64hap-console-aot.hap` 是此前已在 KaihongOS 6.1 x86 QEMU 验证过的 NativeAOT 构建（`libx64hap-aot.so`、`runtime-mode=aot`、内嵌 ICU 74.2 数据，UI shell 非 1.0.11 guard），仅用于 T3 NativeAOT Host 验证；不用于 HTTP/3 或子窗口验证。
- 测试包内的 `SHA256SUMS` 绑定到上述确切文件；不要混用旧版本 HAP。

---

## 3. 环境准备：物理机上的 VMware 安装 KaihongOS 6.1

以下步骤基于 KaihongOS 官方 VMware/QEMU 使用说明与官方镜像信息整理；虚拟机安装完成后**不要**再做任何测试专用修改。

### 3.1 宿主机与 VMware 要求

- 宿主机：Windows 10 及以上（官方 VMware 指导要求），x86_64 CPU 支持硬件虚拟化，推荐 8 核、16 GB 内存、SSD、支持 VMware 3D 图形加速的显卡。
- VMware Workstation Pro 17 及以上。
- 虚拟机建议配置：
  - 固件：**必须 UEFI**（虚拟机设置 -> 选项 -> 高级 -> 固件类型 UEFI）。
  - 内存/处理器：建议分配宿主机约一半（至少 4 GB 内存，推荐 8 GB 以上；至少 4 个 CPU 核心）。
  - 硬盘：**至少 64 GB**（安装完成及缓存需要空间；建议 80 GB 以上）。
  - 显示：勾选 **加速 3D 图形**；最大客户机图形内存 **>= 2 GB**（推荐）。
  - 网络：NAT（默认即可；测试仅需本地 loopback，不需要外网）。
  - 声卡（可选，按官方建议）：`sound.virtualDev = "hdaudio"`。
- 在虚拟机所在目录的 `.vmx` 文件中追加/确认（官方建议，避免图形卡顿）：

```text
guestinfo.vmwgfx.vkms_enable = "TRUE"
sound.virtualDev = "hdaudio"
```

### 3.2 镜像与安装

1. 获取官方 **KaihongOS 桌面版（x86）6.1 社区版 V6.1.2.00** 安装镜像：
   - 文件名：`kaihong-installer-V6.1.2.00.iso`
   - 大小：**4,416,864,256 字节**
   - SHA256：`cffc8420e6a0357ccb252349dd99e5f7f9af7479405500f691b37da3734507d2`
   - CRC32：`4be49973`
   - 下载入口：KaihongOS 官方资源页（`developer.kaihong.com/X86` / 官方 `freedownload` 资源）。
2. VMware 新建虚拟机：典型配置 -> 选择/挂载上述 ISO -> 设置 UEFI、3D 加速、磁盘 >=64 GB、内存/CPU/NAT。
3. 启动虚拟机按官方安装向导安装 KaihongOS 到虚拟磁盘；安装完成后重启。
4. GRUB 菜单出现时用方向键选择 **VMWare** 项进入系统（不要选择安装器/live 项）。
5. 桌面进入后，建议在“组件管理”中安装 **VMware Tools**（需要 `/data` 至少约 10 GB 空闲），用于复制/粘贴、拖拽文件和共享文件夹；如不安装，可用其他方式传文件。
6. 记录虚拟机配置与镜像校验结果（第 8 节 T0）。

### 3.3 获取 KaihongOS shell（用于执行本手册命令）

任选一种可用方式；推荐使用 **HDC** 或串口终端：

**方式 A：HDC（推荐，便于传包和安装）**

1. 镜像默认 `persist.hdc.mode.usb=enable`、`persist.hdc.mode.tcp=disable`；在 KaihongOS 内确认开发者调试/Hdc 服务可用（可在设置中开启开发者模式/调试，或在 KaihongOS 终端/串口 shell 中执行）：
   ```sh
   param get persist.hdc.mode.tcp
   # 若为 disable，开发调试环境可临时开启（会改变运行参数，仅记录在环境信息中）：
   param set persist.hdc.mode.tcp enable
   ps -ef | grep hdcd
   ```
   若 `hdcd` 未运行，可按官方说明执行 `service_control start hdcd` 或重启系统。KaihongOS 的 TCP HDC 端口默认参考官方 QEMU 说明为 **10178**（可用 `param get persist.hdc.port` 确认实际值；若端口不同以实际值为准）。
2. 在宿主机（已安装 OpenHarmony SDK/hdc 工具）执行：
   ```sh
   hdc tconn <虚拟机IP>:10178
   hdc list targets
   hdc shell "param get const.product.software.version"
   ```
   虚拟机 IP 可在 KaihongOS 设置/网络信息中查看（VMware NAT 下宿主机通常可直接访问该 IP）。
3. 后续可用 `hdc install -r <hap>` 安装、`hdc shell` 进入 shell、`hdc file send/recv` 传输文件。

**方式 B：虚拟机内终端/串口 shell**

- 如果 KaihongOS 桌面已提供终端应用，直接打开终端。
- 如无可用终端，可按官方 `vmware__VMWARE_USAGE.md` 的“如何进入串口终端”为虚拟机添加串行端口（例如命名管道 `\\.\pipe\khvm`），启动参数保证 `console=ttyS0,115200 8250.nr_uarts=1`，在宿主机用 MobaXterm 连接命名管道获得控制台 shell。
- 使用 `bm`/`aa` 安装启动时如遇权限不足（普通 shell 用户无 `INSTALL_BUNDLE` 权限），改用方式 A 的 `hdc install -r`，或使用具有开发者权限的 root shell；不要修改系统分区/权限策略。

### 3.4 记录环境基线（T0）

在 KaihongOS shell 中执行并记录输出（脚本也会自动收集到 `env.txt`）：

```sh
uname -a
id
cat /proc/mounts | grep -E ' /proc | /data | / '
for p in const.product.software.version const.ohos.version const.ohos.apiversion \
         const.ohos.fullname const.ohos.releasetype const.product.model \
         const.product.devicetype const.product.brand persist.hdc.mode.tcp; do
  echo "$p=$(param get $p)"
done
```

预期参考值（以实际镜像为准并记录）：

- `const.product.software.version` 与 `const.ohos.version`：`KaihongOS 6.1.2.00`
- `const.ohos.apiversion`：`23`（API 23）
- `const.ohos.fullname`：`OpenHarmony-6.1.0.35`
- `const.ohos.releasetype`：`Release`
- `const.product.model`：`x86_64_system`
- `const.product.brand` / `manufacturer`：`Kaihong`
- 记录桌面分辨率、缩放、VMware 3D 加速状态、CPU/内存分配、官方镜像 SHA256 校验结果。

---

## 4. 将测试包放入 KaihongOS 并做安装前检查

### 4.1 传入测试包

任选其一：

- **HDC**：
  ```sh
  hdc file send x64-kaihongos-test-kit.tar.gz /data/local/tmp/
  hdc shell
  ```
- **VMware Tools**：拖拽测试包到桌面/文件管理器，再复制到 `/data/local/tmp/`（或直接用文件管理器解压到可访问目录）。
- **共享文件夹/USB 等**：复制到 `/data/local/tmp/x64-kit.tar.gz`。

### 4.2 解包与校验

```sh
cd /data/local/tmp
mkdir -p x64-kit
tar -xzf x64-kaihongos-test-kit.tar.gz -C x64-kit
cd x64-kit
ls -l
sh verify-x64-kit.sh
```

若 `tar`/`sha256sum` 不在默认 PATH，使用 `/system/bin/busybox tar`、`/system/bin/busybox sha256sum` 或先在宿主机解压后通过 `hdc file send` 逐文件传送到 `/data/local/tmp/x64-kit/`。

校验必须全部 `OK`；记录 `verify-x64-kit.sh` 完整输出。若哈希不匹配，停止测试并重新获取测试包。

### 4.3 安装与卸载基本命令

KaihongOS shell（root/开发者权限）：

```sh
aa force-stop mauidemo.dotnet.springmin.com
bm uninstall -n mauidemo.dotnet.springmin.com || true
bm install -p /data/local/tmp/x64-kit/<hap>
bm dump -n mauidemo.dotnet.springmin.com
aa start -a EntryAbility -b mauidemo.dotnet.springmin.com
```

HDC 方式（宿主机）：

```sh
hdc install -r <hap>
hdc shell "bm dump -n mauidemo.dotnet.springmin.com"
hdc shell "aa start -a EntryAbility -b mauidemo.dotnet.springmin.com"
```

说明：

- 所有 HAP 的 bundleName 都是 `mauidemo.dotnet.springmin.com`；**每换一个 HAP 必须先卸载/替换**，否则会安装失败或运行旧包。
- 首次安装后记录安装返回码和 `bm dump` 输出；若报错，保存完整 stdout/stderr 和错误码（例如 `9568288 insufficient disk memory` 表示 `/data` 空间不足，需扩盘/清理；`9568344 install parse profile prop check error` 为 profile 属性校验失败；`9568257` 等签名/安装错误请记录原文并反馈）。本测试包使用测试证书 release/os_integration profile，不绑定 UDID。
- 测试脚本会自动执行卸载/安装/启动/收集；若现场权限不允许脚本中的 `bm`，可按本手册手工流程完成并在每步后运行 `run-x64-probes.sh maui-collect`/手动复制结果文件。

### 4.4 仅用 HDC 的手工流程（脚本不可用时的备选）

若宿主机已通过 `hdc` 连接虚拟机（见 3.3 方式 A），可按以下顺序完成单个探针（以 `x64hap-console-jit.hap` 为例；其他 HAP 同理）：

```sh
hdc install -r x64hap-console-jit.hap
hdc shell "aa start -a EntryAbility -b mauidemo.dotnet.springmin.com"
# 等待结果出现（Webfull 可能需 1-3 分钟）
hdc shell "find /data/app/el2/100/base/mauidemo.dotnet.springmin.com /data/local/tmp -name x64hap-result.txt 2>/dev/null"
hdc shell "cat /data/app/el2/100/base/mauidemo.dotnet.springmin.com/haps/entry/temp/x64hap-result.txt"
hdc shell "cat /data/app/el2/100/base/mauidemo.dotnet.springmin.com/haps/entry/files/dotnet-status.txt"
hdc shell "aa force-stop mauidemo.dotnet.springmin.com"
hdc shell "bm uninstall -n mauidemo.dotnet.springmin.com"
```

- 其他探针结果文件名见第 10 节；webfull 还需保存 `.../haps/entry/temp/x64hap-webfull-console.log`。
- 若 `hdc shell` 权限不足以读取应用私有目录，请在串口/root shell 中执行同样的 `cat`/脚本收集命令，或使用 `hdc file recv` 前先在 guest 侧用脚本复制到 `/data/local/tmp/`；不要修改系统分区或安全策略。
- HDC 逐项手工测试时，建议把每个探针的结果复制到 `/data/local/tmp/x64-kit-manual/`，最后与记录表一起打包回传。

---

## 5. 自动化执行（推荐流程）

测试包提供 `run-x64-probes.sh`（在 KaihongOS 内执行）和 `collect-x64-results.sh`。脚本默认把结果写到 `/data/local/tmp/x64-kit-results/<时间戳>/`（可用环境变量 `X64_RESULTS_DIR` 覆盖）。

在 KaihongOS shell 中：

```sh
cd /data/local/tmp/x64-kit
sh run-x64-probes.sh all
```

执行顺序与内容：

1. `env`：记录系统版本/参数/挂载/命令路径到 `env.txt`。
2. `baseline`：依次安装并运行 `x64hap-console-jit.hap`、`x64hap-console-aot.hap`，保存 `baseline-jit-*`、`baseline-aot-*` 结果和 status。
3. `tls`：安装运行 `x64hap-tlsdiag.hap`，保存 `tlsdiag-result.txt` 与 status。
4. `webfull`：
   - 首次安装并启动 `x64hap-webfull.hap`，等待结果，保存为 `webfull-run1-result.txt`、status 和 console log（首次 `dp-persist=ok(new)`）。
   - `aa force-stop`（**不卸载**），删除旧结果文件后再次启动，等待结果保存为 `webfull-run2-result.txt`（第二次 `dp-persist=ok(reused)`）。
5. `maui`：安装启动 `x64hap-maui.hap`，等待包含 `pixels:ok` 的初始结果并保存为 `maui-result-t0.txt`，随后脚本提示手工交互。
6. `capture`：在未加测试权限的镜像上尝试 `snapshot_display`、`uitest dumpLayout`、`uitest screenCap`，保存返回码/日志/产生的文件（失败也记录，不改系统）。
7. 脚本结束前打印 `RESULTS_DIR=...`。按第 6.8 节完成 MAUI 手工交互和子窗口等待后，再执行：
   ```sh
   sh run-x64-probes.sh maui-collect
   sh collect-x64-results.sh
   ```
8. 将 `/data/local/tmp/x64-kit-results-*.tar.gz` 或整个结果目录拷回宿主机交回（HDC：`hdc file recv /data/local/tmp/x64-kit-results-xxxx.tar.gz .`；或 VMware 共享文件夹/拖拽）。

如脚本因现场权限/环境失败，可按第 6 节逐项手工执行；每个 HAP 执行后至少保存 result 文件、`dotnet-status.txt`、`bm dump`、安装/启动输出。

---

## 6. 详细测试步骤与预期结果

### 6.1 T1 测试包校验与安装

- 执行第 4.2 节校验：所有文件哈希 OK，输出 `x64 kit checksums and required files OK`。
- 清理旧版本：`aa force-stop ...; bm uninstall -n mauidemo.dotnet.springmin.com`。
- 记录第一次安装 `x64hap-console-jit.hap` 的 `bm install` 返回码（应为 0）、`bm dump` 中 installed/version/bundleName 信息。
- 通过标准：校验全 OK；clean install 成功；`bm dump` 能看到 bundle；`aa start` 返回成功。

### 6.2 T2 JIT Host / ICU / 全球化基线（`x64hap-console-jit.hap`）

步骤：安装 `x64hap-console-jit.hap`，`aa start -a EntryAbility -b mauidemo.dotnet.springmin.com`，等待并读取 `x64hap-result.txt` 与 `dotnet-status.txt`。

预期文本（关键字段）：

- `X64_HAP_RESULT ok culture=zh-Hans-CN cultures=860 framework=.NET 12.0.0-dev os=Linux ...`
  （`culture` 随系统语言，可为其他中文/英文 locale；`cultures=860` 是本镜像 + 内置 ICU 74.2 的期望值，必须为 860；`os=Linux ...` 内核版本随物理机/VMware 环境变化，正常）。
- `BaseDirectory=/data/storage/el1/bundle/entry/libs/x86_64`
- status/host 日志中可见：
  - `payload-in-libs: running from /data/storage/el1/bundle/entry/libs/x86_64`
  - `ICU data ready` 且 `globalization: invariant=0 icu=1 data=app icu_data=.../files/icu/`
  - `runtime-mode=jit`
  - `run_app exited: 0`
- 可在 root shell 检查应用 ICU 文件存在且大小为 **31,981,568 B**：
  ```sh
  ls -l /data/app/el2/100/base/mauidemo.dotnet.springmin.com/haps/entry/files/icu/icudt74l.dat
  ```
- 通过标准：结果 `ok`、`cultures=860`、`BaseDirectory` 为 `/data/storage/el1/bundle/entry/libs/x86_64`、status 无异常退出；记录启动到结果出现的时间。

### 6.3 T3 NativeAOT Host（`x64hap-console-aot.hap`）

步骤：卸载后安装 `x64hap-console-aot.hap`，启动，检查 `x64hap-result.txt` 与 status。

预期：

- `X64_HAP_AOT_RESULT ok culture=... cultures=860 framework=.NET 12.0.0-dev os=Linux ... dynamicCode=False`
- status/host 日志：`runtime-mode=aot`、`aot=1`、`libs/x86_64/libx64hap-aot.so` 被加载、无 `libcoreclr.so` 依赖（可 `ls` 检查）、`OHOS_HOST start_app aot entry rc=0`、`run_app exited: 0`。
- 通过标准：`ok`、`dynamicCode=False`、`cultures=860`、无崩溃、正常退出。

### 6.4 T4 TLS / 信任链 / CRL / TZDIR / 诊断边界（`x64hap-tlsdiag.hap`）

步骤：卸载后安装 `x64hap-tlsdiag.hap`，启动，等待 `x64hap-tlsdiag-result.txt`（约数秒到数十秒），同时保存 `dotnet-status.txt`。

逐项预期：

1. **本地 X.509 链**（仅本地证书夹具，无外网）：
   - `TRUSTPROBE chain custom ok=True status=[]`
   - `TRUSTPROBE chain system`：该探针的 `system-leaf.pem` 由测试包内私有夹具根 `system-root.pem`（`CN=Maui Trust Probe System Root`）签发；该根**不在 HAP 的 `trust-ca.pem` 中，也不在未修改官方镜像的 `/system/etc/security/certificates` 中**。因此 **stock 官方镜像预期**为 `ok=False status=[PartialChain]`（对未信任私有根的正确拒绝，不是运行时失败）。仅当测试镜像明确声明已把 `system-root.pem` 注入系统证书目录时，预期才为 `ok=True status=[]`；必须在记录表中注明环境类型。
   - `TRUSTPROBE chain self ok=False status=[UntrustedRoot]`
   - `TRUSTPROBE chain expired ok=False status=[NotTimeValid]`
2. **本地 SslStream TLS 1.3**（本地 loopback）：
   - `TRUSTPROBE tls custom ok=True detail=Tls13`
   - `TRUSTPROBE tls system`：与 T4.1 相同的 stock/注入环境规则——stock 官方镜像预期 `ok=False` 且 `detail=AuthenticationException:...`（私有测试根被系统信任库拒绝）；只有明确声明注入 `system-root.pem` 的测试镜像才预期 `ok=True detail=Tls13`。
   - `TRUSTPROBE tls self ok=False detail=AuthenticationException:...`
   - `TRUSTPROBE tls expired ok=False detail=AuthenticationException:...`
   - `TRUSTPROBE tls wrong_host ok=False detail=AuthenticationException:...`
3. **离线 CRL 吊销**（本地 HTTP 夹具端口 58080，两个不同 CDP URL）：
   - `REVOCATION ok=True chain_good=True status_good=[] tls_good=True:Tls13 chain_revoked=False status_revoked=[Revoked] tls_revoked=False:AuthenticationException:... crl_requests=good=1,revoked=1`
4. **TZDIR**（本测试包内置 tzdata）：
   - `TZPROBE tzdir=/data/storage/el2/base/haps/entry/files/tzdata tzid=Europe/Berlin tzoffset=jan=01:00:00,jul=02:00:00 zones=419`
   - 若 `zones` 或 `tzdir` 不符，记录实际值并检查 HAP 是否使用正确 tzdata 构建（测试包应显示 `zones=419`）。
5. **诊断/procfs 边界**（记录实际值，评估是否与已知 QEMU 镜像一致）：
   - `PROCDIAG pid=... ppid=... self_mem=... parent_mem=...`
   - `PROCDIAG proc_mount=proc /proc proc ...`（QEMU 测试镜像为 `rw,relatime,gid=3009,hidepid=invisible`；VMware 官方镜像可能不同，记录）
   - `PROCDIAG status=Name: ... Uid: 200...`（记录 dumpable/uid 等字段，不要求特定值）
   - `SHELLDIAG ...`（记录子 shell 对 `/proc/<parent>/mem` 和 status 的访问结果）
   - `CREATEDUMP ...`：QEMU 镜像预期为 `exit=255 exists=False ... open(/proc/<pid>/mem) FAILED No such file or directory (2)`（app sandbox procfs 限制，**不是** TLS/运行时崩溃）；如果在 VMware 镜像上得到其他结果，记录完整行、dump 文件是否存在、大小和首 4 字节（`DUMP` 表示成功）。**不要**在测试前设置 `PR_SET_DUMPABLE`（已知会导致 createdump suspend/挂起应用）。
   - `PROCBLOCK ... dumpable_before=... prctl_set_rc=... dumpable_after=... self_mem_after=... parent_mem_after=... core_pattern=... ptrace_scope=...`（记录完整行）
6. status 关键字段：`trust: mode=both ... dir=/system/etc/security/certificates app=1 system=1`、`globalization: invariant=0 icu=1 data=app`、`run_app exited: 0`。
7. 通过标准：1–4 必须符合上述预期（**stock 官方镜像**：custom 链/TLS 通过；self/expired/wrong_host 拒绝；`chain system` 预期 `PartialChain`、`tls system` 预期 `AuthenticationException`，均按预期负向记录；**仅声明注入了 `system-root.pem` 的测试镜像**才要求 system 正向通过并必须记录注入事实）；CRL 与 TZDIR 必须通过。5 作为诊断边界证据记录（若 `CREATEDUMP` 失败需记录并以已知平台边界判断，不误判为运行时失败）。补充：现有探针无法在未修改 stock 镜像上替代“真实系统 CA 签发链”的系统信任正向验证；如产品验收必须包含该正向路径，应使用单独声明并记录注入的测试镜像，或在获得批准后设计使用真实系统 CA 的离线/受控测试，不能把 stock 上的 `PartialChain` 误判为运行时缺陷。

### 6.5 T5 ASP.NET Core 本地 loopback 全套（`x64hap-webfull.hap`）

该 HAP 在单进程内启动 Kestrel 并自测，所有连接均为 `127.0.0.1` loopback；不访问外网。

步骤（对应脚本 `webfull` 自动完成，建议手工复核）：

1. 干净安装 `x64hap-webfull.hap` 并启动，等待 `x64hap-webfull-result.txt`（一般 1–3 分钟，取决于机器速度；脚本超时 300 秒）。
2. 保存第一次结果（`webfull-run1-result.txt`）、console log（应用 temp 下 `x64hap-webfull-console.log`）和 status。
3. 执行 `aa force-stop mauidemo.dotnet.springmin.com`，**不要卸载**；删除旧结果文件后再次启动，等待第二次结果（`webfull-run2-result.txt`）；第二次 `dp-persist` 应为 `ok(reused)`。
4. 逐项检查结果行中的 23 个检查项：

预期第一行：

```text
X64_HAP_WEB_FULL_RESULT ok passed=23 failed=0 dpDir=... dpToken=... health=ok;root=ok;mvc-api=ok;sha1=ok;razor-view=ok;razor-page=ok;static-web-assets=ok(ok(len=250527));blazor-render=ok;blazor-negotiate=ok;signalr-negotiate=ok;websocket-ws=ok;cookie-auth=ok;dataprotection=ok;dp-persist=ok(ok(new));h2c=ok(ok(http/2));https-h1=ok(ok(tls));https-h2=ok(ok(tls-http/2));http-proxy=ok(ok(hits=1));https-proxy=ok(ok(connect=1));quic-loopback=ok(ok(loopback));quic-kestrel=ok(ok(alpn=h3));https-h3=ok(ok(http/3));diagnostics=ok(ok(quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true)) framework=.NET 12.0.0-dev
```

第二次运行（无重装）应满足：

- `passed=23 failed=0`
- `dp-persist=ok(ok(reused))`
- 其余 22 项保持 `ok`（`dp-persist` 不再要求 `new`）。

各项含义与通过标准：

| 检查名 | 期望结果 | 说明 |
| --- | --- | --- |
| health/root/mvc-api/sha1 | `ok` | Kestrel HTTP 基本路径 |
| razor-view/razor-page | `ok` | MVC/Razor 视图与页面 |
| static-web-assets | `ok(ok(len=250527))` | `MapStaticAssets` 离线 `_framework/blazor.web.js` |
| blazor-render/blazor-negotiate | `ok` | Blazor HtmlRenderer/negotiate |
| signalr-negotiate/websocket-ws | `ok` | SignalR negotiate + JSON hub WebSocket + 原始 WebSocket echo |
| cookie-auth/dataprotection | `ok` | Cookie 登录/登出与数据保护 protect/unprotect |
| dp-persist | run1 `ok(new)`，run2 `ok(reused)` | 应用 `files/dp-keys` 与 `files/dp-token.txt` 跨 force-stop 持久化 |
| h2c | `ok(http/2)` | 明文 HTTP/2 |
| https-h1/https-h2 | `ok(tls)` / `ok(tls-http/2)` | 自签证书 loopback TLS 1.3 + HTTP/1.1、HTTP/2 |
| http-proxy | `ok(hits=1)` | 显式 `SocketsHttpHandler` + `WebProxy` 访问本地代理命中 1 次 |
| https-proxy | `ok(connect=1)` | 本地 HTTPS `CONNECT` 代理隧道到 Kestrel HTTPS，命中 1 次 |
| quic-loopback | `ok(loopback)` | 本地直接 QUIC 双向流回显（内置 libmsquic） |
| quic-kestrel | `ok(alpn=h3)` | 直接 QUIC 握手到 Kestrel h3 监听（ALPN=h3） |
| https-h3 | `ok(http/3)` | SocketsHttpHandler HTTP/3 请求成功（依赖已修复的 x64 runtime pack） |
| diagnostics | `ok(quic=true,allowHttp3=true,isLinux=true,isOpenHarmony=true)` | 平台/HTTP3 默认开关诊断 |

- 若任一项为 `fail(...)`：记录完整结果行与 `x64hap-webfull-console.log`（EventSource/Kestrel 详细日志）；**不要手工改测试包或系统设置**。
- 特别关注 `diagnostics` 中 `quic=true`、`allowHttp3=true`、`isLinux=true`、`isOpenHarmony=true`；若 `https-h3=fail(...)` 但 `quic-loopback`/`quic-kestrel` 通过，记录完整异常文本和 console log 作为缺陷证据。
- status 预期包含 `globalization: invariant=0 icu=1 data=app`、`run_app exited: 0`。

### 6.6 T6 MAUI 图形/窗口/无障碍/像素（`x64hap-maui.hap`）

步骤：

1. 卸载其他 HAP 后安装 `x64hap-maui.hap`，启动 `aa start -a EntryAbility -b mauidemo.dotnet.springmin.com`。
2. 等待窗口出现并稳定（脚本等待结果包含 `pixels:ok`，最长 120 秒；正常应在 20–40 秒内出现 `settled`、`a11y`、`pixels`）。
3. 读取 `x64hap-maui-result.txt` 与 `dotnet-status.txt`。

预期关键事件（顺序可能因设备略有不同，事件列表最多保留 120 项）：

- `state=drawn`，`draws=2`（至少 `draws>=1` 且 `state=drawn`；QEMU 参考为 2）
- `events=...surface:state=Created,frame:first,run:starting-host,window-built,window-created,app-started,window-activated,drawn:rect=420x140,settled,a11y:nodes=9;roles=button=1+group=5+text=2+textInput=1;button=...;entry=...;display=<W>x<H>@<density>;announce=True,pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)...`
- 无障碍检查：
  - `nodes=9`
  - `roles=button=1+group=5+text=2+textInput=1`
  - `button=...`（按钮中心坐标，随屏幕/窗口尺寸变化）
  - `entry=...`（输入框中心坐标）
  - `display=<width>x<height>@<density>`（记录实际分辨率/密度，如 `1920x1080@1.00`）
  - `announce=True`
- 像素检查：`pixels:ok(fill=FF6B35FF,bg=FFFFFFFF)`（native `OH_Drawing_BitmapGetPixels` 32×16 RGBA8888 白底 + `#FF6B35` 矩形）
- status 关键行：
  - `[maui] application handler attached`
  - `[maui] window created (Window), content=ContentPage`
  - `[openharmony-host] canvas <W>x<H> ready`
  - `[openharmony-host] canvas presented (<W>x<H>)`
  - `[maui] accessibility provider status=1`
  - `[maui] accessibility per-window action listener registered`（若该行存在请记录）
  - `[x64-maui] drawn rect=420x140`
  - `[x64-maui] settled`
  - `[x64-maui] pixels ok(fill=FF6B35FF,bg=FFFFFFFF)`
  - 无异常退出；记录窗口实际像素尺寸/位置（可用 `hidumper` 或桌面观察）。

通过标准：`state=drawn`、`draws>=1`、`nodes=9`、角色统计匹配、`announce=True`、`pixels:ok(...)`、窗口可见且 canvas presented。

### 6.7 T7 MAUI 系统输入交互（手工或 `uitest`）

在 `x64hap-maui` 应用窗口中完成以下操作（建议先记录窗口位置/坐标；脚本不会自动点击 VMware 虚拟机窗口，因为分辨率/窗口位置随环境变化）。每次操作后 `x64hap-maui-result.txt` 会即时更新，可用 `run-x64-probes.sh maui-collect` 保存快照：

1. **根点击（Tap）**：点击窗口空白区域（非 Button/Entry）；结果 `events` 中应出现 `tapped`（以及 `touch-down`/`touch-up` 事件，若系统传触摸事件）。
   - 自动化可选命令（先用 `uitest dumpLayout`/`hidumper` 确认坐标，将 `x y` 换成实际屏幕坐标）：
     ```sh
     uitest uiInput click <x> <y>
     ```
2. **左滑（Swipe）**：在空白区域从右向左滑动（或 `uitest uiInput swipe <x1> <y1> <x2> <y2>`，水平位移 > 20）；结果应出现 `swiped:Left`。
3. **按钮点击**：点击蓝底白字的 `Probe Button`；结果应出现 `button-clicked` 和 `tapped`。
4. **输入框输入**：点击浅灰色 `Probe Entry`，输入 `x64probe`（系统输入法或物理键盘）；结果应出现 `entry-text:x64probe`（输入法逐字符输入时可能依次出现 `e`、`x`...，最终快照应包含完整 `x64probe`）。若用 `uitest`：
   ```sh
   uitest uiInput click <entry_x> <entry_y>
   uitest uiInput inputText <entry_x> <entry_y> x64probe
   ```
5. 记录应用是否保持响应、窗口是否仍可见；建议把手工操作前后 result 文件各保存一份。

通过标准：Tap、Swipe Left、Button click、Entry 输入事件均在结果中体现；无崩溃/卡死。

### 6.8 T8 子窗口行为（启动后约 300 秒）

`x64hap-maui` 在启动约 300 秒后调用 `Application.OpenWindow` 请求次级窗口。测试时请保持应用运行至少 **6 分钟**（建议从启动记时 360–400 秒），然后执行 `run-x64-probes.sh maui-collect` 并检查最新结果：

- 本测试包 shell 使用 Sdk 1.0.11 的 `createShellSubWindow` guard（`modules.ui.abc` sha256 `32e40841...80979`）。在已知 KaihongOS 6.1 x86 镜像上 `createSubWindowWithOptions` 返回 `undefined`，预期行为为：
  - `events` / status 中出现 `subwindow:...` 请求记录；
  - shell 通过 `window.findWindow(...)` 检测失败（`failed: ...` / `The window is not created or destroyed.` / 1300002）；
  - 应用结果中出现 `subwindow:Failed:surface=:id=0:bounds=0x0:code=801`（或等价 `code=801` 失败行）；
  - **不得**出现未捕获 `TypeError: Cannot read property getWindowProperties of undefined` 或应用崩溃；主窗口保持可交互。
- 如果 VMware 上的 KaihongOS 6.1.2.00 实际支持创建子窗口：记录 `subwindow-window-created`/`subwindow-window-activated`/`subwindow-window-destroying`（或 `subwindow-open:returned`）等事件和次级窗口视觉结果；这属于正向兼容性证据，不等于失败。
- 通过标准：应用不崩溃、主窗口可用；记录实际子窗口行为与完整 `subwindow` 事件行。

等待期间请勿卸载/强杀应用；300 秒计时从应用启动开始，与是否手工交互无关。

### 6.9 T9 系统截图/布局能力（原样基线，不做系统修改）

在**未增加测试服务权限、未修改系统镜像**的 KaihongOS 上，保持 `x64hap-maui` 或任意应用在前台，执行并记录命令返回码和输出：

```sh
snapshot_display -f /data/local/tmp/x64-snapshot.jpeg
uitest dumpLayout -p /data/local/tmp/x64-layout.json -b mauidemo.dotnet.springmin.com
uitest screenCap -p /data/local/tmp/x64-screen.png
# 查看生成文件
ls -l /data/local/tmp/x64-snapshot* /data/local/tmp/x64-layout* /data/local/tmp/x64-screen* 2>/dev/null
```

预期/记录要点：

- 在已知 QEMU 测试镜像上，未加测试服务权限时 `uitest dumpLayout` 会报 broadcast reply timeout / accessibility UI-test ability 权限错误；`uitest screenCap` 报 `Failed to get display pixelMap`；`snapshot_display` 的 `.jpeg` 写失败并在 DMS 日志出现 `Failed to get pixelmap from RS, return nullptr!`（`.png` 会被拒绝要求 `.jpeg`）。在官方 VMware 镜像上可能相同或不同：**记录实际输出、返回码、是否生成文件及文件大小/类型**。
- 这些结果属于镜像/权限基线观察，不是运行时失败；**不要**为通过该项而给 test service 加权限或修改系统镜像。若成功生成截图，请保存 PNG/JPEG 并计算 SHA256；若失败，保存日志（`hilog`/命令输出）。
- 可额外用 VMware 窗口截图作为视觉辅助证据（在记录中注明是宿主截图，不是 guest `uitest`/`snapshot_display` 结果）。

### 6.10 T10 安装/持久化/长稳与日志

完成以下检查并记录：

1. **force-stop 重启持久化**：`x64hap-webfull` 第一次启动 `dp-persist=ok(new)`，`aa force-stop` 后不卸载再次启动应为 `ok(reused)`（见 T5）。若第二次为 `new` 或失败，记录两次结果和 status。
2. **应用生命周期**：对 MAUI 应用执行最小化/恢复或切到后台再回前台；检查 status/result 中出现 `Background`/`Foreground` 生命周期事件，窗口重绘/输入仍可用（记录实际事件）。
3. **长稳**：保持 MAUI 应用运行至少 10 分钟（含 T8 的 300 秒等待）；期间可重复点击/输入；不应出现应用被杀、白屏、卡死、ANR。
4. **系统日志**：收集应用相关 `hilog`（至少保存包含 `OHOS_DOTNET`、`OHOS_HOST`、`OHOS_MAUI`、`maui`、`THREAD_BLOCK`、`AppFreeze`、`LIFECYCLE_TIMEOUT`、`crash` 关键字的行和测试结束时日志片段：
   ```sh
   hilog -x > /data/local/tmp/x64-kit-hilog.txt 2>&1 || true
   # 若该镜像 hilog 不支持 -x，可用 timeout 10 hilog > /data/local/tmp/x64-kit-hilog.txt 2>&1 || true
   # 也可收集 /data/log/hilog 下对应时段日志；请记录实际收集方式
   ```
   检查无应用自身导致的 `THREAD_BLOCK_3S/6S`、`LIFECYCLE_TIMEOUT`、`AppFreeze` 或进程崩溃（系统其他服务的非本应用日志单独备注）。
5. **启动性能参考（记录即可）**：首次安装后冷启动到窗口可见/结果出现的大致时间，force-stop 后热启动时间；VMware CPU/内存/3D 配置；这些用于对比后续优化，不作为本轮硬门槛。
6. 通过标准：二次 `dp-persist=reused`、前台/后台正常、10 分钟无崩溃/ANR、日志中无本应用致命异常；记录所有偏差。

### 6.11 T11 结果采集与回传

1. 执行 MAUI 交互和子窗口等待后再运行一次：
   ```sh
   cd /data/local/tmp/x64-kit
   sh run-x64-probes.sh maui-collect
   sh collect-x64-results.sh
   ```
2. 将生成的 `/data/local/tmp/x64-kit-results-<时间>.tar.gz` 拷回（HDC `hdc file recv` / VMware 拖拽/共享文件夹），与第 8 节填写好的记录表一起交付。
3. 结果应至少包含：
   - `env.txt`
   - `baseline-jit-result.txt`、`baseline-jit-status.txt`
   - `baseline-aot-result.txt`、`baseline-aot-status.txt`
   - `tlsdiag-result.txt`、`tlsdiag-status.txt`
   - `webfull-run1-result.txt`、`webfull-run1-status.txt`、`webfull-run1-console.log`
   - `webfull-run2-result.txt`、`webfull-run2-status.txt`、`webfull-run2-console.log`
   - `maui-result-t0.txt`、`maui-result-<时间>.txt`、`maui-status.txt`
   - `capture/`（snapshot/dumpLayout/screenCap 日志及成功生成的文件）
   - 若发生失败：对应失败项的完整日志/`hilog` 片段/截图。

---

## 7. 通过标准与已知边界

### 7.1 核心通过标准（全部满足方为通过）

- T0/T1：官方 VMware 安装环境符合要求，镜像哈希/版本参数记录完整，测试包校验全 OK，HAP 可安装启动。
- T2/T3：JIT 与 NativeAOT 均 `ok`、`cultures=860`、正确的 `BaseDirectory`/模式标记、`dynamicCode=False`（AOT）。
- T4：stock 官方镜像上 custom 信任链/TLS 1.3 通过；self/expired/wrong_host 拒绝；system 夹具因私有测试根不在 stock 系统证书库中，预期 `chain system ok=False status=[PartialChain]`、`tls system ok=False AuthenticationException` 并记录为预期负向（不因该项本身判运行时失败）。若使用明确声明注入 `system-root.pem` 的测试镜像，则 system 链/TLS 正向必须通过且记录注入事实。CRL good/revoked 结果正确；TZDIR `zones=419`、Europe/Berlin 时差正确；记录 `CREATEDUMP`/`PROCBLOCK` 实际结果。
- T5：两次运行 `passed=23 failed=0`；run1 `dp-persist=ok(new)`、run2 `ok(reused)`；`https-h3=ok(http/3)`、`quic-loopback=ok(loopback)`、`quic-kestrel=ok(alpn=h3)`、diagnostics 四项符合预期。
- T6/T7：MAUI 窗口绘制/present、无障碍节点/announce、像素回读、Tap/Swipe/Button/Entry 输入事件全部符合。
- T8：应用不崩溃且主窗口正常；按实际记录 `code=801`（无子窗口）或成功子窗口行为。
- T10：二次启动持久化正确，无本应用致命崩溃/ANR/`THREAD_BLOCK`。

### 7.2 记录项/预期平台限制（不因这些项本身判运行时失败，但必须如实记录）

- `createdump`：在 app sandbox procfs（已知 QEMU 镜像 `hidepid=invisible,gid=3009`、`dumpable=0`）下通常失败并输出 `open(/proc/<pid>/mem) Failed`；不要通过设置 `PR_SET_DUMPABLE` 或修改系统策略来强行获取 dump。如 VMware 镜像行为不同，记录完整 `CREATEDUMP`/`PROCBLOCK` 行与是否产出 dump。
- T4 system 证书夹具：stock 官方镜像上 `system-root.pem` 不在系统证书目录中，`PartialChain`/`AuthenticationException` 为预期负向；不要为了通过该项修改系统证书库或向 stock 镜像注入根证书。需要正向 system 验证时使用独立声明并记录的测试镜像。
- `snapshot_display`/`uitest dumpLayout`/`uitest screenCap`：未加测试权限时可能失败（DMS/RS `nullptr`、权限/超时）；只记录基线结果，不修改镜像权限。
- x64 多窗口/子窗口：KaihongOS 6.1 x86 已知 `createSubWindowWithOptions` 返回 `undefined`，由 1.0.11 shell guard 诚实返回 `code=801`；如果 VMware 镜像已修复则记录成功行为。
- `hilog` 中可能出现非致命的 shell chrome 警告（如 `getBundleInfoForSelfSync of undefined`、`window decor ... Capability not supported`、`setWindowTitle` capability），记录但不阻断通过；真正的崩溃/ANR/THREAD_BLOCK 需单独报告。

### 7.3 不在本轮通过标准内

- 公共网络 TLS/CRL/DNS/代理/QUIC/HTTP3（需另行确认）；
- 物理机原生（非 VMware）显卡/性能/长时间压力测试；
- x64 发布打包/商店/签名/支持承诺。

---

## 8. 测试记录表（请填写并随结果回传）

### 8.1 环境信息

| 项目 | 实测值 |
| --- | --- |
| 测试人员 / 日期 | |
| 物理机型号/CPU/内存/是否支持虚拟化 | |
| VMware 版本 / 虚拟机配置（UEFI、3D、图形内存、磁盘、NAT） | |
| KaihongOS 镜像文件名 / SHA256 校验 | |
| `const.product.software.version` / `const.ohos.apiversion` | |
| `const.product.model` / `const.product.devicetype` | |
| 测试包 `x64-kaihongos-test-kit.tar.gz` SHA256 | |
| `verify-x64-kit.sh` 结果 | |
| HDC/终端使用方式（hdc TCP / 串口 / 本地终端） | |
| 安装方式与 `bm install`/`hdc install` 返回码 | |

### 8.2 功能结果

| 编号 | 测试项 | 预期摘要 | 实测结果（PASS/FAIL/记录） | 证据文件 / 备注 |
| --- | --- | --- | --- | --- |
| T0 | 环境基线 | 官方 6.1.2.00 / API23 / x86_64 | | |
| T1 | 测试包校验与安装 | 哈希 OK，安装启动成功 | | |
| T2 | JIT Host/ICU | `X64_HAP_RESULT ok`，`cultures=860` | | |
| T3 | NativeAOT | `X64_HAP_AOT_RESULT ok`，`dynamicCode=False` | | |
| T4.1 | X.509 链 | custom pass；self/expired 拒绝；stock 镜像 system 预期 `PartialChain`（仅注入环境预期 pass） | | |
| T4.2 | TLS 1.3 loopback | custom Tls13；self/expired/wrong_host 拒绝；stock 镜像 system 预期 `AuthenticationException`（仅注入环境预期 Tls13） | | |
| T4.3 | CRL 吊销 | `REVOCATION ok=True`，`crl_requests=good=1,revoked=1` | | |
| T4.4 | TZDIR | `zones=419`，Berlin DST | | |
| T4.5 | 诊断/createdump | 记录 `PROCDIAG`/`CREATEDUMP`/`PROCBLOCK` | | |
| T5.1 | webfull run1 | `passed=23 failed=0`，`dp-persist=ok(new)` | | |
| T5.2 | webfull run2 | `passed=23 failed=0`，`dp-persist=ok(reused)` | | |
| T6 | MAUI 图形/a11y/像素 | `state=drawn`、`nodes=9`、`pixels:ok(...)` | | |
| T7 | MAUI 输入 | tap/swipe/button/entry 事件 | | |
| T8 | 子窗口 | 不崩溃；`code=801` 或实际成功 | | |
| T9 | 截图/布局基线 | 记录未加权限时的实际输出 | | |
| T10 | 持久化/长稳/日志 | `reused`、10 分钟稳定、无致命日志 | | |

### 8.3 失败/偏差详情

| 编号 | 失败现象/错误码 | 完整日志/结果片段位置 | 复现步骤 | 其他备注 |
| --- | --- | --- | --- | --- |
| | | | | |

---

## 9. 常见故障排查

| 现象 | 处理/记录 |
| --- | --- |
| `bm install` 报权限不足 | 使用宿主机 `hdc install -r <hap>`，或确认使用开发者/root shell；不要修改系统分区 |
| `9568288 insufficient disk memory` | `/data` 空间不足：扩大虚拟磁盘/清理空间（官方建议至少 64 GB 磁盘；VMware Tools 需要约 10 GB 空闲） |
| `9568344 install parse profile prop check error` | 记录完整错误与 HAP/测试包 SHA256；本测试包使用 release/os_integration 测试 profile，不绑定 UDID；如出现请反馈而非自行改 profile |
| `HAP` 安装成功但 `aa start` 失败 | 检查 bundleName 是否为 `mauidemo.dotnet.springmin.com`；`bm dump` 查看版本；保存 `aa start` 输出与 hilog；确认解锁/前台桌面 |
| `uitest screenCap`/`dumpLayout` 失败 | 在 T9 中如实记录；不要添加测试权限/修改系统镜像 |
| `createdump` 失败或应用无响应 | 不要启用 `PR_SET_DUMPABLE`/强行 attach；记录 `CREATEDUMP`/`PROCBLOCK` 行 |
| `https-h3` 失败 | 保存 `webfull` 完整结果行和 `console.log`；检查 `diagnostics` 中 `quic/allowHttp3/isLinux/isOpenHarmony`；作为缺陷证据反馈 |
| T4 `chain system`/`tls system` 失败（`PartialChain`/`AuthenticationException`） | 未修改 stock 镜像上的预期负向结果：`system-root.pem` 是探针私有夹具根，不在系统证书库中；不要修改系统证书库。按 6.4 节记录环境类型；只有声明注入 `system-root.pem` 的测试镜像才要求 system 正向通过 |
| 虚拟机图形卡顿/窗口异常 | 确认 UEFI、3D 加速已开启、图形内存 >=2 GB，`.vmx` 中 `guestinfo.vmwgfx.vkms_enable = "TRUE"` |
| 无法复制文件/拖拽 | 安装 VMware Tools（组件管理，/data 预留空间），或使用 `hdc file send` |

---

## 10. 附：命令与结果文件路径速查

- 应用 bundleName：`mauidemo.dotnet.springmin.com`
- 结果文件（应用沙箱内）：
  - `.../haps/entry/temp/x64hap-result.txt`（JIT / AOT 控制台探针）
  - `.../haps/entry/temp/x64hap-tlsdiag-result.txt`
  - `.../haps/entry/temp/x64hap-webfull-result.txt`
  - `.../haps/entry/temp/x64hap-webfull-console.log`
  - `.../haps/entry/temp/x64hap-maui-result.txt`
  - `.../haps/entry/files/dotnet-status.txt`
  - 完整根路径示例：`/data/app/el2/100/base/mauidemo.dotnet.springmin.com/haps/entry/{temp,files}/...`
- Shell 常用命令：
  - 安装：`bm install -p <hap>`（或 `hdc install -r <hap>`）
  - 卸载：`bm uninstall -n mauidemo.dotnet.springmin.com`
  - 启动：`aa start -a EntryAbility -b mauidemo.dotnet.springmin.com`
  - 强制停止：`aa force-stop mauidemo.dotnet.springmin.com`
  - 查看安装：`bm dump -n mauidemo.dotnet.springmin.com`
  - 屏幕尝试：`snapshot_display -f /data/local/tmp/capture.jpeg`、`uitest screenCap -p /data/local/tmp/capture.png`、`uitest dumpLayout -p /data/local/tmp/layout.json -b mauidemo.dotnet.springmin.com`
- 测试包脚本：
  - `sh verify-x64-kit.sh`
  - `sh run-x64-probes.sh {all|env|baseline|tls|webfull|maui|maui-collect|capture}`
  - `sh collect-x64-results.sh`
