// SPDX-License-Identifier: BSD-2-Clause-Patent
//
// 切到安卓 (Switch to Android) — 小米平板 6S Pro (sheng) macOS 大按钮工具
//
// 机制说明（为什么这样写）：
//   开机菜单里选 HyperOS 时，UEFI 写 SPMI SDAM 0x7149 一次性标志再重启
//   （见 scripts/patch-uefi-multiboot.py 与 firmware/selector/bootflag.h）。
//   macOS 用户层程序没有办法直接写 SPMI：那是裸机 MMIO，仓库里也没有
//   已实现的 macOS sysctl/kext 写标志接口（bootflag.h 注释里提到的
//   "macOS sysctl" writer 目前不存在）。
//   因此本 app 走次优但可行的路：找到 esp 分区（FAT32，卷标 SHENGESP），
//   把 EFI/UniXNU/unixnu.toml 的 [boot] default 改成 "android"，再重启。
//   开机菜单倒计时结束后就会自动进安卓，不用按键。
//   这不是一次性标志：改完之后每次开机默认都是安卓，直到恢复为止。
//   所以 app 每次打开时若发现 esp 已挂载且 default 还是 android，
//   会自动恢复成原来的 default；也提供「恢复默认进 macOS」大按钮。
//   建议把本 app 加入 macOS「登录项」，这样每次进 macOS 都会自动恢复。
//
// 任何一步失败都不会硬来：弹大白话提示，并给出手动办法
// （普通重启后在开机菜单里选 HyperOS，或开机按住音量上直进安卓）。
//
// 界面借鉴了 OPPO Pad Mini 项目 opd-switch 的「大按钮 + 二次确认」思路
// （BSD-2-Clause-Patent），未复制其代码；其 SDAM/GBL 机制与 sheng 不同。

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

// MARK: - 找 esp 分区

/// 在已挂载的卷里找 EFI/UniXNU/unixnu.toml，返回 (挂载点, toml 路径)
func findMountedESP() -> (mount: String, toml: String)? {
    let fm = FileManager.default
    var candidates: [String] = []
    if let vols = try? fm.contentsOfDirectory(atPath: "/Volumes") {
        // SHENGESP 优先
        candidates = vols.sorted { a, _ in a == "SHENGESP" }
            .map { "/Volumes/" + $0 }
    }
    for mount in candidates {
        let toml = mount + "/EFI/UniXNU/unixnu.toml"
        if fm.fileExists(atPath: toml) {
            return (mount, toml)
        }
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

/// 尝试挂载 esp。成功返回 (挂载点, toml 路径)，失败返回 nil。
func mountESP() -> (mount: String, toml: String)? {
    if let found = findMountedESP() { return found }

    let list = runCmd("/usr/sbin/diskutil", ["list", "-plist"])
    guard list.status == 0,
          let data = list.output.data(using: .utf8),
          let plist = try? PropertyListSerialization.propertyList(
              from: data, options: [], format: nil),
          let esp = findSHENGESP(in: plist) else {
        return nil
    }
    // 设备名只允许 diskXsY 这种形状，防止把奇怪字符串拼进命令
    guard esp.device.range(of: #"^disk[0-9]+s[0-9]+$"#,
                           options: .regularExpression) != nil else {
        return nil
    }

    var r = runCmd("/usr/sbin/diskutil", ["mount", esp.device])
    if r.status != 0 {
        // 内置分区挂载可能需要管理员密码：弹系统密码框再试一次。
        // 密码由系统处理，本 app 看不到。
        let src = "do shell script \"/usr/sbin/diskutil mount \(esp.device)\" with administrator privileges"
        var err: NSDictionary?
        NSAppleScript(source: src)?.executeAndReturnError(&err)
        if err != nil { return nil }
        r = CmdResult(status: 0, output: "")
    }
    _ = r
    return findMountedESP()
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

/// 读 [boot] 段现在的 default / timeout（读不到就给 nil）
func readBootValues(_ text: String) -> (def: String?, timeout: Int?) {
    var inBoot = false
    var def: String? = nil
    var timeout: Int? = nil
    for rawLine in text.components(separatedBy: "\n") {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("[") {
            inBoot = (line == "[boot]")
            continue
        }
        guard inBoot else { continue }
        if let g = regexMatch(#"^default\s*=\s*"([^"]*)""#, in: line) {
            def = g[1]
        }
        if let g = regexMatch(#"^timeout\s*=\s*([0-9]+)"#, in: line) {
            timeout = Int(g[1])
        }
    }
    return (def, timeout)
}

/// 把 [boot] 段的 default/timeout 改成给定值；缺哪行就补哪行。
/// 其他内容原样保留。
func setBootValues(_ text: String, def: String, timeout: Int) -> String {
    var lines = text.components(separatedBy: "\n")
    var inBoot = false
    var bootLineIdx: Int? = nil
    var sawDefault = false
    var sawTimeout = false
    for i in lines.indices {
        let line = lines[i].trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("[") {
            inBoot = (line == "[boot]")
            if inBoot { bootLineIdx = i }
            continue
        }
        guard inBoot else { continue }
        if regexMatch(#"^default\s*="#, in: line) != nil {
            lines[i] = "default = \"\(def)\""
            sawDefault = true
        } else if regexMatch(#"^timeout\s*="#, in: line) != nil {
            lines[i] = "timeout = \(timeout)"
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
        lines.insert("[boot]\ntimeout = \(timeout)\ndefault = \"\(def)\"", at: 0)
    }
    return lines.joined(separator: "\n")
}

/// marker 行里记的原值（恢复时用）
func readMarker(_ text: String) -> (def: String, timeout: Int)? {
    for line in text.components(separatedBy: "\n") {
        if line.hasPrefix(markerPrefix),
           let g = regexMatch(#"prev_default=(\S+)\s+prev_timeout=([0-9]+)"#, in: line),
           let t = Int(g[2]) {
            return (g[1], t)
        }
    }
    return nil
}

func removeMarker(_ text: String) -> String {
    text.components(separatedBy: "\n")
        .filter { !$0.hasPrefix(markerPrefix) }
        .joined(separator: "\n")
}

/// 写回 toml：先备份（只备份第一次），写完读回校验，再 sync。
/// 返回 nil 表示成功，否则是给用户看的大白话错误。
func writeToml(path: String, newText: String, expectDefault: String) -> String? {
    let fm = FileManager.default
    let backup = path + ".bak-switch"
    if !fm.fileExists(atPath: backup) {
        try? fm.copyItem(atPath: path, toPath: backup)
    }
    do {
        try newText.write(toFile: path, atomically: false, encoding: .utf8)
    } catch {
        return "写不进开机菜单分区（可能是没权限）。\n没有改动任何东西。"
    }
    if let fh = FileHandle(forWritingAtPath: path) {
        try? fh.synchronize()
        fh.closeFile()
    }
    _ = runCmd("/bin/sync", [])
    guard let back = try? String(contentsOfFile: path, encoding: .utf8),
          readBootValues(back).def == expectDefault else {
        return "写完检查没通过，为安全起见先不要重启。\n请找人帮忙看一下 esp 分区里的 unixnu.toml。"
    }
    return nil
}

// MARK: - 重启

/// 用 System Events 重启。返回 nil 成功，否则大白话错误。
func restartMac() -> String? {
    var err: NSDictionary?
    NSAppleScript(source: "tell application \"System Events\" to restart")?
        .executeAndReturnError(&err)
    if err != nil {
        return "系统没让这个 app 自动重启（可能是没给「自动化」权限）。\n" +
               "请点左上角苹果菜单 →「重新启动…」。\n" +
               "开机菜单出现后不用按，等几秒会自动进安卓。"
    }
    return nil
}

// MARK: - 界面（大字、大按钮）

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var statusLabel: NSTextField!
    var switchButton: NSButton!
    var restoreButton: NSButton!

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

    /// 打开 app 时若 esp 已挂载且默认还是安卓，自动恢复（模拟一次性）。
    /// 不主动挂载，避免登录时突然弹密码框。
    func autoRestoreIfNeeded() {
        guard let esp = findMountedESP(),
              let text = try? String(contentsOfFile: esp.toml, encoding: .utf8),
              readBootValues(text).def == "android" else {
            setStatus("点上面大按钮，就会重启进安卓。\n先保存好手头的东西。")
            return
        }
        let prev = readMarker(text) ?? (def: "xnu", timeout: 8)
        let restored = removeMarker(
            setBootValues(text, def: prev.def, timeout: prev.timeout))
        if let err = writeToml(path: esp.toml, newText: restored,
                               expectDefault: prev.def) {
            setStatus("注意：开机默认现在还是安卓。\n" + err +
                      "\n可以点「恢复默认进 macOS」再试。")
        } else {
            setStatus("已自动恢复：下次开机默认进 macOS。\n" +
                      "想去安卓，点上面大按钮。")
        }
    }

    @objc func switchTapped() {
        confirm(title: "真的要切到安卓吗？",
                body: "电脑会马上重启。\n没保存的东西会丢，先保存好。\n\n" +
                      "开机菜单出现后不用按，等几秒会自动进安卓。",
                yesTitle: "是的，切到安卓") { [weak self] in
            self?.doSwitch()
        }
    }

    @objc func restoreTapped() {
        setStatus("正在恢复…")
        DispatchQueue.global().async { [weak self] in
            guard let esp = mountESP(),
                  let text = try? String(contentsOfFile: esp.toml,
                                         encoding: .utf8) else {
                DispatchQueue.main.async {
                    self?.setStatus("没找到开机菜单分区（esp），恢复不了。\n" +
                        "开机菜单出现时，用音量键选 macOS、按电源键确认，也能进 macOS。")
                }
                return
            }
            let prev = readMarker(text) ?? (def: "xnu", timeout: 8)
            let restored = removeMarker(
                setBootValues(text, def: prev.def, timeout: prev.timeout))
            let err = writeToml(path: esp.toml, newText: restored,
                                expectDefault: prev.def)
            DispatchQueue.main.async {
                if let err = err {
                    self?.setStatus(err)
                } else {
                    self?.setStatus("好了：下次开机默认进 macOS。")
                }
            }
        }
    }

    func doSwitch() {
        setStatus("正在准备…")
        switchButton.isEnabled = false
        DispatchQueue.global().async { [weak self] in
            func fail(_ msg: String, offerRestart: Bool) {
                DispatchQueue.main.async {
                    self?.switchButton.isEnabled = true
                    self?.setStatus(msg)
                    if offerRestart {
                        self?.confirm(
                            title: "要现在重启、自己选吗？",
                            body: "重启后会出现开机菜单。\n" +
                                  "用音量键选 HyperOS (Android)，按电源键确认。\n" +
                                  "或者开机时按住音量上，也能直接进安卓。",
                            yesTitle: "现在重启") {
                            if let err = restartMac() {
                                self?.setStatus(err)
                            }
                        }
                    }
                }
            }

            guard let esp = mountESP() else {
                fail("没找到开机菜单分区（esp / SHENGESP），自动切换用不了。\n" +
                     "这台机器的 esp 在 macOS 里可能看不见，需要真机验证。",
                     offerRestart: true)
                return
            }
            guard let text = try? String(contentsOfFile: esp.toml,
                                         encoding: .utf8) else {
                fail("开机菜单文件读不出来，自动切换用不了。", offerRestart: true)
                return
            }
            guard regexMatch(#"id\s*=\s*"android""#, in: text) != nil else {
                fail("开机菜单里没有安卓这一项，自动切换用不了。\n" +
                     "可能这份 esp 不是双系统版本。", offerRestart: true)
                return
            }

            let cur = readBootValues(text)
            var newText = text
            if readMarker(text) == nil {
                let prevDef = cur.def ?? "xnu"
                let prevTimeout = cur.timeout ?? 8
                newText = markerPrefix +
                    "\(prevDef) prev_timeout=\(prevTimeout)\n" + newText
            }
            // 菜单至少停 8 秒：不用按会自动进安卓，想改主意也来得及按键。
            let timeout = max(cur.timeout ?? 8, 8)
            newText = setBootValues(newText, def: "android", timeout: timeout)

            if let err = writeToml(path: esp.toml, newText: newText,
                                   expectDefault: "android") {
                fail(err, offerRestart: true)
                return
            }
            // 尽量卸载 esp，保证文件落盘；失败也不拦重启（已 sync 过）。
            _ = runCmd("/usr/sbin/diskutil", ["unmount", esp.mount])

            DispatchQueue.main.async {
                self?.setStatus("准备好了，正在重启…\n" +
                                "开机菜单出现后不用按，等几秒会自动进安卓。")
                if let err = restartMac() {
                    self?.switchButton.isEnabled = true
                    self?.setStatus(err)
                }
            }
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
