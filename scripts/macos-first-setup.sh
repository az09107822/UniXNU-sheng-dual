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

echo "Done. Log out and back in (or reboot) so Chinese UI and Pinyin take effect."
echo "完成。请注销重新登录（或重启），中文界面和拼音输入法才会生效。"
