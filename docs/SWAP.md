# swap（硬盘当内存）

## 现状
诊断报告（2027-01-01 run12）：`swap: total = 0.00M used = 0.00M`，即 swap 没启用。
16GB 内存、可用约 4GiB、内存压力等级 1，当时不卡在内存；但内存满时没有 swap
兜底，系统只能杀应用（jetsam）。

## 各项目推荐/实现
- **macOS 官方**：swap 由 `dynamic_pager` 服务动态管理，内存压缩先行，
  压缩池满才写 `/private/var/vm/swapfile*`（现代系统在 `/System/Volumes/VM` 卷），
  按需增减、重启清零。16GB 内存典型 swap 用量 0–2GiB。
- **OPPO Pad Mini**：内核有 jetsam/swap 策略补丁（门控 `vm_swap_high_pct`，
  上游 UniXNU cherry-pick 组 0028）；12GB 内存机型更依赖 swap 兜底。
  该门控是内核参数，未验证前不乱加到 board.toml。
- **SD8E / Puar**：无公开的固定 swap 大小推荐，均走 macOS 动态 swap。
- **UniXNU 官方**：未见固定 swap 分区要求；swapfile 在 macOS Data/VM 卷内，
  不需要单独分区，更不能写安卓 userdata 分区。

## 本机方案（16GB 内存 / 1TB 存储）
- 系统级默认开：`macos-first-setup.sh` 写偏好并调用 `swap.sh enable`，
  清 macOS Data 重装后 first-boot 重跑仍开启。
- 动态上限 **32GiB**（用户约900GiB可用、磁盘充足）记录在偏好；真正大小内核动态管理、
  按需增长不预占、不预分配大文件、不 dd 造假 swapfile（内核不会用）。
- 安全：磁盘剩余 <64GiB（32上限+32保留）拒绝启用防爆盘；只动 macOS 卷，不碰 userdata；
  不手动删正在用的 swapfile。
- 手动：`sh ~/sheng-tools/oppo-adapt/swap.sh [status|enable|disable]`。
- doctor 报告 swap 总量/用量、dynamic_pager、VM 卷、偏好；total=0 时提示开启。

## SSD/UFS 磨损说明
swap 是写盘，长期大量 swap 会增加 UFS 写入量。16GB 内存正常使用 swap 很少
触发（先内存压缩），磨损可忽略；若 doctor 显示 swap 用量长期 >1GiB，
说明内存不够用，应关应用而不是关 swap。关 swap 不省寿命反而易被杀应用。

## 真机验证标准
重启后 doctor：swap total > 0 或 dynamic_pager running；开多个大应用后
used 上升、关掉后回落。若 total 仍为 0 且 dynamic_pager 没运行，
说明种子缺 VM 卷或内核 swap 未开，需上游/种子层补，不假装已生效。
