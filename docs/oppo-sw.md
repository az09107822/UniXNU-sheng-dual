# OPPO 软件工具盘点 vs 我方 tools（sheng / 小米平板 6S Pro）

> 范围：`/tmp/oppo/tools/tablet` 全部 30 个条目（目录+散文件） vs `/tmp/ours/tools` 7 个工具。
> 方法：静态盘点（文件名/规模/耦合关键词：`kern.opd*`、`opd2515`、SM8845、efisp/SuperFb、authdb、IOKit/HID/CGDisplay 等），**未执行 OPPO 仓库任何脚本/二进制**。
> 判定：✅ 已有等价 ｜ 🟡 缺失可适配（借鉴重写，非直接移植）｜ 🔴 不可适配/不应适配 ｜ ⚪ 仅参考/不适用。
> 「可适配」默认指用 sheng 公开 API / 我方后端重写同等功能；凡依赖 OPPO 私有 sysctl、efisp、面板/调音专有数据者，均注明不可直接移植。

## 0. 尺寸系数 0.855（所有 UI 适配的统一规则）

- OPPO Pad Mini 8.8" 2520×1680、344ppi → 小米 6S Pro 12.4" 3048×2032、294ppi（macOS 2x 逻辑 1524×1016）。
- 同一物理尺寸系数 = 294/344 ≈ **0.8547 ≈ 0.855**。我方键盘/胶囊已按此落地（`virtual-keyboard/Sources/main.swift:499`、`control-capsule/ControlCapsule.swift:225`）。
- 换算：OPPO 的 pt 尺寸 ×0.855 取整。例：收起小按钮 132×64 → **113×55**，字号 25 → **21**（与我方现值一致，可作校验锚点）。
- 注意：只缩「物理触控尺寸」（按钮/面板/字号/间距）；不要缩逻辑布局比例——sheng 逻辑分辨率更大，多出的空间应留给内容/候选词/列表行数，而不是把控件放大回 OPPO 的 pt 数。最小触控目标仍建议 ≥44pt（×0.855 后若低于此值，取 44）。

## 1. 我方 7 个工具（对照基线）

| 我方工具 | 功能 | 规模 | OPPO 对应 |
|---|---|---|---|
| virtual-keyboard 键盘 | 悬浮大按钮键盘、不抢焦点、系统拼音选词（选1–5/翻页）、中英切换、修饰键粘滞、编辑/终端快捷栏、停靠底部、两档大小、LaunchAgent 自启崩溃恢复 | 7 文件 ~73KB / ~1445 行 | OPDTouchControl/Keyboard + OPDInputMethod（部分） |
| control-capsule 胶囊 | 底部悬浮大按钮条：键盘开关/切安卓/诊断/状态/锁屏（二次确认）/亮度入口，不抢焦点，收起为左下小按钮 | 3 文件 ~41KB / ~895 行 | OPDTouchControl 底部胶囊（子集） |
| clipboard-history 剪贴板 | 菜单栏记最近 30 条、仅内存、保密/疑似密码不记、暂停/清空 | 3 文件 ~21KB / ~475 行 | **OPPO 无对应**（我方独有，源自 Puar 思路） |
| screenshot-ocr OCR | 框选截图 + Vision 中英识别、自动进剪贴板、大字体结果窗 | 3 文件 ~18KB / ~436 行 | **OPPO 无对应**（OPDMark 有 Vision 跑分，非取字工具） |
| status-monitor 状态 | 菜单栏电量/热等级（`kern.unixnu_cpufreq` thermal_level）、CPU/内存/swap/开机时长 | 3 文件 ~18KB / ~472 行 | OPDTouchControl 硬件监控 + opd-hw-check（子集） |
| switch-to-android 切系统 | 大按钮二次确认；优先 bootflag sysctl 一次性标志，兜底改 SHENGESP 的 unixnu.toml default+自动恢复；OTA 试启动拦截 | 5 文件 ~77KB / ~1705 行 | OPDTouchControl/OPDSwitchCore（机制不同，见下） |
| lan-drop 局域网快传 | Python 标准库 HTTP：手机浏览器上传/下载文件、互传文字进剪贴板，无密码（用户知情保留） | 3 文件 ~25KB / ~627 行 | **OPPO 无对应**（opd-hotspot 是开热点，不是传文件） |

我方 tools 合计 ~320KB；OPPO `tools/tablet` 合计 ~12MB（其中 OPDTouchControl 单目录 ~4.3MB/~5.6 万行，含 1.7MB 图标）。差距主要在「控制中心全家桶 + 硬件专有后端」，不在单点小工具。

## 2. OPPO tablet 逐工具盘点（30 条目全覆盖）

| # | OPPO 工具 | 功能（静态判定） | 我方等价 | 判定 | 适配说明 |
|---|---|---|---|---|---|
| 1 | DisplayVendorID-610/ | 显示器 EDID override（厂商 610/产品 2515 的 plist） | 无 | 🔴 | 面板专有数据，sheng 面板不同，数值不可用；仅「override 机制」可参考，需 sheng 自己的 EDID/色域数据 |
| 2 | OPDAudioX | 音效引擎：专有调音 ELF 加载器 + bionic shim + HAL 插件 + 预设切换 daemon/CLI（22 文件 ~186KB） | `hal/ShengAudioPlugIn.c` 等我方音频 HAL（非 tools） | 🔴 引擎 / 🟡 界面 | Oplus 调音库与扬声器标定不可移植；「音效预设切换」UI 概念可借鉴，挂我方 HAL 若有可调参数。优先级低 |
| 3 | OPDCamera | CMIOExtension 前后双摄 Provider：RAW10 ISP/AWB/旋正、多格式输出、关流断电（7 文件 ~158KB） | 无用户态相机工具；`drivers/QcomCamera` 为空目录占位 | 🟡 | 架构（CMIO 扩展+用户域注册）可借鉴重写；ISP/传感器后端须 sheng 自己的（QcomCamera 落地后）。工作量大（L），依赖驱动先行 |
| 4 | OPDFace | 人脸识别引擎+worker/bench（6 文件 ~103KB） | 无；我方有指纹（`package/ShengFingerprint.h`、`NativeTouchID`） | 🔴 | 与 OPDUnlock/录入面孔绑定，涉生物识别与 authdb；sheng 已有指纹路线，人脸无传感器标定与安全存储依据，不适配 |
| 5 | OPDInputMethod | 自带 Rime 输入法 app（librime 桥 + rime-ice 词库配置，目录 ~1.7MB 多为资源） | 键盘走系统拼音；README 给鼠须管（Squirrel 官方）方案 B | ✅ 等价路径 | 已决策不打包复制其输入法；系统拼音零安装、鼠须管等价词库。缺口仅「开箱即有」体验，可由 first-setup 预装/预选系统拼音弥补，不必移植 |
| 6 | OPDMark | 全栈跑分 app：CPU/GPU/Metal/内存/显示/媒体/网络/Web/AI Vision/压力/系统 11 模块+评分+遥测（26 文件 ~2MB，含图标） | 无（doctor 是体检非跑分） | 🟡 | 多为公开 API，可重写子集（CPU/GPU/内存/存储/网络）；`kern.opd*` 遥测部分换我方 sysctl。价值在回归对比/报障，非日常刚需。工作量 M–L |
| 7 | OPDPenBridge | OPPO Pencil 3 桥：灵动岛 HUD、BLE 电量/磁吸态、双击侧键、压感（7 文件 ~1.7MB） | `scripts/build-sheng-pencil-addon.py`（构建侧，非用户态 HUD） | 🟡 | HUD 形态可借鉴（尺寸×0.855）；小米笔协议/BLE/压感通道不同，`kern.opd*`（14 处）后端不可用，须接 sheng 笔驱动事件。工作量 M，依赖笔驱动暴露事件 |
| 8 | OPDTouchControl | 控制中心全家桶：虚拟键盘+胶囊+设置+监控+诊断+更新+引导+触控增强（67 文件 ~4.3MB/~5.6 万行） | 键盘+胶囊+状态+切系统+doctor（子集） | ✅ 部分 / 🟡 多项缺失 / 🔴 个别 | 逐子功能见 §3。这是最大借鉴源，也是耦合最重（opd2515 241 处、HID 219 处、authdb 75 处），只能拆件重写，绝不整体移植 |
| 9 | OPDUnlock | PIN/3×3 手势锁屏解锁插件+daemon+authdb 机制（21 文件 ~475KB） | 胶囊锁屏（走系统锁屏）；指纹路线 | 🔴 | 改 authdb/自制解锁机制属安全敏感面，且与 OPPO 后端强耦合；我方用系统锁屏+指纹更稳。大按钮 PIN 键盘的「尺寸/布局」可参考（×0.855），机制不适配 |
| 10 | OPDUpdater | OTA 更新 daemon+核心：在线/离线包、双槽试飞与晋升（5 文件 ~329KB） | `scripts/esp-ota/`（prepare-next/promote/rollback）+ 切系统工具的试启动拦截 | ✅ 机制等价 / 🟡 GUI 缺失 | 我方 esp 双槽+回滚已等价其核心纪律；缺「控制中心里点更新」的 GUI 与在线查新。OPPO 的 efisp/SDAM 槽位后端不可用，GUI 须接我方 esp-ota。工作量 M |
| 11 | install-opd-colorspace.sh | 安装色彩空间组件（脚本） | 无 | 🟡/🔴 | 与 #14/#15/#28 同组；安装路径/面板参数专有，机制可参考 |
| 12 | install-opd-display-override.sh | 安装显示 override（脚本，sudo 多） | 无 | 🔴 | 同 #1，面板专有；sheng 若需 override 须自有数据+自有脚本 |
| 13 | opd-chime | 开机提示音 daemon（4 文件 ~7KB） | 无 | 🟡 | 小而易：LaunchDaemon 登录后播音。注意音频 HAL 就绪时序、勿与锁屏音频冲突。价值低、工作量 S，可选 |
| 14 | opd-colorspace-boot.sh | 开机应用色彩空间（脚本） | 无 | 🟡 | 同色彩组；须先验证 sheng 显示管线是否接受 CG 设色域且不与驱动打架 |
| 15 | opd-colorspace.c | CGDisplay 设色彩空间小工具 | 无 | 🟡 | 公开 CG API，可重写验证；风险在 sheng 驱动对色域的实际响应，未验证前不默认开启 |
| 16 | opd-display-rotate.m | 显示旋转工具（CGDisplay） | 无（胶囊无旋屏） | 🟡 **重要缺失** | 平板刚需：四向旋屏。公开/半公开 CG 路径可试，成败取决于 sheng 显示驱动是否支持旋转模式；触控坐标须同步旋转（Novatek 驱动侧）。工作量 M，先做可行性探针 |
| 17 | opd-display-scale.m | 显示缩放/HiDPI 模式切换（CGDisplay 85 处） | 无（靠系统设置） | 🟡 | 可重写为胶囊/菜单里的「字大/字小」一键切换（对用户很友好）；模式表须按 sheng 3048×2032 实测枚举，不可抄 OPPO 模式。工作量 S–M |
| 18 | opd-early | 早期启动脚本+LaunchDaemon | `scripts/macos-first-setup.sh` + firstboot plist（概念等价） | ✅ 概念等价 | 我方首次开机自动装工具已覆盖其定位；具体脚本内容专有，不移植 |
| 19 | opd-hotspot | 个人热点服务：WPA2 AP+系统 NAT/地址分配、10 分钟无连接自关（4 文件 ~50KB） | 无（lan-drop 需已有 Wi-Fi） | 🟡 | 概念可借鉴、胶囊加开关（×0.855）；成败取决于 sheng Wi-Fi 驱动 AP 模式与 macOS 共享栈，`kern.opd*` 后端不可用。工作量 M，先探针 AP 能力 |
| 20 | opd-hw-check.c | 零依赖硬件体检 CLI（doctor/json） | `scripts/sheng-doctor.sh` + 状态小助手 + 胶囊诊断按钮 | ✅ 等价 | 我方已覆盖且已进胶囊；可补 `--json` 结构化输出方便报障/自动分诊。工作量 S |
| 21 | opd-kbd-inject.mm | HID 按键注入测试工具 | 虚拟键盘（CGEvent 注入，正式产品） | ✅ 已超越 | 测试件，无需适配；其 HID 路径与我方辅助功能 CGEvent 路径不同，我方更合规 |
| 22 | opd-keyboard-fn-esc | 物理键盘 Fn/Esc 重映射（hidutil+LaunchDaemon） | 无 | 🟡 | 易适配：hidutil UserKeyMapping 登录自启；须先确认 sheng 键盘盖的 Fn/Esc 实际键码。工作量 S，用户有键盘盖时价值高 |
| 23 | opd-materialize-library-apple.sh | 系统库物化 workaround 脚本 | 无 | ⚪/🔴 | 特定系统镜像的修复脚本，盲抄可能破坏我方 seed；仅当我方出现同症状时对照排查，不预装 |
| 24 | opd-panel.h | 面板参数头文件（CGDisplay 相关常量） | 无 | ⚪ | 仅参考结构；常量全为 OPPO 面板，sheng 用自己的 |
| 25 | opd-sleepd | 自动深睡 daemon：息屏约 10 秒深睡、音乐/下载/USB 时不睡、按键/双击/充电唤醒 | `package/ShengSleep.cpp`（内核侧）；用户正受待机耗电困扰 | 🟡 **重要** | 策略层（何时睡/何时不睡/唤醒源）可借鉴重写，挂我方睡眠后端；`kern.opd*`/IOPM 后端不可移植。须与充电慢/待机耗电问题联调，默认策略保守、可关。工作量 M |
| 26 | opd-smallscreen-tune.sh | 8.8" 小屏调优脚本 | 无 | ⚪ | sheng 是 12.4" 大屏，方向相反；其思路对应我方「尺寸×0.855+大屏布局」，无需适配 |
| 27 | opd-tuned | 调优 daemon：时钟/人脸/设置相关（7 文件 ~45KB） | 状态小助手（只读监控）+ 内核 Thermal/CpuFreq | 🟡/🔴 | 只读监控已等价；主动调参部分依赖 `kern.opd*` 后端且属「负优化」高风险区——用户已明确撤销性能优化默认项，**不默认适配**，至多做只读展示 |
| 28 | org.unixnu.opd-colorspace.plist | 色彩空间 LaunchDaemon 配置 | 无 | 🟡 | 同色彩组（#11/#14/#15），随组决策 |
| 29 | verify_macos_apis.mm | macOS API 可用性验证探针（开发件） | 我方各 check-*-host.py / probe 群 | 🟡 | 探针思路可借鉴：新功能落地前先探 API 在 UniXNU 上是否真可用。已有等价习惯，可补用户态 API 探针合集。工作量 S |
| 30 | verify_metal_parity.mm | Metal 一致性验证探针（开发件，~107KB） | 我方 Metal diagnostic/probe 群（package/） | ✅ 概念等价 | 我方 GPU 诊断已成体系；具体用例可对照补缺，不整体移植 |

## 3. OPDTouchControl 逐子功能（#8 展开）

| 子功能（源文件） | 我方状态 | 判定 | 说明 |
|---|---|---|---|
| 虚拟键盘引擎/布局/面板/多点触控键（Keyboard/ 14 文件，面板单文件 254KB） | virtual-keyboard | ✅ 等价（形态） | 我方大按钮+系统拼音已覆盖日常打字；OPPO 的多点触控连打、QuickType 联想（23KB）我方无——🟡 可借鉴 QuickType 思路，工作量 M |
| 焦点监控自动弹键盘（OPDFocusMonitor 120KB） | 无（手动开关/胶囊切换） | 🟡 | 点输入框自动弹、离开自动收，对触控体验提升大；AX 焦点监听须防死锁（OPPO 自己修过此类坑）。工作量 M，收益高 |
| 输入法切换管理（OPDInputSourceManager/Policy） | 键盘「中/英」按钮 | ✅ 基本等价 | 我方切首个中文输入法↔英文；多输入法精细管理非刚需 |
| 锁屏 PIN 键盘/手势格/解锁面板（OPDLock*、OPDPatternGridView） | 系统锁屏+指纹 | 🔴 | 同 #9，机制不适配；仅尺寸布局参考（×0.855） |
| 底部胶囊/悬浮面板（FloatingPanels 等） | control-capsule | ✅ 等价 | 已按 0.855 落地；OPPO 胶囊按钮更多（旋屏/手电筒/OTG 等），我方按需逐个加，不堆满 |
| 硬件监控页（OPDHardwareMonitorView+TelemetryBridge） | status-monitor（电量/热/CPU/内存/swap/时长） | ✅ 子集 / 🟡 扩项 | OPPO 覆盖子系统更多；我方可按 sheng 已有探针（电池/热/充电/Wi-Fi/蓝牙）逐项扩，读不到显「--」的现有纪律保留 |
| 诊断核心+日志记录/脱敏（OPDDiagCore、OPDLogRecorder/Sanitizer） | sheng-doctor.sh+胶囊诊断 | ✅ 子集 / 🟡 | 缺「录制复现过程+一键导出脱敏日志包」；报障价值高。工作量 M；脱敏纪律必须先行（不带凭据/序列号） |
| 显示缩放设置（OPDDisplayScaleCore） | 无 | 🟡 | 同 #17 |
| 旋屏适配（OPDRotationWindowAdapter 73KB） | 无 | 🟡 | 同 #16；窗口/键盘/胶囊在横竖屏的锚点适配可借鉴（尺寸×0.855 后再锚边） |
| 人脸录入（OPDFaceEnrollCore/View） | 无（指纹路线） | 🔴 | 同 #4 |
| 热点设置页（OPDHotspotView） | 无 | 🟡 | 同 #19 |
| 音频设置（OPDAudioSettingsCore/View） | 无（系统设置） | 🟡 | 若我方 HAL 暴露可调项，可做大按钮音频页；否则不做空壳 |
| 调优页（OPDTuneCore/View） | 无 | 🔴 默认不做 | 同 #27，用户已撤销默认性能优化 |
| 更新页（OPDUpdateView/Store/StateCore） | esp-ota 脚本（无 GUI） | 🟡 | 同 #10，GUI 接我方 esp-ota，含试启动/promote/rollback 大白话状态 |
| 切系统核心（OPDSwitchCore） | switch-to-android | ✅ 等价（机制更适配 sheng） | OPPO 靠 efisp/SuperFb+`kern.opd2515_reboot_gbl`，sheng 无此物；我方 bootflag sysctl 优先+esp toml 兜底+OTA 拦截已是正确路线，不回退抄 OPPO |
| 首次引导 Onboarding（5 文件 ~145KB） | macos-first-setup.sh（脚本级） | 🟡 | 缺图形化首启引导（欢迎/权限/工具介绍）；对用户价值高，可做大字体版（×0.855）。工作量 M |
| 触控增强：选区手柄/选区菜单/全屏手柄（TouchEnhancements/ 12 文件） | 无 | 🟡 **重要缺失** | 纯触控选文字、长按菜单、全屏边缘手柄是平板用 macOS 的核心痛点；多为公开 AX/AppKit 可重写。工作量 L，建议分步：先选区菜单，后手柄 |
| ControlWidget 小组件（OPDTouchControlWidget+Reload） | 无 | 🟡 | 菜单栏/桌面小组件形态可借鉴；我方菜单栏工具已部分覆盖，优先级低 |
| 幕布锁/隐私幕（OPDCurtainCore/LockController） | 胶囊锁屏 | 🟡/🔴 | 「遮屏不锁机」概念可借鉴（大按钮遮罩+二次确认退出）；其与解锁机制耦合部分不适配。工作量 S–M，价值看需求 |
| 锁屏策略/解锁设置页（OPDLockScreenPolicyCore、OPDUnlockSettingsView 102KB） | 系统设置 | 🔴 | 与 authdb/自制解锁绑定，不适配 |
| Liquid Glass UI 库（OPDLiquidGlassUI 69KB）+ L10n | 我方各工具自绘大按钮 | ⚪ | 视觉风格参考即可；我方大字体高对比更适合用户，不追求玻璃拟态复刻 |
| 主窗口/弹窗/设置页框架（OPDMainWindow/Popover/SettingsViews） | 胶囊+各菜单栏工具分散 | 🟡 | 「一个控制中心聚合所有开关」对用户更友好；可把现有 7 工具+新开关聚合进胶囊展开页，而非新做大 app。工作量 M |

## 4. 反向对照：我方独有 / OPPO 无等价

- **clipboard-history、screenshot-ocr、lan-drop**：OPPO tablet 工具中无对应功能，我方领先，不需向 OPPO 对齐；后续只需与胶囊/键盘联动（如 OCR 结果进剪贴板历史、lan-drop 开关进胶囊）。
- **切系统 OTA 试启动拦截、esp toml 自动恢复**：OPPO 靠硬件槽位机制，我方软件纪律更贴合 sheng 现状。
- **状态小助手「读不到显 --、不崩」+ 剪贴板「仅内存/疑似密码不记」**：隐私与诚实展示纪律保留，借鉴 OPPO 功能时不引入其常驻记录默认项。

## 5. 缺失可适配清单（按收益/风险排序，均尺寸×0.855）

| 优先 | 项目 | 来源 | 工作量 | 前置探针/风险 |
|---|---|---|---|---|
| P1 | 焦点监控自动弹/收键盘 | TouchControl/Keyboard | M | AX 监听防死锁；与胶囊联动状态机 |
| P1 | 旋屏（四向）+ 触控坐标同步 | #16 + RotationAdapter | M | 先探 sheng 显示驱动旋转支持；不支持则停，不硬改 |
| P1 | 自动深睡策略层（保守默认、可关） | #25 opd-sleepd | M | 接我方 ShengSleep；与待机耗电/充电问题联调，不加未验证电源参数 |
| P1 | 触控选区菜单 → 选区手柄 | TouchEnhancements | M→L | AX 选区 API 在 UniXNU 上的可用性探针（#29 思路） |
| P2 | 显示缩放一键切换（字大/字小） | #17 | S–M | 实测 sheng 模式表 |
| P2 | 物理键盘 Fn/Esc 重映射 | #22 | S | 确认键盘盖键码 |
| P2 | 诊断录制+脱敏日志包导出；doctor --json | Diag/LogRecorder + #20 | M / S | 脱敏清单先行 |
| P2 | 更新 GUI（接 esp-ota）+ 控制中心聚合页 | #10 + UpdateView/Settings | M | 只接我方 esp-ota，不碰 efisp；试启动状态大白话 |
| P2 | 图形化首次引导 | Onboarding | M | 与 first-setup 脚本分工：脚本装、引导教 |
| P3 | 热点开关 | #19 | M | 先探 Wi-Fi AP 模式 |
| P3 | 笔 HUD（电量/连接态） | #7 | M | 笔驱动事件暴露 |
| P3 | QuickType 联想、幕布遮屏、开机音、色彩空间开关、跑分 OPDMark 子集、相机 CMIO 架构 | 各对应项 | S–L | 相机/跑分依赖驱动与精力，排最后 |

## 6. 不可适配清单（一句话原因）

- 面板专有：#1/#12 显示 override、#24 面板常量、#26 小屏调优——硬件不同，数值无效。
- 专有调音/标定：#2 OPDAudioX 引擎——Oplus 调音库不可移植。
- 生物识别与自制解锁：#4 OPDFace、#9 OPDUnlock、TouchControl 锁屏/人脸/解锁设置——authdb 与安全存储无依据，我方走指纹+系统锁屏。
- OPPO 启动/槽位机制：OPDSwitchCore 的 efisp/SuperFb、OPDUpdater 的槽位后端——sheng 无此硬件路径，我方已有等价纪律。
- 主动调参：#27 opd-tuned 调参面、TouchControl 调优页——用户已定「负优化」撤销，不默认加回。
- 系统镜像 workaround：#23——无同症状不预装。

## 7. 自检（3 轮）

- 第 1 轮（覆盖）：`ls /tmp/oppo/tools/tablet` = 30 条目，§2 表格 #1–#30 逐条对应，无遗漏、无合并吞条（色彩组 #11/#14/#15/#28 分列）；我方 7 工具在 §1 全列，键盘/胶囊/剪贴板/OCR/状态/切系统/lan-drop 与任务清单一致。✅
- 第 2 轮（判定一致性）：每条均有 ✅/🟡/🔴/⚪ 判定且与耦合证据一致（`kern.opd*`/efisp/authdb/面板专有 → 不可直接移植）；「已有等价」均指向真实存在文件（doctor、esp-ota、first-setup、HAL、指纹），未把空目录 `drivers/QcomCamera` 说成已实现相机。✅
- 第 3 轮（尺寸与安全）：0.855 = 294/344≈0.8547，锚点 132×64→113×55、25→21 与我方现代码一致；全程未执行 OPPO 脚本/二进制，未引用其操作指令；报告不含凭据/序列号。✅
