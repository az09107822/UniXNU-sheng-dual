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
// OTA 试启动拦截：esp 双槽 OTA（scripts/esp-ota/）试启动期间，
// EFI/boot-state（注意：在 EFI/ 下，不在 EFI/UniXNU/ 下；与
// esp-ota 脚本和 selector guard 的约定一致）记着 state=trial，
// 每次到开机菜单计数 +1，没及时 promote 升格就会自动退回旧版。
// 所以切安卓前先读这个文件：还在 trial 就弹窗拦下、不重启，
// 提示先确认新版正常并升格；读不到/看不懂时不误拦，弹窗说明
// 无法确认、让用户二次确认后可继续。已自动退回旧版
// （state=rolled-back）时不劝 promote（那会把坏的新版升格），
// 只提醒先 rollback 收尾，确认后可继续。
//
// 单实例：启动时若已有同 bundle id 的实例在跑，激活它并退出，
// 避免两个窗口同时改 esp 配置互相打架。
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
func findMountedESPs() -> [(mount: String, toml: String)] {
    let fm = FileManager.default
    guard let vols = try? fm.contentsOfDirectory(atPath: "/Volumes") else {
        return []
    }
    var hits: [(mount: String, toml: String)] = []
    for name in vols {
        let mount = "/Volumes/" + name
        let toml = mount + "/EFI/UniXNU/unixnu.toml"
        guard fm.fileExists(atPath: toml) else { continue }
        guard volumeLabelIsSHENGESP(atMount: mount) else { continue }
        hits.append((mount, toml))
    }
    return hits
}

/// 恰好一个才返回；多个 SHENGESP（备份盘等）拒绝猜，返回 nil，
/// mountESP 会给出明确报错让用户拔掉备份盘。
func findMountedESP() -> (mount: String, toml: String)? {
    let hits = findMountedESPs()
    return hits.count == 1 ? hits[0] : nil
}

/// 递归在 diskutil plist 里找全部卷标为 SHENGESP 的分区
func findAllSHENGESP(in obj: Any) -> [(device: String, mountPoint: String?)] {
    var hits: [(device: String, mountPoint: String?)] = []
    if let dict = obj as? [String: Any] {
        if (dict["VolumeName"] as? String) == "SHENGESP",
           let dev = dict["DeviceIdentifier"] as? String {
            hits.append((dev, dict["MountPoint"] as? String))
        }
        for v in dict.values { hits += findAllSHENGESP(in: v) }
    } else if let arr = obj as? [Any] {
        for v in arr { hits += findAllSHENGESP(in: v) }
    }
    return hits
}

/// 尝试拿到 esp：先看已挂载的，再用 diskutil mount 挂载
/// （普通用户先试；allowAdminPrompt 时失败再弹管理员密码框）。
/// 必须在后台线程调用。失败时 error 是大白话原因。
func mountESP(allowAdminPrompt: Bool) -> (esp: ESPMount?, error: String?) {
    if findMountedESPs().count > 1 {
        return (nil, "发现多个卷标叫 SHENGESP 的卷（可能插了备份盘）。" +
                     "为防改错，请拔掉备份盘/U盘后重试。")
    }
    if let found = findMountedESP() {
        return (ESPMount(mount: found.mount, toml: found.toml,
                         mountedByUs: false), nil)
    }

    let list = runCmd("/usr/sbin/diskutil", ["list", "-plist"])
    guard list.status == 0,
          let data = list.output.data(using: .utf8),
          let plist = try? PropertyListSerialization.propertyList(
              from: data, options: [], format: nil) else {
        return (nil, "没找到卷标叫 SHENGESP 的开机菜单分区。" +
                     "这台机器的 esp 在 macOS 里可能看不见，需要真机验证。")
    }
    let espCandidates = findAllSHENGESP(in: plist)
    if espCandidates.count > 1 {
        return (nil, "发现多个卷标叫 SHENGESP 的分区（可能插了备份盘）。" +
                     "为防改错，请拔掉备份盘/U盘后重试。")
    }
    guard let esp = espCandidates.first else {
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

// MARK: - OTA 试启动状态（esp 的 EFI/boot-state）
//
// 约定路径：<esp>/EFI/boot-state（同目录还有 EFI/boot-count 镜像），
// 与 scripts/esp-ota/lib.sh 的 OTA_STATE、patch-uefi-multiboot.py
// guard 的 \EFI\boot-state 一致；不在 EFI/UniXNU/ 下面。
// 规范格式是 key=value 每行一个、state 值补空格到 12 字符；
// 读取时做与 lib.sh 相同的规范化：去 BOM、CRLF/CR、键值两边
// 空白，值取第一个词（补的空格自然去掉）。重复键值冲突、
// 不认识的 state、文件读不出都算 unknown，绝不猜。

enum OTAState {
    case none                    // esp 能读且没有 boot-state：没在试启动
    case stable                  // 已升格
    case trial(attempts: Int?)   // 试启动中，还没升格
    case rolledBack              // 已自动退回旧版，还没收尾
    case unknown(String)         // 读不到/看不懂（大白话原因）
}

/// 解析 boot-state 文本。纯函数，方便对照 lib.sh 的 ota_state_classify。
func parseOTAState(_ raw: String) -> OTAState {
    var values: [String: String] = [:]
    var stateConflict = false
    var attemptsConflict = false
    for rawLine in normalizeToml(raw).components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard let eq = line.firstIndex(of: "=") else { continue }
        let key = String(line[..<eq])
            .trimmingCharacters(in: .whitespaces)
        let rest = String(line[line.index(after: eq)...])
            .trimmingCharacters(in: .whitespaces)
        let value = rest.split(whereSeparator: { $0.isWhitespace })
            .first.map(String.init) ?? ""
        guard !key.isEmpty else { continue }
        // 与 lib.sh 一致：只有 state 重复冲突才判 unknown；
        // attempts 冲突只是次数不可信，不影响拦截结论。
        if let old = values[key], old != value {
            if key == "state" { stateConflict = true }
            if key == "attempts" { attemptsConflict = true }
        }
        if values[key] == nil { values[key] = value }
    }
    if stateConflict {
        return .unknown("开机状态文件里有互相矛盾的记录")
    }
    switch values["state"] {
    case "trial":
        let attempts = attemptsConflict ? nil :
            values["attempts"].flatMap { v -> Int? in
                (v.count == 1 && v.first?.isNumber == true) ? Int(v) : nil
            }
        return .trial(attempts: attempts)
    case "stable":
        return .stable
    case "rolled-back":
        return .rolledBack
    default:
        return .unknown("开机状态文件看不懂")
    }
}

/// 读已挂载 esp 的 OTA 状态。boot-state 不存在但 boot-count 还在，
/// 说明标记被删了一半，算 unknown，不当成「没在试启动」。
func readOTAState(espMount mount: String) -> OTAState {
    let fm = FileManager.default
    let statePath = mount + "/EFI/boot-state"
    guard fm.fileExists(atPath: statePath) else {
        if fm.fileExists(atPath: mount + "/EFI/boot-count") {
            return .unknown("开机状态文件缺了一半")
        }
        return .none
    }
    guard let raw = try? String(contentsOfFile: statePath,
                                encoding: .utf8) else {
        return .unknown("开机状态文件读不出来")
    }
    return parseOTAState(raw)
}

/// 切安卓前的 OTA 检查结论。
enum OTASwitchCheck {
    case clear                       // 确认不在试启动，可直接切
    case blockedTrial(attempts: Int?) // 试启动中：拦下，不重启
    case needsConfirm(title: String, body: String) // 无法确认/已退回：二次确认
}

/// 把 OTA 状态翻译成切安卓前的结论。大白话文案集中在这里。
func otaSwitchCheck(for state: OTAState) -> OTASwitchCheck {
    switch state {
    case .none, .stable:
        return .clear
    case .trial(let attempts):
        return .blockedTrial(attempts: attempts)
    case .rolledBack:
        return .needsConfirm(
            title: "新版已经自动退回旧版了",
            body: "上次更新的新版没确认成功，系统已经自动用回旧版，" +
                  "但还没收尾。\n\n建议先按更新说明跑 rollback 收尾，" +
                  "不要运行 promote（那会把没确认的新版变成正式版）。\n\n" +
                  "现在还是要切到安卓吗？")
    case .unknown(let reason):
        return .needsConfirm(
            title: "没法确认是不是在试启动新版",
            body: "\(reason)，所以没法确认新版是不是还在试启动、" +
                  "还没升格。\n\n如果确实在试启动，现在切到安卓，" +
                  "回来时可能被当成试启动失败，自动退回旧版。\n\n" +
                  "确定现在还是要切到安卓吗？")
    }
}

/// 切安卓前检查：尝试挂载 esp（不弹管理员密码框）读 boot-state。
/// 挂不上也算 unknown（二次确认），不误拦。必须在后台线程调用。
func checkOTAStateBeforeSwitch() -> OTASwitchCheck {
    let (esp, mountError) = mountESP(allowAdminPrompt: false)
    guard let esp = esp else {
        return otaSwitchCheck(for: .unknown(
            mountError ?? "开机菜单分区没挂上"))
    }
    defer { unmountIfOurs(esp) }
    return otaSwitchCheck(for: readOTAState(espMount: esp.mount))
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

            // 顺带看一眼 OTA 状态：试启动中就提醒尽快升格，
            // 切安卓时也会被拦下（见 doSwitch）。
            switch readOTAState(espMount: esp.mount) {
            case .trial:
                flagNote += "\n注意：新版还在试启动、还没升格。" +
                            "确认用着正常后请尽快运行 promote 升格；" +
                            "升格前切安卓会被拦下。"
            case .rolledBack:
                flagNote += "\n注意：新版已自动退回旧版、还没收尾。" +
                            "请按更新说明跑 rollback，不要 promote。"
            case .none, .stable, .unknown:
                break
            }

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

    /// 切安卓入口：先查 OTA 试启动状态，再决定拦下、二次确认还是
    /// 直接切。trial 时弹窗说明并停下，绝不重启；读不到时弹窗
    /// 说明无法确认，用户二次确认后才继续（不误拦）。
    func doSwitch() {
        guard !busy else { return }
        busy = true
        setStatus("正在检查新版试启动状态…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let check = checkOTAStateBeforeSwitch()
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch check {
                case .clear:
                    self.proceedSwitch(otaUnknownConfirmed: false)
                case .blockedTrial(let attempts):
                    self.busy = false
                    let tried = attempts.map {
                        "（已经试启动了 \($0) 次）"
                    } ?? ""
                    let body = "新版系统还在试启动\(tried)，还没确认升格。\n\n" +
                        "现在切到安卓，回来时可能被当成试启动失败，" +
                        "自动退回旧版。\n\n" +
                        "请先确认新版用着正常，按更新说明运行 promote " +
                        "升格成正式版，再来切安卓。\n" +
                        "这次没有重启，什么都没改。"
                    self.setStatus("先别切：新版还在试启动，还没升格。\n" +
                                   "确认新版正常并升格后，再切安卓。")
                    self.showNotice(title: "先别切到安卓", body: body)
                case .needsConfirm(let title, let body):
                    self.confirm(title: title, body: body,
                                 yesTitle: "确定，切到安卓",
                                 onNo: { [weak self] in
                                     self?.busy = false
                                     self?.setStatus("已取消，没有重启。")
                                 }) { [weak self] in
                        self?.proceedSwitch(otaUnknownConfirmed: true)
                    }
                }
            }
        }
    }

    /// 真正执行切换（OTA 检查已通过，或用户已二次确认无法确认）。
    /// otaUnknownConfirmed 为 false 时，路 2 挂上 esp 后还会复查
    /// 一次 boot-state：万一那时才读出 trial，仍然拦下不重启。
    func proceedSwitch(otaUnknownConfirmed: Bool) {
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

            func goRestart(_ readyMessage: String,
                           onRestartError: (() -> Void)? = nil) {
                _ = runCmd("/bin/sync", [])
                DispatchQueue.main.async {
                    self.setStatus(readyMessage)
                    restartMac { [weak self] err in
                        self?.busy = false
                        if let err = err {
                            onRestartError?()
                            self?.setStatus(err)
                        }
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
                                  "这次会直接进安卓，下次开机自动回 macOS。") {
                            // 重启失败：清掉一次性标志，防下次手动重启意外进安卓
                            DispatchQueue.global(qos: .userInitiated).async {
                                _ = writeBootFlagRequest(3)
                            }
                        }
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
            // 复查 OTA 状态：切前检查时 esp 可能没挂上（unknown），
            // 现在挂上了就能读准。读出 trial 必须拦下，且不许
            // offerRestart 绕过拦截；读出无法确认而用户还没二次
            // 确认过，也停下，让用户再点一次走确认流程。
            switch otaSwitchCheck(for: readOTAState(espMount: esp.mount)) {
            case .clear:
                break
            case .blockedTrial:
                unmountIfOurs(esp)
                fail("先别切：新版还在试启动，还没升格。\n" +
                     "请先确认新版用着正常，按更新说明运行 promote " +
                     "升格成正式版，再来切安卓。\n" +
                     "这次没有重启，什么都没改。",
                     offerRestart: false)
                return
            case .needsConfirm where !otaUnknownConfirmed:
                unmountIfOurs(esp)
                fail("没法确认新版是不是还在试启动。\n" +
                     "请再点一次「切到安卓」，看清弹窗后再决定。\n" +
                     "这次没有重启，什么都没改。",
                     offerRestart: false)
                return
            case .needsConfirm:
                break   // 用户已二次确认，继续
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
            // 菜单至少停 15 秒：不用按会自动进安卓，想改主意/回 macOS
            // 也来得及按键（default=android 是持久的，时间给足防陷阱）。
            let curTimeout = cur.timeout.flatMap {
                validTimeoutRange.contains($0) ? $0 : nil
            } ?? 15
            let timeout = min(max(curTimeout, 15), 60)
            newText = setBootValues(newText, def: "android", timeout: timeout)

            if let err = writeToml(path: esp.toml, newText: newText,
                                   expectDefault: "android",
                                   expectTimeout: timeout) {
                unmountIfOurs(esp)
                fail(err, offerRestart: true)
                return
            }
            // 只卸自己挂的 esp（别人/OTA 正在用的不能中途卸）；sync 保证落盘。
            _ = runCmd("/bin/sync", [])
            unmountIfOurs(esp)

            goRestart("准备好了，正在重启…\n" +
                      "开机菜单出现后不用按，等几秒会自动进安卓。\n" +
                      "下次回 macOS 打开本 app 会自动恢复默认。")
        }
    }

    /// 大按钮二次确认（sheet）。onNo 可选，取消时回调（比如解锁按钮）。
    func confirm(title: String, body: String, yesTitle: String,
                 onNo: (() -> Void)? = nil,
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
            onNo?()
        }
        no.font = .systemFont(ofSize: 24)
        no.bezelStyle = .rounded
        no.frame = NSRect(x: 60, y: 15, width: 440, height: 65)
        content.addSubview(no)

        window.beginSheet(panel, completionHandler: nil)
    }

    /// 单按钮大字提示（sheet），用于 OTA trial 拦截这类
    /// 「只有知道了、没有绕过选项」的场合。
    func showNotice(title: String, body: String) {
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
        b.frame = NSRect(x: 30, y: 140, width: 500, height: 165)
        content.addSubview(b)

        let ok = ConfirmButton(title: "知道了") { [weak self] in
            self?.window.endSheet(panel)
        }
        ok.font = .boldSystemFont(ofSize: 26)
        ok.bezelStyle = .rounded
        ok.frame = NSRect(x: 60, y: 40, width: 440, height: 75)
        content.addSubview(ok)

        window.beginSheet(panel, completionHandler: nil)
    }

    /// 已有实例时再次打开 app（登录项 + 手动双击等）：把窗口带到前面。
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        if window != nil {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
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

// 单实例：已有同 bundle id 的实例在跑就激活它、本进程退出，
// 避免两个窗口同时挂载 esp、改 unixnu.toml 互相打架。
// bundle id 与 build.sh 写的 Info.plist 一致；裸二进制运行时
// Bundle.main 没有 id，退回这个常量，仍能找到正式 app 的实例。
let switchBundleID = Bundle.main.bundleIdentifier
    ?? "local.sheng.switch-to-android"
let ownPID = ProcessInfo.processInfo.processIdentifier
let switchOthers = NSRunningApplication
    .runningApplications(withBundleIdentifier: switchBundleID)
    .filter { $0.processIdentifier != ownPID && !$0.isTerminated }
if let existing = switchOthers.min(by: { $0.processIdentifier < $1.processIdentifier }),
   existing.processIdentifier < ownPID {
    // pid 最小者留下；自己最小就留下（对方会退出），防双双退出
    existing.unhide()
    existing.activate(options: [.activateAllWindows])
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
