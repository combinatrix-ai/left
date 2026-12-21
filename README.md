# Left

The dashboard for tokenmaxxing. Left is a macOS menu bar app for people who pay for Claude, Codex and Antigravity. It shows which plan is about to reset with quota you have not used, so you use that one next.

[Download for macOS](https://github.com/combinatrix-ai/left/releases/latest/download/Left.dmg) · [left.combinatrix.ai](https://left.combinatrix.ai/)

![The Left dropdown with three plans](docs/images/menu.png)

## What it shows

- **Menu bar**: the one plan to use next, how much of it is left, and how long until it resets. Two other looks, Numbers and Bars, show every plan.
- **Dropdown**: every plan on one row. The tick marks where an even pace would be. Yellow is quota past the tick, which you lose at the reset. Orange means the reset is close.
- **Graph**: this week's use of each plan against an even pace.
- **Notifications**: a plan runs low, or a window resets.

Low quota is never coloured. Left colours what is going unused.

## Requirements

- macOS 14 or later, Apple silicon or Intel.
- The vendor's own tool, signed in: `claude` for Claude, `codex` for Codex, `agy` for Antigravity.

## Install

1. Open `Left.dmg` and drag Left to Applications.
2. Open Left. It finds the accounts already signed in on this Mac: `~/.claude`, `~/.claude-*`, `~/.codex`, `~/.codex-*` and Antigravity.
3. To add an account it did not find, open Settings, choose Accounts, and press +.

Left has no sign-in of its own. It asks each vendor's tool for the numbers, and reads no credential file.

Left updates itself. Settings, General has **Check for Updates…** and a switch for automatic checks.

## The `left` command

The app carries a command-line tool. Settings, General, **left command** puts it on your PATH.

```
left              one line with the plans in the menu bar
left -v           every window, reset times and pace
left --json       the raw readings
left accounts     the accounts Left knows
left graph        this week and month as a text chart
```

`left --help` lists the rest.

## What Left stores and sends

- Settings: `~/.config/left/config.json`.
- Readings, kept so the graph has a history: `~/Library/Application Support/left/`.
- The latest reading, reused for 60 seconds: `~/.cache/left/`.
- Left sends nothing about you or your usage. Its one network request of its own is the update check, which fetches a file from GitHub. The vendor tools it runs talk to their own services as they always do.

To remove Left, quit it, delete the app, and delete `~/.config/left`, `~/Library/Application Support/left` and `~/.cache/left`.

## Build from source

```
brew install xcodegen
swift test
scripts/build-app.sh      # build/Left.app
build/Left.app/Contents/MacOS/Left --demo-mode
```

`--demo-mode` runs on made-up accounts and touches no real file. Every screenshot here was taken that way.

## Licence

MIT. Provider logos are from Lobe Icons; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
