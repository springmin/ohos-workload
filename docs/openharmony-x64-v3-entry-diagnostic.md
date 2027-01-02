# KVM V3 `entry-text:3x64probe` 最小化排查操作单

> **2027-01-02 诊断结果（已回传，已确认）：** 变体 A（默认窗口 origin 211,146，
> Entry 屏幕 277,486）与变体 B（`uiInput text`）均得到精确 `entry-text:x64probe`；
> `focus-keyboard.png` 显示软键盘数字键 `3` 区域约 x=263..383、y=488..519，回归轮
> Entry 坐标 (277,509) 落在键区内，诊断坐标 (277,486) 在键盘上方。根因确认是
> `uitest inputText <x> <y>` 坐标点击命中软键盘 `3` 键，不是 MAUI 产品逻辑/ISO/IME/
> QEMU 输入设备问题。发现 23 px 窗口下移的具体触发序列未在诊断中复现（默认窗口位置
> 返回 211,146），仅该触发条件仍属推断。原始 KVM 回归 V3 严格 FAIL 记录保留；需用
> 安全输入路径（focus 后 `uiInput text x64probe` 或确认坐标在键盘上方）在安静原生 KVM/
> bare-metal 完整复跑 V0–V7。详见 `.../evidence/x64-v3-entry-diagnostic-20270102/VERIFICATION.md`。

**日期：** 2027-01-02
**目的：** 针对 2027-01-02 KVM（WSL2 嵌套 + Docker QEMU）回归中两轮复现的
`entry-text:3x64probe`（严格期望 `entry-text:x64probe`）做最小化定位。只跑 MAUI Entry
输入步骤（约 1–2 分钟/变体），不跑 600 秒 soak/V7 全量；不改交付 kit、HAP、probe 源码或
stock 系统。相关结果见 `docs/openharmony-x64-kvm-6.1.2.00-validation.md`。

## 1. 原始日志线索（已核对）

- VMware 1.0.25 基线：`maui-result-inputtext.txt` 为 `entry-text:x` → … →
  `entry-text:x64probe`，精确通过。
- KVM 两轮（6.1.2.00 与 6.1.1.17）：均为 `entry-text:3` → `3x` → … → `3x64probe`；
  `layout.json` 文本亦为 `3x64probe`；`uitest.log` 所有 `uiInput` 均 `No Error`。
- KVM 6.1.2.00 `hilog-session.txt` 关键顺序：
  - `13:20:03.124 InputMethodAbility: onInputStart`（entry-focus click 后软键盘出现）
  - `13:20:08.405 InputMethodAbility: textChange: text=3`（`selectionChange` 0→1）
  - `13:20:08.884 keyDown event: keyCode=2040`（x），之后 2006/2004/2032/2034/2031/2018/2021
    依次输入 6/4/p/r/o/b/e
  - **没有** `keyDown event: keyCode=2003`（数字 3）的物理按键日志；`3` 是在第一个物理键
    序列之前由输入法/文本注入链直接写入的。
- `uitest uiInput help`（从 `/system/bin/uitest` 帮助文本确认）：
  - `inputText <x> <y> <text>`：`inputText at the target coordinate point`
  - `text <text>`：`input text at the location where is already focused`
- 布局差异（原始 `layout-maui-input.json`）：
  - KVM 6.1.2.00：root `[211,132][1068,668]`，XComponent origin `[211,169]`；
    Entry 本地 `66,340` → **屏幕 (277,509)**
  - VMware：root `[211,109][1068,645]`，origin `[211,146]`；Entry 屏幕 **(277,486)**
  - KVM 的 Entry 屏幕坐标比 VMware 低 23 px。

### 首要假设（待验证，不当作已证事实）

`uitest uiInput inputText <x> <y> <text>` 会先在目标坐标点击/聚焦再发送文本按键；此前
`entry-focus` 已经让软键盘弹出，KVM 中 Entry 屏幕 y=509 可能落在软键盘区域（例如数字键
`3`），于是 `inputText` 的坐标点击先输入了 `3`，随后才是 `x64probe` 的逐键事件。VMware
的 y=486 高于键盘区域因此没有该字符。次要可能：不同 ISO/系统构建的 `uitest`/IME 行为差异
（KVM 6.1.2.00 kernel 构建日期 Dec 17 2026，VMware 为 Dec 22 2026）、QEMU 输入设备或
焦点时序。**先验证 `text` 路径与键盘截图，再决定是否换输入设备。**

## 2. 诊断脚本（目标机内运行）

仓库新增目标机脚本：

`test/x64-probes/kit/diagnose-entry-input.sh`

复制到目标机已解压的 `/data/local/tmp/x64-kit-1.0.25/` 目录（与 HAP 同目录），运行：

```sh
cd /data/local/tmp/x64-kit-1.0.25
# 变体 A：完全复现 kit 的 entry-focus + inputText <x> <y> x64probe
sh diagnose-entry-input.sh inputtext x64probe

# 变体 B：仅 entry-focus + uiInput text x64probe（不再坐标点击）
sh diagnose-entry-input.sh text x64probe
```

脚本每次会自动：

1. 校验 kit 后干净卸载/安装 `x64hap-maui.hap`；
2. 启动 MAUI，等待 `pixels:ok`/`state=drawn`；
3. 从 `uitest dumpLayout` 解析 XComponent origin，计算 Entry 屏幕坐标（默认回退 211,169）；
4. 执行 `entry-focus` click，等待 3 秒（软键盘已显示）；
5. 采集 `focus-keyboard.png`（`uitest screenCap`）、`focus-keyboard-snapshot.jpeg`、
   `layout-focus-keyboard.json`；
6. 按变体执行 `uiInput inputText <entryX> <entryY> x64probe` 或
   `uiInput text x64probe`；
7. 采集输入后的结果/布局/截图/`dotnet-status.txt`/`hilog-session.txt`；
8. 输出 `/data/local/tmp/x64-entry-diag/<variant>-<timestamp>/` 及同名 `.tar.gz`。

脚本不会修改 kit HAP、系统文件或冻结结果；每个变体重新安装应用，互不污染。

## 3. 手工等价命令（脚本不可用时）

假设当前布局 origin=211,169、Entry 本地=66,340，则 Entry 屏幕坐标=(277,509)：

```sh
cd /data/local/tmp/x64-kit-1.0.25
sh verify-x64-kit.sh
aa force-stop mauidemo.dotnet.springmin.com || true
bm uninstall -n mauidemo.dotnet.springmin.com || true
bm install -p x64hap-maui.hap
bm dump -n mauidemo.dotnet.springmin.com
aa start -a EntryAbility -b mauidemo.dotnet.springmin.com
# 等 pixels:ok（约 20-30s），然后：
uitest dumpLayout -p layout-initial.json -b mauidemo.dotnet.springmin.com
uitest uiInput click 277 509
sleep 3
uitest screenCap -p focus-keyboard.png
snapshot_display -f focus-keyboard.jpeg
# 变体 A：
uitest uiInput inputText 277 509 x64probe
# 或变体 B（先重新干净安装/启动）：
uitest uiInput text x64probe
# 输入后：
find /data/app/el2/100/base/mauidemo.dotnet.springmin.com -name x64hap-maui-result.txt
uitest dumpLayout -p layout-after-input.json -b mauidemo.dotnet.springmin.com
uitest screenCap -p after-input.png
hilog > hilog-session.txt
```

若 origin 不是 211,169，以 `layout-initial.json` 中 XComponent 的左上角为准
（Entry 屏幕坐标 = origin + 66,340）。

## 4. 结果判读与后续分支

| 观察 | 结论/下一步 |
| --- | --- |
| A 复现 `3x64probe`，`focus-keyboard.png` 中 (277,509) 位于软键盘键 `3`，B 得到精确 `x64probe` | 确认是 `inputText` 坐标点击落在软键盘/`uitest` 行为问题（非产品 V3 逻辑失败）；后续测试脚本可用 focus 后的 `uiInput text x64probe`（或调整坐标/窗口）并保留原失败记录，不修改已交付 kit；然后安排安静原生 KVM/bare-metal 完整 V0–V7 |
| A 复现，B 仍为 `3x64probe` 或同样先出现 `textChange: text=3` | 排除“第二次坐标点击”假说；优先对比 KVM 与 VMware 的 `/system/bin/uitest` 版本/哈希、kernel 构建日期、IME 配置；测试手工 VNC 键盘输入与 `uitest keyEvent`，并尝试 QEMU 输入设备对照（`virtio-keyboard-pci` → `usb-kbd`/默认 PS2，记录完整 QEMU 参数） |
| `focus-keyboard.png` 中 (277,509) 不在键盘上但仍有 `3` | 重新检查 IME/`uitest inputText` 注入路径；保留完整 hilog 与 `uitest --version`/`sha256sum /system/bin/uitest`，不要修改系统/IME，不要改结果 |
| 换 QEMU 输入设备后 A 变精确 | 记录有效输入设备与 QEMU 参数；在安静 KVM/bare-metal 复跑 V0–V7 时使用该配置并注明 |
| 手工 VNC 键盘输入 `x64probe` 精确，但 `uitest inputText`/`text` 都异常 | 重点排查 ISO/uitest/IME 构建差异（对比 VMware 镜像 kernel/uitest）；若只是测试注入工具差异，保留 V3 严格失败记录并交用户/产品确认判据处理 |

**注意：**

- 在确认根因前不要把 V3 记 PASS，也不要伪造 `entry-text:x64probe`。
- 不修改已交付 `x64-kit-1.0.25`、`x64-regression-handoff-1.0.25.zip`、system 分区、
  系统证书/权限，不使用 debug profile / `PR_SET_DUMPABLE`。
- 诊断阶段不需要 600 s soak/V7；找到有效输入路径后再做完整安静 KVM/bare-metal 复跑。

## 5. 需回传的文件

每个变体目录（或 tar.gz）应包含：

- `run.log`、`summary.txt`、`env.txt`（含 `uitest --version`、`uitest` 哈希、目标机参数）；
- `coords.txt`、`layout-initial.json`、`layout-focus-keyboard.json`、
  `layout-after-input.json`；
- `focus-keyboard.png` / `focus-keyboard-snapshot.jpeg`、`after-input.png`；
- `maui-result-t0.txt`、`maui-result-input.txt`、`dotnet-status.txt`；
- `verify-x64-kit-output.txt`、`install.txt`、`bm-dump.txt`、`uitest.log`；
- `hilog-session.txt`（重点保留 `InputMethodAbility` 的 `textChange`/`keyDown`/`Commit text`
  和 `text input request` 附近行）；
- 宿主机 QEMU 完整命令行、输入设备参数、镜像 ISO/磁盘 hash；如切换了 QEMU 输入设备，
  另附该次命令行与结果说明。

回传目录建议命名 `x64-v3-entry-diag-<env>-<yyyymmdd>/`，附 `SHA256SUMS` 与简短结论表
（A/B/设备变体各自结果）。

## 6. 2027-01-02 诊断结果摘要

- 回传 ZIP `x64-v3-entry-diag-kvm-20270102.zip`（6,849,412 B，sha256
  `28e92458d3235dbbf3179b1b7eead80d238309231d73aac49db02b47a2fa241b`；内部
  `SHA256SUMS` 61 项通过）。
- 环境：同一 WSL2 嵌套 KVM + Docker QEMU、官方 6.1.2.00 ISO、`uitest 6.0.2.3`
  （sha256 `a3b47a94...`），未切换 QEMU 输入设备。
- 诊断默认窗口 origin `[211,146]`，Entry 屏幕 (277,486)：
  - A `inputtext`：精确 `entry-text:x` → … → `entry-text:x64probe`，layout TextInput
    `x64probe`，hilog 首键为 keyCode=2040 (x)，无前导 `textChange: text=3`；
  - B `text`：同样精确 `x64probe`，无前导 `3`。
- 原始 `focus-keyboard.png` 已查看：软键盘数字行可见，键 `3` 约 x=263..383、
  y=488..519；回归坐标 (277,509) 位于键区内，诊断坐标 (277,486) 在数字键上方；
  `focus-keyboard-annotated.png` 红/蓝点与原始截图一致。
- 结论：`3` 是回归轮窗口下移 23 px 后 `inputText` 坐标点击命中软键盘 `3` 键造成的
  测试输入污染；不是产品 V3 功能回归。原始 KVM 回归的 V3 严格 FAIL 保留；后续完整
  V0–V7 需采用安全输入路径（focus 后 `uiInput text x64probe` 或确认坐标在键盘上方）
  在安静原生 KVM/bare-metal 复跑。
- 2027-01-02 safe-input 驱动/overlay 已准备：仓库
  `test/x64-probes/kit/run-x64-regression.sh`（仅把 Entry focus 后的输入改为
  `uiInput text x64probe`），overlay 小包
  `x64-kvm-safe-input-rerun-20270102.zip`（sha256 见归档 MANIFEST；应用到既有
  `x64-kit-1.0.25` 副本，不改原归档/旧 kit）；配合安静原生 KVM/bare-metal
  做完整 V0–V7 复跑。2027-01-02 后续 safe-input overlay KVM 复跑 V0–V7 全 PASS、
  V3 精确 `entry-text:x64probe`（749 s vs 766 s，-2.2%），但环境仍为 WSL2+Docker/背景
  负载/单次，bare-metal 未执行；见 `docs/openharmony-x64-kvm-safe-input-1.0.25-validation.md`。
