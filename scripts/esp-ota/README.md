# esp 双槽 OTA：更新试启动，失败自动回旧版

一句话：更新时**不直接覆盖旧版**。旧版整份备份、新版先试启动；
新版能进桌面就确认升格，新版连着两次进不去就自动改回旧版。

本文的脚本只动 esp 分区（FAT32，里面是 `EFI/UniXNU/`）里的文件。
**永不刷任何分区，永不碰安卓 `userdata`，也不碰 macOS 的根/Data 分区。**

## 流程图

```mermaid
flowchart TD
    A["准备更新<br/>prepare-next.sh"] --> B["旧版整份备份到 EFI.prev<br/>并逐文件校验 SHA-256"]
    B --> C["新版写入 EFI.next<br/>保留旧 Data seed、加 xnu-prev 菜单项<br/>逐文件校验 SHA-256"]
    C --> D["改名激活：新版成为 EFI/UniXNU<br/>写 boot-state：state=trial, attempts=0"]
    D --> E["重启，菜单默认启动新版 xnu<br/>每次到菜单计数 +1"]
    E --> F{"进桌面了吗？"}
    F -->|"能进"| G["重启到 HyperOS/TWRP 挂载 esp<br/>promote.sh 升格为正式版"]
    F -->|"进不去，第 1 次"| E
    F -->|"进不去，第 2 次后<br/>第 3 次到菜单"| H["selector 自动改默认项为 xnu-prev<br/>state=rolled-back"]
    H --> I["旧版照常启动<br/>rollback.sh 把 EFI.prev 完整恢复"]
    G --> J["state=stable，不再计数<br/>旧版留作 xnu-prev 手动兜底"]
```

## esp 上长什么样

```text
esp/                         ← FAT32 分区根目录
├── EFI/
│   ├── boot-state           ← 计数文件（state / attempts / 上限 / 默认项）
│   ├── boot-count           ← attempts 的镜像，方便人看
│   └── UniXNU/              ← 当前生效版本（试启动期间是新版）
│       ├── unixnu.toml      ← 菜单：xnu（新版）、xnu-prev（旧版）、
│       │                        HyperOS、Fastboot 等
│       ├── background.bmp
│       └── Payloads/        ← kernel.macho 等
├── EFI.prev/
│   ├── UniXNU/              ← 更新前的旧版整份备份
│   └── SHA256SUMS.txt       ← 旧版每个文件的校验值
└── EFI.next/                ← 暂存槽：新版先写到这里，校验通过后
    └── SHA256SUMS.txt          改名激活（激活后只剩校验清单）
```

几个关键点，用大白话说：

- **为什么有 `xnu-prev` 菜单项**：试启动期间，菜单里同时有新版
  （`xnu`，默认）和旧版（`xnu-prev`，内核在 `EFI.prev` 里）。
  自动回滚不需要在 UEFI 里搬目录，只是把默认项改成 `xnu-prev`，
  所以即使新版完全起不来，旧版也能从菜单启动。
- **计数怎么算**：`prepare-next.sh` 写 `attempts=0`。之后每次开机
  到菜单，selector 把计数 +1。第 1、2 次默认启动新版；如果两次都
  没升格（说明没成功进桌面、或忘了升格），第 3 次到菜单时自动
  改默认项为旧版。**所以进桌面后要尽快升格**，别拖过两次重启。
  在菜单里选了 HyperOS 也算一次计数（计数发生在到菜单时，这是
  不依赖 macOS 回报的代价）。macOS 里的「切到安卓」app 切系统前
  会读 `EFI/boot-state`：还在试启动（`state=trial`）就弹窗拦下、
  不重启，提示先升格；读不到状态时弹窗说明无法确认，二次确认
  后可继续，不误拦。
- **标记文件格式（规范）**：`EFI/boot-state` 是权威记录（注意在
  `EFI/` 下，不在 `EFI/UniXNU/` 下），`EFI/boot-count` 只是
  `attempts` 的镜像。规范写法只有一种：ASCII、LF 换行、无 BOM、
  键序固定 `state/attempts/max_failures/default_id/fallback_id`、
  `=` 两边无空格、`state` 值补空格到 12 字符、末尾一个换行；
  `boot-count` 是一个数字加换行。三个脚本共用 `lib.sh` 的读写
  函数：写只写规范格式（临时文件 + 改名，写完读回校验）；读会
  规范化 BOM、CRLF、键值两边空白和补位空格，所以手改过的
  `state = trial` 也认得；但重复键互相矛盾、不认识的 `state`
  会被判为「看不懂」——`prepare`/`promote` 停下不猜，
  `rollback` 作为恢复路径照常执行并把标记重写为 `stable`。
- **Data seed 不会被换掉**：新包里的 `data.dbr` /
  `Payloads/scratch-data.img` 如果和现用的不同，脚本保留现用的，
  避免 seed 与已初始化的 Data 不匹配导致要求重新初始化。
  菜单背景图 `background.bmp` 同理保留现用的。
- **带 `data-reset` 的包会被拒绝**：`prepare-next.sh` 会扫描整个新包
  ——`unixnu.toml` 的每一个菜单项、包内所有文本文件、以及所有文件名
  ——只要出现会擦 Data 的标记（`data-reset` / `data_reset` /
  `data reset` / `erase-data` / `wipe-data` / `factory-reset` /
  「初始化数据」等，明确写 `data-reset=0` 的除外），脚本直接停下，
  什么都不改。注释或说明文档里提到 `data-reset` 也会拒绝，请删掉
  提及或明确写 `data-reset=0`。
- **生成的菜单不会有重复项**：新包里若已带旧的 `xnu-prev` 项或旧的
  `[boot] default/fallback/max_failures` 键，暂存时先删掉再注入新的，
  并校验 `xnu` / `xnu-prev` 各恰好一个、无重复键。`xnu-prev` 的内核
  路径若没能改写到 `EFI.prev`（例如旧版路径布局异常），脚本停下且
  **不激活新版**，当前版本和 `EFI.prev` 备份保持可启动。

## 怎么用

前提：esp 已挂载成一个目录（下面记作 `$ESP`，里面能看到
`EFI/UniXNU/unixnu.toml`），新版 esp-bundle 已解压（记作 `$NEW`，
里面有 `EFI/UniXNU/`）。脚本是 POSIX `sh`，在 Linux/macOS 电脑、
TWRP、安卓 root shell 里都能跑；Windows 请用 Git Bash / WSL，或把
整个 `scripts/esp-ota/` 文件夹推到平板在 TWRP 里跑。四个文件
（`lib.sh` + 三个脚本）要放在一起，不要只拷单个脚本。

在 TWRP 里挂载 esp 的例子（分区名以真机 `by-name` 为准，先只读确认）：

```sh
ls /dev/block/by-name/esp
mkdir -p /mnt/esp
mount -t vfat /dev/block/by-name/esp /mnt/esp
ls /mnt/esp/EFI/UniXNU
```

### 1. 准备试启动

```sh
sh prepare-next.sh /mnt/esp /path/to/new-esp-bundle
```

脚本会先打印计划并要求输入 `YES`，然后依次：备份旧版到
`EFI.prev` 并校验 → 新版写入 `EFI.next` 并校验 → 改名激活并写
计数文件。任何一步失败都会停下并说明 esp 现在是什么状态；
激活失败会尝试把旧版放回去，实在不行会明确提示不要重启、
手动把哪个目录改回 `EFI/UniXNU`。

完成后干净卸载 esp（或至少 `sync`），重启，让菜单默认启动新版。

### 2. 成功后升格

新版进桌面、用着没问题后，重启到 HyperOS/TWRP，挂载 esp：

```sh
sh promote.sh /mnt/esp
```

这只是把状态改成 `state=stable`、计数清零，selector 就不再计数、
不会自动回退。旧版还留着（菜单 `xnu-prev` + `EFI.prev`）当手动
兜底。想释放空间、删掉旧版：

```sh
sh promote.sh --drop-prev /mnt/esp
```

### 3. 失败后回滚

两次试启动失败后，selector 会自动把默认项改成旧版，旧版能正常
进系统。确认要放弃新版后，挂载 esp 完整恢复旧版：

```sh
sh rollback.sh /mnt/esp
```

它先校验 `EFI.prev` 的 SHA-256，再把试启动版挪到 `EFI.next`
（不删，留着排查）、旧版改名回 `EFI/UniXNU`、状态改回 stable。
不想等自动回滚、或新版一次就明显坏了，也可以直接手动跑它；
或者先在菜单里手动选 `xnu-prev` 进旧版，再跑它收尾。

### 参数

三个脚本都支持 `--yes`（跳过输入 YES 的确认，给自动化用；
手动操作建议不要加）。`promote.sh` 另有 `--drop-prev`（见上）。

## selector 计数（UEFI 侧）

计数逻辑在 `scripts/patch-uefi-multiboot.py` 里，构建 multiboot
UEFI 时注入 core 的 UniXNULib `Config.c`（`ShengOtaBootGuard`）：
配置加载完、菜单显示前，读 `EFI/boot-state`，`state=trial` 时
计数 +1 写回，超过上限（`max_failures`，默认 2）就把默认项改成
`fallback_id`（`xnu-prev`）并把状态写成 `rolled-back`，菜单上
会显示提示。状态文件不存在或格式不对时什么都不做、也不覆盖它。

- 锚点严格：注入点在 companion-pins 固定的 core 提交
  `114d5fa7cfd0a8108a5c40e95dea0fd6c6aa1197` 的 `Config.c` 里
  各出现恰好一次；上游改了代码导致锚点找不到时，补丁脚本直接
  报错、构建失败，不会悄悄跳过。
- 不想要这个计数：构建时给补丁脚本加 `--no-ota-guard`。
- 注意：UniXNULib 原本是只读设计（`Volume.c`），这个 guard 是
  唯一写文件的地方，只写 `EFI/boot-state` 和 `EFI/boot-count`
  两个小文件，且是定长原地改写（不需要截断文件）。写失败时
  本次开机的内存里回退仍然生效，但计数可能存不下来，日志里
  会有 `ota: WARNING could not write boot-state`。

### 纯脚本降级方案（没有 selector 计数时）

如果 UEFI 还没带上这个 guard（旧构建、或 `--no-ota-guard`），
双槽本身仍然成立，只是没有自动计数：

1. 试启动失败时，在菜单里手动选 `xnu-prev` 进旧版；
2. 然后挂载 esp 跑 `rollback.sh` 完整恢复，或修好新版后重来；
3. 成功时照常跑 `promote.sh`（状态文件只是记录，无害）。

也就是说，自动回滚是锦上添花，手动回滚永远可用。

## 风险与未真机验证的部分

以下都**没有在真机上验证过**，首次使用请当作实验，重要数据先备份，
且手边留好能进 TWRP/Fastboot 的退路：

- selector 在真机 UEFI（ShengUfsBlockIoDxe + FAT 驱动）上写
  `EFI/boot-state` 是否成功、掉电时是否损坏文件，未验证。
  写不成功时计数不持久，自动回滚不会触发，只能手动选
  `xnu-prev` / 跑 `rollback.sh`（见降级方案）。
- 注入的 C 代码只对着固定 core 提交核对过锚点和接口
  （`UniXNUReadFile`、`Config->Volume/Entries/DefaultIndex/Notice`），
  没有实际编译过 EDK2 构建，更没有上真机跑过。
- `xnu-prev` 用的是新版的 `[[driver]]`（DarwinBoot.efi）配旧版
  内核；跨大版本时驱动与旧内核是否兼容未验证。完整回滚
  （`rollback.sh`）恢复的是旧版整套文件，不受这个问题影响。
- 脚本在电脑/TWRP 侧只做过语法检查和逻辑走查，没有在真机 esp
  上跑过完整的 prepare → 试启动 → promote/rollback 循环；
  esp 剩余空间、FAT32 大小写、TWRP 的 `sh`/`cp -R`/`du`/`df`
  行为都可能有出入。脚本每一步都校验 SHA-256 并在失败时停在
  安全状态，但首次请盯着输出跑，不要加 `--yes`。
- 三份文件（生效版 + `EFI.prev` + 暂存的 `EFI.next`）对 esp
  空间要求约为两倍 UniXNU 目录大小（激活是改名，不占第三份）；
  esp 默认 2 GiB 时大概率够，脚本会先量空间，不够直接拒绝。
- 计数按"到菜单次数"算：在菜单选 HyperOS、或进桌面后忘了
  升格又重启两次，都会触发自动回退到旧版。这是设计取舍，
  不是故障；回退后跑 `rollback.sh` 收尾，或重新
  `prepare-next.sh` 再试。

## 借鉴与许可声明

- 双槽"先写 next、验证后再升格"的流程借鉴 OPPO Pad Mini
  (OPD2515) 的 `scripts/prepare_esp_upgrade.py` 与 OPDUpdater
  （BSD-2-Clause-Patent，OPPO Pad Mini (OPD2515) Native macOS
  Port contributors），包括拒绝 `data-reset` 的检查思路。
- "两次未确认启动后自动回退"的 BootGuard 思路借鉴
  Snapdragon8Elite-Hackintosh（MIT License，mccding and the
  Snapdragon8Elite-Hackintosh contributors）。
- 本目录脚本与 selector 计数代码为本仓库原创实现，未逐字复制
  上述项目代码；许可为 BSD-2-Clause-Patent，与仓库一致。
