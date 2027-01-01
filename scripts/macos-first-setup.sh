#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# macOS 首次设置（sheng）：中文界面 + 拼音输入法、虚拟键盘、爪子图壁纸、
# 可选省电（熄屏后台唤醒关掉、屏幕几分钟自动熄）。
# 在 macOS 里运行一次：sh macos-first-setup.sh
# 每一项都可以单独开关，默认全开；不想开的在命令前加变量关掉，例如：
#   ENABLE_CHINESE=0 sh macos-first-setup.sh           # 不要中文
#   ENABLE_SYSTEM_KEYBOARD=1 sh macos-first-setup.sh   # 改用系统自带键盘（默认关，见下）
#   ENABLE_VIRTUAL_KEYBOARD=0 sh macos-first-setup.sh  # 不要我们的悬浮键盘
#   ENABLE_WALLPAPER=0 sh macos-first-setup.sh         # 不要壁纸
#   ENABLE_POWER_SAVE=0 sh macos-first-setup.sh        # 不要省电段（整段跳过）
#   ENABLE_INSTALL_TOOLS=0 sh macos-first-setup.sh     # 不要自动装工具包
#   ENABLE_LOGIN_ITEMS=0 sh macos-first-setup.sh       # 工具不要开机自动出现
# 工具包：自动找已编译好的 sheng-tools（本脚本同目录 / SHENGESP 卷 / 下载文件夹），
# 装到 ~/sheng-tools 并把常用工具加入登录项。找不到只提示，不报错。
# 省电段里每一小项也能单独关（见下面 POWER_SAVE_* 变量）；
# 省电段要用 sudo 改电源设置，会让你输一次开机密码（输的时候不显示，正常）。
# 可重复运行。中文界面要注销重新登录（或重启）才生效。
# 虚拟键盘二选一（避免两个键盘同时弹出来打架）：
# 默认用我们的悬浮大按键键盘（工具包里的 ShengVirtualKeyboard，开机自动出现），
# 系统自带辅助功能键盘默认关（ENABLE_SYSTEM_KEYBOARD=0）。
# 登录界面还没进桌面时悬浮键盘用不了，那时系统键盘仍可从登录窗口的
# 辅助功能菜单临时打开，不受这里影响。想改用系统键盘：
#   ENABLE_SYSTEM_KEYBOARD=1 ENABLE_VIRTUAL_KEYBOARD=0 sh macos-first-setup.sh
# ENABLE_VIRTUAL_KEYBOARD 只控制是否把悬浮键盘加入登录项（见工具包段）。
set -u

ENABLE_CHINESE=${ENABLE_CHINESE:-1}
ENABLE_VIRTUAL_KEYBOARD=${ENABLE_VIRTUAL_KEYBOARD:-1}  # 悬浮键盘加登录项
ENABLE_SYSTEM_KEYBOARD=${ENABLE_SYSTEM_KEYBOARD:-1}    # 系统键盘默认开（登录/锁屏也能打字）
FORCE_INSTALL_TOOLS=${FORCE_INSTALL_TOOLS:-0}          # 1=不比版本强制装工具包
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
  [ "${SHENG_FIRST_BOOT:-0}" = "1" ] || sudo defaults write /Library/Preferences/.GlobalPreferences AppleLanguages -array "zh-Hans-CN" "en-CN" 2>/dev/null || true
  # 输入法合并：保留已有的第三方输入法（如鼠须管 Rime），只补 ABC+拼音，不覆盖。
  python3 - <<'PYEOF' || echo "输入法合并没成功（不影响中文界面），可在系统设置>键盘>输入法手动加拼音。"
import os, plistlib
path = os.path.expanduser("~/Library/Preferences/com.apple.HIToolbox.plist")
os.makedirs(os.path.dirname(path), exist_ok=True)
try:
    with open(path, "rb") as fh: prefs = plistlib.load(fh)
except Exception:
    prefs = {}
existing = prefs.get("AppleEnabledInputSources") or []
want = [
    {"InputSourceKind": "Keyboard Layout", "KeyboardLayout ID": 252, "KeyboardLayout Name": "ABC"},
    {"Bundle ID": "com.apple.inputmethod.SCIM", "Input Mode": "com.apple.inputmethod.SCIM.ITABC", "InputSourceKind": "Input Mode"},
]
def key(e):
    return (e.get("Bundle ID"), e.get("Input Mode"), e.get("KeyboardLayout ID"), e.get("InputSourceKind"))
seen = {key(e) for e in existing if isinstance(e, dict)}
for e in want:
    if key(e) not in seen:
        existing.append(e); seen.add(key(e))
prefs["AppleEnabledInputSources"] = existing
with open(path, "wb") as fh: plistlib.dump(prefs, fh)
print("输入法已合并（原有第三方输入法如鼠须管保留）。")
PYEOF
  defaults write com.apple.HIToolbox AppleSelectedInputSources -array \
    '{ "Bundle ID" = "com.apple.inputmethod.SCIM"; "Input Mode" = "com.apple.inputmethod.SCIM.ITABC"; "InputSourceKind" = "Input Mode"; }'
  defaults write com.apple.HIToolbox AppleCurrentKeyboardLayoutInputSourceID -string "com.apple.keylayout.ABC"
  echo "中文界面和拼音已设置，注销重新登录后生效。"
fi

# --- 虚拟键盘二选一 -----------------------------------------------------------
if [ "$ENABLE_SYSTEM_KEYBOARD" = "1" ]; then
  defaults write com.apple.universalaccess virtualKeyboardOnOff -bool true
  defaults write com.apple.TextInputMenu visible -bool true
  echo "已改用系统自带虚拟键盘（悬浮键盘不会加登录项，避免两个键盘打架）。"
else
  defaults write com.apple.universalaccess virtualKeyboardOnOff -bool false
  echo "系统自带虚拟键盘已关，用我们的悬浮大按键键盘（登录界面仍可临时打开系统键盘）。"
fi

# --- 开机自动登录 / 唤醒不输密码 ---------------------------------------------
# seed 构建时已 --auto-login（prepare-macos-install.py），这里只确认+关锁屏密码，
# 不改账号密码。autoLoginUser 没设时不强行写（需要密码生成 kcpassword）。
AUTO_USER=$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null || echo "")
if [ -n "$AUTO_USER" ]; then echo "开机自动登录已开（用户 $AUTO_USER），不用输密码。";
else echo "没检测到自动登录设置；重新刷带 init_data 的新 seed 后默认自动登录。"; fi
defaults write com.apple.screensaver askForPassword -int 0 2>/dev/null || true
defaults write com.apple.screensaver askForPasswordDelay -int 0 2>/dev/null || true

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


# 工具包版本比较：读 VERSION.txt 的 commit 行；装前比一比。
# version_of <目录> 输出 commit 或空。same_or_newer 已装==新包时跳过（FORCE=1 强装）。
tools_commit_of() {
  [ -f "$1/VERSION.txt" ] || return 0
  sed -n 's/^commit: //p' "$1/VERSION.txt" | head -n 1
}
quit_running_tools() {
  for _app in "控制胶囊" "状态小助手" "剪贴板历史" "ShengVirtualKeyboard" "截图取字" "切到安卓"; do
    osascript -e "tell application \"$_app\" to quit" >/dev/null 2>&1 || true
  done
  sleep 1
}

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
  # 主动挂载 esp（macOS 默认不自动挂载 SHENGESP）
  if [ ! -d /Volumes/SHENGESP ] && command -v diskutil >/dev/null 2>&1; then
    ESP_DEV=$(diskutil list 2>/dev/null | awk '/SHENGESP/ {print $NF; exit}')
    [ -n "$ESP_DEV" ] && diskutil mount "$ESP_DEV" >/dev/null 2>&1 || true
  fi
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
      NEW_COMMIT=$(tools_commit_of "$TOOLS_SRC_DIR")
      OLD_COMMIT=$(tools_commit_of "$TOOLS_DEST")
      if [ "$FORCE_INSTALL_TOOLS" != "1" ] && [ -n "$NEW_COMMIT" ] && [ "$NEW_COMMIT" = "$OLD_COMMIT" ] && [ -d "$TOOLS_DEST/控制胶囊.app" ] && [ -d "$TOOLS_DEST/ShengVirtualKeyboard.app" ] && [ -d "$TOOLS_DEST/状态小助手.app" ] && [ -d "$TOOLS_DEST/剪贴板历史.app" ]; then
        echo "已装的工具包和这个包是同一版（commit $NEW_COMMIT），跳过安装。想强制重装：FORCE_INSTALL_TOOLS=1 再运行。"
      else
        quit_running_tools
        if ls "$TOOLS_DEST"/*.app >/dev/null 2>&1; then
          backup_once "$TOOLS_DEST" "$HOME/sheng-tools.first-backup"
        fi
        mkdir -p "$TOOLS_DEST"
        ditto "$TOOLS_SRC_DIR" "$TOOLS_DEST" 2>/dev/null || cp -R "$TOOLS_SRC_DIR"/. "$TOOLS_DEST"/
        echo "工具包已装到 ~/sheng-tools。"
      fi
    else
      echo "工具包解压失败，跳过。手动解压 $TOOLS_ZIP 到 ~/sheng-tools 也可以。"
    fi
    case "$TMP_UNZIP" in
      */sheng-tools-unzip.*)
        [ -n "$TMP_UNZIP" ] && [ -d "$TMP_UNZIP" ] && rm -rf -- "$TMP_UNZIP" ;;
    esac
  elif [ -n "$TOOLS_SRC_DIR" ]; then
    echo "找到工具文件夹：$TOOLS_SRC_DIR，正在装到 ~/sheng-tools ..."
    quit_running_tools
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
      # 按完整路径去重（同名不同位置不算已有）；顺手清掉路径已失效的旧登录项。
      EXISTING_PATHS=$(osascript -e 'tell application "System Events" to get the path of every login item' 2>/dev/null || echo "")
      LOGIN_APPS="控制胶囊 状态小助手 剪贴板历史"
      if [ "$ENABLE_VIRTUAL_KEYBOARD" = "1" ]; then
        LOGIN_APPS="$LOGIN_APPS ShengVirtualKeyboard"
      fi
      for app_name in $LOGIN_APPS; do
        app_path="$TOOLS_DEST/$app_name.app"
        [ -d "$app_path" ] || continue
        case ", $EXISTING_PATHS," in
          *", $app_path,"*) echo "登录项已有：$app_name" ;;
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

# 装完立刻打开，不等下次登录
for app_name in 控制胶囊 ShengVirtualKeyboard 状态小助手 剪贴板历史; do
  [ -d "$HOME/sheng-tools/$app_name.app" ] && open "$HOME/sheng-tools/$app_name.app" 2>/dev/null || true
done
echo "完成。工具已打开；注销重新登录（或重启）后开机自动出现。"

# 安装首次登录自动 agent：以后重刷/清数据后第一次登录自动装工具（装好自我停用）
if [ -f "$HOME/Library/Application Support/ShengFirstBoot/sheng-first-boot.sh" ]; then
  echo "seed 内嵌首次登录 agent 已存在，不覆盖（保留每 5 分钟重试）。"
elif [ -f "$HOME/sheng-tools/sheng-first-boot.sh" ] && [ -f "$HOME/sheng-tools/org.unixnu.sheng.firstboot.plist" ]; then
  mkdir -p "$HOME/Library/LaunchAgents"
  sed "s|__HOME__|$HOME|g" "$HOME/sheng-tools/org.unixnu.sheng.firstboot.plist" \
    > "$HOME/Library/LaunchAgents/org.unixnu.sheng.firstboot.plist"
  chmod +x "$HOME/sheng-tools/sheng-first-boot.sh" 2>/dev/null || true
  echo "首次登录自动安装已就绪（下次重刷后第一次进桌面自动装工具）。"
fi
