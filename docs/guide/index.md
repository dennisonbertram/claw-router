---
title: How to use Claw Router
description: Install Claw Router, add your accounts, see what is left, and keep working when one reaches its limit.
---
Claw Router lives in your Mac's menu bar. It shows what each of your AI accounts has left, and helps you carry on with the next account when one reaches its limit.

## 1. Install it

1. [Download Claw Router](https://github.com/dennisonbertram/claw-router/releases/latest/download/Claw-Router.dmg). You need macOS 26 or later.
2. Open the file and drag **Claw Router** onto **Applications**.
3. Open it from Applications, and click **Scan this Mac**.

## 2. Add your accounts

Claw Router looks for Claude, Codex, Devin, Cursor, Gemini, Grok and OpenCode. Where you are signed in already, click **Add**, or **Add all**.

<picture><source srcset="../assets/app-subscriptions-dark.webp" media="(prefers-color-scheme:dark)"><img src="../assets/app-subscriptions-light.webp" width="1720" height="1344" alt="Setup has found Claude, Codex and Devin subscriptions. Each has an Add button, and there is a button to add all three."></picture>

Have a second subscription for the same tool? Click **Add another** on its card, and sign in in your browser. [More about accounts](accounts.html)

## 3. Choose how it works

<picture><source srcset="../assets/app-options-dark.webp" media="(prefers-color-scheme:dark)"><img src="../assets/app-options-light.webp" width="1720" height="1344" loading="lazy" alt="Four switches: Switch accounts for me, Start with the most room, Open at login, and Add the cr command."></picture>

- **Switch accounts for me** moves your open Claude sessions to an account with room when yours is nearly used up.
- **Start with the most room** starts new Claude sessions on the account that has the most left.
- **Open at login** keeps your limits in the menu bar after a restart.
- **Add the cr command** lets you start your tools from a terminal.

The first two appear once you have two Claude accounts. To change any of these later, click **Add or set up…** in the menu, then **Continue**.

## 4. Use it every day

**See what's left.** Click the number in the menu bar, at the top of your screen. [How to read the menu](menu.html)

**Start working.** Open a terminal, go to your project, and type:

```
cr
```

That starts Claude on an account with room. Use `cr codex` for Codex, or `cr devin` for Devin. [More for the terminal](terminal.html)

**Keep going at a limit.** With **Switch accounts for me** on, open Claude sessions move by themselves. To move them yourself, click **···** next to another Claude account and choose **Use for all open sessions**. [What to do at a limit](limits.html)

> Can't see Claw Router in the menu bar? macOS hides items when the bar is full. Open Claw Router from Applications again to get its window. [More help](help.html)
