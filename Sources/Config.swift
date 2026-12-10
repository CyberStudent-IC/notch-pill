// User settings: ~/.config/notch-pill/config.json (created with defaults on first launch).
// Every key is optional; anything missing falls back to the default below.
import Foundation

struct CalendarConfig: Codable {
    /// "eventkit" (macOS Calendar), "command" (run `command`, read JSON from stdout) or "off".
    var source = "eventkit"
    /// For source "command": argv. stdout must be a JSON array of {title, start, end, allDay?};
    /// start/end as ISO 8601 or "yyyyMMdd HHmm" local time. {today} and {tomorrow} in an argument
    /// become yyyyMMdd dates.
    var command: [String] = []
    /// Show an event this many minutes before it starts, until `trailMinutes` after.
    var leadMinutes = 10.0
    var trailMinutes = 5.0
    var refreshMinutes = 5.0
}

struct Config: Codable {
    /// Bundle-id prefixes of the apps whose recordings drive the pill.
    var recorderApps = ["com.goodsnooze.MacWhisper"]
    /// Key code(s) that start/stop dictation in your recorder (79 = F18). A recording that goes live
    /// within 3 s of one of these is a dictation (red); anything else is a meeting/other recording.
    var dictationKeyCodes: [Int] = [79]
    /// Key code that cancels a dictation (53 = Esc).
    var cancelKeyCode = 53
    /// Bundle-id prefixes that mark a call while the recorder runs.
    var teamsApps = ["com.microsoft.teams"]
    var zoomApps = ["us.zoom"]
    var otherCallApps = ["com.apple.FaceTime", "net.whatsapp.WhatsApp", "com.hnc.Discord", "com.tinyspeck.slackmacgap", "com.google.Chrome", "com.apple.Safari"]
    /// Words removed from microphone names in the pill ("Jane's AirPods Pro Microphone" -> "AirPods Pro").
    var micNameStrip = [" Microphone"]

    /// Level meter range in dBFS: quieter than `silenceDB` = flat bars, louder than `fullDB` = full bars.
    var silenceDB: Float = -60
    var fullDB: Float = -20

    var pillWidth = 256.0
    var volumeHUD = true
    var brightnessHUD = true
    var battery = true
    var lowBatteryPercent = 20
    var nowPlaying = true
    /// When nothing else is active, keep a quiet row up: next event later today, else connected headphones.
    var idleRow = true
    var calendar = CalendarConfig()

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/notch-pill/config.json")

    static func load() -> Config {
        if let data = try? Data(contentsOf: url) {
            do { return try JSONDecoder().decode(Config.self, from: data) }
            catch { NSLog("%@", "notch-pill: config.json unreadable, using defaults: \(error)") }
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            try? enc.encode(Config()).write(to: url)
        }
        return Config()
    }
}

extension Config {
    // Missing keys decode to defaults, so a config written by an older version keeps working.
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ k: CodingKeys, _ cur: T) throws -> T { try c.decodeIfPresent(T.self, forKey: k) ?? cur }
        recorderApps = try v(.recorderApps, recorderApps)
        dictationKeyCodes = try v(.dictationKeyCodes, dictationKeyCodes)
        cancelKeyCode = try v(.cancelKeyCode, cancelKeyCode)
        teamsApps = try v(.teamsApps, teamsApps)
        zoomApps = try v(.zoomApps, zoomApps)
        otherCallApps = try v(.otherCallApps, otherCallApps)
        micNameStrip = try v(.micNameStrip, micNameStrip)
        silenceDB = try v(.silenceDB, silenceDB)
        fullDB = try v(.fullDB, fullDB)
        pillWidth = try v(.pillWidth, pillWidth)
        volumeHUD = try v(.volumeHUD, volumeHUD)
        brightnessHUD = try v(.brightnessHUD, brightnessHUD)
        battery = try v(.battery, battery)
        lowBatteryPercent = try v(.lowBatteryPercent, lowBatteryPercent)
        nowPlaying = try v(.nowPlaying, nowPlaying)
        idleRow = try v(.idleRow, idleRow)
        calendar = try v(.calendar, calendar)
    }
}

extension CalendarConfig {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? source
        command = try c.decodeIfPresent([String].self, forKey: .command) ?? command
        leadMinutes = try c.decodeIfPresent(Double.self, forKey: .leadMinutes) ?? leadMinutes
        trailMinutes = try c.decodeIfPresent(Double.self, forKey: .trailMinutes) ?? trailMinutes
        refreshMinutes = try c.decodeIfPresent(Double.self, forKey: .refreshMinutes) ?? refreshMinutes
    }
}

let config = Config.load()

/// "Jane’s AirPods Pro Microphone" -> "AirPods Pro"; "MacBook Pro Microphone" -> "MacBook".
func shortName(_ full: String) -> String {
    var s = full
    if let r = s.range(of: #"^.+?[’']s "#, options: .regularExpression) { s.removeSubrange(r) }   // owner's possessive
    for junk in config.micNameStrip { s = s.replacingOccurrences(of: junk, with: "") }
    if s.hasPrefix("MacBook") { return "MacBook" }
    s = s.trimmingCharacters(in: .whitespaces)
    return s.isEmpty ? "Mic" : s
}
