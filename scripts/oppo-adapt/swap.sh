#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# swap（硬盘当内存）开关/状态（sheng，16GB 内存/约900GiB可用，动态上限 32GiB）。
# macOS 的 swap 由系统 dynamic_pager 自动管理：内存不够时在
# /private/var/vm（或 /System/Volumes/VM 卷）建 swapfile，用完自动回收。
# 不要手动 dd 造假 swapfile，内核不会用；不要删正在用的 swapfile。
# 用法：swap.sh [status|enable|disable]，默认 status。
# 安全：只动 macOS 自己的 Data/VM 卷，绝不碰安卓 userdata 分区；
# 磁盘剩余不足 64GiB 时拒绝启用（32GiB上限+32GiB保留，防爆盘）；上限只是建议值记录，
# 真正大小由内核按压力动态增减，16GB 内存典型用量 0-2GiB。
set -u
CMD=${1:-status}
CAP_GIB=${SHENG_SWAP_CAP_GIB:-32}
MIN_FREE_GIB=64
DOMAIN=org.unixnu.sheng.swap
PLIST=/System/Library/LaunchDaemons/com.apple.dynamic_pager.plist

swap_usage() { sysctl -n vm.swapusage 2>/dev/null || echo "total = 0.00M  used = 0.00M  free = 0.00M"; }
swap_total_mb() { swap_usage | sed -n 's/.*total = \([0-9.]*\)M.*/\1/p' | cut -d. -f1; }
free_gib() { df -g /System/Volumes/Data 2>/dev/null | awk 'NR==2{print $4}' || df -g / | awk 'NR==2{print $4}'; }
pager_running() { pgrep -x dynamic_pager >/dev/null 2>&1; }

status() {
  echo "swap 用量：$(swap_usage)"
  if pager_running; then echo "dynamic_pager：运行中"; else echo "dynamic_pager：没运行"; fi
  if [ -d /System/Volumes/VM ]; then echo "VM 卷：有（/System/Volumes/VM）"; else echo "VM 卷：没有（swapfile 可能落在 /private/var/vm）"; fi
  ls -lh /private/var/vm/swapfile* /System/Volumes/VM/swapfile* 2>/dev/null || echo "swapfile：暂无（内存够时没有是正常的）"
  echo "磁盘剩余：约 $(free_gib) GiB；推荐动态上限：${CAP_GIB}GiB（按需增长不预占，约900GiB磁盘充足）"
  _t=$(swap_total_mb); _t=${_t:-0}
  case "$_t" in *[!0-9]*) _t=0;; esac
  if [ "$_t" -gt 0 ]; then echo "结论：swap 已启用 ✅"; else echo "结论：swap 还没启用（total=0），运行 swap.sh enable 开启"; fi
}

enable() {
  _free=$(free_gib); _free=${_free:-0}
  case "$_free" in *[!0-9]*) _free=0;; esac
  if [ "$_free" -lt "$MIN_FREE_GIB" ]; then
    echo "⚠️ 磁盘只剩约 ${_free}GiB（少于 ${MIN_FREE_GIB}GiB），拒绝启用 swap 防爆盘。先清理空间。" >&2
    exit 1
  fi
  defaults write "$DOMAIN" enabled -bool true
  defaults write "$DOMAIN" cap_gib -int "$CAP_GIB"
  # 读回校验
  [ "$(defaults read "$DOMAIN" enabled 2>/dev/null)" = "1" ] || { echo "⚠️ swap 开关没写上" >&2; exit 1; }
  [ "$(defaults read "$DOMAIN" cap_gib 2>/dev/null)" = "$CAP_GIB" ] || { echo "⚠️ swap 上限没写上" >&2; exit 1; }
  if [ ! -f "$PLIST" ]; then
    echo "⚠️ 系统里找不到 dynamic_pager 服务（$PLIST），这版系统可能没带 swap 服务，无法开启。" >&2
    exit 1
  fi
  # miejianguo 免密码账号有 sudo NOPASSWD；sudo -n 失败不卡住等密码
  sudo -n launchctl enable system/com.apple.dynamic_pager 2>/dev/null || true
  sudo -n launchctl bootstrap system "$PLIST" 2>/dev/null || \
    sudo -n launchctl load -w "$PLIST" 2>/dev/null || true
  sudo -n mkdir -p /private/var/vm 2>/dev/null || true
  sleep 2
  status
  _t=$(swap_total_mb); _t=${_t:-0}
  case "$_t" in *[!0-9]*) _t=0;; esac
  if [ "$_t" -eq 0 ] && ! pager_running; then
    echo "⚠️ dynamic_pager 没起来：可能缺 VM 卷或内核 swap 未开。重启后再看 doctor；仍为 0 需上游内核/种子补 VM 卷。" >&2
    exit 1
  fi
  echo "swap 已开启（动态管理，内存不够才写盘；重启后仍生效）。"
}

disable() {
  defaults write "$DOMAIN" enabled -bool false
  sudo -n launchctl bootout system/com.apple.dynamic_pager 2>/dev/null || \
    sudo -n launchctl unload -w "$PLIST" 2>/dev/null || true
  echo "swap 已关闭（重启后彻底生效；不推荐关，内存满时应用会被系统杀掉）。"
  status
}

case "$CMD" in
  status) status ;;
  enable) enable ;;
  disable) disable ;;
  *) echo "用法：swap.sh [status|enable|disable]" >&2; exit 2 ;;
esac
