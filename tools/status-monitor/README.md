# 状态小助手（菜单栏）

小米平板 6S Pro（sheng）macOS 用。屏幕右上角菜单栏一直显示
电量和热不热；点开能看 CPU 占用、内存、swap、开机时长。
读不到的数据显示「--」，不会崩溃。

## 怎么用

1. 在 macOS 终端里进本目录，运行 `sh build.sh`，得到 `状态小助手.app`。
   （需要 Xcode Command Line Tools：`xcode-select --install`）
2. 双击打开，看屏幕右上角菜单栏：`电量 85% · 热 正常`。
3. 点它看详情；菜单最下面可以退出。
4. 建议加入登录项（系统设置 → 通用 → 登录项），开机自动出现。
   它只在菜单栏，不占 Dock。

## 显示的都是什么

| 显示 | 来源 | 说明 |
|---|---|---|
| 电量 % | IOKit `IOPowerSources` | 菜单里还会标注充电中 / 插着电 |
| 热不热 | sysctl `kern.unixnu_cpufreq` 的 `thermal_level` | 见下 |
| CPU 占用 % | `host_statistics(HOST_CPU_LOAD_INFO)` 两次采样差 | 每 5 秒刷新 |
| 内存 | `host_statistics64(HOST_VM_INFO64)` + `hw.memsize` | 已用 = active + wired + 压缩 |
| swap | sysctl `vm.swapusage` | 「借用的硬盘空间」，用得多说明内存紧张 |
| 开机时长 | `ProcessInfo.systemUptime` | |

### 关于「温度」

`kern.unixnu_cpufreq` 目前**不提供摄氏温度**，只有 `thermal_level`
热等级 0–4（格式见 `package/CpuFreqProbe.cpp` 的 snapshot 文本）。
所以这里把等级翻成大白话显示：

- 0 正常 / 1 有点热 / 2 很热 / 3 非常热 / 4 极热

若以后该 sysctl 增加 `temp_mc` / `temp_c` 之类的温度字段，
本程序会自动优先显示摄氏度，不用改代码。
字段不存在、`available=0` 或 sysctl 整个没有时，显示「--」。

## 真机待验证点

1. UniXNU macOS 上 `IOPowerSources` 是否返回平板电池电量
   （电池驱动是否把电量报给系统电源框架）。
2. `kern.unixnu_cpufreq` 在当前构建里是否存在、`thermal_level`
   是否随温度变化（可用 `sysctl -n kern.unixnu_cpufreq` 对照）。
3. `vm.swapusage`、`hw.memsize` 在 UniXNU 上是否正常返回。
4. app 用系统 swiftc 编译、ad-hoc 签名后能否直接打开，
   菜单栏在平板分辨率下是否放得下。

## 文件

- `StatusMonitor.swift` — app 源码（单文件，AppKit + IOKit）
- `build.sh` — macOS 上 `swiftc` 编译成 `状态小助手.app`

## 来源与许可

BSD-2-Clause-Patent（与本仓库一致）。
菜单栏小工具的形态借鉴 OPPO Pad Mini（BSD-2-Clause-Patent）与
Snapdragon 8 Elite（MIT）项目的同类工具，未复制其代码。
