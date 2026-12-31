#!/usr/bin/env python3
# SPDX-License-Identifier: BSD-2-Clause-Patent
#
# 局域网快传 (LAN Drop) — 小米平板 6S Pro (sheng) macOS 用
#
# 灵感来源：Puar (https://github.com/ctop007/Puar, MIT 许可证) 的
# 「局域网快传」功能思路。本文件未复制 Puar 的任何代码，是用
# Python 3 标准库从零重写的轻量版本，不需要 Xcode、不装任何包。
# 不含任何代理功能。
#
# 用法：python3 lan-drop.py [--port 8765] [--dir ~/Downloads/lan-drop]
# 然后手机（和电脑/另一台平板）连同一个 Wi-Fi，浏览器打开打印出的
# 地址（如 http://192.168.1.23:8765）就能：
#   - 上传文件到平板的 ~/Downloads/lan-drop
#   - 下载平板该文件夹里的文件（把文件放进去即可共享）
#   - 互传文字：手机发的文字会进平板剪贴板（macOS 上用 pbcopy）；
#     平板剪贴板里的文字也能在网页上取走（pbpaste）。
#
# 安全设计：
#   - 只绑定本机局域网（私有网段）IP，不绑 0.0.0.0，不暴露到公网；
#     找不到局域网 IP 时退回 127.0.0.1（只能本机用）并明确提示。
#   - 只接受来自私有网段 / 本机的连接。
#   - 文件名清洗 + 只取 basename + 解析后必须仍在共享目录内，
#     防目录穿越（../ 之类一律拒绝）。
#   - 单个文件上传上限默认 1 GB（--max-mb 可改），文字上限 10 万字。
#   - 没有账号密码：同一 Wi-Fi 里的人都能传。用完按 Ctrl+C 关掉，
#     不要在公共 Wi-Fi 上开。

import argparse
import ipaddress
import json
import mimetypes
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, unquote, urlparse

DEFAULT_PORT = 8765
DEFAULT_MAX_MB = 1024          # 单文件上限 1 GB
MAX_TEXT_CHARS = 100_000       # 互传文字上限
CHUNK = 256 * 1024

# 共享文字（手机 <-> 平板）。进程内保存，同时落一份 clipboard.txt
# 在共享目录里，方便平板上直接打开看；macOS 上还会同步到系统剪贴板。
_shared_text = ""
_shared_lock = threading.Lock()


# ---------------------------------------------------------------- IP

def is_private_or_loopback(ip_str):
    try:
        ip = ipaddress.ip_address(ip_str)
    except ValueError:
        return False
    return ip.is_private or ip.is_loopback


def detect_lan_ip():
    """找本机局域网 IPv4。找不到返回 None。"""
    candidates = []
    # 方法一：UDP connect 到局域网网关方向，不真正发包，问系统选哪个出口
    for probe in ("192.168.1.1", "10.0.0.1", "172.16.0.1"):
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.settimeout(0.3)
                s.connect((probe, 9))
                candidates.append(s.getsockname()[0])
        except OSError:
            pass
    # 方法二：主机名解析出的地址
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None,
                                       socket.AF_INET):
            candidates.append(info[4][0])
    except OSError:
        pass
    for ip in candidates:
        try:
            addr = ipaddress.ip_address(ip)
        except ValueError:
            continue
        if addr.is_private and not addr.is_loopback:
            return ip
    return None


# ------------------------------------------------------------ 文件名

_BAD_CHARS = re.compile(r'[\x00-\x1f\x7f/\\:*?"<>|]')


def sanitize_filename(name):
    """把客户端给的文件名清洗成安全的 basename；不合法返回 None。"""
    if not name:
        return None
    # 只取最后一段，去掉任何目录成分（含 Windows 反斜杠路径）
    name = name.replace("\\", "/").rsplit("/", 1)[-1]
    name = _BAD_CHARS.sub("_", name).strip()
    name = name.strip(". ")          # 不要隐藏文件、不要 "." / ".."
    if not name or name in (".", ".."):
        return None
    # 限长但保留扩展名（按字节算，避免多字节中文超文件系统上限）
    if len(name.encode("utf-8")) > 180:
        stem, dot, ext = name.rpartition(".")
        if dot and len(ext) <= 16:
            stem = stem.encode("utf-8")[:150].decode("utf-8", "ignore")
            name = stem + "." + ext
        else:
            name = name.encode("utf-8")[:180].decode("utf-8", "ignore")
    return name


def unique_path(directory, filename):
    """重名时自动加 (1)、(2)…，不覆盖已有文件。"""
    path = directory / filename
    if not path.exists():
        return path
    stem, dot, ext = filename.rpartition(".")
    if not dot:
        stem, ext = filename, ""
    for i in range(1, 10000):
        cand = directory / (f"{stem} ({i}).{ext}" if ext
                            else f"{stem} ({i})")
        if not cand.exists():
            return cand
    raise OSError("重名文件太多了")


def safe_join(directory, filename):
    """清洗 + 解析后必须仍在 directory 内，否则返回 None。"""
    clean = sanitize_filename(filename)
    if clean is None:
        return None
    base = directory.resolve()
    target = (base / clean).resolve()
    if target.parent != base:        # 只允许共享目录直属文件，不进子目录
        return None
    return target


def human_size(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024.0
    return f"{n:.1f} GB"


# ------------------------------------------------------------ 剪贴板

def system_clipboard_set(text):
    """macOS：把文字放进系统剪贴板。失败静默（网页里仍能看到）。"""
    if sys.platform != "darwin" or not shutil.which("pbcopy"):
        return False
    try:
        subprocess.run(["pbcopy"], input=text.encode("utf-8"),
                       timeout=5, check=True)
        return True
    except (OSError, subprocess.SubprocessError):
        return False


def system_clipboard_get():
    if sys.platform != "darwin" or not shutil.which("pbpaste"):
        return None
    try:
        out = subprocess.run(["pbpaste"], capture_output=True,
                             timeout=5, check=True)
        return out.stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return None


# ------------------------------------------------------------ 网页

PAGE = """<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>局域网快传</title>
<style>
 body{font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;
      margin:0;padding:16px;background:#f5f5f7;color:#111;font-size:18px}
 h1{font-size:28px;margin:8px 0 4px}
 .sub{color:#555;margin-bottom:20px}
 .card{background:#fff;border-radius:16px;padding:20px;margin-bottom:16px;
       box-shadow:0 1px 4px rgba(0,0,0,.08)}
 h2{font-size:22px;margin:0 0 12px}
 button,.bigbtn{display:block;width:100%;box-sizing:border-box;
   font-size:22px;padding:18px;border:0;border-radius:14px;
   background:#0071e3;color:#fff;text-align:center;cursor:pointer;
   margin:10px 0;text-decoration:none}
 button.gray{background:#e8e8ed;color:#111}
 textarea{width:100%;box-sizing:border-box;font-size:18px;padding:12px;
   border:1px solid #ccc;border-radius:12px;min-height:110px}
 #status{font-size:18px;min-height:26px;color:#0a7d2c;word-break:break-all}
 ul{list-style:none;padding:0;margin:0}
 li{padding:12px 0;border-bottom:1px solid #eee;font-size:18px;
    word-break:break-all}
 li a{color:#0071e3;text-decoration:none;font-size:20px}
 .size{color:#777;font-size:15px}
 progress{width:100%;height:22px;display:none}
</style></head><body>
<h1>局域网快传</h1>
<div class="sub">手机和平板在同一个 Wi-Fi 下就能互传，不用流量。</div>

<div class="card">
 <h2>① 把文件传到平板</h2>
 <label class="bigbtn" for="file">📁 选择文件上传</label>
 <input id="file" type="file" multiple style="display:none">
 <progress id="bar" max="100" value="0"></progress>
 <div id="status"></div>
</div>

<div class="card">
 <h2>② 下载平板上的文件</h2>
 <ul id="files"><li>加载中…</li></ul>
 <button class="gray" onclick="loadFiles()">刷新列表</button>
</div>

<div class="card">
 <h2>③ 互传文字</h2>
 <textarea id="text" placeholder="在这里粘贴或输入文字"></textarea>
 <button onclick="sendText()">发送到平板（进平板剪贴板）</button>
 <button class="gray" onclick="getText()">取平板发来的文字</button>
 <button class="gray" onclick="copyText()">复制上面文字</button>
</div>

<script>
const statusEl=document.getElementById('status');
const bar=document.getElementById('bar');
function say(t){statusEl.textContent=t;}

document.getElementById('file').addEventListener('change',async e=>{
  const files=[...e.target.files]; e.target.value='';
  for(let i=0;i<files.length;i++){
    const f=files[i];
    say('正在上传 ('+(i+1)+'/'+files.length+')：'+f.name);
    try{ await upload(f); say('✅ 已传到平板：'+f.name); }
    catch(err){ say('❌ 上传失败：'+f.name+'（'+err.message+'）'); }
  }
  bar.style.display='none'; loadFiles();
});

function upload(f){
  return new Promise((resolve,reject)=>{
    const xhr=new XMLHttpRequest();
    xhr.open('POST','/upload?name='+encodeURIComponent(f.name));
    xhr.upload.onprogress=e=>{
      if(e.lengthComputable){bar.style.display='block';
        bar.value=Math.round(e.loaded/e.total*100);} };
    xhr.onload=()=>{ (xhr.status>=200&&xhr.status<300)
      ? resolve() : reject(new Error(xhr.responseText||xhr.status)); };
    xhr.onerror=()=>reject(new Error('网络中断'));
    xhr.send(f);
  });
}

async function loadFiles(){
  const ul=document.getElementById('files');
  try{
    const r=await fetch('/api/files'); const list=await r.json();
    if(!list.length){ul.innerHTML='<li>平板共享文件夹是空的。'+
      '把文件放进平板的「下载/lan-drop」文件夹，这里就能下载。</li>';return;}
    ul.innerHTML=list.map(f=>'<li><a href="/download?name='+
      encodeURIComponent(f.name)+'">⬇ '+escapeHtml(f.name)+'</a> '+
      '<span class="size">'+f.size+'</span></li>').join('');
  }catch(e){ ul.innerHTML='<li>列表加载失败，点下面刷新试试。</li>'; }
}
function escapeHtml(s){const d=document.createElement('div');
  d.textContent=s;return d.innerHTML;}

async function sendText(){
  const t=document.getElementById('text').value;
  if(!t.trim()){say('先输入文字再发送。');return;}
  const r=await fetch('/api/text',{method:'POST',
    headers:{'Content-Type':'text/plain; charset=utf-8'},body:t});
  say(r.ok?'✅ 文字已发到平板剪贴板，直接粘贴就行。':'❌ 发送失败。');
}
async function getText(){
  const r=await fetch('/api/text'); const d=await r.json();
  document.getElementById('text').value=d.text||'';
  say(d.text?'已取到平板的文字，点「复制上面文字」即可。'
            :'平板还没发文字过来。');
}
async function copyText(){
  const t=document.getElementById('text');
  try{ await navigator.clipboard.writeText(t.value); say('✅ 已复制。'); }
  catch(e){ t.select(); document.execCommand('copy'); say('✅ 已复制。'); }
}
loadFiles();
</script></body></html>
"""


# ------------------------------------------------------------ 服务器

class Handler(BaseHTTPRequestHandler):
    server_version = "LanDrop/1.0"
    protocol_version = "HTTP/1.1"

    # -- 基础 --
    def log_message(self, fmt, *args):   # 简洁中文日志
        sys.stderr.write("[快传] %s - %s\n" % (self.client_address[0],
                                               fmt % args))

    def _client_allowed(self):
        return is_private_or_loopback(self.client_address[0])

    def _send(self, code, body, content_type="text/plain; charset=utf-8",
              extra=None):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Cache-Control", "no-store")
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def _json(self, code, obj):
        self._send(code, json.dumps(obj, ensure_ascii=False),
                   "application/json; charset=utf-8")

    # -- 路由 --
    def do_GET(self):
        if not self._client_allowed():
            return self._send(403, "只允许局域网访问")
        parsed = urlparse(self.path)
        if parsed.path == "/":
            return self._send(200, PAGE, "text/html; charset=utf-8",
                              {"Content-Security-Policy":
                               "default-src 'self'; style-src 'unsafe-inline';"
                               " script-src 'unsafe-inline'"})
        if parsed.path == "/api/files":
            return self._list_files()
        if parsed.path == "/api/text":
            return self._get_text()
        if parsed.path == "/download":
            name = parse_qs(parsed.query).get("name", [""])[0]
            return self._download(name)
        return self._send(404, "没有这个页面")

    do_HEAD = do_GET

    def do_POST(self):
        if not self._client_allowed():
            return self._send(403, "只允许局域网访问")
        parsed = urlparse(self.path)
        if parsed.path == "/upload":
            name = parse_qs(parsed.query).get("name", [""])[0]
            return self._upload(name)
        if parsed.path == "/api/text":
            return self._set_text()
        return self._send(404, "没有这个页面")

    # -- 功能 --
    def _list_files(self):
        share = self.server.share_dir
        items = []
        try:
            entries = sorted(share.iterdir(),
                             key=lambda p: p.stat().st_mtime, reverse=True)
        except OSError:
            entries = []
        for p in entries:
            if p.is_file() and not p.name.startswith("."):
                items.append({"name": p.name,
                              "size": human_size(p.stat().st_size)})
        self._json(200, items)

    def _download(self, name):
        target = safe_join(self.server.share_dir, unquote(name))
        if target is None or not target.is_file():
            return self._send(404, "文件不存在")
        size = target.stat().st_size
        ctype = mimetypes.guess_type(target.name)[0] \
            or "application/octet-stream"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(size))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header(
            "Content-Disposition",
            "attachment; filename*=UTF-8''" + quote(target.name))
        self.end_headers()
        if self.command == "HEAD":
            return
        with open(target, "rb") as f:
            shutil.copyfileobj(f, self.wfile, CHUNK)

    def _upload(self, name):
        clean = sanitize_filename(unquote(name))
        if clean is None:
            self.close_connection = True
            return self._send(400, "文件名不合法")
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length <= 0:
            return self._send(411, "没有收到文件内容")
        if length > self.server.max_bytes:
            self.close_connection = True
            return self._send(
                413, "文件太大，上限 %s" % human_size(self.server.max_bytes))
        share = self.server.share_dir
        share.mkdir(parents=True, exist_ok=True)
        dest = unique_path(share, clean)
        tmp = share / (".uploading-" + dest.name + ".part")
        remaining = length
        try:
            with open(tmp, "wb") as f:
                while remaining > 0:
                    chunk = self.rfile.read(min(CHUNK, remaining))
                    if not chunk:
                        raise OSError("连接中断，文件没传完")
                    f.write(chunk)
                    remaining -= len(chunk)
            tmp.replace(dest)
        except OSError as e:
            tmp.unlink(missing_ok=True)
            return self._send(500, "保存失败：%s" % e)
        print("收到文件：%s（%s）→ %s" % (dest.name, human_size(length), dest))
        self._json(200, {"ok": True, "name": dest.name})

    def _set_text(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length > MAX_TEXT_CHARS * 4:      # UTF-8 最多 4 字节/字
            self.close_connection = True
            return self._send(413, "文字太长")
        raw = self.rfile.read(length) if length else b""
        text = raw.decode("utf-8", "replace")[:MAX_TEXT_CHARS]
        global _shared_text
        with _shared_lock:
            _shared_text = text
        in_clipboard = system_clipboard_set(text)
        try:
            self.server.share_dir.mkdir(parents=True, exist_ok=True)
            (self.server.share_dir / "clipboard.txt").write_text(
                text, encoding="utf-8")
        except OSError:
            pass
        print("收到文字 %d 字%s" % (len(text),
                                    "，已进平板剪贴板" if in_clipboard else ""))
        self._json(200, {"ok": True, "clipboard": in_clipboard})

    def _get_text(self):
        # 优先给平板当前剪贴板（平板上刚复制的），取不到再给上次互传的
        text = system_clipboard_get()
        if not text:
            with _shared_lock:
                text = _shared_text
        self._json(200, {"text": (text or "")[:MAX_TEXT_CHARS]})


def main(argv=None):
    try:
        sys.stdout.reconfigure(line_buffering=True)
    except (AttributeError, ValueError):
        pass
    ap = argparse.ArgumentParser(description="局域网快传（手机 <-> 平板）")
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--dir", default=str(Path.home() / "Downloads" / "lan-drop"),
                    help="上传/共享文件夹（默认 ~/Downloads/lan-drop）")
    ap.add_argument("--max-mb", type=int, default=DEFAULT_MAX_MB,
                    help="单个文件上传上限 MB（默认 1024）")
    ap.add_argument("--host", default=None,
                    help="手动指定绑定 IP（必须是局域网/本机地址）")
    args = ap.parse_args(argv)

    host = args.host or detect_lan_ip()
    if host is None:
        host = "127.0.0.1"
        print("⚠️ 没找到局域网 IP（平板连 Wi-Fi 了吗？），"
              "先只在本机开，手机连不上。连上 Wi-Fi 后重启本程序。")
    elif not is_private_or_loopback(host):
        print("拒绝绑定非局域网地址 %s：快传只在家里 Wi-Fi 里用。" % host,
              file=sys.stderr)
        return 2

    share_dir = Path(args.dir).expanduser()
    share_dir.mkdir(parents=True, exist_ok=True)

    server = ThreadingHTTPServer((host, args.port), Handler)
    server.share_dir = share_dir
    server.max_bytes = max(1, args.max_mb) * 1024 * 1024
    server.daemon_threads = True

    print("=" * 52)
    print("局域网快传已启动")
    print("手机连同一个 Wi-Fi，浏览器打开：")
    print()
    print("    http://%s:%d" % (host, args.port))
    print()
    print("上传的文件存到：%s" % share_dir)
    print("想给手机下载的文件，也放进这个文件夹。")
    print("用完在这个窗口按 Ctrl+C 关掉。不要在公共 Wi-Fi 上开。")
    print("=" * 52)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n已关闭快传。")
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
