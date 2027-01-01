#!/bin/sh
# Open Remote 安装：把 open-remote.sh 装成 open-remote 命令（任何 Mac）。
# 只拷一个脚本，不改系统设置、不自动开启远程（默认关）。
set -eu
DIR=$(cd "$(dirname "$0")" && pwd)
SRC="$DIR/open-remote.sh"
[ -f "$SRC" ] || SRC="$DIR/../oppo-adapt/remote.sh"
[ -f "$SRC" ] || { echo "找不到 open-remote.sh，请和 install.sh 放同一文件夹" >&2; exit 1; }
DEST=${OPEN_REMOTE_INSTALL_DIR:-/usr/local/bin}
if [ -w "$DEST" ] 2>/dev/null; then
  mkdir -p "$DEST"; cp "$SRC" "$DEST/open-remote"; chmod 755 "$DEST/open-remote"
else
  sudo mkdir -p "$DEST"; sudo cp "$SRC" "$DEST/open-remote"; sudo chmod 755 "$DEST/open-remote"
fi
echo "装好了。用法: open-remote status|enable|disable|toggle（默认关，要用时 enable）"
