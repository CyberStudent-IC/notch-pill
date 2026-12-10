// CoreAudio plumbing: who is capturing the mic (per-process objects, macOS 14.2+), on which device,
// and a level meter tapped on that same device. Change notifications come from property listeners,
// so the pill reacts the instant the recorder's input goes live instead of on a poll tick.
import AVFoundation
import CoreAudio
import AppKit
import Foundation

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func ids(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = addr(sel, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var out = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &out) == noErr else { return [] }
        return out
    }

    static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = addr(sel)
        var ref: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ref) == noErr else { return nil }
        return ref?.takeRetainedValue() as String?
    }

    static func u32(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> UInt32 {
        var a = addr(sel)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : 0
    }

    static var processes: [AudioObjectID] { ids(system, kAudioHardwarePropertyProcessObjectList) }
    static func bundle(_ p: AudioObjectID) -> String { string(p, kAudioProcessPropertyBundleID) ?? "" }
    static func capturing(_ p: AudioObjectID) -> Bool { u32(p, kAudioProcessPropertyIsRunningInput) != 0 }
    static func inputDevices(_ p: AudioObjectID) -> [AudioObjectID] { ids(p, kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput) }
    static func name(_ dev: AudioObjectID) -> String { string(dev, kAudioObjectPropertyName) ?? "Mic" }
}

enum RecMode: Equatable { case dictation, teams, zoom, meeting }

struct CaptureState: Equatable {
    var live = false
    var mode = RecMode.dictation
    var device: AudioObjectID? = nil
}

/// Watches every audio client and reports the recorder app's capture state on the main queue.
final class CaptureWatcher {
    var onChange: ((CaptureState) -> Void)?
    private(set) var state = CaptureState()
    private var watched = Set<AudioObjectID>()
    private let q = DispatchQueue(label: "notch.capture")

    func start() {
        var a = CA.addr(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(CA.system, &a, q) { [weak self] _, _ in self?.resync() }
        q.async { self.resync() }
        // Safety net in case a listener is missed (device hot-swap, coreaudiod restart).
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.q.async { self?.resync() } }
    }

    private func resync() {
        for p in CA.processes where !watched.contains(p) {
            watched.insert(p)
            for sel in [kAudioProcessPropertyIsRunningInput, kAudioProcessPropertyDevices] {
                var a = CA.addr(sel, sel == kAudioProcessPropertyDevices ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeGlobal)
                AudioObjectAddPropertyListenerBlock(p, &a, q) { [weak self] _, _ in self?.evaluate() }
            }
        }
        evaluate()
    }

    private func evaluate() {
        let live = CA.processes.filter(CA.capturing).map { ($0, CA.bundle($0)) }
        var s = CaptureState()
        let has = { (prefixes: [String], b: String) in prefixes.contains { b.hasPrefix($0) } }
        if let mw = live.first(where: { has(config.recorderApps, $0.1) }) {
            s.live = true
            s.device = CA.inputDevices(mw.0).first
            let others = live.map(\.1)
            if others.contains(where: { has(config.teamsApps, $0) }) { s.mode = .teams }
            else if others.contains(where: { has(config.zoomApps, $0) }) { s.mode = .zoom }
            else if others.contains(where: { has(config.otherCallApps, $0) }) { s.mode = .meeting }
        }
        if ProcessInfo.processInfo.environment["NOTCH_DEBUG"] != nil { NSLog("notch eval: procs=\(CA.processes.count) live=\(live.map(\.1)) state=\(s)") }
        guard s != state else { return }
        state = s
        DispatchQueue.main.async { self.onChange?(s) }
    }
}

/// Level meter on the exact device the recorder uses, via a HAL IOProc (AVAudioEngine's input node
/// delivered nothing on a non-default device). 0...1 between config.silenceDB and config.fullDB.
final class Meter {
    private let work = DispatchQueue(label: "notch.meter")
    private let lock = NSLock()
    private var rms: Float = 0
    private var device: AudioObjectID = 0
    private var proc: AudioDeviceIOProcID?

    static var allowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    var rawRMS: Float { lock.lock(); defer { lock.unlock() }; return rms }

    var level: Float {
        let db = 20 * log10(max(rawRMS, 1e-6))
        return min(max((db - config.silenceDB) / (config.fullDB - config.silenceDB), 0), 1)
    }

    /// Opens off the main thread: a pending mic prompt must never freeze the pill.
    func start(device: AudioObjectID?) {
        guard Meter.allowed else { return }
        work.async { self.open(device) }
    }

    func stop() { work.async { self.close() } }

    private func open(_ requested: AudioObjectID?) {
        let d = requested ?? CA.ids(CA.system, kAudioHardwarePropertyDefaultInputDevice).first ?? 0
        if d == device, proc != nil { return }
        close()
        guard d != 0 else { return }
        var pid: AudioDeviceIOProcID?
        let st = AudioDeviceCreateIOProcIDWithBlock(&pid, d, work) { [weak self] _, input, _, _, _ in
            var sum: Float = 0, n = 0
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let p = b.mData else { continue }
                let c = Int(b.mDataByteSize) / MemoryLayout<Float>.size
                let f = p.assumingMemoryBound(to: Float.self)
                for i in 0..<c { sum += f[i] * f[i] }
                n += c
            }
            guard n > 0, let self else { return }
            self.lock.lock(); self.rms = (sum / Float(n)).squareRoot(); self.lock.unlock()
        }
        guard st == noErr, let pid else { NSLog("notch meter: create ioproc \(st)"); return }
        let s2 = AudioDeviceStart(d, pid)
        if s2 != noErr { NSLog("notch meter: start \(s2)"); AudioDeviceDestroyIOProcID(d, pid); return }
        device = d; proc = pid
    }

    private func close() {
        if let pid = proc { AudioDeviceStop(device, pid); AudioDeviceDestroyIOProcID(device, pid) }
        proc = nil; device = 0
        lock.lock(); rms = 0; lock.unlock()
    }
}

/// Which app is playing sound right now (any app, not just Music/Spotify), from the same per-process
/// CoreAudio objects. Only regular Dock apps count, so system sounds and daemons never show.
/// A short debounce keeps notification blips and stream tails from flashing the pill.
final class AudioOutWatcher {
    var onChange: ((String?) -> Void)?
    private var watched = Set<AudioObjectID>()
    private let q = DispatchQueue(label: "notch.audioout")
    private var current: String?
    private var pending: DispatchWorkItem?

    func start() {
        var a = CA.addr(kAudioHardwarePropertyProcessObjectList)
        AudioObjectAddPropertyListenerBlock(CA.system, &a, q) { [weak self] _, _ in self?.resync() }
        q.async { self.resync() }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.q.async { self?.resync() } }
    }

    private func resync() {
        for p in CA.processes where !watched.contains(p) {
            watched.insert(p)
            var a = CA.addr(kAudioProcessPropertyIsRunningOutput)
            AudioObjectAddPropertyListenerBlock(p, &a, q) { [weak self] _, _ in self?.evaluate() }
        }
        evaluate()
    }

    private func evaluate() {
        let me = ProcessInfo.processInfo.processIdentifier
        let pids = CA.processes.filter { CA.u32($0, kAudioProcessPropertyIsRunningOutput) != 0 }
            .map { pid_t(bitPattern: CA.u32($0, kAudioProcessPropertyPID)) }.filter { $0 != me }
        DispatchQueue.main.async {
            let name = pids.lazy.compactMap { NSRunningApplication(processIdentifier: $0) }
                .first { $0.activationPolicy == .regular }?.localizedName
            guard name != self.current else { self.pending?.cancel(); self.pending = nil; return }
            self.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.current = name; self?.onChange?(name) }
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (name == nil ? 3 : 1.2), execute: work)
        }
    }
}
