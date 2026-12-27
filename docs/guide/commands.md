---
title: All commands
description: Every cr command, for starting tools, managing accounts, moving sessions and changing settings.
---
Type these in a terminal. `<name>` is an account from `cr list`. Commands that do not name a tool are about Claude, or about the tool you chose with `cr config provider`. Put `--provider codex` (or another tool) after `cr` for the others.

## Start

| Command | What it does |
|---|---|
| `cr` | Start Claude on the next account |
| `cr codex` | Start Codex. Also `devin`, `cursor`, `gemini`, `antigravity` (or `agy`), `grok`, `opencode` |
| `cr @<name>` | Start this account, with the tool it belongs to |
| `cr -c` | Continue the last Claude conversation here |
| `cr -r <id>` | Continue this Claude conversation |
| `cr codex resume --last` | Continue the last Codex conversation here |
| `cr --watch` | Move this session to another account near the limit. For Codex: `cr --watch codex` |
| `cr --sandbox` | Claude: run in a sandbox |
| `cr -- <options>` | Give everything after `--` to the tool |
{: .commands}

## Projects

| Command | What it does |
|---|---|
| `cr chief` | Open [the chief](chief.html). With `--new`, in a new conversation |
| `cr team` | What each project is doing. `cr team list --all` also shows one-offs that finished earlier |
| `cr team report <project>` | Its latest report. With `--json`, also what the agent says it checked, did not check and assumed, as separate lists |
| `cr team ask <project> "<question>"` | Ask about its work without disturbing it |
| `cr team tell <project> "<message>"` | Send it a message. With `--now`, interrupt it |
| `cr team stop <project>` | Stop its current turn. The conversation and the work so far are kept |
| `cr team open <project>` | Talk to its agent yourself, on this Mac |
| `cr team start <project> --dir <folder> "<task>"` | Start one without the chief. `--mac` or `--cloud` chooses where |
| `cr team remove <project>` | Take it off the list. Its folder stays |
{: .commands}

## Accounts

| Command | What it does |
|---|---|
| `cr list` | Show all accounts |
| `cr login` | Sign in to a Claude account and add it |
| `cr codex login` | The same for Codex. Also `devin`, `cursor`, `antigravity`, `grok`, `opencode` |
| `cr login <name>` | Sign in to an account again |
| `cr logout <name>` | Sign out |
| `cr add <name>` | Sign in and add it under this name |
| `cr add-current` | Add the account you are signed in to already |
| `cr rename <name> <new>` | Give it another name |
| `cr disable <name>` | Pause it. `cr enable <name>` uses it again |
| `cr remove <name>` | Take it out of Claw Router |
| `cr relink --all` | Share your Claude settings, skills and plugins with all accounts again |
{: .commands}

## Limits

| Command | What it does |
|---|---|
| `cr usage` | What each account has left |
| `cr status --refresh` | Read the limits now, and show them with the settings |
| `cr switch <name>` | Move open Claude or Codex sessions to this account. [Which ones](limits.html#which-sessions-move) |
| `cr reset <name>` | Use a limit reset. Claude and Codex. Asks first |
{: .commands}

## Which account comes next

| Command | What it does |
|---|---|
| `cr policy <way>` | `round-robin`, `usage-aware`, `lru` or `random`. [What they do](terminal.html#which-account-comes-next) |
| `cr use <name>` | Always use this account. `cr unuse` ends it |
{: .commands}

## Settings

`cr config` shows them all.

| Command | What it does |
|---|---|
| `cr config provider codex` | What a plain `cr` starts |
| `cr config auto-switch on` | Move Claude sessions on the account in use near the limit |
| `cr config auto-switch-at 95` | At how much used |
| `cr config auto-switch-accounts all` | To which accounts: `all`, or names |
| `cr config exhausted-at 100` | From how much used an account is left out |
| `cr config auto-refresh on` | Read old limits again before a start |
| `cr config ttl 900` | After how many seconds a reading is old |
| `cr config watch-at 90` | `--watch`: at how much used to move |
| `cr config watch-interval 120` | `--watch`: seconds between checks |
| `cr config watch-idle 30` | `--watch`: seconds of quiet before a move |
{: .commands}

The numbers are what you get if you change nothing. Automatic switching is off until you turn it on.

## API keys and other models

| Command | What it does |
|---|---|
| `cr add-api <name>` | Add an Anthropic API key |
| `cr --provider codex add-api <name>` | Add an OpenAI key. Also `cursor`, `gemini`, `grok` |
| `cr rotate <name> on` | Let `cr` pick an API key by itself |
| `cr add-backend <name>` | Add another model service. [How](more.html#claude-code-on-other-models) |
{: .commands}

## Look inside

| Command | What it does |
|---|---|
| `cr doctor` | Check the login of every account |
| `cr scan` | Which tools are here, and where you are signed in (JSON) |
| `cr status --json` | Limits and accounts for your own scripts (JSON) |
| `cr cloud` | Sandboxes of Cloudy Cloud |
| `cr adopt <id> <name>` | Make a Claude conversation available to another account |
| `cr menubar install` | Read limits every five minutes without the Mac app |
| `cr uninstall` | Explain what removing `cr` does, and how to go ahead |
| `cr help` | The short version of this page |
{: .commands}
