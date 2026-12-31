#!/bin/sh
# 已弃用：虚拟键盘开机自启只用“登录项”一种方式（macos-first-setup.sh 自动加）。
# LaunchAgent 和登录项一起用会开两个键盘，所以这里不再安装。
# 如果以前装过 LaunchAgent，运行下面这句删掉它，避免双开：
#   launchctl bootout gui/$(id -u)/org.unixnu.sheng-virtual-keyboard 2>/dev/null; rm -f ~/Library/LaunchAgents/org.unixnu.sheng-virtual-keyboard.plist
echo "这个安装方式已弃用：虚拟键盘开机自启请用登录项（运行 macos-first-setup.sh 自动添加）。"
echo "以前装过 LaunchAgent 的话，按脚本注释里的命令删掉，避免开两个键盘。"
exit 0
