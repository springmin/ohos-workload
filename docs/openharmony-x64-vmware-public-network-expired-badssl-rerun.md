# x64 stock VMware 公网探针补跑手册（tls-expired-badssl 严格证书拒绝）

**日期：** 2026-12-29
**目的：** 补强 2026-12-29 stock VMware x64 公网 9 项结果中的 `tls-expired-badssl` 证据：原结果因两次 `Connection refused` 后以 `ok(rejected:transport:...)` 结束（按探针契约计 PASS，但不是证书过期 `AuthenticationException`）。本补跑要求取得严格的 `ok(rejected:Authentication failed, see inner exception.)`。
**性质：** 独立公网 capability 的补充验证，不是离线 T0–T11 门禁的一部分，也不是 x64 发布/GA 声明；arm64 API 20/23/26 仍是主发布门槛。

---

## 1. 使用资产（与首轮相同，不新建/不重签 HAP）

- HAP：`x64hap-publicnet.hap`
- 下载：https://github.com/springmin/ohos-workload/releases/download/x64-kaihongos-publicnet-probe-20261229/x64hap-publicnet.hap
- 大小：106,168,796 字节
- SHA256：`de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc`
- Sidecar：https://github.com/springmin/ohos-workload/releases/download/x64-kaihongos-publicnet-probe-20261229/x64hap-publicnet.hap.sha256
- 首轮手册：`docs/openharmony-x64-vmware-public-network-9check.md`（本补跑只强化第 6 项 `tls-expired-badssl`，其余 8 项仍须同时通过）

**环境要求不变：** stock（未修改）官方 KaihongOS 6.1.2.00 x86_64 镜像、API 23、VMware NAT 或 Bridged 公网、系统日期时间正确、无系统 HTTP 代理/VPN、探针 `UseProxy=false`；**不得修改系统证书库、系统分区、权限，不得重签/修改 HAP**。任何新端点均不增加，仍只访问原允许清单中的端点（`api.github.com`、`cloudflare-quic.com`、`expired/self-signed/wrong.host/untrusted-root.badssl.com`）。

如需先确认环境，可记录：

```sh
uname -a
date
param get const.ohos.apiversion
param get const.product.model
```

---

## 2. 操作步骤

以下操作在已连接 stock VMware guest 的宿主机执行（HDC TCP 端口以实际 `persist.hdc.port` 为准，通常为 10178）：

### 2.1 校验并准备 HAP

宿主机（Linux/WSL）或 guest 内：

```sh
sha256sum x64hap-publicnet.hap
# 必须等于 de90ae9b307410c28cc8e813d2c82d95acf5237184ecebc3ac2362dc5f119ffc
# 若使用 sidecar：sha256sum -c x64hap-publicnet.hap.sha256
```

已有首轮 HAP 的 guest 可在 guest 内确认：

```sh
sha256sum /data/local/tmp/x64hap-publicnet.hap
```

### 2.2 确保应用已安装（首次或需要时）

```sh
hdc list targets
# 若尚未安装或安装损坏，执行：
hdc install -r x64hap-publicnet.hap
# 如需从旧版本重新安装（同一 bundle mauidemo.dotnet.springmin.com）：
# hdc uninstall mauidemo.dotnet.springmin.com
# hdc install -r x64hap-publicnet.hap
```

### 2.3 执行一次补跑并采集日志

每次 attempt 使用独立日志文件；以下示例为 `attempt1`：

```sh
attempt=attempt1
log="${attempt}-publicnet-hilog.txt"
hdc shell "aa force-stop mauidemo.dotnet.springmin.com" >/dev/null 2>&1 || true
hdc shell hilog -r
hdc shell aa start -a EntryAbility -b mauidemo.dotnet.springmin.com
: > "$log"
i=0
while [ "$i" -lt 300 ]; do
  hdc shell hilog -x > "$log" 2>/dev/null || true
  if grep -aq 'PUBLICNET_RESULT' "$log"; then break; fi
  i=$((i + 1))
  sleep 1
done
grep -aE 'PUBLICNET' "$log" > "${attempt}-publicnet-result.txt"
cat "${attempt}-publicnet-result.txt"
```

说明：

- 同一进程每次运行会重新建立公网连接；`tls-expired-badssl` 在当前探针中最多尝试 3 次，瞬时 `Connection refused`/reset 会打印 `PUBLICNET info tls-reject-retry ...`；如果最终仍为 `ok(rejected:transport:...)`，该次 attempt 视为“尚未取得严格证书拒绝证据”。
- 若 `hdc shell hilog -x` 不可用，按主手册用持续 `hdc shell hilog > "$log"` 或串口/guest 终端采集，确保包含 `PUBLICNET_RESULT`；一并在记录中注明采集方式。
- 采集结束后可：
  ```sh
  hdc shell "aa force-stop mauidemo.dotnet.springmin.com" || true
  ```

### 2.4 判定本次 attempt

先看第 6 项完整行：

```sh
grep -aF 'PUBLICNET check tls-expired-badssl' "${attempt}-publicnet-result.txt"
```

**严格成功（目标）：** 该行为

```text
PUBLICNET check tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)
```

即经过 TLS 证书校验被拒绝，**不是** `ok(rejected:transport:...)`。

同时检查：

1. 最终结果仍为唯一一条 `PUBLICNET_RESULT ok passed=9 failed=0 ...`；
2. 其余 8 项 `PUBLICNET check` 均为 `ok`；
3. 诊断行 `PUBLICNET info revocation-api-github ...` 仅记录，不计分；
4. 如果出现 `PUBLICNET info tls-reject-retry host=expired.badssl.com ...`，如实保留在日志中；只要最终证书校验拒绝即可。

### 2.5 重试策略（transport 仍出现时）

如果本次 `tls-expired-badssl` 仍以 `ok(rejected:transport:...)` 结束：

1. 保留该 attempt 的 `*-publicnet-hilog.txt`、`*-publicnet-result.txt`；
2. 等待约 30–60 秒后，用新的 attempt 名（`attempt2`、`attempt3`、……）重复 2.3–2.4；
3. 建议最多尝试 **5 次**；若 5 次后仍无一次得到 `AuthenticationException`，按第 4 节“未取得严格证据”记录并停止，不要修改系统或探针来强行获取；
4. 每次只使用原已签名的 HAP，不重复安装不同版本，不修改 HAP，不启用系统代理/VPN/防火墙例外之外的系统变更。

---

## 3. 回传证据（按 attempt 分目录/文件）

每次 attempt 至少保留：

- `<attempt>-publicnet-hilog.txt`：完整 hilog 采集；
- `<attempt>-publicnet-result.txt`：`grep -aE 'PUBLICNET'` 结果（含全部 check/info/result 行）；
- 如失败：对应完整错误、guest 时间/网络状态（可沿用首轮 `env.txt` 或本次重新采集）；
- HAP SHA256 校验输出（guest 或宿主机，`x64hap-publicnet.hap: OK`）。

推荐打包为：

```sh
tar -czf expired-badssl-rerun-results-YYYYMMDD.tar.gz \
  attempt*-publicnet-hilog.txt attempt*-publicnet-result.txt \
  env.txt hap-sha256-check.txt
```

打包前确认每个 attempt 文件无截断、包含 `PUBLICNET_RESULT`；回传压缩包并记录其 SHA256。

### 3.1 回传记录表

| 项目 | 实测值 |
| --- | --- |
| 测试人员 / 日期（含时区） | |
| 物理机 / VMware 版本 / VM 配置 | |
| 网络模式 / guest IP / guest 时间 | |
| KaihongOS 镜像版本 / API（应为 stock 6.1.2.00 / API 23 / x86_64） | |
| HAP 文件名 / 字节数 / SHA256 | |
| HAP 校验结果 | |
| 采集方式（hdc hilog -x / 持续 hilog / 串口） | |
| 是否修改系统镜像/证书库/权限（应为否） | |

| Attempt | 时间（CST） | `tls-expired-badssl` 完整行 | 是否 `AuthenticationException` | 最终 `PUBLICNET_RESULT` | 其余 8 项是否全 ok | 备注（重试/网络） |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | | | 是/否 | | 是/否 | |
| 2 | | | 是/否 | | 是/否 | |
| 3 | | | 是/否 | | 是/否 | |
| 4 | | | 是/否 | | 是/否 | |
| 5 | | | 是/否 | | 是/否 | |

---

## 4. 通过/未完成判定

- **补跑成功（严格证据）：** 任一次 attempt 中：
  - `PUBLICNET check tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)`（非 `rejected:transport`）；
  - 最终 `PUBLICNET_RESULT ok passed=9 failed=0`；
  - 其余 8 项均为 `ok`；
  - HAP SHA256 与 `de90ae9b...` 一致。
- **未取得严格证据：** 5 次 attempt 均只有 `ok(rejected:transport:...)`，或任一 attempt 其他检查失败/环境异常。此时保留全部原始日志，记录为“环境传输不稳定，`tls-expired-badssl` 未能取得证书过期 `AuthenticationException`”；首轮 `PUBLICNET_RESULT ok passed=9 failed=0` 仍按原探针契约记录为 PASS，但保留原 transport-rejection caveat。
- 不要修改系统信任库、代理/VPN、HAP 或镜像以达到预期输出；所有结果以原始日志为准。
- 本补跑结果仍只用于独立公网 capability/bounded feasibility 记录，不改变离线 T0–T11 结论，也不构成 x64 发布/GA 声明。

---

## 5. 相关文件

- 主验证手册：`docs/openharmony-x64-vmware-public-network-9check.md`
- 探针实现与允许端点：`test/public-net-probe/README.md`
- 首轮结果归档（本地）：`dist/public-net-evidence-20261229-stock-vmware/`
- 独立公网能力轨道：`runtime-ohos/docs/plans/2026-12-28-ohos-public-network-capability.md`

---

## 6. 2026-12-29 补跑结果（已回传）

- 回传 tarball：59,272 字节，SHA256 `e7d44fe75cdd3afe6b1eb6e0e1f160ce9ae56e623e24ea1b682b17fd282f2fa5`（仅 `attempt1`）；原始文件名 `.tar.gz.gz_tmp` 实为有效单层 gzip tar。
- 环境：stock KaihongOS 6.1.2.00 x86_64、API 23、`x86_64_system`、内核 6.6.101、VMware NAT `192.168.72.128`，时间 2026-12-29 19:55 CST；HAP SHA256 `de90ae9b...`，`sha256sum -c` OK。
- **attempt1 严格目标达成：**
  `PUBLICNET check tls-expired-badssl ok(rejected:Authentication failed, see inner exception.)`
  （非 `rejected:transport`），最终 `PUBLICNET_RESULT ok passed=9 failed=0`，从首条 check 到最终结果约 **64.9 秒**。
- 本轮其他负向项：`wrong-host` 为 `AuthenticationException`；`self-signed`、`untrusted-root` 在重试后最终为 `ok(rejected:transport:...)`。诊断 `revocation-api-github ok=True status=[]` 仅记录。
- **两轮合计：** 四个 badssl 端点均至少各有一次严格 `AuthenticationException`（`expired` 在补跑；`self-signed`/`untrusted-root` 在首轮；`wrong-host` 两轮均有），但尚无一单轮四项全部 strict；两轮均符合探针契约的 `PUBLICNET_RESULT ok passed=9 failed=0`。
- 本地证据归档：`ohos-workload/dist/expired-badssl-rerun-evidence-20261229/`（含 tarball、`env.txt`、`attempt1-publicnet-{hilog,result}.txt`、报告、`NOTES.md`、`SHA256SUMS`）。
- 报告声明 stock 镜像/系统证书库/权限未修改；tarball 不含独立的证书库审计清单。
