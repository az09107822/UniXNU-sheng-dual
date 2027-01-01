#!/bin/sh
# 诊断日志包：借鉴OPD日志录制；脱敏(不含序列号/账号密码)
umask 077  # 写之前就收紧权限，不留 chmod 前的短暂可读窗口
OUT="$HOME/Desktop/sheng-diagnostics-$(date +%Y%m%d-%H%M%S).txt"
{ date; sw_vers; pmset -g batt; df -h /; sysctl -n machdep.cpu.brand_string 2>/dev/null; sh "$HOME/sheng-tools/sheng-doctor.sh" 2>/dev/null | head -30; } 2>&1 | sed -E "s#(/Users/)[^/ ]+#\1已隐藏#g; s/(Serial Number[^:]*:).*/\1 已隐藏/; s/(序列号[^:：]*[:：]).*/\1已隐藏/" > "$OUT"
chmod 600 "$OUT" 2>/dev/null || true
echo "已生成 $OUT（已脱敏，可发给维护者）"
