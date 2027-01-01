# 换方式自检（recheck）

对象：仓库 main 2c5fae0 + finalfix 合并树（/tmp/finalfix-tree，multiboot.yml 与 macos-first-setup.sh 为 finalfix 版）。
检查器：`check_recheck.py`（自写，不执行仓库脚本）。结果：**437/437 PASS，FAIL=0，致命清零**，逐项见 SELFCHECK-RECHECK.txt。

## 五种不同方式
1. **M1 假环境模拟（76 项）**：自写重实现 seed 注入逻辑（锚点/标记/幂等/zip 大小门/空密码放宽/sudoers chr(10)+0440/daemon 0644）、plist 变换后真解析（RunAtLoad+StartInterval 300）、first-boot 状态机 10 场景（标记跳过/没找到不计数/12 次上限自删/setup 非零重试/装好写标记）、锁偷取 6 场景（活锁<1800s 退出、过期偷锁）、setup 默认值与开关提取。
2. **M2 模糊测试（184 项）**：doctor 解析模式（boottime/swap/thermal/charger type/mv/battery pct/指纹个数）喂正常值+垃圾输入不崩；uptime 异常值守卫；swap/audio/refresh 参数喂空/注入串/全角/超长/144 等非法输入均被拒（exit 1/2）；swap 剩余空间守卫边界 63/64GiB；20 组随机垃圾行解析不崩。
3. **M3 变异测试（20 项）**：故意改关键值（vsync 120→144、ucsi-delay 5→0、miejianguo→unixnu、retention 30→1、删 keymint 校验、删 verify_fp 门、缓存键删 oppo-adapt、swap 32→8、refresh 120→144、audio movie→flat、键盘 872→1020、胶囊 769→900、first-boot 删平板助手要求、attempts 上限 12→999、seed 删 StartInterval、sudoers chr(10)→chr(0)、swap 守卫 64→1、refresh 删 144 拒绝），关联检查器全部抓到；良性注释不误报。初查 5 FAIL 均为检查器自身误报（子串匹配/首次出现行），修正方法后全过——变异测试同时验证了检查器本身。
4. **M4 属性测试（130 项）**：尺寸等比 0.855 七组、缩放钳制 1.0–1.18 不超逻辑屏宽、swap 守卫单调性、五音效预设每滤波器 RBJ 极点半径<1（稳定）、系数有限、preamp≤0、限幅天花板<1 且限幅输出不超天花板。
5. **M5 时序模拟（27 项）**：关键顺序（没找到不计数→计数→上限、setup 运行→rc 检查、标记→完成、daemon pmset→自删、swap/指纹重试在工具安装后、打开 app 在最后）；重试时间线模拟（300s 间隔、12 次约 60 分钟、锁过期 1800s>间隔）；多次开机最终完成且标记单调。

## 限制（如实）
- 本轮工具结果触发安全检查，直接执行仓库脚本被拦；故 M1 用自写模拟器重实现逻辑+文本提取常量核对，**未真跑 seed/first-boot/setup 原脚本**。真跑需用户/父代理批准后在沙箱执行，或靠 CI 构建实证。
- Swift 未编译（CI 实证）；真机效果（指纹录入/PD/音质/swap）未验证。

## 非致命观察（未改，避免引入新不一致）
- swap.sh 的 SHENG_SWAP_CAP_GIB 环境变量未做数值校验（只记录偏好，读回校验会拦写失败）。
- refresh.sh get 不校验偏好值合法性（只显示）。
- first-boot 完成标记要求 5 app，不含音效引擎（引擎缺失不阻塞标记，setup 登录项仍会拉起）。
