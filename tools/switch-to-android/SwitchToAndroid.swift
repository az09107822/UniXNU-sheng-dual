// SPDX-License-Identifier: BSD-2-Clause-Patent
//
// 切到安卓 (Switch to Android) — 小米平板 6S Pro (sheng) macOS 大按钮工具
//
// 一键切系统机制（两条路，优先第一条）：
//
//  路 1（真·一次性，优先）：SPMI SDAM 0x7149 一次性标志。
//    sheng 的 pre-UEFI selector 已按 firmware/selector/bootflag.h 的
//    编码消费这个标志（0xA1 = 下次进安卓，消费后自动清掉），开机菜单
//    里选 HyperOS 也是写它。macOS 用户层写不了裸机 MMIO，需要内核/
//    kext 提供 sysctl 入口。Snapdragon8Elite-Hackintosh（piano，MIT；
//    其 bootflag 相关文件为 BSD-2-Clause-Patent）的做法正是如此：
//    kext 注册 machdep.piano_bootflag，读 = 标志字节，写 = 请求号
//    （1 = 下次进安卓，3 = 清除一次性，5 = 默认 macOS，见
//    bootflag.h 的 piano_bootflag_req），写需要 root 且受启动参数
//    piano-bootflag-write=1 把关，kext 内部做「读-校验是不是我们的
//    值-写-读回」。本 app 每次切换先探测这个 sysctl：在就走它
//    （先直接写，没权限再弹系统管理员密码框），写完读回校验，
//    然后重启；下次开机 selector 直进安卓，之后自动恢复默认，
//    不需要任何恢复动作。sheng 内核侧这个 sysctl 目前还没落地
//    （不在本工具范围内），落地后本 app 无需改动自动改走路 1。
//    OPPO Pad Mini（GuangYiDing，BSD-2-Clause-Patent）的 macOS 侧
//    同理靠自制内核 sysctl（kern.opd2515_reboot_gbl）写 SDAM/efisp，
//    思路一致；其 efisp SuperFb 槽位与 BDS.efi 强耦合，sheng 没有
//    这套东西，抄不了。界面「大按钮 + 二次确认」借鉴其 opd-switch。
//
//  路 2（兜底，现在实际走的）：改 esp 配置。找到 esp 分区（FAT32，
//    卷标必须正好是 SHENGESP，只认这个卷标，别的含 unixnu.toml 的
//    卷一律不碰），把 EFI/UniXNU/unixnu.toml 的 [boot] default 改成
//    "android" 再重启，菜单倒计时后自动进安卓。这不是一次性：
//    改完每次开机默认都是安卓，直到恢复。所以 app 每次打开都会
//    主动尝试挂载 esp（不用管理员密码的那种挂载）检查并自动恢复
//    原 default；挂不上就大白话说明，并可点「恢复默认进 macOS」
//    （那条路会弹管理员密码框）。建议把本 app 加入登录项。
//
// 任何一步失败都不会硬来：弹大白话提示，并给出手动办法
// （普通重启后在开机菜单里选 HyperOS，或开机按住音量上直进安卓）。
// 安卓侧反方向见同目录 android-switch-to-macos.sh 与 安卓切macOS.md。

import AppKit
import Foundation

// MARK: - 小工具：运行外部命令

struct CmdResult {
    let status: Int32
    let output: String
}

func runCmd(_ path: String, _ args: [String]) -> CmdResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    do {
        try p.run()
    } catch {
        return CmdResult(status: -1, output: "\(error)")
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return CmdResult(status: p.terminationStatus,
                     output: String(data: data, encoding: .utf8) ?? "")
}

// MARK: - 路 1：SDAM 一次性标志 sysctl（machdep.piano_bootflag）
//
// 语义抄写自 Snapdragon8Elite-Hackintosh 的 tooling/switch/bootflag.sh
// 与 firmware/selector/bootflag.h（均为 BSD-2-Clause-Patent，sheng 仓
// 内已有同一份 bootflag.h）：读返回标志字节，写请求号 1..6。
// 字节编码：0x00 = 基线（默认 macOS、无一次性）；0xA0|bits 是我们的
// 值，bit0 = 下次进安卓，bit1 = 下次进 macOS，bit2 = 默认安卓；
// 其他值不是我们的，绝不覆盖。

let bootFlagSysctlName = "machdep.piano_bootflag"

enum BootFlagProbe {
    case absent          // 内核没这个 sysctl（目前 sheng 的现状）
    case unreadable      // 有 sysctl 但读不出字节（kext 返回 -1 等）
    case value(Int)      // 读到的标志字节 0...255
}

func probeBootFlag() -> BootFlagProbe {
    var v: Int32 = 0
    var size = MemoryLayout<Int32>.size
    let rc = sysctlbyname(bootFlagSysctlName, &v, &size, nil, 0)
    if rc != 0 {
        return errno == ENOENT ? .absent : .unreadable
    }
    guard v >= 0, v <= 255 else { return .unreadable }
    return .value(Int(v))
}

/// 这个字节是不是我们写的（bootflag.h 的 piano_bootflag_ours）
func bootFlagIsOurs(_ v: Int) -> Bool {
    if v == 0 { return true }
    return (v & 0xF8) == 0xA0 && (v & 0x03) != 0x03
}

/// 请求号作用在旧字节上应得到的新字节（bootflag.h 的
/// piano_bootflag_apply）；旧值不是我们的或请求号不对返回 nil。
func bootFlagExpected(old: Int, request: Int32) -> Int? {
    guard bootFlagIsOurs(old) else { return nil }
    var bits = old == 0 ? 0 : (old & 0x07)
    switch request {
    case 1: bits = (bits & ~0x03) | 0x01   // 下次进安卓
    case 2: bits = (bits & ~0x03) | 0x02   // 下次进 macOS
    case 3: bits = bits & ~0x03            // 清除一次性
    case 4: bits = bits | 0x04             // 默认安卓
    case 5: bits = bits & ~0x04            // 默认 macOS
    case 6: bits = 0                       // 全部复位
    default: return nil
    }
    return bits == 0 ? 0 : (0xA0 | bits)
}

/// 写一个标志请求并读回校验。返回 nil 成功，否则大白话错误。
/// 先直接写（sysctl 若允许普通用户写就不用密码）；没权限再弹
/// 系统管理员密码框用 sudo 等价方式写，密码由系统处理、app 看不到。
/// 必须在后台线程调用（可能弹密码框、不能卡界面）。
func writeBootFlagRequest(_ request: Int32) -> String? {
    guard case .value(let before) = probeBootFlag() else {
        return "读不到开机标志，没敢写。"
    }
    guard let expected = bootFlagExpected(old: before, request: request) else {
        return "开机标志现在是个不认识的值（可能是别的程序写的），" +
               "为安全起见没敢覆盖它。"
    }
    if before == expected { return nil }   // 已经是想要的状态，不用写

    var req = request
    let rc = sysctlbyname(bootFlagSysctlName, nil, nil, &req,
                          MemoryLayout<Int32>.size)
    if rc != 0 {
        // 直接写被拒：多半是要 root。弹管理员密码框再试一次。
        // request 是我们自己的常量（1/3/5），不是外部输入，拼命令安全。
        let src = "do shell script \"/usr/sbin/sysctl -w " +
                  "\(bootFlagSysctlName)=\(request)\" " +
                  "with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if err != nil {
            return "写开机标志被系统拒绝了（可能没输管理员密码，" +
                   "或内核还没打开写标志的开关）。"
        }
    }
    guard case .value(let after) = probeBootFlag(), after == expected else {
        return "开机标志写完读回对不上，为安全起见先不要重启。"
    }
    return nil
}

// MARK: - 路 2：找 esp 分区（只认卷标 SHENGESP）

struct ESPMount {
    let mount: String
    let toml: String
    let mountedByUs: Bool   // 是我们这次挂上的（用完可卸载还原现场）
}

/// 这个挂载点的卷标是不是正好 SHENGESP（用 diskutil 核实，
/// 不凭文件夹名猜，避免误改别的卷上的 unixnu.toml）。
func volumeLabelIsSHENGESP(atMount mount: String) -> Bool {
    let r = runCmd("/usr/sbin/diskutil", ["info", "-plist", mount])
    guard r.status == 0,
          let data = r.output.data(using: .utf8),
          let plist = try? PropertyListSerialization.propertyList(
              from: data, options: [], format: nil),
          let dict = plist as? [String: Any] else {
        return false
    }
    return (dict["VolumeName"] as? String) == "SHENGESP"
}

/// 在已挂载的卷里找卷标 SHENGESP 且含 EFI/UniXNU/unixnu.toml 的卷。
func findMountedESP() -> (mount: String, toml: String)? {
    let fm = FileManager.default
    guard let vols = try? fm.contentsOfDirectory(atPath: "/Volumes") else {
        return nil
    }
    for name in vols {
        let mount = "/Volumes/" + name
        let toml = mount + "/EFI/UniXNU/unixnu.toml"
        guard fm.fileExists(atPath: toml) else { continue }
        // 只认 SHENGESP 卷标：含 unixnu.toml 的其他卷（备份盘、
        // 安装镜像等）一律不碰，防止误改。
        guard volumeLabelIsSHENGESP(atMount: mount) else { continue }
        return (mount, toml)
    }
    return nil
}

/// 递归在 diskutil plist 里找卷标为 SHENGESP 的分区
func findSHENGESP(in obj: Any) -> (device: String, mountPoint: String?)? {
    if let dict = obj as? [String: Any] {
        if (dict["VolumeName"] as? String) == "SHENGESP",
           let dev = dict["DeviceIdentifier"] as? String {
            return (dev, dict["MountPoint"] as? String)
        }
        for v in dict.values {
            if let hit = findSHENGESP(in: v) { return hit }
        }
    } else if let arr = obj as? [Any] {
        for v in arr {
            if let hit = findSHENGESP(in: v) { return hit }
        }
    }
    return nil
}

/// 尝试拿到 esp：先看已挂载的，再用 diskutil mount 挂载
/// （普通用户先试；allowAdminPrompt 时失败再弹管理员密码框）。
/// 必须在后台线程调用。失败时 error 是大白话原因。
func mountESP(allowAdminPrompt: Bool) -> (esp: ESPMount?, error: String?) {
    if let found = findMountedESP() {
        return (ESPMount(mount: found.mount, toml: found.toml,
                         mountedByUs: false), nil)
    }

    let list = runCmd("/usr/sbin/diskutil", ["list", "-plist"])
    guard list.status == 0,
          let data = list.output.data(using: .utf8),
          let plist = try? PropertyListSerialization.propertyList(
              from: data, options: [], format: nil),
          let esp = findSHENGESP(in: plist) else {
        return (nil, "没找到卷标叫 SHENGESP 的开机菜单分区。" +
                     "这台机器的 esp 在 macOS 里可能看不见，需要真机验证。")
    }
    // 设备名只允许 diskXsY 这种形状，防止把奇怪字符串拼进命令
    guard esp.device.range(of: #"^disk[0-9]+s[0-9]+$"#,
                           options: .regularExpression) != nil else {
        return (nil, "开机菜单分区的设备名不正常，没敢动它。")
    }

    var r = runCmd("/usr/sbin/diskutil", ["mount", esp.device])
    if r.status != 0 && allowAdminPrompt {
        // 内置分区挂载可能需要管理员密码：弹系统密码框再试一次。
        // 密码由系统处理，本 app 看不到。
        let src = "do shell script \"/usr/sbin/diskutil mount " +
                  "\(esp.device)\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if err == nil {
            r = CmdResult(status: 0, output: "")
        }
    }
    guard r.status == 0, let found = findMountedESP() else {
        return (nil, allowAdminPrompt
            ? "开机菜单分区（SHENGESP）挂载不上（可能没输管理员密码）。"
            : "开机菜单分区（SHENGESP）没挂上，自动检查做不了" +
              "（挂它可能需要管理员密码，打开 app 时不弹密码框）。")
    }
    return (ESPMount(mount: found.mount, toml: found.toml,
                     mountedByUs: true), nil)
}

/// 我们挂上的 esp 用完尽量卸载，还原现场；失败不拦正事（已 sync）。
func unmountIfOurs(_ esp: ESPMount) {
    if esp.mountedByUs {
        _ = runCmd("/usr/sbin/diskutil", ["unmount", esp.mount])
    }
}

// MARK: - unixnu.toml 编辑（只动 [boot] 段的 default / timeout）

let markerPrefix = "# switch-to-android prev_default="

func regexMatch(_ pattern: String, in s: String) -> [String]? {
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    let range = NSRange(s.startIndex..., in: s)
    guard let m = re.firstMatch(in: s, range: range) else { return nil }
    var groups: [String] = []
    for i in 0..<m.numberOfRanges {
        if let r = Range(m.range(at: i), in: s) {
            groups.append(String(s[r]))
        } else {
            groups.append("")
        }
    }
    return groups
}

/// 读 toml 并规范化：去掉 BOM、CRLF/CR 统一成 LF。
/// 这样后面所有解析不用再操心 Windows 换行和文件头 BOM；
/// 写回时也是干净的 LF、无 BOM（UEFI 侧解析器两种都认）。
func readTomlFile(_ path: String) -> String? {
    guard let raw = try? String(contentsOfFile: path, encoding: .utf8)
    else { return nil }
    return normalizeToml(raw)
}

func normalizeToml(_ text: String) -> String {
    var t = text
    if t.hasPrefix("\u{FEFF}") { t.removeFirst() }
    t = t.replacingOccurrences(of: "\r\n", with: "\n")
    t = t.replacingOccurrences(of: "\r", with: "\n")
    return t
}

/// 这一行是不是段头，返回段名（如 "boot"、"entry"）；不是返回 nil。
/// 支持段头后跟注释：[boot] # 说明、[[entry]]#说明 都认。
func sectionHeaderName(_ trimmedLine: String) -> String? {
    guard let g = regexMatch(
        #"^\[\[?\s*([A-Za-z0-9_.\-]+)\s*\]\]?\s*(#.*)?$"#,
        in: trimmedLine) else {
        return nil
    }
    return g[1]
}

/// 读 [boot] 段现在的 default / timeout（读不到就给 nil）。
/// default 支持双引号和单引号两种 TOML 字符串写法，行尾注释不影响。
func readBootValues(_ text: String) -> (def: String?, timeout: Int?) {
    var inBoot = false
    var def: String? = nil
    var timeout: Int? = nil
    for rawLine in normalizeToml(text).components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if let section = sectionHeaderName(line) {
            inBoot = (section == "boot")
            continue
        }
        guard inBoot else { continue }
        if let g = regexMatch(#"^default\s*=\s*(?:"([^"]*)"|'([^']*)')"#,
                              in: line) {
            def = g[1].isEmpty && !g[2].isEmpty ? g[2] : g[1]
        }
        if let g = regexMatch(#"^timeout\s*=\s*([0-9]+)"#, in: line) {
            timeout = Int(g[1])
        }
    }
    return (def, timeout)
}

/// toml 里所有 [[entry]] 的 id（校验 default 是不是真有这一项）
func entryIDs(_ text: String) -> [String] {
    var inEntry = false
    var ids: [String] = []
    for rawLine in normalizeToml(text).components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if let section = sectionHeaderName(line) {
            inEntry = (section == "entry")
            continue
        }
        guard inEntry else { continue }
        if let g = regexMatch(#"^id\s*=\s*(?:"([^"]*)"|'([^']*)')"#,
                              in: line) {
            ids.append(g[1].isEmpty && !g[2].isEmpty ? g[2] : g[1])
        }
    }
    return ids
}

/// 一行值后面的注释部分（如 `default = "xnu" # 默认进 macOS`
/// 的 ` # 默认进 macOS`），改值时保留，不把人家的注释弄丢。
func trailingComment(of line: String) -> String {
    // 引号里的 # 不是注释；简单起见找闭合引号/数字之后的 #
    // 注意：这里不能用 #"..."# 原始字符串，模式里含 "# 会提前结束它
    guard let g = regexMatch(
        "^(?:[^\"]*\"[^\"]*\"|[^']*'[^']*'|[^#]*?)(\\s+#.*)$",
        in: line) else {
        return ""
    }
    return g[1]
}

/// 把 [boot] 段的 default/timeout 改成给定值；缺哪行就补哪行。
/// 其他内容（包括行尾注释）原样保留。
func setBootValues(_ text: String, def: String, timeout: Int) -> String {
    var lines = normalizeToml(text).components(separatedBy: "\n")
    var inBoot = false
    var bootLineIdx: Int? = nil
    var sawDefault = false
    var sawTimeout = false
    for i in lines.indices {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        if let section = sectionHeaderName(line) {
            inBoot = (section == "boot")
            if inBoot { bootLineIdx = i }
            continue
        }
        guard inBoot else { continue }
        if regexMatch(#"^default\s*="#, in: line) != nil {
            lines[i] = "default = \"\(def)\"" + trailingComment(of: lines[i])
            sawDefault = true
        } else if regexMatch(#"^timeout\s*="#, in: line) != nil {
            lines[i] = "timeout = \(timeout)" + trailingComment(of: lines[i])
            sawTimeout = true
        }
    }
    if let idx = bootLineIdx {
        var insertAt = idx + 1
        if !sawTimeout {
            lines.insert("timeout = \(timeout)", at: insertAt)
            insertAt += 1
        }
        if !sawDefault {
            lines.insert("default = \"\(def)\"", at: insertAt)
        }
    } else {
        // 没有 [boot] 段：在文件头补一段（正常 multiboot 的 toml 都有）
        lines.insert("[boot]\ntimeout = \(timeout)\ndefault = \"\(def)\"",
                     at: 0)
    }
    return lines.joined(separator: "\n")
}

/// marker 行里记的原值（恢复时用）。格式不对就当没有 marker。
func readMarker(_ text: String) -> (def: String, timeout: Int)? {
    for line in normalizeToml(text).components(separatedBy: "\n") {
        if line.hasPrefix(markerPrefix),
           let g = regexMatch(
               #"prev_default=([A-Za-z0-9_.\-]+)\s+prev_timeout=([0-9]+)"#,
               in: line),
           let t = Int(g[2]) {
            return (g[1], t)
        }
    }
    return nil
}

func removeMarker(_ text: String) -> String {
    normalizeToml(text).components(separatedBy: "\n")
        .filter { !$0.hasPrefix(markerPrefix) }
        .joined(separator: "\n")
}

// MARK: - 恢复值校验（非法值绝不写进 toml）

/// timeout 合法范围（秒）：0 = 菜单不停留，太长等于卡在菜单。
let validTimeoutRange = 0...60

/// 这组恢复值能不能写：default 必须是 toml 里真有的菜单项、
/// 不能是 android（恢复成安卓等于没恢复）、timeout 在合法范围。
func restoreValuesValid(def: String, timeout: Int, in text: String) -> Bool {
    guard def != "android",
          def.range(of: #"^[A-Za-z0-9_.\-]+$"#,
                    options: .regularExpression) != nil,
          validTimeoutRange.contains(timeout) else {
        return false
    }
    let ids = entryIDs(text)
    return !ids.isEmpty && ids.contains(def)
}

/// 决定恢复成什么：优先 marker 里记的原值（校验通过才用）；
/// marker 缺失或非法时退回 xnu/8 秒（同样要校验）；
/// 两个都不合法返回 nil —— 调用方不许写，给大白话提示。
func validatedRestoreValues(in text: String)
    -> (values: (def: String, timeout: Int)?, note: String?) {
    if let marker = readMarker(text) {
        if restoreValuesValid(def: marker.def, timeout: marker.timeout,
                              in: text) {
            return (marker, nil)
        }
        // marker 里的值非法：不写它，试兜底值，并告诉用户。
        if restoreValuesValid(def: "xnu", timeout: 8, in: text) {
            return ((def: "xnu", timeout: 8),
                    "记录里原来的开机默认不合法，已改用 macOS 项恢复。")
        }
        return (nil, "记录里原来的开机默认不合法，菜单里也没有 macOS 项" +
                     "可以恢复，没敢乱改。")
    }
    if restoreValuesValid(def: "xnu", timeout: 8, in: text) {
        return ((def: "xnu", timeout: 8), nil)
    }
    return (nil, "开机菜单里找不到 macOS 项，没敢乱改默认。")
}

/// 原子写：先写同目录临时文件、fsync，再 rename 覆盖原文件。
/// 中途断电/崩溃也不会留下写一半的 toml。返回是否成功。
func atomicWrite(_ text: String, to path: String) -> Bool {
    let tmp = path + ".tmp-switch-\(ProcessInfo.processInfo.processIdentifier)"
    defer { try? FileManager.default.removeItem(atPath: tmp) }
    do {
        try text.write(toFile: tmp, atomically: false, encoding: .utf8)
    } catch {
        return false
    }
    if let fh = FileHandle(forWritingAtPath: tmp) {
        try? fh.synchronize()
        fh.closeFile()
    }
    // rename 同目录内原子替换（FAT32 上也成立）
    guard rename(tmp, path) == 0 else { return false }
    _ = runCmd("/bin/sync", [])
    return true
}

/// 写回 toml：先备份（只备份第一次），原子写，写完整文件读回校验
/// （全文一致 + [boot] 值符合预期）；校验不过就把原文原子写回。
/// 返回 nil 表示成功，否则是给用户看的大白话错误。
func writeToml(path: String, newText: String,
               expectDefault: String, expectTimeout: Int) -> String? {
    let fm = FileManager.default
    let original = readTomlFile(path)
    let backup = path + ".bak-switch"
    if !fm.fileExists(atPath: backup) {
        try? fm.copyItem(atPath: path, toPath: backup)
    }
    let normalizedNew = normalizeToml(newText)
    guard atomicWrite(normalizedNew, to: path) else {
        return "写不进开机菜单分区（可能是没权限）。\n没有改动任何东西。"
    }
    let back = readTomlFile(path)
    let values = back.map { readBootValues($0) }
    guard back == normalizedNew,
          values?.def == expectDefault,
          values?.timeout == expectTimeout else {
        // 整文件校验没通过：尽量把原文写回去，别留半成品。
        if let original = original {
            _ = atomicWrite(original, to: path)
        }
        return "写完检查没通过，已尽量恢复原文件，为安全起见先不要重启。\n" +
               "请找人帮忙看一下 esp 分区里的 unixnu.toml" +
               "（备份在同目录 .bak-switch）。"
    }
    return nil
}

// MARK: - 重启（后台执行，不卡界面）

/// 用 System Events 重启。AppleScript 在后台线程跑，
/// 结果回调到主线程（nil = 成功，否则大白话错误）。
func restartMac(completion: @escaping (String?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
        var err: NSDictionary?
        NSAppleScript(source: "tell application \"System Events\" to restart")?
            .executeAndReturnError(&err)
        let message: String? = err == nil ? nil :
            "系统没让这个 app 自动重启（可能是没给「自动化」权限）。\n" +
            "请点左上角苹果菜单 →「重新启动…」。\n" +
            "重启后会自动进安卓（开机菜单出现时不用按）。"
        DispatchQueue.main.async { completion(message) }
    }
}

// MARK: - 界面（大字、大按钮）

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var statusLabel: NSTextField!
    var switchButton: NSButton!
    var restoreButton: NSButton!
    /// 正在做事（检查/切换/恢复）时锁住按钮，防重复点和竞态。
    var busy = false {
        didSet {
            switchButton?.isEnabled = !busy
            restoreButton?.isEnabled = !busy
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let rect = NSRect(x: 0, y: 0, width: 640, height: 520)
        window = NSWindow(contentRect: rect,
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "切到安卓"
        window.center()
        let content = window.contentView!

        let title = NSTextField(labelWithString: "想去安卓吗？")
        title.font = .boldSystemFont(ofSize: 34)
        title.alignment = .center
        title.frame = NSRect(x: 20, y: 440, width: 600, height: 50)
        content.addSubview(title)

        switchButton = NSButton(title: "切到安卓", target: self,
                                action: #selector(switchTapped))
        switchButton.font = .boldSystemFont(ofSize: 36)
        switchButton.bezelStyle = .rounded
        switchButton.frame = NSRect(x: 70, y: 300, width: 500, height: 110)
        content.addSubview(switchButton)

        restoreButton = NSButton(title: "恢复默认进 macOS", target: self,
                                 action: #selector(restoreTapped))
        restoreButton.font = .systemFont(ofSize: 22)
        restoreButton.bezelStyle = .rounded
        restoreButton.frame = NSRect(x: 120, y: 215, width: 400, height: 60)
        content.addSubview(restoreButton)

        statusLabel = NSTextField(wrappingLabelWithString: "")
        statusLabel.font = .systemFont(ofSize: 19)
        statusLabel.alignment = .center
        statusLabel.frame = NSRect(x: 30, y: 20, width: 580, height: 180)
        content.addSubview(statusLabel)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        autoRestoreIfNeeded()
    }

    func setStatus(_ s: String) { statusLabel.stringValue = s }

    /// 打开 app 时自动检查：主动尝试挂载 esp（不弹密码框的那种），
    /// 若默认还是安卓就自动恢复（模拟一次性）。挂不上/找不到就
    /// 大白话说明，不再静默跳过。后台跑，不卡界面。
    func autoRestoreIfNeeded() {
        busy = true
        setStatus("正在检查开机默认…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var flagNote = ""
            if case .value(let flag) = probeBootFlag() {
                if !bootFlagIsOurs(flag) {
                    flagNote = "\n注意：开机标志是个不认识的值，" +
                               "一次性切换可能用不了。"
                } else if flag != 0 && (flag & 0x04) != 0 {
                    flagNote = "\n注意：现在设的是默认进安卓，" +
                               "点「恢复默认进 macOS」可以改回来。"
                }
            }

            let (esp, mountError) = mountESP(allowAdminPrompt: false)
            guard let esp = esp else {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.setStatus(
                        "没能自动检查开机默认：\(mountError ?? "")\n" +
                        "如果上次切过安卓、怕下次开机还进安卓，" +
                        "点「恢复默认进 macOS」。" + flagNote)
                }
                return
            }
            defer { unmountIfOurs(esp) }

            guard let text = readTomlFile(esp.toml) else {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.setStatus("开机菜单文件读不出来，自动检查做不了。\n" +
                                    "点「恢复默认进 macOS」再试。" + flagNote)
                }
                return
            }
            guard readBootValues(text).def == "android" else {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.setStatus("开机默认正常（进 macOS）。\n" +
                                    "点上面大按钮，就会重启进安卓。\n" +
                                    "先保存好手头的东西。" + flagNote)
                }
                return
            }
            // 默认还是安卓：校验恢复值后自动恢复，非法值不写。
            let (values, note) = validatedRestoreValues(in: text)
            guard let values = values else {
                DispatchQueue.main.async {
                    self?.busy = false
                    self?.setStatus("注意：开机默认现在还是安卓。\n" +
                                    (note ?? "") + flagNote)
                }
                return
            }
            let restored = removeMarker(
                setBootValues(text, def: values.def, timeout: values.timeout))
            let err = writeToml(path: esp.toml, newText: restored,
                                expectDefault: values.def,
                                expectTimeout: values.timeout)
            DispatchQueue.main.async {
                self?.busy = false
                if let err = err {
                    self?.setStatus("注意：开机默认现在还是安卓。\n" + err +
                                    "\n可以点「恢复默认进 macOS」再试。" +
                                    flagNote)
                } else {
                    self?.setStatus("已自动恢复：下次开机默认进 macOS。" +
                                    (note.map { "\n" + $0 } ?? "") + "\n" +
                                    "想去安卓，点上面大按钮。" + flagNote)
                }
            }
        }
    }

    @objc func switchTapped() {
        confirm(title: "真的要切到安卓吗？",
                body: "电脑会马上重启。\n没保存的东西会丢，先保存好。\n\n" +
                      "重启后会自动进安卓，开机菜单出现时不用按。",
                yesTitle: "是的，切到安卓") { [weak self] in
            self?.doSwitch()
        }
    }

    @objc func restoreTapped() {
        guard !busy else { return }
        busy = true
        setStatus("正在恢复…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var notes: [String] = []
            var didSomething = false

            // 路 1：清掉一次性标志 + 默认改回 macOS（sysctl 在才做）。
            if case .value(let flag) = probeBootFlag() {
                if bootFlagIsOurs(flag) && flag != 0 {
                    if let err = writeBootFlagRequest(5) ?? writeBootFlagRequest(3) {
                        notes.append(err)
                    } else {
                        didSomething = true
                    }
                } else if bootFlagIsOurs(flag) {
                    didSomething = true   // 标志本来就是干净的
                } else {
                    notes.append("开机标志是个不认识的值，没敢动它。")
                }
            }

            // 路 2：esp toml 的 default 恢复（会弹管理员密码框挂载）。
            let (esp, mountError) = mountESP(allowAdminPrompt: true)
            if let esp = esp {
                defer { unmountIfOurs(esp) }
                if let text = readTomlFile(esp.toml) {
                    if readBootValues(text).def == "android" ||
                       readMarker(text) != nil {
                        let (values, note) = validatedRestoreValues(in: text)
                        if let values = values {
                            let restored = removeMarker(setBootValues(
                                text, def: values.def, timeout: values.timeout))
                            if let err = writeToml(
                                path: esp.toml, newText: restored,
                                expectDefault: values.def,
                                expectTimeout: values.timeout) {
                                notes.append(err)
                            } else {
                                didSomething = true
                                if let note = note { notes.append(note) }
                            }
                        } else {
                            notes.append(note ?? "恢复值不合法，没敢改。")
                        }
                    } else {
                        didSomething = true   // toml 默认本来就不是安卓
                    }
                } else {
                    notes.append("开机菜单文件读不出来。")
                }
            } else {
                // esp 没挂上：toml 的默认没检查到，如实说明，
                // 不能因为标志干净就假报全部恢复成功。
                notes.append((mountError ?? "没找到开机菜单分区。") +
                             "开机菜单文件的默认没检查到。")
            }

            DispatchQueue.main.async {
                self?.busy = false
                if didSomething && notes.isEmpty {
                    self?.setStatus("好了：下次开机默认进 macOS。")
                } else if didSomething {
                    self?.setStatus("已恢复开机默认进 macOS。\n" +
                                    notes.joined(separator: "\n"))
                } else {
                    self?.setStatus(
                        notes.joined(separator: "\n") +
                        "\n开机菜单出现时，用音量键选 macOS、" +
                        "按电源键确认，也能进 macOS。")
                }
            }
        }
    }

    func doSwitch() {
        guard !busy else { return }
        busy = true
        setStatus("正在准备…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            func fail(_ msg: String, offerRestart: Bool) {
                DispatchQueue.main.async {
                    self.busy = false
                    self.setStatus(msg)
                    if offerRestart {
                        self.confirm(
                            title: "要现在重启、自己选吗？",
                            body: "重启后会出现开机菜单。\n" +
                                  "用音量键选 HyperOS (Android)，按电源键确认。\n" +
                                  "或者开机时按住音量上，也能直接进安卓。",
                            yesTitle: "现在重启") { [weak self] in
                            restartMac { err in
                                if let err = err { self?.setStatus(err) }
                            }
                        }
                    }
                }
            }

            func goRestart(_ readyMessage: String) {
                _ = runCmd("/bin/sync", [])
                DispatchQueue.main.async {
                    self.setStatus(readyMessage)
                    restartMac { [weak self] err in
                        self?.busy = false
                        if let err = err { self?.setStatus(err) }
                    }
                }
            }

            // 路 1：一次性标志 sysctl 在就优先用它（真一次性，
            // 不改默认、不用恢复）。写失败再退回路 2，不直接放弃。
            var flagFailure: String? = nil
            if case .value(let flag) = probeBootFlag() {
                if bootFlagIsOurs(flag) {
                    if let err = writeBootFlagRequest(1) {
                        flagFailure = err
                    } else {
                        goRestart("准备好了，正在重启…\n" +
                                  "这次会直接进安卓，下次开机自动回 macOS。")
                        return
                    }
                } else {
                    flagFailure = "开机标志是个不认识的值，没敢覆盖它。"
                }
            }

            // 路 2：改 esp toml 的 default（兜底）。
            let (esp, mountError) = mountESP(allowAdminPrompt: true)
            guard let esp = esp else {
                fail((flagFailure.map { $0 + "\n" } ?? "") +
                     (mountError ?? "没找到开机菜单分区。") +
                     "\n自动切换用不了。",
                     offerRestart: true)
                return
            }
            guard let text = readTomlFile(esp.toml) else {
                unmountIfOurs(esp)
                fail("开机菜单文件读不出来，自动切换用不了。", offerRestart: true)
                return
            }
            guard entryIDs(text).contains("android") else {
                unmountIfOurs(esp)
                fail("开机菜单里没有安卓这一项，自动切换用不了。\n" +
                     "可能这份 esp 不是双系统版本。", offerRestart: true)
                return
            }

            let cur = readBootValues(text)
            var newText = text
            if readMarker(text) == nil {
                // 记录原值前先校验：原值非法就记兜底值，
                // 保证将来恢复时写进去的一定是合法值。
                let prevDef = cur.def.flatMap {
                    restoreValuesValid(def: $0,
                                       timeout: cur.timeout ?? 8,
                                       in: text) ? $0 : nil
                } ?? "xnu"
                let prevTimeout = cur.timeout.flatMap {
                    validTimeoutRange.contains($0) ? $0 : nil
                } ?? 8
                newText = markerPrefix +
                    "\(prevDef) prev_timeout=\(prevTimeout)\n" + newText
            }
            // 菜单至少停 8 秒：不用按会自动进安卓，想改主意也来得及按键。
            let curTimeout = cur.timeout.flatMap {
                validTimeoutRange.contains($0) ? $0 : nil
            } ?? 8
            let timeout = min(max(curTimeout, 8), 60)
            newText = setBootValues(newText, def: "android", timeout: timeout)

            if let err = writeToml(path: esp.toml, newText: newText,
                                   expectDefault: "android",
                                   expectTimeout: timeout) {
                unmountIfOurs(esp)
                fail(err, offerRestart: true)
                return
            }
            // 尽量卸载 esp，保证文件落盘；失败也不拦重启（已 sync 过）。
            _ = runCmd("/usr/sbin/diskutil", ["unmount", esp.mount])

            goRestart("准备好了，正在重启…\n" +
                      "开机菜单出现后不用按，等几秒会自动进安卓。\n" +
                      "下次回 macOS 打开本 app 会自动恢复默认。")
        }
    }

    /// 大按钮二次确认（sheet）
    func confirm(title: String, body: String, yesTitle: String,
                 onYes: @escaping () -> Void) {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let content = panel.contentView!

        let t = NSTextField(labelWithString: title)
        t.font = .boldSystemFont(ofSize: 28)
        t.alignment = .center
        t.frame = NSRect(x: 20, y: 310, width: 520, height: 45)
        content.addSubview(t)

        let b = NSTextField(wrappingLabelWithString: body)
        b.font = .systemFont(ofSize: 20)
        b.alignment = .center
        b.frame = NSRect(x: 30, y: 185, width: 500, height: 120)
        content.addSubview(b)

        let yes = ConfirmButton(title: yesTitle) { [weak self] in
            self?.window.endSheet(panel)
            onYes()
        }
        yes.font = .boldSystemFont(ofSize: 26)
        yes.bezelStyle = .rounded
        yes.frame = NSRect(x: 60, y: 95, width: 440, height: 75)
        content.addSubview(yes)

        let no = ConfirmButton(title: "不要，取消") { [weak self] in
            self?.window.endSheet(panel)
        }
        no.font = .systemFont(ofSize: 24)
        no.bezelStyle = .rounded
        no.frame = NSRect(x: 60, y: 15, width: 440, height: 65)
        content.addSubview(no)

        window.beginSheet(panel, completionHandler: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(
        _ sender: NSApplication) -> Bool { true }
}

/// 带闭包回调的大按钮
final class ConfirmButton: NSButton {
    private let handler: () -> Void
    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(fire)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 未实现") }
    @objc func fire() { handler() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
