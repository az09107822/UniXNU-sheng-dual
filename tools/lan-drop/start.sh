#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause-Patent
# 启动局域网快传，并打印手机要打开的地址。
# 灵感来源：Puar (MIT) 的局域网快传思路，未复制其代码。
# 用法：sh start.sh        （用完按 Ctrl+C 关掉）
set -eu
cd "$(dirname "$0")"

PORT="${LAN_DROP_PORT:-8765}"

if ! command -v python3 >/dev/null 2>&1; then
    echo "没找到 python3。请先装 Xcode Command Line Tools：" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

# 先探一下本机局域网 IP，提前把地址打印出来（服务器自己也会再打印一遍）
IP="$(python3 - <<'PY' 2>/dev/null || true
import socket, ipaddress
found = ""
for probe in ("192.168.1.1", "10.0.0.1", "172.16.0.1"):
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.settimeout(0.3)
        s.connect((probe, 9))
        ip = s.getsockname()[0]
        s.close()
        if ipaddress.ip_address(ip).is_private and not ip.startswith("127."):
            found = ip
            break
    except OSError:
        pass
print(found)
PY
)"

if [ -n "$IP" ]; then
    echo "手机连同一个 Wi-Fi，浏览器打开： http://$IP:$PORT"
else
    echo "没探到局域网 IP（平板连 Wi-Fi 了吗？），服务器会再确认一次。"
fi
echo "上传的文件会存到 ~/Downloads/lan-drop"
echo "用完按 Ctrl+C 关掉。不要在公共 Wi-Fi 上开。"
echo

exec python3 lan-drop.py --port "$PORT" "$@"
