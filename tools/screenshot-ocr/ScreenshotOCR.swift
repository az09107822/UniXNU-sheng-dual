// SPDX-License-Identifier: BSD-2-Clause-Patent
//
// 截图取字 (Screenshot OCR) — 小米平板 6S Pro (sheng) macOS 菜单栏工具
//
// 灵感来源：Puar (https://github.com/ctop007/Puar, MIT 许可证) 的
// 「截图 OCR」功能思路。本文件未复制 Puar 的任何代码，是用系统
// screencapture + Vision 框架从零重写的单文件轻量版本，
// swiftc 直接编译，不需要 Xcode 工程。不含任何代理功能。
//
// 怎么用：双击打开会立刻进入框选（拖动鼠标/触控板框住有字的区域，
// 松手完成；按 Esc 取消）。识别出的中文/英文自动复制到剪贴板，
// 并弹窗大字体显示，可选中修改、再复制。之后它留在菜单栏
// 「截图取字」，点它随时再截一张。不要把它加进登录项，
// 否则每次开机都会先让你框选一次。
//
// 权限：第一次用，macOS 可能要求给它「屏幕录制」权限
// （系统设置 → 隐私与安全性 → 屏幕录制），允许后重新打开。
// 识别全程在本机 Vision 框架完成，不联网、不上传截图；
// 临时截图文件识别完立即删除。

import AppKit
import Foundation
import Vision

/// 与 build.sh 里 CFBundleIdentifier 一致，单实例检查用。
private let kBundleID = "local.sheng.screenshot-ocr"
/// 重复打开时新实例发给已有实例的通知：再框选截图一次
/// （保持「双击打开 = 立刻框选」的老习惯，而不是毫无反应）。
private let kCaptureNotification =
    Notification.Name("org.unixnu.sheng.screenshot-ocr.capture")

private func postDistributed(_ name: Notification.Name) {
    DistributedNotificationCenter.default().postNotificationName(
        name, object: kBundleID, userInfo: nil, deliverImmediately: true)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var busy = false

    // 结果窗口（复用一个，避免越开越多）
    private var resultWindow: NSWindow?
    private var resultTextView: NSTextView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength)
        // 固定 autosaveName：菜单栏位置被系统记住，重复启动不堆重复图标。
        statusItem.autosaveName = "local.sheng.screenshot-ocr.statusItem"
        statusItem.button?.title = "截图取字"
        statusItem.button?.font = NSFont.systemFont(ofSize: 15)

        let menu = NSMenu()
        let capture = NSMenuItem(title: "框选截图取字",
                                 action: #selector(startCapture),
                                 keyEquivalent: "")
        capture.target = self
        capture.attributedTitle = NSAttributedString(
            string: "框选截图取字",
            attributes: [.font: NSFont.systemFont(ofSize: 17)])
        menu.addItem(capture)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出截图取字",
                              action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        quit.attributedTitle = NSAttributedString(
            string: "退出截图取字",
            attributes: [.font: NSFont.systemFont(ofSize: 17)])
        menu.addItem(quit)
        statusItem.menu = menu

        // 重复打开时新实例发 capture 通知过来（见文件末尾单实例检查）。
        // accessory 程序几乎从不 active，监听要用 .deliverImmediately，
        // 否则 NSApplication 挂起投递、通知会被攒着不送。
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(startCapture),
            name: kCaptureNotification, object: nil,
            suspensionBehavior: .deliverImmediately)

        // 双击打开 = 立刻框选一次（稍等菜单栏就绪）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.startCapture()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - 截图 + 识别（后台线程跑，不卡界面）

    @objc func startCapture() {
        guard !busy else { return }
        busy = true
        statusItem.button?.title = "取字中…"

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Self.captureAndRecognize()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                self.statusItem.button?.title = "截图取字"
                switch outcome {
                case .cancelled:
                    break   // 用户按 Esc 取消，什么都不弹
                case .text(let text):
                    self.copyToClipboard(text)
                    self.showResult(
                        title: "识别好了，已复制到剪贴板",
                        body: text)
                case .empty:
                    self.showResult(
                        title: "没识别到文字",
                        body: "框选的区域里没找到字。再试一次，"
                            + "框大一点、框住整行字会更准。")
                case .failed(let message):
                    self.showResult(title: "取字失败", body: message)
                }
            }
        }
    }

    private enum Outcome {
        case cancelled
        case text(String)
        case empty
        case failed(String)
    }

    /// 调系统 screencapture 交互框选，再用 Vision 识别。同步执行，
    /// 只在后台队列调用。
    private static func captureAndRecognize() -> Outcome {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "screenshot-ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }

        // -i 交互框选；用户按 Esc 时 screencapture 不生成文件
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-i", "-x", tmp.path]   // -x 不播放快门声
        do {
            try proc.run()
        } catch {
            return .failed("打不开系统截图工具 screencapture："
                           + error.localizedDescription)
        }
        proc.waitUntilExit()

        guard FileManager.default.fileExists(atPath: tmp.path) else {
            // 没文件 = 用户取消，或没给屏幕录制权限。
            // 区分不了时把两种可能都说清楚。
            return proc.terminationStatus == 0
                ? .cancelled
                : .failed("截图没成功。如果不是你按 Esc 取消的，"
                          + "多半是没给屏幕录制权限：系统设置 → "
                          + "隐私与安全性 → 屏幕录制，允许「截图取字」"
                          + "后重新打开它。")
        }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(url: tmp, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return .failed("识别出错：" + error.localizedDescription)
        }

        let lines = (request.results ?? []).compactMap {
            $0.topCandidates(1).first?.string
        }
        let text = lines.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? .empty : .text(text)
    }

    // MARK: - 结果窗口（大字体，可选中、可改）

    private func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        pb.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }

    private func showResult(title: String, body: String) {
        if resultWindow == nil {
            buildResultWindow()
        }
        guard let window = resultWindow, let textView = resultTextView
        else { return }
        window.title = title
        textView.string = body
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.center()
    }

    private func buildResultWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 460),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 300)

        let content = NSView(frame: window.contentRect(
            forFrameRect: window.frame))
        window.contentView = content

        // 文字区（可滚动、可编辑，方便改错字再复制）
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let textView = NSTextView(
            frame: NSRect(x: 0, y: 0, width: 608, height: 380))
        textView.font = NSFont.systemFont(ofSize: 20)
        textView.isEditable = true
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 380)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 608, height: CGFloat.greatestFiniteMagnitude)
        scroll.documentView = textView
        content.addSubview(scroll)
        resultTextView = textView

        // 底部三个大按钮
        func bigButton(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.font = NSFont.systemFont(ofSize: 17)
            b.bezelStyle = .rounded
            b.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(b)
            return b
        }
        let copyBtn = bigButton("复制全部", #selector(copyResult))
        let againBtn = bigButton("再截一张", #selector(startCapture))
        let closeBtn = bigButton("关闭", #selector(closeResult))

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(
                equalTo: content.topAnchor, constant: 16),
            scroll.leadingAnchor.constraint(
                equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(
                equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(
                equalTo: copyBtn.topAnchor, constant: -14),

            copyBtn.leadingAnchor.constraint(
                equalTo: content.leadingAnchor, constant: 16),
            copyBtn.bottomAnchor.constraint(
                equalTo: content.bottomAnchor, constant: -16),
            copyBtn.heightAnchor.constraint(equalToConstant: 44),
            againBtn.leadingAnchor.constraint(
                equalTo: copyBtn.trailingAnchor, constant: 12),
            againBtn.bottomAnchor.constraint(
                equalTo: content.bottomAnchor, constant: -16),
            againBtn.heightAnchor.constraint(equalToConstant: 44),
            closeBtn.trailingAnchor.constraint(
                equalTo: content.trailingAnchor, constant: -16),
            closeBtn.bottomAnchor.constraint(
                equalTo: content.bottomAnchor, constant: -16),
            closeBtn.heightAnchor.constraint(equalToConstant: 44),
        ])

        resultWindow = window
    }

    @objc private func copyResult() {
        guard let text = resultTextView?.string, !text.isEmpty else { return }
        copyToClipboard(text)
        resultWindow?.title = "已复制，去粘贴吧"
    }

    @objc private func closeResult() {
        resultWindow?.orderOut(nil)
    }
}

// 单实例：已有实例在跑就激活它、通知它再框选一次，然后退出，
// 菜单栏不堆两个「截图取字」。竞态处理：两个实例几乎同时启动时
// 都会看到对方，若都退出就一个都不剩；以 pid 最小者为准——
// 有比自己 pid 更小的实例才退出（它留下），自己最小就留下
// （对方会退出），不会双双退出。已有实例是刚启动的竞态双胞胎
// （启动不超过 2 秒）时不发 capture：它自己启动后就会框选一次，
// 再发会连着框选两次。
let myPID = ProcessInfo.processInfo.processIdentifier
let others = NSRunningApplication.runningApplications(withBundleIdentifier: kBundleID)
    .filter { $0.processIdentifier != myPID }
if let existing = others.min(by: { $0.processIdentifier < $1.processIdentifier }),
   existing.processIdentifier < myPID {
    _ = existing.activate(options: [.activateIgnoringOtherApps])
    if let launched = existing.launchDate, Date().timeIntervalSince(launched) > 2 {
        postDistributed(kCaptureNotification)
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // 只在菜单栏，不占 Dock
app.run()
