<p align="center">
  <img src="docs/images/readme-hero.svg" width="880" alt="A receipt that reads Leave nothing left, beside Left's menu bar title and its dropdown with three plans">
</p>

<h1 align="center">Left</h1>

<p align="center">
  A macOS menu bar app for people who pay for Claude, Codex and Antigravity.<br>
  It shows which plan is about to reset with quota you have not used, so you use that one next.
</p>

<p align="center">
  <a href="https://github.com/combinatrix-ai/left/releases/latest/download/Left.dmg"><img src="docs/images/readme-download.svg" width="280" alt="Get it for macOS"></a>
</p>

<p align="center">
  <sub>macOS 14 or later · Apple silicon and Intel · free and open source · <a href="https://left.combinatrix.ai/">left.combinatrix.ai</a></sub>
</p>

## How to read it

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-bar-dark.svg">
    <img src="docs/images/readme-bar-light.svg" width="840" alt="One bar. The filled part is the quota left. A tick marks where an even pace would be. The part past the tick is yellow: it goes unused and is lost when the plan resets. Orange means the reset is close. Running low gets no colour.">
  </picture>
</p>

Low quota is never coloured. Left colours what is going unused.

The Graph window draws the same week as lines: each plan's use so far, against an even pace.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-graph-dark.svg">
    <img src="docs/images/readme-graph-light.svg" width="840" alt="A chart of one week, from start to reset. A dashed diagonal is the even pace. Codex, Claude and Antigravity each have a line of their use so far, all under it. Codex is at 47% with the week nearly over: 41% is going unused.">
  </picture>
</p>

## What it shows

<table>
  <tr><th align="left">Menu bar</th><td>The one plan to use next, how much of it is left, and how long until it resets. Two other looks, Numbers and Bars, show every plan.</td></tr>
  <tr><th align="left">Dropdown</th><td>Every plan on one row, with the bar above.</td></tr>
  <tr><th align="left">Graph</th><td>This week's use of each plan against an even pace.</td></tr>
  <tr><th align="left">Notifications</th><td>A plan runs low, or a window resets.</td></tr>
</table>

## Install

1. [Download `Left.dmg`](https://github.com/combinatrix-ai/left/releases/latest/download/Left.dmg), open it and drag Left to Applications.
2. Open Left. It finds the accounts already signed in on this Mac: `~/.claude`, `~/.claude-*`, `~/.codex`, `~/.codex-*` and Antigravity.
3. To add an account it did not find, open Settings, choose Accounts, and press +.

Left needs macOS 14 or later and each vendor's own tool, signed in: `claude` for Claude, `codex` for Codex, `agy` for Antigravity.

Left updates itself. Settings, General has **Check for Updates…** and a switch for automatic checks.

## Privacy

<table>
  <tr><th align="left">Sign-in</th><td>None. Left asks each vendor's tool for the numbers.</td></tr>
  <tr><th align="left">Credentials read</th><td>0</td></tr>
  <tr><th align="left">Data leaving your Mac</th><td>0. The one request Left makes itself is the update check, which fetches a file from GitHub.</td></tr>
</table>

The vendor tools Left runs talk to their own services as they always do.

<details>
<summary>Where Left keeps its files, and how to remove it</summary>

- Settings: `~/.config/left/config.json`.
- Readings, kept so the graph has a history: `~/Library/Application Support/left/`.
- The latest reading, reused for 60 seconds: `~/.cache/left/`.

To remove Left, quit it, delete the app, and delete `~/.config/left`, `~/Library/Application Support/left` and `~/.cache/left`.

</details>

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

<details>
<summary>Build from source</summary>

```
brew install xcodegen
swift test
scripts/build-app.sh      # build/Left.app
build/Left.app/Contents/MacOS/Left --demo-mode
```

`--demo-mode` runs on made-up accounts and touches no real file.

`scripts/readme-images.py` draws the pictures in this README, with the numbers of the demo accounts.

</details>

## Licence

MIT. Provider logos are from Lobe Icons; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
