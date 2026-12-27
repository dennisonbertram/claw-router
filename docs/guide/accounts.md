---
title: Your accounts
description: Add a second subscription, sign in again, pause or remove an account, and see what works with each tool.
---
Add every subscription you pay for, also several for the same tool. Each one keeps its own login and its own limits.

## Add another account

1. In the menu, click **Add or set up…**.
2. On the card of the tool, click **Add another**.
3. Your browser may still be signed in to the first account. Click **Open claude.ai** (or the site of your tool) and change to the other account there.
4. Click **Continue** and sign in. The window carries on by itself.

OpenCode signs in in a terminal window instead. Cursor and Gemini keep one login each, so they have no **Add another**: [add an API key](more.html#api-keys-for-cursor-gemini-and-grok).

<picture><source srcset="../assets/app-added-dark.webp" media="(prefers-color-scheme:dark)"><img src="../assets/app-added-light.webp" width="1720" height="1344" alt="Setup with four accounts ready. The cards of Claude, Codex and Devin each list their accounts and have an Add another button."></picture>

> **Easier with a private window:** when the app is waiting for your browser, click **Copy link** and paste it in a private window. You can sign in there without signing out anywhere else.

In a terminal, these do the same:

```
cr login
```

```
cr codex login
```

## One email, several workspaces

A ChatGPT login can have a personal plan and team workspaces, each with its own limits. Claw Router keeps them apart. Add Codex once for each workspace, and choose the workspace on the sign-in page.

## Sign in again

Logins run out now and then. The account then shows **Needs sign-in**, and Claw Router leaves it out until you are back. Click **Add or set up…**, then **Sign in** next to it.

> For Claude, do not type `/login` in an open session to change accounts. That signs the other account out of your open sessions. Choose **Use for all open sessions** in the menu, and both stay signed in.

## Pause or remove an account

Click **···** next to it in the menu.

- **Pause** keeps the login, but Claw Router no longer picks this account.
- **Remove from list…** takes it out of Claw Router. Its conversations stay on your Mac.

## What works with each tool

| Tool | Shows what's left | Several accounts | Open sessions can move |
|---|---|---|---|
| Claude | Yes | Yes | Yes |
| Codex | Yes | Yes | No |
| Devin | Yes | Yes | No |
| Cursor | No | With an API key | No |
| Gemini | No | With an API key | No |
| Grok | No | Yes | No |
| OpenCode | No | Yes | No |

"No" under *Shows what's left* means the tool does not report it.

## Where your logins are

On your Mac, where each tool keeps them. Claw Router has no server and no account of its own. You sign in on the tool's own page, and your limits are read straight from the service they belong to.
