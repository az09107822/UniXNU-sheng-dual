# OPPO（OPD2515 / SM8845P）系统修改 → 小米 Pad 6S Pro（sheng / SM8550）macOS 适配评估

来源：`/tmp/oppo`（board.toml、patches/xnu、tools/tablet/*）；对照小米现状：`/tmp/ours/board.toml` 的
`os_overrides.macos-27.3-26C5035r`（kernel_args、16 KiB CPU 页、chip_id=6050、kern.maxvnodes=32768、
vmm-present=1、sleep-disabled=1、artwork-display-gamut=sRGB）与 `scripts/macos-first-setup.sh`
（中文/拼音、双键盘、省电 pmset、工具包登录项）。只读评估，未改任何仓库。

分级：**A 直接适配**（seed/first-setup 放文件或写 defaults 即可）｜**B 改后适配**（框架通用，但要换
小米的 sysctl/驱动接口/面板参数）｜**C 芯片/板专属**（不要搬，搬了有害或无效）。

关键前提差异（决定很多结论）：
- OPPO 是 4 KiB 页 + macOS 27.3/26C5035r；小米是 16 KiB CPU 页混合模式（board.toml page_size=16384）。
  凡 4K-on-16K 的补丁/参数，小米要么已有等价物，要么冲突，不能照抄。
- OPPO 面板 1680×2520@120Hz、vendor/product=0x0610/0x2515；小米 3048×2032@144Hz，面板 ID 必须读
  小米驱动实际报的值，禁止写死 0x0610/0x2515。
- OPPO 用户态工具大量依赖内核驱动 sysctl `kern.opd2515.*` 与驱动命令通道 `kern.opd2515.cmd`
  （"s6 tune ..."）；小米没有这套接口，凡依赖它的都是 B/C，不是 A。

---

## 1. board.toml kernel_args

OPPO 全表在 `board/opd2515/board.toml:408-484`，另有内置参数 `PE_builtin_boot_args`
（`package/KeyStoreProbe.cpp:32-40`，靠补丁 0035 生效，命令行同名参数覆盖内置）。

### 1.1 小米 macOS 已有（不用再加，重复加只会挤 1000 字节上限）
`debug=0x14e kt_fixed_zones=120 -no_slto_panic use_contiguous_hint=0 offline-mobile-graphics-load=1
offline-legacy-register/gop/pm/validate/transfer=1 offline-legacy-unit-scale=2 offline-legacy-phase=4
dpu-scanout=2 vsync=120 vsync-fixed=1 fb-half=2 ca-triple-buffer=1 ci-mps=0 ethernet=1
offline-key-events=1 aks=1 native-source-storage=1 gpu-addon=1 apfs-boot-shim=1 no-lc=1
timebase-hz=24000000 data-persist=2 buttons=1 awdl=1 bt/bluetooth=1`
以及小米已内置（BootWatchdogPolicy.c 注释明说）：`timebase-user cs-lazy armcpu-edge
boot-payload-release acm_fastsim vmm-hide`。OPPO 的 `armcpu-self-ipi=1 smp=1` 小米也有。

### 1.2 可考虑加到小米 board.toml（B，先验证再加）
| 参数 | OPPO 值 | 作用 | 小米注意 |
|---|---|---|---|
| `cpus=8` | 8 | 限定 CPU 数 | SM8550 也是 8 核；小米未写，靠 DT。若 DT 核数正确则多余，加了无害但占字节 |
| `sched_preemption_disable_debug_mode=0`、`interrupt-masked-debug-mode=0` | 0 | 关调度/中断屏蔽调试模式 | 通用 XNU 参数，可加；先确认小米内核认这两个名字（不认则被忽略） |
| `reclaim-bs=1` | 1 | 回收 bootloader 内存 | UniXNU 通用开关；小米 DarwinBoot 内存表不同，需实测不回收到保留区 |
| `outside-splash-tail=0` | 0 | splash 尾部内存处理 | 与小米 cont_splash_region 0xb8000000/0x2b00000 相关，值未必相同，勿照抄 0 先查小米驱动默认 |
| `offline-legacy-cpu-present=1` | 1 | legacy GOP CPU present | 小米 iPadOS 有、macOS 段缺失；若 macOS 显示路径需要可补，先查驱动是否读它 |
| `gpu-bundle-system=1` | 1 | GPU bundle 进系统卷 | 小米 gpu-addon=1 已有 NativeMetal 路径；配合补丁 0029 才有意义 |
| `disable-watchdogd=1` | 1 | 关 watchdogd | 小米已有 |

### 1.3 芯片/板专属（C，不要搬）
- `gpuprobe=215`（SM8845 ACD+LLCC SCID 投票，注释含 SCID 9/11/1、4.5MiB）、`opd-fastchg=61`
  （SuperVOOC 67W、SC8547D+WAS4783）、`opd-stage7=2`、`opd-dog=1`（靠补丁 0048+Opd2515Dog）、
  `vt-paravirt=1`（Iris 视频虚拟化）、`rproc=3`、`touchprobe=2 touchmode=1 tu-cb=0`（OPPO 触控驱动；
  小米是 touch=4/touch-hid=1/touch-split=1）、`usbcon=1 usbnet=1 ufsprobe=1`（SM8845 DWC3/UFS 探针；
  小米是 usb=1/native-ufs-root=1）、`autologin=1`（OPPO 冷启动自动登录门；与用户已撤销"默认免密码"
  的决定冲突，不要默认加）。
- 内置 `vmm-hide=bluetoothd,BlueTool,sharingd,rapportd,wifip2pd,adid,fairplayd,...ControlCenter,...`
  整串照抄有害：小米蓝牙/AirDrop/接力是能用的，藏掉 bluetoothd/sharingd/wifip2pd 会把已有功能弄坏。
  小米已有自己的 vmm-hide 内置表，只可逐个比对增补（如 chronod、SidecarRelay 这类小米也用不了的），
  且注意补丁 0041 的空格转义（`AirPlay+Receiver`、`iPhone+Mirroring` 用 `+` 代空格）。
- 内置 `platform-sleep=1 opd-gpu-restart=1 opd-dispidle=1 opd-quiet=1`：OPPO 驱动开关，小米无对应实现。
- `osver-cap=Skydive,...`：只针对特定第三方 App 的版本检查，通用但非必需；要加须连补丁 0043 一起。

### 1.4 board.toml 其他段
- `[adt.defaults.u32] vmm-present=1 sleep-disabled=1 kern.maxvnodes=32768`：小米已有，完全一致。
- `artwork-display-gamut="sRGB"`：小米已有。`artwork-device-subtype=1986`+圆角 117px：OPPO 面板专属，C。
- `owned_memory_outside_reserved` 整表、chip_id、product-name/soc-name、bootimg 地址：板专属，C。
- text_fixups（SkyLight/QuartzCore/AppKit 的 2.5x/2.625x 缩放修复，dyld cache 偏移）：与 macOS 版本
  26C5035r 绑定、与芯片无关，属 B——小米若采用 >2.0 的 HiDPI 缩放（见 §3.7）才需要，且偏移必须按
  小米所用 dyld_shared_cache 逐条核对原字节，禁止盲抄。

## 2. patches/xnu 通用补丁分类

OPPO 共两层：`board/sm8845/patches/xnu`（0001-0007）+ `board/opd2515/patches/xnu`（0006-0090，
series 有序）。小米是 soc `patches/xnu-12377` + device `patches/xnu-12377` 两层，且上游 UniXNU
补丁小米多半已有——**任何一条移植前先按符号/文件名查小米 series 是否已有等价物，禁止重复打**。

### 2.1 通用可移植（B：与芯片无关，但要对小米 XNU 基线 rebase+查重复）
- 上游 cherry-pick 组（series 注释标明来自 UniXNU@6b5722b）：0024 ktrace-bg（门控 `ktrace-bg`）、
  0025 arm64 connectivity 线程组隔离、0026 non-cprotect 兼容、0027 bindfs 稳定 fsid/UUID、
  0028 jetsam/swap 策略（门控 `vm_swap_high_pct`）、0029 GPU bundles sandbox mmap
  （门控 `gpu-bundle-mmap=0` 关、或 `gpu-addon=1`）、0082 owner-compat-inject。
  这组最可能小米已有或上游已合，先查再补缺。
- macOS 27.3 通用修复：0040 NECP signing-identifier 独立策略（本地网络隐私误杀 rapportd 等，
  order 18070→18090 DROP；小米若有"本地网络权限"异常值得查）、0042 隐藏为 0 的
  hw.cpufrequency_* sysctl（返回 ENOENT 冒充 Apple Silicon）、0047 /options 保持活 NVRAM 对象
  （nvram 写、Installer 进度）、0054 kqueue owner probe（macOS27 libdispatch 新问法）、
  0038 text-fixup 上限 64、0049 gear 图移入 __DATA（prelink 空间不够时才需要，55KB）。
- 机制类：0035 PE_builtin_boot_args 回退（小米已有等价内置参数机制，查 BootWatchdogPolicy，
  大概率不用）、0041 vmm-hide 1024 字节+空格转义、0043 osver-cap（门控 `osver-cap=...`，
  `osver-cap=0/none` 关）、0030 ROSV shared-space+IOKit volgroup+Library/Apple 物化
  （与 §3.11 同源；小米 seed 若已物化则只需查缺）、0022 system-data flag+bindfs root name。
- 调度/能效思想可借、参数不可抄：0033 AMP edge scheduler（OPPO 6×3.32GHz E + 2×3.80GHz P，
  门控 `opd2515_amp_mode`）、0060 busy 线程升 Prime、0061 Prime UI guard。SM8550 是
  1×X3+2×A715+2×A710+3×A510 的 1+4+3 拓扑，pset 划分、频率、阈值必须按小米 cpufreq=4 的
  现有实现重做；小米已有 armcpu-edge 内置，先确认现状再谈移植。归 B（重写）/参数 C。
- 0017 ID_AA64ISAR0 动态探 crypto（AES/PMULL/SHA，门控 `arm-crypto=0|1` 默认 1）：SM8550 同样
  支持，BCM2837 配置下通用，B。
- 0053 user SSBS（`kern.opd_user_ssbs`）：通用 arm64，B，收益需实测。
- 0084 strip dev assertions、0087 cs-lazy 跳过 pagein throttle：通用，B（0087 依赖 cs-lazy，
  小米已内置 cs-lazy）。

### 2.2 页大小相关（小米 16K，多数不适用或已有）
0008 47bit T0SZ user pmap、0009 Darwin26 4K dyld pager/ABI、0021 VM align 64bit VA 16K、
0023 UPL abort+decmpfs 4K verify、0044 CS bitmap 跳过 text-fixup 页、0088 timebase-user
fixup 页尾、0089 shared-auth-cache（门控 `shared-auth=0`）。OPPO 注释明说源自
UniXNU-sheng/iceland——小米很可能已有原版。结论：逐条查小米 series 有无同名/同符号，有则跳过；
没有的也要按 16K 页几何重审，不能直接打 4K 版。

### 2.3 芯片/板专属（C，整组不要搬）
- UFS 组：0007/0010/0011/0018/0019/0034/0037/0070-0081/0083/0085/0086（SM8845 UFS 4.0 控制器、
  GIC SPI 265、Gear5 DDR QoS、efisp tail 切换、WriteBooster、AH8）。小米 ShengUfs 是另一套驱动；
  其中"重试/并行 4×256KB/直传/coherent"等思想可作小米 UFS 优化参考，但代码不可移植。
- USB console 组：0006/0016/0020/0031/0032/0036/0039/0045/0046/0051/0090（SM8845 DWC3 CDC-ACM、
  reboot-android 0x3e、bootguard）。小米 QcomDwc3 不同；"panic 时串口流出+32 帧回溯"思想可借。
- 电源/睡眠组：0013/0014 CPU idle/PSCI、0048 early watchdog（hypervisor watchdog 30s）、
  0050 platform-sleep、0052 sleep late clients。依赖 OPPO 睡眠驱动与 Gunyah EL2 环境；
  小米 sleep-disabled=1、深睡未通，搬补丁不会让小米能睡。C（待小米睡眠驱动就绪后重估 0050/0052 思路）。
- 0012 wifi kev cluster mbuf、0015 awdl allow wifip2pd：与 OPPO WiFi 驱动/AWDL 实现绑定；
  小米 Ath12kWifi+awdl=1 已有，查小米是否已有等价再说，默认 C/查缺。
- sm8845 层 0002/0005/0006/0007（MPIDR Aff2 双簇、12GB bootstrap 表 34 页）：SM8845 拓扑专属，C。
  0001 pmgr hook 本就是为兼容 sheng 的 XNU_SHENG_PMGR 写的，小米已有。0003/0004 栈对齐/VM prot
  与 prelink 相关，B 查缺。

## 3. 用户态工具逐项

安装形态通则：root 守护进程放 seed 的 `/Library/LaunchDaemons/*.plist` + 二进制
`/usr/local/libexec/`（755 root:wheel）；用户会话 agent 放 `/Library/LaunchAgents/`。
二进制须在构建机预编译（arm64，ad-hoc 签名）随 tools 包进 seed，**不要指望平板首启有 clang/CLT
现场编译**（OPPO install.sh 多为平板上 clang 编译，移植时改预编译）。first-setup 只适合写
defaults/登录项/可选开关，root daemon 的安装应进 seed 保证清 Data 重装后自动就有。

### 3.1 opd-early — B（改 agent 名即可）
作用：桌面一出现就 `launchctl kickstart gui/<uid>/org.unixnu.<agent>`，绕过登录恢复窗口约 15s 的
agent 延迟。参数：轮询 240 次×0.25s=60s，找 /dev/console 属主 uid≠0；kickstart 后 sleep 1 再来一遍；
LaunchDaemon RunAtLoad，日志 /var/log/opd-early.log。OPPO kick 的是 opd-touch-ui、opd-pen-bridge。
小米适配：换成小米工具的 LaunchAgent label（虚拟键盘/控制胶囊等）；注意 OPPO 注释明说
**只对 LaunchAgents 有效，登录项（login items）kick 不动**——小米工具现在是登录项，
要先把要早启的工具改成 LaunchAgent 形态，否则此工具无效。无芯片依赖。

### 3.2 opd-tuned — B 框架 / C 参数表
作用：把 macOS 能量模式（pmset powermode：0 自动/1 低电量/2 高性能，电池与电源分开记）转发给驱动
`kern.opd2515.power_mode`（0 原厂时钟/1 省电/2 自由/3 未选），并按设置文件
`/Library/Application Support/org.unixnu.OPDTune/settings`（"key value" 每行，notify
`org.unixnu.opd.tune` 触发重读，`org.unixnu.opd.energy` 状态 0x100|0x10 电源（0x20=两者）|模式 0..2）
下发 31 个旋钮；另管 AOD 时钟面（`kern.opd2515.aod_face`）。LaunchDaemon KeepAlive，
ThrottleInterval=30，日志 /var/log/opd-tuned.log；启动后 120s（kSettledS）视为 settled 全量重发。
旋钮表（key 范围 stock）：gpu.max/min 0..1225、gpu.temp 0..98、gpu.mem 0..2、cpu.max0/max1
0..3801、cpu.min 0..2400、cpu.hold 0..3300、cpu.holdms 0..600000、cpu.wall 0..105、
cpu.temp 0..101、cpu.off 0..125（0=120℃关机）、case.more 0..5、battery.empty 0..1、
cpu.ahead 0..1(1)、cpu.ramp 0..160、cpu.bg 0..3322、cpu.busymid 0..1、cpu.dark 0..1(1)、
memory.high 0..1、memory.auto 0..1(1)→`kern.opd2515.ddr_auto`、sensors.macos 0..1(1)、
touch.wake 0..2(1，双击唤醒)、disp.promotion 0..4(4)→`kern.opd2515.disp_promotion`、
screen.aodfrom/aodto 0..1439、screen.aodsleep 0..1、screen.aod 0..3、wifi.follow 0..1、
thermal.macos 0..1(0)、torch.dark 0..1(0)。除两个 sysctl 外全走 `kern.opd2515.cmd` 的
"s6 tune <key> <值>"。
小米结论：**频率/温度数值全是 SM8845 的（GPU 1225MHz、CPU 3801MHz），严禁抄到 SM8550**；
可借的是"pmset 能量模式→驱动"这条链和设置文件+notify 的框架，前提是小米驱动提供等价 sysctl
（如 kern.sheng.power_mode 接 cpufreq=4/gpu-dcvs）。没有驱动接口前不要进 seed（装了也只会报错重试）。
AOD/手电筒/touch.wake 等小米无对应硬件路径，删。

### 3.3 opd-sleepd — B（等小米深睡通了再启用，现在 C）
作用：电源键/盖子在 macOS 之下关屏后，macOS 以为屏还亮着永不睡；daemon 在内核里等
`kern.opd2515.screen_wait`（无轮询），查 power assertion（音乐/下载/caffeinate 持有则不睡，
powerd 自己的亮屏 assertion 不算），再 `IOPMSleepSystem`。参数：`-g 10` 关屏后宽限秒、
`-r 30` 忙时复查间隔、`-a` 插电也睡（默认仅电池）、`-n` 干跑；前置条件
`kern.opd2515.sleep_status` 以 "stage=2 " 开头才睡；另查 `kern.opd2515.torch_level`、
USB 设备连接时不自动睡。安装会顶替 org.unixnu.desktop-awake（caffeinate 常醒），
remove 恢复常醒并写 opt-out 标记；LaunchDaemon KeepAlive ThrottleInterval=30。
小米结论：思路正是小米"待机耗电"的对症药，但小米目前 sleep-disabled=1、深睡未验证，
且没有 screen_wait/sleep_status 接口。**现在进 seed 启用有害**（可能睡下去醒不来）；
等小米睡眠驱动提供等价 sysctl 且实测唤醒可靠后，按 -g 10 -r 30（仅电池）适配，属 B。

### 3.4 opd-chime — A 直接适配
作用：插充电器提示音。macOS PowerChime 要问 SMC、平板上直接退出；此 agent 监听 notify
`com.apple.system.powersources.source` 与 `com.apple.system.powermanagement.poweradapter`，
播系统自带 `/System/Library/CoreServices/PowerChime.app/Contents/Resources/connect_power.aif`。
细节：adapter family 0xe0004000=电脑、0xe0004004/0xe000400a=充电器、0xe0004005/0xe0004009
不确定；电脑类须持续 30s（CHIME_LASTED_S）才算数防误判；只在 console 属主会话播
（锁屏切 LoginWindow 时 root agent 播）；关：`defaults write org.unixnu.opd-chime off -bool true`。
LaunchAgent LimitLoadToSessionType=[Aqua, LoginWindow]，KeepAlive=SuccessfulExit false，
ProcessType=Interactive，装 /usr/local/libexec/opd-chime。前提：小米电池驱动要正确报
IOPS 电源类型/adapter family；若 family 恒为未知，只会少播不会误播。可进 seed。

### 3.5 opd-hotspot — B（AP 驱动是门槛）
作用：平板开热点。三件套：内核 AP（`kern.opd2515.hotspot`，WPA2，跟随本机 WiFi 信道）、
vmnet shared 模式做 DHCP/NAT bridge、AP 接口加入 bridge。参数：LaunchDaemon socket 激活
`/var/run/org.unixnu.opd-hotspot.sock`（root:admin 0660=432），闲置 15s 自退出；
设置 `/var/db/opd-hotspot/settings`（0700 目录/0600 文件，含 SSID/密码，密码不进日志/参数）；
首次自动生成 12 位随机密码；idle 默认 10 分钟无客户端自动关（0=永不，上限 240）；
vmnet 子网自动挑空闲 /24（mask 255.255.255.0）；命令 status|on|off|show|keep <0|1>|
idle <分钟>|set。小米结论：vmnet/bridge/设置/状态机全通用（B），但 AP 模式要小米
Ath12k/QCA WiFi 驱动提供等价 sysctl 接口，现无则装了只能报"系统太旧"。另注意：
**密码绝不能预置进 seed 镜像**（所有刷同一 seed 的机器同密码），必须首启随机生成；
默认关，用户在控制胶囊里开。

### 3.6 colorspace（opd-colorspace + boot daemon）— B 条件适配
作用：合成 EDID 生成无名 ICC，WindowServer 每帧走 ColorSync/pow() 重解析（OPPO 实测
render-server 54/76 采样）；给面板指派系统自带 `/System/Library/ColorSync/Profiles/Display P3.icc`
后变有名 kCGColorSpaceDisplayP3，pow 采样清零。命令 status|p3|ensure（仅无名时指派）|reset；
root LaunchDaemon 等 WindowServer+Aqua（超时 180s，OPD_CS_TIMEOUT_S），`launchctl asuser <uid>`
跑 ensure，最多重试 15 次×1s，settle 3s 后复查防 ColorSync 回滚；二进制 /usr/local/bin/opd-colorspace，
helper /usr/local/libexec/opd-colorspace-boot.sh，日志 /var/log/opd-colorspace.log。
小米结论：先在小米上跑 status 看 cs_name 是否 (null)。若无名且面板原色确为 P3，可按此适配
（面板识别改小米 vendor/product，见 opd-panel.h 的 0x0610/0x2515 须换）；若小米面板是 sRGB
（board.toml gamut=sRGB）或 ICC 已有名，**强指 P3 会偏色，不要装**。ensure 的"仅无名才动"
是安全闸，保留。

### 3.7 display-scale / display-rotate — B（换面板参数）
scale：HiDPI 缩放切换，`opd-display-scale [status|list|2.0|2.5|2.625|<w_pt> <h_pt>] [--persist]`，
按目标 pt 找 backing 合适的 mode（优先像素尺寸=原生 1680×2520 的真 HiDPI），
--persist 经 /var/run/org.unixnu.opdunlock.sock 同步给 unlock daemon 存 scaleMilli（1000..4000）。
rotate：`opd-display-rotate <0|90|180|270|--reset> [--api=mp|sls] [--keep-scale] [--scale=...]`，
mp=MonitorPanel 私有框架 MPDisplay setOrientation:，sls=SkyLight SLSSetDisplayRotation；
旋转后按原 scale 恢复 mode（等 120ms settle）。
小米适配：API 全通用；写死的 1680/2520、0x0610/0x2515、672×1008 等全换小米原生
3048×2032。对应 pt：2.0→1524×1016、2.5→约1219×813、2.625→约1161×774（mode 必须先在
display override 里存在，否则找不到）。注意：>2.0 缩放触发 §1.4 的 QuartzCore/SkyLight
text_fixups 需求；旋转还须小米触控驱动同步坐标变换（OPPO 靠驱动，小米 touch-split 路径要验证），
否则画面转了触摸没转。默认建议 2.0，2.5 作为可选。

### 3.8 smallscreen-tune — B（数值按 12.4 寸调，默认关或弱化）
OPPO 8.8 寸 profile：scale 2.5（672×1008pt@120Hz）、`defaults write -g
NSTableViewDefaultSizeMode -int 3`（侧栏大图标）、`com.apple.dock tilesize -int 48`、
触控板 Clicking=true（两个 domain）、可选 Stage Manager
`com.apple.WindowManager GloballyEnabled=true`；reset 回 scale 2.0 并删上述键。
小米 12.4 寸没那么挤：建议 first-setup 可选项而非默认全开；若开，scale 2.0、
NSTableViewDefaultSizeMode=2 或 3、tilesize=48、Clicking=true 可留，
Stage Manager 默认不开。纯 defaults，零风险，可逆。

### 3.9 fn-esc（opd-keyboard-fn-esc）— A（仅对该键盘）
COOSTART-OP8.8 蓝牙键盘（VID 0x21CE/PID 0xB907）Fn+` 发 Consumer 0x0C/0x223（AC Home），
用 hidutil 按 VID/PID 把 0xC00000223 重映射到 0x700000029（Esc）。LaunchAgent RunAtLoad+
StartInterval=15（蓝牙重连后补映射），LimitLoadToSessionType=[Aqua, LoginWindow]，
装 /usr/local/libexec/opd-keyboard-fn-esc，日志 /tmp/opd-keyboard-fn-esc.log。
小米结论：与芯片无关，设备不在场时零动作，可直接进 seed；注意它会整表替换该 VID/PID 的
UserKeyMapping，用户若有其他映射需合并。其他键盘型号加 DEVICES 行即可。

### 3.10 materialize-library-apple — A（但应做进 seed 构建，不是首启）
作用：ROSV 跨容器 Data 卷上 `/System/Volumes/Data/Library/Apple` 是指向只读模板
`/System/Library/Templates/Data/Library/Apple` 的符号链接，Apple 签名 pkg 写 Receipts/
InstallerSandboxes 撞 EROFS；脚本把它物化成真实目录（ditto 拷贝，跳过 SF_RESTRICTED 0x80000
警告，失败恢复原链接）。必备子目录：System/Library/{Extensions,LaunchAgents,LaunchDaemons,
Receipts,InstallerSandboxes}，root:wheel 0755。`--check` 只查不改（exit 0 正常/1 需迁移）。
小米结论：通用 macOS 卷布局问题，与芯片无关。最佳落点是 seed 构建时
（make-macos-data-seed 阶段，OPPO 的 make-opd2515-ram-data-seed.py 也是构建时物化，
另有补丁 0030 内核早期物化）；first-setup 里只跑 --check 报警，不要在用户机器上 sudo
现场搬目录。先确认小米 seed 是否已物化，已物化则无需此脚本。

## 4. 落地顺序建议（seed / first-setup / board.toml）

1. **直接进 seed**：chime（LaunchAgent）、fn-esc（LaunchAgent）、materialize（构建时物化+first-setup
   只 --check）、early（前提：目标工具改 LaunchAgent 形态并换 label）。
2. **first-setup 可选项**：smallscreen 弱化版（默认关）、colorspace ensure（先 status 确认无名+P3
   才装 daemon）、display-scale 2.0 默认/2.5 可选（连 override mode 与 text_fixups 一起验证）。
3. **等驱动接口**：tuned（kern.sheng.power_mode）、hotspot（WiFi AP sysctl）、sleepd（深睡+screen_wait）。
   三者框架都可先移植代码，但接口未通前不启用、不进 seed 默认。
4. **board.toml**：只考虑 §1.2 的通用参数逐个验证；§1.3 整组不搬；vmm-hide 只逐个比对增补。
5. **补丁**：先查小米 series 重复，再补 0024-0029/0082 缺项与 0040/0042/0047/0054 通用修复；
   UFS/USBcon/睡眠/调度参数组不搬。

## 5. 自检记录（3 轮）

- 第 1 轮（覆盖）：任务清单逐项核对——board.toml kernel_args（含 PE_builtin）、patches/xnu
  （sm8845 层+opd2515 层全 series）、opd-early/tuned/sleepd/chime/hotspot/colorspace/
  display-scale/rotate/smallscreen-tune/fn-esc/materialize-library 均有独立小节与分级。✔
- 第 2 轮（参数回源）：kernel_args 与 board.toml:408-484 逐条比对；tuned 31 旋钮范围/stock
  与 opd-tuned.c:34-66 比对；sleepd -g10/-r30、chime family 码与 30s、hotspot idle10/240、
  密码 12 位、socket 0660、colorspace 180s/15 次/3s、fn-esc VID/PID 与映射值、materialize
  子目录表，均回源文件核对无误。✔
- 第 3 轮（误判防线）：凡依赖 kern.opd2515.* 的工具未标 A；4K 页补丁未建议直打 16K 小米；
  SM8845 频率/温度/UFS/USB/快充参数均标 C；vmm-hide 整串、autologin、sleepd 启用、
  hotspot 预置密码、P3 强指 sRGB 面板五处有害移植已显式警告；小米已有项未重复推荐。✔
