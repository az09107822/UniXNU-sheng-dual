#!/bin/sh
# 个人热点：借鉴opd-hotspot；AP模式需WiFi驱动支持，密码首启随机生成不预置
PW_FILE="$HOME/.sheng-hotspot-pw"
# 空文件/太短视为损坏重新生成；权限固定600只有本人能读
if [ ! -s "$PW_FILE" ] || [ "$(wc -c < "$PW_FILE" 2>/dev/null || echo 0)" -lt 9 ]; then
  umask 077; openssl rand -base64 9 2>/dev/null | tr -d '/+=' | cut -c1-12 > "$PW_FILE" || head -c 12 /dev/urandom | base64 | tr -d '/+=' | cut -c1-12 > "$PW_FILE"
fi
chmod 600 "$PW_FILE" 2>/dev/null || true
echo "热点名建议 MieJianguo，密码已随机生成存在 $PW_FILE（不进种子）。"
echo "开启：系统设置-通用-共享-互联网共享。若驱动不支持AP会失败，属驱动限制。"
networksetup -listallhardwareports 2>/dev/null | head -20
