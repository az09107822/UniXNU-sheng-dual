#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# macOS 首次设置（sheng）：中文界面 + 拼音输入法、虚拟键盘、爪子图壁纸。
# 在 macOS 里运行一次：sh macos-first-setup.sh
# 每一项都可以单独开关，默认全开；不想开的在命令前加变量关掉，例如：
#   ENABLE_CHINESE=0 sh macos-first-setup.sh           # 不要中文
#   ENABLE_VIRTUAL_KEYBOARD=0 sh macos-first-setup.sh  # 不要虚拟键盘
#   ENABLE_WALLPAPER=0 sh macos-first-setup.sh         # 不要壁纸
# 可重复运行。中文界面要注销重新登录（或重启）才生效。
# 虚拟键盘有两种：系统自带辅助功能键盘（本脚本开启），和
# tools/virtual-keyboard 的悬浮大按键键盘（二选一即可，见其 README）。
set -eu

ENABLE_CHINESE=${ENABLE_CHINESE:-1}
ENABLE_VIRTUAL_KEYBOARD=${ENABLE_VIRTUAL_KEYBOARD:-1}
ENABLE_WALLPAPER=${ENABLE_WALLPAPER:-1}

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

echo "完成。注销重新登录（或重启）后全部生效。"
