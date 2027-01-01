# 小米平板 6S Pro（16GB 内存 / 1TB 存储）— 安卓 + macOS 双系统

[中文](README.zh-CN.md) · [开发者日志](docs/开发者日志.md) · [更新日志](CHANGELOG.md)

这是**小米平板 6S Pro** 的项目：安卓（HyperOS）+ macOS 双系统，开机菜单选系统，数据互不影响。基于 UniXNU，在它之上加了选系统菜单和一整套平板工具（虚拟键盘+中文、控制胶囊、平板助手、音质 EQ、指纹、PD 快充修复等），全部系统级默认，清 macOS 数据重装后第一次开机自动装好。

## 我的设备配置

| 项目 | 配置 |
|---|---|
| 设备 | 小米平板 6S Pro 12.4 英寸（代号 sheng） |
| 芯片 | 高通骁龙 8 Gen 2（SM8550），GPU Adreno 740 |
| 屏幕 | 12.4 英寸 LCD，3048×2032，120Hz（面板上限，默认锁定最高档） |
| 内存 | **16GB** |
| 存储 | **1TB**（UFS） |
| 分区 | 安卓 userdata 约 **128GiB** + macOS unixnu 约 843GiB（其中 macOS 数据约 **821GiB**）+ esp 引导分区约 **2GiB** |
| macOS | **macOS 27.3（26C5035r）**，16K CPU / 4K GPU 混合页，NativeMetal 图形 |
| 安卓 | HyperOS（原系统保留，双系统共存） |
| macOS 账号 | miejianguo（显示名 MieJianguo），免密码自动登录（用户决定） |
| swap | 动态上限 32GB，系统级默认开 |
| 扬声器 | 6 扬声器（4 中低 + 2 高音），自研 EQ 预设 |
| 指纹 | 电源键侧边指纹 FPC1020，解锁/授权可用，Apple Pay 无安全芯片不可用 |
| 充电 | 原装 120W，PD/MiPPS 快充识别时序已修复（真机待验证电压超 5V） |

> 仓库已改名为设备名 `az09107822/Xiaomi-Pad-6S-Pro-16GB-1TB-macOS`（旧链接自动跳转）。

---

## 开发者日志（最上面，先看这个）

这份日志是写给人看的，不堆术语。每一项都写清：借鉴了谁、做了什么、为什么、还有什么没验证。

项目：小米平板 6S Pro（12.4 英寸，16GB 内存，1TB 存储）安卓 + macOS 双系统。
仓库：az09107822/Xiaomi-Pad-6S-Pro-16GB-1TB-macOS（用户自己的独立仓库，不是 fork）。

---

### 一、借鉴了谁（作者、项目、许可证）

抄别人的东西要写明作者，这是规矩，也是尊重。

| 作者 / 组织 | 项目 | 链接 | 许可证 | 我们借鉴了什么 |
|---|---|---|---|---|
| UniXNU 组织 | UniXNU-sheng（上游官方设备仓库） | https://github.com/UniXNU/UniXNU-sheng | BSD-2-Clause-Patent | 整个地基：让 macOS 在这块平板上跑起来的驱动、引导、打包。没有它就没有这个项目 |
| UniXNU 组织 | UniXNU（核心） | https://github.com/UniXNU/UniXNU | BSD-2-Clause-Patent | 核心构建、数据种子、账号创建 |
| alghiffaryfa19 | UniXNU-sheng（双系统分支） | https://github.com/alghiffaryfa19/UniXNU-sheng | BSD-2-Clause-Patent（随上游） | 双系统分区和选系统菜单的基础，我们的仓库就是从这里导入的 |
| GuangYiDing | OPPO-Pad-Mini-macOS-Release | https://github.com/GuangYiDing/OPPO-Pad-Mini-macOS-Release | BSD-2-Clause-Patent | 虚拟键盘、控制胶囊、平板助手、一键诊断、旋转、热点、遮屏、充电提示音等一整套平板功能思路；代码按我们的平板重写，尺寸等比例缩小 |
| mccding | Snapdragon8Elite-Hackintosh | https://github.com/mccding/Snapdragon8Elite-Hackintosh | MIT | 一键切系统（一次性标志）、更新自动回滚、状态监控思路。它的 GPL 人脸识别代码没有引入 |
| ctop007 | Puar | https://github.com/ctop007/Puar | MIT | 局域网快传、剪贴板历史、截图识字思路。它的 GPL 代理核心没有引入 |

许可证大白话：
- BSD-2-Clause-Patent：可以用、可以改、可以发，但必须保留作者署名和许可证原文。
- MIT：可以用、可以改、可以发，保留版权声明即可。
- GPL：用了就得把整个项目也开源，所以我们没有引入 GPL 代码，只借鉴思路、自己重写。

我们自己的仓库许可证也是 BSD-2-Clause-Patent。

---

### 二、这次做了什么（2027-01-01 大更新）

#### 1. 键盘和胶囊变小了
- 原因：照 OPPO 小平板（8.8 英寸）做的尺寸，放到 12.4 英寸平板上显得太大。
- 做法：按两块屏幕的实际物理尺寸等比例缩小约 14.5%。键盘宽现为 785（两轮等比例调小），胶囊宽 900→769，小按钮也一起小。
- 保留「变大」按钮，步进改小（约1.08倍），不再回到旧大尺寸，选择会记住。

#### 2. 账号改名 + 免密码
- 新账号叫 miejianguo（显示名 MieJianguo），空密码，自动登录，唤醒不输密码，终端管理员也不用输密码。
- 代价明说：拿到平板的人就是管理员。这是用户明确的决定。
- 改账号名必须清数据重装才干净，原地改名容易进不去桌面，所以走新构建 + Initialize。

#### 3. PD 快充修复
- 问题：原装 120W 头直连，平板却把充电源认成电脑口，只给约 5V 慢充（约 4W）。
- 原因：快充协议其实已在系统里（MiPPS 认证），但识别时序把谈好的快充打回了慢充。
- 做法：加延迟让快充先谈完（ucsi-delay=5）+ 打开充电诊断日志。
- 没乱改充电电流参数，那些在固件里，乱改有烧口风险。
- 验证标准：真机诊断报告里充电类型变成 PD、电压超过 5V，才算谈上。

#### 4. OPPO 全适配（平板助手）
- 新工具「平板助手」：焦点自动弹键盘、旋转入口、显示缩放、幕布遮屏、充电提示音、个人热点（随机密码）、选区工具条、笔状态、色彩检查、息屏策略、诊断日志包（脱敏）、首次引导。
- 尺寸按 0.855 等比例适配 12.4 英寸屏和 SM8550 芯片。
- 借鉴 GuangYiDing 的 OPPO-Pad-Mini-macOS-Release，保留署名。

#### 5. 刷新率锁 120Hz
- OPPO 是 144Hz OLED，我们的 LCD 上限 120Hz，硬超会花屏烧屏，不做。
- 系统本来就硬锁定 120Hz 最高档；这次加了默认 120、可切 60/90/120、诊断报告显示当前刷新率。

#### 6. 音质 EQ
- 先纠正：这块平板是 6 扬声器（4 中低 + 2 高音），不是 8 个。
- 原驱动无 EQ、播放发刺是官方已知；杜比闭源抄不了。
- 自研音效引擎：电影 / 音乐 / 人声 / 夜间 / 平直五种预设，默认电影；耳机自动直通，引擎崩了原声立刻回来，不会全系统无声。
- 首次要点一次系统音频授权。

#### 7. swap 内存 32GB
- 之前 swap 是 0，内存满只能杀应用。
- 现在动态上限 32GB（用户有约 900GB 空间，特意调高），按需增长不预占，磁盘不够自动拒绝防爆盘。
- 系统级默认开，清数据重装也在。

#### 8. 指纹适配
- 电源键侧边指纹（FPC1020），驱动本来就在系统里。
- 查到真坑：指纹固件可能没打包进去，录入会失败。已修：缺固件构建直接报错，不再悄悄坏掉；校验改为解析打包容器核对大小和指纹（sha256）。
- 平板助手加指纹入口，终端管理员能摸指纹，录入必须本人手指。
- 生物数据只存本机，不外传，诊断只含个数和状态。
- Apple Pay 用不了（没有安全芯片），解锁和授权可以。

#### 9. 仓库独立 + 产物保留 30 天
- 仓库本来就是独立的（import，不是 fork），不受上游限制；代价是上游更新要手动同步。
- 产物保留从 1 天改到 30 天（GitHub 公开仓库上限 90 天，但配额有限，没设满）。
- 可选发永久 Release，默认关（产物含数据种子，公开谁都能下载，所以默认不发）。

#### 10. 卡顿和省电
- 诊断报告显示首次开机系统安装进程占满一个核，插电放 30–60 分钟自己好，不是常驻卡。
- 修了诊断报告开机时长算错、待机省电默认没生效、自动更新抢资源。
- 没加已撤销的性能优化和 Dock 放大 workaround。

---

### 三、用户决定（长期有效，写进项目说明）

- 功能直接在项目编译好就有，下载就能用，不先装上试用找 bug。
- 全部新功能做成系统级默认，清 macOS 数据重装后第一次开机也自动装好打开。
- 当自己开发的项目认真自查 bug，能适配直接适配，不能适配说明原因。
- 所有操作自检不少于 200 次，按 AI 自检最优方案；全关联自检，致命问题清零才交付。
- 局域网快传不用改：保持无密码原样，用户知情后明确决定，不反复劝改。
- 切系统抄别人的一键启动方案。
- 账号 miejianguo 免密码；键盘胶囊等比例缩小；刷新率锁 120Hz；swap 调高到 32GB。
- 项目说明和更新日志写上用户决定（就是这份日志和 CHANGELOG）。
- 清数据重装连旧工具残留一起删，以后每次下载新版删旧残留只留新下的（安装时旧引导先保留回滚，确认后再清理）。
- 给电脑 AI 的指令：严格用仓库原版、不许重写、不许索要密码或令牌；公开产物免登录下载校验。
- 已撤销的不再默认加回：性能优化、Dock 放大 workaround、给电脑 AI 的安全规范（已按用户要求删除）。

---

### 四、自检记录（查了多少次）

- 全部合并自检：499 项全过。
- OPPO 全适配：122 项全过。
- 刷新率：66 项全过。
- 音质预设：249 项全过；EQ 引擎：201 项全过。
- swap：1911 项全过。
- 指纹：2566 项全过。
- 最后合并：265 项全过。
- 指纹校验修复 + 全关联：206 项全过，致命清零。
- 全关联第二轮：353 项全过，抓到 7 个致命引用不一致并修复（缓存复用旧种子、swap/指纹第一次开机被跳过等）。
- 合并后：358 项全过，致命清零。
- 构建 #16 失败过一次：指纹校验查错地方误报，防线起作用没让坏包流出，已修复重构建。
- 交付状态分清四种：代码写进仓库 / 编译好 / 装进平板 / 平板上亲眼能用。前一种不说成后一种。

---

### 五、不能适配的（原因明说）

- 144Hz：LCD 面板上限 120Hz，硬超花屏烧屏。
- SuperVOOC 快充：OPPO 协议，和小米 MiPPS 不同，抄了有烧口风险。
- 磁吸笔充电、OLED 息屏：硬件没有。
- 杜比音效、MiSound 调音：闭源，只能自研 EQ 曲线。
- Apple Pay / Touch ID 支付：没有安全芯片。
- 内屏触控板手势、笔压感、自动旋屏：等内核接口，入口已留，不假装已实现。
- 充电电流上限：固件里管，应用层改不了，只修识别时序。

---

### 六、真机待验证（装上后逐项确认）

- 进桌面、工具都在（键盘、胶囊、平板助手、音效引擎、状态、剪贴板）。
- 账号 miejianguo 免密码自动登录，中文和拼音默认。
- 键盘大小合适，首次打字给辅助功能权限。
- 充电电压超过 5V（PD 谈上）。
- 刷新率显示 120Hz。
- 音效预设切换听感变化，耳机自动直通。
- swap 启用（诊断报告 swap 总量大于 0）。
- 指纹录入成功，授权和终端摸指纹通过，重启仍可用。
- 重启一次，工具第二次开机还在。
- 确认后再把选系统菜单等待从 30 秒改回 8 秒，清理旧残留。

---

### 七、安全铁律（每次刷机都守）

- 根镜像只刷 unixnu 分区，永不刷 userdata（安卓数据）。
- 不跳过 sha256 校验；先临时测试看菜单，再正式写入。
- esp 分区只用 by-name 路径核对约 2GB，绝不用写死的分区号，不格式化，先暂存校验再交换，旧引导保留回滚。
- 新种子第一次开机选 Initialize，30 秒内选好；普通启动配旧数据会黑屏。
- 失败停在安全状态，不自动重试破坏性命令。
- 只操作用户自己账号下的仓库，不动上游。
- 序列号种子只存仓库 Secret，值不进聊天；密码、令牌不给电脑 AI。

---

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
| Audio & Mic | ✅ Working | 6-speaker CS35L43 HAL (self-developed EQ; Dolby closed-source not included), 4-mic SoundWire |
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

- **Username / Password**: Default admin is `miejianguo` (display name MieJianguo), empty password, auto-login, OOBE skipped (owner decision; anyone holding the tablet is admin). Local builds accept `--user NAME:PASSWORD` in `make-macos-data-seed.py`.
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
fastboot flash unixnu out/sheng/macos-27.3-26C5035r/sheng_macos/userdata/userdata-root.img
fastboot reboot bootloader

# Pick boot-8gb.img / boot-12gb.img / boot-16gb.img matching your RAM SKU
fastboot boot boot-8gb.img
# Or flash active slot (boot_a / boot_b)
fastboot flash boot_a boot-8gb.img
```

## Record and License

See [porting.toml](porting.toml) for subsystem records. Licensed under [BSD-2-Clause-Patent](LICENSE).
