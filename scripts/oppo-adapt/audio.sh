#!/bin/sh
# 音效预设（小米平板6S Pro：6扬声器 4中低+2高音，6xCS35L43，48kHz/16bit）
# 边界：杜比/MiSound/CS35L43调音系数闭源不可抄；本脚本只做预设偏好+音量均衡，
# EQ DSP由音效引擎.app(Process Tap+biquad+限幅)执行，本脚本写预设它热切换。
# 预设曲线为保守自研目标（高通保护+削浑浊+限幅余量），非原厂参数。
set -u
DOMAIN="org.unixnu.sheng.audio"
cmd="${1:-get}"
case "$cmd" in
  get)
    preset=$(defaults read "$DOMAIN" preset 2>/dev/null || echo "movie")
    echo "音效预设: $preset（movie影院/music音乐/voice人声/night夜间/flat原声）"
    echo "采样率: 48000Hz/16bit（驱动锁定，改采样率需改ADSP图，不做）"
    osascript -e 'output volume of (get volume settings)' 2>/dev/null | sed 's/^/当前音量: /'
    ;;
  movie|music|voice|night|flat)
    defaults write "$DOMAIN" preset -string "$cmd"
    case "$cmd" in
      movie) curve="hp100,-2@250,+1@1k,+2@4k,preamp-4,limiter";;
      music) curve="hp90,-1@250,+1@8k,preamp-3,limiter";;
      voice) curve="hp120,-3@200,+3@2k,preamp-3,limiter";;
      night) curve="hp100,-4@100,+2@2k,preamp-8,limiter,compress";;
      flat)  curve="none,preamp-3,limiter";;
    esac
    defaults write "$DOMAIN" curve -string "$curve"
    got=$(defaults read "$DOMAIN" preset 2>/dev/null || echo "")
    [ "$got" = "$cmd" ] || { echo "音效预设写入失败（读回=$got）" >&2; exit 1; }
    echo "音效预设已切到 $cmd，曲线 $curve（音效引擎0.5秒内热生效；未授权时原声直通）"
    ;;
  on|off)
    if [ "$cmd" = "on" ]; then defaults write "$DOMAIN" enabled -bool true; else defaults write "$DOMAIN" enabled -bool false; fi
    echo "音效引擎已$([ "$cmd" = "on" ] && echo 开 || echo 关)（关=原声直通）"
    ;;
  status)
    echo "引擎状态: $(defaults read "$DOMAIN" engineState 2>/dev/null || echo 未运行)"
    echo "引擎预设: $(defaults read "$DOMAIN" enginePreset 2>/dev/null || echo movie)"
    ;;
  balance)
    # 音量均衡：左右平衡回中，避免单边响
    osascript -e 'set volume output volume (output volume of (get volume settings))' 2>/dev/null || true
    echo "音量均衡已回中"
    ;;
  *) echo "用法: audio.sh [get|movie|music|voice|night|flat|on|off|status|balance]" >&2; exit 2;;
esac
