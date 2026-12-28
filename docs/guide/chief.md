---
title: Work with the chief
description: Talk to one agent that runs all your projects through other agents, on your Mac or in the cloud.
---
Type `cr chief`, and you talk to the chief. Say what you want in your own words:

> Build a small web app where my customers can book a time. And find out why the tests of my shop fail.

The chief starts an agent for each project and tells you when one is done, has a question, or is stuck. You can ask for anything else in the meantime, and start as many projects as you like.

## Why it stays on track

The chief cannot read or change files. It can only start agents, send them messages, and read their short reports. So its conversation holds your projects, never the details of the work. When it needs to know more, another agent reads the project's record and answers in a few sentences.

Every project has one agent with its own long conversation. Come back a week later with "make the booking page blue", and the same project goes on.

## Where the work happens

- **In the cloud**, when the project is on GitHub and [Cloudy Cloud](https://cloudycloud.tech) is set up. The agent starts from your last commit and puts its work on a new branch. Each turn gets its own machine, which is deleted once the work is on that branch, also when you stop it halfway.
- **On your Mac** for everything else. The agent uses the Claude account that has room, and moves to another one at a limit.

If a cloud agent cannot start, the same work runs on your Mac, and the report says why. To choose yourself, say so: "do this one on my Mac".

Agents work in Claude's auto mode: they do not stop for every permission, and Claude checks each action for risk first. What it refuses comes back to you in the report.

## See what is going on

Ask the chief "how are my projects?", look at the menu, or type:

```
cr team
```

What needs you comes first. One-off tasks that finished more than a day ago are only named; `cr team list --all` shows them again, with links to what they made.

The chief is open once. If you type `cr chief` while it is open, its window comes to the front. Where `cr` cannot do that, it closes the chief there and goes on with the same conversation here.

You can close the chief. The agents go on, and your Mac shows a notification when one finishes. They stop when the Mac restarts; the chief then tells you, and can let them continue.

To talk to an agent on your Mac yourself, wait until it has finished its turn and type:

```
cr team open booking-app
```
