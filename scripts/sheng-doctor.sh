#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# sheng-doctor：一键只读诊断（在 macOS 里运行）
# 用法：sh sheng-doctor.sh
# 只读取系统状态，不修改任何设置。运行完会生成一个报告文件，
# 把报告发给帮你的人，就能判断平板为什么卡。
# 思路借鉴 OPPO-Pad-Mini-macOS-Release 的只读诊断采集
# （GuangYiDing，BSD-2-Clause-Patent）与 Snapdragon8Elite-Hackintosh
# 的 doctor.sh（mccding，MIT），采集项换成 sheng 的。
set -u

REPORT="$HOME/Desktop/sheng-诊断报告.txt"
TMP=$(mktemp -d 2>/dev/null || echo /tmp)
RAW="$TMP/sheng-doctor-raw.txt"
: > "$RAW"

say() { printf '%s\n' "$*"; }
raw() { printf '%s\n' "$*" >> "$RAW"; }

# 安全读取：命令失败或字段不存在时返回空，不报错、不中断
get() { "$@" 2>/dev/null || true; }

say "正在检查平板状态，请等几秒……"
say ""

# --- 采集 -----------------------------------------------------------------
UPTIME=$(get sysctl -n kern.boottime)
BOOT_EPOCH=$(printf '%s' "$UPTIME" | sed -n 's/.*sec = \([0-9]*\).*/\1/p')
NOW=$(date +%s)
UP_HOURS="?"
if [ -n "${BOOT_EPOCH:-}" ]; then
  UP_HOURS=$(( (NOW - BOOT_EPOCH) / 3600 ))
fi

SWAP=$(get sysctl -n vm.swapusage)
SWAP_USED=$(printf '%s' "$SWAP" | sed -n 's/.*used = \([0-9.]*\)M.*/\1/p')
SWAP_USED=${SWAP_USED:-0}

MEM_PRESSURE=$(get sysctl -n kern.memorystatus_vm_pressure_level)
PAGE_SIZE=$(get sysctl -n vm.pagesize); PAGE_SIZE=${PAGE_SIZE:-16384}
VMSTAT=$(get vm_stat)
free_pages=$(printf '%s\n' "$VMSTAT" | sed -n 's/Pages free:[[:space:]]*\([0-9]*\).*/\1/p')
inactive_pages=$(printf '%s\n' "$VMSTAT" | sed -n 's/Pages inactive:[[:space:]]*\([0-9]*\).*/\1/p')
free_gib="?"
if [ -n "${free_pages:-}" ] && [ -n "${inactive_pages:-}" ]; then
  free_gib=$(( (free_pages + inactive_pages) * PAGE_SIZE / 1073741824 ))
fi

CPUFREQ=$(get sysctl -n kern.unixnu_cpufreq)
THERMAL=$(printf '%s' "$CPUFREQ" | sed -n 's/.*thermal_level=\([0-9]*\).*/\1/p')
DISP=$(get sysctl -n kern.unixnu_disp_diag)

SPOTLIGHT=$(get mdutil -s /System/Volumes/Data)
MDS_CPU=$(get ps -Ao %cpu,comm | awk '$2 ~ /mds|mdworker/ {s+=$1} END {printf "%.0f", s+0}')
MDS_CPU=${MDS_CPU:-0}

BATTERY=$(get pmset -g batt | sed -n 's/.*\([0-9]*\)%;.*/\1/p' | head -1)
TOPCPU=$(get ps -Ao %cpu,comm -r | head -6 | tail -5)

raw "=== sheng-doctor 原始数据 $(date) ==="
raw "开机时长(小时): $UP_HOURS"
raw "swap: $SWAP"
raw "内存压力等级: ${MEM_PRESSURE:-未知}  可用内存约(GiB): $free_gib"
raw "cpufreq: ${CPUFREQ:-无此字段}"
raw "disp_diag: ${DISP:-无此字段}"
raw "Spotlight: ${SPOTLIGHT:-未知}"
raw "mds/mdworker CPU%: $MDS_CPU"
raw "电量%: ${BATTERY:-未知}"
raw "占用最高的进程:"
raw "$TOPCPU"

# --- 大白话判断 -------------------------------------------------------------
# 整数比较前把小数截断
swap_int=$(printf '%s' "$SWAP_USED" | cut -d. -f1); swap_int=${swap_int:-0}
case "$swap_int" in *[!0-9]*) swap_int=0;; esac
case "$MDS_CPU" in *[!0-9]*) MDS_CPU=0;; esac

CONCLUSION=""
if [ "$MDS_CPU" -ge 50 ]; then
  CONCLUSION="$CONCLUSION
• 系统正在后台建搜索索引（Spotlight），这是新装/更新后常见的卡，跑完自己会好。先插上充电器放着别关机，等它跑完。"
fi
if [ -n "${THERMAL:-}" ] && [ "$THERMAL" -ge 1 ] 2>/dev/null; then
  CONCLUSION="$CONCLUSION
• 平板发热降速了。把保护壳摘掉、放凉一点、别边充电边玩大游戏，凉下来就不卡了。"
fi
if [ "$swap_int" -ge 1024 ]; then
  CONCLUSION="$CONCLUSION
• 内存不够用了，系统在用硬盘当内存，所以卡。关掉不用了的应用，或者重启一次平板。"
fi
if [ -n "${MEM_PRESSURE:-}" ] && [ "$MEM_PRESSURE" -ge 2 ] 2>/dev/null; then
  CONCLUSION="$CONCLUSION
• 内存压力大。关掉几个应用再试。"
fi
if [ -z "$CONCLUSION" ]; then
  CONCLUSION="
• 没发现索引、发热、内存这三类问题。如果拖窗口或滑 Dock 时卡，那是官方已知的显示驱动问题，还没完全修好，不是你弄坏的。把这个报告发给帮你的人确认。"
fi

{
  say "========== 诊断结论 =========="
  say "开机时长：约 $UP_HOURS 小时"
  say "电量：${BATTERY:-未知}%"
  say "可用内存：约 $free_gib GiB，硬盘当内存用了 ${SWAP_USED} MB"
  say "$CONCLUSION"
  say ""
  say "报告已保存到桌面：sheng-诊断报告.txt"
  say "把这个文件发给帮你的人就行。里面没有你的账号和密码。"
} | tee "$REPORT"

printf '\n' >> "$REPORT"
cat "$RAW" >> "$REPORT"
rm -rf "$TMP" 2>/dev/null || true
