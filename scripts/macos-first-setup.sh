#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# macOS 首次设置（sheng）：中文界面 + 拼音输入法、虚拟键盘、爪子图壁纸、
# 可选省电（熄屏后台唤醒关掉、屏幕几分钟自动熄）。
# 在 macOS 里运行一次：sh macos-first-setup.sh
# 每一项都可以单独开关，默认全开；不想开的在命令前加变量关掉，例如：
#   ENABLE_CHINESE=0 sh macos-first-setup.sh           # 不要中文
#   ENABLE_VIRTUAL_KEYBOARD=0 sh macos-first-setup.sh  # 不要虚拟键盘
#   ENABLE_WALLPAPER=0 sh macos-first-setup.sh         # 不要壁纸
#   ENABLE_POWER_SAVE=0 sh macos-first-setup.sh        # 不要省电段（整段跳过）
#   ENABLE_INSTALL_TOOLS=0 sh macos-first-setup.sh     # 不要自动装工具包
#   ENABLE_LOGIN_ITEMS=0 sh macos-first-setup.sh       # 工具不要开机自动出现
# 工具包：自动找已编译好的 sheng-tools（本脚本同目录 / SHENGESP 卷 / 下载文件夹），
# 装到 ~/sheng-tools 并把常用工具加入登录项。找不到只提示，不报错。
# 省电段里每一小项也能单独关（见下面 POWER_SAVE_* 变量）；
# 省电段要用 sudo 改电源设置，会让你输一次开机密码（输的时候不显示，正常）。
# 可重复运行。中文界面要注销重新登录（或重启）才生效。
# 虚拟键盘有两种：系统自带辅助功能键盘（本脚本开启），和
# tools/virtual-keyboard 的悬浮大按键键盘（二选一即可，见其 README）。
set -eu

ENABLE_CHINESE=${ENABLE_CHINESE:-1}
ENABLE_VIRTUAL_KEYBOARD=${ENABLE_VIRTUAL_KEYBOARD:-1}
ENABLE_WALLPAPER=${ENABLE_WALLPAPER:-1}
ENABLE_POWER_SAVE=${ENABLE_POWER_SAVE:-1}
ENABLE_INSTALL_TOOLS=${ENABLE_INSTALL_TOOLS:-1}
ENABLE_LOGIN_ITEMS=${ENABLE_LOGIN_ITEMS:-1}
# 省电小项（只在 ENABLE_POWER_SAVE=1 时生效，每项可单独关）：
POWER_SAVE_POWERNAP=${POWER_SAVE_POWERNAP:-1}          # 1=关 powernap（熄屏后台唤醒同步）
POWER_SAVE_TCPKEEPALIVE=${POWER_SAVE_TCPKEEPALIVE:-1}  # 1=关 tcpkeepalive（熄屏保持网络唤醒）
POWER_SAVE_DISPLAYSLEEP_MIN=${POWER_SAVE_DISPLAYSLEEP_MIN:-5}  # 几分钟自动熄屏；0=不改这一项

# 幂等备份：重复运行不覆盖最初的备份。
# backup_once <源> <备份路径>：备份已存在就跳过（保留最初那份）。
backup_once() {
  if [ -e "$1" ] && [ ! -e "$2" ]; then
    cp -R "$1" "$2" && echo "已备份原来的：$1 -> $2（重复运行不会覆盖这份最初备份）"
  fi
}
# backup_timestamped <文件>：备份名带时间戳，每次一份，互不覆盖。
backup_timestamped() {
  if [ -f "$1" ]; then
    _bak="$1.bak-$(date +%Y%m%d-%H%M%S)-$$"
    cp "$1" "$_bak" && echo "已备份原来的文件：$_bak"
  fi
}

# --- 中文界面 + 拼音输入法 --------------------------------------------------
if [ "$ENABLE_CHINESE" = "1" ]; then
  defaults write NSGlobalDomain AppleLanguages -array "zh-Hans-CN" "en-CN"
  defaults write NSGlobalDomain AppleLocale -string "zh_CN"
  defaults write NSGlobalDomain AppleMeasurementUnits -string "Centimeters"
  defaults write NSGlobalDomain AppleMetricUnits -bool true
  defaults write NSGlobalDomain AppleTemperatureUnit -string "Celsius"
  sudo defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array "zh-Hans-CN" "en-CN" 2>/dev/null || true
  defaults write com.apple.HIToolbox AppleEnabledInputSources -array \
    '{ "InputSourceKind" = "Keyboard Layout"; "KeyboardLayout ID" = 252; "KeyboardLayout Name" = ABC; }' \
    '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
  defaults write com.apple.HIToolbox AppleSelectedInputSources -array \
    '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
  defaults write com.apple.HIToolbox AppleCurrentKeyboardLayoutInputSourceID -string "com.apple.keylayout.ABC"
  echo "中文界面和拼音已设置，注销重新登录后生效。"
fi

# --- 虚拟键盘（系统辅助功能键盘）--------------------------------------------
if [ "$ENABLE_VIRTUAL_KEYBOARD" = "1" ]; then
  defaults write com.apple.universalaccess virtualKeyboardOnOff -bool true
  defaults write com.apple.TextInputMenu visible -bool true
  echo "虚拟键盘已开启。"
fi

# --- 爪子图壁纸 ---------------------------------------------------------------
if [ "$ENABLE_WALLPAPER" = "1" ]; then
  SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  WALLPAPER=""
  for candidate in "$SCRIPT_DIR/wallpaper.jpg" "$SCRIPT_DIR/../assets/wallpaper.jpg" "$HOME/Pictures/wallpaper.jpg"; do
    if [ -f "$candidate" ]; then
      WALLPAPER="$candidate"
      break
    fi
  done
  if [ -n "$WALLPAPER" ]; then
    mkdir -p "$HOME/Pictures"
    if [ -f "$HOME/Pictures/MieJianguo-wallpaper.jpg" ] && \
       ! cmp -s "$WALLPAPER" "$HOME/Pictures/MieJianguo-wallpaper.jpg"; then
      backup_timestamped "$HOME/Pictures/MieJianguo-wallpaper.jpg"
    fi
    cp "$WALLPAPER" "$HOME/Pictures/MieJianguo-wallpaper.jpg"
    osascript -e "tell application \"System Events\" to set picture of every desktop to \"$HOME/Pictures/MieJianguo-wallpaper.jpg\"" 2>/dev/null || \
      echo "壁纸已保存到 ~/Pictures/MieJianguo-wallpaper.jpg，没自动生效的话在系统设置>壁纸里选它。"
  else
    echo "没找到 wallpaper.jpg，跳过壁纸。"
  fi
fi

# --- 省电（可选，默认开；每一小项可单独关）----------------------------------
# 只关“熄屏时后台唤醒”类设置和设自动熄屏，不做任何性能改动。
# 借鉴 OPPO Pad Mini 项目 iPadOS 化思路里“待机别乱唤醒、省电优先”的一面，
# 实现走 macOS 公开 pmset，不依赖其驱动。改电源设置要 sudo 输一次密码。
# 想恢复：sudo pmset -a powernap 1 / sudo pmset -a tcpkeepalive 1 /
#         sudo pmset -a displaysleep 10（分钟数按自己习惯改）
if [ "$ENABLE_POWER_SAVE" = "1" ]; then
  echo "省电设置：接下来可能让你输开机密码（输的时候屏幕上不显示，输完按回车）。"
  if [ "$POWER_SAVE_POWERNAP" = "1" ]; then
    sudo pmset -a powernap 0 2>/dev/null \
      && echo "已关 powernap（熄屏时不再后台唤醒同步，待机更省电）。" \
      || echo "powernap 没改成功（密码不对或系统不支持），跳过，不影响其他设置。"
  fi
  if [ "$POWER_SAVE_TCPKEEPALIVE" = "1" ]; then
    sudo pmset -a tcpkeepalive 0 2>/dev/null \
      && echo "已关 tcpkeepalive（熄屏时不再保持网络唤醒）。" \
      || echo "tcpkeepalive 没改成功，跳过，不影响其他设置。"
  fi
  case "$POWER_SAVE_DISPLAYSLEEP_MIN" in
    ''|*[!0-9]*)
      echo "POWER_SAVE_DISPLAYSLEEP_MIN 不是数字，跳过自动熄屏设置。" ;;
    0)
      echo "自动熄屏这一项按你的设置不改。" ;;
    *)
      sudo pmset -a displaysleep "$POWER_SAVE_DISPLAYSLEEP_MIN" 2>/dev/null \
        && echo "已设为 ${POWER_SAVE_DISPLAYSLEEP_MIN} 分钟没操作就自动熄屏。" \
        || echo "自动熄屏没改成功，跳过，不影响其他设置。" ;;
  esac
fi

# --- 工具包自动安装（已编译好的 sheng-tools）--------------------------------
# 来源优先级：SHENG_TOOLS_ZIP 环境变量 > 本脚本同目录 > esp 分区
# （只认卷标为 SHENGESP 的卷：/Volumes/SHENGESP/sheng-tools/sheng-tools.zip，
#   刷引导时随 esp-bundle 带过来；别的卷上有同名文件也不认，防装错/装到假包）
# > ~/Downloads。装到 ~/sheng-tools，控制胶囊等工具按这个位置互相查找。
# 工具包旁边有 .sha256 校验文件时必须先验，验不过就停装。
if [ "$ENABLE_INSTALL_TOOLS" = "1" ]; then
  TOOLS_DEST="$HOME/sheng-tools"
  SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
  TOOLS_ZIP=""
  TOOLS_SRC_DIR=""
  for candidate in \
    "${SHENG_TOOLS_ZIP:-}" \
    "$SCRIPT_DIR/sheng-tools.zip" \
    "$SCRIPT_DIR/../sheng-tools/sheng-tools.zip" \
    /Volumes/SHENGESP/sheng-tools/sheng-tools.zip \
    "$HOME/Downloads/sheng-tools.zip"; do
    if [ -n "$candidate" ] && [ -f "$candidate" ]; then
      TOOLS_ZIP="$candidate"
      break
    fi
  done
  if [ -z "$TOOLS_ZIP" ]; then
    for candidate in "$SCRIPT_DIR/sheng-tools" /Volumes/SHENGESP/sheng-tools; do
      if [ -d "$candidate" ] && ls "$candidate"/*.app >/dev/null 2>&1; then
        TOOLS_SRC_DIR="$candidate"
        break
      fi
    done
  fi

  if [ "$SCRIPT_DIR" = "$TOOLS_DEST" ] && ls "$TOOLS_DEST"/*.app >/dev/null 2>&1; then
    echo "工具包已经在 ~/sheng-tools，不用再装。"
  elif [ -n "$TOOLS_ZIP" ]; then
    echo "找到工具包：$TOOLS_ZIP"
    # 有 .sha256 就必须验：对不上说明文件坏了或被换过，停装，别装坏包。
    if [ -f "$TOOLS_ZIP.sha256" ]; then
      EXPECTED_SHA=$(awk 'NR==1 {print tolower($1)}' "$TOOLS_ZIP.sha256" 2>/dev/null || echo "")
      ACTUAL_SHA=""
      if command -v shasum >/dev/null 2>&1; then
        ACTUAL_SHA=$(shasum -a 256 "$TOOLS_ZIP" 2>/dev/null | awk '{print tolower($1)}')
      elif command -v sha256sum >/dev/null 2>&1; then
        ACTUAL_SHA=$(sha256sum "$TOOLS_ZIP" 2>/dev/null | awk '{print tolower($1)}')
      fi
      case "$EXPECTED_SHA" in
        *[!0-9a-f]*|'')
          echo "⚠️ 工具包的校验文件（$TOOLS_ZIP.sha256）读不懂，没法确认这个包是好的，先不装了。" >&2
          echo "把工具包和它的 .sha256 文件重新下载/拷贝一份，再运行一次本脚本。" >&2
          exit 1 ;;
      esac
      if [ "${#EXPECTED_SHA}" -ne 64 ] || [ -z "$ACTUAL_SHA" ] || [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
        echo "⚠️ 工具包校验没通过：文件内容和校验码对不上，可能是下载/拷贝时坏了，也可能被换过。" >&2
        echo "为了安全，这次不装了。把 $TOOLS_ZIP 删掉重新下载/拷贝一份，再运行一次本脚本。" >&2
        exit 1
      fi
      echo "工具包校验通过（sha256 对得上），正在装到 ~/sheng-tools ..."
    else
      echo "（这个工具包旁边没有 .sha256 校验文件，没法验真伪，照常安装。）"
      echo "正在装到 ~/sheng-tools ..."
    fi
    TMP_UNZIP=$(mktemp -d "${TMPDIR:-/tmp}/sheng-tools-unzip.XXXXXX")
    if ditto -x -k "$TOOLS_ZIP" "$TMP_UNZIP" 2>/dev/null || unzip -q -o "$TOOLS_ZIP" -d "$TMP_UNZIP"; then
      if [ -d "$TMP_UNZIP/sheng-tools" ]; then TOOLS_SRC_DIR="$TMP_UNZIP/sheng-tools"; else TOOLS_SRC_DIR="$TMP_UNZIP"; fi
      if ls "$TOOLS_DEST"/*.app >/dev/null 2>&1; then
        backup_once "$TOOLS_DEST" "$HOME/sheng-tools.first-backup"
      fi
      mkdir -p "$TOOLS_DEST"
      ditto "$TOOLS_SRC_DIR" "$TOOLS_DEST" 2>/dev/null || cp -R "$TOOLS_SRC_DIR"/. "$TOOLS_DEST"/
      echo "工具包已装到 ~/sheng-tools。"
    else
      echo "工具包解压失败，跳过。手动解压 $TOOLS_ZIP 到 ~/sheng-tools 也可以。"
    fi
    case "$TMP_UNZIP" in
      */sheng-tools-unzip.*)
        [ -n "$TMP_UNZIP" ] && [ -d "$TMP_UNZIP" ] && rm -rf -- "$TMP_UNZIP" ;;
    esac
  elif [ -n "$TOOLS_SRC_DIR" ]; then
    echo "找到工具文件夹：$TOOLS_SRC_DIR，正在装到 ~/sheng-tools ..."
    if ls "$TOOLS_DEST"/*.app >/dev/null 2>&1; then
      backup_once "$TOOLS_DEST" "$HOME/sheng-tools.first-backup"
    fi
    mkdir -p "$TOOLS_DEST"
    ditto "$TOOLS_SRC_DIR" "$TOOLS_DEST" 2>/dev/null || cp -R "$TOOLS_SRC_DIR"/. "$TOOLS_DEST"/
    echo "工具包已装到 ~/sheng-tools。"
  else
    echo "没找到已编译的工具包（sheng-tools.zip），跳过工具安装。"
    echo "拿到工具包后放到 ~/Downloads 或 ~/sheng-tools，再运行一次本脚本即可。"
  fi

  if ls "$TOOLS_DEST"/*.app >/dev/null 2>&1; then
    # FAT32/下载过来的文件可能丢可执行权限、带隔离标记，统一修好
    chmod +x "$TOOLS_DEST"/*.sh "$TOOLS_DEST"/lan-drop/start.sh "$TOOLS_DEST"/esp-ota/*.sh 2>/dev/null || true
    for app in "$TOOLS_DEST"/*.app; do
      chmod +x "$app"/Contents/MacOS/* 2>/dev/null || true
    done
    xattr -dr com.apple.quarantine "$TOOLS_DEST" 2>/dev/null || true

    if [ "$ENABLE_LOGIN_ITEMS" = "1" ]; then
      # 开机自动出现：控制胶囊/状态/剪贴板/虚拟键盘。
      # 截图取字不要加（开机就框选），切到安卓不要加（防误触）。
      EXISTING=$(osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null || echo "")
      for app_name in "控制胶囊" "状态小助手" "剪贴板历史" "ShengVirtualKeyboard"; do
        app_path="$TOOLS_DEST/$app_name.app"
        [ -d "$app_path" ] || continue
        case ", $EXISTING," in
          *", $app_name,"*) echo "登录项已有：$app_name" ;;
          *)
            if osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$app_path\", hidden:false}" >/dev/null 2>&1; then
              echo "已加入登录项（开机自动出现）：$app_name"
            else
              echo "登录项没加成功：$app_name（可在系统设置>通用>登录项手动加）"
            fi
            ;;
        esac
      done
    fi
    echo "提醒：虚拟键盘第一次打字前，去 系统设置→隐私与安全性→辅助功能 打开 ShengVirtualKeyboard。"
  fi
fi

echo "完成。注销重新登录（或重启）后全部生效。"
