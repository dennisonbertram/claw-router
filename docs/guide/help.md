---
title: Fix a problem
description: Claw Router is not in the menu bar, an account needs sign-in, the cr command is not found, and other fixes.
---
Find what you see below. If it is not here, [tell us on GitHub](https://github.com/dennisonbertram/claw-router/issues).

## Claw Router is not in the menu bar

macOS hides items when the menu bar is full, often behind the notch. Open **Claw Router** from Applications again to get its window. If nothing appears, it was not running: it is now, so open it once more. To make room in the menu bar, quit an app you do not need there.

If it is gone after a restart, turn on **Open at login** in the setup window.

## An account shows "Needs sign-in"

Click **Add or set up…** in the menu, then **Sign in** next to that account. In a terminal, use `cr login` and its name.

## The wrong account was added

Your browser was still signed in to another account. Click **Add another**, and use **Copy link** to open the sign-in page in a private window.

## "Already in your list"

You signed in to an account that Claw Router has. To add a different one, change accounts on the tool's site first, then try again.

## The terminal does not know `cr` {#the-terminal-does-not-know-cr}

1. In the setup window, check that **Add the cr command** is on.
2. Open a new terminal window and try again.
3. Still nothing? Add its folder to your terminal, then open a new window:

```
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
```

## A switch is grey

**Open at login** and **Add the cr command** need Claw Router to be in your Applications folder. Quit it, drag it there, and open it from there. **Add the cr command** is also grey once it is on.

## Switch accounts for me is not there

It appears once you have two Codex subscriptions in the list, or two Claude subscriptions with one of them marked **In use**. If none is, type `claude` in a terminal and sign in there.

## My sessions did not move at the limit

- Claw Router has to be running for Claude. If you quit it, automatic switching stops.
- The other account needs room, and a working login.
- For Claude, the other account cannot have sessions of its own open. Close those first.
- It checks every five minutes. If a session stopped before that, wait a moment and type "continue".
- Only Claude sessions on the account marked **In use** move. [Which sessions move](limits.html#which-sessions-move)
- Codex sessions move if you started them with `cr codex`. [Which ones](limits.html#which-codex-sessions-move)
- For the other tools, close the session and continue it. [What works with each tool](accounts.html#what-works-with-each-tool)

## The numbers look old

Click the round arrow in the menu. If an account keeps showing an old reading, check its login:

```
cr doctor
```

## My Mac asks for access to a password

The tools keep their logins in your Mac's keychain, and Claw Router needs the Claude one to read your limits. Choose **Always Allow**, so you are asked only once.

## Update Claw Router

[Download the newest version](https://github.com/dennisonbertram/claw-router/releases/latest/download/Claw-Router.dmg), quit Claw Router, and drag the new one onto Applications. Your accounts stay.

## Remove Claw Router

First run this in a terminal, also if you never used `cr`. It moves your Claude conversations back to where Claude looks for them, and removes the `cr` command:

```
cd "/Applications/Claw Router.app/Contents/Resources"
./claw-router/cr uninstall --yes
```

Then quit Claw Router, and move it from Applications to the Trash.

Claude stays signed in to the account that was marked **In use**. Your logins for Codex and the other tools stay too.
