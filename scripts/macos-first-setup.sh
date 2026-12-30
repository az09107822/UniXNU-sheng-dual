#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# One-time macOS user defaults for sheng: on-screen (Accessibility)
# keyboard shown by default, and the MieJianguo desktop wallpaper.
# Run once inside macOS as the normal user:
#   sh macos-first-setup.sh
# Safe to re-run.
set -eu

# --- Virtual (Accessibility) keyboard: show at login and in session -------
# virtualKeyboardOnOff is the confirmed Accessibility Keyboard switch
# (macOS 27 verified). The login-window keyboard is a separate system
# setting; with automatic login it rarely matters.
defaults write com.apple.universalaccess virtualKeyboardOnOff -bool true
# Show the input menu so the keyboard/input source can be toggled by touch.
defaults write com.apple.TextInputMenu visible -bool true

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

echo "Done."
echo "完成。"

