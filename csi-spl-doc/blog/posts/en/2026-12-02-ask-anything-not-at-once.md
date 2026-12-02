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
Spool-Hub runs AI agents 24/7 so hardware stays busy—with the end user in full control of every priority, pause, cancellation and production release.

**Discussion loops** (prompts up to 8,000 characters on 11 triggers, including hourly and daily schedules, capped at 12 runs/hour) run live, while workspace-wide **Scheduled tasks** have their store and fixed actions built—with AI runs, cron triggers and UI planned. Under the hood, jittered WebSocket lifetimes (4–5 minutes) and reconnect backoffs keep boxes from hitting the hub together. Still, users want more than finite boxes and quotas can handle at once, so work enters an ordered queue—for now.

## 1. 📬 From a post to sliced work

When someone posts in a discussion, the active **dispatch lease holder** takes it—aiming to answer within 3 minutes, or posting a deferred take line after 5 minutes—answers or queues a lane, and owns that thread. The **orchestrator** decides, places and rotates lanes, closes finished work, and runs production steps lane harnesses refuse.

Real work is sliced first: an **epic**, a **git spec**, and **one issue per lane** (no issue is filed without an epic and a spec). Each lane does one small task in its own git worktree and exits once verified and accepted.

## 2. 🚦 The queue, load and quotas

Queued asks wait by **(1) discussion priority (`1`–`5`, default `3`)**, **(2) class** (`ci` fixes, owner-flagged `urgent` bugs or `bypass` features, then `refactor`, `bug`, `feature`), and **(3) time in line**.

A lane launches only when a healthy box is under its **core-load target** (CI-busy boxes take fewer lanes) and below **40 agent windows**, and the kind's vendor is under its **weekly quota** (90% default; 95% for grok and review seats). Out-of-quota or failing vendors wait or hand off to a backup after **2 failed tries**. Helpers follow their parent's priority (`3, 2, 1, 0, 0`). Priority-1 preemption is specified, not yet wired.

## 3. 🌙 Night refactoring, fast daytime features

Refactoring and bug fixing never stop, while daytime capacity ships features fast. Over 24 hours, bands target **20–30% refactor, 20–30% bug, 40–100% feature**. By day (07:00–20:00 `Europe/Berlin`), bands shift to **10–20% refactor, 15–20% bug, 60%+ feature**, and a weekday hold (08:00–20:00) pauses refactor lanes. By night (20:00–07:00), bands flip to **40–60% refactor, 30–40% bug**.

## 4. 🎛️ Pause, diss and archive

The user stays in control: **Pause** halts agent replies, holds queued asks, snapshots dirty work, sets open task issues to `onhold` and frees lanes until **Resume**; **diss** cancels dropped issues; **Archive** marks open issues `diss` and frees bound lanes. Production deploys wait for an explicit human GO.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
