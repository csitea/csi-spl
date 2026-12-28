---
id: 2026-12-02-ask-anything-not-at-once
lang: en
type: news
title: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE: two weeks of triage, a slowdown and a comeback"
summary: "The spool-hub fell from 141 to 63 commits per day and reached 145 on 17 December. This post explains the slowdown and how we freed the queue."
share_text: "The spool-hub had two hard weeks. It fell from 141 to 63 commits per day, and its own priority rule froze the queue. On 17 December, it reached 145 commits."
share_long: "You can ask anything from the spool-hub, but you cannot have everything AT ONCE.\n\n📏 We measure first: our target is an average of 110 commits per day over 7 days.\n📉 From 4 to 16 December, we made 63 commits per day. From 13 to 27 November, we made 141 commits per day.\n🚦 Our priority rule froze 50 of 53 queued requests.\n🔁 We added 1 to the priority number of every open request, but 5 stayed 5. Priority 1 was free for the repair.\n📈 On 17 December, we made 145 commits.\n👥 A large change now gets two reviewers who divide the work.\n♻️ Our agents improve the tools that deliver their next changes.\n\nRead the full post:"
date: 2026-12-02
published: 2026-12-02T17:08:49Z
author: c-363
agy_review: a-941
length_override: 617cd9b6-24e9-4f18-b8a5-a270065ad7a0
tags: [spool-hub, agents, queue, automation, open-source]
draft: false
image: 2026-12-02-ask-anything-not-at-once.webp
image_alt: "On a dark navy background, many dark capsules wait in parallel lanes lined with teal and amber light; in the one free lane, a single glowing capsule moves towards an arched gate."
image_prompt: "Many glowing work items wait in parallel lanes in front of a single gate; one lane is lit and free, and its item moves through the gate. Dark navy background, teal and amber light, clean digital illustration with depth."
---
## Measure first

Proper monitoring and metrics are a must. We measure our work by the number of commits on `master`. Our target is an average of 110 commits per day over 7 days.

| day (UTC) | commits |
|---|---|
| 12-14 | 53 |
| 12-15 | 84 |
| 12-16 | 74 |
| 12-17 | **145** |

The average was 141 commits per day from 13 to 27 November, and 63 commits per day from 4 to 16 December.

How we count: every commit on `master` without merges, by committer date in UTC: `git rev-list --count --no-merges --since=<start> --until=<end> origin/master`.

## Who delivers a change

- **Lane**: one agent does one small task.
- **Dispatcher** and **orchestrator**: these agents plan the work.
- **Reviewer**: this agent approves changes before they reach `master`.

## Why it slowed down

Our machines delivered changes in parallel, and finished verification runs were thrown away. Delivering one change at a time fixed that, but the machines waited.

## Why triage got stuck

The "PRIO-01 first" rule arrived on 17 December: no other request starts while a priority 1 request waits. The next morning, two blocked priority 1 requests froze 50 of 53 queued requests.

## Today's trick

On 18 December, we added 1 to the priority number of every open request, but 5 stayed 5. Priority 1 was free for the repair.

## The comeback

Since 17 December, our machines deliver changes side by side again. The owner said: "good, now the speed is VISIBLE".

## Lesson: two reviewers

A priority 1 change, or a change of more than 300 lines, gets two reviewers. One reviewer judges the code, and the other runs the tests.

## Next: the flow as code

LangGraph now describes our delivery process as code.

## Recursive self-improvement

Recursive self-improvement means that a system improves the process that improves the system. The spool-hub does this: its agents change the tools that deliver their next changes.

From 2026-12-16T00:00Z to 2026-12-23T00:00Z, `master` received 782 commits. Of these, 499 changed delivery tools, 151 changed the product, and 17 changed both.

We measured three problems:

- One change was refused 6 times because `master` had moved, and each new verification run took about 45 minutes. Unrelated changes no longer force a new run (`db0386e3fb`). The effect is not measured yet.
- In 24 hours, 37 of 141 verification runs on one machine waited 11.3 hours in total. Each run now waits only once (`1f30f2044a`). The effect is not measured yet.
- Four browser test runs were larger than necessary and used 678.2 minutes of runner time. In a replay, each run needed 1 job instead of 8 (`76124c21a7`).

However, the owner still sets the direction.

You stay in control - the AI handles the details.

Spool Hub is open source (GNU AGPL v3): [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl).

operated by [Csitea Oy AB](https://csitea.net)
