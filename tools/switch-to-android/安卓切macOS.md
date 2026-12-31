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

## 需要 root 的方案一：一键脚本写一次性标志（推荐，待真机验证）

> ⚠️ 需要 root（Magisk / KernelSU 等）。没有 root 就跳过，用上面的办法。

同目录 `android-switch-to-macos.sh`：写 SPMI SDAM `0x7149`
一次性标志 `0xA2`（下次进 macOS），selector 开机时消费它直进
macOS，之后自动恢复默认，不改任何分区文件。写法适配自
Snapdragon8Elite-Hackintosh 的 `tooling/switch/bootflag.sh`
（BSD-2-Clause-Patent）：安卓 root 后经 nvmem 节点
（`sdam@7100` 偏移 `0x49`）读写标志字节；标志不是我们写的值
就拒绝覆盖，写完读回对上才重启。OPPO Pad Mini 的安卓侧
opd-switch 改 efisp SuperFb 槽位，与它的 BDS.efi 强耦合，
sheng 没有，未采用。

```sh
# 先只读看一眼（不改任何东西）
sh android-switch-to-macos.sh show
# 只写标志、不重启（验证写得进去、读得回来）
sh android-switch-to-macos.sh --no-reboot
# 正式一键：写标志 + 重启进 macOS
sh android-switch-to-macos.sh
```

真机待验证：HyperOS root 后 `sdam@7100` 的 nvmem 节点是否存在、
可写，写 `0xA2` 后是否直进 macOS。验证顺序就按上面三步来。

## 需要 root 的方案二：改 esp 配置（兜底）

> ⚠️ 同样需要 root。改错 esp 分区文件可能导致开机菜单异常，
> 动手前先备份。方案一能用就别用这个。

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
- 不要自己手工 dd 写 SDAM：用方案一的脚本（它只写 `0x7149`
  一个字节并读回校验）；`0x7148` 是 ABL 的重启原因寄存器，
  绝不要碰。

## 真机待验证点

1. HyperOS root 后 `sdam@7100` 的 nvmem 节点是否存在、可写，
   脚本 `show` / `--no-reboot` / 正式重启三步是否如预期。
2. HyperOS root 后 `/dev/block/by-name/esp` 是否存在、vfat 挂载是否可写。
3. 安卓侧改 `default` 后重启，菜单是否按预期自动进 macOS。
