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

swiftc -O -target arm64-apple-macos13.0 -framework AppKit -o "$APP_TMP/Contents/MacOS/$BIN" ControlCapsule.swift

cat > "$APP_TMP/Contents/Info.plist" <<'PLIST'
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

if [ "${INSTALL:-0}" = "1" ]; then
    DEST="$HOME/Applications/$APP"
    mkdir -p "$HOME/Applications"
    # 先复制到临时位置，成功后才替换已安装的旧版，失败不毁旧版。
    INSTALL_TMP=$(mktemp -d "$HOME/Applications/.sheng-install.XXXXXX")
    if ditto "$APP" "$INSTALL_TMP/$APP" 2>/dev/null || { rm -rf -- "$INSTALL_TMP/$APP"; cp -R "$APP" "$INSTALL_TMP/$APP"; }; then
        if [ -e "$DEST" ] || [ -L "$DEST" ]; then mv "$DEST" "$INSTALL_TMP/old.app"; fi
        if ! mv "$INSTALL_TMP/$APP" "$DEST"; then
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
fi
echo "双击打开即可。建议加入登录项，开机自动出现（见 README）。"
