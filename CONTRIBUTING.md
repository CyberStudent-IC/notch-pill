# Contributing

Thanks for helping. Issues and pull requests are both welcome.

## Reporting a bug

Open an issue with your macOS version, your Mac model (notch or not, how many displays), the recorder app you use, and the relevant lines from `~/Library/Logs/notch-pill.log` after running with `NOTCH_DEBUG=1`. Remove anything personal (names, calendar titles) before you paste.

## Pull requests

1. Fork, branch, and keep the change focused on one thing.
2. Follow the rules in [CLAUDE.md](CLAUDE.md): new settings get a default and a tolerant decode line, permissions get their usage string first, no private frameworks, no network calls.
3. `bun build.ts` compiles cleanly, and `--demo` shows your change.
4. If anything visual changed, run `bun docs/make-images.ts` and commit the new images.
5. Describe what you changed and how you checked it.

Using Claude Code is encouraged; [PROMPTS.md](PROMPTS.md) ends with a prompt that preps a PR for you.

## Scope

Good fits: support for more recorder or call apps, new activities that fit a glanceable pill, accessibility, multi-display behavior, and bug fixes. Out of scope: anything that needs private APIs, network access, or makes the pill take clicks by default.
