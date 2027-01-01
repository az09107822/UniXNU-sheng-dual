#!/bin/sh
# 充电提示音：借鉴opd-chime；轮询电源状态变化播系统音，30s防抖
STATE="$HOME/.sheng-chime-on"
if [ "$1" = toggle ]; then if [ -f "$STATE" ]; then rm -f "$STATE"; pkill -f "chime.sh daemon" 2>/dev/null; echo "充电提示音已关"; else touch "$STATE"; nohup sh "$0" daemon >/dev/null 2>&1 & echo "充电提示音已开"; fi; exit 0; fi
last=""; while [ -f "$STATE" ]; do cur=$(pmset -g batt 2>/dev/null | grep -o "AC Power\|Battery Power" | head -1); if [ -n "$last" ] && [ "$cur" != "$last" ]; then afplay /System/Library/Sounds/Glass.aiff 2>/dev/null; sleep 30; fi; last="$cur"; sleep 30; done # 30s轮询降唤醒，提示晚几秒无感
