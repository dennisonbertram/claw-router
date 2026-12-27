---
title: When you reach a limit
description: Move open Claude sessions to another account, by yourself or automatically, use a reset, and carry on with Codex.
---
You have three ways to carry on: let Claw Router move your Claude sessions, move them yourself, or start a new session on another account.

## Let Claude sessions move by themselves

1. In the menu, click **Add or set up…**, then **Continue**.
2. Turn on **Switch accounts for me**.

When the account marked **In use** has used 95% of a limit (the menu shows 5% left), its open sessions move to the Claude account with the most room. A notification tells you which one. You do not restart anything, and the conversation carries on where it was.

You need two Claude subscriptions, and Claw Router has to be running. It checks every five minutes, so a session that uses a lot can still stop first. If that happens, wait for the move and type "continue".

On a Mac without the app, turn it on with `cr config auto-switch on` and `cr menubar install`.

To move earlier, for example at 90% used (10% left), use a terminal:

```
cr config auto-switch-at 90
```

To move only to accounts you choose, use their names from `cr list`:

```
cr config auto-switch-accounts ada@example.com ada@studio.example
```

## Move them yourself

In the menu, click **···** next to a Claude account with room, and choose **Use for all open sessions**. Sessions on the account marked **In use** pick it up within about 30 seconds. If one had already stopped at the limit, type "continue" in it.

In a terminal:

```
cr switch ada@studio.example
```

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

## Codex, Devin and the others

An open conversation stays with the account that started it. Start a new session, and Claw Router picks an account with room:

```
cr codex
```

## Use a reset

Some plans come with resets that clear a limit early.

- **Codex:** when an account has any, **···** shows **Use a limit reset…** and how many are left. Claw Router asks before it uses one.
- **Claude:** choose **Use a reset… (opens Claude)**. A terminal opens; type `y` and press Return. Claude then shows whether you have one.

## When every account is full

Claw Router says so, and starts the account that frees up first. The menu shows the time until each limit resets.
