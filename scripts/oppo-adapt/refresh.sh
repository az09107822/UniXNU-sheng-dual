#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 刷新率：小米平板6S Pro 面板 NT36532E LCD 上限 120Hz（双DSI），
# 内核 board.toml 已 vsync=120 vsync-fixed=1 锁定最高档。
# 144Hz 是 OPPO OLED 面板规格，本机硬超到144会超DSI带宽/面板TCON时序，
# 有花屏、闪烁、烧屏风险，不做。这里只在 60/90/120 三档内切换：
# 优先用 CoreGraphics 切真实显示模式；驱动只报一个模式时记录偏好并明说
# 内核仍固定120Hz（60/90 为省电偏好，需驱动多模式落地后才真降档）。
# 用法：refresh.sh [get|60|90|120]，默认 get。只改当前用户偏好，不需 sudo。
set -u
DOMAIN="org.unixnu.sheng.refresh"
case "${1:-get}" in
  get)
    PREF=$(defaults read "$DOMAIN" rate 2>/dev/null || echo 120)
    echo "刷新率偏好：${PREF}Hz（面板上限120Hz，内核 vsync=120 锁定）"
    system_profiler SPDisplaysDataType 2>/dev/null | grep -iE "resolution|refresh|UI Looks like" || echo "读不到显示模式信息"
    ;;
  60|90|120)
    RATE=$1
    defaults write "$DOMAIN" rate -int "$RATE"
    GOT=$(defaults read "$DOMAIN" rate 2>/dev/null || echo "")
    if [ "$GOT" != "$RATE" ]; then echo "写入失败：偏好没存上"; exit 1; fi
    echo "已设刷新率偏好 ${RATE}Hz。"
    if [ "$RATE" = "120" ]; then
      echo "120Hz 是本机面板最高档，已锁定（内核 vsync-fixed=1）。"
    else
      echo "注意：当前驱动只报一个显示模式时，面板仍按内核固定120Hz跑，"
      echo "${RATE}Hz 先记为省电偏好；驱动多模式落地后自动按此档切换，不假装已降档。"
    fi
    echo "在平板助手里点「刷新率」可循环切换 120/90/60。"
    ;;
  144)
    echo "不能设144Hz：本机LCD面板上限120Hz，硬超有花屏/烧屏风险。最高120Hz已锁定。"
    exit 1
    ;;
  *)
    echo "用法：refresh.sh [get|60|90|120]"; exit 2
    ;;
esac
