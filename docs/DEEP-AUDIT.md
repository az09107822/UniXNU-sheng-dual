# 深度全代码关联审计（2027-01-01）

对象：仓库 main 5deeaae，896 文件。三切片审计 96+122+113 项 + 自有检查器 421 项（Python 275 文件语法、JSON/YAML/TOML、Swift 括号、危险命令、密钥扫描），合计 752 项。

## 已修复暂存（deep-upload/）
- multiboot 默认参数改本机值：macos-26/16gb/821/menu30，默认 dispatch 不再自相矛盾；ESP timeout≥20 只在 init_data 时要求；新增 force_new_seed 开关，种子缓存键含 core ref。
- 平板助手 run() 管道死锁：先读后等（ioreg 大输出不再挂死）。
- Dock 重跑打架：只在本次新应用时校验数值，用户改 Dock 不再 setup 失败。
- first-boot 锁：活进程永不偷锁。
- 工具安装原子化：临时目录校验后交换，失败旧工具保留。
- patch-core-seed：tools zip 完整性+8 app 校验、plist 路径替换命中校验。
- prepare-macos-install：种子过小/损坏直接报错，不当有效种子。
- README/开发者日志/REPO-INDEPENDENT 旧仓库名更新为设备名。

## 残余（需后续/真机）
- 其余 workflow（package 等）指纹链与账号口径未统一：只用 multiboot 构建交付。
- AudioEQ DSP 竞态、esp-ota 激活窗口：需真机验证后改。
- install-windows.cmd 人工核对改程序断言、README Setup 旧节隔离：下轮。
- Swift 需 CI 编译；指纹录入/PD 电压/第二开机需真机。
