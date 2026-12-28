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

## Auto Ask

Auto Ask lets Left send messages from your accounts, so quota stops going to waste while you are away. It is off until you turn it on.

**It starts your 5h windows early.** A 5h window only starts counting at your first message. If you start at 9:00 and run out at 11:00, you wait until 14:00. With Auto Ask, Left sends a short "hi" while your Mac is awake and the window is not running, so the reset comes sooner.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/readme-auto-ask-dark.svg">
    <img src="docs/images/readme-auto-ask-light.svg" width="840" alt="Two timelines from 7:00 to 15:00. Without Auto Ask the window starts at 9:00, you run out at 11:00 and wait three hours. With Auto Ask Left says hi at 7:00, the window resets at 12:00 and you wait one hour.">
  </picture>
</p>

**It runs the prompts you queue.** Add work you would like done with quota you are not using. Left runs each prompt in its folder, on the account you chose or on any account with quota to spare.

```
left ask "Review the open PRs and list what blocks each one"
left ask --repeat "Pick one TODO in the code and open a PR for it"
git diff | left ask "Review this diff"
```

A prompt runs once, or with `--repeat` goes back to the end of the queue after each run. `left queue` lists what is waiting, and `left queue log` shows what was sent and what came back.

<p align="center">
  <img src="docs/images/readme-auto-ask-settings.png" width="620" alt="The Auto Ask tab in Settings: a switch, the schedule of rules, the queue of prompts and the history of what was sent.">
</p>

### Turn it on

1. Open Settings and choose **Auto Ask**.
2. Turn on the switch and confirm. Left asks once.
3. Left now starts idle 5h windows. To change when it sends, from which account, and what, edit the rules under **Schedule**.

### Before you turn it on

**Use at your own risk.** Every message uses quota, and your plan's terms may not allow automated use.

<table>
  <tr><th align="left">Who can turn it on</th><td>Only the Settings window. The <code>left</code> command queues prompts but never switches Auto Ask on.</td></tr>
  <tr><th align="left">When it sends</th><td>Left checks every 10 minutes while your Mac is awake. It never wakes your Mac.</td></tr>
  <tr><th align="left">How much</th><td>At most 12 messages per account per day.</td></tr>
  <tr><th align="left">What a prompt can do</th><td>Queued prompts run in the tool's auto mode, so they can edit files and run commands in their folder.</td></tr>
  <tr><th align="left">Your history</th><td>A "hi" leaves no conversation, except on Antigravity, which cannot send without saving one. A queued prompt is saved as a normal conversation.</td></tr>
  <tr><th align="left">Antigravity</th><td>Only the Gemini window is started early. The Claude and GPT window is small, and a "hi" would take a real share of it.</td></tr>
  <tr><th align="left">Record</th><td>Left keeps a log of what it sent for 7 days.</td></tr>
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
  <tr><th align="left">Credentials kept</th><td>0</td></tr>
  <tr><th align="left">Data leaving your Mac</th><td>0. The one request Left makes itself is the update check, which fetches a file from GitHub.</td></tr>
</table>

The vendor tools Left runs talk to their own services as they always do.

To show your current Claude plan, Left also opens Claude Code's `.claude.json`, or `.config.json` in older setups. That file can hold other settings, including keys you gave to MCP servers. Left keeps only the plan name.

**Auto Ask is the exception, and it is off until you turn it on.** Reading numbers sends nothing. With [Auto Ask](#auto-ask) on, Left sends messages from your accounts through the vendor tools.

<details>
<summary>Where Left keeps its files, and how to remove it</summary>

- Settings: `~/.config/left/config.json`.
- Readings, kept for 90 days so the graph has a history, and plan changes: `~/Library/Application Support/left/`.
- The latest reading, reused for 60 seconds: `~/.cache/left/`.
- Auto Ask's queue, log and state: `~/Library/Application Support/left/asks/`.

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
left ask "..."    queue a prompt for Auto Ask
left queue        the queued prompts
```

`left ask [--repeat] [--account <key|id>] [--dir <path>] "<prompt>"` adds a prompt to the queue, to run once or repeat forever, in `--dir` (default: the current folder), on one account or any. Piped input is appended to the prompt, as in `git diff | left ask "Review this diff"`. `left queue rm <N>`, `left queue clear` and `left queue log [N]` edit the queue and show what was sent. Only the running app sends anything, and only when Auto Ask is on in Settings.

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
