#!/bin/sh
# 构建 ShengVirtualKeyboard.app（大按钮悬浮虚拟键盘）。
#
# 用法（在平板的 macOS 里，或任意 Apple Silicon Mac 上）：
#   ./build.sh              只构建到 ./build/ShengVirtualKeyboard.app
#   INSTALL=1 ./build.sh    构建并安装到 ~/Applications/
#
# 说明：
# - 只用公开 API（AppKit + Carbon TIS），目标 macOS 14+，arm64。
# - ad-hoc 签名（codesign --sign -）：没有开发者证书也能跑；
#   代价是每次重新构建后，辅助功能授权可能要重新打开一次（见 README）。
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OUT_DIR="$SCRIPT_DIR/build"
APP="$OUT_DIR/ShengVirtualKeyboard.app"

if [ "$(uname -s)" != "Darwin" ]; then
    echo "错误：这个脚本只能在 macOS 里运行（需要 swiftc 和 AppKit）。" >&2
    exit 1
fi
if ! command -v swiftc >/dev/null 2>&1; then
    echo "错误：找不到 swiftc。请先安装 Xcode 或命令行工具（xcode-select --install）。" >&2
    exit 1
fi

SDK=$(xcrun --sdk macosx --show-sdk-path)

echo "==> [1/3] 编译 Swift 源码..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O \
    -target arm64-apple-macos14.0 \
    -sdk "$SDK" \
    "$SCRIPT_DIR/Sources/main.swift" \
    -framework AppKit -framework Carbon \
    -o "$APP/Contents/MacOS/ShengVirtualKeyboard"

echo "==> [2/3] 组装 .app..."
cp "$SCRIPT_DIR/Info.plist" "$APP/Contents/Info.plist"

echo "==> [3/3] ad-hoc 签名..."
codesign --force --deep --sign - "$APP"

echo "构建完成：$APP"

if [ "${INSTALL:-0}" = "1" ]; then
    DEST="$HOME/Applications/ShengVirtualKeyboard.app"
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    echo "已安装到：$DEST"
    echo "下一步：打开它，然后按 README 给它开“辅助功能”权限。"
fi
