// Activities: volume/brightness HUD, device battery, next calendar event, Now Playing.
// Event-driven wherever macOS offers an event; the only timers are the calendar refresh and a slow battery check.
import AppKit
import CoreAudio
import EventKit
import IOBluetooth

// MARK: - Volume (own key handling replaces the macOS HUD) and BetterDisplay brightness

enum HUDKind: Equatable { case volume, brightness }

final class VolumeControl {
    var onHUD: ((HUDKind, Float, Bool) -> Void)?
    private var tap: CFMachPort?
    private var watchedDevice: AudioObjectID = 0
    private let q = DispatchQueue.main

    private var output: AudioObjectID { CA.ids(CA.system, kAudioHardwarePropertyDefaultOutputDevice).first ?? 0 }
    private var volAddr: AudioObjectPropertyAddress { CA.addr(0x766D_7663 /* vmvc: virtual main volume */, kAudioDevicePropertyScopeOutput) }
    private var muteAddr: AudioObjectPropertyAddress { CA.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput) }

    func canSet(_ d: AudioObjectID) -> Bool {
        var a = volAddr; var settable: DarwinBoolean = false
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &settable) == noErr && settable.boolValue
    }
    func volume(_ d: AudioObjectID) -> Float {
        var a = volAddr; var v: Float32 = 0; var s = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &s, &v) == noErr ? v : 0
    }
    func muted(_ d: AudioObjectID) -> Bool {
        var a = muteAddr; var v: UInt32 = 0; var s = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &s, &v) == noErr && v != 0
    }
    func set(_ d: AudioObjectID, volume v: Float) {
        var a = volAddr; var x = Float32(min(max(v, 0), 1))
        AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x)
        if x > 0, muted(d) { set(d, mute: false) }
    }
    func set(_ d: AudioObjectID, mute m: Bool) {
        var a = muteAddr; var x: UInt32 = m ? 1 : 0
        AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &x)
    }

    func start() {
        // Show the HUD for any change (keys, Control Center slider, another app), not just our keys.
        var da = CA.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(CA.system, &da, q) { [weak self] _, _ in self?.watchOutput() }
        watchOutput()
        if config.volumeHUD { installTap() }
        // External monitors: BetterDisplay posts this when its brightness changes, once its
        // "OSD integration notification" is on (settings key osdIntegrationNotification). Built-in
        // display brightness is not shown yet.
        if config.brightnessHUD { DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.betterdisplay.BetterDisplay.osd"), object: nil, queue: .main) { [weak self] n in
            self?.betterDisplay(n)
        } }
    }

    private func watchOutput() {
        let d = output
        NSLog("%@", "notch volume: default output \(d) settable=\(canSet(d))")
        guard d != watchedDevice, d != 0 else { return }
        watchedDevice = d
        // vmvc itself sends no change events; the per-channel scalar volumes do.
        let chans: [AudioObjectPropertyAddress] = (0...2).map { AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar, mScope: kAudioDevicePropertyScopeOutput, mElement: $0) }
        for var a in [volAddr, muteAddr] + chans {
            guard AudioObjectHasProperty(d, &a) else { continue }
            AudioObjectAddPropertyListenerBlock(d, &a, q) { [weak self] _, _ in
                guard let self, d == self.watchedDevice else { return }
                self.onHUD?(.volume, self.volume(d), self.muted(d))
            }
        }
    }

    private func installTap() {
        let mask = CGEventMask(1 << 14)   // NX_SYSDEFINED: media keys
        let cb: CGEventTapCallBack = { _, type, ev, ctx in
            let me = Unmanaged<VolumeControl>.fromOpaque(ctx!).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                return Unmanaged.passUnretained(ev)
            }
            return me.handle(ev) ? nil : Unmanaged.passUnretained(ev)
        }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: cb, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { NSLog("notch: volume key tap unavailable (Accessibility?)"); return }
        let src = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// true = swallowed (we handled it, so the macOS HUD never shows).
    private func handle(_ ev: CGEvent) -> Bool {
        guard let ns = NSEvent(cgEvent: ev), ns.subtype.rawValue == 8 else { return false }
        let key = (ns.data1 & 0xFFFF0000) >> 16
        let down = ((ns.data1 & 0xFF00) >> 8) == 0xA
        guard [0, 1, 7].contains(key) else { return false }   // volume up, down, mute
        let d = output
        guard canSet(d) else { return false }                  // HDMI/DP audio: let macOS say "not available"
        guard down else { return true }
        let step: Float = ns.modifierFlags.contains([.shift, .option]) ? 1 / 64 : 1 / 16
        switch key {
        case 0: set(d, volume: volume(d) + step)
        case 1: set(d, volume: volume(d) - step)
        default: set(d, mute: !muted(d))
        }
        onHUD?(.volume, volume(d), muted(d))
        return true
    }

    /// Payload (BetterDisplay 4.x): {controlTarget: "combinedBrightness", value: 60, maxValue: 64, displayID, systemIconID}.
    private func betterDisplay(_ n: Notification) {
        var dict: [String: Any] = (n.userInfo as? [String: Any]) ?? [:]
        if let s = n.object as? String, let data = s.data(using: .utf8),
           let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { dict.merge(j) { a, _ in a } }
        let target = (dict["controlTarget"] as? String ?? dict["osdType"] as? String ?? "brightness").lowercased()
        guard target.contains("bright") else { return }
        let raw = (dict["value"] as? NSNumber)?.floatValue ?? (dict["brightness"] as? NSNumber)?.floatValue
        let maxV = (dict["maxValue"] as? NSNumber)?.floatValue ?? 1
        if let raw { onHUD?(.brightness, maxV > 0 ? raw / maxV : raw, false) }
    }
}

// MARK: - Bluetooth battery

struct BatteryInfo: Equatable { let name: String; let text: String; let symbol: String; let low: Bool }

final class BatteryWatcher: NSObject {
    var onEvent: ((BatteryInfo) -> Void)?
    /// Connected headphones (AirPods etc.) for the idle row; nil when none is connected.
    var onHeadphones: ((BatteryInfo?) -> Void)?
    private var warned: [String: Date] = [:]
    private let born = Date()   // registering replays every already-connected device; ignore that burst

    func start() {
        IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
        Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.lowCheck() }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.headphones() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.headphones() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (ProcessInfo.processInfo.environment["NOTCH_DEBUG"] != nil ? 3 : 20)) { [weak self] in self?.lowCheck() }
    }

    @objc func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        guard Date().timeIntervalSince(born) > 5 else { return }
        // Battery fields fill in a moment after the link comes up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if let info = Self.info(device) { self?.onEvent?(info) }
            self?.headphones()
        }
    }
    @objc func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.headphones() }
    }

    private func headphones() {
        let hp = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).filter { $0.isConnected() }
            .compactMap(Self.info).first { $0.symbol == "airpods" || $0.symbol == "headphones" }
        onHeadphones?(hp)
    }

    private func lowCheck() {
        if ProcessInfo.processInfo.environment["NOTCH_DEBUG"] != nil {
            let infos = ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).filter { $0.isConnected() }.compactMap(Self.info)
            NSLog("%@", "notch battery: \(infos.map { "\($0.name) \($0.text)" })")
        }
        for d in (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? [] where d.isConnected() {
            guard let info = Self.info(d), info.low, let name = d.name else { continue }
            if let last = warned[name], Date().timeIntervalSince(last) < 3600 { continue }
            warned[name] = Date()
            onEvent?(info)
        }
    }

    static func pct(_ d: IOBluetoothDevice, _ k: String) -> Int {
        d.responds(to: Selector(k)) ? ((d.value(forKey: k) as? NSNumber)?.intValue ?? 0) : 0
    }

    static func info(_ d: IOBluetoothDevice) -> BatteryInfo? {
        let name = shortName(d.name ?? "Device")
        let l = pct(d, "batteryPercentLeft"), r = pct(d, "batteryPercentRight"), single = pct(d, "batteryPercentSingle")
        let lower = name.lowercased()
        let symbol = lower.contains("airpods") ? "airpods" : lower.contains("keyboard") ? "keyboard" : lower.contains("mouse") ? "computermouse" : lower.contains("trackpad") ? "rectangle.and.hand.point.up.left" : "headphones"
        if l > 0 || r > 0 {
            let lo = min(l > 0 ? l : 100, r > 0 ? r : 100)
            return BatteryInfo(name: name.replacingOccurrences(of: " (Wireless Charging)", with: ""), text: "L \(l)%  R \(r)%", symbol: symbol, low: lo <= config.lowBatteryPercent)
        }
        if single > 0 { return BatteryInfo(name: name, text: "\(single)%", symbol: symbol, low: single <= config.lowBatteryPercent) }
        return nil
    }
}

// MARK: - Next calendar event (macOS Calendar through EventKit, or any command that prints JSON)

struct CalItem: Equatable { let title: String; let start: Date; let end: Date }

final class CalendarWatcher {
    var onUpdate: (([CalItem]) -> Void)?
    private let q = DispatchQueue(label: "notch.calendar")
    private lazy var store = EKEventStore()

    func start() {
        let cfg = config.calendar
        guard cfg.source != "off" else { return }
        if cfg.source == "eventkit" {
            store.requestFullAccessToEvents { [weak self] ok, err in
                guard ok else { NSLog("%@", "notch-pill: calendar access denied \(err.map { "\($0)" } ?? "")"); return }
                NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: nil) { [weak self] _ in self?.refresh() }
                self?.refresh()
            }
        } else { refresh() }
        Timer.scheduledTimer(withTimeInterval: max(cfg.refreshMinutes, 1) * 60, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func refresh() {
        q.async {
            let items = (config.calendar.source == "eventkit" ? self.fromEventKit() : self.fromCommand()).sorted { $0.start < $1.start }
            DispatchQueue.main.async { self.onUpdate?(items) }
        }
    }

    private func fromEventKit() -> [CalItem] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let now = Date()
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-3600), end: now.addingTimeInterval(86400), calendars: nil)
        return store.events(matching: pred).filter { !$0.isAllDay }.map { CalItem(title: $0.title ?? "Event", start: $0.startDate, end: $0.endDate) }
    }

    private func fromCommand() -> [CalItem] {
        let argv = config.calendar.command
        guard let exe = argv.first else { return [] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: (exe as NSString).expandingTildeInPath)
        let ymd = DateFormatter(); ymd.dateFormat = "yyyyMMdd"
        let today = ymd.string(from: Date()), tomorrow = ymd.string(from: Date().addingTimeInterval(86400))
        p.arguments = argv.dropFirst().map { $0.replacingOccurrences(of: "{today}", with: today).replacingOccurrences(of: "{tomorrow}", with: tomorrow) }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ((env["HOME"] ?? "") + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin")
        p.environment = env
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { NSLog("%@", "notch-pill calendar command: \(error)"); return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let arr = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            NSLog("%@", "notch-pill calendar command: no JSON array (exit \(p.terminationStatus))"); return []
        }
        let local = DateFormatter(); local.dateFormat = "yyyyMMdd HHmm"; local.timeZone = .current
        let iso = ISO8601DateFormatter()
        let date = { (v: Any?) -> Date? in (v as? String).flatMap { iso.date(from: $0) ?? local.date(from: $0) } }
        return arr.compactMap { e in
            guard (e["allDay"] as? Bool) != true, let t = e["title"] as? String, let s = date(e["start"]), let en = date(e["end"]) else { return nil }
            return CalItem(title: t, start: s, end: en)
        }
    }
}

// MARK: - Now Playing (Music and Spotify broadcast their state; no private MediaRemote, no bundle spoofing)

struct Track: Equatable { let title: String; let artist: String; let app: String; var appOnly = false }

final class NowPlayingWatcher {
    var onChange: ((Track?) -> Void)?

    func start() {
        let c = DistributedNotificationCenter.default()
        for (name, app) in [("com.apple.Music.playerInfo", "Music"), ("com.spotify.client.PlaybackStateChanged", "Spotify")] {
            c.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] n in
                let info = n.userInfo ?? [:]
                let state = info["Player State"] as? String ?? ""
                guard state == "Playing", let title = info["Name"] as? String else { self?.onChange?(nil); return }
                self?.onChange?(Track(title: title, artist: info["Artist"] as? String ?? "", app: app))
            }
        }
    }
}
