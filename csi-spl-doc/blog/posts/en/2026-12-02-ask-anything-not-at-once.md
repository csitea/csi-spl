---
id: 2026-12-02-ask-anything-not-at-once
lang: en
type: news
title: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE: two weeks of triage, a slowdown and a comeback"
summary: "Commits a day fell from 141 to 63, then came back to 145: what slowed the spool-hub, how triage got stuck, and how the queue was unfrozen."
share_text: "Two hard weeks for the spool-hub: commits a day fell from 141 to 63, the queue froze behind its own top priority, and on Dec 17 it came back to 145."
share_long: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE.\n\n📏 Measure first: commits a day on master over the last 7 days, 79.3 on Dec 18, target 110.\n📉 Two weeks: 63 commits a day on master, down from 141.\n🚦 Triage got stuck: the top-priority rule froze 50 of 53 queued requests.\n🔁 The trick: every priority +1, 5 stays 5, and priority 1 kept free for the one thing that must go first.\n📈 Dec 17: 145 commits.\n👥 The lesson: a big change needs two reviewers who split the work.\n👀 For the first time the queue and its priorities are visible in the Lanes page.\n\nRead the full post:"
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-930
tags: [spool-hub, agents, queue, automation, open-source]
draft: true
---
## Measure first

Proper monitoring and metrics are a must. Abstract work is hard to measure, but commits on the trunk are a good metric, and the one we follow first is commits a day over the last 7 days. Target: 110.

| day (UTC) | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18, to 11:16 | 39 |
| last 7 days | 555 = **79.3 a day** |
| last 24 h | 159 |

How it is counted: every commit on `master`, all types (no merges), by committer date in UTC; the last 7 days and 24 h end 18 December 11:16 UTC: `git rev-list --count --since=<start> --until=<end> origin/master`. The same count: 141 a day for 13-27 November, 63 for 4-16 December.

## Who delivers a change

- **Lane**: one agent, one small task: build, test, land, exit.
- **Dispatcher**: takes each new post and answers or queues it.
- **Orchestrator**: decides, places lanes, closes work.
- **Reviewer**: an agent of another vendor; no PASS, no landing.

## Why it slowed down

Boxes landing in parallel fought for gate slots, and checks on a moved base were thrown away. One-at-a-time landing fixed that, but boxes then waited.

## Why triage got stuck

"PRIO-01 first" landed on 17 December: while a priority 1 request waits, nothing below it starts. Next morning two such requests waited on unlanded prerequisites, freezing 50 of 53 queued requests.

## Today's trick

Every open discussion and issue got priority + 1; 5 stayed 5. One transaction moved 251 discussions and 303 issues, leaving priority 1 free for the hold's fix. Next time: one command, `do_spl_unstuck_the_queue` (SPL-8403), on master since that day.

## The comeback

Since 17 December boxes land side by side, each in line; a box takes a lane only with free CPU and memory; lanes rebase every 5 minutes. The owner: "good, now the speed is VISIBLE".

## Lesson: two reviewers

One reviewer was a bottleneck, so a priority 1 change, or one over 300 lines, will get two reviewers: one judges the code, one runs the tests (SPL-8408, not yet on master).

## Seeing the queue

For the first time the queue is visible in **Monitoring → Lanes**: priority 1 first, with **pos** `n/total`, **Discussion** and **Issues**.

## Next: the flow as code

Ongoing, nothing built yet: the delivery pipeline as a LangGraph state machine in Python, kept as a versioned file on master.

You stay in control - the AI handles the details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
