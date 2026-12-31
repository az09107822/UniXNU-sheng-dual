# 切到安卓（macOS 大按钮）

小米平板 6S Pro（sheng）双系统用。在 macOS 里点一个大按钮，
确认一次，就重启进安卓（HyperOS），不用在开机菜单里按键选。

## 怎么用

1. 在 macOS 终端里进本目录，运行 `sh build.sh`，得到 `切到安卓.app`。
   （需要 Xcode Command Line Tools：`xcode-select --install`）
2. 把 app 拖到「应用程序」文件夹，双击打开。
3. 点大按钮「切到安卓」→ 再点「是的，切到安卓」→ 电脑重启。
4. 开机菜单出现后**不用按**，等几秒会自动进安卓。

强烈建议把 app 加入登录项（系统设置 → 通用 → 登录项），原因见下面
「为什么要恢复」。

第一次用时系统可能问「是否允许控制 System Events」和管理员密码
（挂载 esp 分区），点允许、输密码即可。密码由系统处理，app 看不到。

## 原理（以及为什么不是更直接的办法）

开机菜单里选 HyperOS 时，UEFI 写一个一次性标志到 SPMI SDAM `0x7149`
再重启，pre-UEFI selector 看到标志就直进安卓
（`scripts/patch-uefi-multiboot.py`、`firmware/selector/bootflag.h`）。

但 macOS 里的普通程序**写不了这个标志**：SPMI 是裸机硬件寄存器，
macOS 用户层没有入口；仓库里也没有已实现的 macOS sysctl/kext
写标志接口（`bootflag.h` 注释里提到的 "macOS sysctl" writer 尚不存在）。

所以本 app 走次优但可行的路：

1. 找到 esp 分区（FAT32，卷标 `SHENGESP`）：先看 `/Volumes` 下有没有
   已挂载且含 `EFI/UniXNU/unixnu.toml` 的卷；没有就用
   `diskutil list -plist` 找卷标 `SHENGESP` 并 `diskutil mount` 挂载
   （需要时弹管理员密码框）。
2. 校验 toml 里确实有 `id = "android"` 这一项（没有就停，不乱改）。
3. 把 `[boot]` 段的 `default` 改成 `"android"`，`timeout` 至少 8 秒；
   原值记在文件头一行 `# switch-to-android prev_default=...` 注释里，
   并备份原文件为 `unixnu.toml.bak-switch`（只备份第一次）。
4. 写完读回校验、`sync`、尽量卸载 esp，然后用 System Events 重启。

## 为什么要恢复（重要）

改 `default` 不是一次性标志：改完之后**每次开机默认都是安卓**，
直到恢复为止。为了不把人困在安卓里：

- app 每次打开时，若 esp 已挂载且默认还是安卓，会自动恢复原值；
- 也可以随时点「恢复默认进 macOS」按钮；
- 所以建议加入登录项：每次进 macOS 都会自动恢复，
  效果接近「只切这一次」。
- 万一默认还是安卓又想进 macOS：开机菜单停留的 8 秒内，
  用音量键选 macOS、按电源键确认即可，进了 macOS 打开本 app 就会恢复。

## 失败时怎么办（app 内也会大白话提示）

| 情况 | 怎么办 |
|---|---|
| 没找到 esp / SHENGESP | app 会问要不要现在重启、自己选。重启后开机菜单里选 HyperOS；或开机按住**音量上**直进安卓 |
| 没给自动化权限、不能自动重启 | 点左上角苹果菜单 →「重新启动…」，菜单出现后等几秒自动进安卓 |
| 写不进 toml | 没有改动任何东西，按上面手动办法选 |
| 写完校验没通过 | 先不要重启，找人检查 esp 里的 `unixnu.toml`（备份在同目录 `.bak-switch`） |

手动办法永远可用：**开机按住音量上 = 直进安卓**；
正常开机进菜单，用音量键移动、电源键确认。

## 真机待验证点（还没在真机上验过）

1. **macOS 里能不能看见 esp 分区**：UFS 上其他分区是否以 disk 形式
   暴露给 macOS、`diskutil list` 里有没有卷标 `SHENGESP` 的 FAT32 卷。
   这是整条路成立的前提；看不见则只能走手动办法，
   或等内核侧实现写 SDAM 标志的 sysctl 后改走那条路。
2. `diskutil mount` 内置 esp 分区是否需要管理员密码、挂载后是否可写。
3. `unixnu.toml` 的 `timeout` 语义确为「倒计时后自动进 default」，
   以及菜单倒计时中按音量键是否能打断并改选（预期可以）。
4. 改完 `default = "android"` 后，菜单自动选中的确实是
   `action = "android"` 项并写 `0x7149` 一次性标志直进 HyperOS。
5. System Events 重启在 UniXNU macOS 上的权限弹窗与实际重启行为；
   重启是否会先正常关机（保存文件提示等）。
6. FAT32 上写 toml 后不卸载直接重启，文件是否完整落盘
   （app 已做 sync + 尝试卸载，仍需真机确认）。
7. app 在 UniXNU macOS（arm64）上用系统 swiftc 编译、ad-hoc 签名后
   能否直接打开（Gatekeeper 行为）。

## 文件

- `SwitchToAndroid.swift` — app 源码（单文件，AppKit）
- `build.sh` — macOS 上 `swiftc` 编译成 `切到安卓.app`
- `安卓切macOS.md` — 反方向（安卓里切回 macOS）的说明

## 来源与许可

BSD-2-Clause-Patent（与本仓库一致）。
界面「大按钮 + 二次确认」思路借鉴 OPPO Pad Mini 项目的 opd-switch
（BSD-2-Clause-Patent），未复制其代码；其 SDAM/GBL 机制与 sheng 不同，
不可直接套用。
