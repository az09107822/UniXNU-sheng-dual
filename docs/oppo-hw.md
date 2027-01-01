# OPPO Pad Mini (OPD2515/SM8845P) 硬件功能 vs 小米平板 6S Pro (sheng/SM8550) 盘点

> 来源：`/tmp/oppo`（README.md 硬件总览表、docs/FEATURES_SHOWCASE.md、docs/FAQ_AND_RECOVERY.md、docs/HARDWARE_REFERENCE.md、docs/DISPLAY_CALIBRATION.md、CHANGELOG.md）vs `/tmp/ours`（README.zh-CN.md 状态表、board.toml、porting.toml、docs/PD-CHARGE.md、package/ 源码）。
> 判定：✅已有（等效或更强）｜🔧缺失/弱，可适配（同类硬件/协议通道存在，需移植实现）｜⛔芯片/硬件不可适配（面板/协议/寄存器不同，照抄会坏或无意义）。
> 注意：两仓均为 macOS 27.3 (26C5035r) 原生移植；"已有"指仓库声称实机可用，不等于本机已验证。

| # | 项目 | OPPO (SM8845P) | 小米 6S Pro (SM8550) 现状 | 判定 | 说明/适配路径 |
|---|---|---|---|---|---|
| 1 | CPU | 8核 Oryon 最高3.80GHz，SCMI调频，PSCI C4空闲/SS3睡眠，ARMv8 AES/PMULL/SHA，TSENS 49路 | SM8550 8核，16K/4K混合页，Edge调度，DVFS(cpufreq=4)，DDR BCM，温控 | ✅已有；性能⛔ | 功能等效；Oryon性能/SCMI寄存器/TSENS路数不可移植。加密ISA两边均有（ours corecrypto） |
| 2 | GPU | Adreno 829 (gen80900)，NativeAdrenoMetal，17档DCVS 195–1225MHz，GMU IFPC 0.3ms，稳120Hz | Adreno 740 NativeMetal，DCVS，LLCC，DPU9四层直出UBWC4.0 | ✅已有；性能⛔ | 驱动栈同源(UniXNU)；829的DCVS档位/IFPC时序/gen80900固件不可抄，只能借优化思路(IOSurface缓存等) |
| 3 | 屏/刷新率 | BOE XN254 8.8" 1680×2520 OLED，60/90/120/144Hz DCS热切，Retina HiDPI | NT36532E(TIANMA) 3048×2032 LCD，双DSI 120Hz，`vsync=120 vsync-fixed=1`固定 | 144Hz⛔；60/90降档🔧 | LCD面板上限120Hz，144不可达；但OPPO四档热切思路可适配做60/90省电档（需NT36532 timing/DSC PPS重配，仓库未实现） |
| 4 | 亮度 | OLED原生亮度滑块，HBM高亮（仅串口`dpu hbm`），息屏DCS 0x28/0x10+5-lane ULPS 539mW，TrueTone开关（实际不变色） | KTZ8866双背光驱动，DBV 100–2047对应约1.355–500nits，ALS自动亮度，滑块已有 | 滑块/ALS✅；HBM/ULPS/AOD⛔ | LCD背光上限约500nits无HBM；OLED自发光息屏/ULPS/AOD(仓内Opd2515Aod)对LCD无意义（背光常亮耗电）。TrueTone两边均未真实现，可借ALS做色温🔧 |
| 5 | P3色域 | 原生约112% DCI-P3，Display P3持久化，QDCM提取生成ICC校色（可选） | `artwork-display-gamut=sRGB`，无P3/ICC发布 | 🔧缺失可适配 | 可适配发布P3/ICC描述文件，但必须先实测NT36532E面板色域；XN254的QDCM数据/112%数值⛔不可抄。未测前不能宣称P3 |
| 6 | 旋屏 | ADSP 6轴IMU(icm456xx)四向0/90/180/270自动旋屏，触控矩阵+音量键方向联动，旋转HUD | 无IMU接入（仅键盘盖加速度计编解码Wn8030、ALS、霍尔合盖） | 🔧缺失可适配 | ours已有ADSP SSC通道（als=2，QMI/SNS+FastRPC+TFTP sensorspd），可扩展订阅IMU；难点DPU9旋转直出+触控坐标变换。12.4"横屏为主，竖屏收益小于8.8" |
| 7 | 触控手势 | Goodix GT9966 5点直触，`_isTouchScreen=1` 36pt热区；虚拟触控板模式解锁系统设置11项手势，四指双击直触↔触控板热切 | Novatek SPI触控，防误触，唤醒恢复；磁吸键盘盖物理触控板(Wn8030 MTCompactV7)；porting记录App Switcher手势曾失败 | 物理触控板✅；直触手势🔧 | 把内屏触控暴露为触控板HID身份、四指双击切换是纯HID层可适配；GT9966的HBP/SPI细节⛔不可抄。ours触控点数仓库未明示 |
| 8 | 笔 | OPPO Pencil 3：Stylus HID压感(>4095)/倾斜/防误触/笔优先，MT5806磁吸无线充(100%停/80%回)，BLE电量/双击侧键HUD | 笔帧被丢弃（TouchProbe：stylus帧type 0x1d never fed to touch core），无笔HID/笔充 | 笔HID🔧；磁吸充⛔/待核 | Novatek已收到笔帧，解析0x1d做压感/倾斜HID可适配（小米笔协议与Pencil 3不同，参数不可抄）；磁吸无线充是OPPO专属硬件(MT5806)，ours无对应驱动，硬件有无须先核 |
| 9 | WiFi/AirDrop | WCN7750 2.4/5GHz 38信道含全DFS，HE80/HE160，WPA3-SAE H2E+PMF，CoreLocation定位，WPSS自恢复，AWDL原生AirDrop双向，WPA2个人热点(单独工具)，iPhone Instant Hotspot | WCN7850 2.4/5GHz，AWDL，AirDrop仅所有人，WPA3-SAE能力位已有(WifiScan)，USB有线网卡 | 核心✅；热点/定位🔧 | AirDrop/WPA3已有；HE160/DFS信道/CoreLocation/个人热点仓库未明示，属可适配/待核。6GHz两仓均未实现（仓库口径） |
| 10 | 蓝牙/音频 | WCN7750 BT：A2DP AAC+HFP 16kHz mSBC片上转码通话麦；双TFA9866扬声器+WCD9378麦 | WCN7850 BT音频+HID，AirPods Pro A2DP实测；HFP/SCO未测(porting limits明示)；8扬声器CS35L43 Dolby HAL+4麦SoundWire | 扬声器/麦✅更强；HFP🔧 | HFP/mSBC是ours明确未测项，可适配但WCN7750的转码寄存器(0x0428→0x043D)⛔不可抄WCN7850。AAC编码待核 |
| 11 | 传感器 | ADSP SSC：IMU+屏下tcs3720 ALS+霍尔bu52053nvx合盖+3轴地磁 | QMI/SNS ALS自动亮度，霍尔合盖，FPC1020原生Touch ID，温控 | ALS/霍尔✅；IMU/地磁🔧；TouchID ours独有 | IMU/地磁同第6行走ADSP SSC扩展；OPPO无指纹（用PIN/九宫格锁屏替代），ours Touch ID更强 |
| 12 | 电池/快充 | PMIC-GLINK遥测，SuperVOOC v5 67W+第三方PD PPS双SC8547D电荷泵/Fixed 9V12V回退，80%护电上限，PMK8550 RTC | 双电量计，PD/MiPPS，官方温控+旁路，充电上限sysctl，Pogo协同；但PD-CHARGE记录原装120W直连仍CDP(4.88V/828mA,auth=0)，ucsi-delay=5未真机验证 | 遥测/限充✅；快充🔧待修；SuperVOOC⛔ | SuperVOOC协议/电荷泵与小米HyperCharge/MiPPS完全不同，ours文档明示不抄（烧口风险）。ours当务之急是修PD协商时序而非借OPPO快充；PPS双泵思路仅概念参考 |
| 13 | UFS | UFS 4.0 QD=16中断并发，73648 IOPS/1079MB/s，306GiB持久Data，ROSV共享空间 | 原生UFS根分区，持久APFS Data（仓库未标UFS代际/性能数字） | ✅已有；性能优化🔧 | QD并发/中断思路可借；OPPO的CB0/SPI265/UTRL地址⛔不可抄。ours缺公开性能基线，无法直接比数字 |
| 14 | USB/DP | DWC3 xHCI+QMP DP Alt-Mode HBR3，默认2560×1440@60，wide模式3840×2160@60(双mixer)，DP音频，USB声卡，有源坞边充边用，无源OTG 5V开关(10分钟自关) | DWC3 Device+xHCI Host/OTG，UCSI/PS5169，DP Alt-Mode DPU9热插拔；代码注单LM≤2560宽/~300MHz pclk，模式上限3840×2160 | 核心✅；4K60/DP音频/OTG开关🔧待核 | 两边均无Thunderbolt/DSC（OPPO明示）。ours 4K需双mixer拼接同OPPO wide思路可适配；DP音频/OTG 5V策略仓库未明示 |
| 15 | 摄像头/手电 | SC1320CS 13MP后+SC820CS 8MP前，RAW10 30fps，CMIOExtension双摄(QuickTime/WebRTC)，PM8550后置手电4档调光 | S5KJN1后+OV32D40前，Virtual UVC 1.1 1280×720@30（需cam=1），Photo Booth实测；仅前置绿色隐私LED，无手电 | 双摄✅等效；手电🔧；分辨率🔧 | UVC与CMIO等效可用；手电需核ours后置闪光LED硬件与PMIC通路后适配（OPPO PM8550 Torch参数不可直接抄）；720p以上分辨率可适配 |
| 16 | 深睡 | PSCI SS3+CL5，opd-sleepd息屏约10s自动深睡(音乐/下载/USB时不睡)，电源键/双击/插电唤醒；宣称<800mW，FAQ实测持续息屏1291–1550mW，面板短时539mW | 息屏待机+合盖/电源键休眠唤醒+核级PSCI wait(0x40000004)；`sleep-disabled=1`；簇级0x41000044合盖唤醒曾fastboot复位；已知待机耗电/充电慢 | 🔧可适配(高风险)；参数⛔ | sleepd策略层(何时睡/唤醒源/投票)可借；SS3/CL5状态编码与SM8550不同且ours簇级深睡已证会复位，绝不可照抄。ours是显示待机非真深睡，这是待机耗电主因 |

## 结论汇总

- **已有/更强**：CPU/GPU功能、亮度滑块+ALS、物理触控板、WiFi/AirDrop/WPA3、8扬声器+4麦、ALS/霍尔/Touch ID、电池遥测+限充、UFS根、USB/DP核心、双摄。
- **缺失可适配（按收益/风险排序）**：①直触触控板11手势+热区（纯HID）②P3/ICC发布（先测色域）③笔HID（解析已收到的0x1d笔帧）④IMU旋屏+地磁（复用ALS的ADSP SSC通道）⑤HFP通话麦 ⑥60/90Hz省电档 ⑦手电 ⑧个人热点/CoreLocation/DP音频/4K60 ⑨深睡策略层（高风险，最后做）。
- **芯片/硬件不可适配**：144Hz（LCD上限120）、OLED HBM/ULPS/AOD、SuperVOOC 67W（协议/电荷泵不同）、Pencil 3磁吸充(MT5806)、Adreno 829/Oryon性能与寄存器、GT9966/WCN7750/SC8547D等专属芯片参数、SS3/CL5状态编码。
- **ours独有优势**：12.4" 3048×2032大屏、8扬声器、Touch ID、磁吸键盘盖+Pogo、双电量计、16GB/1TB规格。
- **ours当前最痛**（与OPPO无关）：PD快充协商掉CDP、待机耗电（无真深睡）、Dock动画卡——前两项恰是OPPO已解决但解法不可直抄的。

## 自检记录（3轮）

- 第1轮（覆盖）：任务清单16项（CPU/GPU/屏144Hz/亮度/P3/旋屏/触控手势/笔/WiFi AirDrop/蓝牙音频/传感器/电池快充/UFS/USB DP/摄像头手电/深睡）逐项有行，无遗漏；每行含OPPO现状、ours现状、判定三要素。
- 第2轮（证据）：关键数字回查原文——OPPO 3.80GHz/144Hz/112%P3/539mW/67W/73648 IOPS/1291–1550mW均出自README/FAQ/FEATURES；ours 3048×2032(NT36532E DSC输入)、500nits(KTZ8866 DBV表)、vsync-fixed=1(board.toml)、笔帧丢弃(TouchProbe.cpp)、HFP未测(porting.toml limits)、CDP 4.88V/828mA(PD-CHARGE.md)、sleep-disabled=1/0x40000004(porting.toml)均有出处。仓库未明示项（ours触控点数/UFS代际/HE160/DP音频/手电硬件）已标"未明示/待核"，未用外部规格填充。
- 第3轮（判定一致性）：⛔仅用于面板/协议/专属芯片层（144Hz、OLED特性、SuperVOOC、磁吸充、寄存器/状态编码）；同通道可扩展项（ADSP SSC加IMU、HID身份切换、笔帧解析、ICC发布）判🔧并注明前置核查；✅项均有ours README状态表或实测记录支撑，未把OPPO宣称值当ours已达。深睡OPPO宣称<800mW与FAQ实测1291–1550mW并列呈现，未只取好听数字。
