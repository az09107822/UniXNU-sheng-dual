#!/bin/sh
# 显示缩放：3048x2032物理，2.0=1524x1016pt默认；列出可用模式
echo "当前逻辑分辨率应为1524x1016(2x)。可用模式："
system_profiler SPDisplaysDataType 2>/dev/null | grep -iE "resolution|UI Looks like" || echo "读不到显示信息"
echo "改缩放：系统设置-显示器选更大文字/更多空间。OPPO的1680x2520参数不适用于本机。"
