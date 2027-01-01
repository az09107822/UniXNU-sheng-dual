#!/bin/sh
# 无障碍大字/好点（安全版）：大光标、大侧栏图标、滚动条常显、
# 双击判定放宽（手慢也能双击）、不只靠颜色区分、减透明更看得清。
# 只用公开 defaults，可开关可恢复，apply 前备份原值，revert 精确还原。
# 不开 VoiceOver/缩放/粘滞键（会改变操作方式，要开去系统设置辅助功能）。
# 用法: accessibility.sh [status|apply|revert|toggle]
set -u
cmd=${1:-status}
case "$cmd" in status|apply|revert|toggle) ;; *) echo "用法: accessibility.sh [status|apply|revert|toggle]" >&2; exit 2;; esac
B=org.unixnu.sheng.accessibility
# 每行: 域|键|类型|目标值
ITEMS="NSGlobalDomain|AppleShowScrollBars|string|Always
NSGlobalDomain|NSTableViewDefaultSizeMode|int|3
NSGlobalDomain|com.apple.mouse.doubleClickThreshold|float|0.9
com.apple.universalaccess|mouseDriverCursorSize|float|2
com.apple.universalaccess|differentiateWithoutColor|bool|true
com.apple.universalaccess|reduceTransparency|bool|true"

read_key() { defaults read "$1" "$2" 2>/dev/null || echo unset; }
is_applied() { case "$(defaults read "$B" applied 2>/dev/null || echo 0)" in 1|true) return 0;; *) return 1;; esac; }

if [ "$cmd" = status ]; then
  echo "无障碍大字: $(defaults read "$B" applied 2>/dev/null || echo unset)"
  echo "$ITEMS" | while IFS='|' read -r d k t v; do echo "$k: $(read_key "$d" "$k")（目标 $v）"; done
  exit 0
fi

if [ "$cmd" = toggle ]; then
  if is_applied; then cmd=revert; else cmd=apply; fi
fi

if [ "$cmd" = apply ]; then
  # 备份原值（只备份一次，重复 apply 不覆盖原始备份）
  if case "$(defaults read "$B" backed-up 2>/dev/null || echo 0)" in 1|true) false;; *) true;; esac; then
    i=0
    echo "$ITEMS" | while IFS='|' read -r d k t v; do
      i=$((i + 1))
      defaults write "$B" "orig-$i" -string "$(read_key "$d" "$k")"
    done
    defaults write "$B" backed-up -bool true
  fi
  echo "$ITEMS" | while IFS='|' read -r d k t v; do
    case "$t" in
      string) defaults write "$d" "$k" -string "$v" ;;
      int) defaults write "$d" "$k" -int "$v" ;;
      float) defaults write "$d" "$k" -float "$v" ;;
      bool) defaults write "$d" "$k" -bool "$v" ;;
    esac
  done
  defaults write "$B" applied -bool true
  # 读回校验（bool 读回 0/1 与 false/true 都接受，float 2 与 2.0 都接受）
  ok=1
  [ "$(read_key NSGlobalDomain AppleShowScrollBars)" = "Always" ] || ok=0
  [ "$(read_key NSGlobalDomain NSTableViewDefaultSizeMode)" = "3" ] || ok=0
  case "$(read_key com.apple.universalaccess differentiateWithoutColor)" in 1|true) ;; *) ok=0;; esac
  case "$(read_key com.apple.universalaccess mouseDriverCursorSize)" in 2|2.0) ;; *) ok=0;; esac
  if [ "$ok" = "1" ]; then
    echo "无障碍大字已开：大光标、大侧栏、滚动条常显、双击放宽。光标大小注销重登后最明显。恢复: accessibility.sh revert"
  else
    echo "无障碍大字没完全生效，请看 accessibility.sh status" >&2; exit 1
  fi
  exit 0
fi

# revert：精确还原备份原值，unset 的删键
i=0
echo "$ITEMS" | while IFS='|' read -r d k t v; do
  i=$((i + 1))
  orig=$(defaults read "$B" "orig-$i" 2>/dev/null || echo unset)
  if [ "$orig" = "unset" ]; then
    defaults delete "$d" "$k" 2>/dev/null || true
  else
    case "$t" in
      string) defaults write "$d" "$k" -string "$orig" ;;
      int) defaults write "$d" "$k" -int "$orig" ;;
      float) defaults write "$d" "$k" -float "$orig" ;;
      bool) defaults write "$d" "$k" -bool "$orig" ;;
    esac
  fi
done
defaults write "$B" applied -bool false
echo "无障碍大字已恢复开启前设置。"
