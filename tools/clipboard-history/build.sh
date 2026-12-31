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

# 先编译到临时位置，全部成功后才替换旧版；失败不毁旧版。
BUILD_TMP=$(mktemp -d "./.sheng-build.XXXXXX")
APP_TMP="$BUILD_TMP/$APP"
cleanup_build_tmp() {
    case "${BUILD_TMP:-}" in
        ./.sheng-build.*|*/.sheng-build.*) [ -n "$BUILD_TMP" ] && [ -d "$BUILD_TMP" ] && rm -rf -- "$BUILD_TMP" ;;
    esac
}
trap cleanup_build_tmp EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
mkdir -p "$APP_TMP/Contents/MacOS"

swiftc -O -target arm64-apple-macos13.0 -framework AppKit \
    -o "$APP_TMP/Contents/MacOS/$BIN" ClipboardHistory.swift

cat > "$APP_TMP/Contents/Info.plist" <<'PLIST'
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

# 本地 ad-hoc 签名，避免 Gatekeeper 直接拦下；签名失败即停，不交付没签好的包。
if ! codesign --force --deep --sign - "$APP_TMP"; then
    echo "错误：签名失败，停止，旧版未动。" >&2
    exit 1
fi

# 编译+签名都成功后才替换旧版；替换失败把旧版挪回来。
if [ -e "$APP" ] || [ -L "$APP" ]; then
    mv "$APP" "$BUILD_TMP/old.app"
fi
if ! mv "$APP_TMP" "$APP"; then
    if [ -e "$BUILD_TMP/old.app" ]; then mv "$BUILD_TMP/old.app" "$APP"; fi
    echo "错误：新版替换旧版失败，已保留旧版。" >&2
    exit 1
fi

echo "好了：$APP"
echo "双击打开后看屏幕右上角菜单栏的「剪贴板」。建议加入登录项，开机自动出现。"
