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
// 重复打开走 applicationShouldHandleReopen（系统投递），不再用
// DistributedNotification：任意本地 app 都能伪造分布式通知触发
// 截图+覆盖剪贴板，reopen 只有用户真打开本 app 时系统才发。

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

        // 双击打开 = 立刻框选一次（稍等菜单栏就绪）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.startCapture()
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    /// 已在运行时用户再次打开本 app：系统发 reopen，再框选一次。
    func applicationShouldHandleReopen(_ sender: NSApplication,
                                       hasVisibleWindows flag: Bool) -> Bool {
        startCapture()
        return true
    }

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
        // busy 超时：screencapture 挂住（权限弹窗没处理等）不能让
        // 菜单永远「取字中…」。120 秒没结束就杀掉子进程报错。
        let deadline = Date(timeIntervalSinceNow: 120)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        if proc.isRunning {
            proc.terminate()
            proc.waitUntilExit()
            return .failed("截图等太久没完成，已取消。如果弹了屏幕录制权限框，请先允许再重试。")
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

// 单实例：已有实例在跑就退出（用户再次打开走系统 reopen 触发框选，
// 不发可伪造的分布式通知）。pid 最小者留下，防双双退出。
let myPID = ProcessInfo.processInfo.processIdentifier
let others = NSRunningApplication.runningApplications(withBundleIdentifier: kBundleID)
    .filter { $0.processIdentifier != myPID }
if let existing = others.min(by: { $0.processIdentifier < $1.processIdentifier }),
   existing.processIdentifier < myPID {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // 只在菜单栏，不占 Dock
app.run()
