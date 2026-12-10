// notch-pill: a top-center pill on every display that shows your recorder app's state (MacWhisper by
// default) with live voice bars, plus volume/brightness, device battery, next event and now playing.
import AppKit
import AVFoundation
import SwiftUI

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let d = AppDelegate()
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }

    let model = PillModel()
    let watcher = CaptureWatcher()
    let meter = Meter()
    var panels: [NotchPanel] = []
    var tick: Timer?
    var pasteCount = 0
    var transcribeStart = Date()
    var inputStopped: Date?
    var lastDictationKey = Date.distantPast   // a recording that goes live within 3 s of this is a dictation
    var isDictation = false
    let debug = ProcessInfo.processInfo.environment["NOTCH_DEBUG"] != nil

    func applicationDidFinishLaunching(_ n: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot") {
            snapshot(to: CommandLine.arguments.count > i + 1 ? CommandLine.arguments[i + 1] : "."); exit(0)
        }
        if CommandLine.arguments.contains("--demo") { demo(); }
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { ok in NSLog("notch: mic access=\(ok)") }
        }
        buildPanels()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.buildPanels() }
        watcher.onChange = { [weak self] s in self?.captureChanged(s) }
        watcher.start()
        // Dictation key (F18 by default) and cancel key (Esc). Needs Accessibility; without it the pill
        // still works and switches to "Transcribing" when the recorder releases the mic.
        let trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        NSLog("notch: accessibility trusted=\(trusted) mic=\(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)")
        installKeyTap()
        startActivities()
    }

    // MARK: phase 2 activities

    let volume = VolumeControl()
    let battery = BatteryWatcher()
    let calendar = CalendarWatcher()
    let nowPlaying = NowPlayingWatcher()
    let audioOut = AudioOutWatcher()
    var events: [CalItem] = []
    var bannerTimer: Timer?

    func startActivities() {
        volume.onHUD = { [weak self] kind, v, muted in self?.show(.hud(kind, v, muted), for: 1.6) }
        battery.onEvent = { [weak self] info in self?.show(.battery(info), for: info.low ? 5 : 3.5) }
        calendar.onUpdate = { [weak self] items in
            if self?.debug == true { NSLog("%@", "notch calendar: \(items.count) timed events, next \(items.first { $0.start > Date() }?.title ?? "-")") }
            self?.events = items; self?.updateCalendar()
        }
        nowPlaying.onChange = { [weak self] t in self?.model.playing = t }
        audioOut.onChange = { [weak self] app in
            if self?.debug == true { NSLog("%@", "notch audio out: \(app ?? "-")") }
            self?.model.audioApp = app
        }
        battery.onHeadphones = { [weak self] hp in if config.idleRow, self?.model.headphones != hp { self?.model.headphones = hp } }
        volume.start(); calendar.start()
        if config.battery { battery.start() }
        if config.nowPlaying { nowPlaying.start(); audioOut.start() }
        Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.updateCalendar() }
    }

    func show(_ b: Banner, for seconds: TimeInterval) {
        if debug { NSLog("%@", "notch banner: \(b)") }
        model.banner = b
        bannerTimer?.invalidate()
        bannerTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.model.banner = nil }
    }

    /// Next event shows from 10 min before it starts until 5 min after.
    func updateCalendar() {
        let now = Date()
        let lead = config.calendar.leadMinutes * 60, trail = config.calendar.trailMinutes * 60
        let next = events.first { $0.start.addingTimeInterval(-lead) <= now && now < min($0.start.addingTimeInterval(trail), $0.end) }
        if model.calendar != next { model.calendar = next }
        // Idle row: the next event later today (or the one in progress), when nothing else is showing.
        let endOfDay = Calendar.current.startOfDay(for: now).addingTimeInterval(86400)
        let up = config.idleRow ? events.first { $0.end > now && $0.start < endOfDay && $0 != next } : nil
        if model.upcoming != up { model.upcoming = up }
    }

    // MARK: panels

    func buildPanels() {
        panels.forEach { $0.orderOut(nil) }
        panels = NSScreen.screens.map(makePanel)
    }

    func makePanel(for screen: NSScreen) -> NotchPanel {
        let f = screen.frame
        let menuBar = f.maxY - screen.visibleFrame.maxY
        let base = max(screen.safeAreaInsets.top, menuBar, 24)
        var gap: CGFloat = 0
        if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { gap = f.width - l.width - r.width }
        let pillH = base   // exactly the menu bar height: flush with its bottom edge, no overlap
        let pillW: CGFloat = gap > 0 ? gap + 2 * 118 : CGFloat(config.pillWidth)
        let W: CGFloat = pillW + 40, H: CGFloat = pillH + 20
        let p = NotchPanel(contentRect: NSRect(x: f.midX - W / 2, y: f.maxY - H, width: W, height: H),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true   // click-through: never steals a click from the menu bar
        p.isReleasedWhenClosed = false
        p.contentView = NSHostingView(rootView: PillView(model: model, height: pillH, width: pillW, notchGap: gap))
        p.setFrame(NSRect(x: f.midX - W / 2, y: f.maxY - H, width: W, height: H), display: true)
        p.orderFrontRegardless()
        return p
    }

    // MARK: state

    func captureChanged(_ s: CaptureState) {
        if s.live {
            inputStopped = nil
            if model.phase != .recording {
                if model.phase == .hidden {
                    model.started = Date()
                    isDictation = Date().timeIntervalSince(lastDictationKey) < 3
                }
                model.phase = .recording
            }
            // Voice memo / App Audio with no call app: amber "other recording", never the dictation red.
            model.mode = (s.mode == .dictation && !isDictation) ? .meeting : s.mode
            model.mic = s.device.map { shortName(CA.name($0)) } ?? ""
            meter.start(device: s.device)
            startTick()
        } else if model.phase == .recording {
            inputStopped = Date()
            beginTranscribing()
        } else if model.phase == .transcribing, inputStopped == nil {
            inputStopped = Date()
        }
    }

    /// Listen-only HID-level tap: sees the dictation/cancel keys before the recorder's global hotkey
    /// consumes them (an NSEvent global monitor never receives a key another app registered as a hotkey).
    var keyTap: CFMachPort?
    func installKeyTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let cb: CGEventTapCallBack = { _, type, ev, ctx in
            let me = Unmanaged<AppDelegate>.fromOpaque(ctx!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.keyTap { CGEvent.tapEnable(tap: t, enable: true) }
            } else if ev.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                let code = UInt16(ev.getIntegerValueField(.keyboardEventKeycode))
                if config.dictationKeyCodes.contains(Int(code)) || Int(code) == config.cancelKeyCode { DispatchQueue.main.async { me.key(code) } }
            }
            return Unmanaged.passUnretained(ev)
        }
        keyTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                   eventsOfInterest: mask, callback: cb, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let keyTap else { NSLog("notch-pill: key tap unavailable (grant Accessibility)"); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, keyTap, 0), .commonModes)
        CGEvent.tapEnable(tap: keyTap, enable: true)
    }

    func key(_ code: UInt16) {
        if debug { NSLog("%@", "notch key \(code) phase=\(model.phase) dictation=\(isDictation)") }
        if config.dictationKeyCodes.contains(Int(code)) {
            if model.phase == .recording && isDictation { beginTranscribing() }   // stop
            else { lastDictationKey = Date() }                                     // start: pill shows once the mic is live
        } else if Int(code) == config.cancelKeyCode, model.phase != .hidden, isDictation {
            hide()
        }
    }

    func beginTranscribing() {
        meter.stop()
        model.level = 0
        model.phase = .transcribing
        transcribeStart = Date()
        pasteCount = NSPasteboard.general.changeCount
        startTick()
    }

    func hide() {
        meter.stop()
        model.phase = .hidden
        model.level = 0
        tick?.invalidate(); tick = nil
    }

    func startTick() {
        guard tick == nil else { return }
        tick = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.step() }
    }

    func step() {
        switch model.phase {
        case .recording:
            let target = meter.level
            if debug, Int(Date().timeIntervalSince1970 * 30) % 15 == 0 { NSLog("notch level=\(target) raw=\(meter.rawRMS)") }
            model.level += (target - model.level) * (target > model.level ? 0.6 : 0.2)
        case .transcribing:
            let now = Date()
            let pasted = NSPasteboard.general.changeCount != pasteCount
            let quiet = inputStopped.map { now.timeIntervalSince($0) > 1.5 } ?? false
            if pasted || quiet || now.timeIntervalSince(transcribeStart) > 10 { hide() }
        case .hidden:
            tick?.invalidate(); tick = nil
        }
    }

    /// --demo: cycles every look (recording states, HUDs, battery, calendar, now playing) for screenshots.
    func demo() {
        let steps: [(Double, () -> Void)] = [
            (0.5, { self.model.started = Date(); self.model.mode = .dictation; self.model.mic = "Studio Mic"; self.model.phase = .recording; self.model.level = 0.8 }),
            (3.5, { self.model.phase = .transcribing }),
            (5.5, { self.model.mode = .teams; self.model.mic = "Studio Mic"; self.model.phase = .recording; self.model.level = 0.6 }),
            (8.0, { self.model.mode = .zoom; self.model.level = 0.5 }),
            (10.5, { self.model.phase = .hidden }),
            (11.5, { self.model.banner = .hud(.volume, 0.62, false) }),
            (13.5, { self.model.banner = .hud(.brightness, 0.4, false) }),
            (15.5, { self.model.banner = .battery(BatteryInfo(name: "AirPods 5", text: "L 83%  R 86%", symbol: "airpods", low: false)) }),
            (17.5, { self.model.banner = .battery(BatteryInfo(name: "Magic Mouse", text: "12%", symbol: "computermouse", low: true)) }),
            (19.5, { self.model.banner = nil; self.model.calendar = CalItem(title: "Design review", start: Date().addingTimeInterval(480), end: Date().addingTimeInterval(3600)) }),
            (21.5, { self.model.calendar = nil; self.model.playing = Track(title: "Redbone", artist: "Childish Gambino", app: "Spotify") }),
            (23.5, { self.model.playing = nil }),
        ]
        for (t, f) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    }

    /// --snapshot <dir>: renders every look to transparent PNGs (2x) for docs.
    @MainActor func snapshot(to dir: String) {
        let looks: [(String, (PillModel) -> Void)] = [
            ("dictation", { $0.phase = .recording; $0.mode = .dictation; $0.mic = "AirPods Pro"; $0.level = 0.85 }),
            ("transcribing", { $0.phase = .transcribing; $0.mode = .dictation; $0.mic = "AirPods Pro" }),
            ("teams", { $0.phase = .recording; $0.mode = .teams; $0.mic = "Studio Mic"; $0.level = 0.6 }),
            ("zoom", { $0.phase = .recording; $0.mode = .zoom; $0.mic = "Studio Mic"; $0.level = 0.55 }),
            ("other", { $0.phase = .recording; $0.mode = .meeting; $0.mic = "MacBook"; $0.level = 0.4 }),
            ("volume", { $0.banner = .hud(.volume, 0.62, false) }),
            ("brightness", { $0.banner = .hud(.brightness, 0.8, false) }),
            ("battery", { $0.banner = .battery(BatteryInfo(name: "AirPods Pro", text: "L 83%  R 86%", symbol: "airpods", low: false)) }),
            ("battery-low", { $0.banner = .battery(BatteryInfo(name: "Magic Mouse", text: "12%", symbol: "computermouse", low: true)) }),
            ("calendar", { $0.calendar = CalItem(title: "Design review", start: Date().addingTimeInterval(479), end: Date().addingTimeInterval(3600)) }),
            ("playing", { $0.playing = Track(title: "Midnight City", artist: "M83", app: "Music") }),
            ("audio", { $0.audioApp = "Safari" }),
            ("upcoming", { $0.upcoming = CalItem(title: "Team standup", start: Date().addingTimeInterval(2 * 3600 + 900), end: Date().addingTimeInterval(3 * 3600)) }),
            ("headphones", { $0.headphones = BatteryInfo(name: "AirPods Pro", text: "L 83%  R 86%", symbol: "airpods", low: false) }),
        ]
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, setup) in looks {
            let m = PillModel(); m.started = Date().addingTimeInterval(-7); setup(m)
            let view = PillView(model: m, height: 30, width: CGFloat(config.pillWidth), notchGap: 0, animated: false)
                .frame(width: CGFloat(config.pillWidth), height: 30)
            let r = ImageRenderer(content: view); r.scale = 2
            guard let cg = r.cgImage else { continue }
            let rep = NSBitmapImageRep(cgImage: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
