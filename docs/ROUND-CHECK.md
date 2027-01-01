# 新一轮自检（安全/性能/无障碍/离线/边界）

对象：仓库 main 77b8249。220 项逐项结果见 SELFCHECK-ROUND.txt。
初查 207/220，13 FAIL（7 致命）；修复暂存后 220/220，致命清零。未 commit。

## 修复暂存（round-upload/ 按仓库路径）
- hotspot.sh：密码文件 chmod 600、空/损坏重新生成、openssl 失败走 /dev/urandom。
- diagnostics.sh：真脱敏（/Users/用户名、序列号隐藏）+ 文件 600。
- TabletHelper/AudioEQ：定时器 tolerance 降待机唤醒；AudioEQ 退出停定时器。
- 胶囊/状态监控/剪贴板：退出停定时器。
- sheng-first-boot.sh：日志超 1MB 轮转；磁盘剩 <2GiB 警告且不标记完成。
- macos-first-setup.sh：电量 <20% 没插电提醒插电，不卡桌面。

## 查过没问题
剪贴板密钥拦截（Concealed/PEM/Bearer/sk-/AKIA/2万字上限）、指纹不读模板不联网、
lan-drop 只绑局域网+防穿越+1GB 上限（无密码是用户已知决定，未改）、
无内嵌密钥、离线首开无 curl/brew、工具内嵌 seed、swap 64GiB 防爆盘、
键盘 872/胶囊 769/小按钮 113x55、最小字号≥12、中文默认。

残余：Swift 需 CI 编译；真机耗电/离线首开需实测。
