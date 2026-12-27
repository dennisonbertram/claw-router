---
title: When you reach a limit
description: Move open Claude sessions to another account, by yourself or automatically, use a reset, and carry on with Codex.
---
You have three ways to carry on: let Claw Router move your Claude sessions, move them yourself, or start a new session on another account.

## Let Claude sessions move by themselves

1. In the menu, click **Add or set up…**, then **Continue**.
2. Turn on **Switch accounts for me**.

When the account in use reaches 95% of a limit, your open Claude sessions move to the Claude account with the most room. A notification tells you which one. You do not restart anything, and the conversation carries on where it was.

You need two Claude accounts, and Claw Router has to be running. It checks every five minutes, so a session that uses a lot can still stop first. If that happens, wait for the move and type "continue".

Without the Mac app, turn it on with `cr config auto-switch on` and `cr menubar install`.

To move earlier, for example at 90%, use a terminal:

```
cr config auto-switch-at 90
```

To move only to accounts you choose, use their names from `cr list`:

```
cr config auto-switch-accounts ada@example.com ada@studio.example
```

## Move them yourself

In the menu, click **···** next to a Claude account with room, and choose **Use for all open sessions**. Your sessions pick it up within about 30 seconds. If one had already stopped at the limit, type "continue" in it.

In a terminal:

```
cr switch ada@studio.example
```

Good to know:

- Connectors such as Gmail belong to a Claude account, so they change with it.
- An account with sessions of its own open (started with `cr`, or with **New session in Terminal**) cannot take over until you close those. This keeps them on the account you chose.

## Codex, Devin and the others

An open conversation stays with the account that started it. Start a new session, and Claw Router picks an account with room:

```
cr codex
```

## Use a reset

Some plans come with resets that clear a limit early.

- **Codex:** when an account has any, **···** shows **Use a limit reset…** and how many are left. Claw Router asks before it uses one.
- **Claude:** choose **Use a reset… (opens Claude)**. Claude shows whether you have one.

## When every account is full

Claw Router says so, and starts the account that frees up first. The menu shows the time until each limit resets.
