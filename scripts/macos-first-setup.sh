#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# macOS 首次设置（sheng）：中文界面 + 拼音输入法、虚拟键盘、爪子图壁纸、
# 可选省电（熄屏后台唤醒关掉、屏幕几分钟自动熄）。
# 在 macOS 里运行一次：sh macos-first-setup.sh
# 每一项都可以单独开关，默认全开；不想开的在命令前加变量关掉，例如：
#   ENABLE_CHINESE=0 sh macos-first-setup.sh           # 不要中文
#   ENABLE_VIRTUAL_KEYBOARD=0 sh macos-first-setup.sh  # 不要虚拟键盘
#   ENABLE_WALLPAPER=0 sh macos-first-setup.sh         # 不要壁纸
#   ENABLE_POWER_SAVE=0 sh macos-first-setup.sh        # 不要省电段（整段跳过）
# 省电段里每一小项也能单独关（见下面 POWER_SAVE_* 变量）；
# 省电段要用 sudo 改电源设置，会让你输一次开机密码（输的时候不显示，正常）。
# 可重复运行。中文界面要注销重新登录（或重启）才生效。
# 虚拟键盘有两种：系统自带辅助功能键盘（本脚本开启），和
# tools/virtual-keyboard 的悬浮大按键键盘（二选一即可，见其 README）。
set -eu

ENABLE_CHINESE=${ENABLE_CHINESE:-1}
ENABLE_VIRTUAL_KEYBOARD=${ENABLE_VIRTUAL_KEYBOARD:-1}
ENABLE_WALLPAPER=${ENABLE_WALLPAPER:-1}
ENABLE_POWER_SAVE=${ENABLE_POWER_SAVE:-1}
# 省电小项（只在 ENABLE_POWER_SAVE=1 时生效，每项可单独关）：
POWER_SAVE_POWERNAP=${POWER_SAVE_POWERNAP:-1}          # 1=关 powernap（熄屏后台唤醒同步）
POWER_SAVE_TCPKEEPALIVE=${POWER_SAVE_TCPKEEPALIVE:-1}  # 1=关 tcpkeepalive（熄屏保持网络唤醒）
POWER_SAVE_DISPLAYSLEEP_MIN=${POWER_SAVE_DISPLAYSLEEP_MIN:-5}  # 几分钟自动熄屏；0=不改这一项

# --- 中文界面 + 拼音输入法 --------------------------------------------------
if [ "$ENABLE_CHINESE" = "1" ]; then
  defaults write NSGlobalDomain AppleLanguages -array "zh-Hans-CN" "en-CN"
  defaults write NSGlobalDomain AppleLocale -string "zh_CN"
  defaults write NSGlobalDomain AppleMeasurementUnits -string "Centimeters"
  defaults write NSGlobalDomain AppleMetricUnits -bool true
  defaults write NSGlobalDomain AppleTemperatureUnit -string "Celsius"
  sudo defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array "zh-Hans-CN" "en-CN" 2>/dev/null || true
  defaults write com.apple.HIToolbox AppleEnabledInputSources -array \
    '{ "InputSourceKind" = "Keyboard Layout"; "KeyboardLayout ID" = 252; "KeyboardLayout Name" = ABC; }' \
    '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
  defaults write com.apple.HIToolbox AppleSelectedInputSources -array \
    '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
  defaults write com.apple.HIToolbox AppleCurrentKeyboardLayoutInputSourceID -string "com.apple.keylayout.ABC"
  echo "中文界面和拼音已设置，注销重新登录后生效。"
fi

# --- 虚拟键盘（系统辅助功能键盘）--------------------------------------------
if [ "$ENABLE_VIRTUAL_KEYBOARD" = "1" ]; then
  defaults write com.apple.universalaccess virtualKeyboardOnOff -bool true
  defaults write com.apple.TextInputMenu visible -bool true
  echo "虚拟键盘已开启。"
fi

# --- 爪子图壁纸 ---------------------------------------------------------------
if [ "$ENABLE_WALLPAPER" = "1" ]; then
  SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  WALLPAPER=""
  for candidate in "$SCRIPT_DIR/wallpaper.jpg" "$SCRIPT_DIR/../assets/wallpaper.jpg" "$HOME/Pictures/wallpaper.jpg"; do
    if [ -f "$candidate" ]; then
      WALLPAPER="$candidate"
      break
    fi
  done
  if [ -n "$WALLPAPER" ]; then
    mkdir -p "$HOME/Pictures"
    cp "$WALLPAPER" "$HOME/Pictures/MieJianguo-wallpaper.jpg"
    osascript -e "tell application \"System Events\" to set picture of every desktop to \"$HOME/Pictures/MieJianguo-wallpaper.jpg\"" 2>/dev/null || \
      echo "壁纸已保存到 ~/Pictures/MieJianguo-wallpaper.jpg，没自动生效的话在系统设置>壁纸里选它。"
  else
    echo "没找到 wallpaper.jpg，跳过壁纸。"
  fi
fi

# --- 省电（可选，默认开；每一小项可单独关）----------------------------------
# 只关“熄屏时后台唤醒”类设置和设自动熄屏，不做任何性能改动。
# 借鉴 OPPO Pad Mini 项目 iPadOS 化思路里“待机别乱唤醒、省电优先”的一面，
# 实现走 macOS 公开 pmset，不依赖其驱动。改电源设置要 sudo 输一次密码。
# 想恢复：sudo pmset -a powernap 1 / sudo pmset -a tcpkeepalive 1 /
#         sudo pmset -a displaysleep 10（分钟数按自己习惯改）
if [ "$ENABLE_POWER_SAVE" = "1" ]; then
  echo "省电设置：接下来可能让你输开机密码（输的时候屏幕上不显示，输完按回车）。"
  if [ "$POWER_SAVE_POWERNAP" = "1" ]; then
    sudo pmset -a powernap 0 2>/dev/null \
      && echo "已关 powernap（熄屏时不再后台唤醒同步，待机更省电）。" \
      || echo "powernap 没改成功（密码不对或系统不支持），跳过，不影响其他设置。"
  fi
  if [ "$POWER_SAVE_TCPKEEPALIVE" = "1" ]; then
    sudo pmset -a tcpkeepalive 0 2>/dev/null \
      && echo "已关 tcpkeepalive（熄屏时不再保持网络唤醒）。" \
      || echo "tcpkeepalive 没改成功，跳过，不影响其他设置。"
  fi
  case "$POWER_SAVE_DISPLAYSLEEP_MIN" in
    ''|*[!0-9]*)
      echo "POWER_SAVE_DISPLAYSLEEP_MIN 不是数字，跳过自动熄屏设置。" ;;
    0)
      echo "自动熄屏这一项按你的设置不改。" ;;
    *)
      sudo pmset -a displaysleep "$POWER_SAVE_DISPLAYSLEEP_MIN" 2>/dev/null \
        && echo "已设为 ${POWER_SAVE_DISPLAYSLEEP_MIN} 分钟没操作就自动熄屏。" \
        || echo "自动熄屏没改成功，跳过，不影响其他设置。" ;;
  esac
fi

echo "完成。注销重新登录（或重启）后全部生效。"
