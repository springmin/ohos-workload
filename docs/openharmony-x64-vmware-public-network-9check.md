# OpenHarmony x64 / KaihongOS 6.1（VMware stock 镜像）公网 9 项验证手册

**日期：** 2026-12-29
**文档状态：** x64 bounded feasibility 的独立公网能力验证手册；**不是**离线/loopback stock 镜像门禁的一部分，也不是 x64 发布/GA 声明。
**当前验证结果（2026-12-29）：** 已在 stock VMware/KaihongOS 6.1.2.00 x86_64（API 23）上完成 9/9 PASS（`PUBLICNET_RESULT ok passed=9 failed=0`）。注意 `tls-expired-badssl` 为传输层拒绝（`rejected:transport`）而非证书过期 `AuthenticationException`，详见第 8 节。
**适用对象：** 在 x86_64 物理机上的 VMware 虚拟机中安装 **官方 KaihongOS 6.1.2.00 x86 镜像**、并能访问公网互联网的验证人员。
**独立性：** 本手册只执行 `test/public-net-probe` 的只读公网 9 项检查；不得替代或混入离线 T0–T11 验收（`docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md`）。arm64 API 20/23/26 仍是主发布门槛。

---

## 1. 测试目标与边界

### 1.1 目标

在 **stock（未修改的）VMware + KaihongOS 6.1 官方镜像** 上，使用已签名的 x64 `public-net-probe` HAP 执行 9 项只读公网检查，并将完整结果和日志回传：

- 正向 5 项：DNS、两个允许主机的 system-trust TLS、`api.github.com` HTTP/2、`cloudflare-quic.com` HTTP/3；
- 负向 4 项：显式允许的 `badssl.com` 过期/自签/主机名不匹配/不受信任根证书端点，必须被拒绝；
- 诊断项：`api.github.com` 在线吊销链构建状态（仅记录，不计入 9 项通过数，也不是受控 CRL/OCSP fixture）。

### 1.2 允许的检查端点（不得临时增加）

| 端点 | 用途 |
| --- | --- |
| `api.github.com` | DNS；system-trust TLS 1.2/1.3；HTTP/2 `GET /`（带 `User-Agent: public-net-probe/1.0`）；诊断在线吊销 |
| `cloudflare-quic.com` | DNS；system-trust TLS 1.2/1.3；HTTP/3 `GET /`（`System.Net.Quic` + 内置 `libmsquic.so`） |
| `expired.badssl.com` | 负向：过期证书，预期拒绝 |
| `self-signed.badssl.com` | 负向：自签证书，预期拒绝 |
| `wrong.host.badssl.com` | 负向：主机名不匹配，预期拒绝 |
| `untrusted-root.badssl.com` | 负向：不受信任根，预期拒绝 |

约束：

- 只发送 GET，不带任何凭证、不上传数据、不修改远端状态。
- 探针显式设置 `UseProxy = false`，**不依赖代理**；测试环境不能要求系统 HTTP 代理，也不应使用会拦截/替换 TLS 的代理。
- **不得修改系统证书库、不得注入测试根证书、不得修改系统分区、不得给测试服务追加权限，也不得修改或重打 HAP 签名。**
- 任何新端点必须先在 `runtime-ohos/docs/plans/2026-12-28-ohos-public-network-capability.md` 和 `test/public-net-probe/README.md` 中列入允许清单并获明确批准；本手册范围内不要临时加网址。

---

## 2. 测试包、HAP 与校验

### 2.1 下载已签名的 x64 公网探针 HAP

本测试不需要重新构建或重签 HAP，直接下载现成资产：

- 预发布资产（test probe，非产品发布）：
  - Tag：`x64-kaihongos-publicnet-probe-20261229`
  - 页面：https://github.com/springmin/ohos-workload/releases/tag/x64-kaihongos-publicnet-probe-20261229
  - 签名 HAP：https://github.com/springmin/ohos-workload/releases/download/x64-kaihongos-publicnet-probe-20261229/x64hap-publicnet.hap
  - 校验文件：https://github.com/springmin/ohos-workload/releases/download/x64-kaihongos-publicnet-probe-20261229/x64hap-publicnet.hap.sha256
- 文件名：`x64hap-publicnet.hap`
- 大小：**106,168,796 字节**
- SHA256：`de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc`
- Bundle：`mauidemo.dotnet.springmin.com`
- 签名：OpenHarmony release test profile（UDID-free，不是产品发布签名）
- 内容追溯：embedded shell `ets/modules.abc` sha256 `32e4084104f982626a07683543b5d88fe8ebfa15df20d19d5a298110b7980979`；x86_64 `libmsquic.so` sha256 `ff9d6417768f63650fcfff2cc5bb9009041661981ee5fdbc650365fa90f3b885`；`System.Net.Http.dll` sha256 `6bfdb4d6139a08c732481c4f7cc9e7db014a3aaba8796b2935c775200e62a6a0`。

> 这是独立的 public-network capability probe 资产，不替换也不修改 `x64-kaihongos-test-kit-20261228` 离线测试包；不需要把它加入离线 kit。

### 2.2 校验 HAP

Windows 宿主机 PowerShell：

```powershell
Get-FileHash -Algorithm SHA256 .\x64hap-publicnet.hap
# 必须与 de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc 完全一致
```

KaihongOS 或 Linux 宿主机：

```sh
sha256sum x64hap-publicnet.hap
# 或按下载的 sidecar 校验：
sha256sum -c x64hap-publicnet.hap.sha256
```

若哈希不一致，停止测试，重新下载，不要使用旧 HAP 或未签名的 `x64hap-publicnet-unsigned.hap`。

### 2.3 前置环境（stock VMware）

按 `docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md` 第 3 节安装官方 **KaihongOS 桌面版（x86）6.1 社区版 V6.1.2.00**（ISO 大小 4,416,864,256 字节；SHA256 `cffc8420e6a0357ccb252349dd99e5f7f9af7479405500f691b37da3734507d2`），确认：

- **stock 镜像未修改**：不调整 ability/freeze/watchdog 参数，不添加 QEMU 测试服务、root 权限、系统根证书或截图权限；
- VMware 使用 UEFI、3D 加速开启，VMware Tools 可选；
- 网络使用 **NAT 或 Bridged**，虚拟机可访问公网，且不需要系统代理；
- 系统日期/时间正确（TLS 证书校验前提；如时间明显错误先修正/记录，不能把证书过期误判为运行时缺陷）；
- 已能通过 `hdc`（TCP 10178，按实际 `persist.hdc.port`）或串口/本地终端执行命令。

建议记录以下 guest 信息（`hdc shell`）：

```sh
date
uname -a
for p in const.product.software.version const.ohos.apiversion const.ohos.fullname \
         const.product.model const.product.devicetype; do
  echo "$p=$(param get $p)"
done
```

预期参考：`const.ohos.apiversion=23`，`const.product.software.version`/`const.ohos.version` 为 KaihongOS 6.1.2.00，`const.product.model=x86_64_system`。以实际下载的官方镜像为准并如实记录。

若 guest 无法解析/访问公网，先记录 guest 的 `date`、网络配置、VMware 网络模式和具体错误，修正 VMware 网络（NAT/Bridged/防火墙/UDP 443）后再测；不要在探针外使用未知脚本改变系统信任库。

---

## 3. 安装、运行与采集

### 3.1 安装（推荐 HDC）

宿主机上（确保 `hdc` 已连接 guest；连接方式见离线手册 §3.3）：

```sh
hdc list targets
# 若已有同 bundle 的旧 HAP（例如离线 kit HAP），先卸载/停止：
hdc shell "aa force-stop mauidemo.dotnet.springmin.com" || true
hdc uninstall mauidemo.dotnet.springmin.com || true

hdc install -r x64hap-publicnet.hap
hdc shell "bm dump -n mauidemo.dotnet.springmin.com" | head -20
```

安装应成功；本 HAP 使用 UDID-free 的 release test profile，不需要设备绑定。若出现 `9568344 install parse profile prop check error`、`9568288 insufficient disk memory` 等错误：

- 记录完整安装输出、HAP SHA256、guest 镜像版本；
- 检查是否残留旧 bundle/磁盘空间；必要时先 `aa force-stop` + `bm uninstall` 后重试；
- 不要修改 seccomp/系统策略或重签 HAP 来“强行通过”。

### 3.2 启动并等待结果

```sh
hdc shell hilog -r
hdc shell aa start -a EntryAbility -b mauidemo.dotnet.springmin.com
```

在宿主机采集 hilog（探针结束前最多等待约 5 分钟；正常公网环境通常 30–90 秒内输出 `PUBLICNET_RESULT`）：

```sh
log=publicnet-hilog.txt
: > "$log"
i=0
while [ "$i" -lt 300 ]; do
  hdc shell hilog -x > "$log" 2>/dev/null || true
  if grep -aq 'PUBLICNET_RESULT' "$log"; then break; fi
  i=$((i + 1))
  sleep 1
done
grep -aE 'PUBLICNET' "$log" | tail -30
```

说明：

- 若当前 stock 镜像的 `hilog -x` 用法/权限不可用，可改用 `hdc shell hilog > "$log"` 持续采集（另开命令启动应用），或通过串口/guest 终端采集，记录实际使用方式；
- 探针在输出最终结果后等待约 2 秒退出，结果同时写入 stdout 和 hilog tag `publicnet`；
- 采集后可清理应用：
  ```sh
  hdc shell "aa force-stop mauidemo.dotnet.springmin.com" || true
  hdc uninstall mauidemo.dotnet.springmin.com || true
  ```

### 3.3 结果提取

```sh
grep -aE 'PUBLICNET' "$log" > publicnet-result.txt
cat publicnet-result.txt
```

必须找到最终行：

```text
PUBLICNET_RESULT ok passed=9 failed=0 ...
```

并记录 9 条 `PUBLICNET check ...` 的完整文本、所有 `PUBLICNET info ...`（包括重试和诊断吊销）以及完整 `publicnet-hilog.txt`。

---

## 4. 9 项检查、期望输出与判定标准

探针的超时/重试策略（源码固定）：直接 TLS 45 s、HTTP/2 30 s、HTTP/3 45 s、诊断吊销 20 s；瞬态 `IOException`/`SocketException`/timeout 最多重试 3 次并打印 `PUBLICNET info tls-retry host=... attempt=...`，负向端点也重试并打印 `PUBLICNET info tls-reject-retry ...`。出现重试行是允许的，最终结果决定通过/失败。

| # | check 名 | 通过条件（完整 `PUBLICNET check <name> ...` 行） |
| --- | --- | --- |
| 1 | `dns` | `ok(... api.github.com=...)` 且 `cloudflare-quic.com=...` 均解析到至少 1 个地址（不同网络地址数可为 1/2/4 等，不要求固定数字） |
| 2 | `tls-api-github` | 以 `ok(` 开头，协议为 `Tls13` 或 `Tls12`（期望 `Tls13`，记录 `cipher=...`） |
| 3 | `tls-cloudflare-quic` | 以 `ok(` 开头，协议为 `Tls13` 或 `Tls12`（期望 `Tls13`，记录 `cipher=...`） |
| 4 | `http2-api-github` | `ok(http/2 status=200)`（必须 HTTP/2 且 2xx） |
| 5 | `http3-cloudflare-quic` | `ok(http/3 status=200)`（必须 HTTP/3 且 2xx；依赖内置 x86_64 `libmsquic.so`） |
| 6 | `tls-expired-badssl` | `ok(rejected:...)`，不得 `fail(accepted:...)` |
| 7 | `tls-self-signed-badssl` | `ok(rejected:...)`，不得 `fail(accepted:...)` |
| 8 | `tls-wrong-host-badssl` | `ok(rejected:...)`，不得 `fail(accepted:...)` |
| 9 | `tls-untrusted-root-badssl` | `ok(rejected:...)`，不得 `fail(accepted:...)` |

负向检查的判据：

- 正常应为 `ok(rejected:Authentication failed, see inner exception.)`（即 `AuthenticationException`）；
- 探针契约允许把持续传输层拒绝记录为 `ok(rejected:transport:...)`；如出现该形式，**原样记录**并说明是 transport rejection，不是 TLS 证书校验通过；
- `fail(accepted:...)` 或 `fail(unexpected:...)` 均判该项失败。

额外诊断行（**不计入 9 项**）：

- `PUBLICNET info revocation-api-github ok=True|False status=[...]` 或 `error=...`：仅记录在线吊销链诊断结果；
- 它不能替代离线 `test/trust-probe` 的受控 CRL/OCSP fixture 结论，也不能据此宣称公网吊销验证通过。

最终判定：只有 9 条 check 全部为 `ok`，且最终行为 `PUBLICNET_RESULT ok passed=9 failed=0`，本轮才记为通过。参考格式（来自本地 QEMU TCG boot40 的非 stock 结果，仅用于识别输出形状，不是本次 stock VMware 的验收证据）：

```text
PUBLICNET check dns ok(api.github.com=1,cloudflare-quic.com=2)
PUBLICNET check tls-api-github ok(Tls13 cipher=TLS_AES_128_GCM_SHA256)
PUBLICNET check tls-cloudflare-quic ok(Tls13 cipher=TLS_AES_256_GCM_SHA384)
PUBLICNET check http2-api-github ok(http/2 status=200)
PUBLICNET check http3-cloudflare-quic ok(http/3 status=200)
PUBLICNET check tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)
PUBLICNET check tls-self-signed-badssl ok(rejected:Authentication failed, see inner exception.)
PUBLICNET check tls-wrong-host-badssl ok(rejected:Authentication failed, see inner exception.)
PUBLICNET check tls-untrusted-root-badssl ok(rejected:Authentication failed, see inner exception.)
PUBLICNET info revocation-api-github ok=True status=[]
PUBLICNET_RESULT ok passed=9 failed=0 ...
```

（实际输出带时间戳/PID/日志前缀；以 `grep -aE 'PUBLICNET'` 抓到的文本为准。）

---

## 5. 常见失败与排查

| 现象 | 处理/记录 |
| --- | --- |
| `http3-cloudflare-quic=fail(...)` 或 `quic-unsupported` | 确认 VMware NAT/Bridged 允许 guest 出公网 UDP 443；确认无企业防火墙/代理阻断 QUIC；记录 guest 的 `quic`/DNS 状态、VMware 网络模式、完整错误。若网络环境不支持 QUIC，本轮该项为失败/环境限制，不修改运行时或系统来规避。 |
| TLS 检查超时/EOF/`AuthenticationException` | 先查 guest 系统时间、DNS、VMware 网络与代理；探针已自动重试 3 次；记录 `tls-retry` 行和最终错误。不得修改系统证书库或用 `DOTNET_*` 绕过。 |
| `dns` 失败 | 检查 guest DNS/VMware NAT/Bridged，记录 `date`、网络参数与错误；不要加未知 hosts 条目。 |
| badssl 端点 `fail(accepted:...)` | 这是负向验证失败：记录完整错误、guest 时间、网络环境与证书链；不要继续把该项标为通过。 |
| badssl `ok(rejected:transport:...)` | 探针按契约记为拒绝；保留完整行并按“transport rejection（非证书校验）”记录。 |
| HAP 安装失败（profile/空间/版本） | 记录完整 `hdc/bm install` 输出与 HAP SHA256；确认 stock 镜像版本/API23、无旧 bundle 冲突、`/data` 空间充足（见离线手册 §9）；不要重签或改系统分区。 |
| `hilog -x` 无输出/权限不足 | 改用持续 `hdc shell hilog > log.txt`、串口/guest 终端采集；记录实际方法并确保包含 `PUBLICNET_RESULT` 行。 |
| 虚拟机无法启动应用/桌面锁屏 | 解锁桌面、确认开发者/HDC 可用；记录问题，不修改系统冻结看门狗或 ability 超时。 |
| 运行时间较长 | 首次冷连接 + 重试在慢 NAT 下可能达数分钟；以最终 `PUBLICNET_RESULT` 为准，最多等待 5 分钟。 |

---

## 6. 回传证据与记录表

### 6.1 必附文件

1. `publicnet-hilog.txt`（完整 hilog 采集或包含所有 `PUBLICNET` 行的 guest 日志）；
2. `publicnet-result.txt`（`grep -aE 'PUBLICNET'` 结果）；
3. HAP 原始文件或至少 SHA256 校验输出；`x64hap-publicnet.hap.sha256` 校验结果；
4. 以下环境信息文本（可直接保存为 `env.txt`）：

```sh
uname -a
date
for p in const.product.software.version const.ohos.version const.ohos.apiversion \
         const.ohos.fullname const.product.model const.product.devicetype; do
  echo "$p=$(param get $p)"
done
```

5. 如失败：失败项完整错误文本、相关日志片段、VMware 网络模式与 DNS/时间信息（以及失败截图，如有）。

### 6.2 环境记录表

| 项目 | 实测值 |
| --- | --- |
| 测试人员 / 日期（含时区） | |
| 物理机型号/CPU/内存/虚拟化 | |
| VMware 版本 / VM 配置（UEFI/3D/内存/CPU/磁盘） | |
| 网络模式（NAT/Bridged）及 guest IP | |
| KaihongOS 镜像文件名 / SHA256 | |
| `const.product.software.version` / `const.ohos.apiversion` | |
| `const.product.model` / `const.product.devicetype` | |
| `date`（guest 时间） | |
| HAP 文件名 / 字节数 / SHA256 | |
| `sha256sum -c` 或 PowerShell 校验结果 | |
| HDC/终端采集方式（hdc TCP/串口/guest 终端） | |
| 代理/VPN/防火墙情况（应为无系统代理） | |
| 是否修改过系统镜像/证书库/权限（应为否） | |

### 6.3 9 项结果记录表

| # | check | 期望摘要 | 实际完整行 | PASS/FAIL | 备注（重试/网络） |
| --- | --- | --- | --- | --- | --- |
| 1 | `dns` | 两主机均解析 >=1 | | | |
| 2 | `tls-api-github` | `Tls13`/`Tls12` ok | | | |
| 3 | `tls-cloudflare-quic` | `Tls13`/`Tls12` ok | | | |
| 4 | `http2-api-github` | `ok(http/2 status=200)` | | | |
| 5 | `http3-cloudflare-quic` | `ok(http/3 status=200)` | | | |
| 6 | `tls-expired-badssl` | `ok(rejected:...)` | | | |
| 7 | `tls-self-signed-badssl` | `ok(rejected:...)` | | | |
| 8 | `tls-wrong-host-badssl` | `ok(rejected:...)` | | | |
| 9 | `tls-untrusted-root-badssl` | `ok(rejected:...)` | | | |
| 诊断 | `revocation-api-github` | 记录，不计分 | | 记录 | |
| 最终 | `PUBLICNET_RESULT` | `ok passed=9 failed=0` | | | |

### 6.4 结论判定

- **PASS**：9 项全部为 `ok`，最终 `PUBLICNET_RESULT ok passed=9 failed=0`，且环境/记录完整、未修改 stock 镜像。
- **FAIL / 环境受限**：任一检查失败或最终 `failed>0`；记录失败项和原始证据，不要将 QEMU/其他镜像结果当作本次 stock VMware 结果。
- 本结果仅作为独立公网能力/bounded feasibility 证据；不改变离线 T0–T11 结果，也不构成 x64 产品发布、GA 或 arm64 发布门禁替代。

---

## 7. 附：与本地 QEMU TCG / 既有证据的关系

- 本地 QEMU TCG boot40（`dist/public-net-evidence-20261228/boot40-9check/`）使用同一签名 HAP SHA256 `de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc` 曾返回 `PUBLICNET_RESULT ok passed=9 failed=0`，但该运行环境是 disposable stage-2 test image（含测试镜像补丁），**不是 stock VMware 结果**。
- 2026-12-29 已在 stock VMware/KaihongOS 6.1.2.00 x86_64 上运行同一 HAP 并回传 9/9 结果，详见第 8 节。
- 相关文档：
  - `ohos-workload/docs/openharmony-x64-kaihongos-vmware-physical-test-plan.md`（离线 T0–T11 手册）
  - `ohos-workload/test/public-net-probe/README.md`（探针实现与允许端点）
  - `runtime-ohos/docs/plans/2026-12-28-ohos-public-network-capability.md`（独立公网能力轨道）

---

## 8. 2026-12-29 stock VMware 验证结果（已回传）

**总体判定：** 按本手册 §4 的探针契约，**PASS（9/9）**。

- 回传 tarball：`publicnet-probe-results-20261229.tar.gz`，64,046 字节，SHA256 `aef5480a0cd5fd6c5c6674ccc12c7ed7e0a0b5187445e21ef2e07842b849d97c`
- 环境：stock KaihongOS `6.1.2.00` x86_64，API 23，`OpenHarmony-6.1.0.35`，`x86_64_system`，VMware Workstation 17.6.4（UEFI/3D/NAT），guest `eth0 192.168.72.128`，内核 `6.6.101 x86_64`，时间 `2026-12-29 16:30 CST`
- HAP：106,168,796 字节，SHA256 `de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc`；guest 内 `sha256sum -c` 为 `x64hap-publicnet.hap: OK`
- 最终结果（唯一一条）：
  `PUBLICNET_RESULT ok passed=9 failed=0 ... framework=.NET 12.0.0-dev`
- 9 项结果：DNS ok；`tls-api-github` `Tls13 AES128`；`tls-cloudflare-quic` `Tls13 AES256`；HTTP/2 200；HTTP/3 200；`self-signed`、`wrong-host`、`untrusted-root` 均以 `AuthenticationException` 拒绝。
- **注意与补跑结果：** 首轮 `tls-expired-badssl` 在两次 `Connection refused` 后以 `ok(rejected:transport:...Connection reset by peer)` 结束（按探针契约计 PASS，但不是证书过期 `AuthenticationException`）。按补跑手册 `docs/openharmony-x64-vmware-public-network-expired-badssl-rerun.md` 于 2026-12-29 用同一 HAP 补跑，`attempt1` 已取得严格 `tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)`，最终仍为 `PUBLICNET_RESULT ok passed=9 failed=0`（tarball sha256 `e7d44fe75cdd3afe6b1eb6e0e1f160ce9ae56e623e24ea1b682b17fd282f2fa5`）。补跑中 `self-signed`/`untrusted-root` 因重试后连接重置记为 `ok(rejected:transport:...)`；两轮合计四个 badssl 端点均至少各取得一次严格 `AuthenticationException`（expired 补跑；self-signed/untrusted-root 首轮；wrong-host 两轮），但尚无一单轮四项全部 strict；两轮均符合探针契约 PASS。补跑证据归档 `dist/expired-badssl-rerun-evidence-20261229/`。
- 诊断项：`revocation-api-github ok=True status=[]`（仅诊断，不是受控 CRL/OCSP fixture）。
- 重试：`expired` 2 次、`self-signed` 1 次、`untrusted-root` 2 次；从首条 check 到最终结果约 **83.46 秒**（16:30:35.342 → 16:31:58.799）。回传报告备注中的“36 秒内”不准确。
- 回传报告声明未修改 stock 镜像/系统证书库/权限；tarball 本身没有独立的分区/证书库审计清单，这一点依赖报告声明。
- 本地证据归档：`ohos-workload/dist/public-net-evidence-20261229-stock-vmware/`（含原始 tarball、`env.txt`、`publicnet-result.txt`、`publicnet-hilog.txt`、报告与 `SHA256SUMS`）。
