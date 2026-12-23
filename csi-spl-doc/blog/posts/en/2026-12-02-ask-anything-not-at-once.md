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

Target: 110 commits/day (7-day avg).

| UTC day | commits |
|---|---|
| 12-13 | 35 |
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |
| 12-18 (to 11:16) | 39 |
| 7d / 24h | 555 (**79.3/day**) / 159 |

Counted via `git rev-list --count --since=<start> --until=<end> origin/master` (no merges): 141/day (Nov 13-27), 63/day (Dec 4-16).

## Who delivers

**Lane** (one task: build, test, land, exit), **Dispatcher** (answers/queues), **Orchestrator** (places/closes), **Reviewer** (other vendor; no PASS, no land).

## Slowdown, freeze, comeback

Parallel landers fought for gate slots and dropped stale checks; serializing fixed that, then queued boxes. "PRIO-01 first" landed Dec 17; next morning two blocked priority-1 items froze 50/53 queued.

On Dec 18, one transaction bumped priorities +1 (5 stayed 5), freeing priority 1; `do_spl_unstuck_the_queue` (SPL-8403) automates it. Since Dec 17, boxes land in turn with free CPU/RAM and 5-min rebases (145 commits Dec 17). Large changes (>300 lines or P1) split review and tests (`SPL-8408`). **Monitoring → Lanes** shows it.

## Recursive self-improvement

Recursive self-improvement means improving the process that improves itself: agents update fleet code, prompts, rules, gates, and reviews so future changes land faster and safer.

Measured on `origin/master` (`2026-12-23T08:33Z`, 7 days `12-16`–`12-23`, `git rev-list --no-merges --count`): **499/782** commits (**63.8%**) changed fleet machinery (`csi-spl-orc/`, `.github/workflows/`, `csi-spl-iac/src/bash/run/check-pre-push*`), vs **151** (**19.3%**) product code (`csi-spl-api/`, `csi-spl-wui/`, `csi-spl-rdb/`).

Closed loops:
- `db0386e3fb` skips re-gating on disjoint master moves (6 refusals, ~45 min each, n=1; after: not measured yet).
- `1f30f2044a` holds one gate slot across parts (37/141 runs waited, 11.3 h/24 h; after: not measured yet).
- `76124c21a7` skips browser e2e without WUI changes (4/12 8-shard runs in 60 pushes, 678.2 runner-min; after: 4 replayed ranges plan 1 shard).

Output recovered from 63/day (Dec 4-16) to 145 (Dec 17) and 111.7/day (Dec 16-23).

Limit: the owner sets goals and approves.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), operated by [Csitea Oy AB](https://csitea.net).
