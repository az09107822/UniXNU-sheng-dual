#!/bin/sh
# 安装 LaunchAgent：登录后自动打开虚拟键盘；万一崩溃，15 秒节流后自动重启；
# 从菜单栏手动“退出”是正常退出，不会被拉回来。
#
# 用法：
#   ./install-launch-agent.sh                     用 ~/Applications/ShengVirtualKeyboard.app
#   ./install-launch-agent.sh /path/to/xxx.app    指定 .app 路径
#   ./install-launch-agent.sh --uninstall         取消自启/自恢复
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LABEL="org.unixnu.sheng-virtual-keyboard"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DOMAIN="gui/$(id -u)"

if [ "${1:-}" = "--uninstall" ]; then
    launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
    rm -f "$PLIST"
    echo "已取消自启和崩溃自恢复（键盘程序本身还在，可手动打开）。"
    exit 0
fi

APP=${1:-"$HOME/Applications/ShengVirtualKeyboard.app"}
if [ ! -x "$APP/Contents/MacOS/ShengVirtualKeyboard" ]; then
    echo "错误：$APP 里没有可执行文件。先运行 INSTALL=1 ./build.sh 安装。" >&2
    exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents"
# 路径里可能有 & 等字符，先转义再交给 sed。
ESCAPED=$(printf '%s' "$APP" | sed 's/[&|\\]/\\&/g')
sed "s|__APP_PATH__|$ESCAPED|g" \
    "$SCRIPT_DIR/org.unixnu.sheng-virtual-keyboard.plist.in" > "$PLIST"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "已开启：登录自动打开虚拟键盘，崩溃会自动重启（手动退出不会）。"
