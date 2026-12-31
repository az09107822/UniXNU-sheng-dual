# 安卓切回 macOS（说明）

小米平板 6S Pro（sheng）双系统，在安卓（HyperOS）里想回 macOS 时看这页。

## 不用 root 的办法（推荐，先用这个）

1. 正常重启平板。
2. 开机菜单出现后，用**音量键**选 macOS 那一项，按**电源键**确认。
3. 如果菜单倒计时快结束了还没选，先按一下音量键打断倒计时，再慢慢选。

注意：如果之前在 macOS 里用「切到安卓」app 切过来、且还没恢复默认，
开机菜单倒计时结束会自动进安卓。所以想回 macOS 时要在倒计时内按键选，
进了 macOS 后打开「切到安卓」app，它会自动把默认恢复成 macOS。

没有 root 时，安卓普通 app 没有权限改开机相关设置，
所以「安卓里点一个按钮直达 macOS」在无 root 下做不到，只能靠开机菜单选。
这是正常现象，不是坏了。

## 需要 root 的方案（标注清楚：要 root，没 root 不要试）

> ⚠️ 以下需要 root（Magisk 等）。没有 root 就跳过这一节，用上面的办法。
> 改错 esp 分区文件可能导致开机菜单异常，动手前先备份。

思路和 macOS 侧 app 对称：安卓 root 后能挂载 esp 分区，
把 `EFI/UniXNU/unixnu.toml` 的 `[boot] default` 改回 macOS 项
（通常是 `"xnu"`），再重启，菜单倒计时后自动进 macOS。

在 root 终端（或 adb root shell）里大致是：

```sh
# 1. 确认 esp 分区（先看 by-name 指向，别猜）
ls -l /dev/block/by-name/esp

# 2. 挂载
mkdir -p /mnt/esp
mount -t vfat /dev/block/by-name/esp /mnt/esp

# 3. 先备份，再看现在的 default 是什么
cp /mnt/esp/EFI/UniXNU/unixnu.toml /mnt/esp/EFI/UniXNU/unixnu.toml.bak-android
grep -A3 '^\[boot\]' /mnt/esp/EFI/UniXNU/unixnu.toml

# 4. 把 default 改回 "xnu"（只改 [boot] 段那一行，改完 grep 检查）
#    若文件头有 "# switch-to-android prev_default=..." 一行，
#    说明 macOS 侧 app 改过，prev_default 就是要恢复的值，恢复后删掉那行。

# 5. sync 后卸载，再重启
sync
umount /mnt/esp
reboot
```

要点：

- 只改 `default`（和需要时的 `timeout`），不要动其他行，
  不要改 `EFI/UniXNU` 目录结构，不要在安卓里格式化 esp。
- 改完必须 `sync` 再卸载，否则 FAT32 文件可能没落盘。
- 若改坏了：进 TWRP 挂载 esp，把 `.bak-android` 或 macOS 侧留的
  `.bak-switch` 备份拷回 `unixnu.toml`；或按 `docs/一键安装.md`
  重新拷贝 esp-bundle 的 `EFI/`。
- 另一种 root 思路是直接写 SPMI SDAM `0x7149` 一次性标志
  （`0xA2` = 下次进 macOS，见 `firmware/selector/bootflag.h`），
  但安卓侧写 SDAM 的可靠入口（nvmem 节点等）本仓库未验证，
  且写错可能影响 ABL 重启原因，**不建议**，真机验证前不要尝试。

## 真机待验证点

1. HyperOS root 后 `/dev/block/by-name/esp` 是否存在、vfat 挂载是否可写。
2. 安卓侧改 `default` 后重启，菜单是否按预期自动进 macOS。
3. 上面 SDAM 直写方案在 sheng 安卓侧是否有安全入口（未验证，勿试）。
