#!/bin/sh
# 构建 ShengVirtualKeyboard.app（大按钮悬浮虚拟键盘）。
#
# 用法（在平板的 macOS 里，或任意 Apple Silicon Mac 上）：
#   ./build.sh              只构建到 ./build/ShengVirtualKeyboard.app
#   INSTALL=1 ./build.sh    构建并安装到 ~/Applications/
#
# 说明：
# - 只用公开 API（AppKit + Carbon TIS），目标 macOS 13+，arm64（与其它工具统一）。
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

mkdir -p "$OUT_DIR"
# 先编译到临时位置，全部成功后才替换旧版；失败不毁旧版。
BUILD_TMP=$(mktemp -d "$OUT_DIR/.sheng-build.XXXXXX")
APP_TMP="$BUILD_TMP/ShengVirtualKeyboard.app"
cleanup_build_tmp() {
    case "${BUILD_TMP:-}" in
        */.sheng-build.*) [ -n "$BUILD_TMP" ] && [ -d "$BUILD_TMP" ] && rm -rf -- "$BUILD_TMP" ;;
    esac
}
trap cleanup_build_tmp EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
echo "==> [1/3] 编译 Swift 源码..."
mkdir -p "$APP_TMP/Contents/MacOS" "$APP_TMP/Contents/Resources"
swiftc -O \
    -target arm64-apple-macos13.0 \
    -sdk "$SDK" \
    "$SCRIPT_DIR/Sources/main.swift" \
    -framework AppKit -framework Carbon \
    -o "$APP_TMP/Contents/MacOS/ShengVirtualKeyboard"

echo "==> [2/3] 组装 .app..."
cp "$SCRIPT_DIR/Info.plist" "$APP_TMP/Contents/Info.plist"

echo "==> [3/3] ad-hoc 签名..."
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

echo "构建完成：$APP"

if [ "${INSTALL:-0}" = "1" ]; then
    DEST="$HOME/Applications/ShengVirtualKeyboard.app"
    mkdir -p "$HOME/Applications"
    # 先复制到临时位置，成功后才替换已安装的旧版，失败不毁旧版。
    INSTALL_TMP=$(mktemp -d "$HOME/Applications/.sheng-install.XXXXXX")
    if ditto "$APP" "$INSTALL_TMP/ShengVirtualKeyboard.app" 2>/dev/null || { rm -rf -- "$INSTALL_TMP/ShengVirtualKeyboard.app"; cp -R "$APP" "$INSTALL_TMP/ShengVirtualKeyboard.app"; }; then
        if [ -e "$DEST" ] || [ -L "$DEST" ]; then mv "$DEST" "$INSTALL_TMP/old.app"; fi
        if ! mv "$INSTALL_TMP/ShengVirtualKeyboard.app" "$DEST"; then
            if [ -e "$INSTALL_TMP/old.app" ]; then mv "$INSTALL_TMP/old.app" "$DEST"; fi
            echo "错误：安装替换失败，已保留旧版。" >&2
            case "$INSTALL_TMP" in */.sheng-install.*) rm -rf -- "$INSTALL_TMP" ;; esac
            exit 1
        fi
    else
        echo "错误：复制到 ~/Applications 失败，旧版未动。" >&2
        case "$INSTALL_TMP" in */.sheng-install.*) rm -rf -- "$INSTALL_TMP" ;; esac
        exit 1
    fi
    case "$INSTALL_TMP" in */.sheng-install.*) rm -rf -- "$INSTALL_TMP" ;; esac

    echo "已安装到：$DEST"
    echo "下一步：打开它，然后按 README 给它开“辅助功能”权限。"
fi
