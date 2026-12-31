#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 在 macOS 上把 SwitchToAndroid.swift 编译成「切到安卓.app」。
# 用法：sh build.sh   （产物就在本目录下）
set -eu
cd "$(dirname "$0")"

APP="切到安卓.app"
BIN="SwitchToAndroid"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "没找到 swiftc。请先装 Xcode 或 Xcode Command Line Tools：" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"

swiftc -O -framework AppKit -o "$APP/Contents/MacOS/$BIN" SwitchToAndroid.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>切到安卓</string>
    <key>CFBundleDisplayName</key>
    <string>切到安卓</string>
    <key>CFBundleIdentifier</key>
    <string>local.sheng.switch-to-android</string>
    <key>CFBundleExecutable</key>
    <string>SwitchToAndroid</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>用来在你确认后自动重启电脑，并挂载开机菜单分区。</string>
</dict>
</plist>
PLIST

# 本地 ad-hoc 签名，避免 Gatekeeper 直接拦下（失败也不致命）
codesign --force --deep --sign - "$APP" 2>/dev/null || true

echo "好了：$APP"
echo "双击打开即可。建议拖到「应用程序」文件夹，并加入登录项（见 README）。"
