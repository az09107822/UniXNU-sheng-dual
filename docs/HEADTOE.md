# 从头到脚兼容性检查（2027-01-01）

对象：仓库 main 最新（fb163cd）+ 本暂存修复。检查器 `docs/check_headtoe.py` 只读文本、不运行仓库代码。

## 覆盖
- 硬件：SM8550/16K 页/120Hz 上限不超频/PD ucsi-delay/指纹/aks 苹果账号修复（mac 段 aks-keybag=0，aks-sls=3 只在 iPadOS 默认段）
- 软件：first-setup 时区/无障碍/Dock/swap/优化、first-boot 工具、doctor PD/Dock
- 安卓：HyperOS 分区互不碰、OTA 提醒、指纹各录、120W、时间同步、esp 共享 <4GB、不能兼容如实
- mac：miejianguo 免密码、Initialize 30 秒、esp by-name 约2GiB 不格式化、slot a/product=sheng、sha256、产物保留 30 天
- 工具：9 个工具目录、Swift 括号平衡、键盘 785/胶囊 769、oppo-adapt 脚本齐
- 连接器：一键远程开放版 openremote、各自自己的 Tailscale/GitHub 账号、默认关、随机密码只显示一次、USB 串口如实报告
- 构建：multiboot 默认 macos-26/16gb/821/menu30/unixnu、保留 30 天、无 write-all
- 语法：Python/TOML/JSON 解析（文本级）

## 本轮抓到并修复（暂存）
1. README 键盘尺寸过期：872→785、变大步进 1.08 不回旧尺寸。
2. docs/build-and-flash.md 危险过期：esp 来源写错（userdata→unixnu 尾部、只用 by-name/esp）、menu_timeout 默认 5→30、账号 unixnu/password→miejianguo 免密码、删 boot_b 引导（本机只刷 boot_a）。

## 残余如实
Swift 需 CI 编译；真机 PD 电压/指纹录入/SSH 真连/USB 串口设备名/第二开机需真机验证，未宣称已验证。
