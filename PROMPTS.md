# Prompts for customizing Notch Pill with Claude

Open this folder in [Claude Code](https://claude.com/claude-code) (`cd notch-pill && claude`) and paste any of these. Claude reads [CLAUDE.md](CLAUDE.md) first, so it already knows the build, the files and the traps.

## Getting good results

- **Say what you want to see, not how to code it.** "A green dot for Superwhisper dictations" works better than "add a case to RecMode".
- **Ask Claude to show you.** End with "then run `--snapshot` and show me the PNG" so you see the result before you install it.
- **Install when you like it.** "Looks good, run `bun build.ts --install`."
- **One change at a time.** Small asks are easier to check and to undo.

## Settings (no code)

```text
Set up Notch Pill for Superwhisper instead of MacWhisper. Find its bundle id and dictation shortcut key code, and update my config.
```

```text
My mic is quiet and the voice bars barely move. Tune silenceDB and fullDB using NOTCH_DEBUG levels while I talk for ten seconds.
```

```text
Turn off the battery and now-playing pills. I only want recording, volume and calendar.
```

```text
Show calendar events 5 minutes before instead of 10, and keep them up until the meeting ends.
```

## Looks

```text
Make the pill 320 points wide and give the voice bars 13 bars instead of 9.
```

```text
Use a frosted-glass background instead of solid black, but keep text readable on light wallpapers.
```

```text
Pick a different color for Google Meet calls in Chrome. Detect Meet by the browser being in a call, and explain how reliable that is.
```

```text
Add a subtle glow around the pill while I'm dictating that pulses with my voice.
```

## Behavior

```text
Only show the pill on the display my mouse is on.
```

```text
Hide everything except recordings while an app is in full screen.
```

```text
After a dictation finishes, show a checkmark for one second before the pill closes.
```

```text
Play a soft sound when a meeting recording starts, but never for dictation.
```

## New activities

```text
Add an activity that shows a timer pill when I start a Pomodoro with a hotkey. Ask me which hotkey.
```

```text
Show my Mac's CPU temperature in the pill when it's over 90 °C. No private frameworks. If that's impossible, tell me why and suggest an alternative.
```

```text
Show a pill when Focus mode turns on or off.
```

```text
Show the name of the Wi-Fi network for three seconds when it changes.
```

## Calendar sources

```text
I use Google Calendar. Write a small script that prints my next 24 hours of events as the JSON Notch Pill expects, using gcalcli, and point my config at it.
```

```text
Hook Notch Pill up to my Outlook calendar through the command option. Ask me what tools I have installed first.
```

## Debugging

```text
The pill doesn't appear when I dictate. Run Notch Pill with NOTCH_DEBUG=1, have me dictate once, and tell me what the log shows and what to change.
```

```text
macOS keeps asking for Microphone permission after every rebuild. Set up local.json with a stable signing identity from my keychain.
```

## Contributing back

```text
I made a change I think others would want. Check it against CLAUDE.md's rules, update the README and the images, and draft a pull request description.
```
