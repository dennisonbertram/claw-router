# Claw Router — menu-bar plugin

A [SwiftBar](https://github.com/swiftbar/SwiftBar) / [xbar](https://xbarapp.com) plugin that shows how much is left on your Claude, Codex and Devin accounts, in one menu-bar item with each service's logo. It reads the cached snapshot from `cr --provider <service> status --json`.

```
[Claude] 66%  [Codex] 100%  [Devin] 61%
─────────────────────────────────────
Claude ▶  policy, pin account
◆ Ultra  work  you@work.com
  5h   ████░░░░░░ 42% · 1h17m
  7d   █████████░ 88%
─────────────────────────────────────
Codex ▶  policy, pin account
◆ Pro 500  home  you@home.com
  7d   ██████░░░░ 63% · 4d15h
  resets available: 0
─────────────────────────────────────
Devin
◆ Max  devin  you@home.com
  7d   ██████░░░░ 61% · 2d09h
  extra usage left: $20
─────────────────────────────────────
Refresh now
Open Claw Router ↗
```

## Requirements

- macOS (notifications via `osascript`; date parsing via `python3`)
- [SwiftBar](https://github.com/swiftbar/SwiftBar) — `brew install swiftbar` — or [xbar](https://xbarapp.com)
- `jq` — `brew install jq`
- `cr` on PATH (install: see the [Claw Router README](../README.md))
- The selected provider CLI: `claude` for Claude dashboards or `codex` for Codex dashboards

## Install

1. Copy or symlink the plugin into your SwiftBar Plugins folder:

   ```sh
   # symlink (stays in sync with updates)
   ln -s "$(pwd)/menubar/clawrouter.30s.sh" ~/Library/Application\ Support/SwiftBar/Plugins/

   # or copy
   cp menubar/clawrouter.30s.sh ~/Library/Application\ Support/SwiftBar/Plugins/
   ```

2. Ensure the file is executable: `chmod +x clawrouter.30s.sh`

3. Start the background refresh agent (see below).

4. In SwiftBar, click Refresh All (or wait for the next tick).

The `.30s.` in the filename controls how often SwiftBar re-renders the menu.
Rename to `.1m.` for 60 seconds, `.5m.` for 5 minutes, etc. The agent
controls how often the *usage data* is polled — these are independent.

## Background refresh agent (required for live data)

The plugin itself **never** performs a live refresh. Instead, a lightweight
launchd LaunchAgent polls every Claude and Codex account on a schedule and writes the
result to the cache. The plugin reads only that cache: instant, no prompts, no
network. Claude refresh may require one-time Keychain authorization. Codex
refresh uses Codex's official interface; Claw Router never reads Codex
credentials.

After installing the plugin, start the agent:

```sh
cr menubar install           # installs + loads the agent (polls every 5 min)
cr menubar install 120       # custom interval: poll every 2 minutes

# Custom data directory (set CR_HOME in SwiftBar Plugin Settings too)
CR_HOME=/path/to/data cr menubar install
```

Or call the script directly:

```sh
bash menubar/agent.sh install
bash menubar/agent.sh install 120
```

### Claude Keychain authorization

The first agent run may show an authorization dialog for
each Claude account's Keychain credential. **Click "Always Allow"** so scheduled
refreshes can run without prompts. This step does not apply to Codex accounts.

Why does this happen? Claude Code stores your OAuth credentials in your macOS
Keychain, keyed by config directory. The launchd agent is a separate process
from the terminal that logged in, so macOS asks for explicit permission. Once
you click "Always Allow", launchd is authorized forever and polls silently in
the background.

### Managing the agent

```sh
cr menubar status      # print agent state, interval, and last log lines
cr menubar refresh     # trigger an immediate poll (alias: kick)
cr menubar uninstall   # stop and remove the agent
```

The agent log is at `~/.claw-router/logs/refresh-agent.log`. The agent polls
with `cr status --refresh --all --quiet`, so the log only captures errors and stays
small — reinstall with `cr menubar install` if your plist predates `--all`.

## How the menu bar works

- **The plugin never polls.** It reads the selected provider's cached status JSON on every SwiftBar tick.
- **"Refresh now"** nudges the already-authorized agent to poll immediately — no new Keychain prompts — and waits (up to ~15 s) for the fresh snapshot to land before the menu redraws, so you see the new reading rather than the pre-kick cache.
- **When the agent is not installed**, the "Refresh now" item becomes "Enable background refresh…" which opens a terminal to run `cr menubar install` so you can click "Always Allow" interactively.
- **Stale-data hint:** if an in-rotation account has stale usage windows and the agent is not running, a `⚠ Usage is stale` line appears at the top of the dropdown. Accounts with no usage data do not create a false stale warning.

## Configuration

Set environment variables via SwiftBar's Plugin Settings (right-click the icon → Plugin Settings):

| Variable | Default | Purpose |
|---|---|---|
| `CLAWROUTER_CR` | `cr` | Absolute path to the `cr` binary — needed when `cr` is not on SwiftBar's PATH |
| `CLAWROUTER_JQ` | `jq` | Absolute path to `jq` |
| `CLAWROUTER_PROVIDER` | `all` | What to show: `all` in one menu, or only `claude`, `codex` or `devin` |
| `CR_HOME` | `~/.claw-router` (or an existing `~/.claude-router`) | Data directory; the agent uses the one set when it was installed |
| `CLAWROUTER_NOTIFY` | `1` | Set to `0` or `false` to disable exhaustion notifications |

One LaunchAgent refreshes every service, so changing `CLAWROUTER_PROVIDER`
needs no reinstall. After changing `CR_HOME`, run `cr menubar install` again.

To find the absolute path of `cr`: `command -v cr`

## What it shows

- **Menu-bar title**: each service's logo with the headroom of its best available account. An account's headroom is the lowest `leftPct` across its windows; the title shows the highest headroom among in-rotation accounts that are not exhausted, or 0% when all are exhausted. With a pinned account, it shows that account's headroom. In the menu, bars are green at 50% or more left, yellow at 20% or more, and red below that. An account with nothing left, or one that needs a login, is red.
- **Per-account rows**: provider-labeled, in-rotation accounts first, then non-rotating (labeled `explicit-only`, or `paused` when disabled). An account whose login has expired is marked `needs login`. Each account with usage data shows a 10-cell Unicode bar per window with a compact reset countdown (`1h17m`, `3d04h`, etc.); no-data and API-key accounts degrade to `no usage data`.
- **Policy, next pick and pin**: in the submenu of each service's heading. Devin has one login, so it has none.
- **Actions**: Refresh now (or Enable background refresh), set policy, pin an account, or open the project site.
- **Notifications**: a one-shot macOS notification fires when an in-rotation account first crosses the exhaustion threshold. It clears when usage drops back.

## Troubleshooting

**Blank menu or `🦞 ⚠`**: `cr` or `jq` is not on SwiftBar's PATH. Set `CLAWROUTER_CR` to the absolute path via Plugin Settings. Find it with `command -v cr` in a terminal.

**`🦞 —`, or a service is missing**: No accounts or no cached usage yet. Start the agent (`cr menubar install`) or prime the selected provider manually: `cr --provider claude status --refresh` for Claude, `cr --provider codex status --refresh` for Codex, `cr --provider devin status --refresh` for Devin (after `devin auth login`).

**Usage is always stale / numbers don't update**: Confirm the background agent is running with `cr menubar status`, then reinstall it if needed. For Claude, repeated Keychain dialogs mean "Always Allow" was not granted.

**Notifications keep firing**: Check that your `exhaustedAtPct` threshold (`cr config exhausted-at`) is set appropriately. Notifications fire once per crossing; they silence when usage drops below the threshold.

## Security

The plugin only calls `cr --provider <claude|codex|devin> status --json` and `jq`. It never reads credential files or touches your Keychain directly. The Claude background refresh uses the existing Claude usage path and may require Keychain authorization; the Codex path delegates to the official Codex interface, and Claw Router never reads Codex credentials. For Devin the background refresh sends the Devin CLI's own token to the server named in its credentials file, and nowhere else.
