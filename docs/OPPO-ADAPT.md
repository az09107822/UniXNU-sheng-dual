# OPPO Pad Mini 功能全量适配对照（小米平板 6S Pro / SM8550）

来源：GuangYiDing/OPPO-Pad-Mini-macOS-Release（BSD-2-Clause-Patent，保留署名；
思路借鉴、代码重写，未复制其代码/固件/面板参数）。
OPPO：SM8845P 骁龙8Gen5、8.8" 2520x1680 OLED 144Hz、344ppi。
小米：SM8550 骁龙8Gen2、12.4" 3048x2032 LCD 120Hz、294ppi、逻辑1524x1016pt。
尺寸系数 294/344=0.855。

详细盘点见 oppo-hw.md（硬件16项）、oppo-sw.md（软件30工具+21子功能）、
oppo-sys.md（系统修改）。

## 已有等价（不重复抄）
虚拟键盘+中文、控制胶囊、切系统、doctor体检、esp-ota双槽、状态监控、
剪贴板历史/截图OCR/lan-drop（我方独有）、WiFi/AirDrop/WPA3、8扬声器+4麦、
ALS自动亮度/霍尔/Touch ID、电池遥测+充电上限、USB DP、双摄UVC、UFS根。

## 本次新适配（平板助手.app + scripts/oppo-adapt/）
焦点自动弹键盘、四向旋转入口、显示缩放、幕布遮屏、充电提示音、个人热点
（随机密码）、选区工具条、笔状态、色彩检查、息屏策略、诊断日志包、
首次引导、Fn/Esc核对、Library物化检查、early兜底拉起、小屏调优(可选关)。

## 不可适配（芯片/硬件/闭源，写明原因）
- 144Hz/HBM/ULPS息屏539mW/AOD：小米LCD上限120Hz、无OLED特性。
- SuperVOOC 67W：与小米MiPPS/HyperCharge协议/电荷泵不同，抄了烧口风险。
- Pencil3磁吸无线充MT5806、GT9966/WCN7750/SC8547D参数：硬件不存在。
- SS3深睡编码：小米簇级PSCI已证复位，现核级wait+显示待机。
- OPDAudioX调音、OPDFace/OPDUnlock authdb解锁：专有/我方指纹+系统锁屏。
- opd-tuned主动调参数值(SM8845频率)：用户已撤销负优化，不抄。
- 面板override/P3 QDCM：OPPO OLED专属，小米须实测色域。
- Iris4 AV1硬解参数、Adreno829驱动：GPU/视频芯片不同代。
- 内屏触控板11手势/笔压感/IMU旋屏：纯软件层做不了，需内核HID/SSC接口，
  已在平板助手里留入口与状态检测，内核落地后接上。
