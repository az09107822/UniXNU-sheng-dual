#!/bin/sh
# 息屏策略：借鉴opd-sleepd思路；小米深睡未通，只做息屏时间+省电，不启用深睡
pmset -g 2>/dev/null | grep -E "displaysleep|powernap|tcpkeepalive"
echo "建议：displaysleep 5、powernap 0、tcpkeepalive 0（first-setup已设）。深睡等内核PSCI通了再开，现在开有害。"
