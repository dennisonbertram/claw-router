---
title: Use it in the terminal
description: Start Claude, Codex, Devin and other tools with cr, on an account that has room.
---
Type `cr claude` where you would type `claude`. It picks an account with room and starts Claude as usual. `cr` alone opens [the chief](chief.html), who runs projects for you.

## Get the command

In the menu, click **Add or set up…**, then **Continue**, and turn on **Add the cr command**. Open a new terminal window and check it:

```
cr list
```

If your terminal says `command not found`, see [Fix a problem](help.html#the-terminal-does-not-know-cr).

**Without the app**, for example on Linux, you need `git` and `jq`. Limits, accounts and `cr` work there; the menu and automatic switching need a Mac.

```
git clone https://github.com/dennisonbertram/claw-router.git
cd claw-router
./install.sh
```

## Start a tool

| Type | It starts |
|---|---|
| `cr` | [The chief](chief.html) |
| `cr claude` | Claude |
| `cr codex` | Codex |
| `cr devin` | Devin |
| `cr cursor`, `cr gemini`, `cr antigravity`, `cr grok`, `cr opencode` | That tool |

Everything you add goes to the tool, so the options you know still work:

```
cr -p "explain this repo"
```

```
cr codex exec "run the tests"
```

Before the tool starts, one line tells you which account it uses.

## Choose the account yourself

Put `@` and its name first. `cr list` shows the names.

```
cr @ada@studio.example
```

Long names? Give the account a short one:

```
cr rename ada@studio.example studio
```

To use one account for a whole project, set it in the project's `.envrc`, if you use direnv, or in your shell:

```
export CR_ACCOUNT=studio
```

## Continue a conversation

```
cr -c
```

This continues your last Claude conversation in this project, on the account that has it. If that account is full, `cr` continues it on another one. For Codex, `cr codex resume --last` does the same.

## Which account comes next

By default, `cr` takes turns between your accounts. It leaves out accounts that are full, paused or signed out. To change that:

| Type | What it does |
|---|---|
| `cr policy usage-aware` | Picks the account with the most left. The same as **Start with the most room**. |
| `cr policy round-robin` | Takes turns. |
| `cr policy lru` | Picks the one you used longest ago. |
| `cr policy random` | Picks any. |
| `cr use studio` | Always this one. `cr unuse` ends it. |

These are about Claude. For Codex, put `--provider codex` after `cr`: `cr --provider codex policy usage-aware`.

## See what's left

```
cr usage
```

Or `cr --provider codex usage` for Codex.

## Make another tool the first one

Want `cr` alone to start a normal Claude session instead of the chief?

```
cr config plain session
```

Mostly use Codex? Then let a plain `cr` start it:

```
cr config provider codex
```

You then start Claude with `cr claude`. Commands such as `cr usage` and `cr policy` are then about Codex too; for Claude, use `cr --provider claude usage`.
