---
id: 2026-12-02-ask-anything-not-at-once
lang: en
type: news
title: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE ... for now"
summary: "Spool-Hub runs AI agents 24/7, but finite boxes and quotas mean work enters a priority queue—with the user in full control."
share_text: "Ask Spool-Hub for anything, anytime—just not all at once. Priority queues, daily workspace load allocation, day/night bands and pauses keep you in full control."
share_long: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE ... for now.\n\n📬 Every post is taken within minutes, sliced into an epic, spec and issue, and queued by discussion priority.\n⚙️ Agents work 24/7 under load targets, daily per-workspace load allocation, weekly vendor quotas, 40-window box limits and jittered reconnects.\n🌙 Refactoring runs overnight (40-60%) so daytime hardware builds and verifies new features fast.\n⏳ Write down everything you want, triage discussions and issues, and steer delivery as a well-organised time machine.\n\nRead the full post:"
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: a-930
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
Spool-Hub runs AI agents 24/7 so hardware stays busy—with the end user in full control.

Live **Discussion loops** (8,000-char prompts, 11 triggers, hourly/daily schedules, 12 runs/hour) and jittered WebSocket lifetimes (4–5 min) with reconnect backoffs pace demand; **Scheduled tasks** have store/fixed actions built (AI runs, cron, UI planned). Demand exceeds finite boxes and quotas, so work queues—for now.

## 1. 📬 From post to sliced work

The **dispatch lease holder** takes posts (3-min target, deferred take after 5 min), answers or queues a lane, and owns the thread. The **orchestrator** decides, places/rotates lanes, closes work, and runs restricted production steps. Work slices into an **epic**, **git spec**, and **one issue per lane** (none without epic and spec; one small task/worktree).

## 2. 🚦 Queue, load, quotas and workspaces

Asks queue by **(1) discussion priority (`1`–`5`, default `3`)**, **(2) class** (`ci`, `urgent`/`bypass`, `refactor`, `bug`, `feature`), and **(3) time in line**.

Lanes start on healthy boxes under **core-load target** (CI-busy boxes take fewer), **40 agent windows**, **dynamic allocation of loads per workspace on a daily basis**, and **weekly vendor quotas** (90% default; 95% grok/review; fallback after **2 failed tries**). Helpers follow parent priority (`3,2,1,0,0`); P1 preemption is specified, not wired.

## 3. 🌙 Night refactoring, fast daytime features

Refactoring and bug fixing run continuously, with refactoring overnight so daytime hardware builds, verifies and pushes features fast. 24h bands: **20–30% refactor, 20–30% bug, 40–100% feature**; daytime (07:00–20:00 `Europe/Berlin`): **10–20% / 15–20% / 60%+** plus weekday refactor hold (08:00–20:00); night (20:00–07:00): **40–60% refactor, 30–40% bug**.

## 4. 🎛️ Pause, diss and archive

**Pause** halts replies, holds queued asks, snapshots dirty work, sets issues `onhold` and frees lanes until **Resume**; **diss** drops issues; **Archive** marks open issues `diss`, freeing lanes. Production deploys await human GO.

## 5. 👀 Steering from Lanes

**Monitoring → Lanes** (`State = Queued`) lists **Discussion**, **Issues**, **`pos`** (`n/total`) and **`1`–`5` priority** (sorted by priority, `pos`). Saving re-reads the queue immediately (`"Priority 2 saved; the queue is read again"`). Without priority, AI decides—maxing orchestrator/dispatcher context windows and burning tokens while nothing happens.

## 6. ⏳ A well-organised time machine

Spool-Hub turns into a well-organised time machine: write down everything you want, then watch and triage the discussions and issues to manage the delivery of your wants—guided by a personal motto:

01. daydreaming
02. know what you want
03. really want it
04. commit doing it, invest time and money
05. know how to do it
06. can do it
07. actually do it
08. no regrets having done it
09. go on

## 🎯 Conclusion

You stay in control - the AI handles the details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
