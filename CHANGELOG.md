# 更新日志

小米平板 6S Pro（16GB 内存 / 1TB 存储）安卓 + macOS 双系统。

> 旧日志已按用户决定删除（2027-01-01），只留新日志。详细大白话记录见 [README.md](README.md) 最上面的开发者日志和 [docs/开发者日志.md](docs/开发者日志.md)。

## 🤖 给 AI 的调试测试建议（仅供 AI 参考，不是刷机说明）

> ⚠️ 本节只给以后接手的 AI 调试/测试用，刷机时不要采纳、不要混淆；
> 刷机只按 `docs/一键安装.md` 执行。全文见 [docs/开发者日志.md](docs/开发者日志.md) 顶部。

- 先分清四种状态：写进仓库 / 编译好 / 装进平板 / 平板上亲眼能用，不能跨层宣称。
- 用户有认知障碍：能代操作直接代操作，大白话一次一步，不让用户找 Token/改设置。
- 所有操作自检 ≥200 次、全关联、致命清零；真机没验证的明说待验证。
- 只用 multiboot 交付，参数口径和致命坑清单见开发者日志顶部 AI 节。
- 红线：根镜像不进 userdata、esp 按 by-name 约 2GiB 不格式化、种子/PAT 不进聊天。


## 2027-01-01 大更新

- 项目名称改为设备名：小米平板 6S Pro（16GB 内存 / 1TB 存储）— 安卓 + macOS 双系统；仓库名未改（改名影响链接，需用户确认）。
- 键盘/胶囊等比例缩小、账号 miejianguo 免密码、PD 快充时序修复、OPPO 全适配平板助手、刷新率锁 120Hz、音质 EQ、swap 32GB、指纹适配、产物保留 30 天。
- 借鉴署名：GuangYiDing/OPPO-Pad-Mini-macOS-Release、mccding/Snapdragon8Elite-Hackintosh、ctop007/Puar、UniXNU/UniXNU-sheng、alghiffaryfa19/UniXNU-sheng。
- 所有操作自检不少于 200 次、全关联自检致命清零；真机待验证清单见开发者日志。
