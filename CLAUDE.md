# Notch Pill: notes for Claude

A macOS menu-bar-level pill (SwiftUI in borderless `NSPanel`s, one per display) that shows a recorder app's recording state with live voice bars, plus volume/brightness, Bluetooth battery, next calendar event and now playing. Five Swift files, built with `swiftc` by `build.ts`. No Xcode project, no packages.

## Build and run

- `bun build.ts` builds `build/NotchPill.app`. `bun build.ts --install` installs to `~/Applications` and (re)starts the LaunchAgent. `--uninstall` removes both.
- `build/NotchPill.app/Contents/MacOS/NotchPill --demo` cycles every look on screen. `--snapshot <dir>` renders every look to PNG. `NOTCH_DEBUG=1` logs state changes, keys, banners and audio levels.
- `bun docs/make-images.ts` regenerates the README images. Run it after any visual change.
- Toolchain is the Command Line Tools, which ship **without the SwiftUI macro plugin**. Never use `@State`, `@Observable`, `#Preview` or other macros; drive animation with `TimelineView` and state with `ObservableObject` + `@Published` (plain property wrappers work).

## Architecture

| File | Owns |
|---|---|
| `Sources/Config.swift` | `Config` (all user settings, defaults, tolerant decoding), `config` global, `shortName()` |
| `Sources/Audio.swift` | `CA` CoreAudio helpers, `CaptureWatcher` (process-object listeners, decides `RecMode`), `Meter` (HAL IOProc level meter), `AudioOutWatcher` (which Dock app is playing sound) |
| `Sources/Pill.swift` | `PillModel` (published state + `content` priority), `NotchShape`, `VoiceBars`, `PillView` and every look |
| `Sources/Activities.swift` | `VolumeControl` (media-key event tap + output volume listeners + BetterDisplay brightness), `BatteryWatcher`, `CalendarWatcher`, `NowPlayingWatcher` |
| `Sources/App.swift` | `AppDelegate`: panels per screen, recording state machine (hidden, recording, transcribing), key tap, banner timing, `--demo`, `--snapshot` |

Priority of what shows lives in `PillModel.content`: recording, banner (HUD or battery), event about to start, now playing (named track, then any app playing sound via `AudioOutWatcher`), then the idle row (next event today, connected headphones). The pill height equals the menu bar height; keep it flush.

## Rules for changes

- Every new setting goes in `Config` with a default **and** a line in the tolerant `init(from:)`, and is documented in the README config block. Old config files must keep working.
- Event-driven over polling. Use CoreAudio property listeners, distributed notifications and `EKEventStoreChanged`. A timer is a last resort and runs slowly (calendar refresh, battery check).
- New permissions need their `NS…UsageDescription` in `Info.plist` **before** the code that triggers them, or macOS kills the app with `__TCC_CRASHING_DUE_TO_PRIVACY_VIOLATION__`. Hardened-runtime resource access (calendar, mic) also needs its entitlement in `NotchPill.entitlements`.
- The panel ignores mouse events and never becomes key. Keep it that way unless the feature is explicitly interactive.
- No private frameworks and no network calls. The project promises both in the README.
- Gotchas found the hard way:
  - `AVAudioEngine`'s input node delivered silence on a non-default device, so `Meter` uses a HAL IOProc.
  - An `NSEvent` global monitor never sees a key another app registered as a hotkey, so key detection uses a listen-only `CGEventTap` at `.cghidEventTap`.
  - The virtual main volume (`'vmvc'`) sends no change events. Listen on the per-channel `kAudioDevicePropertyVolumeScalar` too.
  - Registering for Bluetooth connect notifications replays every already-connected device. `BatteryWatcher` ignores the first 5 s.

## Verify before calling a change done

1. `bun build.ts` compiles with no errors.
2. `--demo` and a fresh `--snapshot` show the change, and you looked at the PNGs.
3. For behavior changes, run with `NOTCH_DEBUG=1` and read the log lines for the path you touched.
4. Regenerate README images if anything visual changed.
