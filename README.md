<p align="center">
  <img src="docs/images/hero.gif" alt="Notch Pill cycling through dictation, a Teams call, volume, battery, a calendar event and now playing" width="880">
</p>

<h1 align="center">Notch Pill</h1>

<p align="center">
  A Dynamic Island for your Mac's dictation app.<br>
  A small black pill at the top center of every screen shows when you're being recorded, how loud you are, and which mic is listening.
</p>

<p align="center">
  <img alt="macOS 14.2+" src="https://img.shields.io/badge/macOS-14.2%2B-000?logo=apple">
  <img alt="Swift" src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/github/license/CyberStudent-IC/notch-pill?color=3B82F6"></a>
  <img alt="Built with Claude Code" src="https://img.shields.io/badge/built%20with-Claude%20Code-D97757">
</p>

---

Dictation apps like MacWhisper tell you they're recording with a sound or a tiny menu bar dot. Notch Pill puts it where your eyes already are: a notch-shaped pill that appears the instant the mic goes live, with voice bars that move as you talk. Meetings get their own color, so you always know when a call is being recorded.

When nothing is recording it stays out of the way, and borrows the same spot for the volume and brightness keys, AirPods battery, your next meeting, and the song that's playing.

## What it shows

| Look | When it appears |
|---|---|
| <img src="docs/images/looks/dictation.png" width="320" alt="Red dot, live voice bars, timer and mic name"> | **Dictation.** Red dot, live voice bars from the same mic your recorder uses, elapsed time and the mic's name. |
| <img src="docs/images/looks/transcribing.png" width="320" alt="Transcribing state"> | **Transcribing.** The moment you stop, the bars settle until your text lands, then the pill tucks away. |
| <img src="docs/images/looks/teams.png" width="320" alt="Lavender dot for a Teams call"> | **Calls.** Teams is lavender, Zoom is blue, anything else is amber. |
| <img src="docs/images/looks/volume.png" width="320" alt="Volume slider"> | **Volume and brightness.** Replaces the macOS pop-up. External monitors work through BetterDisplay. |
| <img src="docs/images/looks/battery-low.png" width="320" alt="Low battery warning in red"> | **Battery.** AirPods, keyboard and mouse levels when they connect, and a red warning when one runs low. |
| <img src="docs/images/looks/calendar.png" width="320" alt="Next calendar event"> | **Next event.** Your next meeting, ten minutes before it starts. |
| <img src="docs/images/looks/playing.png" width="320" alt="Now playing"> | **Now playing.** The current song from Apple Music or Spotify, or the name of any other app playing sound. |
| <img src="docs/images/looks/upcoming.png" width="320" alt="Idle row with the next event today"> | **Idle row.** When nothing else is going on, a quiet row shows your next event today, or your connected headphones and their battery. Turn it off with `"idleRow": false`. |

Recording always wins. The rest show in this order: volume or brightness, battery, an event about to start, sound playing, then the idle row. The pill sits exactly at menu bar height, so it never covers anything below the bar.

## Install

You need macOS 14.2 or later, the Xcode Command Line Tools and [Bun](https://bun.sh).

```bash
xcode-select --install                     # skip if already installed
curl -fsSL https://bun.sh/install | bash   # skip if already installed
git clone https://github.com/CyberStudent-IC/notch-pill.git
cd notch-pill
bun build.ts --install
```

That builds the app, copies it to `~/Applications/NotchPill.app` and starts it at login. To remove it: `bun build.ts --uninstall`.

### Permissions

macOS asks for these the first time each feature runs. Grant them in **System Settings → Privacy & Security**.

| Permission | Why | Without it |
|---|---|---|
| Microphone | Live voice bars | Bars stay flat; the pill still shows |
| Accessibility | Sees your dictation key, and handles the volume keys | No instant "Transcribing"; macOS keeps its own volume pop-up |
| Bluetooth | Battery levels | No battery pill |
| Calendars | Next event | No calendar pill |

Audio is only measured for loudness, never stored or sent anywhere. Notch Pill makes no network requests.

## Set it up for your recorder

Settings live in `~/.config/notch-pill/config.json`, created on first launch. Every key is optional.

```jsonc
{
  "recorderApps": ["com.goodsnooze.MacWhisper"], // bundle ids of the apps that record you
  "dictationKeyCodes": [79],                       // your dictation shortcut's key code (79 = F18)
  "cancelKeyCode": 53,                             // Esc
  "micNameStrip": [" Microphone"],                 // trimmed from mic names in the pill
  "silenceDB": -60, "fullDB": -20,                 // voice bar range; lower fullDB if your mic is quiet
  "pillWidth": 256,
  "volumeHUD": true, "brightnessHUD": true, "battery": true, "lowBatteryPercent": 20, "nowPlaying": true, "idleRow": true,
  "calendar": {
    "source": "eventkit",          // "eventkit" (macOS Calendar), "command", or "off"
    "command": [],                 // for "command": prints a JSON array of {title, start, end}; {today}/{tomorrow} become yyyyMMdd
    "leadMinutes": 10, "trailMinutes": 5, "refreshMinutes": 5
  }
}
```

Restart after editing: `launchctl kickstart -k gui/$(id -u)/io.github.notch-pill`.

**Dictation vs. other recordings.** A recording that starts within three seconds of your dictation key is a dictation (red). Anything else, such as a voice memo or an app-audio capture, shows amber. Set `dictationKeyCodes` to whatever shortcut your recorder uses.

**Other recorders.** Any app works if macOS reports it using the mic. Add its bundle id (`osascript -e 'id of app "Superwhisper"'`) to `recorderApps`.

**Any calendar.** With `"source": "command"`, Notch Pill runs your command every few minutes and reads JSON from it. Times can be ISO 8601 or `yyyyMMdd HHmm` local time. That's how you wire in Google Calendar, Outlook or anything else with a CLI.

## Make it yours with Claude

This repo is set up for [Claude Code](https://claude.com/claude-code). [CLAUDE.md](CLAUDE.md) explains the codebase to Claude, so you can describe what you want in plain words:

```text
Add Superwhisper as a recorder and make its dictation pill green.
```

```text
Show the pill only on my main display, and make it 320 points wide.
```

```text
Add a new activity that shows my Mac's CPU temperature when it's over 90 °C.
```

[PROMPTS.md](PROMPTS.md) has more prompts to copy, from small tweaks to new features, plus tips for getting good results.

## How it works

```mermaid
flowchart LR
  CA[CoreAudio process list] -->|recorder starts using the mic| W[CaptureWatcher]
  W --> P[Pill]
  M[Level meter on the same mic] --> P
  K[Key tap: dictation key, Esc, volume keys] --> P
  B[BetterDisplay, Bluetooth, Calendar, Music] --> P
```

- **Instant.** macOS tells Notch Pill the moment a recorder starts using the mic. It never polls on a timer.
- **Same mic.** The voice bars measure the exact device your recorder is using, not just the system default.
- **Stays out of the way.** One borderless panel per display, above the menu bar. Clicks pass straight through, and it never takes focus.
- **No private APIs.** Now Playing comes from the notifications Music and Spotify already broadcast.

Five Swift files, no Xcode project and no dependencies.

| File | What's in it |
|---|---|
| `Sources/App.swift` | Panels per display, the recording state machine, key tap, `--demo` and `--snapshot` |
| `Sources/Audio.swift` | CoreAudio watcher and level meter |
| `Sources/Pill.swift` | The SwiftUI pill and every look |
| `Sources/Activities.swift` | Volume, brightness, battery, calendar, now playing |
| `Sources/Config.swift` | Settings and defaults |

## Troubleshooting

- **The pill never appears.** Run `~/Applications/NotchPill.app/Contents/MacOS/NotchPill --demo` to see every look. If that works, check that your recorder's bundle id is in `recorderApps`.
- **Bars are flat.** Grant Microphone access, or lower `fullDB` (try `-30`) for a quiet or distant mic.
- **Dictation shows amber, not red.** Grant Accessibility, then set `dictationKeyCodes` to your shortcut's key code.
- **macOS asks for permission again after a rebuild.** Ad-hoc signing changes the app's identity each build. Put `{"signIdentity": "<a certificate in your keychain>"}` in a `local.json` next to `build.ts`.
- **Logs:** `~/Library/Logs/notch-pill.log`. Run with `NOTCH_DEBUG=1` for detail.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Inspired by Mac notch apps like Alcove. Built by [CyberStudent-IC](https://github.com/CyberStudent-IC) with Claude Code.

## License

[MIT](LICENSE)
