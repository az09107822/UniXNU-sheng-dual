# Agent instructions

This repository owns sheng board configuration, peripherals, firmware
selection, partition layout, power policy, and packaging. Shared SM8550
resources and operations belong to `UniXNU-sm8550-common`. The documentation
site, component catalog, and common build tools belong to `UniXNU`.

Read the following before editing:

| Task | Required reading |
| --- | --- |
| Every port | [Porting](https://unixnu.com/porting/), [repository format](https://unixnu.com/porting/device-repository), [component catalog](https://unixnu.com/reference/components) |
| Hardware | [Device trees](https://unixnu.com/porting/device-tree), [matching](https://unixnu.com/drivers/device-tree-matching), selected SoC README and DTSI |
| Components | Selected component README, catalog metadata, build interface, relevant source |
| Kernel | Selected OS profile, XNU source, [patch reference](https://unixnu.com/xnu/source-and-patches), ordered patch series |
| Images | [Prelink](https://unixnu.com/concepts/prelink), [payload](https://unixnu.com/concepts/payload), [UEFI firmware](https://unixnu.com/porting/uefi-firmware) |
| Verification | [Building](https://unixnu.com/building), [bring-up](https://unixnu.com/porting/bring-up) |
| Migration | [Migration guide](https://unixnu.com/porting/migration) |

Search UniXNU's `components.toml` and read existing implementations before
adding a capability. Select components by interface, hardware scope, OS
ABI, and board dependencies. Use canonical component names in sources,
paths, build commands, and dependencies. Preserve source filenames,
runtime classes, bundle IDs, plugin filenames, symbols, and protocol IDs.

Use `dts/sheng.dts` for board hardware and include the selected SoC DTSI.
Keep GPU votes and signed ZAP firmware inputs with the board. Inspect
`local.toml` and CLI overrides before changing source pins.

Run from the UniXNU checkout:

```sh
./unixnu defconfig sheng_defconfig --device ../UniXNU-sheng
./unixnu status --device ../UniXNU-sheng --json
./unixnu tree --device ../UniXNU-sheng
./unixnu build kernel --device ../UniXNU-sheng
```

Use the README for firmware and payload inputs. Run existing checks
relevant to the change. Report commands, outputs, missing inputs, and
hardware observations separately. Record device boot, storage, display,
input, and GPU checkpoints.

Update relevant English and Chinese site pages in UniXNU. Write concise
English for this repository. Describe current behavior with direct
statements and ordinary punctuation.

## Porting record

Read the device's `porting.toml` and the
[record guide](https://unixnu.com/porting/records) before implementation.
For storage, also read the [UFS guide](https://unixnu.com/porting/ufs).
Update each affected area's findings or evidence with its code change.
The documentation site renders this same record. Follow its schema and
completion levels for both maintainer and agent work.

---

# AI 助手安全规范（双系统安装/更新必读）

> 本节借鉴 GuangYiDing/OPPO-Pad-Mini-macOS-Release 的 AGENTS.md 安全规范
> （BSD-2-Clause-Patent），针对 sheng 双系统改写。用户可能有认知障碍，
> 无法自行排障：能代操作的直接代操作，汇报用大白话、一次只说一步。

## 铁律（违反任何一条立即停下）

1. **只读体检先行**：任何写盘/刷机前，先只读检查设备型号、分区表、
   当前槽位、连接状态（adb/fastboot/TWRP），把结果报告给用户确认。
2. **永不刷 userdata**：macOS 根镜像只刷 `unixnu` 分区。命令里出现
   `flash userdata` 立即停止。
3. **写盘前备份 + 确认**：改 GPT 前备份 GPT；刷 boot 前备份原厂
   boot.img；覆盖 esp 前备份整个 EFI 文件夹。备份路径报告给用户。
   每一步不可逆操作前，得到用户明确确认（不是默认同意）。
4. **sha256 必验**：下载的每个镜像/产物先校验 sha256 与可信来源一致，
   不一致立即停止，不许跳过。
5. **fastboot boot 先测试**：新引导先用 `fastboot boot` 临时启动验证
   能进菜单、能进桌面，确认正常后才 `fastboot flash boot_a`。
6. **失败停在安全状态**：任何一步失败，停下来报告原因和当前状态，
   不自动重试破坏性命令，不连环尝试别的刷法。
7. **不碰上游**：只操作用户自己账号下的仓库和 Actions，不向上游
   仓库推送、不改上游代码。
8. **凭据不进聊天/日志/提交**：密码、Token、序列号种子、护照/卡号
   不得出现在对话、文件、commit 里。种子只存仓库 Secret。
9. **保留回滚路径**：旧版产物、原厂 boot、GPT 备份在用户确认新版
   正常前不删除。回滚步骤写在 docs/一键安装.md。
10. **汇报方式**：先说结论，再用大白话解释；给步数进度
    （第几步/共几步）；明确说用户需不需要操作。
