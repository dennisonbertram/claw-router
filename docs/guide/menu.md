---
title: Read the menu
description: What every number, color and button in the Claw Router menu means.
---
Click the small logo and percentage in the menu bar, at the top right of your screen. There is one line for each account.

<picture><source srcset="../assets/app-menu-dark.webp" media="(prefers-color-scheme:dark)"><img src="../assets/app-menu-light.webp" width="1300" height="880" alt="The menu with two Claude accounts and one account each for Codex, Devin, Cursor and Grok. Each line has the plan, the email, a bar, and what is left of each limit with the time until it resets. Below them are the sandboxes of Cloudy Cloud."></picture>

## One line, from left to right

| You see | It means |
|---|---|
| `Max 20x` | The plan of this account. |
| `ada@example.com` | The account. If one email has several workspaces, the workspace is next to it. |
| **In use** | The account Claude itself is signed in to. Sessions on it can [move to another account](limits.html#which-sessions-move). |
| The bar | What is left of the first limit on the line. |
| `Week` `71%` `2d 12h` | 71% of the weekly limit is **left**, and it resets in 2 days and 12 hours. |
| `5h` `42%` `1h 16m` | The same for the 5-hour limit. |
| **···** | [What you can do](#what-you-can-do-with-an-account) with this account. |

Every percentage is what you have left, not what you used. Green is more than 30%, amber is 30% or less, and red is 10% or less.

An account can have more than two limits. The menu then shows the two with the least left.

**Gemini and OpenCode** have no plan of their own here, so you only see who is signed in. For Antigravity you see the limits of the Gemini models.

## The number in the menu bar

It is what the Claude account in use has left, on its tightest limit. In the picture above that is 42%. If that account has no reading, it is the first account that has one. The logo shows which tool it is about. With no reading at all, you see a small arrow instead.

## What you can do with an account

Click **···** at the end of its line.

| Choose | What happens |
|---|---|
| **Use for all open sessions** | Claude sessions on the account marked **In use** move to this one within about 30 seconds. |
| **Use for open cr sessions** | Codex sessions you started with `cr codex` move to this account when they are idle. You see it when **Switch accounts for me** is on. |
| **New session in Terminal** | Starts the tool in a terminal window, signed in with this account. |
| **Use a limit reset…** | Uses one of the resets your Codex account has. You are asked first, as it cannot be undone. |
| **Use a reset… (opens Claude)** | Opens a terminal. Type `y` and press Return, and Claude opens on this account, where you can use a reset if it has one. |
| **Pause** | Leaves this account out when Claw Router picks one. It stays signed in. **Use again** brings it back. |
| **Remove from list…** | Takes the account out of Claw Router. Its conversations stay on your Mac. |

You only see what works for that account.

## The buttons at the bottom

- **Add or set up…** opens the setup window, to add accounts or change your options.
- **How to use it** opens this guide.
- The round arrow reads your limits again. Claw Router does this by itself every five minutes.
- The power button quits Claw Router. Your tools keep running, but automatic switching stops.

## Words next to an account

| You see | What to do |
|---|---|
| **Needs sign-in** | Click **Add or set up…**, then **Sign in** next to that account. |
| **Paused** | Nothing, or choose **Use again** under **···**. |
| **Read 20 min. ago** | The last reading is old. Click the round arrow. |

## Cloudy Cloud

If you have [Cloudy Cloud](https://cloudycloud.tech) installed, the menu also lists its sandbox providers and the sandboxes that are running now.
