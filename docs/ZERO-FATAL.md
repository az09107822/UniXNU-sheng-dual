# 致命问题清零审计（2027-01-01）

对象：仓库 main + deep-upload 叠加。残余四项逐项修复暂存 zero-upload/，未 commit。
自检见 docs/SELFCHECK-ZERO.txt（≥200 项逐项 PASS），esp-ota 另有假 esp 全流程模拟
（prepare→trial 拒绝重复→rollback→stable、陈旧锁拒绝、激活标记拒绝 promote）。

## AudioEQ 竞态（tools/audio-eq/AudioEQ.swift）
- 预设交换 ARC 竞态：主线程直接赋值 dsp、IOProc 直接读引用，可能 use-after-free。
  改 os_unfair_lock 保护引用，实时线程 trylock 更新独占缓存，失败用旧缓存。
- NaN/Inf 输入污染滤波状态后永远静音：输入消毒、非有限输出复位该滤波器、denormal flush。
- 拿不到自身进程对象仍建 tap 会反馈环：直接直通拒绝建 tap。
- apply() 重入（runModal/定时器）重复 start/stop：重入守卫 + 授权提示异步。
- 同设备采样率变化不重建：检测 rate 变化触发重建。超通道不污染包络。

## esp-ota 激活窗口（scripts/esp-ota/）
- 并发运行交错 rename 可留无 active EFI：mkdir 原子锁，崩溃留锁 fail-closed。
- rename 窗口断电无记录：激活标记 phase 写+sync 在 rename 前，boot-state 写后才清；
  prepare/promote 见标记拒绝，rollback 是恢复路径（含 prev 已换入的半完成恢复）。
- prepare 的 boot-state 写失败时 trial 已 live 无计数：保存旧 state，失败回滚 rename+state。
- 空/截断 SHA256SUMS 以前校验通过（验了个寂寞）：空清单、坏 sha、路径穿越一律拒绝；
  manifest 含符号链接。esp 路径尾斜杠/根目录/符号链接布局拒绝。

## install-windows 程序断言（scripts/install-windows.cmd）
- 以前 current-slot/product/esp 大小/sha256 靠人眼看：全部改程序断言，不符即停。
  slot=a、product=sheng、unixnu 分区≥根镜像、esp 约 2GiB 且≠unixnu/userdata、
  /mnt/esp 挂载源核对、暂存 toml timeout≥20/MieJianguo/安卓/Fastboot 入口、
  toml+kernel 读回 sha256 程序比对、预期/实际 sha 64 位格式、多设备拒绝。
- 交换不再先删 EFI.prev-run（已有 prev 直接停，保留回滚），交换失败尝试还原。

## package workflow 口径统一（package.yml / package-boot-modes.yml / multiboot.yml）
- 账号统一 miejianguo 免密码（以前 package 默认 password）：build tools + patch-core-seed
  注入与 multiboot 相同，强制空密码。
- 指纹链统一：extract TA 前置 + UNIXNU_REQUIRE_FINGERPRINT_TA=1 + 打包后 addon 内
  keymint/fpcsheng sha256 验证（以前 package 可能静默缺 TA，录入 rc=5）。
- 种子缓存统一 v7 + hash 全部 seed 影响文件；失败不再 always() 存坏种子/备份坏种子，
  只在 package+指纹验证成功后存。静默 00000001 种子拒绝（序列号会变）。
- 默认值对齐本机：16gb、dual、821、menu 30（以前 5 秒来不及选 Initialize）；
  cancel-in-progress 改 false 不取消交付构建。
- multiboot：seed_epoch 输入持久化新种子（force 只跳过 restore，缓存不可变，
  以前 force 进 key 导致切回 normal 又换种子）；macos 构建恒 build tools+注入 seed，
  include_tools=false 不再让免密码 seed 补丁缺失而构建必红/无工具。

## 残余（如实，非致命）
- Swift 需 CI 编译；AudioEQ 真机听感/授权、指纹录入、PD 电压、第二开机需真机。
- package 产物保留 1 天（大镜像配额；交付路径 multiboot esp/uefi/tools 30 天不变），
  种子备份 1 天（敏感，不延长公开暴露）。
- esp-ota 陈旧锁/标记需人工确认后清理（故意 fail-closed）。
