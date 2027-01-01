// SPDX-License-Identifier: BSD-2-Clause-Patent
//
// 控制胶囊 (Control Capsule) — sheng（小米平板 6S Pro）macOS 底部大按钮条
//
// 设计来源与借鉴（见 README.md 的来源声明）：
//   GuangYiDing/OPPO-Pad-Mini-macOS-Release（BSD-2-Clause-Patent）
//   OPDTouchControl 的“底部悬浮胶囊大按钮条”交互思路：常用动作做成
//   一排大按钮贴在屏幕底部，手指点得到、不用找菜单。OPPO 的键盘/旋屏/
//   锁屏实现与 SM8845P 驱动强耦合，不能移植；本文件只借鉴交互形态
//   重新实现，动作全部走 sheng 已有工具和 macOS 公开命令
//   （pmset / CGSession / 系统设置），不依赖任何私有驱动接口。
//
// 防御性设计（与 tools/virtual-keyboard 同一套路子）：
//   1. 非激活 NSPanel（canBecomeKey=false）：永不抢焦点，点按钮不会把
//      你正在打字的窗口挤掉；不装任何事件拦截，崩了不影响系统输入。
//   2. 每个按钮只做一件事；找不到对应工具时在胶囊上方用大字体说明
//      “没找到什么、该放到哪里”，绝不静默失败、绝不乱执行别的程序。
//   3. 锁屏要点两次确认（第一次只提示），防误触；切安卓只打开
//      「切到安卓」工具，由它自己的二次确认决定是否重启，本程序
//      永远不直接重启/关机。
//   4. 收起后屏幕左下角有大按钮、菜单栏有「胶囊」入口，随时能找回
//      （虚拟键盘的小按钮在右下角，两者永不重叠）。
//   5. 单实例；窗口位置每次显示都夹回屏幕内。
//   6. 与虚拟键盘互通显隐（DistributedNotificationCenter，通知名见下
//      常量）：键盘显示时胶囊自动收起为左下角小按钮，键盘收起后
//      恢复展开（若是被自动收起的；手动收起的不自作主张展开）。
//      「⌨ 键盘开关」只发 toggle 通知切换键盘显隐，不再杀键盘进程；
//      键盘没在跑时才启动它，且不抢前台（activates=false）。
//
// 工具查找顺序：~/sheng-tools/ → ~/Applications/ → /Applications/ →
// 本程序所在文件夹（工具并排放在一起时也能找到）。

import AppKit
import Foundation

private let kBundleID = "local.sheng.control-capsule"
private let kVirtualKeyboardBundleID = "org.unixnu.sheng-virtual-keyboard"

// 与虚拟键盘互通的分布式通知（与 tools/virtual-keyboard 同一套名字）：
// keyboard.shown/hidden=键盘状态（本程序监听），keyboard.toggle/show/
// hide/query=给键盘的命令（本程序发出）；capsule.* 同理反向。
// 双方都是 accessory 程序、几乎从不成为 active，NSApplication 会自动
// 挂起分布式通知投递，所以监听用 .deliverImmediately、发送也带
// deliverImmediately: true，否则通知会被攒着不送。
private let kKeyboardShownNotification =
    Notification.Name("org.unixnu.sheng.keyboard.shown")
private let kKeyboardHiddenNotification =
    Notification.Name("org.unixnu.sheng.keyboard.hidden")
private let kKeyboardToggleNotification =
    Notification.Name("org.unixnu.sheng.keyboard.toggle")
private let kKeyboardQueryNotification =
    Notification.Name("org.unixnu.sheng.keyboard.query")
private let kCapsuleShownNotification =
    Notification.Name("org.unixnu.sheng.capsule.shown")
private let kCapsuleHiddenNotification =
    Notification.Name("org.unixnu.sheng.capsule.hidden")
private let kCapsuleShowNotification =
    Notification.Name("org.unixnu.sheng.capsule.show")
private let kCapsuleQueryNotification =
    Notification.Name("org.unixnu.sheng.capsule.query")

private func postDistributed(_ name: Notification.Name) {
    DistributedNotificationCenter.default().postNotificationName(
        name, object: kBundleID, userInfo: nil, deliverImmediately: true)
}

// MARK: - 永不抢焦点的悬浮面板（借鉴 OPPO OPDNonActivatingPanel 的思路重写）

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

func makePanel(size: NSSize) -> NonActivatingPanel {
    let panel = NonActivatingPanel(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.isFloatingPanel = true
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    return panel
}

// MARK: - 大按钮（按下立刻触发，触控跟手）

final class CapsuleButton: NSButton {
    var onPress: (() -> Void)?

    func style(background: NSColor, foreground: NSColor, fontSize: CGFloat) {
        isBordered = false
        wantsLayer = true
        layer?.backgroundColor = background.cgColor
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 0, alpha: 0.25).cgColor
        let buttonFont = NSFont.boldSystemFont(ofSize: fontSize)
        font = buttonFont
        contentTintColor = foreground
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: buttonFont,
            .foregroundColor: foreground,
            .paragraphStyle: paragraph,
        ])
        setButtonType(.momentaryPushIn)
    }

    override func mouseDown(with event: NSEvent) {
        isHighlighted = true
        onPress?()
        let deadline = Date(timeIntervalSinceNow: 3)
        while Date() < deadline, NSEvent.pressedMouseButtons != 0,
              let next = window?.nextEvent(matching: [.leftMouseUp, .leftMouseDragged],
                                           until: deadline, inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp { break }
        }
        isHighlighted = false
    }
}

// MARK: - 可拖拽底板（拖空白处移动胶囊，按钮不会被拖动误触）

final class DragView: NSView {
    private var dragOffset: NSPoint = .zero

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        dragOffset = NSPoint(x: mouse.x - window.frame.origin.x,
                             y: mouse.y - window.frame.origin.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        window.setFrameOrigin(NSPoint(x: mouse.x - dragOffset.x,
                                      y: mouse.y - dragOffset.y))
    }
}

// MARK: - 主控制器

final class CapsuleController: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ n: Notification) { pollTimer?.invalidate() } // 退出停定时器降耗电
    private var panel: NonActivatingPanel!
    private var orbPanel: NonActivatingPanel!
    private var statusItem: NSStatusItem!
    private var messageLabel: NSTextField!
    private var shouldShowCapsule = true
    private var pollTimer: Timer?
    /// 两次确认状态（锁屏/亮度设置）：动作名 + 过期时间。
    private var pendingConfirm: (action: String, expiry: Date)?
    private var doctorRunning = false
    /// 胶囊是被键盘显示自动收起的（键盘收起后要恢复展开）。
    /// 手动收起/手动展开都会清掉它，不自作主张。
    private var autoCollapsedByKeyboard = false
    /// 上次启动键盘的时间：启动后 2 秒内再点开关不发 toggle，
    /// 免得键盘还没开始监听、通知丢了还误以为已切换。
    private var lastKeyboardLaunch: Date?
    /// 胶囊大小倍率（大/小两档，默认小档已按物理尺寸等比缩小），记住选择。
    private var capsuleScale: CGFloat {
        get { let v = UserDefaults.standard.double(forKey: "capsuleScale"); return v > 0 ? min(max(CGFloat(v), 1.0), 1.08) : 1.0 }
        set { UserDefaults.standard.set(Double(newValue), forKey: "capsuleScale") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildStatusItem()
        buildOrb()
        buildCapsule()
        registerDistributedObservers() // 先监听再显示/询问，回复不漏接
        showCapsule()
        // 键盘若已在显示，问一声，它回 shown 后胶囊自动收起。
        postDistributed(kKeyboardQueryNotification)
        // 健康检查（2 秒一次）：想显示却被系统收走就放回来，不抢焦点。
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) {
            [weak self] _ in
            guard let self else { return }
            if self.shouldShowCapsule && !self.panel.isVisible {
                self.panel.orderFrontRegardless()
            }
        }
        pollTimer?.tolerance = 2 // 降待机唤醒
        NotificationCenter.default.addObserver(
            self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screenChanged() {
        clampToScreen(panel)
        positionOrb() // 旋转/改分辨率后小按钮回到左下角，不与键盘（右下）重叠
    }

    // MARK: 菜单栏入口（收起后永远能从这里找回）

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // 固定 autosaveName：菜单栏位置被系统记住，重复启动不堆重复图标。
        statusItem.autosaveName = "local.sheng.control-capsule.statusItem"
        statusItem.button?.title = "胶囊"
        statusItem.button?.font = NSFont.boldSystemFont(ofSize: 14)
        let menu = NSMenu()
        menu.addItem(withTitle: "显示控制胶囊", action: #selector(menuShow), keyEquivalent: "")
        menu.addItem(withTitle: "收起控制胶囊", action: #selector(menuHide), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出控制胶囊", action: #selector(menuQuit), keyEquivalent: "")
        for item in menu.items { item.target = self }
        statusItem.menu = menu
    }

    @objc private func menuShow() { showCapsule() }
    @objc private func menuHide() { minimizeCapsule() }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    // MARK: 收起后的小按钮

    private func buildOrb() {
        // 物理等比缩小：OPPO 344ppi -> 小米 294ppi，系数 294/344≈0.855。
        orbPanel = makePanel(size: NSSize(width: 113, height: 55))
        let button = CapsuleButton(frame: NSRect(x: 0, y: 0, width: 113, height: 55))
        button.title = "胶囊"
        button.setAccessibilityLabel("打开控制胶囊")
        button.style(background: NSColor.systemIndigo, foreground: .white, fontSize: 21)
        button.onPress = { [weak self] in self?.showCapsule() }
        orbPanel.contentView = button
        positionOrb()
    }

    /// 收起小按钮的固定位置：可见区左下角（113x55，左边距/下边距 16）。
    /// 虚拟键盘的小按钮固定在右下角（x = v.maxX - 129），永不重叠。
    /// 小按钮不可拖动，每次收起/屏幕变化都回到这里，保证错开不漂移。
    private func positionOrb() {
        guard let orbPanel, let screen = NSScreen.main else { return }
        let v = screen.visibleFrame
        orbPanel.setFrameOrigin(NSPoint(x: v.minX + 16, y: v.minY + 16))
    }

    // MARK: 胶囊本体（上方大字体提示 + 下方一排大按钮）

    private func buildCapsule() {
        let screenWidth = NSScreen.main?.visibleFrame.width ?? 1200
        let cs = capsuleScale
        let width = min(769 * cs, screenWidth - 16)
        let messageHeight: CGFloat = 79 * cs
        let buttonHeight: CGFloat = 72 * cs
        let gap: CGFloat = 9
        let height = messageHeight + buttonHeight + gap * 3

        let oldOrigin = panel?.frame.origin
        let oldMessage = messageLabel?.stringValue
        panel?.orderOut(nil)
        panel = makePanel(size: NSSize(width: width, height: height))
        let root = DragView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let backdrop = NSVisualEffectView(frame: root.bounds)
        backdrop.material = .hudWindow
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 21
        backdrop.layer?.masksToBounds = true
        root.addSubview(backdrop)

        // 大字体提示区：结果/错误都写在这里，字够大、不用凑近看。
        messageLabel = NSTextField(wrappingLabelWithString: "点下面的大按钮就行。")
        messageLabel.frame = NSRect(x: 15, y: height - messageHeight - gap,
                                    width: width - 160 * cs, height: messageHeight)
        messageLabel.font = NSFont.boldSystemFont(ofSize: 22 * cs)
        messageLabel.textColor = .labelColor
        messageLabel.maximumNumberOfLines = 3
        messageLabel.setAccessibilityLabel("控制胶囊提示")
        messageLabel.lineBreakMode = .byWordWrapping
        root.addSubview(messageLabel)

        let minBtn = CapsuleButton(frame: NSRect(x: width - 70 * cs, y: height - 55 * cs,
                                                 width: 58 * cs, height: 44 * cs)) // 高44好点防误触
        minBtn.title = "收起"
        minBtn.setAccessibilityLabel("收起控制胶囊")
        minBtn.style(background: NSColor(white: 0.85, alpha: 1),
                     foreground: .black, fontSize: 16 * cs)
        minBtn.onPress = { [weak self] in self?.minimizeCapsule() }
        root.addSubview(minBtn)
        let sizeBtn = CapsuleButton(frame: NSRect(x: width - 136 * cs, y: height - 55 * cs,
                                                  width: 58 * cs, height: 44 * cs)) // 高44好点防误触
        sizeBtn.title = cs > 1.04 ? "变小" : "变大"
        sizeBtn.style(background: NSColor(white: 0.85, alpha: 1),
                      foreground: .black, fontSize: 16 * cs)
        sizeBtn.onPress = { [weak self] in
            guard let self else { return }
            self.capsuleScale = self.capsuleScale > 1.04 ? 1.0 : 1.08
            self.buildCapsule()
            if self.shouldShowCapsule { self.showCapsule() }
        }
        root.addSubview(sizeBtn)

        if let oldOrigin { panel.setFrameOrigin(oldOrigin) }
        if let oldMessage { messageLabel.stringValue = oldMessage }
        // (标题, 底色, 字色, 动作)；黄色按钮配黑字，其余白字，保证看得清。
        let defs: [(String, NSColor, NSColor, () -> Void)] = [
            ("⌨ 键盘开关", .systemBlue, .white,
             { [weak self] in self?.toggleVirtualKeyboard() }),
            ("切安卓", .systemGreen, .white,
             { [weak self] in self?.openSwitchToAndroid() }),
            ("🩺 诊断", .systemTeal, .white,
             { [weak self] in self?.runDoctor() }),
            ("状态", .systemPurple, .white,
             { [weak self] in self?.openStatusMonitor() }),
            ("🔒 锁屏", .systemOrange, .white,
             { [weak self] in self?.lockScreen() }),
            ("☀ 亮度", .systemYellow, .black,
             { [weak self] in self?.brightnessHint() }),
        ]
        let cell = (width - gap * CGFloat(defs.count + 1)) / CGFloat(defs.count)
        for (index, def) in defs.enumerated() {
            let x = gap + CGFloat(index) * (cell + gap)
            let btn = CapsuleButton(frame: NSRect(x: x, y: gap, width: cell,
                                                  height: buttonHeight))
            btn.title = def.0
            // VoiceOver 朗读去掉 emoji 的纯中文名，不念表情符号名
            btn.setAccessibilityLabel(def.0.filter { $0.isLetter || $0.isNumber })
            btn.style(background: def.1, foreground: def.2, fontSize: 19 * cs)
            let action = def.3
            btn.onPress = { action() }
            root.addSubview(btn)
        }

        panel.contentView = root
        if let screen = NSScreen.main {
            let v = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: v.midX - width / 2, y: v.minY + 16))
        }
        clampToScreen(panel)
    }

    /// 展开胶囊。autoRestore=true 是键盘收起后的自动恢复；
    /// 手动展开（点小按钮/菜单）清掉自动收起标记，之后键盘
    /// 显隐不再替用户做主（除非键盘再次显示时胶囊正展开着）。
    private func showCapsule(autoRestore: Bool = false) {
        if !autoRestore { autoCollapsedByKeyboard = false }
        shouldShowCapsule = true
        orbPanel.orderOut(nil)
        clampToScreen(panel)
        panel.orderFrontRegardless() // 只放到前面，不激活、不抢焦点
        postDistributed(kCapsuleShownNotification)
    }

    /// 收起为左下角小按钮。autoByKeyboard=true 是键盘显示时的
    /// 自动收起（键盘收起后恢复）；手动收起清掉标记，不自动恢复。
    private func minimizeCapsule(autoByKeyboard: Bool = false) {
        autoCollapsedByKeyboard = autoByKeyboard
        shouldShowCapsule = false
        pendingConfirm = nil
        panel.orderOut(nil)
        positionOrb() // 回到左下角，与键盘小按钮（右下）错开
        orbPanel.orderFrontRegardless()
        postDistributed(kCapsuleHiddenNotification)
    }

    // MARK: 分布式通知（与虚拟键盘显隐互通）

    private var lastNotificationAt: [String: Date] = [:]
    /// 校验通知来源 object 是对方/自己 bundle ID 且限频（防伪造刷屏；
    /// object 可伪造，只能挡误触与刷屏，显隐本身无害）。
    private func accept(_ note: Notification, expected: String) -> Bool {
        guard (note.object as? String) == expected else { return false }
        let now = Date()
        if let last = lastNotificationAt[note.name.rawValue],
           now.timeIntervalSince(last) < 0.25 {
            return false
        }
        lastNotificationAt[note.name.rawValue] = now
        return true
    }

    private func registerDistributedObservers() {
        let center = DistributedNotificationCenter.default()
        let pairs: [(Notification.Name, Selector)] = [
            (kKeyboardShownNotification, #selector(keyboardShown(_:))),
            (kKeyboardHiddenNotification, #selector(keyboardHidden(_:))),
            (kCapsuleShowNotification, #selector(capsuleShowRequested(_:))),
            (kCapsuleQueryNotification, #selector(capsuleQueryRequested(_:))),
        ]
        for (name, selector) in pairs {
            center.addObserver(self, selector: selector, name: name,
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    /// 键盘显示了：胶囊正展开就自动收起为左下角小按钮，
    /// 不和键盘抢底部空间；本来就是小按钮（手动收起）则不动，
    /// 键盘收起后也不会自作主张展开。
    @objc private func keyboardShown(_ note: Notification) {
        guard accept(note, expected: kVirtualKeyboardBundleID) else { return }
        if shouldShowCapsule && panel.isVisible {
            minimizeCapsule(autoByKeyboard: true)
        }
    }

    /// 键盘收起了：只有被键盘自动收起的胶囊才恢复展开。
    @objc private func keyboardHidden(_ note: Notification) {
        guard accept(note, expected: kVirtualKeyboardBundleID) else { return }
        if autoCollapsedByKeyboard {
            autoCollapsedByKeyboard = false
            showCapsule(autoRestore: true)
        }
    }

    /// 重复打开胶囊 app 时新实例发来的：把胶囊展开找回。
    @objc private func capsuleShowRequested(_ note: Notification) {
        guard accept(note, expected: kBundleID) else { return }
        showCapsule()
    }

    /// 键盘启动时问胶囊在不在显示：如实回 shown/hidden。
    @objc private func capsuleQueryRequested(_ note: Notification) {
        guard accept(note, expected: kVirtualKeyboardBundleID) else { return }
        postDistributed(shouldShowCapsule && panel.isVisible
            ? kCapsuleShownNotification : kCapsuleHiddenNotification)
    }

    private func clampToScreen(_ window: NSWindow?) {
        guard let window, let screen = NSScreen.main else { return }
        let v = screen.visibleFrame
        var origin = window.frame.origin
        origin.x = min(max(origin.x, v.minX), max(v.minX, v.maxX - window.frame.width))
        origin.y = min(max(origin.y, v.minY), max(v.minY, v.maxY - window.frame.height))
        window.setFrameOrigin(origin)
    }

    private func say(_ text: String) {
        messageLabel?.stringValue = text
    }

    /// 两次确认：第一次点只提示并记下，5 秒内再点同一个按钮才真正执行。
    private func confirmOrArm(_ action: String, hint: String) -> Bool {
        if let pending = pendingConfirm, pending.action == action,
           pending.expiry > Date() {
            pendingConfirm = nil
            return true
        }
        pendingConfirm = (action: action, expiry: Date(timeIntervalSinceNow: 5))
        say(hint)
        return false
    }

    // MARK: 工具查找（~/sheng-tools 优先，找不到大字体说明）

    private func searchRoots() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        var roots = [
            home.appendingPathComponent("sheng-tools"),
            home.appendingPathComponent("Applications"),
            URL(fileURLWithPath: "/Applications"),
        ]
        // 和本程序并排放在同一文件夹的工具也能找到。
        roots.append(Bundle.main.bundleURL.deletingLastPathComponent())
        return roots
    }

    private func findTool(_ relativeNames: [String]) -> URL? {
        for root in searchRoots() {
            for name in relativeNames {
                let url = root.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) {
                    return url
                }
            }
        }
        return nil
    }

    private func notFound(_ displayName: String) {
        say("没找到「\(displayName)」。请把工具放到 ~/sheng-tools 文件夹里，再点一次。")
    }

    /// 打开一个 .app（或裸可执行文件）；失败时大字体说明，不静默。
    /// activates=false 给虚拟键盘用：启动它不抢前台、不打断打字
    /// （它自己是非激活面板，显示靠它启动后发 shown 通知）。
    private func launch(_ url: URL, displayName: String, doneMessage: String,
                        activates: Bool = true) {
        if url.pathExtension == "app" {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = activates
            NSWorkspace.shared.openApplication(at: url, configuration: config) {
                [weak self] _, error in
                DispatchQueue.main.async {
                    if error != nil {
                        self?.say("「\(displayName)」打开失败。请到访达里双击它试试，"
                                  + "或重新构建一次这个工具。")
                    } else {
                        self?.say(doneMessage)
                    }
                }
            }
        } else {
            let process = Process()
            process.executableURL = url
            do {
                try process.run()
                say(doneMessage)
            } catch {
                say("「\(displayName)」启动失败。请确认它在 ~/sheng-tools 里且能双击打开。")
            }
        }
    }

    /// 跑一个系统命令并拿回输出（后台跑，不卡界面）。
    private func runCommand(_ executable: String, _ arguments: [String],
                            completion: @escaping (String, Int32) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                DispatchQueue.main.async { completion("", -1) }
                return
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(data: data, encoding: .utf8) ?? ""
            DispatchQueue.main.async { completion(text, process.terminationStatus) }
        }
    }

    // MARK: 六个按钮的动作

    /// 虚拟键盘开关：只切换显隐，绝不杀键盘进程。
    /// 键盘在跑就发 toggle 通知（显示中→收起为右下角小按钮，
    /// 收起/关闭中→显示；显示后胶囊会自动收起为左下角小按钮）。
    /// 键盘没在跑才启动它，且 activates=false 不抢前台。
    private func toggleVirtualKeyboard() {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: kVirtualKeyboardBundleID)
        if !running.isEmpty {
            if let launched = lastKeyboardLaunch,
               Date().timeIntervalSince(launched) < 2 {
                say("虚拟键盘正在打开，请等一下再点。")
                return
            }
            postDistributed(kKeyboardToggleNotification)
            say("已切换虚拟键盘的显示/隐藏。键盘显示时胶囊会收起为左下角小按钮，点它能回来。")
            return
        }
        guard let url = findTool(["ShengVirtualKeyboard.app", "虚拟键盘.app",
                                  "virtual-keyboard/build/ShengVirtualKeyboard.app",
                                  "ShengVirtualKeyboard"]) else {
            notFound("虚拟键盘")
            return
        }
        lastKeyboardLaunch = Date()
        launch(url, displayName: "虚拟键盘",
               doneMessage: "虚拟键盘已打开。如果打不了字，检查它的辅助功能授权。",
               activates: false)
    }

    /// 切安卓：只打开已有工具，由它自己的二次确认决定是否重启。
    private func openSwitchToAndroid() {
        guard let url = findTool(["切到安卓.app", "SwitchToAndroid.app",
                                  "switch-to-android/切到安卓.app"]) else {
            notFound("切到安卓")
            return
        }
        launch(url, displayName: "切到安卓",
               doneMessage: "已打开「切到安卓」。看它的提示确认，取消也不会重启。")
    }

    /// 诊断：后台跑 sheng-doctor.sh，结论用大字体显示，完整报告在桌面。
    private func runDoctor() {
        if doctorRunning {
            say("正在诊断，请等几秒，不要重复点。")
            return
        }
        guard let url = findTool(["sheng-doctor.sh", "scripts/sheng-doctor.sh"]) else {
            notFound("诊断脚本 sheng-doctor.sh")
            return
        }
        doctorRunning = true
        say("正在诊断，请等几秒……")
        runCommand("/bin/sh", [url.path]) { [weak self] output, status in
            guard let self else { return }
            self.doctorRunning = false
            if status != 0 && output.isEmpty {
                self.say("诊断没跑起来。请确认 ~/sheng-tools 里的 sheng-doctor.sh 完整。")
                return
            }
            self.say(Self.doctorSummary(from: output))
        }
    }

    /// 从诊断输出里摘出结论段（大字体只放得下几行，完整版看桌面报告）。
    private static func doctorSummary(from output: String) -> String {
        var lines: [String] = []
        var inConclusion = false
        for line in output.components(separatedBy: "\n") {
            if line.contains("诊断结论") { inConclusion = true; continue }
            if line.contains("报告已保存") { break }
            if inConclusion && !line.isEmpty { lines.append(line) }
        }
        if lines.isEmpty {
            return "诊断完成，报告在桌面：sheng-诊断报告.txt"
        }
        return lines.prefix(3).joined(separator: "\n")
            + "\n（完整报告在桌面）"
    }

    /// 状态：优先打开状态小助手；没装就先用大字体报电量。
    private func openStatusMonitor() {
        if let url = findTool(["状态小助手.app", "StatusMonitor.app",
                               "status-monitor/状态小助手.app"]) {
            launch(url, displayName: "状态小助手",
                   doneMessage: "状态小助手在菜单栏右上角，点它看电量和温度。")
            return
        }
        runCommand("/usr/bin/pmset", ["-g", "batt"]) { [weak self] output, _ in
            let percent = Self.firstPercent(in: output)
            if let percent {
                self?.say("电量 \(percent)%。（没找到状态小助手，"
                          + "把它放到 ~/sheng-tools 后这里能打开它）")
            } else {
                self?.say("没找到状态小助手，电量也读不到。"
                          + "请把状态小助手放到 ~/sheng-tools 文件夹里。")
            }
        }
    }

    private static func firstPercent(in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "([0-9]+)%"),
              let match = regex.firstMatch(in: text,
                                           range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }

    /// 锁屏：点两次确认。优先 CGSession 真正锁到登录界面；
    /// 它不存在或退出码非 0（没锁成）就退回 pmset displaysleepnow
    /// 熄屏。结果按退出码如实报告：没锁成绝不说「已锁屏」，
    /// 熄屏也明说只是熄屏、是否要输密码看系统设置。
    private func lockScreen() {
        guard confirmOrArm("lock", hint: "再点一次「🔒 锁屏」确认锁屏（5 秒内）。") else {
            return
        }
        say("正在锁屏…")
        let cgSession = "/System/Library/CoreServices/Menu Extras/User.menu"
            + "/Contents/Resources/CGSession"
        let fallbackToSleep: () -> Void = { [weak self] in
            guard let self else { return }
            self.runCommand("/usr/bin/pmset", ["displaysleepnow"]) { _, status in
                if status == 0 {
                    self.say("已熄屏（这不一定是锁屏：唤醒后要不要输密码，"
                             + "看系统设置里「需要密码」的设置）。")
                } else {
                    self.say("锁屏失败，屏幕也没熄。请用苹果菜单 →「锁定屏幕」。")
                }
            }
        }
        if FileManager.default.isExecutableFile(atPath: cgSession) {
            runCommand(cgSession, ["-suspend"]) { [weak self] _, status in
                guard let self else { return }
                if status == 0 {
                    self.say("已锁屏。")
                } else {
                    fallbackToSleep()
                }
            }
        } else {
            fallbackToSleep()
        }
    }

    /// 亮度：macOS 没有公开的调亮度接口给普通程序（OPPO 的做法依赖其
    /// 驱动，不能移植），所以先大字体提示，再点一次打开显示设置去拖滑杆。
    private func brightnessHint() {
        guard confirmOrArm("brightness",
                           hint: "调亮度：再点一次「☀ 亮度」打开显示设置，拖「亮度」滑杆。") else {
            return
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.displays") {
            NSWorkspace.shared.open(url)
            say("已打开显示设置，拖「亮度」滑杆调亮度。")
        } else {
            say("请打开系统设置 → 显示器，拖「亮度」滑杆调亮度。")
        }
    }
}

// MARK: - 入口

// 单实例：已经有一个在跑就退出，避免两个胶囊叠在一起。
// 竞态处理：两个实例几乎同时启动时都会看到对方，旧写法 count>1
// 会双双退出。这里以 pid 最小者为准：有比自己 pid 更小的实例就
// 退出（它留下），自己最小就留下（对方会退出），不会双双退出。
// 退出前若已有实例不是刚启动的竞态双胞胎（启动超过 2 秒），
// 发 show 通知让它把胶囊展开——重复双击打开 = 找回胶囊。
// 不激活已有实例：accessory 胶囊抢前台会打断正在打字的窗口。
let myPID = ProcessInfo.processInfo.processIdentifier
let others = NSRunningApplication.runningApplications(withBundleIdentifier: kBundleID)
    .filter { $0.processIdentifier != myPID }
if let existing = others.min(by: { $0.processIdentifier < $1.processIdentifier }),
   existing.processIdentifier < myPID {
    if let launched = existing.launchDate, Date().timeIntervalSince(launched) > 2 {
        postDistributed(kCapsuleShowNotification)
    }
    exit(0)
}

NSSetUncaughtExceptionHandler { exception in
    NSLog("ControlCapsule uncaught exception: \(exception)")
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // 不占 Dock、不抢前台
let controller = CapsuleController()
app.delegate = controller
app.run()
