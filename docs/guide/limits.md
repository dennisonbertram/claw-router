---
title: When you reach a limit
description: Move open Claude and Codex sessions to another account, by yourself or automatically, use a reset, and carry on with the other tools.
---
You have three ways to carry on: let Claw Router move your sessions, move them yourself, or start a new session on another account.

## Let sessions move by themselves

1. In the menu, click **Add or set up…**, then **Continue**.
2. Turn on **Switch accounts for me**.

**Claude:** when the account marked **In use** has used 95% of a limit (the menu shows 5% left), its open sessions move to the Claude account with the most room. A notification tells you which one. You do not restart anything, and the conversation carries on where it was.

Claw Router has to be running for this. It checks every five minutes, so a session that uses a lot can still stop first. If that happens, wait for the move and type "continue".

**Codex:** start it with `cr codex`. When its account has used 95%, `cr` waits until Codex has finished its turn and you have not typed for a minute. Then it restarts Codex on the account with the most room, in the same conversation. If you want it to finish what it was doing, type "continue". [Which Codex sessions move](#which-codex-sessions-move)

For each tool you need two subscriptions.

On a Mac without the app, turn it on with `cr config auto-switch on` and `cr menubar install`.

To move earlier, for example at 90% used (10% left), use a terminal:

```
cr config auto-switch-at 90
```

To move Claude only to accounts you choose, use their names from `cr list`:

```
cr config auto-switch-accounts ada@example.com ada@studio.example
```

## Move them yourself

In the menu, click **···** next to a Claude account with room, and choose **Use for all open sessions**. Sessions on the account marked **In use** pick it up within about 30 seconds. If one had already stopped at the limit, type "continue" in it.

In a terminal:

```
cr switch ada@studio.example
```

For Codex, choose **Use for open cr sessions**, or use `cr switch` with the name of a Codex account. Open Codex sessions follow when they have been idle for a minute or two.

## Which sessions move

Only sessions on the account marked **In use** move. That includes every session you start by typing `claude`.

When you start one with `cr`, or with **New session in Terminal**, it runs on the account that was picked. If that is not the account in use, the session stays there. To carry on with it at a limit, close it and type:

```
cr -c
```

`cr` then continues the same conversation on an account with room.

Two more things to know:

- Connectors such as Gmail belong to a Claude account, so they change with it.
- An account that has such sessions of its own open cannot take over until you close them.

## Which Codex sessions move

Those you started with `cr codex` in a terminal, while **Switch accounts for me** was on. Some things to know:

- Text that you typed but did not send is lost when Codex restarts.
- If you use hooks, Codex may ask you to review them the first time it runs on another account.
- A session with a program still running in the background stays where it is.
- `codex exec`, and sessions with `--remote`, `--cloud` or `--worktree`, stay too.

You can also close any Codex session and continue it yourself. If its account is full, `cr` takes one with room:

```
cr codex resume --last
```

## Devin, Cursor, Grok and OpenCode

Close the session, then continue it with `cr`. These tools keep conversations on your Mac, so an account with room finds it too:

```
cr devin -c
```

```
cr cursor --continue
```

```
cr grok -c
```

```
cr opencode -c
```

## Use a reset

Some plans come with resets that clear a limit early.

- **Codex:** when an account has any, **···** shows **Use a limit reset…** and how many are left. Claw Router asks before it uses one.
- **Claude:** choose **Use a reset… (opens Claude)**. A terminal opens; type `y` and press Return. Claude then shows whether you have one.

## When every account is full

Claw Router says so, and starts the account that frees up first. The menu shows the time until each limit resets.
