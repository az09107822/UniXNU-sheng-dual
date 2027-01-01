# 原生 HyperOS 双系统兼容（大白话）

小米平板 6S Pro（16GB/1TB）：安卓 HyperOS + macOS 双系统，项目间无冲突。

## 分区：互不碰数据
- 安卓 userdata 128GiB：macOS 永不刷、永不写
- macOS unixnu 约 821GiB：安卓不碰
- esp 约 2GiB：两边共用，只放开机菜单引导，不格式化

## 安卓升级 OTA
- OTA 可能覆盖开机引导，升完菜单可能没了；不删两边数据
- 升前确认电脑有 esp/uefi 备份；升完没菜单按一键安装重刷 boot_a
- 查：`native-compat.sh ota-check`

## 指纹
- 同一颗电源键指纹，两边各录各的，模板不互通（安全设计）
- macOS 录入在系统设置，安卓录入在 HyperOS 设置

## 充电
- 安卓：120W HyperCharge 原生快充
- macOS：PD 快充（ucsi-delay 修复），互不影响

## 切系统
- mac→安卓：切到安卓 app 大按钮，或开机菜单选 HyperOS，或按住音量上
- 安卓→mac：开机菜单选 macOS；root 可用一键脚本写一次性标志

## 时间同步
- mac 默认时区上海 + 网络对时（first-setup 自动），切系统时间不乱
- 手动：`native-compat.sh time`

## 文件互访
- 共享交换文件夹在 esp 上（FAT32，单文件<4GB）：`native-compat.sh shared`
- 大文件用局域网快传；安卓数据分区 mac 不直读（加密，正常）

## 不能兼容（如实）
- 安卓应用不能在 mac 跑，mac 应用不能在安卓跑
- 指纹模板、Apple Pay、安卓支付互不通
- HyperOS OTA 后引导需可能重刷（见上）
