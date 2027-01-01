#!/bin/sh
# 色彩检查：借鉴opd-colorspace；小米面板gamut以实测为准，不强指P3防偏色
system_profiler SPDisplaysDataType 2>/dev/null | grep -iE "color|gamut|profile|resolution" || echo "读不到"
echo "若显示sRGB就保持sRGB；OPPO的P3/QDCM数据是其OLED面板专属，不抄。"
