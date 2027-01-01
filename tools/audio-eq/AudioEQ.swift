// SPDX-License-Identifier: BSD-2-Clause-Patent
// 音效引擎 — 小米平板 6S Pro (6扬声器 4中低+2高音, 6xCS35L43, 48kHz)
// macOS Process Tap (14.2+) + 私有 Aggregate + IOProc biquad EQ + 限幅。
// 不劫持默认输出：默认输出仍是内扬，tap 只截全局混音(排除自身防反馈)，
// mutedWhenTapped 使原声在 tap 活跃时静音、由本引擎处理后回放；
// 引擎崩溃/退出时 tap 销毁，原声自动恢复，不会全系统无声。
// 授权失败/非内扬输出(耳机/蓝牙/USB)：不建 tap，优雅降级原声直通。
// 预设/开关走 defaults 域 org.unixnu.sheng.audio，平板助手/audio.sh 写入，
// 本引擎每 0.5 秒轮询热切换。曲线为保守自研，非杜比/MiSound 原厂参数。
import AppKit
import CoreAudio
import Foundation
import os

let kDomain = "org.unixnu.sheng.audio"
let kBundleID = "local.sheng.audio-eq"

// MARK: - Biquad (RBJ cookbook, Direct Form I)
struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
    mutating func resetState() { x1 = 0; x2 = 0; y1 = 0; y2 = 0 }
    static func highpass(freq: Double, q: Double, sr: Double) -> Biquad {
        let w = 2 * Double.pi * freq / sr, alpha = sin(w) / (2 * q), c = cos(w)
        let a0 = 1 + alpha
        return Biquad(b0: ((1 + c) / 2) / a0, b1: (-(1 + c)) / a0,
                      b2: ((1 + c) / 2) / a0, a1: (-2 * c) / a0, a2: (1 - alpha) / a0)
    }
    static func peaking(freq: Double, q: Double, gainDB: Double, sr: Double) -> Biquad {
        let w = 2 * Double.pi * freq / sr, alpha = sin(w) / (2 * q), c = cos(w)
        let a = pow(10, gainDB / 40)
        let a0 = 1 + alpha / a
        return Biquad(b0: (1 + alpha * a) / a0, b1: (-2 * c) / a0,
                      b2: (1 - alpha * a) / a0, a1: (-2 * c) / a0, a2: (1 - alpha / a) / a0)
    }
    static func lowshelf(freq: Double, gainDB: Double, sr: Double) -> Biquad {
        let w = 2 * Double.pi * freq / sr, c = cos(w), s = sin(w)
        let a = pow(10, gainDB / 40)
        let alpha = s / 2 * sqrt(2)
        let t = 2 * sqrt(a) * alpha
        let a0 = (a + 1) + (a - 1) * c + t
        return Biquad(b0: a * ((a + 1) - (a - 1) * c + t) / a0,
                      b1: 2 * a * ((a - 1) - (a + 1) * c) / a0,
                      b2: a * ((a + 1) - (a - 1) * c - t) / a0,
                      a1: -2 * ((a - 1) + (a + 1) * c) / a0,
                      a2: ((a + 1) + (a - 1) * c - t) / a0)
    }
    static func highshelf(freq: Double, gainDB: Double, sr: Double) -> Biquad {
        let w = 2 * Double.pi * freq / sr, c = cos(w), s = sin(w)
        let a = pow(10, gainDB / 40)
        let alpha = s / 2 * sqrt(2)
        let t = 2 * sqrt(a) * alpha
        let a0 = (a + 1) - (a - 1) * c + t
        return Biquad(b0: a * ((a + 1) + (a - 1) * c + t) / a0,
                      b1: -2 * a * ((a - 1) + (a + 1) * c) / a0,
                      b2: a * ((a + 1) + (a - 1) * c - t) / a0,
                      a1: 2 * ((a - 1) - (a + 1) * c) / a0,
                      a2: ((a + 1) - (a - 1) * c - t) / a0)
    }
}

// MARK: - Presets (保守: 高通保护 + 削浑浊 + preamp 余量, 无扬声器保护不抬增益)
struct Preset {
    let name: String
    let preampDB: Double
    let ceiling: Double          // 限幅天花板 (线性, <1 防破音)
    let compress: Bool           // night 软压缩
    func filters(sr: Double) -> [Biquad] {
        switch name {
        case "music":
            return [.highpass(freq: 90, q: 0.707, sr: sr),
                    .peaking(freq: 250, q: 1.0, gainDB: -1, sr: sr),
                    .highshelf(freq: 8000, gainDB: 1, sr: sr)]
        case "voice":
            return [.highpass(freq: 120, q: 0.707, sr: sr),
                    .peaking(freq: 200, q: 1.0, gainDB: -3, sr: sr),
                    .peaking(freq: 2000, q: 0.9, gainDB: 3, sr: sr)]
        case "night":
            return [.highpass(freq: 100, q: 0.707, sr: sr),
                    .lowshelf(freq: 100, gainDB: -4, sr: sr),
                    .peaking(freq: 2000, q: 0.9, gainDB: 2, sr: sr)]
        case "flat":
            return []   // 原声: 只留 preamp+限幅保护
        default: // movie
            return [.highpass(freq: 100, q: 0.707, sr: sr),
                    .peaking(freq: 250, q: 1.0, gainDB: -2, sr: sr),
                    .peaking(freq: 1000, q: 1.0, gainDB: 1, sr: sr),
                    .peaking(freq: 4000, q: 0.9, gainDB: 2, sr: sr)]
        }
    }
    static func named(_ n: String) -> Preset {
        switch n {
        case "music": return Preset(name: n, preampDB: -3, ceiling: 0.89, compress: false)
        case "voice": return Preset(name: n, preampDB: -3, ceiling: 0.89, compress: false)
        case "night": return Preset(name: n, preampDB: -8, ceiling: 0.71, compress: true)
        case "flat":  return Preset(name: n, preampDB: -3, ceiling: 0.89, compress: false)
        default:      return Preset(name: "movie", preampDB: -4, ceiling: 0.89, compress: false)
        }
    }
}

// 实时处理状态: IOProc 线程独占 filters/state, 主线程换预设时整表替换引用。
// 用 class 盒子 + 原子指针式交换 (引用赋值), IOProc 每块只读一次。
final class DSPState {
    var channels: [[Biquad]] = []   // [channel][filter]
    var preamp = 1.0
    var ceiling = 0.89
    var compress = false
    var env = 0.0                   // 压缩包络 (IOProc 独占)
    init(preset: Preset, sr: Double, maxChannels: Int = 8) {
        let f = preset.filters(sr: sr)
        channels = (0..<maxChannels).map { _ in f }
        preamp = pow(10, preset.preampDB / 20)
        ceiling = preset.ceiling
        compress = preset.compress
    }
    @inline(__always) func processSample(_ x: Float, channel: Int) -> Float {
        // NaN/Inf 输入绝不能进滤波器状态: 一旦 x1/y1 变 NaN, 之后永远静音。
        var v = x.isFinite ? Double(x) * preamp : 0.0
        guard channel >= 0, channel < channels.count else {
            // 超出预分配通道: 只做限幅直通, 不污染压缩包络/滤波状态。
            return Float(min(max(v, -ceiling), ceiling))
        }
        for i in channels[channel].indices {
            v = channels[channel][i].process(v)
            if !v.isFinite { channels[channel][i].resetState(); v = 0; break }
            if abs(v) < 1e-15 { v = 0 }  // flush denormals
        }
        if compress {
            // 软压缩: 包络跟随 + tanh 软膝, 夜间防突发大声
            env = max(abs(v), env * 0.9995)
            if env > 0.25 { v *= 0.25 / env * 0.5 + 0.5 }
            v = tanh(v * 1.2) / 1.2
        }
        // 硬限幅天花板 (最后防线, 防破音伤单元)
        if v > ceiling { v = ceiling } else if v < -ceiling { v = -ceiling }
        if !v.isFinite { v = 0 }
        return Float(v)
    }
}

// MARK: - CoreAudio helpers
func getProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                    _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                    defaultValue: T) -> T {
    var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    var value = defaultValue
    var size = UInt32(MemoryLayout<T>.size)
    let st = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &addr, 0, nil, &size, $0)
    }
    return st == noErr ? value : defaultValue
}
func deviceUID(_ device: AudioObjectID) -> String? {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var uid: CFString? = nil
    var size = UInt32(MemoryLayout<CFString?>.size)
    let st = withUnsafeMutablePointer(to: &uid) {
        AudioObjectGetPropertyData(device, &addr, 0, nil, &size, $0)
    }
    guard st == noErr, let uid else { return nil }
    return uid as String
}
func defaultOutputDevice() -> AudioObjectID {
    getProperty(AudioObjectID(kAudioObjectSystemObject),
                kAudioHardwarePropertyDefaultOutputDevice, defaultValue: AudioObjectID(0))
}
func isBuiltInOutput(_ device: AudioObjectID) -> Bool {
    let transport: UInt32 = getProperty(device, kAudioDevicePropertyTransportType,
                                        defaultValue: 0)
    return transport == kAudioDeviceTransportTypeBuiltIn
}
func ownProcessObject() -> AudioObjectID {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var pid = ProcessInfo.processInfo.processIdentifier
    var object = AudioObjectID(0)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let st = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr,
        UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
    return st == noErr ? object : AudioObjectID(0)
}

// MARK: - Engine
final class AudioEQEngine {
    private var tapID = AudioObjectID(0)
    private var aggregateID = AudioObjectID(0)
    private var ioProcID: AudioDeviceIOProcID?
    private(set) var running = false
    private(set) var state = "off"
    // 预设交换竞态修复: dsp 引用只在 os_unfair_lock 下读写; 实时线程
    // trylock 成功才更新自己独占的 renderDSP 缓存, 失败继续用旧缓存。
    // 旧代码主线程直接赋值、IOProc 直接读引用, ARC retain/release 竞态
    // 可能 use-after-free。renderDSP 只被 IOProc 线程访问。
    private var dspLock = os_unfair_lock_s()
    private var _dsp: DSPState
    private var renderDSP: DSPState?
    var dsp: DSPState {
        get { os_unfair_lock_lock(&dspLock); defer { os_unfair_lock_unlock(&dspLock) }; return _dsp }
        set { os_unfair_lock_lock(&dspLock); _dsp = newValue; os_unfair_lock_unlock(&dspLock) }
    }
    var presetName = "movie"
    var sampleRate = 48000.0

    init() { _dsp = DSPState(preset: Preset.named("movie"), sr: 48000); renderDSP = _dsp }

    func setPreset(_ name: String) {
        let p = Preset.named(name)
        presetName = p.name
        dsp = DSPState(preset: p, sr: sampleRate)  // 整表替换, IOProc 下一块生效
    }

    // 启动: 任一步失败都回滚已建对象并返回原因, 绝不留半截 tap 静音原声。
    func start() -> String {
        if running { return "on" }
        guard #available(macOS 14.2, *) else { state = "off-oldmacos"; return state }
        let output = defaultOutputDevice()
        guard output != 0, let outputUID = deviceUID(output) else {
            state = "off-nodevice"; return state
        }
        guard isBuiltInOutput(output) else {
            state = "bypass-external"  // 耳机/蓝牙/USB 自动 bypass
            return state
        }
        sampleRate = getProperty(output, kAudioDevicePropertyNominalSampleRate,
                                 defaultValue: 48000.0)
        if sampleRate < 8000 || sampleRate > 384000 { sampleRate = 48000 }
        setPreset(presetName)

        // 1) 全局 tap, 排除自身 (回放不被再截, 防反馈啸叫)
        let own = ownProcessObject()
        guard own != 0 else {
            // 拿不到自身进程对象就建 tap = 回放被再截 -> 反馈环。宁可直通。
            state = "off-noownprocess"; return state
        }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [own])
        desc.name = "ShengAudioEQ"
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        var tap = AudioObjectID(0)
        var status = AudioHardwareCreateProcessTap(desc, &tap)
        guard status == noErr, tap != 0 else {
            // 授权被拒/未授权走这里: 没建 tap = 原声直通, 不无声
            state = "off-auth(\(status))"
            return state
        }
        tapID = tap

        // 2) 私有 Aggregate: 主设备=内扬, tap 作输入流; 不改默认输出
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ShengAudioEQ Aggregate",
            kAudioAggregateDeviceUIDKey: "local.sheng.audio-eq.\(UUID().uuidString)",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [
                [kAudioSubDeviceUIDKey: outputUID,
                 kAudioSubDeviceDriftCompensationKey: 0]
            ],
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: desc.uuid.uuidString,
                 kAudioSubTapDriftCompensationKey: 1]
            ],
        ]
        var agg = AudioObjectID(0)
        status = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &agg)
        guard status == noErr, agg != 0 else {
            AudioHardwareDestroyProcessTap(tapID); tapID = 0
            state = "off-aggregate(\(status))"; return state
        }
        aggregateID = agg

        // 3) IOProc: tap 输入 -> biquad+限幅 -> 内扬输出
        var procID: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) {
            [weak self] _, inputData, _, outputData, _ in
            guard let self else { return }
            self.render(input: inputData, output: outputData)
        }
        guard status == noErr, let procID else {
            teardown(); state = "off-ioproc(\(status))"; return state
        }
        ioProcID = procID
        status = AudioDeviceStart(aggregateID, procID)
        guard status == noErr else {
            teardown(); state = "off-start(\(status))"; return state
        }
        running = true
        state = "on"
        return state
    }

    func stop() {
        teardown()
        running = false
        state = "off"
    }
    // 严格顺序: Stop -> DestroyIOProc -> DestroyAggregate -> DestroyTap
    private func teardown() {
        if aggregateID != 0, let procID = ioProcID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
        }
        ioProcID = nil
        if aggregateID != 0 {
            AudioHardwareDestroyAggregateDevice(aggregateID); aggregateID = 0
        }
        if tapID != 0 {
            AudioHardwareDestroyProcessTap(tapID); tapID = 0
        }
        running = false
    }

    // 实时线程: 不分配/不加锁/不打日志。输入=tap 混音, 输出=内扬。
    private func render(input: UnsafePointer<AudioBufferList>,
                        output: UnsafeMutablePointer<AudioBufferList>) {
        if os_unfair_lock_trylock(&dspLock) {
            renderDSP = _dsp
            os_unfair_lock_unlock(&dspLock)
        }
        guard let dsp = renderDSP else { return }
        let inList = UnsafeMutableAudioBufferListPointer(
            UnsafeMutablePointer(mutating: input))
        let outList = UnsafeMutableAudioBufferListPointer(output)
        // 先把输出清零: 输入缺失时宁可静音这一块, 不放爆音/残留
        for buf in outList {
            if let data = buf.mData {
                memset(data, 0, Int(buf.mDataByteSize))
            }
        }
        guard !inList.isEmpty, !outList.isEmpty else { return }
        // tap 是立体声混音: 可能 1 个交织 buffer(2ch) 或 2 个单声道 buffer。
        // 统一按 (buffer, channel) 映射到输出同序通道, 多余输出通道复制最后一路。
        var channelIndex = 0
        for inBuf in inList {
            guard let inData = inBuf.mData else { continue }
            let inCh = max(1, Int(inBuf.mNumberChannels))
            let frames = Int(inBuf.mDataByteSize) / (MemoryLayout<Float>.size * inCh)
            for ch in 0..<inCh {
                let src = inData.assumingMemoryBound(to: Float.self)
                // 找对应输出通道
                var remaining = channelIndex
                var written = false
                for outBuf in outList {
                    let outCh = max(1, Int(outBuf.mNumberChannels))
                    if remaining < outCh, let outData = outBuf.mData {
                        let dst = outData.assumingMemoryBound(to: Float.self)
                        let outFrames = Int(outBuf.mDataByteSize)
                            / (MemoryLayout<Float>.size * outCh)
                        let n = min(frames, outFrames)
                        for i in 0..<n {
                            dst[i * outCh + remaining] =
                                dsp.processSample(src[i * inCh + ch], channel: channelIndex)
                        }
                        written = true
                        break
                    }
                    remaining -= outCh
                }
                _ = written
                channelIndex += 1
            }
        }
    }
}

// MARK: - App: 菜单栏常驻, 轮询 defaults 热切换, 默认输出变化自动重建/bypass
final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = AudioEQEngine()
    var statusItem: NSStatusItem!
    var timer: Timer?
    var lastPreset = ""
    var lastEnabled: Bool?
    var lastOutput = AudioObjectID(0)
    var notifiedAuth = false
    var lastPublished = ""  // 状态没变不重复写 UserDefaults/改标题，降唤醒与磁盘写入
    var lastAttempt = Date.distantPast
    var applying = false
    var lastSampleRate = 0.0

    func defaults() -> (preset: String, enabled: Bool) {
        let d = UserDefaults(suiteName: kDomain)
        let preset = d?.string(forKey: "preset") ?? "movie"
        let enabled = d?.object(forKey: "enabled") as? Bool ?? true
        return (preset, enabled)
    }
    func publishState() {
        let key = "\(engine.state)|\(engine.presetName)|\(engine.running)"
        guard key != lastPublished else { return }
        lastPublished = key
        let d = UserDefaults(suiteName: kDomain)
        d?.set(engine.state, forKey: "engineState")
        d?.set(engine.presetName, forKey: "enginePreset")
        statusItem?.button?.title = engine.running ? "音效" : "音效·关"
    }
    func apply() {
        // runModal/定时器可能重入 apply: 重入会重复 start/stop tap。
        guard !applying else { return }
        applying = true
        defer { applying = false }
        let (preset, enabled) = defaults()
        let output = defaultOutputDevice()
        if preset != lastPreset {
            engine.setPreset(preset); lastPreset = preset
        }
        let rate = output != 0 ? getProperty(output, kAudioDevicePropertyNominalSampleRate, defaultValue: 48000.0) : 0
        let outputChanged = output != lastOutput || (engine.running && abs(rate - lastSampleRate) > 0.5)
        lastSampleRate = rate
        if !enabled {
            if engine.running { engine.stop() }
        } else if !engine.running || outputChanged {
            // 失败后 30 秒才重试: 防授权弹窗刷屏, 期间原声直通
            if !outputChanged && Date().timeIntervalSince(lastAttempt) < 30 {
                publishState(); return
            }
            lastAttempt = Date()
            if engine.running { engine.stop() }
            let result = engine.start()
            if result.hasPrefix("off-auth"), !notifiedAuth {
                notifiedAuth = true
                DispatchQueue.main.async { [weak self] in self?.notifyOnce() }
            }
        }
        lastEnabled = enabled
        lastOutput = output
        publishState()
    }
    func notifyOnce() {
        // 只提示一次不刷屏; 授权前原声直通, 不是无声故障
        let a = NSAlert()
        a.messageText = "音效引擎需要一次授权"
        a.informativeText = "去 系统设置→隐私与安全性→系统音频录制，允许「音效引擎」后预设才生效。现在是原声直通，声音正常。"
        a.addButton(withTitle: "知道了")
        a.runModal()
    }
    @objc func cyclePreset() {
        let presets = ["movie", "music", "voice", "night", "flat"]
        let cur = defaults().preset
        let next = presets[((presets.firstIndex(of: cur) ?? 0) + 1) % presets.count]
        UserDefaults(suiteName: kDomain)?.set(next, forKey: "preset")
        apply()
    }
    @objc func toggleEnabled() {
        let d = UserDefaults(suiteName: kDomain)
        d?.set(!defaults().enabled, forKey: "enabled")
        apply()
    }
    @objc func quit() {
        engine.stop()   // 先拆 tap 恢复原声再退出
        NSApp.terminate(nil)
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: kBundleID).count > 1 {
            NSApp.terminate(nil); return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "音效"
        let menu = NSMenu()
        for (title, sel) in [("音效预设切换", #selector(cyclePreset)),
                             ("音效引擎开/关", #selector(toggleEnabled)),
                             ("退出音效引擎", #selector(quit))] {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            item.target = self; menu.addItem(item)
        }
        statusItem.menu = menu
        apply()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.apply()
        }
        timer?.tolerance = 0.5 // 降待机唤醒；预设/设备变化晚1秒生效无感
    }
    func applicationWillTerminate(_ n: Notification) { timer?.invalidate(); engine.stop() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
