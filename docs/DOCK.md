# Dock 优化（安全版）

用户决定：顶一下各项目的 Dock 优化。默认开，可开关，可恢复，不负优化。

## 各项目方案对照

| 项目 | Dock 方案 | 本机采用 |
|---|---|---|
| UniXNU 官方 #357/#366 | 放大卡顿根因是显示驱动光标快路径缺失（76.5% 全量重编），官方 workaround：关放大 | ✅ 关 magnification |
| OPPO Pad Mini smallscreen | tilesize=48 | ✅ 图标 48 |
| SD8E / Puar | 无 Dock 专项（频率/代理类） | 不抄 |
| 旧负优化 | 动画时长/性能参数 | ❌ 不加（已撤销） |

## 实现 `scripts/oppo-adapt/dock.sh [status|apply|revert|toggle]`

- apply：先备份原值（只备份一次）→ 关放大、tilesize/largesize=48、关打开弹跳、关最近使用、最小化 scale → 重启 Dock → 读回校验，失败退出码 1
- revert：按备份精确还原，unset 的删键
- toggle：平板助手「Dock优化」按钮调用
- first-setup 默认 apply 同等写入（不依赖工具包），清数据重装也在
- doctor 报告 dock applied/magnification/tilesize

## 边界

根因在驱动，关放大是缓解不是修好；驱动光标快路径落地后可在平板助手关掉优化恢复放大。真机验证：滑 Dock 不卡、平板助手开关有效、revert 还原。
