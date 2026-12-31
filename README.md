# UniXNU sheng

[中文](README.zh-CN.md)

Part of [UniXNU](https://github.com/UniXNU/UniXNU). Xiaomi Pad 6S Pro 12.4 (`sheng`, SM8550), based on [UniXNU-sm8550-common](https://github.com/UniXNU/UniXNU-sm8550-common).

Target: **macOS 27.3 (`26C5035r`)** (16K CPU / 4K GPU hybrid, `NativeMetal`).
iPadOS (`27` / `26` / `17`) is unmaintained and untested recently.

## Status (macOS 27.3)

| Feature | Status | Details |
| --- | --- | --- |
| CPU | ✅ Working | SM8550 8-core, 16K/4K hybrid, Edge, DVFS, DDR BCM, thermal |
| GPU | ✅ Working | Adreno 740 (`NativeMetal`), DCVS, LLCC |
| Internal Display | ✅ Working | 120 Hz dual-DSI, DPU 9.0 4-layer scanout, UBWC 4.0, HW VSync, backlight |
| External Display | ✅ Working | USB-C DP Alt-Mode, DPU 9.0 UBWC 4.0, HW VSync, hotplug |
| Video Decode | ✅ Working | `QcomIris` + VideoToolbox HW decode (H.264 / HEVC / VP9 / AV1) |
| Storage | ✅ Working | Native UFS root, persistent APFS Data |
| Touch | ✅ Working | Novatek SPI touch, palm rejection, wake recovery |
| Keyboard & Input | ✅ Working | Pogo cover, trackpad, backlight, lid Hall, USB/BT keyboards & mice |
| USB-C & OTG | ✅ Working | DWC3 Device + xHCI Host/OTG (drives, docks, hubs), UCSI, PS5169 |
| Wi-Fi & Net | ✅ Working | WCN7850 2.4/5 GHz, AWDL, USB Ethernet |
| AirDrop | ✅ Working | Everyone only |
| Bluetooth | ✅ Working | WCN7850 HCI, audio & HID |
| Audio & Mic | ✅ Working | 8-speaker Dolby/CS35L43 HAL, 4-mic SoundWire |
| Battery & Charge | ✅ Working | Dual-gauge, PD/MiPPS, official thermal & bypass, pogo coordination |
| Sleep & Wake | ✅ Working | Display standby, lid/power-button sleep & wake, core PSCI wait |
| Ambient Light | ✅ Working | QMI/SNS ALS auto-brightness |
| Touch ID | ✅ Working | Native Touch ID (FPC1020 + `NativeTouchID` / `sheng-biometricd`, auto TA extraction) |
| Buttons & LED | ✅ Working | Power/volume keys, status LED |
| Camera | ✅ Working | Virtual UVC 1.1 (`QcomCamera` via `cam=1`) |
| Apple Services | ✅ Working | Apple ID / iCloud, Mac App Store, AirPlay, Apple Music |

### Checking internal display layers

On macOS 27.3 (`26C5035r`), take two snapshots with
`sysctl -n kern.unixnu_disp_diag` during native video playback on the internal
panel. Compare the `[dpu9 layers]` **latched** counters for 0 through 4 layers.
Four layers are enabled by default (dedicated cursor in slot 3). The compositor can combine several windows into one surface.

The `[dpu9 motion]` row counts successful submissions. `flip` updates addresses,
`cursor` moves a pointer, `combined` moves the dedicated cursor and switches
desktop buffers in one flush, `video` moves a video plane, and `full` programs
the entire route. `split_crop` and `fallback` are subsets. A submission can
still be waiting for the panel. Check the latched counters separately.

The `[dpu9 video]` row counts video submissions and transitions off video.
After a flush, `done` requires the CTL bits to clear and both DSI links to
advance. `wait_left` and `wait_right` count submissions that waited on one
link. `catchup` counts cases where the slower link caught up while its peer
stayed still. Check `superseded` when a stop replaces a pending flush.

The sheng builder stages its own frontend for the pinned GopFramebuffer
`9c23b508` on `26C5035r`. It verifies the two source files before patching
build copies. When updating the pin, review the patch and both sets of
hashes in `scripts/sheng_dpu9_frontend.py`. The iPadOS build keeps the
shared frontend. Use `dpu-layers=1` for a single-layer comparison.

**Device retest pending.** With screen capture and mirroring off, play two
distinct native videos side by side, then in picture-in-picture, and move the
pointer. Compare the counters over each interval.

- `[planes in]` shows which slots received new surfaces and how many YUV
  requests were accepted. An unchanged YUV count can mean the application
  or compositor already combined the videos.
- `[planes out] desktop_pair_cursor` increases only on a confirmed frame
  with a panel-sized RGB layer, two distinct video backings and a small top
  RGB plane on slot 3. `active=f yuv=6` is one possible layout. These masks
  describe the last confirmed frame.
- `[video store]` counts fenced CPU writeback for updated NV12 and P010
  planes. Check for increases in `fail` or `stale` and watch `max_us` on
  high-resolution video.

On sheng, save a sample before and after each scene. Keep these files
private. The first line contains a boot identifier.

```sh
(sysctl kern.bootsessionuuid && sysctl -n kern.unixnu_disp_diag) > before.txt
# Exercise the scene, then run the second capture.
(sysctl kern.bootsessionuuid && sysctl -n kern.unixnu_disp_diag) > after.txt
```

On the host, run `python3 scripts/read-dpu9-frames.py before.txt after.txt`.
Exit 0 requires increases in `latched4`, `four_dual` and `desktop_pair_cursor`.
Exit 1 means the interval did not establish that combination. Exit 2 means
the samples cannot be compared. Check `store_fail`, `stale` and the visible
picture even when the counters confirm the layer combination.

Run the host checks from this repository with the pinned companion
checkouts in sibling directories. Pass `--gop` and `--kit` to the frontend
check for other checkout locations.

```sh
python3 scripts/check-sheng-dpu9-frontend-host.py
python3 scripts/check-dpu9-planar-host.py
python3 scripts/check-plane-diag-host.py
python3 scripts/check-dpu9-video-diag-host.py
python3 scripts/check-vmm-hide-policy-host.py
python3 scripts/check-sheng-dp-host.py
```

## Setup, CI Build, and Flashing

### 1. Fork and Select Release

Fork [UniXNU/UniXNU-sheng](https://github.com/UniXNU/UniXNU-sheng). Run CI from the latest Release tag or `main`.

> **Note**: [configs/companion-pins.toml](configs/companion-pins.toml) pins `UniXNU`, `NativeMetal`, and `uefi-sheng` automatically, so leave `unixnu_ref` and `nativemetal_ref` empty.

### 2. Account, Seed, and Data Size

- **Username / Password**: Default admin is `unixnu` (auto-login, OOBE skipped). Set GitHub Secret `UNIXNU_LAB_PASSWORD` (defaults to `password`; change after login). Local builds accept `--user NAME:PASSWORD` in `make-macos-data-seed.py`.
- **Seed (optional)**: Input `unique_chip_id` or Secret `UNIXNU_UNIQUE_CHIP_ID` (8 hex digits, default `00000001`). Fresh Data initialization (`aks-data-identity=2`) generates a unique AKS ID per device, while normal boots/upgrades default to `aks-data-identity=1` to preserve existing keychains and Apple ID logins; a custom seed also sets unique Wi-Fi/BT MACs.
- **Data Size (`data_size_gib`)**: Default `210` GiB (`215` GiB on iPadOS 27). Set `data_size_gib` for dual-boot or partitions under 210 GiB (used when `init_data=true`).

### 3. Optional Proprietary Files

- **Apple Music FairPlay (optional)**: Works via `MusicBridge` (EME) out of the box. For native FairPlay, extract `libCoreFP.so`, `libFPDIFor3P.so`, `libCoreADI.so`, `libCoreLSKD.so`, and `libstoreapi.so` from an `arm64-v8a` Android Apple Music APK to `/private/var/db/unixnu-corefp/lib/` on the tablet and reload `org.unixnu.corefp-helper`.

### 4. Official Apple IPSW and Root Image (First Install)

1. Download Apple's `UniversalMac_27.3_26C5035r_Restore.ipsw` (URL in `UniXNU/profiles/os/macos-27.3-26C5035r/profile.toml`).
2. Partition per the [dual-system guide](https://unixnu.com/porting/dual-system-partition) (or dedicate `userdata`).
3. Check out `UniXNU` at the commit pinned in `configs/companion-pins.toml` and build `userdata-root.img`:

```sh
./unixnu build userdata -D ../UniXNU-sheng --os macos-27 --ipsw /path/to/UniversalMac_27.3_26C5035r_Restore.ipsw --dry-run
./unixnu build userdata -D ../UniXNU-sheng --os macos-27 --ipsw /path/to/UniversalMac_27.3_26C5035r_Restore.ipsw
```

### 5. Run CI

In your fork: **Actions -> `package` -> Run workflow**, pick the latest Release tag or `main`, leave `unixnu_ref` and `nativemetal_ref` empty (pinned automatically by `configs/companion-pins.toml`), and set `os=macos`, `page_size=16k`, `ram` (`8gb`/`12gb`/`16gb`/`all`), `init_data=true`, and `data_size_gib` if needed. Download `images-macos-16k-*` (and optionally back up `installation-seed-macos-16k`).

### 6. Flash (Match RAM SKU)

```sh
# First install: flash root image
fastboot flash userdata out/sheng/macos-27.3-26C5035r/sheng_macos/userdata/userdata-root.img
fastboot reboot bootloader

# Pick boot-8gb.img / boot-12gb.img / boot-16gb.img matching your RAM SKU
fastboot boot boot-8gb.img
# Or flash active slot (boot_a / boot_b)
fastboot flash boot_a boot-8gb.img
```

## Record and License

See [porting.toml](porting.toml) for subsystem records. Licensed under [BSD-2-Clause-Patent](LICENSE).

---

## 项目说明（中文）

### 这是什么

这是小米平板 6S Pro（代号 sheng，骁龙 8 Gen 2）上 **安卓（HyperOS）+ macOS 27.3 双系统**的项目仓库。基于上游 UniXNU/UniXNU-sheng，在它之上增加了开机选系统菜单和一整套日常好用工具。两个系统共存：开机时在菜单里选进安卓还是 macOS，数据互不影响。

目标设备：小米平板 6S Pro 12.4，16GB 内存 / 1TB 存储，Bootloader 已解锁。分区布局为安卓 userdata 约 128GiB + macOS unixnu 约 839GiB + esp 引导分区 2GiB。

### 功能列表

- **爪子图选系统菜单（MieJianguo）**：开机显示爪子图背景和 MieJianguo 标题，音量键移动、电源键确认，可选 macOS / 安卓 / Fastboot。菜单字体只支持英文，所以标题用拼音。
- **苹果账号修复**：修复 macOS 里苹果账号“无法登录/连接服务器失败”的问题（上游 issue #350 的已验证方案）。代价：iCloud 端到端加密数据（密码、健康、地图）不同步，这是已知取舍。
- **新序列号**：换了独立序列号，不再和所有人共用默认序列号。种子只存在仓库 Secret 里，不进聊天和代码。
- **一键诊断**：平板卡的时候运行 `sheng-doctor.sh`，自动判断是索引、发热、内存还是显示驱动的问题，并检查充电状态，输出大白话结论。
- **一键切系统**：macOS 里大按钮点一下切到安卓；安卓侧也有切回 macOS 的脚本。方案抄写自骁龙8Elite项目的一键启动（一次性标志、写后读回确认才重启）。
- **控制条**：底部悬浮大按钮条，键盘开关、切安卓、诊断、状态、锁屏、亮度一键直达。
- **虚拟键盘 + 中文**：大按键悬浮键盘，不抢焦点，带复制/粘贴快捷栏；中文界面 + 系统拼音输入法（可选鼠须管）。
- **状态栏监控**：菜单栏显示电量和热不热。
- **剪贴板历史**：复制过的内容大字体列表，尽量不记密码。
- **截图识字**：框选截图，中文文字自动识别并复制。
- **局域网快传**：手机浏览器打开平板地址，大按钮传文件、传文字。按用户决定保持原样（无密码，仅限自家 Wi-Fi 使用）。
- **更新自动回滚**：新版引导启动失败会自动退回旧版菜单，不用救砖。

### 怎么下载编译好的工具包

功能都在项目里编译好，不用自己编译：

1. 打开仓库的 **Actions** 页，点 **build-tools（sheng 小工具）**，选最新一次成功的运行。
2. 在页面底部 **Artifacts** 下载 `sheng-tools`。
3. 解压后把 `sheng-tools` 文件夹放到平板 macOS 的个人文件夹（`~/sheng-tools`）。
4. 运行 `sh ~/sheng-tools/macos-first-setup.sh`，工具自动装好并开机自动出现。

构建开机引导（multiboot）时，工具包也会自动放进 esp 引导包，进 macOS 后运行设置脚本会自动找到并安装。

### 安装步骤（大白话）

全新安装双系统看 [docs/一键安装.md](docs/一键安装.md)，里面有 Windows 一键脚本和每一步说明。记住三条铁律：

1. macOS 根镜像**只刷 unixnu 分区，永远不刷 userdata**（刷错安卓数据全没）。
2. 新引导先用 `fastboot boot` 临时测试能进菜单、能进桌面，确认正常再正式写入。
3. 每一步不可逆操作前先备份（GPT、原厂 boot、旧 esp），失败停下来，不要连环重试。

### 已知问题

- **充电慢/充不进、待机耗电**：官方已知问题（上游 #382 合盖不充电、#356 熄屏掉电、#392 限充口径、#390 关机插电自启），还没修好。缓解：醒着充、直连原装充电器、不用扩展坞、关掉充电上限（`sudo sysctl -w kern.unixnu_charge_limit=0`）；长时间不用关机并拔线。
- **Dock/窗口动画卡顿**：官方已知问题（#357/#366），显示驱动还在优化。
- **升级后重新授权**：工具是临时签名，每次更新后虚拟键盘的辅助功能、截图识字的屏幕录制权限可能要重新打开一次。
- 睡眠是显示待机，不是真深睡，待机耗电比安卓高。

### 借鉴来源与许可证

本仓库许可证为 BSD-2-Clause-Patent。借鉴并注明来源的项目：

- [GuangYiDing/OPPO-Pad-Mini-macOS-Release](https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release)（BSD-2-Clause-Patent）：虚拟键盘、控制胶囊、一键诊断思路。
- [mccding/Snapdragon8Elite-Hackintosh](https://github.com/mccding/Snapdragon8Elite-Hackintosh)（MIT）：一键切系统、自动回滚思路。其 GPL 的人脸识别代码未引入。
- [ctop007/Puar](https://github.com/ctop007/Puar)（MIT）：局域网快传、剪贴板历史、截图识字思路。其 GPL 代理核心未引入。

更新记录见 [CHANGELOG.md](CHANGELOG.md)。
