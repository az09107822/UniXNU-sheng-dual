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

## 原理：两条路，优先真·一次性标志

开机菜单里选 HyperOS 时，UEFI 写一个一次性标志到 SPMI SDAM `0x7149`
再重启，pre-UEFI selector 看到标志就直进安卓、并把标志清掉
（`scripts/patch-uefi-multiboot.py`、`firmware/selector/bootflag.h`）。
一键切系统的目标就是让 app 也能写这个标志。研究了两个同类项目：

- **Snapdragon8Elite-Hackintosh**（mccding，MIT；bootflag 相关文件
  BSD-2-Clause-Patent）：kext 注册 sysctl `machdep.piano_bootflag`，
  读 = 标志字节，写 = 请求号（1 = 下次进安卓，3 = 清一次性，
  5 = 默认 macOS），写要 root 且受启动参数 `piano-bootflag-write=1`
  把关，kext 内部读-校验-写-读回。安卓侧 root 后经 nvmem 节点
  （`sdam@7100` 偏移 `0x49`）写同一字节。sheng 的 selector 已采用
  同一份 `bootflag.h` 编码，缺的只是 macOS 内核侧这个 sysctl。
- **OPPO Pad Mini**（GuangYiDing，BSD-2-Clause-Patent）：macOS 侧
  同样靠自制内核 sysctl（`kern.opd2515_reboot_gbl`）写 SDAM；
  安卓侧 opd-switch 改 efisp 的 SuperFb 槽位——那是它 BDS.efi
  独有的，sheng 没有，抄不了，只借鉴「先体检、写后读回」的纪律
  和大按钮二次确认的界面思路。

所以本 app 这样走：

1. **路 1（优先，真一次性）**：先探测 `machdep.piano_bootflag`
   sysctl。在就写请求 1（先直接写，没权限弹管理员密码框），
   读回校验后重启：这次直进安卓，下次自动回 macOS，不用恢复。
   sheng 内核侧 sysctl 落地后自动生效，app 不用改。
2. **路 2（兜底，现在实际走的）**：改 esp 配置。只认卷标正好是
   `SHENGESP` 的卷（用 `diskutil info` 核实卷标，别的含
   `unixnu.toml` 的卷不碰）；没挂载就 `diskutil mount`
   （需要时弹管理员密码框）。校验 toml 里确有 `id = "android"`
   后，把 `[boot]` 的 `default` 改成 `"android"`、`timeout`
   至少 8 秒；原值先校验合法才记进文件头
   `# switch-to-android prev_default=...` 注释，并备份
   `unixnu.toml.bak-switch`（只备份第一次）。写入是原子的
   （同目录临时文件 + rename），写完整文件读回校验，
   不对就把原文写回去。最后 `sync`、尽量卸载 esp、重启。
   toml 解析认 CRLF、BOM、段头后注释（如 `[boot] # 说明`）。

## OTA 试启动时先别切（拦截）

esp 双槽 OTA（`scripts/esp-ota/`）试启动期间，esp 的
`EFI/boot-state`（在 `EFI/` 下，不在 `EFI/UniXNU/` 下）记着
`state=trial`：每次到开机菜单计数 +1，没及时 `promote` 升格
就会自动退回旧版。点「切到安卓」时 app 会先挂载 esp 读这个
文件（不弹管理员密码框的那种挂载）：

- **还在试启动**：弹窗拦下，**不重启、什么都不改**，提示先确认
  新版正常、运行 `promote` 升格后再切。走路 2 时挂上 esp 后
  还会复查一次，读出试启动同样拦下，也不会给「手动重启自己选」
  的绕过选项。
- **读不到 / 看不懂**（esp 没挂上、状态文件损坏等）：不误拦，
  弹窗说明没法确认、切过去可能被当成试启动失败，用户二次确认
  后可继续。
- **已自动退回旧版**（`state=rolled-back`）：弹窗提醒先跑
  `rollback` 收尾、不要 `promote`（那会把没确认的新版升格），
  二次确认后可继续。
- 打开 app 自动检查时若发现试启动/已退回，状态栏也会提醒。

另外 app 是单实例的：已经开着时再双击，只会把已有窗口带到
前面，不会开第二个窗口同时改 esp 配置。

## 为什么要恢复（重要）

改 `default` 不是一次性标志：改完之后**每次开机默认都是安卓**，
直到恢复为止。为了不把人困在安卓里：

- app 每次打开时，会主动尝试挂载 esp 检查（不用管理员密码的那种
  挂载；挂不上会大白话说明，不静默跳过），默认还是安卓就自动
  恢复原值（恢复值先校验：必须是菜单里真有的项、timeout 合法，
  非法不写、改用 macOS 项或停下提示）；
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
| 写完校验没通过 | app 已尽量把原文件写回去；先不要重启，找人检查 esp 里的 `unixnu.toml`（备份在同目录 `.bak-switch`） |
| 打开 app 说没能自动检查 | esp 没挂上（挂载可能要管理员密码，打开时不弹框）。点「恢复默认进 macOS」会弹密码框挂载并恢复 |
| 点切安卓被拦下，说新版还在试启动 | 先确认新版用着正常，按更新说明运行 `promote` 升格，再切安卓。拦截时没有重启、什么都没改 |
| 弹窗说没法确认是不是在试启动 | esp 没挂上或状态文件看不懂。确定不在 OTA 试启动期间就二次确认继续；不确定就先取消，挂载 esp 看 `EFI/boot-state` |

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
- `android-switch-to-macos.sh` — 安卓侧（root）一键切回 macOS 脚本，
  写 SDAM 一次性标志，适配自 Snapdragon8Elite-Hackintosh 的
  bootflag.sh（BSD-2-Clause-Patent，文件头有来源声明）
- `build.sh` — macOS 上 `swiftc` 编译成 `切到安卓.app`
- `安卓切macOS.md` — 反方向（安卓里切回 macOS）的说明

## 来源与许可

BSD-2-Clause-Patent（与本仓库一致）。
界面「大按钮 + 二次确认」思路借鉴 OPPO Pad Mini 项目的 opd-switch
（BSD-2-Clause-Patent），未复制其代码；其 SDAM/GBL 机制与 sheng 不同，
不可直接套用。
