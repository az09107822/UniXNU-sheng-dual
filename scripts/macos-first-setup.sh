#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# One-time macOS user defaults for sheng: Simplified Chinese UI, Pinyin input,
# on-screen (Accessibility) keyboard shown by default, and no password prompt
# on wake/screensaver. Run once inside macOS as the normal user:
#   sh macos-first-setup.sh
# Then log out and back in (or reboot) for the language change to apply.
# Safe to re-run. It does not change the account password itself: automatic
# login is configured by the Data seed (see docs/一键安装.md). An empty
# account password is rejected by the core seed tool, so the password stays
# set but is never asked for at boot or wake.
set -eu

# --- Language & region: Simplified Chinese first ---------------------------
defaults write NSGlobalDomain AppleLanguages -array "zh-Hans-CN" "en-CN"
defaults write NSGlobalDomain AppleLocale -string "zh_CN"
defaults write NSGlobalDomain AppleMeasurementUnits -string "Centimeters"
defaults write NSGlobalDomain AppleMetricUnits -bool true
defaults write NSGlobalDomain AppleTemperatureUnit -string "Celsius"
# Login window language follows the system language once set as root:
# (needs sudo; skipped silently if unavailable)
sudo defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array "zh-Hans-CN" "en-CN" 2>/dev/null || true

# --- Input sources: Pinyin (Simplified) + ABC ------------------------------
defaults write com.apple.HIToolbox AppleEnabledInputSources -array \
  '{ "InputSourceKind" = "Keyboard Layout"; "KeyboardLayout ID" = 252; "KeyboardLayout Name" = ABC; }' \
  '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
defaults write com.apple.HIToolbox AppleSelectedInputSources -array \
  '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
defaults write com.apple.HIToolbox AppleCurrentKeyboardLayoutInputSourceID -string "com.apple.keylayout.ABC"

# --- Virtual (Accessibility) keyboard: show at login and in session -------
# virtualKeyboardOnOff is the confirmed Accessibility Keyboard switch
# (macOS 27 verified). The login-window keyboard is a separate system
# setting; with automatic login it rarely matters.
defaults write com.apple.universalaccess virtualKeyboardOnOff -bool true
# Show the input menu so the keyboard/input source can be toggled by touch.
defaults write com.apple.TextInputMenu visible -bool true

# --- No password prompt on wake / screensaver ------------------------------
defaults write com.apple.screensaver askForPassword -int 0
defaults write com.apple.screensaver askForPasswordDelay -int 0
# Never start the screensaver automatically (avoids a lock screen entirely).
defaults -currentHost write com.apple.screensaver idleTime -int 0

# --- Desktop wallpaper (same image as the boot menu background) ----------
# Looks for wallpaper.jpg next to this script, in ../assets (repo layout:
# scripts/macos-first-setup.sh + assets/wallpaper.jpg), or in ~/Pictures.
# Copy both files to the Mac together, or drop wallpaper.jpg in ~/Pictures.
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
    echo "Wallpaper saved to ~/Pictures/MieJianguo-wallpaper.jpg; set it in System Settings > Wallpaper if it did not apply."
else
  echo "wallpaper.jpg not found next to this script; skipping wallpaper."
fi

echo "Done. Log out and back in (or reboot) so Chinese UI and Pinyin take effect."
echo "完成。请注销重新登录（或重启），中文界面和拼音输入法才会生效。"

# --- 性能优化（可逆）---
# 关闭 Dock 放大：上游实机验证可减轻 Dock 悬停卡顿（UniXNU-sheng#357）
defaults write com.apple.dock magnification -bool false
# 缩短窗口/Dock 动画，体感响应更快
defaults write NSGlobalDomain NSAutomaticWindowAnimationsEnabled -bool false
defaults write com.apple.dock launchanim -bool false
defaults write com.apple.dock autohide-delay -float 0
defaults write com.apple.dock autohide-time-modifier -float 0.2
killall Dock 2>/dev/null || true
# 可选（界面变素但更省合成开销）：取消下面两行注释启用
# defaults write com.apple.universalaccess reduceTransparency -bool true
# defaults write com.apple.universalaccess reduceMotion -bool true
