# 刷新率适配（144Hz → 本机 120Hz 锁定）

## 结论
- OPPO Pad Mini：8.8" OLED，60/90/120/144Hz DCS 热切，144 是那块面板的规格。
- 小米平板 6S Pro：12.4" NT36532E LCD，双 DSI，**面板上限 120Hz**。
- 144Hz 不能硬适配：要超 DSI 链路带宽和面板 TCON 时序，花屏、闪烁、烧屏风险，
  且 DSC PPS/porch 参数无原厂数据。不做面板超频。
- 本机已硬适配到上限：`board.toml` macOS 与 payload 两处 kernel_args 均
  `vsync=120 vsync-fixed=1`，内核直出按 120Hz 定帧，不降档、不漂移。

## 本次实现
1. 系统级默认 120Hz：`macos-first-setup.sh` 首次开机写
   `org.unixnu.sheng.refresh rate=120` 并读回校验；清 macOS Data 重装后
   first-boot 自动重跑，默认仍在。内核侧 vsync 锁定随构建走，不依赖用户设置。
2. 可切换 60/90/120：平板助手「刷新率」按钮循环切换，先用 CoreGraphics
   找同分辨率目标 Hz 的真实显示模式并切换；驱动只报单模式时记录偏好并
   明说面板仍固定 120Hz，不假装降档。命令行 `scripts/oppo-adapt/refresh.sh`。
3. doctor 报告当前刷新率偏好 + 系统显示模式，低于 120 时提示切回。
4. `refresh.sh 144` 明确拒绝并说明烧屏风险。

## 验证标准（真机）
- doctor 显示刷新率 120Hz；平板助手点刷新率能循环 120/90/60 并记住。
- 若系统显示模式只报 60Hz 而内核 vsync=120，以 disp_diag vblank 为准报上游，
  不改面板时序。
