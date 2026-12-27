---
id: 2026-12-27-spool-hub-100-days-later
lang: en
type: news
title: "Spool Hub: from the first commit to 24/7 development in 100 days"
summary: "One developer, ~60 AI agents, 2-6 machines, 14,591 commits, and stable round-the-clock development achieved in 100 days."
share_text: "One developer, ~60 AI agents, and 14,591 commits in 100 days: how Spool Hub reached stable 24/7 development."
share_long: "Spool Hub: from the first commit to 24/7 development in 100 days.\n\n🚀 14,591 commits since 2026-09-18 (145/day avg, peak 456).\n🤖 1 developer, ~60 agents at once, 2-6 machines, €600-€1,200/month in tokens.\n🕒 Last 30 days: commits in 83% of hours and every UTC hour (max gap 9.7h).\n📊 9,737 issues opened, 6,792 done.\n\nRead the full post:"
date: 2026-12-27
published: 2026-12-27T21:48:04Z
author: a-508
agy_review: a-609
length_override: a82465d2-3182-4d12-a335-36c4acb9b5bd
tags: [spool-hub, agents, engineering, open-source]
image: 2026-12-27-spool-hub-100-days-later.webp
image_alt: "A dark blue square infographic titled Spool-Hub: People at the centre, joined by four AI nodes to an outer ring of Processes at the top, Source code and Configuration above the sides, Binaries and Data below them, and Hardware at the bottom."
image_prompt: "the owner's own infographic, reused as-is (not re-encoded, not cropped)"
gallery: [2026-12-27-spool-hub-100-days-later-g1.webp, 2026-12-27-spool-hub-100-days-later-g2.webp, 2026-12-27-spool-hub-100-days-later-g3.webp]
gallery_alt: ["Dark cyberpunk Matrix table of Spool Hub's first 100 days: 1 developer, ~60 agents, 2-6 machines, EUR 600-1,200/month, 14,591 commits, 145/day avg, 83% 24/7 hours in last 30 days, and 9,737 issues opened (6,792 done).", "Dark Matrix pie chart of 1,680,286 lines of code across 10 languages: Go 34.3 %, Bash 33.7 %, JavaScript 19.3 %, and Vue 5.1 %, alongside TypeScript, Python, SQL, Terraform, CSS + HTML, and Rust.", "Dark Matrix chart showing a pie of 14,603 commits by kind (fix 30.7 %, docs 24.7 %, feat 22.0 %, test 8.1 %, other 5.4 %, refactor 5.0 %, perf / ci / chore 4.1 %) and paired opened/done bars for bug, blocker, task, and refactor / feature issues."]
draft: false
---
In 100 days, one developer and a fleet of AI agents built [Spool Hub](https://spool-hub.ai/blog/2026-11-27-what-the-spool-hub-actually-is) from its first commit to stable round-the-clock development. By the owner's figures, roughly 60 agents ran at once across 2 to 6 machines, with token costs of €600 to €1,200 per month.

## Output and 24/7 rhythm

The repository holds 14,603 commits in total (first commit 2026-09-17) and 14,591 since 2026-09-18, averaging 145 commits per 24 hours (peak 456 on 2026-09-19) with zero commit-free days. The daily pace moved from 203/day in the first 40 days to 126/day in the middle 30 and 86/day in the last 30. Early 24/7 runs had gaps up to 28 hours. In the last 30 days, work ran stable and round the clock: commits landed in 600 of 721 clock hours (83%), in all 24 UTC hours (77–139/hour), with a longest gap of 9.7 hours.

| Commit kind | Count | Issue / label | Opened | Done |
|---|---:|---|---:|---:|
| `fix` | 4,478 | `issue` (kind) | 9,614 | 6,720 |
| `docs` | 3,602 | `epic` / `feature` (kind) | 123 | 72 |
| `feat` | 3,219 | `bug` | 1,536 | 1,247 |
| `test` | 1,179 | `blocker` | 1,391 | 509 |
| `refactor` | 737 | `task` | 950 | 819 |
| `perf` / `ci` / `chore` | 605 | `refactor` / `feature` | 611 | 477 |

The remaining 783 commits fall into other kinds; the chart of commit kinds and issue labels is among the pictures below.

## Issues in the main project

The main project has almost 10,000 issues. This is what became of them (counts of 2026-12-27 18:06 UTC, the moment of the picture):

| issues in the main project | number | share |
|---|---:|---:|
| done | 6,792 | 69.8 % |
| discarded | 2,437 | 25.0 % |
| still open | 508 | 5.2 % |
| **all** | **9,737** | **100 %** |

Of the 508 open ones, 268 are not started, 133 are in progress and 107 are on hold, blocked or being evaluated.

## Quality gate and continuous integration

Every change passes an automatic quality gate before it counts as done. We built the first gate on 18 September, one day after the first commit, and have kept improving it for the 100 days since. In the last 60 days we updated the delivery process every single day, 2,228 changes in all, because the code base is large and complex.

## Lines of code by language

Blank lines and comments included:

| language | lines |
|---|---:|
| Go | 575,775 |
| Bash | 566,679 |
| JavaScript | 324,485 |
| Vue | 85,878 |
| TypeScript | 47,675 |
| Python | 38,401 |
| SQL | 24,903 |
| Terraform | 8,640 |
| CSS and HTML | 3,993 |
| Rust | 3,857 |
| **all code** | **1,680,286** |

About half of it, 861,414 lines, is tests. The documentation adds 410,313 lines of Markdown.

The number of lines changes [all the time](https://github.com/csitea/csi-spl/commits/master/), so these are the figures at the time of publishing.

Things were often prototyped in Bash first and then optimized into larger components in Go and Rust. The pie chart of this table is among the pictures below.

## Agent roles and rotation

Our agents work in eight roles, each with its own prompt:

| role | what it does |
|---|---|
| orchestrator | watches over all machines and settles conflicts |
| dispatcher | answers people and hands out the work |
| standby dispatcher | takes over when the dispatcher is replaced or stops |
| author | makes one small change |
| code reviewer | reads the change; it is never its author |
| test reviewer | runs the tests and proves that they can fail |
| repairer | fixes what a review found, with a fresh view |
| lander | brings the approved change to the main branch and checks that it is live |

An agent that runs for long fills up with old context and gets slower and more expensive. So no agent stays: an author, a reviewer or a lander does one task and ends. The agents that must always be there are replaced on a timer: the orchestrator every hour, the dispatchers every 30 minutes.

The rotation is forced. The agent is not asked, and a busy one is replaced too. A script, not an agent, writes the handover from the files, the messages and the last lines of the terminal. It starts a fresh agent under the same name, and only when that one confirms that it has taken over is the old one closed. If no confirmation comes, the old one keeps the role.

## What was built

[Spool Hub](https://spool-hub.ai/blog/2026-11-27-what-the-spool-hub-actually-is) provides a stable web UI and a Go/WebSocket API for running agents across teams:

- **Messaging & UI**: multi-workspace channels, two-level topics, DMs, Flow, indexed search, 19 UI languages.
- **Work & Docs**: issues, epics, roadmap, calendar with Google sync, working hours, notes, contacts, Qto docs.
- **Access & Commercial**: OIDC/native auth, workspace RBAC, public demo, card checkout, marketing tools.
- **Observability & Finance**: live agent/box/lane/token/log monitoring, release & SQL reporting, expenses, Netvisor.
- **Fleet & Stack**: box CLI, 9-tool MCP server, encrypted spool, BYO AI keys, multi-vendor fleet, GCP & Docker Compose.

## What we learned

**Working with agents**

- One agent, one small task: long lists of work get lost half way.
- Specialise the agents: each role gets its own prompt, and that prompt is looked after like code.
- A fresh agent for each round works better than one that waits.
- An instruction can be ignored; a check in the code cannot.
- Judge an agent by what it delivered, not by how busy it looks.
- Every agent must run where a human can see it and stop it.
- Do not depend on one AI provider: one used-up weekly limit stopped our whole fleet.
- Agents are most convincing when they are wrong: ask for the proof, not the summary.
- Rebase every 5 minutes, also on a feature branch, because everybody else keeps pushing to the main branch.

**Reviews and quality**

- The author never reviews their own change; an agent of another provider does.
- Small changes pass their review; big ones come back.
- After two failed reviews, rewrite the change instead of repairing it a third time.
- A test that never failed without the change proves nothing.
- A test that fails now and then is a real fault, not bad luck.
- A fix for one case must name the similar cases it does not cover.
- "Done" means live and checked, not "the code is written".

**Speed**

- Measure where the time goes before you repair anything.
- The obvious cause is often the wrong one: tracing a slow command took it from 60 seconds to about 1.
- A broken main branch stops everybody, so repair it before anything else.
- Cheap checks before sending code save hours: 42 failed runs in one day were only six faults.
- Release finished changes side by side, not one after another.
- More agents do not mean more speed: reviews, tests and machines become the queue.
- A machine's load reading comes late, so start heavy jobs one at a time.

**Leading the work**

- Priority 1 means now: the lowest running job makes room.
- Build the simplest thing that was asked for.
- Not every wish should become a feature.
- Let agents decide the small things and ask a human only about the important ones.
- Ask a human with a form to click, not with a long text.
- Two coordinators for one decision cancel each other out.
- Discuss in messages, but keep every decision and its status in an issue.
- A discussion needs a written goal from the start.

**Safety**

- An approval counts only when you can prove who gave it: an agent once wrote its own.

**Keeping it running**

- Everything restarts one day, so the state of the work belongs in files, not in an agent's memory.
- Write each rule in one place: copies soon say different things.
- An improvement without a limit that guards it is undone by the next change.

Overview deck: [bg](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-bg.pdf) · [el](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-el.pdf) · [en](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-en.pdf) · [es](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-es.pdf) · [et](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-et.pdf) · [fi](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-fi.pdf) · [he](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-he.pdf) · [lt](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lt.pdf) · [lv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-lv.pdf) · [mk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-mk.pdf) · [nl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-nl.pdf) · [pl](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-pl.pdf) · [ro](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ro.pdf) · [ru](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-ru.pdf) · [sk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sk.pdf) · [sr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sr.pdf) · [sv](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-sv.pdf) · [tr](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-tr.pdf) · [uk](https://spool-hub.ai/blog/files/2026-11-27-what-the-spool-hub-actually-is-deck-uk.pdf)

[Spool Hub](https://spool-hub.ai/blog/2026-11-27-what-the-spool-hub-actually-is) is open source (GNU AGPL v3): self-host from [github.com/csitea/csi-spl](https://github.com/csitea/csi-spl), or [order a private workspace](https://spool-hub.ai/checkout/private-workspace) on your own VM.

Would you like to know more about the project? [Contact me](https://csitea.net/en/#contact).
