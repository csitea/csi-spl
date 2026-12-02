---
id: 2026-12-02-ask-anything-not-at-once
lang: en
type: news
title: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE ... for now"
summary: "Spool-Hub runs AI agents 24/7, but finite boxes and quotas mean work enters a priority queue—with the user in full control."
share_text: "Ask Spool-Hub for anything, anytime—just not all at once. Priority queues, day/night work bands, pauses and load caps keep the end user in full control."
share_long: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE ... for now.\n\n📬 Every post is taken within minutes, sliced into an epic, spec and issue, and queued by discussion priority.\n⚙️ Agents work 24/7 under load targets, weekly vendor quotas, 40-window box limits and jittered reconnects.\n🌙 Refactoring runs overnight (40-60%) so daytime hardware builds and verifies new features fast.\n⏸️ Pause, diss or archive anytime: the end user stays in full control.\n\nRead the full post:"
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub runs AI agents 24/7 so hardware stays busy—keeping the end user in full control of priority, pause, cancellation and releases.

**Discussion loops** (8,000-char prompts, 11 triggers, hourly/daily schedules, 12 runs/hour cap) are live; **Scheduled tasks** have store and fixed actions built, with AI runs, cron and UI planned. Jittered WebSocket lifetimes (4–5 min) and reconnect backoffs spread traffic. Yet demand exceeds finite boxes and quotas, so work queues—for now.

## 1. 📬 From a post to sliced work

The **dispatch lease holder** takes posts (3-minute target, deferred take line after 5 minutes), answers or queues a lane, and owns the thread. The **orchestrator** decides, places/rotates lanes, closes work, and runs production steps harnesses refuse.

Work slices first: **epic**, **git spec**, and **one issue per lane** (none without epic and spec). Each lane completes one small task in its worktree and exits once accepted.

## 2. 🚦 The queue, load and quotas

Queued asks wait by **(1) discussion priority (`1`–`5`, default `3`)**, **(2) class** (`ci`, owner `urgent`/`bypass`, `refactor`, `bug`, `feature`), and **(3) time in line**.

A lane starts when a healthy box is below its **core-load target** (CI-busy boxes take fewer) and **40 agent windows**, and its vendor is under **weekly quota** (90% default; 95% grok/review). Out-of-quota/failing vendors wait or fall back after **2 failed tries**. Helpers follow parent priority (`3, 2, 1, 0, 0`). Priority-1 preemption is specified, not wired.

## 3. 🌙 Night refactoring, fast daytime features

Refactoring and bug fixing never stop, while daytime hardware ships features fast. 24h bands target **20–30% refactor, 20–30% bug, 40–100% feature**. Daytimes (07:00–20:00 `Europe/Berlin`) shift to **10–20% refactor, 15–20% bug, 60%+ feature**, with a weekday hold (08:00–20:00) pausing refactor lanes. Nights (20:00–07:00) flip to **40–60% refactor, 30–40% bug**.

## 4. 🎛️ Pause, diss and archive

**Pause** halts replies, holds queued asks, snapshots dirty work, sets open issues to `onhold` and frees lanes until **Resume**; **diss** cancels dropped issues; **Archive** marks open issues `diss` and frees lanes. Production deploys wait for human GO.

## 5. 👀 Steering the queue from Lanes

In **Monitoring → Lanes** (filterable by `State = Queued`), rows show **Discussion**, **Issues**, **`pos`** (`n/total`) and a **`1`–`5` priority** drop-down, sorted by priority then `pos`. Changing priority re-reads the queue immediately (`"Priority 2 saved; the queue is read again"`), letting you adjust anytime which discussion's issues go first (and with pause/archive, whether they run).

That keeps the user in control all the time: without priority, AI decides what to do—repeatedly maxing orchestrator and dispatcher context windows, burning tokens while nothing happens.

## 🎯 Conclusion

You stay in control - the AI handles the details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
