// SPDX-License-Identifier: BSD-2-Clause-Patent
//
// 状态小助手 (Status Monitor) — 小米平板 6S Pro (sheng) macOS 菜单栏工具
//
// 菜单栏显示电量和热不热；点开菜单看 CPU 占用、内存、swap、开机时长。
// 所有数据都防御性读取：拿不到就显示「--」，绝不崩溃。
//
// 数据来源：
//   电量   IOKit IOPowerSources（系统标准接口）
//   热等级 sysctl kern.unixnu_cpufreq 文本里的 thermal_level 字段
//          （见 package/CpuFreqProbe.cpp 的 snapshot 格式；该接口目前
//           不提供摄氏温度，只有 0-4 热等级，所以这里显示「正常/有点热」
//           这样的大白话。若以后字段里出现 temp_mc 之类的温度字段，
//           本程序会自动优先显示摄氏度。）
//   CPU    host_statistics(HOST_CPU_LOAD_INFO) 两次采样的 tick 差
//   内存   host_statistics64(HOST_VM_INFO64) + hw.memsize
//   swap   sysctl vm.swapusage
//   时长   ProcessInfo.systemUptime
//
// 界面思路借鉴 OPPO Pad Mini / Snapdragon 8 Elite 项目的同类小工具
// （BSD-2-Clause-Patent / MIT），未复制其代码。

import AppKit
import Foundation
import IOKit.ps

/// 与 build.sh 里 CFBundleIdentifier 一致，单实例检查用。
private let kBundleID = "local.sheng.status-monitor"

// MARK: - sysctl 小工具（失败一律返回 nil）

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else {
        return nil
    }
    var buf = [CChar](repeating: 0, count: size + 1)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    buf[buf.count - 1] = 0 // 强制 NUL 结尾，防越界读
    if size >= 0 && size < buf.count { buf[size] = 0 }
    let s = String(cString: buf)
    return s.isEmpty ? nil : s
}

func sysctlUInt64(_ name: String) -> UInt64? {
    var value: UInt64 = 0
    var size = MemoryLayout<UInt64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return value
}

// MARK: - 电量

struct Battery {
    let percent: Int
    let charging: Bool
    let onAC: Bool
}

func readBattery() -> Battery? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let rawList = IOPSCopyPowerSourcesList(info)?.takeRetainedValue()
    else {
        return nil
    }
    let list = rawList as [CFTypeRef]
    for ps in list {
        guard let desc = IOPSGetPowerSourceDescription(info, ps)?
                .takeUnretainedValue() as? [String: Any],
              let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
              let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int,
              maxCap > 0 else {
            continue
        }
        let charging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
        let state = desc[kIOPSPowerSourceStateKey as String] as? String
        let onAC = (state == (kIOPSACPowerValue as String))
        let pct = min(100, max(0, cur * 100 / maxCap))
        return Battery(percent: pct, charging: charging, onAC: onAC)
    }
    return nil
}

// MARK: - 热等级 / 温度（kern.unixnu_cpufreq）

/// 解析 "key=value key=value" 文本
func parseKeyValues(_ text: String) -> [String: String] {
    var out: [String: String] = [:]
    for token in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) {
        let parts = String(token).components(separatedBy: "=")
        if parts.count == 2 {
            out[String(parts[0])] = String(parts[1])
        }
    }
    return out
}

/// 返回给用户看的热状态，如「正常」「有点热」「52°C」；拿不到返回 nil
func readHeat() -> String? {
    guard let text = sysctlString("kern.unixnu_cpufreq") else { return nil }
    let kv = parseKeyValues(text)
    // available=0 表示驱动还没采样，别把旧值当真
    if kv["available"] == "0" { return nil }

    // 若以后接口提供温度字段（毫摄氏度或摄氏度），优先显示温度
    for key in ["temp_mc", "cpu_temp_mc", "temperature_mc"] {
        if let v = kv[key], let mc = Int(v), mc > 0, mc < 200_000 {
            return "\(mc / 1000)°C"
        }
    }
    for key in ["temp_c", "cpu_temp_c", "temperature_c", "temp"] {
        if let v = kv[key], let c = Double(v), c > 0, c < 200 {
            return "\(Int(c.rounded()))°C"
        }
    }

    guard let raw = kv["thermal_level"], let level = Int(raw) else {
        return nil
    }
    switch level {
    case 0: return "正常"
    case 1: return "有点热"
    case 2: return "很热"
    case 3: return "非常热"
    case 4: return "极热"
    default: return "等级\(level)"
    }
}

// MARK: - mach host port（用完必须 deallocate，否则每 5 秒漏一个）

/// mach_host_self() 返回一个 send right，用完不释放会一直泄漏
/// port 引用。所有 host_* 调用都走这里，defer 里统一释放。
func withHostPort<T>(_ body: (mach_port_t) -> T) -> T {
    let port = mach_host_self()
    defer { _ = mach_port_deallocate(mach_task_self_, port) }
    return body(port)
}

// MARK: - CPU 占用

final class CPUMeter {
    private var prev: (user: UInt64, sys: UInt64, idle: UInt64, nice: UInt64)?

    /// 返回 0-100 的占用率；第一次采样或失败返回 nil
    func sample() -> Int? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withHostPort { host in
            withUnsafeMutablePointer(to: &info) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
                }
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        // cpu_ticks: (user, system, idle, nice)
        let cur = (user: UInt64(info.cpu_ticks.0),
                   sys: UInt64(info.cpu_ticks.1),
                   idle: UInt64(info.cpu_ticks.2),
                   nice: UInt64(info.cpu_ticks.3))
        defer { prev = cur }
        guard let p = prev else { return nil }
        // tick 是 32 位会回绕，用 &- 做无符号差
        let dUser = UInt64(UInt32(truncatingIfNeeded: cur.user) &-
                           UInt32(truncatingIfNeeded: p.user))
        let dSys = UInt64(UInt32(truncatingIfNeeded: cur.sys) &-
                          UInt32(truncatingIfNeeded: p.sys))
        let dIdle = UInt64(UInt32(truncatingIfNeeded: cur.idle) &-
                           UInt32(truncatingIfNeeded: p.idle))
        let dNice = UInt64(UInt32(truncatingIfNeeded: cur.nice) &-
                           UInt32(truncatingIfNeeded: p.nice))
        let total = dUser + dSys + dIdle + dNice
        guard total > 0 else { return nil }
        let busy = dUser + dSys + dNice
        return min(100, Int(busy * 100 / total))
    }
}

// MARK: - 内存 / swap

func fmtGB(_ bytes: UInt64) -> String {
    String(format: "%.1f GB", Double(bytes) / 1_073_741_824.0)
}

/// 「已用 / 总共」，拿不到返回 nil
func readMemory() -> String? {
    guard let total = sysctlUInt64("hw.memsize"), total > 0 else { return nil }
    var pageSize: vm_size_t = 0
    var info = vm_statistics64()
    var count = mach_msg_type_number_t(
        MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    // page size 和 VM 统计共用同一个 host port，一次拿、用完释放。
    let kr = withHostPort { host -> kern_return_t in
        let pageKr = host_page_size(host, &pageSize)
        guard pageKr == KERN_SUCCESS, pageSize > 0 else { return pageKr }
        return withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
    }
    guard pageSize > 0 else { return nil }
    guard kr == KERN_SUCCESS else { return nil }
    let pages = UInt64(info.active_count) + UInt64(info.wire_count) +
                UInt64(info.compressor_page_count)
    let used = min(pages * UInt64(pageSize), total)
    return "\(fmtGB(used)) / \(fmtGB(total))"
}

/// swap 已用，拿不到返回 nil。vm.swapusage 是 struct xsw_usage：
/// { u_int64_t xsu_total, xsu_avail, xsu_used; u_int32_t xsu_pagesize;
///   boolean_t xsu_encrypted; }
func readSwap() -> String? {
    var buf = [UInt64](repeating: 0, count: 4)
    var size = buf.count * MemoryLayout<UInt64>.size
    let ok = buf.withUnsafeMutableBufferPointer { ptr -> Bool in
        sysctlbyname("vm.swapusage", ptr.baseAddress, &size, nil, 0) == 0
    }
    guard ok, size >= 24 else { return nil }
    let total = buf[0]
    let used = buf[2]
    if total == 0 { return "没用上（0）" }
    return "\(fmtGB(used)) / \(fmtGB(total))"
}

func readUptime() -> String {
    let s = Int(ProcessInfo.processInfo.systemUptime)
    if s < 60 { return "\(s) 秒" }
    let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
    if d > 0 { return "\(d) 天 \(h) 小时" }
    if h > 0 { return "\(h) 小时 \(m) 分钟" }
    return "\(m) 分钟"
}

// MARK: - 菜单栏 app

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    func applicationWillTerminate(_ n: Notification) { timer?.invalidate() } // 退出停定时器降耗电
    var statusItem: NSStatusItem!
    var timer: Timer?
    let cpu = CPUMeter()

    var itemBattery: NSMenuItem!
    var itemHeat: NSMenuItem!
    var itemCPU: NSMenuItem!
    var itemMemory: NSMenuItem!
    var itemSwap: NSMenuItem!
    var itemUptime: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength)
        // 固定 autosaveName：菜单栏位置被系统记住，重复启动不堆重复图标。
        statusItem.autosaveName = "local.sheng.status-monitor.statusItem"
        statusItem.button?.font = .systemFont(ofSize: 13)

        let menu = NSMenu()
        menu.delegate = self
        func add(_ title: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return item
        }
        itemBattery = add("电量：--")
        itemHeat = add("热不热：--")
        itemCPU = add("CPU 占用：--")
        itemMemory = add("内存：--")
        itemSwap = add("swap（借用的硬盘空间）：--")
        itemUptime = add("开机时长：--")
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出状态小助手",
                              action: #selector(quitTapped),
                              keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu

        _ = cpu.sample()  // 先采一次，之后才有差值
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) {
            [weak self] _ in self?.refresh()
        }
        timer?.tolerance = 2 // 降待机唤醒
    }

    @objc func quitTapped() { NSApp.terminate(nil) }

    var menuOpen = false
    func menuWillOpen(_ menu: NSMenu) { menuOpen = true; refresh() }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    func refresh() {
        let battery = readBattery()
        let heat = readHeat()

        let battText = battery.map { "\($0.percent)%" } ?? "--"
        let heatText = heat ?? "--"
        statusItem.button?.title = "电量 \(battText) · 热 \(heatText)"

        if let b = battery {
            var extra = ""
            if b.charging { extra = "（充电中）" }
            else if b.onAC { extra = "（插着电）" }
            itemBattery.title = "电量：\(b.percent)%\(extra)"
        } else {
            itemBattery.title = "电量：--（读不到）"
        }
        itemHeat.title = "热不热：\(heat ?? "--（读不到）")"
        // 菜单没打开时不采 CPU/内存/swap（没人看，省电）；打开瞬间 menuWillOpen 会补采。
        // cpu.sample 需连续差值：菜单打开期间每5秒采，关着时跳过不影响下次打开的差值口径（间隔变长仍是平均占用）。
        guard menuOpen else { return }
        if let c = cpu.sample() {
            itemCPU.title = "CPU 占用：\(c)%"
        } else {
            itemCPU.title = "CPU 占用：--"
        }
        itemMemory.title = "内存：\(readMemory() ?? "--")"
        itemSwap.title = "swap（借用的硬盘空间）：\(readSwap() ?? "--")"
        itemUptime.title = "开机时长：\(readUptime())"
    }
}

// 单实例：已有实例在跑就激活它并退出，菜单栏不堆两个状态图标。
// 竞态处理：两个实例几乎同时启动时都会看到对方，若都退出就一个
// 都不剩；以 pid 最小者为准——有比自己 pid 更小的实例才退出
// （它留下），自己最小就留下（对方会退出），不会双双退出。
let myPID = ProcessInfo.processInfo.processIdentifier
let others = NSRunningApplication.runningApplications(withBundleIdentifier: kBundleID)
    .filter { $0.processIdentifier != myPID }
if let existing = others.min(by: { $0.processIdentifier < $1.processIdentifier }),
   existing.processIdentifier < myPID {
    _ = existing.activate(options: [.activateIgnoringOtherApps])
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)  // 只在菜单栏，不占 Dock
app.run()
