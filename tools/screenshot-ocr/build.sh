#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 在 macOS 上把 ScreenshotOCR.swift 编译成「截图取字.app」（菜单栏 app）。
# 灵感来源：Puar (MIT) 的截图 OCR 思路，未复制其代码。
# 用法：sh build.sh   （产物就在本目录下）
set -eu
cd "$(dirname "$0")"

APP="截图取字.app"
BIN="ScreenshotOCR"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "没找到 swiftc。请先装 Xcode 或 Xcode Command Line Tools：" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -framework AppKit -framework Vision \
    -o "$APP/Contents/MacOS/$BIN" ScreenshotOCR.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>截图取字</string>
    <key>CFBundleDisplayName</key>
    <string>截图取字</string>
    <key>CFBundleIdentifier</key>
    <string>local.sheng.screenshot-ocr</string>
    <key>CFBundleExecutable</key>
    <string>ScreenshotOCR</string>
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
echo "双击打开就会让你框选截图；之后它留在屏幕右上角菜单栏「截图取字」。"
echo "注意：不要把它加进登录项，否则每次开机都会先框选一次。"
