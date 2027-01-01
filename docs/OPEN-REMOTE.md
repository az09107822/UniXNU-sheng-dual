# 一键远程 Open Remote（通用开放版，任何 Mac 可用，默认关）

一键开/关 SSH 远程登录 + USB 串口状态。所有人都能用，不绑定任何人的账号。

## 安装（大白话，一次就行）
1. 把 `scripts/open-remote/open-remote.sh` 拷到你的 Mac。
2. 终端运行：`sh install.sh`（把命令装成 `open-remote`）。
   或直接用：`sh open-remote.sh status`，不装也能用。
3. 本系统用户不用装：平板助手里有「一键远程SSH」大按钮，清数据重装也在。

## 怎么用
1. 开启：`open-remote enable`（或点大按钮确认）。
2. 屏幕显示连接命令和**随机强密码，只显示这一次**，马上抄好/截图。
3. 另一台电脑上 `ssh openremote@这台Mac的IP`，输密码；sudo 密码也是它。
4. 用完关闭：`open-remote disable`，账号和密码一起作废。
5. 看状态：`open-remote status`。忘了密码：先关再开，生成新密码。

## 连接器：用你自己的账号（重要）
- 一键远程本身**不绑定作者账号**，不连任何人的服务器，密码只在你这台 Mac 上生成。
- 想从外网连：装 Tailscale，**用你自己的 Tailscale 账号**登录这台 Mac 和你的电脑，
  然后 `ssh openremote@这台Mac的Tailscale地址`。别人用各自的账号，互不影响。
- 想用 GitHub 连接器管理仓库：**用你自己的 GitHub 账号**连接、选你自己的仓库。
  连不上时先用网页版 GitHub，不影响一键远程使用。
- 不要把你的 Tailscale/GitHub 账号、密码、令牌发给任何人，也不要用别人的账号登录。

## 为什么不用日常账号登录
日常账号可能免密码或弱密码，拿它开 SSH，同一 Wi-Fi 的人可能直接进来。
所以用专用隐藏账号 `openremote`：sshd 只允许它，日常账号和 root 一律拒绝，
空密码拒绝。关闭时删账号、删家目录、关远程登录、撤配置，日常账号不受影响。
旧版 `shengremote` 账号在关闭时一并清理（兼容旧系统）。

## 安全规矩
- 默认关，绝不自动开启；必须本人亲手开。
- 密码 20 位随机，只显示一次，不写日志、不写 defaults、不落盘。
- 只在可信网络开启，用完马上关。

## USB 串口
状态里报告这台 Mac 看到的串口设备（/dev/cu.usbserial* 等）。
插数据线、电脑端打开串口即可输命令；没看到设备时如实说没看到，不假装开启。

## 两种连接都搞定
USB 串口 + SSH/Tailscale 完整说明见 `docs/BOTH-CONNECT.md`；
给电脑 AI 的串口整段指令见 `docs/USB-SERIAL-FOR-AI.md`。
