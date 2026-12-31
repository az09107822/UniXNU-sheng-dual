#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 在 macOS 上把 ClipboardHistory.swift 编译成「剪贴板历史.app」（菜单栏 app）。
# 灵感来源：Puar (MIT) 的剪贴板历史思路，未复制其代码。
# 用法：sh build.sh   （产物就在本目录下）
set -eu
cd "$(dirname "$0")"

APP="剪贴板历史.app"
BIN="ClipboardHistory"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "没找到 swiftc。请先装 Xcode 或 Xcode Command Line Tools：" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -framework AppKit \
    -o "$APP/Contents/MacOS/$BIN" ClipboardHistory.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>剪贴板历史</string>
    <key>CFBundleDisplayName</key>
    <string>剪贴板历史</string>
    <key>CFBundleIdentifier</key>
    <string>local.sheng.clipboard-history</string>
    <key>CFBundleExecutable</key>
    <string>ClipboardHistory</string>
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
echo "双击打开后看屏幕右上角菜单栏的「剪贴板」。建议加入登录项，开机自动出现。"
