#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 在 macOS 上把 ControlCapsule.swift 编译成「控制胶囊.app」。
# 用法：
#   sh build.sh             产物就在本目录下
#   INSTALL=1 sh build.sh   构建并安装到 ~/Applications/
set -eu
cd "$(dirname "$0")"

APP="控制胶囊.app"
BIN="ControlCapsule"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "错误：这个脚本只能在 macOS 里运行（需要 swiftc 和 AppKit）。" >&2
    exit 1
fi
if ! command -v swiftc >/dev/null 2>&1; then
    echo "没找到 swiftc。请先装 Xcode 或 Xcode Command Line Tools：" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -framework AppKit -o "$APP/Contents/MacOS/$BIN" ControlCapsule.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>控制胶囊</string>
    <key>CFBundleDisplayName</key>
    <string>控制胶囊</string>
    <key>CFBundleIdentifier</key>
    <string>local.sheng.control-capsule</string>
    <key>CFBundleExecutable</key>
    <string>ControlCapsule</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

# 本地 ad-hoc 签名，避免 Gatekeeper 直接拦下（失败也不致命）
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "好了：$APP"

if [ "${INSTALL:-0}" = "1" ]; then
    DEST="$HOME/Applications/$APP"
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    echo "已安装到：$DEST"
fi
echo "双击打开即可。建议加入登录项，开机自动出现（见 README）。"
