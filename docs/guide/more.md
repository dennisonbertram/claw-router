---
title: API keys and other models
description: Run Claude Code with an API key or on DeepSeek and Boundless models, and run it in a sandbox.
---
These work in the terminal. If you only use subscriptions, you do not need this page.

## Anthropic API key

An API key is billed for what you use. So `cr` never picks it by itself: you name it.

```
cr add-api work-key
```

It asks for the key, and hides it as you type. Then:

```
cr @work-key
```

To let `cr` pick it like any other account, run `cr rotate work-key on`.

## OpenAI API key, for Codex

```
cr --provider codex add-api openai-key
```

Start it with `cr @openai-key`.

## API keys for Cursor, Gemini and Grok

Gemini keeps one login, so more accounts use a key. Cursor and Grok can use one too:

```
cr --provider cursor add-api work
```

Start it with `cr @work`. For Gemini, first run `gemini`, type `/auth` and choose the API key.

## Claude Code on other models

[Boundless](https://www.boundless.network/) is built in. Make a key [on its site](https://inference.boundless.network/settings/api-keys), then:

```
cr add-backend boundless
```

```
cr @boundless
```

`cr usage boundless` shows what is left of your balance. To add DeepSeek:

```
cr add-backend deepseek
```

For any other service that speaks Anthropic's format, add its address and model:

```
cr add-backend mymodel --base-url https://host/anthropic --model model-name
```

`cr` never picks one of these by itself.

## Run Claude in a sandbox

```
cr --sandbox
```

This keeps Claude inside your project. It uses [cco](https://github.com/nikvdp/cco), and tells you how to install it if you do not have it. Codex has a sandbox of its own: `cr codex --sandbox workspace-write`.

## Move one session when it is idle

**Switch accounts for me** is the simpler way. If you want only one session to move, start it like this:

```
cr --watch
```

```
cr --watch codex
```

At 90%, `cr` waits until Claude or Codex has finished its turn, then restarts it on another account in the same conversation. Text you typed but did not send is lost.
