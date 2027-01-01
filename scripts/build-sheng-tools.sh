#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 把全部 sheng 小工具在 macOS 上编译并打包成 sheng-tools.zip。
# GitHub Actions（build-tools.yml / multiboot.yml）调用本脚本，
# 用户下载产物解压即用，不用再自己传源码到平板编译。
#
# 用法：
#   sh scripts/build-sheng-tools.sh [输出目录]   # 默认 ./sheng-tools-out
# 产物（输出目录里）：
#   sheng-tools/            解压后的文件夹（8 个 .app + 脚本）
#   sheng-tools.zip         同上打包（保留可执行权限）
#   sheng-tools.zip.sha256  校验文件
#
# 环境变量：
#   SHENG_TOOLS_STUB=1  只测打包逻辑：不真编译，生成占位 .app（Linux 模拟用，
#                       产物不能在平板上运行，CI 正式构建不要设）。
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
OUT_DIR=${1:-"$REPO_DIR/sheng-tools-out"}
case "$OUT_DIR" in
  /*) ;;
  *) OUT_DIR="$(pwd)/$OUT_DIR" ;;
esac
FINAL_BUNDLE="$OUT_DIR/sheng-tools"
STUB=${SHENG_TOOLS_STUB:-0}
# 输出目录护栏：拒绝把打包目录建在根目录/主目录/仓库根这类危险位置，
# 后面替换旧包时只动 $OUT_DIR/sheng-tools 这一个明确路径。
case "$OUT_DIR" in
  /|"$HOME"|"$REPO_DIR")
    echo "错误：输出目录不能是 $OUT_DIR，请换一个专门的输出目录。" >&2; exit 1 ;;
esac
case "$FINAL_BUNDLE" in
  */sheng-tools) ;;
  *) echo "错误：打包路径异常：$FINAL_BUNDLE" >&2; exit 1 ;;
esac

# 工具清单：目录名|产物 .app 相对路径（相对工具目录）
TOOLS="
virtual-keyboard|build/ShengVirtualKeyboard.app
switch-to-android|切到安卓.app
status-monitor|状态小助手.app
control-capsule|控制胶囊.app
clipboard-history|剪贴板历史.app
screenshot-ocr|截图取字.app
tablet-helper|平板助手.app
audio-eq|音效引擎.app
"

if [ "$STUB" != "1" ] && [ "$(uname -s)" != "Darwin" ]; then
  echo "错误：编译 Swift 工具需要在 macOS 上运行（GitHub Actions 的 macos runner 即可）。" >&2
  echo "只想测打包逻辑可设 SHENG_TOOLS_STUB=1。" >&2
  exit 1
fi

echo "==> [1/4] 编译 8 个 Swift 工具..."
# 先在临时 staging 里组装，全部成功后才替换旧包；编译失败旧包/旧 zip 都保留。
mkdir -p "$OUT_DIR"
STAGE=$(mktemp -d "$OUT_DIR/.sheng-tools-stage.XXXXXX")
cleanup_stage() {
  case "${STAGE:-}" in
    */.sheng-tools-stage.*) [ -n "$STAGE" ] && [ -d "$STAGE" ] && rm -rf -- "$STAGE" ;;
  esac
}
trap cleanup_stage EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
BUNDLE="$STAGE/sheng-tools"
mkdir -p "$BUNDLE/docs"
for line in $TOOLS; do
  tool=${line%%|*}
  app_rel=${line#*|}
  app_name=$(basename "$app_rel")
  echo "--- $tool -> $app_name"
  if [ "$STUB" = "1" ]; then
    mkdir -p "$BUNDLE/$app_name/Contents/MacOS"
    printf '#!/bin/sh\necho stub\n' > "$BUNDLE/$app_name/Contents/MacOS/stub"
    chmod u+x "$BUNDLE/$app_name/Contents/MacOS/stub"
    printf '<?xml version="1.0"?><plist version="1.0"><dict/></plist>\n' \
      > "$BUNDLE/$app_name/Contents/Info.plist"
  else
    ( cd "$REPO_DIR/tools/$tool" && sh build.sh )
    src="$REPO_DIR/tools/$tool/$app_rel"
    [ -d "$src" ] || { echo "错误：$tool 编译后没找到 $src" >&2; exit 1; }
    # ditto 保留签名与权限；没有 ditto 时退回 cp -R
    if command -v ditto >/dev/null 2>&1; then
      ditto "$src" "$BUNDLE/$app_name"
    else
      cp -R "$src" "$BUNDLE/$app_name"
    fi
    # 校验：可执行文件在、架构是 arm64、签名完整（ad-hoc）
    bin=$(find "$BUNDLE/$app_name/Contents/MacOS" -type f | head -n 1)
    [ -n "$bin" ] && [ -x "$bin" ] || { echo "错误：$app_name 里没有可执行文件" >&2; exit 1; }
    if command -v lipo >/dev/null 2>&1; then
      archs=$(lipo -archs "$bin" 2>/dev/null || echo unknown)
      case "$archs" in
        *arm64*) echo "    架构 $archs OK" ;;
        *) echo "错误：$app_name 架构是 $archs，平板需要 arm64" >&2; exit 1 ;;
      esac
    fi
    if codesign --verify --deep "$BUNDLE/$app_name" 2>/dev/null; then
      echo "    签名校验 OK"
    else
      echo "错误：$app_name 签名校验没通过，停止打包（旧包保留）。" >&2
      exit 1
    fi
  fi
  [ -f "$REPO_DIR/tools/$tool/README.md" ] && \
    cp "$REPO_DIR/tools/$tool/README.md" "$BUNDLE/docs/$tool-README.md"
done

echo "==> [2/4] 放入脚本工具..."
mkdir -p "$BUNDLE/oppo-adapt"
cp "$REPO_DIR/scripts/oppo-adapt/"*.sh "$BUNDLE/oppo-adapt/"
chmod 700 "$BUNDLE/oppo-adapt/"*.sh
cp "$REPO_DIR/scripts/sheng-doctor.sh" "$BUNDLE/sheng-doctor.sh"
cp "$REPO_DIR/scripts/macos-first-setup.sh" "$BUNDLE/macos-first-setup.sh"
cp "$REPO_DIR/scripts/sheng-first-boot.sh" "$BUNDLE/sheng-first-boot.sh"
cp "$REPO_DIR/scripts/org.unixnu.sheng.firstboot.plist" "$BUNDLE/org.unixnu.sheng.firstboot.plist"
chmod 700 "$BUNDLE/sheng-doctor.sh" "$BUNDLE/macos-first-setup.sh" "$BUNDLE/sheng-first-boot.sh"
# 局域网快传 + esp 更新回滚（纯脚本，原样带上）
mkdir -p "$BUNDLE/lan-drop" "$BUNDLE/esp-ota"
cp "$REPO_DIR/tools/lan-drop/lan-drop.py" "$REPO_DIR/tools/lan-drop/start.sh" \
   "$REPO_DIR/tools/lan-drop/README.md" "$BUNDLE/lan-drop/"
cp "$REPO_DIR"/scripts/esp-ota/*.sh "$REPO_DIR/scripts/esp-ota/README.md" "$BUNDLE/esp-ota/"
chmod 700 "$BUNDLE/lan-drop/start.sh" "$BUNDLE"/esp-ota/*.sh
[ -f "$REPO_DIR/assets/wallpaper.jpg" ] && cp "$REPO_DIR/assets/wallpaper.jpg" "$BUNDLE/wallpaper.jpg"
[ -f "$REPO_DIR/tools/switch-to-android/安卓切macOS.md" ] && \
  cp "$REPO_DIR/tools/switch-to-android/安卓切macOS.md" "$BUNDLE/docs/安卓切macOS.md"

cat > "$BUNDLE/使用说明.txt" <<'EOF'
sheng 工具包（已编译好，不用自己编译）

最简单装法：
1. 把这个 sheng-tools 文件夹放到主目录（~/sheng-tools）。
2. 打开“终端”，运行：sh ~/sheng-tools/macos-first-setup.sh
   它会设中文/拼音/虚拟键盘/壁纸/省电，并把工具设为开机自动出现。
   （只想装工具不想改设置：ENABLE_CHINESE=0 ENABLE_VIRTUAL_KEYBOARD=0
     ENABLE_WALLPAPER=0 ENABLE_POWER_SAVE=0 sh ~/sheng-tools/macos-first-setup.sh）

里面有什么：
- 控制胶囊.app    底部悬浮大按钮条（键盘/切安卓/诊断/状态/锁屏/亮度）
- ShengVirtualKeyboard.app  大按键虚拟键盘（首次要开“辅助功能”权限）
- 切到安卓.app    大按钮切回安卓（点两次确认才重启）
- 状态小助手.app  菜单栏看电量/温度
- 剪贴板历史.app  菜单栏看复制过的内容
- 截图取字.app    框选截图识别中文（不要加登录项）
- 平板助手.app    旋转/刷新率/音效预设等平板功能
- 音效引擎.app    EQ预设真正生效（首次允许系统音频录制一次；崩溃自动恢复原声）
- sheng-doctor.sh 一键诊断（卡/充电慢时运行：sh ~/sheng-tools/sheng-doctor.sh）
- lan-drop/       局域网快传（sh ~/sheng-tools/lan-drop/start.sh）
- esp-ota/        引导更新失败自动回滚脚本（见里面 README）
- docs/           每个工具的详细说明

注意：
- 虚拟键盘第一次打字前，去 系统设置→隐私与安全性→辅助功能 里打开它。
- 截图取字第一次要用“屏幕录制”权限，系统会弹窗问，允许即可。
- 如果双击 app 被拦，右键点 app 选“打开”再确认一次。
- 升级工具包后，虚拟键盘的“辅助功能”和截图取字的“屏幕录制”可能要重新
  打开一次授权：工具是临时签名，每次构建签名都会变，macOS 会当成新 app。
  固定证书签名需要开发者私钥，自动构建里没有，所以没法免重新授权。
- 虚拟键盘开机自启只用“登录项”一种方式（first-setup 自动加），
  不要再另外装 LaunchAgent，两种一起会开两个键盘。
EOF

# 版本标记：方便确认平板上装的是哪一版
{
  echo "built: $(date '+%Y-%m-%d %H:%M:%S %Z' 2>/dev/null || date)"
  if command -v git >/dev/null 2>&1 && git -C "$REPO_DIR" rev-parse HEAD >/dev/null 2>&1; then
    echo "commit: $(git -C "$REPO_DIR" rev-parse HEAD)"
  fi
  [ "$STUB" = "1" ] && echo "STUB BUILD - 不能在平板上运行"
  true
} > "$BUNDLE/VERSION.txt"

# 组装成功，替换旧包（旧包先挪进 staging，替换失败挪回来）。
if [ -e "$FINAL_BUNDLE" ] || [ -L "$FINAL_BUNDLE" ]; then
  mv "$FINAL_BUNDLE" "$STAGE/old-bundle"
fi
if ! mv "$BUNDLE" "$FINAL_BUNDLE"; then
  if [ -e "$STAGE/old-bundle" ]; then mv "$STAGE/old-bundle" "$FINAL_BUNDLE"; fi
  echo "错误：新包替换旧包失败，已保留旧包。" >&2
  exit 1
fi
BUNDLE="$FINAL_BUNDLE"

echo "==> [3/4] 打包 zip（保留可执行权限）..."
rm -f "$OUT_DIR/sheng-tools.zip" "$OUT_DIR/sheng-tools.zip.sha256"
if command -v ditto >/dev/null 2>&1; then
  ( cd "$OUT_DIR" && ditto -c -k --keepParent sheng-tools sheng-tools.zip )
elif command -v zip >/dev/null 2>&1; then
  ( cd "$OUT_DIR" && zip -qr sheng-tools.zip sheng-tools )
else
  python3 - "$OUT_DIR" <<'PY'
import os, sys, zipfile
out = sys.argv[1]
with zipfile.ZipFile(os.path.join(out, "sheng-tools.zip"), "w",
                     zipfile.ZIP_DEFLATED) as z:
    for root, dirs, files in os.walk(os.path.join(out, "sheng-tools")):
        for name in files:
            full = os.path.join(root, name)
            arc = os.path.relpath(full, out)
            info = zipfile.ZipInfo.from_file(full, arc)
            info.external_attr = (os.stat(full).st_mode & 0xFFFF) << 16
            info.flag_bits |= 0x800  # UTF-8 文件名（中文 app 名）
            with open(full, "rb") as fh:
                z.writestr(info, fh.read())
PY
fi

echo "==> [4/4] 校验和与大小..."
if command -v shasum >/dev/null 2>&1; then
  ( cd "$OUT_DIR" && shasum -a 256 sheng-tools.zip > sheng-tools.zip.sha256 )
else
  ( cd "$OUT_DIR" && sha256sum sheng-tools.zip > sheng-tools.zip.sha256 )
fi
cat "$OUT_DIR/sheng-tools.zip.sha256"
du -sh "$BUNDLE" "$OUT_DIR/sheng-tools.zip" 2>/dev/null || ls -la "$OUT_DIR"
# esp 分区只有 2GiB 且 FAT32 单文件上限 4GiB；工具包正常只有几 MB，
# 超过 100MB 说明打包进了不该进的东西，直接报错拦住。
zip_bytes=$(wc -c < "$OUT_DIR/sheng-tools.zip" | tr -d ' ')
if [ "$zip_bytes" -gt 104857600 ]; then
  echo "错误：sheng-tools.zip 有 $zip_bytes 字节，超过 100MB 上限，停止。" >&2
  exit 1
fi
echo "完成：$OUT_DIR/sheng-tools.zip"
