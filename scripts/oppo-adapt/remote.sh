#!/bin/sh
# 一键远程 Open Remote（通用开放版，任何 Mac 可用，默认关）：
# 一键开/关 SSH 远程登录，并报告 USB 串口设备状态。
# 默认保持关闭，必须本人亲手开启（安全默认，不自动裸奔）。
#
# 为什么不用日常账号登录 SSH：日常账号可能免密码或弱密码，
# 拿它开 SSH 等于同 Wi-Fi 任何人可能进这台 Mac。改用专用隐藏账号
# openremote：开启时生成随机强密码，只在开启那一次显示，不写日志、
# 不写 defaults、不落盘；sshd 只允许 openremote，你的日常账号 和 root
# 一律拒绝。关闭时删账号、删家目录、关远程登录、撤 sshd 硬化配置，
# 日常账号全程不动。旧版 shengremote 账号/配置在关闭时一并清理（兼容）。
# 用法: remote.sh [status|enable|disable|toggle|serial|tailscale]
# serial/tailscale 只看状态（只读），不开启任何东西、不替用户登录账号。
set -u
cmd=${1:-status}
case "$cmd" in status|enable|disable|toggle|serial|tailscale) ;; *) echo "用法: remote.sh [status|enable|disable|toggle|serial|tailscale]" >&2; exit 2;; esac

B=org.openremote
RUSER=openremote
# 路径可用环境变量覆盖（仅供自检假环境模拟，真机用默认值）
SYSTEMSETUP=${OPEN_REMOTE_SYSTEMSETUP:-${SHENG_REMOTE_SYSTEMSETUP:-/usr/sbin/systemsetup}}
DSCL=${OPEN_REMOTE_DSCL:-${SHENG_REMOTE_DSCL:-/usr/bin/dscl}}
SSHD=${OPEN_REMOTE_SSHD:-${SHENG_REMOTE_SSHD:-/usr/sbin/sshd}}
SSHD_DROPIN=${OPEN_REMOTE_SSHD_DROPIN:-${SHENG_REMOTE_SSHD_DROPIN:-/etc/ssh/sshd_config.d/99-open-remote.conf}}
LEGACY_DROPIN=/etc/ssh/sshd_config.d/99-sheng-remote.conf
LEGACY_USER=shengremote
HOME_BASE=${OPEN_REMOTE_HOME_BASE:-${SHENG_REMOTE_HOME_BASE:-/Users}}
RHOME="$HOME_BASE/$RUSER"
SUDO=${OPEN_REMOTE_SUDO:-${SHENG_REMOTE_SUDO:-sudo}}

ssh_on() { "$SYSTEMSETUP" -getremotelogin 2>/dev/null | grep -qi 'on$'; }
user_exists() { "$DSCL" . -read "/Users/$RUSER" >/dev/null 2>&1; }
legacy_exists() { "$DSCL" . -read "/Users/$LEGACY_USER" >/dev/null 2>&1; }
is_enabled() { ssh_on && user_exists; }

lan_ip() {
  for i in en0 en1 en2; do
    ip=$(ipconfig getifaddr "$i" 2>/dev/null) && [ -n "$ip" ] && { echo "$ip"; return; }
  done
  echo ""
}
serial_devs() {
  # USB 串口控制台设备（电脑插线后 mac 侧出现的 cu 设备）；只报状态不假装开启
  ls /dev/cu.usbserial* /dev/cu.usbmodem* /dev/cu.SLAB* /dev/cu.wchusbserial* 2>/dev/null | tr '\n' ' '
}

if [ "$cmd" = serial ]; then
  # USB 串口状态（只读）：只报 mac 侧看到的串口设备，不开启、不假装已通。
  # 串口能不能通以电脑端 COM 口出现且能看到输出为准（见 docs/USB-SERIAL-FOR-AI.md）。
  sd=$(serial_devs)
  td=$(ls /dev/tty.usbserial* /dev/tty.usbmodem* /dev/tty.SLAB* /dev/tty.wchusbserial* 2>/dev/null | tr '\n' ' ')
  if [ -n "$sd" ]; then echo "USB串口: 已看到设备 $sd"
  else echo "USB串口: 没看到串口设备（插上数据线、电脑端开串口后再看）"; fi
  [ -n "$td" ] && echo "tty设备: $td"
  echo "电脑端: Windows 设备管理器找新 COM 口，参数先用 115200 8N1，无流控。"
  echo "乱码或无输出就停下回报，不要乱试波特率、不要发二进制。完整指令见 docs/USB-SERIAL-FOR-AI.md"
  exit 0
fi

if [ "$cmd" = tailscale ]; then
  # Tailscale 状态（只读）：各自用自己的账号，本脚本不登录、不收集账号/令牌。
  # 诊断/状态里不打印 Tailscale 地址全串，防截图外泄私人网络信息。
  if [ -d /Applications/Tailscale.app ] || command -v tailscale >/dev/null 2>&1; then
    echo "Tailscale: 已安装（请用你自己的账号登录平板和你的电脑）"
    if ifconfig 2>/dev/null | grep -q 'inet 100\.'; then
      echo "Tailscale: 看起来已连接（有 100 开头的私人地址，地址不在这里打印）"
      echo "连接命令: ssh $RUSER@平板的Tailscale地址（地址在 Tailscale 里看）"
    else
      echo "Tailscale: 还没连上（打开 Tailscale 用你自己的账号登录并批准设备）"
    fi
  else
    echo "Tailscale: 没装。想外网连 SSH 就装 Tailscale，用你自己的账号登录。"
    echo "不装也能用：同一 Wi-Fi 直接 ssh，或用 USB 串口（docs/USB-SERIAL-FOR-AI.md）。"
  fi
  echo "规矩: 各自用自己的账号，不要用别人的，不要把账号/密码/令牌给任何人。"
  exit 0
fi

if [ "$cmd" = status ]; then
  if is_enabled; then echo "一键远程: 已开（SSH 只允许 $RUSER，你的日常账号/root 拒绝）"
  elif ssh_on; then echo "一键远程: 警告——远程登录开着但专用账号不存在，请点关闭再重新开启"
  else echo "一键远程: 已关（默认关，要用时运行 open-remote enable 或点「一键远程SSH」）"; fi
  legacy_exists && echo "提示: 发现旧版远程账号，运行 disable 会一并清理"
  ip=$(lan_ip); host=$(hostname 2>/dev/null || echo mac)
  [ -n "$ip" ] && echo "连接命令: ssh $RUSER@$ip（或 ssh $RUSER@$host.local）"
  echo "开启时间: $(defaults read "$B" enabled-at 2>/dev/null || echo 无)"
  sd=$(serial_devs)
  if [ -n "$sd" ]; then echo "USB串口: 已看到设备 $sd（电脑端打开串口即可输命令）"
  else echo "USB串口: 没看到串口设备（插上数据线、电脑端开串口后再看）"; fi
  exit 0
fi

if [ "$cmd" = toggle ]; then
  if is_enabled || ssh_on; then cmd=disable; else cmd=enable; fi
fi

if [ "$cmd" = enable ]; then
  if is_enabled; then
    echo "一键远程已经开着。密码只在开启那一次显示过，忘了就先关闭再重新开启，会生成新密码。"
    exit 0
  fi
  # 随机强密码：20 位，去掉易混字符；只存内存变量，绝不写日志/defaults/文件
  PW=$(LC_ALL=C tr -dc 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789' </dev/urandom | head -c 20)
  [ "${#PW}" = "20" ] || { echo "生成密码失败，未开启" >&2; exit 1; }
  # 建专用隐藏管理员账号（sudo 用同一随机密码；日常账号不动）
  if ! user_exists; then
    uid=599
    while "$DSCL" . -search /Users UniqueID "$uid" 2>/dev/null | grep -q .; do uid=$((uid + 1)); done
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" || { echo "建远程账号失败，未开启" >&2; exit 1; }
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" UserShell /bin/zsh
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" RealName "Open Remote"
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" UniqueID "$uid"
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" PrimaryGroupID 20
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" NFSHomeDirectory "$RHOME"
    "$SUDO" "$DSCL" . -create "/Users/$RUSER" IsHidden 1
    "$SUDO" mkdir -p "$RHOME"
    "$SUDO" chown "$RUSER:staff" "$RHOME" 2>/dev/null || "$SUDO" chown "$RUSER" "$RHOME"
    "$SUDO" chmod 700 "$RHOME"
    "$SUDO" "$DSCL" . -append /Groups/admin GroupMembership "$RUSER"
  fi
  # 设密码走 pty 交互输入，密码不进命令行参数（ps 看不到）、不进日志
  OPEN_REMOTE_PW="$PW" "$SUDO" /usr/bin/python3 - "$DSCL" "$RUSER" <<'PYEOF' || { echo "设远程密码失败，未开启（账号已建，可点关闭清理）" >&2; exit 1; }
import os, pty, sys, time
dscl, user, pw = sys.argv[1], sys.argv[2], os.environ["OPEN_REMOTE_PW"]
pid, fd = pty.fork()
if pid == 0:
    os.execv(dscl, [dscl, ".", "-passwd", "/Users/" + user])
time.sleep(0.5)
os.write(fd, (pw + "\n").encode()); time.sleep(0.5)
os.write(fd, (pw + "\n").encode())
_, status = os.waitpid(pid, 0)
sys.exit(os.waitstatus_to_exitcode(status))
PYEOF
  # sshd 硬化 drop-in：只允许 openremote，空密码/root 一律拒绝
  "$SUDO" mkdir -p "$(dirname "$SSHD_DROPIN")"
  printf '%s\n' \
    '# open one-key remote (remote.sh) - removed on disable' \
    "AllowUsers $RUSER" \
    'PermitEmptyPasswords no' \
    'PermitRootLogin no' \
    'PasswordAuthentication yes' \
    'PubkeyAuthentication yes' \
    'MaxAuthTries 3' \
    'LoginGraceTime 30' \
    'X11Forwarding no' | "$SUDO" tee "$SSHD_DROPIN" >/dev/null
  "$SUDO" chmod 600 "$SSHD_DROPIN"
  if ! "$SUDO" "$SSHD" -t 2>/dev/null; then
    "$SUDO" rm -f "$SSHD_DROPIN"
    echo "sshd 配置校验没过，已撤配置，未开启" >&2; exit 1
  fi
  "$SUDO" "$SYSTEMSETUP" -setremotelogin on >/dev/null 2>&1
  if ! ssh_on; then echo "远程登录没打开成功，请看 remote.sh status" >&2; exit 1; fi
  defaults write "$B" enabled -bool true
  defaults write "$B" enabled-at -string "$(date '+%Y-%m-%d %H:%M:%S')"
  ip=$(lan_ip); host=$(hostname 2>/dev/null || echo mac)
  sd=$(serial_devs)
  echo "✅ 一键远程已开"
  echo "连接命令: ssh $RUSER@${ip:-$host.local}"
  echo "密码（只显示这一次，马上抄好/截图，关掉窗口就没了）: $PW"
  echo "sudo 密码也是它。用完运行 open-remote disable 关闭，账号和密码一起作废。"
  if [ -n "$sd" ]; then echo "USB串口: 已看到 $sd"; else echo "USB串口: 暂没看到设备，插线后 remote.sh status 再看"; fi
  PW=""
  exit 0
fi

# disable：关远程登录、撤配置、删账号和家目录，恢复开启前状态
"$SUDO" "$SYSTEMSETUP" -setremotelogin off >/dev/null 2>&1 || true
"$SUDO" rm -f "$SSHD_DROPIN" "$LEGACY_DROPIN"
if legacy_exists; then
  "$SUDO" "$DSCL" . -delete /Groups/admin GroupMembership "$LEGACY_USER" 2>/dev/null || true
  "$SUDO" "$DSCL" . -delete "/Users/$LEGACY_USER" 2>/dev/null || true
  [ -d "$HOME_BASE/$LEGACY_USER" ] && "$SUDO" rm -rf "$HOME_BASE/$LEGACY_USER"
fi
if user_exists; then
  "$SUDO" "$DSCL" . -delete /Groups/admin GroupMembership "$RUSER" 2>/dev/null || true
  "$SUDO" "$DSCL" . -delete "/Users/$RUSER" 2>/dev/null || true
fi
# 家目录只删确切路径，防变量为空误删
[ "$RHOME" = "$HOME_BASE/openremote" ] && [ -d "$RHOME" ] && "$SUDO" rm -rf "$RHOME"
defaults write "$B" enabled -bool false
defaults delete "$B" enabled-at 2>/dev/null || true
defaults write org.unixnu.sheng.remote enabled -bool false 2>/dev/null || true
defaults delete org.unixnu.sheng.remote enabled-at 2>/dev/null || true
if ssh_on; then echo "警告：远程登录还没关掉，请到系统设置-通用-共享里手动关" >&2; exit 1; fi
echo "一键远程已关：SSH 关闭、远程账号和密码已作废、日常账号不受影响。"
