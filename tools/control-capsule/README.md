# 控制胶囊（底部大按钮条）

给 sheng（小米平板 6S Pro）macOS 用的悬浮大按钮条，贴在屏幕底部：
一排大按钮点常用动作，不用去菜单和访达里翻找。胶囊不会抢焦点，
你正在打字的窗口不受影响；点「收起」后缩成右下角一个「胶囊」按钮，
菜单栏右上角也有「胶囊」入口，随时能找回。

## 一、安装（一步一步来）

> 需要先有 Xcode 或命令行工具。没有的话，在终端运行
> `xcode-select --install`，等它装完再继续。

1. 打开终端，进入这个目录：`cd tools/control-capsule`
2. 运行：`INSTALL=1 sh build.sh`
3. 看到「已安装到：…/Applications/控制胶囊.app」就是装好了。
4. 打开它：访达 → 应用程序（用户目录下的）→ 双击「控制胶囊」。
   第一次打开如果被系统拦住说“无法验证开发者”：
   系统设置 → 隐私与安全性 → 拉到最下面 → 点「仍要打开」。
5. 想开机自动出现：系统设置 → 通用 → 登录项 → 点「+」选「控制胶囊」。

它不需要辅助功能等特殊权限（锁屏、打开别的工具都是普通操作）。

## 二、先把工具放到 ~/sheng-tools（重要）

胶囊按钮打开的是已有工具，它按这个顺序找：
`~/sheng-tools/` → `~/Applications/` → `/Applications/` → 胶囊自己所在的文件夹。

建议在主目录建一个 `sheng-tools` 文件夹，把这些放进去：

| 放什么 | 对应按钮 |
|---|---|
| `ShengVirtualKeyboard.app`（虚拟键盘） | ⌨ 键盘开关 |
| `切到安卓.app` | 切安卓 |
| `sheng-doctor.sh`（诊断脚本） | 🩺 诊断 |
| `状态小助手.app` | 状态 |

找不到时胶囊上方会用大字体告诉你没找到什么、该放到哪里，不会乱打开别的程序。

## 三、每个按钮做什么

- **⌨ 键盘开关**：虚拟键盘开着就关掉，关着就打开。
- **切安卓**：只打开「切到安卓」工具，由它自己的二次确认决定是否重启；
  在它那里点取消就不会重启，胶囊本身永远不直接重启。
- **🩺 诊断**：后台运行 `sheng-doctor.sh`（只读，不改设置），结论用大字体
  显示在胶囊上方，完整报告保存在桌面 `sheng-诊断报告.txt`。
- **状态**：打开状态小助手（在菜单栏右上角看电量/温度）；
  没装状态小助手时，先用大字体报当前电量。
- **🔒 锁屏**：要点两次（第一次只提示，5 秒内再点一次才锁），防误触。
  优先用系统自带 CGSession 真正锁到登录界面，没有它才退回熄屏
  （`pmset displaysleepnow`，熄屏后要不要输密码看系统设置）。
- **☀ 亮度**：macOS 没有公开接口让普通程序直接调亮度，所以先大字体提示，
  再点一次打开「系统设置 → 显示器」，拖「亮度」滑杆调。

拖动胶囊上方空白处可以移动它；点右上角「收起」缩成小按钮；
彻底退出：菜单栏「胶囊」→「退出控制胶囊」。

## 四、技术说明与来源

- 单文件 Swift（`ControlCapsule.swift`），只用公开 AppKit API，
  `swiftc` 直接编译，不依赖任何私有驱动接口。
- 界面形态借鉴 GuangYiDing/OPPO-Pad-Mini-macOS-Release
  （BSD-2-Clause-Patent）OPDTouchControl 的底部悬浮胶囊大按钮条，
  以及其非激活悬浮面板（canBecomeKey=false 永不抢焦点）的思路。
  OPPO 的键盘/旋屏/锁屏实现与 SM8845P 驱动强耦合，未移植其代码，
  本工具为按上述思路重新实现；锁屏/亮度改走 macOS 公开命令与系统设置。
- 版权与许可：Copyright (c) 2026, UniXNU contributors.
  Copyright (c) 2026, OPPO Pad Mini (OPD2515) Native macOS Port contributors.
  SPDX-License-Identifier: BSD-2-Clause-Patent，完整许可文本见
  `../virtual-keyboard/LICENSE-NOTICE.md`。
