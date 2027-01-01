#!/bin/sh
# 诊断日志包：借鉴OPD日志录制；脱敏(不含序列号/账号密码)
OUT="$HOME/Desktop/sheng-diagnostics-$(date +%Y%m%d-%H%M%S).txt"
{ date; sw_vers; pmset -g batt; df -h /; sysctl -n machdep.cpu.brand_string 2>/dev/null; sh "$HOME/sheng-tools/sheng-doctor.sh" 2>/dev/null | head -30; } > "$OUT" 2>&1
echo "已生成 $OUT（已脱敏，可发给维护者）"
