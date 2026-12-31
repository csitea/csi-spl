# 150 Topic-list controls and discussion priority

Version v3.9 (2026-12-30, SPL-10189): the discussion icon of an issue lands
on exactly that issue's card at the top edge of the #issues list, in either
message order, and newest last the feed no longer scrolls it away to its
bottom (section 3.2; the owner, t1 `f0f7e37b`, msg `3f0e8c43`).

v3.8 (2026-12-28, SPL-9913): on a touch screen a tap on the tab
Channels or Tags opens no help text over the list (section 3.3; the owner,
t1 `88cf7e74`, msg `c2e5e45a`).

v3.7 (2026-12-28, SPL-9899): the title over the Messages list is the
same box as the row with the tabs Channels and Tags (section 3.3; the owner,
t1 `88cf7e74`, msgs `cd4230ba`, `96c21aff`).

v3.6 (2026-12-28, SPL-9840): the row with the tabs Channels and Tags
over the channel list is the same box, and on a phone the logo bar and the
section strip go while a list of level 1 is scrolled (section 3.3; the owner,
t1 `88cf7e74`, msgs `6debf6af`, `870c3145`).

v3.5 (2026-12-28, SPL-9747 part 2 of 2): with no room on any box
for a priority 1 job, the placer pauses running work of priority 5 first,
then 4, then 3, then 2, never a 1; it pauses nothing while a box that may
take the job has room, when the box pick does not answer, or on a hold a
pause cannot lift (section 3.4.1, "Trigger"; the owner, t1 `d51bae23`, msg
`f60f6faa`; t1 `159bec58`, msg `99ff7e78`).

v3.4 (2026-12-28, SPL-9804): on a computer the X of an open
discussion stands in the title's stripe as a round button, with a hover look
and a very quick animation before the pane closes (section 3.3; the owner, t1
`88cf7e74`, msgs `f3bd3264`, `a5ede306`, `46c385e4`).

v3.3 (2026-12-28, SPL-9747 part 1 of 2): a reviewed landing of
priority 2 or 3 starts while priority 1 jobs wait, as long as the boxes have
room for all of them at once (section 3.4.1, "A reviewed landing"; the owner,
t1 `d51bae23`, msgs `f60f6faa`, `97a923c5`).

v3.2 (2026-12-28, SPL-9801): row 1 of a conversation's, a channel's
and the lobby's header is one box in the colours of the open discussion's
title, on a phone with its round Back and thin line (section 3.3; the owner,
t1 `88cf7e74`, msgs `cb00cc4b`, `9a6c8314`).

v3.1 (2026-12-27, SPL-9735): the pause for a waiting priority 1 job
looks at the running lanes of every box, not only of the placer's own
(section 3.4.1, "Every box"); a lane whose priority was lowered goes first
within its new priority.

v3.0 (2026-12-27, SPL-9727): on a phone Back in the open
discussion's title stripe is a filled round button, a shade darker than the
title's white and tinted with the stripe's colour, and a thin vertical line
stands between it and the title (section 3.3; the owner, t1 `96cccb6b`, msgs
`91cd73f6`, `857fabc0`, `094b1de9`).

v2.10 (2026-12-27, SPL-9746): pausing and priority 3 landing by
priority (section 3.4.1; the owner, t1 `159bec58`, msgs `99ff7e78`,
`d7f064e8`): with enough room for both, nothing is paused; when a queued
priority 1 job finds no room on any machine, running work of priority 5, then
4, then 3 is paused (only as much as it needs; priority 1 is never paused,
and since v3.5 priority 2 is paused last, after 5, 4 and 3: msg `f60f6faa`), and a finished and reviewed priority 3 change may go to master while
priority 1 or 2 jobs are only waiting in the queue (when a priority 1 or 2
change is also ready, that one goes first). `SPAWN_PREEMPT` defaults to
`dry`. The landing is built since v3.3, the pause order since v3.5.

v2.9 (2026-12-27, SPL-9713): on a phone Back stands in the open
discussion's title stripe, at its left edge, and the pause / Archive row and
the whole buttons row go away while scrolling (section 3.3; the owner, t1
`96cccb6b`, msgs `f7fde9cb`, `abcb5e00`). v2.8 is SPL-9596's.

v2.8 (2026-12-27, SPL-9596): a command prints the job queue as a text
graph, start order and what waits for what (section 3.4.3; the owner, t1
`2bd9d9df`, msgs `8ca93ac9`, `818895c2`).

v2.7 (2026-12-27, SPL-9668): the hub sorts a channel's WHOLE
discussion list by priority, not only the loaded pages: `GET
/v1/view/topics?sort=priority&dir=asc|desc` pages every discussion of the
channel in priority order (section 3.2 "Scope", D1; the owner, t1
`8359ccff`, msg `5efe624f`: "if I have selected that I want priority
ascending order, on the top should be: 1. the priority 1, 1, 1, 1 2. 2, 2,
2 ..."). Part 1 of 2, the hub; the web page follows as its own lane.

v2.6 (2026-12-26, SPL-9674): a job a priority 1 job waits on counts
as priority 1 while it waits, queued or running (section 3.4.1; the owner,
t1 `6d00fb7f`, msgs `5eeda7af`, `02000699`).

v2.5 (2026-12-26, SPL-9666): a channel's discussion list follows the
chosen sort alone; a discussion with unread messages no longer jumps to the
edge (section 3.2, D9, C208; the owner, t1 `8359ccff`, msg `7040e142`:
"Before, we had the logic that whenever a topic had new messages, that should
be on the top, but this logic should disappear because now we have the setting
for the sorting order"). The direction is read from top to bottom; the
person's Message order gives only the starting direction of a sort nobody
chose a direction for in the list (msgs `7bdd8636`, `0209f025`).

v2.4 (2026-12-26, SPL-9674): the placer starts rows, and the
preemption pauses lanes, in strict priority order; a review, takeover, land
or blocker row goes first only among its own priority (section 3.4.1; the
owner, t1 `6d00fb7f`, msgs `0fdfadef`, `a7adc444`). It ends SPL-9120's order
and Q8 = A.

v2.3 (2026-12-24, SPL-9415): a new discussion takes the priority
of the discussion or issue it was started from (section 3.3.3; the owner,
t1 `d32137c3`, msg `b002184d`: "the newly created discussions do not
inherit the priority of their spawning discussoind and issues and they MUST
inherit it to be able to triage them more easily"). The origin beats the
channel default; a `prio:N` token still beats both.

v2.2 (2026-12-20, SPL-8702): an issue's priority change sets
the issue only; its discussions, their other issues and their lanes do
not move (section 3.4 item 4; the owner, csitea `79158414`, msg
`f5d2dc24`: "the changing of the prio of the issue MUST not reflect to a
change of the prio of the discussoin"). This ends the issue ->
discussions half of v1.3; the discussion -> issues direction stays, and
the 5-min sweep spreads no issue change to a discussion.

v2.1 (2026-11-26, SPL-6591): folds the owner's answers Q12-Q13
(HUM-10, t1 `#spool-hub-biz` topic `c2838b08`, msg
`877622f3-ac0d-4510-a464-2702e37a925e`, 2026-11-26T10:40Z, form `9813894b`)
into section 3.4.1, cases C411-C414b and C420, build rows B15b-B15c and
B16a-B16c, and section 7: Q12 = C widens the `unblock_grace_min`
(default 120 min / 2 h) grace-exempt holds to box cordon, vendor quota
outage, silent (dark) box, and stuck `After:` prerequisite (keeping
missing agy CLI/login and other non-qualifying holds strictly blocking, and
keeping the existing dark-box and `After:` alarms firing), and Q13 = A
confirms as an owner decision that a priority 5 review seat waits behind a
queued priority 4 ask when no 1-3 ask is queued (replacing v2.0's derived
reading). Closes Q12 and Q13; no open questions remain. Every v2.1
`file:line` citation was verified on `origin/master` `bf585dc99`.

v2.0 (2026-11-26, SPL-6561): folds the owner's answers Q10-Q11
(HUM-10, t1 `#spool-hub-biz` topic `c2838b08`, msg
`fd876ec6-57c7-478b-bb81-a9982f99f0d3`, 2026-11-26T05:1xZ, form `2846b563`)
into section 3.4.1, cases C411-C414b and C420, build rows B15b-B15c and
B16a-B16c, and section 7: cnf-backed Q10 = C auto-unblock grace timeout
(`env.box.spawn_priority.unblock_grace_min`, default 120 min / 2 h in
`csi-spl-cnf/csi-spl/all.env.yaml`) for launchable lower-priority asks when
blocking priority 1–4 asks are held on a box cordon or vendor quota outage
(with held asks keeping their queue place, `.place.prio-hold` tracking,
placer `INFO` logging and one-per-episode holder `note`), and Q11 = B holding
priority 4–5 logged review seats behind queued priority 1–3 asks (plus the
derived priority-5-behind-4 reading, author-idle risk, and how Q10 = C
applies to waiting review seats), with two non-blocking follow-up questions
(Q12, Q13). Every v2.0 `file:line` citation was verified on `origin/master`
`6b216a319`.

v1.9 (2026-11-26, SPL-6543): folds the owner's answers Q6-Q9
(HUM-10, t1 `#spool-hub-biz` topic `c2838b08`, msg
`9b05df65-2777-4d4e-843a-0dc6af103a36`, 2026-11-25T21:19Z, form `42eb27c6`)
into section 3.4.1, cases C411-C414b, build rows B15a-B15b and B16a-B16c, and
section 7: strict FIFO inside priority 3 with class bands kept on the supply
side and within tiers 4-5 (Q6 = A), mandatory pause and auto-resume at the
front of its priority tier for preempted 3-5 lanes (Q7 = A), priority 3-5
review seats preempted only as a last resort after every eligible non-review
5, 4 and 3 lane (Q8 = A), and an unfiltered priority barrier where any queued
1-3 ask — even if held — blocks 4 and 5 asks (Q9 = B, reversing v1.8's
default reading A), with the starvation risk and two non-blocking follow-up
questions (Q10, Q11). Every v1.9 `file:line` citation was verified on
`origin/master` `bfdbd57d5`.

v1.8 (2026-11-25, SPL-6503): defines the operational meaning of
priorities 1..5 across the spawn queue, placer and running lanes (including
priority-1 preemption of running priority 3..5 lanes; section 3.4.1), drops
the free-text "prio" word rule of spec 157 section 4.1 while keeping the
explicit trailing `prio:N` token of v1.7 (section 3.4.2), adds a
workspace-owner-managed default priority per channel that new topics inherit
without changing existing topics (section 3.3.2), and specifies the v1.8
cases (C410-C419, with C414a/C414b) and build rows (B14-B21, with
B16a-B16c). Owner decisions (HUM-10,
2026-11-25): t1 `#spool-hub-biz` topic `c2838b08` msgs `ee20b1c9`,
`d744269f`, poll `32527755` answer msg `3ed8fd13` (Q1 = A, Q2 = B); topic
`b6c7b21c` msgs `c6438688`, `c4fbafb5`, poll `ab1b0c08` answer msg
`81cbf77e` (unset = 3, workspace owner only). Every v1.8 `file:line`
citation was verified on `origin/master` `7481e6cac`.

v1.7 (2026-11-21): a new topic's first post that ends with
`prio:N` (also `prio:0N`, `prio-N`, `prio-0N`, `prio N`; N 1..5) sets the
topic's priority, and the token is not stored (section 3.3.1; the owner, t1
0f457318 msg `c94e2d29`, SPL-6145). The default stays 3.

v1.6 (2026-11-18): only an owner of the operator workspace orders
the agents' work. An operator issue linking another workspace's topic
follows a set there only when its setter owns the operator workspace, as
the spawn queue does; that workspace's own owner sets its topic and its own
issues, never the operator's (section 3.4 item 4 "Across workspaces"; the
owner, t1 e1139a1e msg `41010d28`, poll `74ef368b` answer A, SPL-5933).

v1.5 (2026-11-12): two-row headers (option A of the mocks, the
owner's pick in poll `ba1b6b6f`, t1 2fafde5c msg `9e4cfb7d`, SPL-5349). The
topic list header shows the full channel name on row 1 and the filter + sort
(left) and card-size control (right) on row 2; the open topic shows the full
title on row 1 and the priority bar (left) and card-size control (right) on
row 2. The card-size control is 30% lower and narrower (cells 26 px wide
on the desktop, was 33; 35 on a phone, was 44), the filter and
sort buttons and the priority bar take its size, the label reads "prio:",
and a saved pick shows a "✓ N" right of the bar that fades out in under 1 s
(section 3.1, 3.3 WUI, key `topic.priority.short` in 3.5, C310, C314).

v1.4 (2026-11-11): the bar's label reads "Prio" at every width
(each locale its own short form), and only on a phone is the 1..5 bar drawn
70% smaller and centred, each value a 44 px tall target with near-square corners (section 3.3
WUI, key `topic.priority.short` in 3.5, case C314; the owner, t1 2fafde5c
msgs `b6a2468d` and `0b66d67c`, SPL-5288).

v1.3 (2026-11-10): the last prio change wins, both ways: an
issue's own change sets every discussion it links, their other issues and
their lanes follow, and the 5-min sweep never undoes a newer change
(section 3.4 item 4; the owner, t1 20da7236 msgs `76af2576` and
`01c1f25e`, SPL-5223).

v1.2 (2026-11-04): the discussion's priority is the source; an
issue follows the priority set on its discussions and a lane follows its
issues (section 3.4 item 4; the owner, csitea b0f50875 msgs `ee3d6efc` and
`f061e485`, SPL-4813). This replaces panel D4.

v1.1 (2026-10-30): a topic nobody set has priority 3, not 5 (the
owner, msg `f5ed1396`, section 1; SPL-4367); issues keep their default 5.
v1.0 (2026-10-23) is step 2 of the owner rule for a big change
(HUM-10, quoted in the spec 099 header: "1. The written spec and the run
tests. 2. The proper spec with the panel discussion. 3. The actual
implementation."). v0.1 (SPL-3027, `25e1686d6`) was step 1. A panel
(claude editor, mistral seat) re-checked it against the code and decided the
questions the code could answer. The agy seat was dropped by the dispatch
lease holder (c-002, msg `35e9ac0b`: agy out of quota for ~11 h); agy still
reviews every UI text before it ships, at build row B11 (the language rule). The panel's record, with
each check and vote, is [panel.md](panel.md); the signatures are section 8.

Source: prd t1 topic `/t/0344254d-90fa-4341-989e-ec3675da374d`. Issues:
SPL-3027 (v0.1), SPL-3029 (this v1.0), epic SPL-3028. The owner's go to
build is msg `ab0fae01` (2026-10-23): "start implmentation".

Paths: `wui/` = `csi-spl-wui/src/`, `api/` = `csi-spl-api/src/go/spool-hub-api/`,
`store/` = `api/internal/store/`, `hub/` = `api/internal/hub/`,
`rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`, `orc/` =
`csi-spl-orc/src/bash/run/`. Every `file:line` below was read on
origin/master `25e1686d6`; its code is that of `7ca2732e9`, which v0.1 cites
(`git diff --stat 7ca2732e9 25e1686d6` -> only this spec).

## 1. The owner's asks, verbatim

| part | msg | when (UTC) | text |
|---|---|---|---|
| 1 | `0c33bce8` | 2026-10-21 12:49:20 | "on the same row as the channel name we should have a small forw with more icons ..." |
| - | `b489f912` | 2026-10-21 12:49:26 | a screenshot, no text (g-002, msg `faf76aee`: it shows the three card-clip icons on the channel-name row) |
| 2 | `f2bb53c9` | 2026-10-21 12:50:10 | "there should be the filter for new and all topics , there shuld be a sort-by time of last update , sort by amount of msgs sort by  sort by prio" |
| 3 | `465b73d7` | 2026-10-21 12:52:16 | "where prio shoud be settable from the small control which will apear on ghe bottom or on the top depending on the pre-pending or appending settings for the user ... it should be a radio box chooser wit hthe values from 1..5" |
| 4 | `2a1c2d12` | 2026-10-21 12:52:56 | "and accordingly the orchestrator should be able to queque and give priority to those discussions which priority is closer to 1 than 5" |
| D7 | `f5ed1396` | 2026-10-29 | "I would expect some kind of small row of 1..5 radio buttons whith default 3 and one would have to click on 1 to make the prio 1 - aka the most important one" |
| v1.8-1 | `ee20b1c9` | 2026-11-25 11:16:37 | "by now hopefully any change of the prio in the discussion results into an action of the agents regardless on which object the prio has been applied troughout the e2e software development lifecycle of the features of the spool-hub . Here with let's define the meaning of the different prio numbes ..." (topic `c2838b08`) |
| v1.8-2 | `d744269f` | 2026-11-25 11:19:38 | "prio-01 must mean - start now even if you would have to stop / pause prio-04 and prio-05 and even prio-03 lanes / prio-02 start asap - as soon as resources are available - bypass others in the quer / prio-03 start as long all there is free resources available do not bypass the queue / prio-04 start when there are resources and no prio-01,prio-02,prio-03 are queueing / prio-04 [read: 05] start when there are resources and no prio-01,prio-02,prio-03 and prio-04 are queueing" (topic `c2838b08`) |
| v1.8-3 | `3ed8fd13` | 2026-11-25 | Poll `32527755` answer: Q1 "Is your table, as read above, the definition to build?" = **A Yes**; Q2 the "prio" word rule = **B Drop the word rule** (topic `c2838b08`) |
| v1.8-4 | `c6438688`, `c4fbafb5` | 2026-11-25 | "each channel should have a default prio setable in the channels settings" / "create a new discussion about the last msg , as it seems to b e a new feature" (topic `b6c7b21c`) |
| v1.8-5 | `81cbf77e` | 2026-11-25 | Poll `ab1b0c08` answer: a channel with no default set gets **3**; only **the workspace owner** may change a channel's default (topic `b6c7b21c`) |
| v1.9-1 | `9b05df65` | 2026-11-25T21:19Z | Poll `42eb27c6` answers (spec 150 v1.8): **Q6 = A** (strict queue order inside priority 3; class bands do not reorder rows inside 3), **Q7 = A** (pause and auto-resume preempted 3-5 lanes at the front of their priority), **Q8 = A** (3-5 review seats paused only as a last resort, after every other 5, 4 and 3 lane), **Q9 = B** (any queued 1-3 ask blocks 4 and 5 asks, even when held; reverses v1.8 default A) (topic `c2838b08`) |
| v2.0-1 | `fd876ec6` | 2026-11-26T05:1xZ | Poll `2846b563` answers (spec 150 v1.9 Q10-Q11): **Q10 = C** (auto-unblock launchable lower-priority asks after a grace time, e.g. 2 h, when the blocker is held on a box cordon or a vendor quota outage), **Q11 = B** (priority 4-5 review seats also wait behind any queued 1-3 ask) (topic `c2838b08`) |
| v2.1-1 | `877622f3` | 2026-11-26T10:40Z | Poll `9813894b` answers (spec 150 v2.0 Q12-Q13): **Q12 = C** ("Both a silent box and a stuck After: prerequisite" — after the 2 h grace time, a held ask on a silent/dark box or on a stuck `After:` prerequisite also stops blocking lower-priority asks, besides a box cordon and a vendor quota outage), **Q13 = A** ("Yes, it waits behind priority 4 too" — a priority 5 review seat waits behind a queued priority 4 ask when no 1-3 ask is queued) (topic `c2838b08`) |

Two readings the text alone cannot settle:

- "small forw": read as "a small form" (a compact control). The screenshot
  puts it on the row that already holds the card-clip control.
- Part 2 names four sorts, but the third is blank ("sort by  sort by
  prio"). The lane brief and g-002 (msg `873f7602`) wrote "importance"
  there. Only the owner knows: poll Q2 (section 7).

## 2. What exists on origin/master today

The panel re-read every reference of this section on `25e1686d6`; each
holds (panel.md section 1, one row per claim with its command).

### 2.1 The channel-name row (part 1)

- `wui/components/FeedHeader.vue:16-41` is the middle pane's header on the
  channel, DM and lobby pages (SPL-941). It holds:
  - the presence dot (DM, lobby);
  - the title `<h2>` (line 27);
  - the archived topic's name (lines 31-39);
  - `<CardClipControl />` at the right edge (line 40).
- `wui/components/CardClipControl.vue:9-20` is the only control on that
  row: three icon radios in one `role="radiogroup"` (line 12): titles,
  5 rows, full. Its mode is kept per browser (line 5, `useCardClip`).
- The header is used by `wui/pages/channel/[name].vue:3`,
  `wui/pages/dm/[peer].vue:3` and `wui/pages/lobby.vue:3`.

### 2.2 The topic list, its order and filters (part 2)

- The channel feed is a list of topic cards.
  `wui/components/MessageFeed.vue:21-40` hands `channel.newestFirst` to
  `LiveFeed` (line 23) and `channel.unreadFor` as `unread-for` (line 30).
- `wui/stores/channel.ts:122`: `view = channelView(messages, { search, visible })`.
- `wui/utils/channel-feed.mjs:753-756`: `channelView` keeps the cards that
  start a topic, applies the Omnibox `/search` text, and orders them
  **newest activity first** (`newestActivityFirst`, `wui/utils/feed.mjs:38`).
- `wui/components/LiveFeed.vue:299` then reorders with `useUnreadOrder`
  (`wui/composables/useUnreadOrder.ts:1-18`, SPL-2506), ranking each card by
  `cardNew.unseen` (line 295). Cards with unread go to the edge where new
  posts appear: the top for newest first, the bottom for newest last.
- Two unread counts exist: `cardNew.unseen` (the order, above) and
  `channel.unreadFor` (`wui/stores/channel.ts:725-727`, CLE-77804, the card's
  reply badge).
- The rows come from the hub's topic list. `listMessages`
  (`wui/utils/spool-client.mjs:679-690`) calls `listTopics`, which is
  `GET /v1/view/topics` (`hub/view.go:54`): 20 topics a page, newest
  activity first, with the `before=` cursor for older pages.
- That route is a **stamped view** (`hub/view.go:53-55`,
  `hub/view_stamp.go:15-20`): a repeat read answers 304 from the tenant's
  change stamp, which moves only on a write to a table carrying the
  `change_stamp` trigger (`rdb/0103_tenant_change_stamps.sql:112-149`).
- A reconnecting tab reads it with `since=` (`hub/view_delta.go:13-34`): only
  the topics changed after its cursor, from the change sources in
  `store/view_changes.go`.
- `store/view.go:34-66` `TopicQuery` has **no sort** parameter and **no
  "new" filter**; `store/view.go:69-79` `TopicRow` has **no priority**.
- The list walks `topic_heads` (spec 099, `rdb/0144_topic_heads.sql:62-81`),
  indexed `(tenant_id, last_at DESC, task_id DESC)` (line 78). Only the
  commit-time trigger writes it (spec 099 section 4.1).
- No topic list in the WUI has a filter or a sort control today:
  `git grep -lE "unreadOnly|unread_only|sortBy" origin/master -- csi-spl-wui/src`
  lists only `workspace-docs/WorkspaceGridView.vue` and
  `monitoring/token-burn/AgentBurnTable.vue`.

### 2.3 The prepend / append setting (part 3)

- Settings -> Behaviour -> "Message order", `csi-spl-wui/i18n/locales/en.json:121-126`
  (`newest_first` "Newest at the top", `newest_last` "Newest at the
  bottom"), kept on the account (`humans.message_order`, rdb 0070), read
  through `wui/utils/view-prefs.mjs:10-11` and
  `wui/composables/useViewPrefs.ts:20` (`newestLast`).
- "Omnibox position" (`en.json:127-132`) moves the composer, not the
  messages. The owner's "pre-pending or appending settings" is Message
  order: prepend = newest first.
- The precedent for "top or bottom by that setting": `BornTopics` at
  `wui/components/TopicPane.vue:30` / `:61` and
  `wui/components/LiveTopicPane.vue:30` / `:62`.
- The topic pane header (`wui/components/TopicPane.vue:17-27`) holds the
  close X, the title, the archived badge and the replies' card-clip control
  in a fixed slot (line 25, SPL-2807).

### 2.4 Priority today

- A discussion has no priority: `store/store.go:114` `Message` has none, and
  `grep -l priority rdb/*.sql` lists only the issue migrations (0047, 0054,
  0055, 0181) and the issues sort setting in 0078.
- Issues have one: `store/issues.go:60-66`, 1 the highest, 5 the lowest,
  **default 5** (rdb 0054, 0055, owner 2026-09-26). A topic's default is
  3, not the issues' 5 (D7, the owner's msg `f5ed1396`).

### 2.5 Topic writes, their policy and their live frame

- The nearest topic write is the archive:
  `PUT|DELETE /v1/messages/{msg_id}/archive` (`hub/server.go:433-434`). No
  route is under `/v1/topics` today, and every `/v1/view/` route reads
  (`hub/view.go:48-62`).
- Who may archive is the workspace policy "Who can archive topics"
  (`hub/topic_archive.go:147-152`, `mayArchiveByPolicy`, CLE-77819,
  `tenants.topic_archive_policy`, default everyone).
- The archive tells every open view by a live frame `topic_archived`
  (`hub/topic_archive.go:38`) through `fanoutTopic` (line 348).

### 2.6 How the orchestrator orders work today (part 4)

- **The spawn queue.** `store/fleet_ask.go:248-273` `askPositions` numbers
  each role's queued asks by class rank (`askClassRank`, lines 172-191:
  ci 0, a flagged row 1, refactor 2, bug 3, feature 4), then `EnqueuedAt`,
  then `AskID`. `orc/spl-spawn-queue.func.sh:22`: "The order is the hub's
  (class, then time in line)".
- **The placer** may take a lower row to keep the class bands
  (`orc/spl-spawn-place.func.sh:37-41`); ties go refactor, bug, feature,
  then the queue's order.
- **An ask has no link to a discussion uuid.** `FleetAsk.Topic`
  (`store/fleet_ask.go:44`) is a free spool task id
  (`rdb/0097_fleet_asks.sql:46`), in practice `dispatch-<topic8>`. The hub
  writes asks in `hub/box_ask.go:259` (`PutFleetAsk`).
- **The hub already resolves a short topic id**:
  `store/issue_discussions.go:102-104` `TopicsByPrefix(tenant, prefix, limit)`,
  called with limit 2 by `hub/issue_discussions.go:65` so a tie is seen.
- **Unanswered owner posts** reach the dispatcher oldest first:
  `store/fallback_postgres.go:126` `ORDER BY m.received_at, m.msg_id`
  (memory twin `store/fallback_memory.go:129`).

### 2.7 What a priority change does today (v1.8 baseline, on `7481e6cac`)

Every `file:line` in this subsection was read on `origin/master` `7481e6cac`:

- **Topic priority writes (three paths).**
  - `hub/topic_priority.go:52-88` (`handleTopicPriority`,
    `PUT /v1/topics/{task_id}/priority`): upserts `topic_priorities`,
    immediately calls `followTopicPriority` (`:83`) and `priorityToOperator`
    (`:84`, `:97-107`, copying to the operator workspace when the setter owns
    it), and fans out `topic_priority` (`:86`).
  - `hub/topic_create_prio.go:32-103` (`createPrioCut`, `createPrioSet`,
    wired from `hub/wui.go:626,666`): strips a trailing `prio:N` / `prio-N` /
    `prio N` token from a new topic's first browser post and stores N via the
    same follow + operator-copy + fanout path.
  - `hub/owner_prio_word.go:97-128` (`ownerPrioWord`, wired from
    `hub/wui.go:667` when `createPrioSet` returns false): scans any browser
    post by a workspace owner (`workspaceOwner`, `hub/blocker_issue.go:320-326`)
    or operator workspace owner (`operatorOwner`, `hub/owner_prio_word.go:91-93`)
    for any whole word in `SPOOL_HUB_OWNER_PRIO_WORDS`
    (`api/internal/config/config.go:394`, default `"prio,priority one,urgent"`).
    A hit forces the topic to priority 1 in that workspace and in the
    operator workspace (`setPrioWord`, `:132-144`) and logs moved queued asks
    (`logPrioWordAsks`, `:148-160`).
- **Propagation to issues and live lanes.**
  - `hub/topic_priority_follow.go:146-184` (`followDiscussionPriority`),
    `:192-223` (`linkedSetPriorities`), `:293-319` (`followTopicPriority`),
    `:344-370` (`agentPrioSync`): immediately on a topic priority write and
    every 5 minutes via `do_spl_topic_prio_sync`, open issues take the
    highest priority set on their linked discussions (operator issues only
    accept sets by an operator workspace owner, `:217`); a newer direct
    issue priority change keeps its own value and moves no discussion
    (v2.2, SPL-8702; the v1.3 spread, `hub/topic_priority_spread.go`, is
    gone).
  - `hub/fleet_lanes_view.go:158,172` (`lanePrio`): a live lane's priority is
    computed on read as the highest priority among its issues. **No code
    today pauses, stops or signals a running lane when a priority changes.**
- **Spawn queue ordering.**
  - `hub/fleet_ask_order.go:46-51,112-159,223-267`
    (`PUT /v1/operator/fleet-asks/{ask_id}/priority`,
    `PUT /v1/operator/fleet-asks/{ask_id}/position`, and box op
    `askPosition`): lets an operator admin set an ask's `OwnPriority` or drag
    its `QueueRank` (`rdb/0323_fleet_ask_queue_order.sql`), recording
    `queue.priority_set` / `queue.position_set` (`:42-43,205-210`).
  - `store/fleet_ask.go:274-282` (`askPrio`), `:292-310`
    (`askFillPriorities`), `:334-367` (`askPositions`, `askBefore`): computes
    effective priority (newer of `OwnPriority` vs its `Discussion`'s
    `topic_priorities` row, else `TopicPriorityDefault = 3`; a `ci` row
    always ranks as 1), then orders queued asks by
    `(askPrio, QueueRank, askQueueRank [class/flag], EnqueuedAt, AskID)`.
  - `orc/spl-spawn-queue.func.sh:56-61,123-132`: lists `acked` ("placing")
    rows first, then `queued` rows by hub `position`, printing `PRIO` (`:58`).
- **Placer room check and row selection (`orc/spl-spawn-place.func.sh`).**
  - Room check (`:294-298`, `spl_spawn_place_no_room` `:695-705`): checks the
    window ceiling (`SPOOL_AGENT_CEILING`, default 40, `:696-699`), launch
    gap (`spl_spawn_place_gap_hold`, `:713-727`), and fleet load target
    (`spl_spawn_place_pick`, `:803-805`). When there is no room, only a
    logged review seat past CPU overflow can launch
    (`spl_spawn_place_seat_take`, `:295,552-560`); **even a priority 1 ask
    holds and waits** (`:296-297`).
  - Row selection (`spl_spawn_place_band`, `:452-483`):
    1. any launchable `ci` row (`:454-459`);
    2. `HEAD` when `ci` or flagged (`urgent`/`bypass`) (`:460`);
    3. `HEAD` when `priority == 1` (`:461-464`, ahead of review seats and
       class bands);
    4. a logged review seat (`:465-469`);
    5. for **priorities 2, 3, 4 and 5**, `:472-482` sorts every queued row by
       class-band deficit `(_t, -_s, _o, .position)` **without checking
       `.priority`**. Consequently, today:
       - a priority 2 ask does **not** jump ahead of bands or lower-priority
         under-band rows;
       - a priority 4 or 5 ask in an under-band class (e.g. `refactor`) can
         launch ahead of a queued priority 2 or 3 ask;
       - priority 3 asks are reordered by class bands rather than running in
         queue order.
- **Channel settings today.**
  - `channels` (`store/channels.go:88-107`) has no `default_priority` column.
  - Per-channel settings live in `ChannelPropertiesDialog.vue:303-398`
    (Settings tab: open invite, AI agents switch via `hub/channel_ai_agents.go`,
    box pins via `hub/channel_box_pins.go`) and the workspace-wide table in
    `wui/pages/tenant-settings/channels.vue:13-65`
    (`GET /v1/tenant/channels`, `hub/tenant_settings.go:358-401`).
  - Workspace ownership is checked by `s.workspaceOwner(ctx, tenant, hum)`
    (`hub/blocker_issue.go:320-326`, reading `acc.TenantOwner`) on the hub
    and `ownerAllows(access.me)` (`wui/utils/access.mjs:108-111`, reading
    `me.tenantOwner`, normalized from `/v1/view/me`'s `tenant_owner` at `:42`;
    it fails open when `me` or `me.permissions` is missing, so the hub's 403
    is the real enforcement gate) in the WUI.

## 3. Design

### 3.1 Part 1: the topic-list control on the channel header

- A new lazy component, `wui/components/TopicListControl.vue`, drawn in
  `FeedHeader.vue` before `<CardClipControl />`, on the channel, DM and
  lobby pages.
- **Two rows (v1.5, SPL-5349).** Row 1 is the full channel name: it wraps,
  never cut. Row 2 (`.feed-header__row2`) holds the filter and sort at the
  left and the card-size control at the right; their popovers open toward
  the row's end.
- **Hidden while scrolling (SPL-5380, owner t1 56f50ebb msgs 859f9742,
  6b4f264b).** On a phone row 2 of this header and of the open topic's
  header (the priority bar and the card-size control) goes and comes with
  the section strip and the logo bar, on their one state
  (`data-mobile-strip-hidden`, `layouts/default.vue` `stripAway`), no
  listener of its own; a row holding the keyboard focus stays. A desktop
  hides nothing on a scroll, so the row stays there. The Issues page's
  card-size control, beside an open issue's Discussion | History tabs, goes
  the same way on the same state; the tabs stay (SPL-7111). It is hidden
  with its box kept, as on the History tab, so a tab switch that scrolls the
  page moves neither the tabs nor the control. Tests:
  `csi-spl-wui/tests/e2e/prio-cardsize-scroll-hide.test.mjs`,
  `csi-spl-wui/tests/e2e/issues-crud-modal.test.mjs` (K4).
- **Sizes (v1.5).** The card-size control (`CardClipControl.vue`) is drawn
  30% lower and narrower than before, in this header and in the
  topic's: cells 26 x 16 px on the desktop (was 33 x 24), 35 x 30 on a phone
  (was 44 x 44), so the control is 80 x 18 and 107 x 32. The filter and sort
  buttons take the same size (26 x 18, 35 x 32). On a phone each still has
  a 44 px tall target that stands out of the drawn cell; the target is the
  cell's width (35 px, not 44 as SPL-989 had), so 44 px holds for height
  only. Under 360 px the card-size control's cells are 29 px wide (89 x 32),
  so the topic header's row 2 keeps one line (section 3.3).
- Two icon buttons; each opens a small popover of native radios in one named
  group, as CardClipControl does (Tab lands on the group, the arrows move,
  Escape closes).
  - **Filter**: New / All.
  - **Sort**: Last update / Messages / Priority (no third sort, D12).
- An icon shows a dot when its choice is not the default (All, Last update),
  so a filtered list never looks like a short list.
- It loads lazily (`LazyTopicListControl`) in a fixed-size slot, as
  `TopicPane.vue:25` does, so the shell's initial chunk does not grow
  (spec 027 `ci_initial_gzip_kb`) and the title does not jump.
- **The choice is kept per browser**, like the card-clip control beside it
  (panel D6): no account field, no API, no migration.

### 3.2 Part 2: filters and sorts

- **One pure function**, `topicListView(rows, { filter, sort, unreadOf, countOf, priorityOf, lastOf })`
  in `wui/utils/topic-list-order.mjs`. `channelView` keeps its job (the
  cards and `/search`); `MessageFeed` passes its output through
  `topicListView` before `LiveFeed`.
- **Filter New** keeps the cards with unread messages (panel D5). `unreadOf`
  is `cardNew.unseen`, the count that marks a card unread, so New keeps
  exactly the marked cards.
- **Sorts**; ties go by last update, the last updated first (within one
  priority the last updated is on top, in both directions), then
  `task_id`, so the order is stable. Under Last update that tie-break is the
  key and turns with the direction.
  - Last update: `last_ts` (today's order).
  - Messages: the topic's total count (`channel.repliesFor`, the hub's
    `count`).
  - Priority: 1 first, 5 last; a topic nobody set is 3, between a 2 and a
    4 (D7).
  - No third sort: poll Q2 was answered A (D12).
- **Direction, ascending or descending, per sort key** (SPL-9144, owner
  HUM-10, t1 3228bb21, msgs 523551f5 and 2766b832: "use simple filled
  triangle controls for that", "once clicked it will change to the triangle
  to the other direction , but the radiobutton will stay"). In the sort
  popover each option has one filled triangle beside its radio, up for
  ascending, down for descending. A click, or Enter / Space on the focused
  triangle, flips that key's direction and the drawn order; the checked
  radio does not move and the popover stays open.
  The direction is read literally from top to bottom (SPL-9666, owner t1
  `8359ccff`, msgs `5efe624f`, `7bdd8636`, `0209f025`): Priority ascending
  = 1 at the top, Last update descending = the last updated at the top. A
  key nobody chose a direction for in this list starts from the person's
  own setting "Message order" (`useViewPrefs`): newest first starts Last
  update, Messages and Created descending and Priority ascending; newest
  last starts each key the other way, so an untouched list is drawn as
  before. A direction chosen in the list overrides that setting for this
  list, and changing the setting later moves only the keys nobody chose.
  The rows `topicListView` returns are the drawn order: `LiveFeed`
  (`ordered`) does not turn them again for newest last. The triangle shows
  the drawn direction, also when it comes from the setting. Only the
  chosen directions are kept per browser, one JSON object in localStorage
  `spool-topic-list-sort-dir-chosen` (`useTopicListChoice`; SPL-9144's
  `spool-topic-list-sort-dir`, which held all four keys, is no longer
  read). A direction other than the start direction lights the sort icon's
  dot and flashes the loaded-topics snackbar, as a key change does. Cases
  in `csi-spl-wui/tests/unit/topic-list-sort-dir.test.mjs`,
  `csi-spl-wui/tests/e2e/topic-list-control.test.mjs` (SPL-9144) and
  `csi-spl-wui/tests/e2e/topic-list-sort-unread.test.mjs` (SPL-9666).
- **Unread does not move a discussion in a channel's list** (SPL-9666,
  owner t1 `8359ccff`, msg `7040e142`, which ends panel D9 for this list):
  the chosen sort alone decides, in all four sorts and both directions, the
  untouched default (Last update) included. "If there is a discussion with
  priority 5, which does have messages, it should not appear before a
  discussion with priority 2, which does not have messages" (msg
  `0d45590f`). Unread cards keep their mark, their counts and the New
  filter. The reader's own new discussion stays pinned at the edge new
  posts go to (spec 189 `pinEdge`). The sidebar, the replies inside an open
  discussion, direct messages, `/tag/` and search keep unread at the edge
  (SPL-2506).
- **Scope: the whole list under Priority** (v2.7, SPL-9668, owner t1
  `8359ccff`, msg `5efe624f`; it ends panel D1's limit for this sort). The
  hub sorts: `GET /v1/view/topics?sort=priority&dir=asc|desc` (view-v1
  section 4.3) lists every discussion of the channel, priority 1 first
  (`asc`, the default) or 5 first (`desc`); a discussion nobody set is 3;
  inside a priority the last updated is first, then `task_id`. Its `next`
  cursor carries the priority it stopped in, so scrolling goes on in that
  order with no gap and no repeat; a cursor of the other sort is refused
  (`400 bad_cursor`). The hub reads the list priority by priority
  (`TopicQuery.PriorityBand`, `hub/topics_sort.go`): a priority other than
  3 is the discussions of its `topic_priorities` rows, 3 is every other
  discussion, each read newest first on the existing walk or head read, so
  the read rights and the archive rule are the list's own. The archive rule is
  asked with two index probes a discussion (SPL-9757); as one `OR` it read
  every archived message of the workspace for each discussion of the priority.
  Without `sort=`
  (or with `sort=last`) the answer is byte for byte the one before. Measured
  on the test database (SPL-9668, see the commit): no new index.
  The web page reads a discussion no page brought on its own, once, when a
  live message or a priority change names it (`stores/channel-place.ts`).
  One found archived, or with no line in this channel, is not read again at
  its next message (SPL-9758: it was, 50 reads for 50 messages); one whose
  read failed waits 10, 30, 90, then 300 s, each from half to the whole of
  it. The memory (500 discussions at most) ends when the list is read again
  (another channel, sort or direction, a reload); a reconnect ends it for
  those found empty; a restore from the archive or a move ends it for that
  discussion, which is read once more and appears at once.
  Messages and Created stay client sorts over the loaded pages: neither
  splits into a few bands, so each would read every discussion of the
  channel (D1's reason holds for them).
- **Scope: the loaded pages** (panel D1), for Messages, Created and the New
  filter. The feed holds the newest pages
  (20 topics each, more on scroll). A sort or the New filter covers what is
  loaded. When an older page exists, a snackbar says "Sorted: the N topics
  loaded"; under New it says "Showing new among the N topics loaded". It
  shows for 1.5 s on each change of the sort, the filter or the loaded
  count, then goes: never a permanent line (SPL-6605, owner HUM-10, t1
  0e00285a, msg 01140272). No API change for part 2.
- **The issue's card lands at the top** (SPL-10189, owner HUM-10, t1
  `f0f7e37b`, msg `3f0e8c43`): the discussion icon of an issue
  (`IssueTopicLink.vue`, `/channel/issues?topic=<task_id>`) puts exactly that
  issue's card at the top edge of the #issues list, fully visible, also when
  the person reads newest last, and the feed stops following its bottom so a
  row drawn later does not move it (`MessageFeed.vue` `landAtEnd`,
  `parent-section-open.mjs` `landCard`). Other channels keep the reader's edge.
  Open: newest first, a card past the windowed feed's first 120 rows still
  slides 67..115 px down after the landing (`useFeedWindow`), a follow-up.

### 3.3 Part 3: a priority per discussion

**Data** (panel D2).

- Migration `rdb/0214_topic_priorities.sql` (next free on `25e1686d6`, last
  is `0213_box_locks.sql`; check again at build): table `topic_priorities`,
  one row per topic someone set: `tenant_id`, `task_id`, `priority`
  (`CHECK (priority BETWEEN 1 AND 5)`), `set_by`, `set_at`; primary key
  `(tenant_id, task_id)`.
- No row = priority 3 (D7). There is no "clear": setting 3 is the
  default, so every change is an upsert and leaves a `set_at`. The default
  is not stored: changing it rewrote no row (v1.1).
- RLS and roles as for `topic_heads` (spec 099 section 3.4).
- **The `change_stamp` trigger** (`rdb/0103:112-149`) goes on the table, so
  a set moves the tenant stamp and a stamped repeat read does not answer 304
  with the old order (panel F1).
- Not a column on `topic_heads` (only the head trigger writes it, spec 099
  4.1) and not on `messages` (a topic's priority is not one message's).

**Store.**

- `store/topic_priority.go` (interface, validation 1..5),
  `store/topic_priority_postgres.go`, `store/topic_priority_memory.go`.
- `SetTopicPriority(tenant, taskID, prio, by, at)` and
  `TopicPriorities(tenant, taskIDs) map[string]int` (absent = 3).
- The list reads a topic's priority inside `summary()`, the row statement
  spec 099 5.2 runs for the page only: one primary-key probe of
  `topic_priorities` per row, into `TopicRow.Priority`. A topic read takes it
  in the topic door's batch (`TopicAccess.Priority`). Built so at B3: a
  separate `TopicPriorities` call per read was one more DB round trip and
  failed `TestRoundTripsPerRequest` (2/1, 3/2, 3/2 against the budgets;
  dispatch holder c-002, msg `b29b98fe`).
- `store/change_stamp_test.go:21-25` `stampTables` gains `topic_priorities`;
  its `TestChangeStampTriggerCatalogue` (line 43) fails when the trigger and
  the list part.
- `store/view_changes.go` and `view_changes_postgres.go` gain a change kind:
  a `set_at` after the cursor lists the topic in a `since=` delta (panel F2).

**API** (panel D10).

- `PUT /v1/topics/{task_id}/priority`, body `{"priority": 1..5}`. 200
  answers `{task_id, priority, set_by, set_at}`. 400 outside 1..5.
- The read door first: a caller who cannot read the topic gets 404, as on
  `GET /v1/view/topics/{task_id}`.
- Then the workspace policy "Who can archive topics"
  (`mayArchiveByPolicy`, `hub/topic_archive.go:147-152`) decides who may
  set it: 403 `not_allowed` otherwise (panel D8). No new setting.
- The rows of `GET /v1/view/topics` and `GET /v1/view/topics/{task_id}`
  carry `priority` (1..5; 3 when nobody set it).
- A live frame `topic_priority` (task id, priority), sent through
  `fanoutTopic` (`hub/topic_archive.go:348`) as `topic_archived` is, updates
  every open view of the topic and the list without a refetch.
- `hub/openapi.json` documents the route and the field (spec 104).

**WUI.**

- `wui/components/TopicPriorityChooser.vue`: a native `<select>` dropdown
  (`data-testid="topic-priority-select"`, options `1`..`5`, default `3`;
  SPL-7386, owner HUM-10, 2026-12-06, t1 `4192be46`: "The prio must be a
  Dropbox", replacing the v1.5 1..5 radio row). A change saves at once; a
  failed save puts the old value back and says why (`topic.priority.failed`).
  On a phone (`<= 820 px`) the dropdown is drawn 32 px tall, as the
  rows-per-view control is, and its box is a 44 px tap target (SPL-7412):
  transparent top and bottom borders, undrawn, the way that control's
  invisible radios stand out of its cells.
- **Where (v1.5, SPL-5349; one-row bar SPL-7386).** In `TopicPane.vue` and
  `LiveTopicPane.vue` the topic header has row 1 (title + Pause control) and
  ONE control row under it (`.topic-head__row2`): left to right (SPL-9331),
  the `prio:` label and prio dropdown (`TopicPriorityChooser.vue`), the `+T`
  tags toggle/save button (`TopicTagsBar.vue`), and at the far right the replies'
  rows-per-view control (`CardClipControl.vue`), in both Message orders.
  Tags stay hidden until `+T` is clicked. On mobile (`<= 820 px`), the Pause
  agents button and its surrounding header gap/padding use half the previous
  horizontal white space so the title runs closer to it (SPL-7386).
- **The open discussion's title and its rows (SPL-9331, SPL-9540, owner
  HUM-10, t1 `96cccb6b`, 2026-12-23..26).** The newest word wins:
  - **Colour, phone and desktop.** Msg `0850da09`, option A: "White title and
    white link on a lighter box than now: the medium purple of the unread
    badges, and each theme's own such colour". The title's background is
    `--color-accent`, its text and its link to an issue
    (`.topic-heading__issue`: visited, hovered, focused too)
    `--color-on-accent`, the two tokens of `.badge-unread`. In the dark theme
    that text is dark on a bright fill. Contrast
    (`tests/unit/theme-contrast.test.mjs`): dark 11.29, light 3.16,
    light-violet 6.13, light-green 5.64, light-yellow 6.26, light-orange 5.68,
    light-red 6.30. The light theme is under the 4.5:1 of its size, as its
    buttons already are; it is pinned there and cannot fall further.
  - **Two lines at most, phone and desktop.** Msg `3948f4f5`: "the title for
    arn discussion MUST not be more than 2 lines". A tap or click (Enter or
    Space on the focused title) shows it whole, the next cuts it again; its
    `title` attribute always holds it all.
  - **Desktop, three rows (SPL-9685, 2026-12-26).** Msg `44f9496c`: "Also on
    the desktop the prio controls should be 3 mm on the right o the +T button
    and the pause and the archive buttons should be in the stripe of the
    isssues but right alighed"; msg `7b87d32b`: "the archive should be the
    most right alighen an d the pause button should be 3 mm on the right of
    it"; the order of `prio:` and `+T` stays the phone's (form `3fbf70e0`,
    answer A).

    | row | left to right |
    |---|---|
    | issues row (`.topic-band`, `TopicHeadBand.vue`, both panes) | the issues' line; at the right end pause, `3mm`, Archive, Archive last. The Paused and Archived badges take their button's place |
    | title stripe (`.topic-head__bar`) | the close X at the chosen side (Mac: first, Windows: last), a thin line, the title; SPL-9804, below |
    | buttons (`.topic-head__row2`) | `prio:`, `3mm`, `+T`; at the right end the pane buttons and the height cells |

    The issues row stays with no linked issue, and starts and ends at the
    header's edges (SPL-9804; before, a Mac-side X stood at its left end,
    SPL-9147). With newest last the header is at the pane's bottom (SPL-7335)
    and the issues row stays at its top, with the X on it on either side: on
    the Mac side the issues' line starts 1.5 x the X's width right of it
    (spec 153 section 3.5), a Windows-side X
    is the corner and Archive ends `3mm` left of it. A row up to 560 px
    wide shows pause, or the Paused badge, as its icon and Archive with its
    word, up to 400 px both as icons (name and hover title stay); an issues'
    line without room ends in an ellipsis. This replaces SPL-7707's Archive after the title and
    pause in the card menu only (the menu keeps its entry), and SPL-9331's
    `0.5cm` before `+T`.
    Before that, SPL-9331: the controls go under the title. Msg `6ba395e8`: "the T+ icon should be bellow
    the title line and the prio should be 0.5 cmd after it to the right"; the
    order is msg `f7279fac`: "A — The same as on the phone: prio, then +T".
    No Back button.

    **The X in the title's stripe (SPL-9804, 2026-12-28).** Msg `f3bd3264`:
    "on the desktop the x button should be in the stripe of the title with a
    similar type of formatting how it is on mobile with the back button". The
    title and the X stand on one fill, the X at the side of the person's
    Mac / Windows choice, the phone's thin line (`24px` high) between them. One
    CSS rule draws this X and the phone's Back (SPL-9727, below); here the
    circle is `26px` in a `32px` target. The channel's pane and the lobby's
    pane are the same. With newest last the stripe is at the pane's bottom, so
    the X stays in the pane's top corner (SPL-7534) with the same round look,
    its edge there in `--color-accent`.

    | state | drawn |
    |---|---|
    | rest | as Back at rest |
    | mouse over it (msg `a5ede306`: "add the onhover effects on the x button") | the fill 65% of the way from `--color-accent` to `--color-accent-pressed`, the X `--color-on-accent`, in `120ms`; not on a touch screen, so a tap leaves nothing behind |
    | keyboard focus | as with the mouse over it, plus one ring in the target |
    | pressed | as Back pressed: the full `--color-accent-pressed`, a tenth smaller |
    | clicked (msg `46c385e4`: "a very quick one, on the click") | it shrinks and springs back while its fill flashes, `120ms`, then the pane closes |

    Enter, Space and `Shift` + `W` play the same animation; Escape closes at
    once. A timer closes the pane, not the animation's end
    (`composables/useCloseFlash.ts`). A second click meanwhile does nothing
    more, and a discussion opened meanwhile stays open. With "reduce motion"
    there is no transition and the pane closes at once. The operator's pane
    has no stripe and keeps its plain X.
  - **Phone (<= 820 px), three rows.**

    | row | left to right | his words |
    |---|---|---|
    | issues stripe (`.topic-band`) | the issues' line; at the right end pause, `3mm` (SPL-9685), Archive, the last ending `2mm` from the screen edge | `49555bc5`: "on the same stripe where the 32 issues, 28 open, is, so that they will be right-aligned on the screen, starting 2 mm from the screen edge" |
    | title stripe (`.topic-head__bar`) | Back at its left edge, then the title; the stripe `1mm` to `1mm` of the screen edges | `82ee21f2`: "the title should cover the whole width of the mobile screen, minus 1 mm from the left and the right"; `f7fde9cb`: "now the back button must be in the title stripe on the leftmost side" |
    | buttons (`.topic-head__row2`) | `prio:` at the left edge, `+T`; at the right end the three height cells | `977b4350`, below |

    **Back in the title's stripe (SPL-9713, 2026-12-27).** Msg `f7fde9cb`:
    "Looks much better, but now the back button must be in the title stripe on
    the leftmost side." Back and the title stand on one fill
    (`--color-accent`), with round corners at the stripe's ends only; Back is
    a `44px` target, vertically centred, the title
    right of it (mirrored right to left). Back is the title's sibling, never
    inside it: a tap on Back leaves the discussion and does not open the
    title. This replaces, on the phone, msg `12250a1a` ("the back button
    should be in front of the prio controls on the next row", SPL-9331) and
    the `4mm` between Back and the `prio:` label (msg `6d307d4f`, SPL-9683).

    **Back looks like a button (SPL-9727, 2026-12-27).** Msg `91cd73f6`:
    "The back button must also be with an alternative color." Msg `857fabc0`:
    "And we must figure out some kind of way to actually make it clear that
    this is a button." Msg `094b1de9`: "There should also be one small
    vertical bar next to the one which is defining the back button in the
    title. It should not be an exactly white button, but a slightly darker
    color than the white within the same scheme, so that it will define the
    back button properly. The back button should be a slightly different color
    than the actual title." On the phone, in every pane with the stripe (the
    two topic panes and `TopicPaneWait.vue`), one rule for all themes:

    | state | drawn |
    |---|---|
    | rest | a filled circle of `34px` in the middle of the `44px` target: the fill `--color-on-accent` with 15% of `--color-accent` mixed in, a `2px` edge in `--color-on-accent`, the arrow `--color-accent-pressed` |
    | pressed | the colours turn around: the fill `--color-accent-pressed`, the arrow `--color-on-accent`, the same edge, and it is a tenth smaller |
    | keyboard focus | one ring round the circle, inside the target, in `--color-on-accent` (`--focus-ring` is too close to the stripe) |
    | forced colours | the system's colours; the circle's edge, the arrow and the line are drawn |

    The line is `1px` wide and `30px` high, `--color-on-accent` with 30% of
    `--color-accent`, with `1px` before it and `2px` after it besides the
    circle's and the title's own room. It is decoration, drawn in CSS: not
    read out, not part of Back or of the title for a tap; mirrored right to
    left.

    The whole `44px` target takes the tap, not the circle alone. The stripe is
    no higher than before; the title gives up `4px`, the line and its room. The
    arrow on the fill and the circle's edge on the stripe are at least 3:1 in
    every theme (the lowest is light: arrow 3.69, edge 3.16). The fill itself
    is 2.68 on the light theme's stripe: there white is only 3.16, so no
    visible tint reaches 3:1, and the edge is what holds it. The other pages'
    Back is unchanged.

    **The buttons row's spacing (SPL-9683).** Msg `977b4350` (2026-12-26):
    "The prio label should be 0.5 cm after the back button. The prio drop box
    should be 2 mm after the prio label, and then 2 mm more, and there should
    be the +T button. Then, on the same row, should be the page sizing
    controls." Msg `7d0588ff`: "the title should be only two rows high"
    (the 2-line cut above). Msg `6d307d4f` (21:17Z) changed two of the gaps:
    "The space between the prio label and the back button should be 4 mm, and
    the space between the +T and the draw box should be 3 mm." So, since
    SPL-9713 took Back off this row: the label to the dropdown `2mm`, the
    dropdown to `+T` `3mm`, the height cells at the right end of the same row, one row at 320..430 px and root fonts
    16..20 px. This replaces, on the phone only, SPL-9331's `0.5cm` between
    the priority and `+T`; SPL-9685 does so on the desktop.

    With no linked issue the issues stripe stays, with only the two buttons, so they
    never move. The Paused badge takes pause's slot and the Archived badge
    Archive's. The open tags wrap under the buttons row.
  - **Nothing jumps** while the lazy parts mount (SPL-9295, SPL-9364): the
    issues stripe, both its slots, the priority's width (`.prio-slot__room`) and the
    height cells' slot are there from the first frame.
  - **While scrolling, on a phone** (`data-mobile-strip-hidden`, SPL-5380,
    SPL-9713). Msg `abcb5e00`: "both the post discussion and the archive
    discussion icons: the whole stripe should disappear while scrolling too."
    A scroll down takes the issues stripe (pause, Archive) and the whole
    buttons row away with the bars; the title's stripe with Back stays. A
    scroll up, or the top, brings all back. A row that holds the focus stays.
    A list that would no longer scroll once the bars and rows gave it their
    height hides nothing, on any page (before, a list 20 px longer than its
    box lost the bars for good).
    This replaces SPL-9331's Back that kept the buttons row's line open.
  - The DOM order is the drawn order, so keyboard and screen reader follow it.

  Tests: `tests/e2e/open-topic-title-rows.test.mjs`,
  `tests/e2e/topic-close-x-bar.test.mjs` (the X, SPL-9804),
  `tests/e2e/topic-pane-title-fits.test.mjs`,
  `tests/e2e/phone-topic-head-compact.test.mjs`,
  `tests/unit/feed-header.test.mjs`. This replaces the selected card's
  background (msg `539c1caf`), SPL-9150's band and `+T` on the title's line.
- **The same box in the header of a conversation and a channel (SPL-9801,
  owner HUM-10, t1 `88cf7e74`, 2026-12-27).** Msg `0f227804`: "I like the new
  style of the title of the topics: this type of three colors, one dark,
  white, and then slightly darker than white. This is the style to be applied
  to the core elements of the UI." Msg `cb00cc4b`: "In the messages, this
  should be the name of the agent or the person to whom one is messaging."
  Msg `9a6c8314`: "Also, the channel title should have the same stripe and
  back button as the topic title in this view." Row 1 of `FeedHeader.vue` is
  `.topic-head__bar.feed-header__bar`; the colours are main.css's, with the
  discussion's title, and exist once.

  | header | in the box, left to right (mirrored right to left) |
  |---|---|
  | conversation (`/dm/<peer>`) | Back and the line (phone only), the presence dot, the name; the status words under the name on a phone, beside it on a computer; on a computer with an archived discussion open, its title and the Archived badge at the right end |
  | channel | Back and the line (phone only), `#channel`, the round + |
  | `#lobby` | as a channel, with its connection dot and no +: it stands in the list of channels as one of them |
  | tag listing (`/tag/<a>,<b>`) | no box, the plain row as before |

  - **Phone:** `1mm` to `1mm` of the screen edges, 44 px high with a name of
    one line; a longer name wraps and the box grows (SPL-5349). **Computer:**
    no Back, the header's height unchanged; the box reaches 8 px past the
    words, so they stay where they were.
  - **The presence** keeps its fills, rings and words. The dot has a rim in
    the text's colour, a manual status' ring one on both its sides: fill,
    ring, rim and box are each at least 3:1 on the next in every theme (the
    lowest is light: ring 3.06, rim 3.16). Forced colours keep the dot's own.
  - **The words and the Archived badge** have the title's text colour, so its
    contrasts above; the light theme's is 3.16, under the 4.5:1 of its size.
  - **The +** has the look of Back's button (the `--bar-btn-*` properties of
    `.topic-head__bar`: fill, sign, edge), its size and its 44 px tap box as
    before. The docs page's +, on no box, keeps its lighter accent.
  - Row 2 (filter, sort, select, card height) is unchanged, under the box.

  Tests: `tests/e2e/feed-header-title-bar.test.mjs`.
- **The same box over the channel list (SPL-9840, owner HUM-10, t1
  `88cf7e74`, 2026-12-28).** Msg `6debf6af`: "Also the control of the tabs in
  the chanels must have the same design as the topics title". Msg `870c3145`:
  "And the same behaviour on scroll". The row of the tabs Channels and Tags
  (`ChannelSidebar.vue`, `.sidebar-head.topic-head__bar.list-head`) is the
  discussion title's box; its colours are main.css's and exist once.
  - **In the box:** Back and the line (phone only, and only while there is a
    way back), the two tabs, the round + of a channel's header
    (`HeaderPlusButton.vue`). The + is not there on Tags, nor for a reader who
    may not create a channel; the tabs then take its room.
  - **The chosen tab** has the fill and the sign colour of Back's button
    (`--bar-btn-bg`, `--bar-btn-fg`) and is bolder; the other has the title's
    text colour and no fill. The outline round the two tabs is gone. The
    keyboard ring is in the title's text colour. In forced colours the chosen
    tab has the system's highlight. The contrasts are the title's: the light
    theme's are under 4.5:1 (3.16 and 3.69), every other theme's above.
  - **Phone:** `1mm` to `1mm` of the screen edges, 4 px above and under, 44 px
    targets. **Computer:** no Back, the row's height unchanged.
  - **Scroll, phone, level 1:** a scroll down of the list hides the logo bar
    and the section strip, a scroll up brings both back. It is the one state of
    the other levels (`stripAway` in `layouts/default.vue`), with its
    reader-only and short-list rules. Only the strip goes, not the sidebar it
    is a part of: the list and its box stay, take the room and stay live, 4 px
    from the top plus the safe area. The rule holds for the list of every
    section at level 1 (`.sidebar-scroll`: Messages, People and the others). A
    tap on a tab or a filter over the list brings the bars back, as the list it
    shows may be too short to.
  - **Help text of a tab (SPL-9913, msg `c2e5e45a`: "It should show only on
    hover").** It opens while a mouse pointer rests on the tab or the keyboard's
    focus is on it, and goes when either leaves. Not by a tap: a touch browser
    keeps `:hover` on the element last tapped, so the hover rule is off where
    the main pointer is a finger (`(hover: none) and (pointer: coarse)`, as for
    the X above). A screen reader has the text always (`aria-describedby`).
  - **Messages (SPL-9899).** Msg `cd4230ba`, with a phone screenshot of that
    section: "Add the same element in this view." The title over its list is
    in the same box by the same rules (`.list-head`), in the weight of a
    channel's title in its bar, no small capitals; its size is that title's on
    a phone and the tabs' on a computer, where two lines fit in the box's
    height. From one section to the other nothing moves. Only a sidebar
    dragged under about 200 px breaks the longest words (Polish, Ukrainian)
    onto a third line, and the box grows by it. The title's
    help opens on hover, on keyboard focus and on a tap; on a phone a tap
    elsewhere or a swipe over the list closes it.
  - The heads of the other sections look as before.

  Tests: `tests/e2e/topic-tags-sidebar.test.mjs`.
- **The phone's compact header (SPL-7320, owner HUM-10, t1 `2c9c1224`
  "mobile view", msgs `e2a819c3`, `bb5adf55`, `24f7aff9`).** "The title
  should be on top. The pause agent should be just the pause button, no
  text there. The text needs to be below the title, and the title and the
  text should not take more than 25% of the screen." On a phone (<= 820 px)
  Pause is its icon alone (`TopicPauseControl.vue`; "Pause agents" stays its
  name, and the header's Paused badge keeps its words for screen readers
  only). SPL-9331 above gives the rows and the 2-line cut (3 lines before).
  A keyboard reaches the title's toggle: the title is a focusable button
  (`tabindex` 0, `role` button, `aria-expanded`), on the desktop too since
  its title is cut as well. The
  header is at most 25% of the screen height, measured as its own height:
  the app's top bars above it already take 119 px of a 390 x 844 phone, so
  its bottom edge cannot be. The tag adder
  (`TopicTagsBar.vue`, phone and desktop) reads "+T", no word ("Add tag" is
  its name), a pill 1.125rem tall in the fill, text colour, shadow and hover
  of the + of a header without a box (`HeaderPlusButton.vue`, SPL-6883);
  on a phone its 44 px tap box is an invisible `::before`.
- **Size (v1.5).** The bar is the card-size control's size (section 3.1):
  cells 26 x 16 px on the desktop, so 132 x 18; 35 x 30 on a phone, so
  177 x 32 (SPL-5288's phone bar was about 64 x 14, centred). Each value
  keeps a 44 px tall target on a phone, its invisible radio standing out of
  the drawn cell, near-square at the smallest token radius (a 50% round
  radio is hit-tested as an ellipse, only 4-6 px wide near its top and
  bottom); row 2 stays 44 px tall so nothing covers it. Where the row is
  short (a 320 px phone, or a long label such as el "προτερ:" or tr
  "öncelik:" at 360) the bar's cells narrow, down to 26 px, before the row
  would wrap: label, bar and card-size control stay one 44 px line in every
  locale (R7 c-235 N1).
- **The label** reads "prio:" (`topic.priority.short`): lower case, a colon
  after it (the owner wrote "semicolon"; ":" is how a label reads, a
  one-character change if ";" was meant). Each locale has its own short
  form, lower case where the script has case, a colon after it.
- **A saved pick** shows "✓ N" right of the bar for under 1 s (where it
  would meet another control of the row, e.g. the card-size control on a
  360 px phone, it is drawn in the label's place instead and the label
  steps aside while it shows; R7 c-235 W1): visible,
  then a CSS opacity fade, removed at 800 ms. It is out of the flow (no row
  height, nothing jumps). With `prefers-reduced-motion` it does not fade and
  is still removed at 800 ms. Screen readers hear "Priority set to N."
  (`topic.priority.saved`, a `role=status` line drawn for them only). A
  failed save keeps its visible error line.
- The note chooser (`NotePriorityChooser.vue`, spec 155) draws the same bar
  and the same "✓ N" and stays right of the note's title (room for the
  check is kept at its right); on a phone its label is kept for screen
  readers only (SPL-4893).
- `wui/utils/spool-client.mjs` gets `setTopicPriority(taskId, prio)`;
  `wui/utils/spool-client-mock.mjs` its mock.
- **The topic card shows its priority as a small label**, `P1` to `P5`, so
  a list sorted by priority shows why (panel D11; where and when: B8b).
  `wui/components/MessageCard.vue`.
- **B8a, the list's sort picks the label or the time** (SPL-9665; owner
  HUM-10, t1 8359ccff, msg `5cbde351`): a channel's discussion list sorted
  by Priority shows no update time; in every other sort it shows the time
  (the label is there in every sort, B8b). "Sending" and the
  awaited-reply mark stay in every sort. MessageFeed hands the sort to the
  cards through LiveFeed (`listSort`); an open discussion, `/tag/`, search,
  Favorites and a direct message pass none and keep their times. Test:
  `csi-spl-wui/tests/e2e/topic-list-time-or-prio.test.mjs`.
- **B8b, the label stands where the checkbox appears** (SPL-9686; owner
  HUM-10, t1 8359ccff, msg `5ee7ac63`: "displayed constactly in the same
  place where the checkbox of a discussion first msg card appears , yet on
  hover and on select the prio should get hidden and the checkbox should
  appear"):
  - every opening card has its label, the default `P3` too, in every sort
    and on every page that draws the card; it left the card's header line;
  - its centre is the centre of the select box (spec 186 4.1): under the
    avatar, on the card's vertical centre. It takes no pointer;
  - hover, keyboard focus in the card, or a selection show the checkbox
    instead, never both and never neither. A card with no checkbox (an open
    discussion, `/tag/`, a direct message) keeps the label;
  - a phone has no hover: the label shows until a selection starts. The text
    under the header stays right of the label at all times, so a selection
    moves nothing and no text runs under the label. A reply has no label and
    keeps the whole width;
  - on a phone that text (tables, files and the clip too) starts 25 px from
    the screen edge, half of the 50 it had (SPL-10192; owner HUM-10, msg
    `e01b4ba9`: "two times narrower than now"). The label is drawn at most
    11 px to fit, the checkbox keeps a 24 px wide target, and the avatar and
    the header line stay where they were;
  - a long press on any word of a phone card's text stays the browser's own
    (it selects the word). The text is a touch target of its own, so Chrome
    does not move a touch on its first line onto the kind icon above it
    (`csi-spl-wui/tests/e2e/phone-longpress-select.test.mjs`, 390 and 360 px);
  - a screen reader reads "Priority P2" (it stays readable while the checkbox
    covers its place). Case C315.

#### 3.3.1 A priority typed with the new topic (v1.7, SPL-6145)

The owner (t1 0f457318, msg `c94e2d29`): "I should be able during the
creation of a topic to just write prio:01, prio:02, prio:3, prio-04, or prio
5 at the end which will override the default prio-03 for the new topic".

- **Where**: the hub's browser send (`hub/wui.go` `wuiSend`, code
  `hub/topic_create_prio.go`), before the envelope, so every WUI page that
  opens a topic is one place. A box or CLI post is signed by its box; the
  hub does not change its body, and it sets nothing.
- **The token**: at the very end of the post, after white space or a line
  break, any case: `prio:N`, `prio:0N`, `prio-N`, `prio-0N`, `prio N`, N
  1..5. Anything else is plain text and the default 3 stays: `prio:0`,
  `prio:6`, `prio:10`, `prio: 2`, the token mid-text or glued to a word, in
  a `> ` quote line or in code, or a post that is the token alone.
- **Only the topic's first post** (a resend of that same `msg_id` too); a
  reply never changes the priority, and keeps its text as typed.
- **Who**: as the PUT, the poster being the starter: a member session, not
  a demo visitor, and "Who can archive topics" (`mayArchiveByPolicy`). A
  poster who may not set it keeps the token as text.
- **Then**: the post is stored without the token, and the topic gets the
  priority as on the PUT: `followTopicPriority` (issues and lanes),
  `priorityToOperator`, the `topic_priority` frame. In v1.7 this also beat
  the owner's prio word; in v1.8 the prio word rule is retired (section
  3.4.2) and this trailing token overrides the channel's default priority
  (section 3.3.2).
- Tests: `hub/topic_create_prio_internal_test.go` (the parser, every form
  and the rejects), `hub/topic_create_prio_test.go` (a browser send: the
  stored body, the priority, a reply, the policy).

#### 3.3.2 Default priority per channel (v1.8, topic `b6c7b21c`, SPL-6503)

Owner HUM-10 (`#spool-hub-biz` topic `b6c7b21c`, msgs `c6438688`, `c4fbafb5`;
poll `ab1b0c08` answer msg `81cbf77e`): every channel has a default priority
configurable in channel settings; an unset channel defaults to **3**; only
**the workspace owner** may change it.

**Semantics and precedence.**

- Each live channel (created channels and default channels `#lobby`, `#alerts`,
  `#feedback`, `#public`) has an optional `default_priority` (`1..5`, `NULL`
  when unset). Unset reads as `3` (`store.TopicPriorityDefault`).
- **New topics inherit it at creation.** When a new topic's first message is
  stored in a channel (`inserted == true`, `is_parent == 1`, not the legacy
  lobby task, not a DM, not a note to self):
  1. An explicit trailing `prio:N` token on a browser opening post (section
     3.3.1, `hub/topic_create_prio.go`) wins when present and allowed.
  2. Otherwise, if the channel has a non-null `default_priority`, the hub
     writes a `topic_priorities` row for `(tenant_id, task_id)` with
     `priority = channel.default_priority`, `set_by = channel.default_priority_by`,
     `set_at = now` — **only if no row already exists** for `(tenant_id, task_id)`
     (idempotent on resend). It then runs `followTopicPriority`,
     `priorityToOperator` (checked against `channel.default_priority_by`, so
     v1.6 holds: a channel default configured by a non-operator workspace
     owner never reorders the operator queue), and fans out `topic_priority`.
  3. Otherwise (`default_priority IS NULL`), nothing is written: the topic
     reads `3` (`TopicPriorityDefault`), identical to today, so SPL-4725
     issue class defaults (`bug`/`refactor` = 2, `alert` = 1;
     `hub/issue_prio_default.go:18-38`) on unset channels are preserved.
- **Interaction with issue class defaults (`hub/issue_prio_default.go:18-38`).**
  Under existing `defaultIssuePriority`, any stored `topic_priorities` row
  (step 2, `SetTopicPriorities`, including an explicit `3`) takes precedence
  over step 3's issue class defaults (`bug`/`refactor` = 2, `alert` = 1).
  Therefore, when the workspace owner explicitly sets a channel's
  `default_priority` (1..5), new topics in that channel write a
  `topic_priorities` row and **intentionally override** the issue class
  default for issues born from those topics (e.g. a low-priority channel set
  to 4 or 5 starts its bugs at 4 or 5; clearing the channel back to `null`
  restores unset behaviour and the SPL-4725 class defaults).
- **Changing it later never touches existing topics.** Updating a channel's
  `default_priority` writes only the channel row; it runs no backfill and
  modifies no existing `topic_priorities`, `issues`, or `fleet_asks` rows.
  Because new topics snapshot the channel default into `topic_priorities` at
  creation, existing topics keep the priority they were born with (or later
  set to).
- **Applies to all channel topic-creation doors**: browser sends (`hub/wui.go`
  `wuiAfterStore` when `!createPrioSet`) and box/agent/embed channel topic
  opens (`hub/ws.go` `commitRowTyped` when `inserted && isParent == 1 && channel != ""`),
  guarded by "no existing `topic_priorities` row" and "opening row only".

**Data (`rdb/`).**

- Forward-only migration `rdb/<NNNN>_channel_default_priority.sql` (next free
  number claimed via `do_rdb_migration_next`; last on `7481e6cac` is
  `0323_fleet_ask_queue_order.sql`):
  - `ALTER TABLE channels ADD COLUMN IF NOT EXISTS default_priority smallint CHECK (default_priority BETWEEN 1 AND 5);`
  - `ALTER TABLE channels ADD COLUMN IF NOT EXISTS default_priority_by text NOT NULL DEFAULT '';`
  - `ALTER TABLE channels ADD COLUMN IF NOT EXISTS default_priority_at timestamptz;`
- `channels` already carries RLS and the `change_stamp` trigger
  (`store/change_stamp_test.go:22`), so no new table, RLS policy or trigger
  is required.

**Store (`store/channel_default_priority.go`).**

- Interface `ChannelDefaultPriority` implemented by both `*Memory` and
  `*Postgres`, following `store/channel_ai_agents.go`:
  - `ChannelDefaultPriority(ctx, tenantID, channelID) (ChannelDefaultPrio, error)`
    returning `{Priority *int, SetBy string, SetAt time.Time}` (`Priority == nil`
    when unset or for an unseeded default channel).
  - `SetChannelDefaultPriority(ctx, tenantID, channelID string, prio *int, by string, at time.Time) error`
    validating `prio == nil || 1..5` (`ErrBadTopicPriority` outside `1..5`,
    `ErrNotFound` when absent or archived; upserts an unseeded default
    channel row as `SetChannelAIAgents` does; `nil` clears back to unset / 3).
  - Extend `store.ChannelSetting` (`store.SetReads.ChannelSettings`) with
    `DefaultPriority *int` so `GET /v1/tenant/channels` stays O(1) database
    round trips (`hub/n_plus_1_rt_test.go`).

**Hub API (`hub/channel_default_priority.go`, `hub/channel_members.go`, `hub/tenant_settings.go`, `hub/openapi.json`).**

- `PUT /v1/channels/{channel}/default-priority`, body
  `{"default_priority": 1..5 | null}` (with CORS `OPTIONS`):
  - Requires a signed-in member session, write-enabled billing, and not a
    demo visitor.
  - **Workspace owner only**: checks `s.workspaceOwner(ctx, t.ID, hum)`
    (`hub/blocker_issue.go:320-326`, `acc.TenantOwner == true`). Any other
    caller (including a workspace admin, developer, channel creator who is
    not the workspace owner, or an agent) gets `403 forbidden`
    (`permTenantOwner`, `"only the workspace owner can change a channel's default priority"`),
    matching `hub/embed_admin.go:92-93`.
  - Channel lookup via `s.tenantChannel(w, r, t.ID)` (`hub/tenant_settings.go:435-450`):
    covers created, private and default channels; unknown or archived ->
    `404 unknown_channel`.
  - Value outside `1..5` (and not `null`) or malformed body -> `400 bad_json`.
  - `200 OK` answers
    `{channel, default_priority: <1..5|null>, effective_priority: <1..5>, set_by, set_at}`
    and writes a workspace log event `channel.default_priority_set`.
- **Read surfaces (zero extra round trips)**:
  - `GET /v1/channels/{channel}/members` (`hub/channel_members.go:192`) adds
    `default_priority` (`1..5 | null`) and `effective_default_priority` (`1..5`).
  - `GET /v1/tenant/channels` (`hub/tenant_settings.go:358-401`) adds
    `default_priority` (`1..5 | null`) and `effective_default_priority` (`1..5`)
    per channel row.
- `hub/openapi.json` documents the route and the new response fields.

**WUI (`csi-spl-wui/src/`).**

- **Channel Properties -> Settings tab** (`wui/components/ChannelPropertiesDialog.vue:303-398`):
  - Adds a `<fieldset data-testid="channel-default-priority">` below the AI
    agents switch (and above Boxes) holding a 1..5 native radio group showing
    the channel's effective default (`3` checked when unset), plus a
    "Reset to default (3)" button when explicitly set.
  - Shown editable when `ownerAllows(access.me)` (`wui/utils/access.mjs:108-111`,
    reading `me.tenantOwner`, normalized from `tenant_owner` at `:42`; fails
    open when `me` or `me.permissions` is absent, so the hub's 403
    `tenant.owner` is the real gate). Known non-owners see the current value
    read-only with the owner-only hint.
  - Saves immediately on selection via `api.setChannelDefaultPriority(channelId, prio)`;
    rolls back and displays an alert on failure.
- **Workspace Settings -> Channels table** (`wui/pages/tenant-settings/channels.vue:13-65`):
  - Adds a `Default priority` column (`col_default_priority`): the workspace
    owner gets an inline 1..5 selector (calling the same PUT); non-owner
    admins see the read-only value (`P1..P5`, or muted `3 (default)` when unset).
- Client helpers in `wui/utils/spool-client-lazy.mjs`, `spool-client.mjs`,
  `spool-client-mock.mjs`, `tenant-settings.mjs`, `tenant-settings-mock.mjs`,
  and `types/mjs-shims.d.ts`.

#### 3.3.3 A new discussion takes its origin's priority (v2.3, SPL-9415)

Owner HUM-10, t1 `d32137c3`, msg `b002184d`: new discussions "MUST
inherit" the priority of the discussion or issue that spawned them.

**The rule, at the moment the opening post is stored** (the same hook and
conditions as 3.3.2: `inserted`, `is_parent == 1` or an `#issues` topic (its
comments are all posted at `is_parent` 0, below), the post is the topic's
opening card, the topic has no priority yet; browser and box alike;
`hub/topic_origin_priority.go`, called from `channelDefaultNewTopic`):

1. a `prio:N` token in the post (3.3.1) wins;
2. else the priority SET on the origin discussion (a stored row, an explicit
   3 too; an unset origin, which reads 3, does not count), copied with
   `InheritTopicPriority`, `set_by` = the member who set it; or, for an
   issue origin, the issue's own priority, `set_by` = the poster;
3. else the channel default (3.3.2);
4. else unset, as before.

It is a copy at the start: a later change of the origin does not move the
new discussion, and existing discussions are not changed. The set then
follows as 3.3.2's (issues and lanes, the operator copy only when that
member owns op, the `topic_priority` frame).

**Where the origin comes from.** The hub reads no link in the body. A send
names it in one optional frame field, `origin`: a topic uuid or an issue
key `<PREFIX>-<n>`, outside the signed envelope like `ref_task_id` (browser:
the `send` frame; box: `wire.Frame.Origin`, `spool send --channel <c>
--origin <uuid|KEY>`). A box send may name the priority itself, `prio:1` to
`prio:5` (SPL-10195, the alerts: [spec 175](../175-alert-root-causes-99-9/spec.md)
section 3.5); from a browser that claim counts for nothing, it has the token of
3.3.1. A topic of `#issues` needs no claim: it is its
issue's discussion, and takes that issue's priority when its first message is
stored. That message is a comment at `is_parent` 0, from the issue pane
(`useIssueComments.ts`) or `spool issue comment` (`agentComment`), so the
`is_parent == 1` condition does not hold there; such a post takes the issue's
priority or nothing (`#issues` holds no channel default). A comment on a discussion that
already has a message sets and changes nothing.

**Who may name an origin.** Only an origin of the poster's own workspace
that the poster can read: a browser member by `canReadTopic` (the topic
read's own door: box owner locks, then the channel), an agent by
`agentInChannel` (the box's own post door), an issue by any member or agent
of the workspace. A guest (`GST-*`, or a browser with no member session) has
no origin at all: no discussion, no issue, no `#issues` topic. Any other claim
(another workspace, a private channel the poster is not in, a topic on a box
locked to someone else, an unknown id, a DM) is treated as no
claim at all: no priority from it, and the same answer as for an unknown
origin, so the post learns nothing about it. A dropped claim leaves one
hub log line, `topic origin dropped`.

**The ways a discussion is started from another one or an issue** (v2.3):

| way | origin known | how |
|---|---|---|
| an agent's tangent (how-to-post section 8) | yes, when the post names it | `do_spl_desk_post` with `DESK_ORIGIN=<topic uuid or issue key>` (SPL-9433: any other form is refused, nothing sent), or `spool send --channel ... --origin <topic>` |
| a re-incarnation (AI action, spec 034) | yes, when the seat names it | the seat's new-topic post with `--origin <old topic>`, which the AI action's text asks for |
| an archived discussion's follow-up (`do_spl_archived_followup`) | yes | `DESK_ORIGIN=<archived topic>`; its `inherit-priority` op still copies the priority afterwards when the new topic has none |
| the fresh `#alerts` topic of an alert issue whose discussion is archived (`do_spl_alert_issue_tick`) | yes | `DESK_ORIGIN=<issue key>` |
| the idle filler's topic for an issue (`do_spl_spawn_fill`) | no | it is a desk note to itself, not a channel post, and `--origin` needs `--channel` |
| a topic of `#issues` | yes | the hub itself: the topic is the issue's task |
| the web UI's new-topic dialog | no origin exists | it opens a topic in a channel from nothing |
| the web UI's AI actions on a message, topic or issue | not a new topic | they post a reply in the source topic; a seat opens any new topic, as an agent's tangent |
| a browser send that names `origin` | yes | the `send` frame field; no web UI page sends it yet |


1. **The spawn queue.**
   - Migration `rdb/0241_fleet_ask_discussion.sql` (planned as 0215; 0215
     to 0240 were taken when row B9 was built): column `discussion` (uuid,
     NULL) on `fleet_asks`, the owner topic the ask works for (panel D3).
   - The hub sets it when it writes the ask (`hub/box_ask.go:259`):
     `ASK_DISCUSSION=<uuid>` when the caller sends one; else a `topic` of
     the form `dispatch-<topic8>` is resolved with
     `TopicsByPrefix(tenant, topic8, 2)`: one match sets it, none or two
     leave it NULL, never guessed (panel F3).
   - `askPositions` reads each queued ask's discussion priority (absent =
     3). Poll Q5 (`0709b075`) was answered **A, priority first**: the queue
     ranks by priority, then the class rank, then `EnqueuedAt`, so a
     priority 1 feature goes before a priority 3 bug. Each ask in the hub's
     list carries its `priority`.
   - Every ask nobody gave a priority ranks at 3: after a set 1 or 2, before
     a set 4 or 5. With no priority set, today's order holds for every row.
   - **A discussion of another workspace** (SPL-5905: a t1 ask working for
     a csitea topic the owner set to 1 listed at 3). The queue lives in the
     operator workspace and reads its own `topic_priorities` row for the
     discussion. A set on another workspace's topic by an owner of the
     operator workspace is copied there: the prio word
     (`hub/owner_prio_word.go`, SPL-5524) and the chooser
     `PUT /v1/topics/{task_id}/priority` (`hub/topic_priority.go`
     `priorityToOperator`). The topic workspace's own owner who does not own
     the operator workspace sets the topic there and never reorders the
     queue (R7 W1, `prioWordOwners`). The operator issues linking the
     topic follow the same rule (item 4, "Across workspaces"). Tests:
     `TestOwnerPrioWordOperatorQueue`, `TestTopicPriorityOperatorQueue`.
2. **The unanswered owner posts.** `UnansweredPosts`
   (`store/fallback_postgres.go:111-126`, memory `fallback_memory.go:129`)
   orders by the priority of the post's topic, then `received_at`. The
   dispatcher and the sweep take a priority 1 post first; the escalation
   timing does not change.
3. **The queue table and the placer.** `do_spl_spawn_queue` prints a `PRIO`
   column. The placer's band rule (`orc/spl-spawn-place.func.sh:37-41`) is
   unchanged except that "the queue's order" now includes priority. Its one
   home stays `csi-spl-doc/doc/md/fleet-rules-index.md`, updated in the
   same commit.
4. **The discussion's priority is the source** (v1.2, SPL-4813; owner
   HUM-10, csitea b0f50875, 2026-11-04: msg `ee3d6efc` "the lanes of the
   discussions and the issues and the lanes must be the same", msg
   `f061e485` "a cron check every 5 min that the prio is applied from the
   discussions to the born by them issues and than to the lanes, because I
   want as the user to be able to triage mostly based on discussions").
   It replaces panel D4 ("an issue keeps its own priority"), which let a
   priority 1 discussion show its lane at 5: a lane's prio is the highest
   of its issues (`hub/fleet_lanes_view.go` `lanePrio`, spec 153 3.14), and
   an issue kept the 5 it was created with.
   - **The rule.** An open issue (not `done` or `diss`) takes the highest
     (lowest number) priority SET on its linked discussions
     (`issue_discussions`): a stored `topic_priorities` row, a set 3 too.
     The workspace's default discussion (`issue_discussion_default`, rdb
     0194) does not count: an issue linked there was not born of it. An
     issue with no set discussion keeps its own priority, and its create
     rule stays SPL-4725's (lane-issue-and-docs.md section 1.1b).
   - **Across workspaces.** A topic lives in one workspace, but the fleet
     files every lane's issue in the operator workspace, linking the owner's
     topic of his own workspace (prd 2026-11-04: csitea's `269d405d`, set to
     1, is linked by t1's SPL-4637 at 5; t1 holds 2 relay posts of that task,
     so the link is accepted). So the operator workspace's issues also read
     the priority set in the other workspaces; every other workspace reads
     its own only.
   - **Only an owner of the operator workspace orders the agents' work**
     (v1.6, SPL-5933; owner HUM-10, t1 e1139a1e, msg `41010d28`: "Only t1
     owners order the agents' work: the issue keeps the t1 owner's
     priority, like the queue does"). This is the one home of the rule for
     issues; the queue's is item 1. A set row of another workspace orders
     an operator issue only when its setter owns the operator workspace
     (`hub/owner_prio_word.go` `operatorOwner`, the test `prioWordOwners`
     uses for the queue); the operator workspace's own rows always count
     (`hub/topic_priority_follow.go` `linkedSetPriorities`). So when the
     operator's owner sets a csitea topic to 1 and then a csitea owner who
     does not own the operator workspace sets it to 5, the topic shows 5
     in csitea, csitea's own issues follow 5, and the operator issue and
     the queued ask keep 1, by the PUT and by the sweep alike. An
     operator issue weighs its own change only against the rows that may
     order it (`ownNewerThan`), so a rejected set never reopens an older
     operator owner's row over the issue's newer own change (R7 W1). A
     set by an agent in another workspace (inherit-priority) has no
     operator owner as its setter either, so it
     orders no operator issue: intended, only t1 owners order the agents'
     work. At create, an operator issue reads its own workspace's rows only
     (`hub/issue_prio_default.go`), which agrees. Rows set before this rule
     are not re-applied. Tests: `TestTopicPriorityIssueKeepsOperatorOwner`,
     `TestTopicPriorityRejectedSetKeepsOwnChange`.
   - **The lane** shows the highest of its issues, so it follows with them;
     nothing is stored on the lane row. A lane with no issue shows none. A
     **queued ask** already reads its discussion's priority at every read
     (`askPositions`, item 1), so the spawn queue's `PRIO` follows too.
   - **At once**: `PUT /v1/topics/{task_id}/priority` applies it to the
     issues linking that topic, after the set (`hub/topic_priority_follow.go`
     `followTopicPriority`), in the setter's workspace and in the operator
     workspace, whose run reads every workspace's topics as the sweep's does
     (else an operator issue on a far and an own topic flips every 5 min);
     each change is an issue update by the setter (its
     history names who) and an `issue` frame to the open tabs. A failed apply
     is logged, never the PUT's error.
   - **At the link** (SPL-7216; owner HUM-10, t1 `566c4ff6`, msg
     `0ce4a696`: "once again updating the prio value in the ui of a topic
     does not set the same value in the lanes listing"): the PUT moves only
     the issues that link the topic at the time, so a lane's issue filed
     later and then linked to an already set topic kept its own priority
     until the sweep (prd 2026-12-03: topic `304a24f5` at 1 since 12-02,
     SPL-7212 filed at 2 and linked 12-03 17:33Z, lane c-541 at 2). Adding a
     discussion to an issue (`POST /v1/issues/{ref}/discussions`, the agent
     op `link`) now applies the follow to that issue at once
     (`followIssue`), reading what the sweep reads; it never moves an issue
     whose own change is newer, and a failure is logged, never the link's.
   - **An issue's change sets the issue only** (v2.2, SPL-8702; owner
     HUM-10, csitea `79158414`, msg `1b02dffa`: "whey when I change the
     prio of one of the issues - all of them change", msg `f5d2dc24`: "the
     changing of the prio of the issue MUST not reflect to a change of the
     prio of the discussoin"). It replaces, for the issue -> discussions
     direction only, v1.3's "the last prio change wins, both ways" (t1
     20da7236, msgs `76af2576` and `01c1f25e`, SPL-5223).
     - A person's or an agent's change of an issue's priority (the issue
       update path, `PATCH /v1/issues/{ref}` and the agent op `update`)
       stamps `issues.priority_set_at` (rdb 0273). A change the issue takes
       from its discussions does not: its time is the discussion's
       `topic_priorities.set_at`.
     - **Issue -> discussions: none.** The change sets that issue only. No
       discussion it links, no other issue of those discussions and no
       lane of those issues moves (a lane still shows the highest of its
       own issues, so the changed issue's own lane may move).
     - **Discussion -> issues** works as before: an open issue takes the
       highest priority set on its discussions.
     - **The newest change wins.** An issue whose own change is as new as
       the set row of every discussion it links that may order it, or
       newer, is never moved by them: it keeps its own value until one of
       those discussions is set again. Where one topic has a set row in two
       workspaces the newer row counts, among the rows that may order the
       issue ("Only an owner of the operator workspace", above). Every
       change is stamped to the microsecond, so a PUT in the same second
       as an issue change is still the newer.
     - Existing issues have no stamp, so their discussions win, as in v1.2.
   - **Every 5 minutes, the safety net**: the agent issue op `prio-sync`
     (`spool issue prio-sync [--apply]`, a dry run without `--apply`) applies
     it to every issue of the caller's workspace, and from the operator
     workspace to every workspace of the hub: each takes only its own
     discussions' priorities. An issue whose own change is newer is left
     as it is, and the sweep writes no discussion (v2.2: the v1.3 spread
     and the answer's `spread` list are gone). `cd csi-spl-orc && ./run -a do_spl_topic_prio_sync`
     calls it as the dispatch lease holder's desk, on that holder's box only,
     dry run unless `DRY_RUN=0`, one log line per issue (workspace, key,
     old -> new, topic) and the count of open issues with no set discussion.
     The box cron row `topic-prio-sync` (`csi-spl-orc/cnf/box-crons/box-crons.manifest`)
     runs it with `DRY_RUN=0` every 5 minutes.

#### 3.4.1 Meaning of priorities 1..5 and fleet execution (v1.8 / v1.9 / v2.0 / v2.1, topic `c2838b08`, SPL-6503, SPL-6543, SPL-6561, SPL-6591)

Confirmed by the owner (HUM-10, `c2838b08` msgs `ee20b1c9`, `d744269f`, poll
`32527755` Q1 = A answer msg `3ed8fd13`, poll `42eb27c6` Q6 = A, Q7 = A,
Q8 = A, Q9 = B answer msg `9b05df65-2777-4d4e-843a-0dc6af103a36`,
2026-11-25T21:19Z, poll `2846b563` Q10 = C, Q11 = B answer msg
`fd876ec6-57c7-478b-bb81-a9982f99f0d3`, 2026-11-26T05:1xZ, and poll
`9813894b` Q12 = C, Q13 = A answer msg
`877622f3-ac0d-4510-a464-2702e37a925e`, 2026-11-26T10:40Z; citations verified
on `origin/master` `bf585dc99`):

| prio | meaning |
|---|---|
| 1 | start now, even if lanes at 3, 4 or 5 must be paused or stopped |
| 2 | start as soon as resources free up, ahead of the rest of the queue, and no priority 1 row that can start is queued |
| 3 | start while there are free resources, in queue order (no jumping), and no row at 1 or 2 that can start is queued (owner 2026-12-17; 2026-12-26, SPL-9581, below) |
| 4 | start when there are resources and no row at 1-3 that can start is queued |
| 5 | start when there are resources and no row at 1-4 that can start is queued |

A row counts one step higher per 48 h it waited in the queue, never above 2
(SPL-9908, [spec 206](../206-delivery-throughput/spec.md) section 4n).

**Every priority-1 discussion first: withdrawn (SPL-9581).** Owner HUM-10,
t1 `2bd9d9df`, 2026-12-26, msg `1b1fa6c9`: "Remove the rule. Start taking
next wave of priorities". From 2026-12-25 (t1 `587aedf5`, msg `682cfe6f`,
SPL-9515) to 2026-12-26 no row below priority 1 started while a priority-1
discussion had an unfinished issue, whatever the queue held; with no
priority 1 row waiting it held 119 rows while the boxes stood at 12 % to
30 % load. What stays of it:

- **The read.** The hub's list of the orch queue still carries
  `p1_open: {discussions, issues, topics, keys}` (`internal/hub/fleet_prio_one_open.go`,
  `internal/store/prio_one_open.go`); the first line of `do_spl_spawn_queue`
  says `PRIO-01: N priority-1 discussion(s) with M unfinished issue(s) left`.
  It holds no row, and an answer without it holds none either.
- **What counts as priority 1** besides a priority-1 row and a `ci` row: a
  review seat, takeover, rewrite or LAND row of such an issue, by its issue
  key, the `spl<N>` in its slug or its discussion (`spl_spawn_q_p1_promote`);
  `do_spl_spawn_queue` shows it as `1 (row: 3)`, and a `ci` row the same way
  (`1 (row: -)` when it has no number of its own, SPL-9094). So it holds lower rows as
  any priority 1 row that can start does (PRIO-01 first, SPL-8310).
- **A job that blocks a priority 1 job counts as priority 1** (SPL-9674;
  owner HUM-10, t1 `6d00fb7f`, 2026-12-26, msg `5eeda7af`: "On principle,
  correct, but if there is a 5 which is blocking the execution of 1, this 5
  should be turned into 1. Meaning that the orchestrator must be clever enough
  to understand that we must make the priority more important for the one which
  is 5 because it's blocking a 1."; msg `02000699`: "all of those examples look
  right", example 37: "A 1 waits for the result of a 5: that 5 counts as a 1 and
  starts first").
  - *Which row*: a queued or placing row that a priority 1 (or `ci`) row names
    in its `After:` line, by issue key or slug, directly or through a chain
    (1 -> 5 -> 4: both count), and the review, takeover, rewrite and LAND rows
    of that issue. An `After:` that names a slug raises no other author row of
    the slug's issue (`spl_spawn_q_p1_links`). A loop ends: each row is taken
    once.
  - *Where*: `spl_spawn_q_p1_count` sets it when the queue rows are read, so the
    pick, PRIO-01 first, the barrier and the hand claim agree. It is computed at
    every read and never written: the row keeps its own number (`row_priority`)
    and `counts_by` names the ask that waits.
  - *Until when*: its own number counts again once no priority 1 row waits on
    it: that row was placed, declined or parked, the prerequisite landed (its
    `After-Delay:` is no wait on the job), or that row's discussion is paused.
  - *Seen in* `do_spl_spawn_queue`: PRIO `1 (row: 5)` and one line `COUNTS <ask8>
    counts as 1: ask <ask8> waits on it (its own priority: 5, SPL-9674)`.
  - *Nobody can launch it* (no placement, or its brief is missing on the box
    that queued it): it holds no row and goes to the dispatch holder in the round
    another row starts (`spl_spawn_place_head_hand`). One queued on another box
    holds like any priority 1 row: it can start there.
  - *Running*: such a lane is not paused ("Protected" below).
  - *Not ordered*: a job that blocks a priority 2 row keeps its own number here.
    (The hub's older rule for review, takeover and land rows stays: spec 206
    section 4e.)
  - *Test*: `spl-spawn-place-p1-open.tst.sh` case 11, `spl-lane-preempt.tst.sh`
    case 10.
- **Priority 1 never holds priority 1**: only the queue order, the box limits
  and an explicit decision of the orchestrator do (msg `7f8959d5`). A stuck
  priority-1 row keeps its own hold reason and the next one is placed.
- **The order among priority 1 rows** (SPL-9532, `spl_spawn_place_band`): (1) a
  `ci` row, oldest first, whatever its own priority (owner HUM-10, 2026-12-21,
  form `53e2a77c`: "trunk red goes first, now and in the future"); (2) a review
  seat, takeover, rewrite or LAND row, oldest first (msg `67117faf`: "review
  seats and takeover lanes AHEAD of every new author lane"); (3) every other
  priority 1 row, oldest first. This changes SPL-8310's "oldest priority 1 row,
  before a `ci` row". One that cannot start (held, vendor out, no box, a
  launcher HOLD, no brief here) stops no other row. The log says which rule
  picked: `INFO ci head`, `INFO ci row` or `INFO priority 1 head: ...`. A home
  placer runs the same pick on its own rows; the claim judges one row and does
  not order priority 1 rows. Test: `spl-spawn-place-review-rows.tst.sh` case 6.
- **A lost race costs one row, not the round** (SPL-9867). Two placers may pick
  the same row at the same moment; the hub gives it to the first ack and refuses
  the other (`ask_held`). The one refused skips that row and takes the next one
  in the same round, in the order above, up to `SPAWN_PLACE_HOLD_TRIES` (5)
  rows; before, its round ended with nothing started. Any other refusal of the
  ack, or no answer of the hub, still ends the step (`spl_spawn_place_ack`).
  Test: `spl-spawn-place-cross-box.tst.sh` cases 16 and 17.
- **Tests**: `csi-spl-orc/src/bash/tests/spl-spawn-place-p1-open.tst.sh`
  (cases 1 to 8), `TestPrioOneOpenIssues` (store), `TestAskListPrioOneOpen` (hub).

**A row holds the higher numbers only when it can start (SPL-9581).** Owner
HUM-10, t1 `2bd9d9df`, 2026-12-26: "No prio 3 can start if therrme is even 1
prio 1 or 2 lane queued" (msg `4097729f`); asked whether a priority 2 row that
cannot start holds (form `a1b09ab2`), he answered A, it does not (msg
`d02b43dd`): "if one prio 2 job is pending the other and canoot start because
of this and we have spare capacity we take prio 3 jobs"; and "And the same
principle applies for bigger number having of prio jobs" (msg `9edd5141`).

- **The rule.** A queued row of priority 3 waits while a row of priority 1 or
  2 that can start is queued; 4 while one of 1 to 3 is; 5 while one of 1 to 4
  is. Before, priority 3 waited only behind priority 1.
- **Can start** is the test of a stuck priority 1 row (SPL-8402,
  `spl_spawn_q_p1_stuck`): a row held on its `After:` line, by its work
  window, on an agy, vendor quota, cordon or silent-box hold, or with its
  topic paused cannot start and holds no level
  (`spl_spawn_place_tier_stuck`, read once a tick, left out of the barrier
  like a stuck priority 1 row by `spl_spawn_place_p1_stuck_ids`). Nor does a
  priority 2..4 row nobody can launch (no placement, or its brief is missing on
  the box that queued it: `spl_spawn_place_unlaunchable`, SPL-9674): the picks
  pass it (`spl_spawn_place_top`), and at the head it goes to the holder in the
  same round a lower row starts (`spl_spawn_place_head_hand`). Nor, on that box
  only, does an unpinned priority 2..4 row whose brief the box refuses
  (`never_workspaces`, SPL-10077). A row on a
  room hold, a far box's hold, box health or disk still holds.
- **A pinned row holds on its own box only (SPL-9956).** A row hand-pinned to
  one box that can start, priority 1 included, holds the lower priorities on
  that box and on no other, whether the box has room or not
  (`spl_spawn_place_pin_mark`): a lower row with no pin starts on another box,
  one pinned to the same box waits, and the hand claim refuses the same rows.
  A reviewed landing that passes a queued priority 2 row still keeps off the box
  of a pinned priority 1 row.
- **What stays.** The Q10 = C / Q12 = C grace time still lets a row past one
  held that long; a priority 1 row's `After:` prerequisites are never held;
  a review seat PRIO-01 lets pass (SPL-9429) is not held. A review seat,
  takeover or LAND row waits like any row (SPL-9674, msg `a7adc444`), but for
  a reviewed landing of priority 2 or 3 (SPL-9747, next).
- **Where.** `held($b)` in `spl_spawn_place_held_jq` (priority 3 held while
  the barrier is 1 or 2), `spl_spawn_place_barrier_line`, the home placer
  (same tick code) and the hand claim (`spl_spawn_claim_barrier`, after
  PRIO-01 first): `claim refused ask <id8> is priority <N>: the priority
  barrier holds it`.

**A reviewed landing may start while priority 1 jobs wait (SPL-9747).** Owner
HUM-10, t1 `d51bae23`, 2026-12-27: "Prior 2 and prior 3 can complete only if
and only if there is capacity to start the prior 1 at the same time" (msg
`f60f6faa`); on form `d5118a4f`: "Yes, landing jobs of priority 2 and 3 no
longer wait for priority 1. If both can go, priority 1 still goes first" (msg
`97a923c5`).

- **Which rows.** A queued LAND row (`spl_spawn_place_lander`'s test) of
  priority 2 or 3 whose brief, on this box, states its PASS and its GO
  (`GO <sha>`, `GO given`, or the holder's `HAND GO`, `holder GO`,
  `GO by hand`): `spl_spawn_place_land_go`. Any other LAND row, one of
  priority 4 or 5, and every author row wait as before.
- **When.** It passes PRIO-01 first and the barrier while no priority 1 row
  can start, or while the boxes have a free place for every priority 1 row
  that can start and one more for it. It waits while a LAND row of a higher
  priority that can start is queued; one that cannot start holds none.
- **A free place** is one more start that keeps a box's load5 at or under the
  high mark of its band, counted as the fill counts starts (spec 157 section
  4.11), the starts still coming taken off, and under its agent ceiling. A box
  the pick would not take (cordon, health, disk, memory, load governor, lane
  cap, weekly mark of the vendor) has none; pinned rows count on their own box
  only. A box pick that does not answer: no place. The pick prints a lane cap
  only once it is reached, so a cap nearly reached is not in the count.
- **Who starts first does not change.** A priority 1 row in the placer's line
  goes before the landing, and a priority 2 row in line before a priority 3
  landing (SPL-9674). A priority 1 row the placer does not start itself (a home
  placer, a hand claim) and that has no hold but room goes first too: the
  landing waits until it is started. One on another hold keeps its place free.
  Every other hold (`After:`, pause, room, cordon, vendor, pin) still judges
  the landing.
- **Where.** `spl_spawn_place_land_pass`
  (`csi-spl-orc/src/bash/run/spl-spawn-place-land-pass.func.sh`; the places:
  `spl-spawn-place-land-places.func.sh`), read by
  `spl_spawn_place_p1_hold` (row mark `_lp`), the barrier (`held($b)`) and the
  hand claim (`spl_spawn_claim_land`, room read live). Log: `INFO landing
  (SPL-9747): LAND row <id8> passes PRIO-01 first`, `LAND row(s) wait: <id8>:
  <why>`, `INFO priority barrier: LAND row <id8> (priority 3) passes`.
- **Test**: `spl-spawn-place-landers.tst.sh` case 8.
- **Test**: `spl-spawn-place-p1-open.tst.sh` case 9 (red on origin/master
  `7ae06d9413`: 5 of its cases).

**Hard unfiltered priority barrier across the queue and the placer (Q9 = B, with Q10 = C / Q12 = C grace auto-unblock and Q11 = B / Q13 = A review-seat barrier).**

Every queued ask's effective priority is computed by `store/fleet_ask.go:274-310`
(`askFillPriorities`, `askPrio`: newer of `OwnPriority` vs its `Discussion`'s
`topic_priorities` row, else `3`; a `ci` class row remains pinned at priority
1 so trunk red never waits behind a priority 1 feature). In the placer
(`orc/spl-spawn-place.func.sh:260-301`), `rows="$(spl_spawn_q_rows)"` (`:271`)
reads the **unfiltered** hub queue before the six pre-line hold filters run
(`:284-289`: `spl_spawn_place_agy_hold` `:1382-1404`,
`spl_spawn_place_away_hold` `:1415-1427`, `spl_spawn_place_pin_hold`
`:1444-1467`, `spl_spawn_place_agy_box_hold` `:1497-1545`,
`spl_spawn_place_dark_hold` `:1702-1719`, `spl_spawn_place_after_hold`
`orc/spl-spawn-after.func.sh:252-269`) and before `spl_spawn_place_line`
(`:290`, `:349-357`).

Under **Q9 = B** (msg `9b05df65`), **Q10 = C** and **Q11 = B**
(msg `fd876ec6`), and **Q12 = C** and **Q13 = A** (msg `877622f3`), the
placer evaluates the **unfiltered** queue BEFORE filtering holds and computes
`effective_barrier_prio = min(class == "ci" ? 1 : (priority // 3))` over all
queued rows (`.state == "queued"`) that are **not** Q10 = C / Q12 = C
grace-exempt (defined below):

- **Any non-grace-exempt queued priority 1–3 ask blocks priority 4 and 5 asks, even when it cannot start.**
  Whenever `effective_barrier_prio <= 3`, **no priority 4 or 5 ask may launch**
  — including priority 4–5 logged review seats (Q11 = B) — even if every queued
  priority 1–3 ask is held (pinned box full/degraded/recovering/at cap, brief
  on another box, missing vendor CLI/login, or any qualifying Q10 = C / Q12 = C
  hold — box cordon, vendor quota outage, silent/dark box, or stuck `After:`
  prerequisite — still within the grace window). Since SPL-9581 (msgs
  `d02b43dd`, `9edd5141`, above) a priority 2..4 ask that cannot start by the
  SPL-8402 test (its `After:` line, work window, agy, quota, cordon or
  silent-box hold, a paused topic) holds no level; the other holds still do.
- **Priority 4 blocking priority 5 (table row 5 under Q9's definition of "queued", plus Q13 = A for review seats):**
  Applying Q9's unfiltered definition of "queued" consistently to the
  owner-approved table row 5 ("nothing at 1–4 is queued", poll `32527755`
  Q1 = A, msg `3ed8fd13`), and confirmed for priority 5 review seats by
  **Q13 = A** (msg `877622f3`), whenever `effective_barrier_prio <= 4`, **no
  priority 5 ask may launch** — including priority 5 logged review seats — even
  when the queued priority 4 ask is held (until that priority 4 ask clears or
  crosses the Q10 = C / Q12 = C grace timeout).
- **Priority 1 blocks priority 3 too (owner HUM-10, 2026-12-17, relayed by c-001 msg `f8f86835`, via c-003 msg `774bda5a`):**
  "I DO NOT WANT TO SEE ANY LANES OF PRIORITY 3 AND 4 AND 5 RUNNING NOW" /
  "You should not even start lanes with prio-03 and prio-04 and prio-05 if
  YOU DO HAVE LANES which are queueing with prio-01" / "THIS IS WHAT PRIO-01
  MEANS". Whenever `effective_barrier_prio == 1` (a non-grace-exempt
  priority 1 ask, or a `ci` row, is queued, held or not), **no priority 3, 4
  or 5 ask may launch** on any box: a feature, an owner-bypass feature head
  and a logged review seat alike (`spl_spawn_place_barrier_line`); a
  priority 2 ask still launches; since SPL-9581 a priority 2 ask that can
  start holds priority 3 too (msg `4097729f`). One rule (`spl_spawn_place_held_jq`,
  `held($b)`) serves the line, the review-seat alarm (silent for a priority 3
  seat that waits only on a priority 1 barrier) and the grace notice (a
  priority 3 row that starts once every priority 1 ask is held past the
  grace time is named in its INFO line and note). The Q10 = C / Q12 = C grace exemption
  stands, and the pause of running priority 2..5 lanes (rows B16a, B16b;
  priority 2 last, after 5, 4 and 3, HUM-10 msg `f60f6faa`, SPL-9747;
  `SPAWN_PREEMPT` defaults to `dry`). Under SPL-9746 (HUM-10,
  t1 `159bec58`, msg `d7f064e8`), a finished and reviewed priority 3 change
  (LAND row) may go to master while priority 1 or 2 jobs are only waiting in
  the queue (when a priority 1 or 2 change is also ready, that one goes
  first): built by SPL-9747, "A reviewed landing" above.
- **Runtime launcher holds (`rc == 10`) honour the same barrier.** When
  `spl_spawn_place_take_next` (`orc/spl-spawn-place.func.sh:307-320`) gets a
  runtime `HOLD` (`rc == 10` from `spl_spawn_place_launch` `:1629-1647`:
  vendor weekly quota, box cordoned, box past load mark, dark box exit 8
  writing `"no reply from ..."` at `:1637-1638`, missing vendor CLI exit 13)
  on a priority 1–3 row, the retry loop drops that row from this tick's
  candidate list (`:313`) but **never** falls through to a priority 4 or 5 row
  unless that held row is already Q10 = C / Q12 = C grace-exempt AND no other
  non-exempt priority 1–3 row remains in the unfiltered queue (and the same for
  a runtime hold on priority 4 vs priority 5).
- **Priorities 1–3 among themselves**: among launchable rows within priorities
  1–3, a held priority 1 or 2 ask (non-capacity hold such as `After:` or
  vendor quota) still blocks 4–5 while non-exempt, while launchable priority
  1–3 rows continue to launch in priority order (1 before 2 before 3) rather
  than freezing all 1–3 work behind an unrelated vendor or `After:` hold.
  Priority-1 preemption still triggers only for a *launchable* priority 1 head
  on a capacity hold, never for a non-capacity hold.
- **Placer log when 4–5 wait on held 1–3 (or 5 waits on held 1–4)**: when
  launchable 4–5 rows are present but blocked by the barrier, the placer places
  nothing that tick and logs one `INFO` line naming the blocking priority tier,
  the held ask id(s), and their hold reason from `.place.wait`.

**Q10 = C / Q12 = C: auto-unblock grace time for prolonged box cordon, vendor quota, silent-box, or stuck `After:` holds (msgs `fd876ec6`, `877622f3`).**

Under Q9 = B, a prolonged hold on a single priority 1–3 ask (or priority 4 ask
for priority 5) can starve all launchable lower-priority asks while other boxes
and vendors sit idle. Owner answers **Q10 = C** (msg `fd876ec6`) and
**Q12 = C** (msg `877622f3`) resolve this by auto-unblocking launchable
lower-priority asks after a configurable grace time when the blocking ask(s)
are held on a box cordon, a vendor quota outage, a silent (dark) box, or a
stuck `After:` prerequisite:

- **Grace time configuration (cnf, default 2 h / 120 min)**:
  - Lives in `csi-spl-cnf/csi-spl/all.env.yaml` under `env.box` (where `Box` in
    `csi-spl-cnf/src/python/conf-validator/EnvModels/agent_split.py:65` carries
    `extra=Extra.allow`) as:
    `env.box.spawn_priority.unblock_grace_min: 120` (whole minutes; default
    `120` = 2 h).
  - Read by a helper `spl_spawn_place_unblock_grace_min` in
    `orc/spl-spawn-place.func.sh` via `SPAWN_PLACE_CNF` (default
    `$APP_PATH/csi-spl-cnf/csi-spl/all.env.yaml`), with env-var override
    `SPAWN_PRIO_UNBLOCK_GRACE_MIN` (matching `spl_spawn_after_alarm_min` at
    `orc/spl-spawn-after.func.sh:293-298` and `spl_spawn_place_seat_overflow`
    at `orc/spl-spawn-place.func.sh:526-533`).
  - `0` disables auto-unblock (the strict Q9 = B barrier always holds); an
    invalid non-numeric value logs one `WARN` and falls back to `120`.
- **Which holds count (qualifying holds)**: ONLY the four hold causes approved
  by the owner in Q10 = C and Q12 = C, each matched by the placer's `.place.wait`
  hold reason (verified on `origin/master` `bf585dc99`):
  1. **Box cordon (Q10 = C)**: hold reason matching `*CORDONED*` — from
     `spl_spawn_place_pin_full` (`orc/spl-spawn-place.func.sh:843`,
     `"box <box> is CORDONED (do_spl_box_cordon)"`),
     `orc/spl-box-pick.func.sh:279` (`"every box with a sample is CORDONED ..."`),
     or `spawn-agents/scripts/spawn-window.sh:222` (`"is CORDONED (do_spl_box_cordon)"`),
     matching hold class `"box cordoned"` (`orc/spl-spawn-place.func.sh:572`).
  2. **Vendor quota outage (Q10 = C)**: hold reason matching `*"agy "*quota*` —
     from `spl_spawn_place_agy_out` (`orc/spl-spawn-place.func.sh:1237`,
     `"agy is out of quota until ..."`) or `spl_spawn_place_agy_state`
     (`orc/spl-spawn-place.func.sh:1298`,
     `"agy on <box> is at its quota limit until ..."`) — or `*weekly*` — from
     `spl_spawn_place_pin_full` (`orc/spl-spawn-place.func.sh:847`,
     `"<vendor> weekly ...: not picked"`) or `orc/spl-box-pick.func.sh:287`
     (`"waiting: <vendor> weekly >= ..."`), matching hold classes
     `"agy quota"` / `"weekly quota"` (`orc/spl-spawn-place.func.sh:569-570`).
     Explicitly **excludes** missing agy CLI/login
     (`"the agy program or its login is missing on ..."`,
     `orc/spl-spawn-place.func.sh:1292,:1302`), which
     `spl_spawn_place_hold_class:569` currently groups under `"agy quota"` — a
     missing CLI/login is a box-setup fault, not a vendor quota outage.
  3. **Silent (dark) box (Q12 = C, msg `877622f3`)**: hold reason matching
     `*"no reply from"*` — written to `.place.wait` by pre-line filter
     `spl_spawn_place_dark_hold` (`orc/spl-spawn-place.func.sh:1702-1719`,
     `:1714`, `"no reply from $box since ..."`) or by runtime launcher hold
     `spl_spawn_place_launch` (`orc/spl-spawn-place.func.sh:1635-1640`,
     `:1637-1638`, `rc == 8` with `'did not start (spawn-remote exit 5)$'`) —
     OR any queued ask carrying an active row in `<asks dir>/.place.dark`
     (`orc/spl-spawn-place.func.sh:1668-1678`), matching hold class
     `"silent box"` (`orc/spl-spawn-place.func.sh:566`). **Existing alarm
     still fires**: auto-unblock never suppresses `spl_spawn_place_dark_alarm`
     (`orc/spl-spawn-place.func.sh:1725-1735`, called at `:279`), which
     continues sending its holder blocker once a row is dark for
     `SPAWN_PLACE_DARK_ALARM_MIN` (default `120` min) or more, while the placer
     keeps retrying the box every `SPAWN_PLACE_DARK_RETRY_MIN` (default
     `30` min) and clears `.place.dark` (`:1687-1692`) on recovery.
  4. **Stuck `After:` prerequisite (Q12 = C, msg `877622f3`)**: hold reason
     matching `"held: waiting on "*` **excluding** `*"placed after its"*` —
     written to `.place.wait` by pre-line filter `spl_spawn_place_after_hold`
     (`orc/spl-spawn-after.func.sh:252-269`, `:260`, pruned by
     `"^held: waiting on "` at `:267`) from `spl_spawn_after_state`
     (`orc/spl-spawn-after.func.sh:197-224`, `:206,:211,:215,:220`: missing
     branch commits, unknown lane issue key, or prerequisite not landed on
     `origin/master`). Explicitly **excludes** post-land delay waits from
     `spl_spawn_after_delay_state` (`orc/spl-spawn-after.func.sh:227-235`,
     `:230`, `"landed ..., placed after its <N> min delay"`), where the
     prerequisite has already landed and the row is only waiting out its
     brief's chosen cooldown delay rather than being stuck. Matched directly on
     the `.place.wait` reason string (and B15c adds the `"held: waiting on "*`
     -> `"After: prerequisite"` arm to `spl_spawn_place_hold_class` at
     `orc/spl-spawn-place.func.sh:564-579`, which currently falls into `"other"`
     at `:577` because `spl_spawn_place_seat_alarm:631` skips `After:` holds
     before classifying) and recorded under hold class `"After: prerequisite"`
     in `.place.prio-hold`, placer `INFO` logs, and the holder `note`.
     **Existing alarms still fire**: auto-unblock never suppresses
     `spl_spawn_after_alarm` (`orc/spl-spawn-after.func.sh:321-354`, called at
     `orc/spl-spawn-place.func.sh:278`), which continues sending its `dead`
     prerequisite blocker (checked every `SPAWN_AFTER_CHECK_MIN`, default
     `15` min, `:326,:332-338`) and its `age` blocker at `SPAWN_AFTER_ALARM_MIN`
     / cnf `env.box.spawn_after.alarm_min` (default `1440` min = 24 h,
     `:293-298,:339-343`) to the dispatch lease holder.
- **Which holds still NEVER count (never auto-unblock)**:
  - **Intentional `After:` post-land delay** (`spl_spawn_after_delay_state`,
    `orc/spl-spawn-after.func.sh:227-235`, `:230`, `*"placed after its"*`),
    where the prerequisite has already landed and is not stuck.
  - **Missing agy CLI / login** (`"the agy program or its login is missing on ..."`,
    `orc/spl-spawn-place.func.sh:1292,:1302`), explicitly excluded even though
    `spl_spawn_place_hold_class:569` currently groups it under `"agy quota"`.
  - **Missing vendor CLI on any box** (`"no box to start <vendor> on: ..."`,
    `orc/spl-spawn-place.func.sh:1642-1646`, hold class `"vendor CLI missing"`,
    `:567`).
  - **Brief on another box** (`spl_spawn_place_away_hold`,
    `orc/spl-spawn-place.func.sh:1415-1427`, `*"it was queued on"*`, hold class
    `"brief on another box"`, `:568`).
  - **Box health** (`DEGRADED` / `RECOVERING`, `spl_spawn_place_pin_full:844-845`,
    `orc/spl-box-pick.func.sh:283`, hold class `"box health"`, `:574`).
  - **Disk headroom** (`DISK`, `spl_spawn_place_pin_full:846`,
    `orc/spl-box-pick.func.sh:281`, hold class `"disk"`, `:573`).
  - **Capacity holds** (`CPU overflow` / `load mark`
    `spl_spawn_place_pin_full:849`, `orc/spl-box-pick.func.sh:289`; `CI cap`
    `:848`; `window ceiling` `spl_spawn_place_no_room:695-705`; hold classes
    `:571,575-576`).
  - **Any other / unrecognised hold reason** (`other`, `:577`).
- **How hold age is tracked**: because `spl_spawn_place_wait`
  (`orc/spl-spawn-place.func.sh:1739-1744`) overwrites each ask's timestamp on
  every tick (`:1742`), `.place.wait` cannot measure continuous hold duration.
  The placer keeps `<asks dir>/.place.prio-hold` with one tab-separated line
  per currently held priority 1–4 ask on a qualifying hold:
  `<ask_id>\t<hold_class>\t<first_epoch>\t<notified 0|1>` (parallel to
  `.place.dark` at `:1668-1678`). Each tick prunes rows no longer queued and
  clears any ask that became launchable or switched to a non-qualifying hold,
  with one **silent-box exception** (R7 c-062 W1): because
  `spl_spawn_place_dark_hold` (`:1702-1719`) intentionally releases a dark row
  back to the line every `SPAWN_PLACE_DARK_RETRY_MIN` (default `30` min,
  `:1703,:1712`) to retry the box — and if that tick does not reach the row
  (no room, `SPAWN_PLACE_HOLD_TRIES`, or an earlier take), it looks launchable
  — clearing it would reset `first_epoch` every ~30 min so a dark-box hold
  would never reach the 120-min grace time. Therefore, while a queued ask has
  an active row in `<asks dir>/.place.dark` (`:1668-1678`, cleared only by
  `spl_spawn_place_dark_clear` `:1687-1692` when a launch starts on that box,
  or pruned when the ask leaves the queue at `:1729-1730`), it remains tracked
  as `"silent box"` in `.place.prio-hold` and takes its `first_epoch` from
  `.place.dark` field 3 (which `spl_spawn_place_dark_note` `:1671-1678`
  preserves across retries). For all other qualifying holds, an ask staying on
  a qualifying hold keeps its original `first_epoch`. Both pre-line holds
  (`:284-289`, including `spl_spawn_place_dark_hold` `:1702-1719` and
  `spl_spawn_place_after_hold` `orc/spl-spawn-after.func.sh:252-269`) and
  runtime `rc == 10` holds (`:1629-1641`, including `:1631` cordon/weekly holds
  and `:1638` dark-box exit 8 holds) feed `.place.prio-hold`. Qualifying-hold
  classification matches on the `.place.wait` reason string (and `.place.dark`
  presence), never solely on `spl_spawn_place_hold_class` (`:564-579`). An ask
  is **grace-exempt** when `unblock_grace_min > 0` and
  `now - first_epoch >= unblock_grace_min * 60`.
- **What auto-unblock does**:
  - `effective_barrier_prio` ignores only grace-exempt asks. Launchable
    priority 4 asks auto-unblock **only** when every queued priority 1–3 ask is
    grace-exempt (`effective_barrier_prio >= 4`); launchable priority 5 asks
    auto-unblock **only** when every queued priority 1–4 ask is grace-exempt
    (`effective_barrier_prio == 5`, including any held priority 4 ask). If even
    one higher-priority ask is launchable, on a non-qualifying hold, or on a
    qualifying hold still under `unblock_grace_min`, lower priorities remain
    blocked.
  - **Only launchable lower-priority asks start; every held higher-priority ask
    keeps its exact queue position, effective priority, `.place.wait` reason,
    and `queued` state** (never declined, moved, or demoted). The moment the
    cordon lifts, vendor quota resets, silent box answers, or `After:`
    prerequisite lands, the held ask becomes launchable, its `.place.prio-hold`
    row is cleared, it re-engages the barrier immediately, and it launches
    ahead of all lower-priority asks on the next tick.
  - Normal room checks (`spl_spawn_place_no_room`), tier ordering (4 before 5),
    and within-tier picking still apply to unblocked lower-priority asks.
- **What is logged and posted when auto-unblock fires**:
  - **Placer log (`INFO`)**: every tick a lower-priority ask launches while a
    grace-exempt higher-priority ask is still queued, log one `INFO` line
    naming the launched ask (`<ask8>`, priority `4` or `5`), the grace-exempt
    blocking ask id(s) (`<ask8>`), their priority tier, hold class
    (`box cordoned` / `agy quota` / `weekly quota` / `silent box` /
    `After: prerequisite`), and elapsed hold minutes vs `unblock_grace_min`.
  - **Dispatch lease holder spool `note` (once per blocking ask per continuous
    hold episode)**: the first time a grace-exempt priority 1–4 ask triggers
    auto-unblock of a launchable lower-priority ask, send ONE spool `note`
    (task `spawn-queue`) to `spl_spawn_place_dispatch` (`:436-442`, fallback
    `holder`) naming the held ask id(s), priority, hold class, elapsed hold
    minutes, and configured `unblock_grace_min`, noting that launchable
    lower-priority asks are now auto-unblocking while the held ask keeps its
    queue position. Stamp `notified = 1` in `.place.prio-hold` so it never
    repeats every tick. This `note` is **in addition to** (never replaces) the
    existing `spl_spawn_place_dark_alarm` and `spl_spawn_after_alarm` blockers.
    Routine auto-unblock does **not** post to `#alerts` or to any
    customer/owner topic.

**Q11 = B / Q13 = A: priority 4–5 review seats wait behind queued higher-priority asks (msgs `fd876ec6`, `877622f3`).**

- **Rule today (SPL-9674; owner HUM-10, t1 `6d00fb7f`, 2026-12-26, msg
  `a7adc444`: "prior 2 bypasses prior 3, prior 4, and prior 5. Prior 3 bypasses
  prio 4 and prio 5")**: a review seat, takeover or LAND row of any priority
  goes first only among the rows of its own priority and waits behind every
  higher priority row that can start (a reviewed priority 2 or 3 landing:
  SPL-9747, section 3.4.1 "A reviewed landing"). Home: spec 157 section 4.5.
- **History, SPL-9120 (2026-12-22 to 2026-12-26)**: such a row of priority 2..5
  went before any author row of 2..5. Ended by SPL-9674.
- **History, Q11 = B (msg `fd876ec6`)**: its wait of priority 4–5 seats holds
  still, its precedence of priority 2–3 seats ended with SPL-9674. As written
  then: priority **1–3** logged review seats
  (`spl_spawn_place_seats:503-511`, on the standing review-seat GO
  `SPL_SPAWN_REVIEW_SEAT_GO`) keep their existing precedence ahead of priority
  2–3 non-review asks (yielding only to `ci`, flagged head, and priority 1),
  their CPU overflow pass (`spl_spawn_place_seat_take:295,552-560`), and their
  weekly review-seat mark (`env.box.quota.review_seat_max_pct`). By contrast,
  under **Q11 = B**, **priority 4–5 logged review seats also wait behind any
  non-grace-exempt queued priority 1–3 ask**: while
  `effective_barrier_prio <= 3`, no priority 4 or 5 review seat may launch —
  neither via `spl_spawn_place_band:465-469` nor via
  `spl_spawn_place_seat_take:295,552-560` past CPU overflow.
- **Priority 5 review seats wait behind queued priority 4 asks too (Q13 = A, msg `877622f3`)**:
  confirmed explicitly by the owner ("Yes, it waits behind priority 4 too";
  replaces v2.0's derived reading): when no priority 1–3 ask is queued, a
  priority 5 logged review seat still waits behind any non-grace-exempt queued
  priority 4 ask (`effective_barrier_prio <= 4`) in both
  `spl_spawn_place_band:465-469` and `spl_spawn_place_seat_take:295,552-560`.
- **Precedence once a tier unblocks**: once tier 4 unblocks
  (`effective_barrier_prio >= 4`) — or tier 5 unblocks
  (`effective_barrier_prio == 5`) — a launchable logged review seat of that
  tier launches **first within its tier** (ahead of `Resume-Lane:` asks,
  non-review asks, and within-tier class-band picking), and regains its
  review-seat overflow and weekly marks for that launch.
- **Review-seat 30-min alarm (`spl_spawn_place_seat_alarm:624-667`)**:
  suppresses the 30-min holder blocker and `#alerts` post while a priority 4–5
  review seat is waiting **only** on the intentional Q11 = B / Q13 = A priority
  barrier (parallel to `:631`, which suppresses it for intended `After:`
  holds). Once the barrier clears, if a box/quota/capacity hold stops the seat,
  the alarm fires normally.
- **Author-idle risk**: because a priority 4–5 review seat now waits behind any
  queued priority 1–3 ask (Q11 = B) and a priority 5 review seat also waits
  behind any queued priority 4 ask (Q13 = A), **written priority 4–5 work can
  sit unreviewed while its author lane idles** (occupying a window slot toward
  `SPOOL_AGENT_CEILING`, accumulating trunk rebase drift, and becoming an idle
  priority 4–5 preemption candidate if a priority-1
  capacity hold fires — though Q7 = A preserves its WIP and resumes it at the
  front of its tier).
- **How Q10 = C / Q12 = C grace time applies to waiting priority 4–5 review seats**:
  - Behind *launchable* (draining) higher-priority asks: Q10 = C / Q12 = C does
    not apply; the priority 4–5 review seat waits until the higher-priority queue
    drains.
  - Behind *held* higher-priority asks on a qualifying hold (box cordon, vendor
    quota outage, silent/dark box, or stuck `After:` prerequisite): once every
    blocking priority 1–3 ask has been held for `>= unblock_grace_min`
    (default 2 h), tier 4 auto-unblocks (and tier 5 auto-unblocks once every
    queued priority 1–4 ask is grace-exempt). Because logged review seats lead
    within their unblocked tier, the waiting priority 4–5 review seat launches
    **ahead of unblocked lower-priority coding asks**, clearing the idling
    author lane first while the held higher-priority ask keeps its queue place.
  - Behind *non-qualifying* holds (missing CLI/login, brief on another box,
    `DEGRADED`/`RECOVERING` box health, disk, capacity): the priority 4–5
    review seat stays blocked until the hold clears.

**Fleet behaviour per priority:**

| prio | queue order (`store/fleet_ask.go`) | placer when resources are free (`spl_spawn_place_band`) | placer when no resources are free (`spl_spawn_place_no_room`) |
|---|---|---|---|
| **1** | Leads all rows (`ci` first among 1, then dragged `QueueRank`, class/flag, `EnqueuedAt`, `AskID`). | Taken immediately ahead of class bands and prio 2..5: `ci`, then review seats, takeovers, rewrites and LAND rows, then the rest, each oldest first (SPL-9532). | On a capacity hold (window ceiling or fleet load/overflow hold), triggers **preemption** (below) when no box that may take it has room, to pause a running prio 5, 4, 3 or, last, 2 lane (only as much as it needs; prio 1 is never paused; HUM-10 t1 `159bec58`, msgs `99ff7e78`, `d7f064e8`, SPL-9746; t1 `d51bae23`, msg `f60f6faa`, SPL-9747; `SPAWN_PREEMPT` defaults to `dry`), lowest priority first and a worker before a review seat only within one priority (SPL-9674), and launches immediately once a slot frees (skipping `SPAWN_PLACE_GAP_MIN`). Never preempts when enough room exists or for non-capacity holds (quota, missing CLI, `After:`, cordoned box); a held prio 1 ask blocks prio 4..5 (Q9 = B) until Q10 = C / Q12 = C grace expiry if held on a box cordon, vendor quota outage, silent/dark box, or stuck `After:` prerequisite. |
| **2** | After 1, ahead of 3..5 (`QueueRank`, class/flag, `EnqueuedAt`, `AskID`). | Taken immediately ahead of class bands and ahead of every prio 3..5 row ("bypass others in the queue"). A priority 2 blocker, review seat, takeover or LAND row goes before the other prio 2 rows; one of prio 3..5 waits (SPL-9674). | Waits at the head behind any prio 1 row until resources free up. Never preempts running lanes. A held prio 2 ask blocks prio 4..5 (Q9 = B) until Q10 = C / Q12 = C grace expiry if held on a box cordon, vendor quota outage, silent/dark box, or stuck `After:` prerequisite. |
| **3** | After 1..2, ahead of 4..5. **Strict queue order (Q6 = A)**: explicit `QueueRank` (admin/owner drag or Q7 resume front-of-tier), then `EnqueuedAt`, then `AskID` — `askBefore` (`store/fleet_ask.go:350-367`) skips `askQueueRank` (`:360-362`), so refactor/bug/feature rows never jump each other inside 3. | Taken only when zero launchable prio 1..2 rows are queued: a prio 3 blocker, review seat, takeover or LAND row first (SPL-9674), then the oldest refactor row while refactor is under its 24 h floor and a box is under its load band (SPL-9837, [spec 157](../157-dispatch-automation/spec.md) section 4.18; the same within priority 2, 4 and 5), then strictly in queue `Position` order (`HEAD` directly — `spl_spawn_place_band` `:472-482` does **not** run class-band deficit sorting on prio 3; Q6 = A). Under SPL-9746 (msg `d7f064e8`), a finished and reviewed prio 3 change (LAND row) may go to master while prio 1 or 2 jobs are only waiting in the queue (when a prio 1 or 2 change is also ready, that one goes first); built by SPL-9747 ("A reviewed landing" above: only with room for every prio 1 row that can start and for it). | Waits in line. A held prio 3 ask blocks prio 4..5 (Q9 = B) until Q10 = C / Q12 = C grace expiry if held on a box cordon, vendor quota outage, silent/dark box, or stuck `After:` prerequisite. |
| **4** | After 1..3, ahead of 5 (`QueueRank`, class/flag, `EnqueuedAt`, `AskID`). | Taken **only** when resources are free AND `effective_barrier_prio >= 4` — zero prio 1..3 rows in the unfiltered queue, or every queued prio 1..3 row is Q10 = C / Q12 = C grace-exempt (box cordon, vendor quota outage, silent/dark box, or stuck `After:` prerequisite held `>= unblock_grace_min`, default 120 min). Priority 4 logged review seats obey the same barrier (Q11 = B). Once unblocked, precedence within tier 4 is: launchable prio 4 logged review seat -> prio 4 `Resume-Lane:` ask -> class-band sorting (`:472-482`) strictly among launchable prio 4 rows. | Waits in line (prio 4 review seats may use `spl_spawn_place_seat_take` past CPU overflow only when `effective_barrier_prio >= 4`; Q11 = B). A held prio 4 ask blocks prio 5 until Q10 = C / Q12 = C grace expiry if held on one of the four qualifying holds. |
| **5** | Last (`QueueRank`, class/flag, `EnqueuedAt`, `AskID`). | Taken **only** when resources are free AND `effective_barrier_prio == 5` — zero prio 1..4 rows in the unfiltered queue, or every queued prio 1..4 row is Q10 = C / Q12 = C grace-exempt (prio 1..3 per Q9 = B; prio 4 per table row 5, poll `32527755` Q1 = A, under Q9's definition of "queued"). Priority 5 logged review seats wait behind queued 1..3 (Q11 = B) and behind queued 4 (Q13 = A). Once unblocked, precedence within tier 5 is: launchable prio 5 logged review seat -> prio 5 `Resume-Lane:` ask -> class-band sorting (`:472-482`) strictly among launchable prio 5 rows. | Waits in line (prio 5 review seats may use `spl_spawn_place_seat_take` past CPU overflow only when `effective_barrier_prio == 5`; Q11 = B + Q13 = A). |

**Reconciling Q6 = A (strict queue order inside priority 3) with the 20–30% class bands.**

Today (`origin/master` `bf585dc99`), the 20–30% refactor / 20–30% bug class
bands (`SPL_SPAWN_BANDS` 24 h, `SPL_SPAWN_BANDS_DAY` / `SPL_SPAWN_BANDS_NIGHT`
in `orc/spl-spawn-share.func.sh:44-46`) are enforced in five places:

1. **Hub spawn queue tie-breaker**: `store/fleet_ask.go:180-204` (`askQueueRank`,
   `askClassRank`: `ci=0`, flagged `1`, `refactor=2`, `bug=3`, `feature=4`) is
   called in `askBefore` (`store/fleet_ask.go:360-362`) ahead of `EnqueuedAt`
   (`:363-365`) for every priority tier, including 3.
2. **Placer band pick**: `orc/spl-spawn-place.func.sh:299` (and `:317` on
   `HOLD` retry) calls `spl_spawn_place_band` (`:452-483`), which at
   `:472-482` reads live class shares via `spl_spawn_share`
   (`orc/spl-spawn-share.func.sh:66-79,141-176`) and sorts all queued prio
   2..5 rows by band deficit `(_t, -_s, _o, .position)`, reordering prio 3
   rows ahead of older prio 3 rows.
3. **Placer supply blockers and night supply lead**:
   `orc/spl-spawn-place.func.sh:275` calls `spl_spawn_place_supply`
   (`:366-394`: hourly `SPAWN SHARE` note to the dispatch holder when refactor
   or bug 24 h share is below its 20% floor and zero unheld rows of that class
   are queued) and `spl_spawn_place_supply_lead` /
   `spl_spawn_place_supply_lead_send` (`:378-380,401-433`: pre-night refactor
   supply lead against `SPL_SPAWN_BANDS_NIGHT`).
4. **Idle filler**: `orc/spl-spawn-fill.func.sh:85` calls
   `spl_spawn_fill_classes` (`:194-203`) when the queue is empty, queuing
   under-band `bug`/`feature` issues by day and `bug` only at night, skipping
   `OVER` classes.
5. **Share reporting and 24 h sampling**: `orc/spl-spawn-place.func.sh:291`
   (`spl_spawn_place_band_sample`, `:487-491`), `orc/spl-spawn-queue.func.sh:67-71`,
   and `orc/spl-spawn-share.func.sh:51-59` (`do_spl_spawn_share`).

Under **Q6 = A**, items 1 and 2 stop reordering priority 3 while items 3, 4
and 5 — plus within-tier 4 and 5 picking — keep the 20–30% bands alive:

- **Priority 3 (items 1 and 2 disabled for tier 3)**: `askBefore`
  (`store/fleet_ask.go:350-367`) skips `askQueueRank` (`:360-362`) when both
  asks have effective priority `3`, so queued priority 3 rows order strictly
  by explicit `QueueRank`, then `EnqueuedAt`, then `AskID`. In
  `spl_spawn_place_band` (`orc/spl-spawn-place.func.sh:452-483`), once `ci`,
  flagged head, prio 1, logged review seats (priority 1–3 only under Q11 = B),
  and prio 2 are checked, if the launchable head has priority `3`, the placer
  returns `HEAD` directly and bypasses the `:472-482` band-deficit sort.
- **Where the bands remain enforced**:
  - **Supply & admission**: `spl_spawn_place_supply` (`:366-394`) and
    `spl_spawn_place_supply_lead` (`:401-433`) keep nudging the dispatch
    holder whenever 24 h refactor/bug share falls below 20%, and bug rounds
    already enter at priority 2 (`fleet-rules-index.md:54`), so bugs
    naturally lead priority 3 without jumping inside 3.
  - **Idle filler**: `do_spl_spawn_fill` (`orc/spl-spawn-fill.func.sh:85,194-203`)
    continues filling empty-queue idle capacity by under-band class (and
    priority 1 first among open issues).
  - **Within tiers 4 and 5**: when unblocked by the Q9 = B / Q10 = C / Q12 = C
    barrier (and after any launchable review seat or `Resume-Lane:` row in that
    tier), `spl_spawn_place_band` (`:472-482`) still applies class-band deficit
    sorting strictly *within* launchable priority 4 rows (or strictly *within*
    launchable priority 5 rows), never across priority tiers.
  - **Measurement**: `spl_spawn_place_band_sample` (`:487-491`),
    `do_spl_spawn_queue` (`:67-71`), and `do_spl_spawn_share` (`:51-59`)
    continue sampling and reporting live and 24 h shares unchanged.
- `csi-spl-doc/doc/md/fleet-rules-index.md:57` (edited via Qto doc
  `9d7d5428-f4b3-45bb-9217-de2d10bcef8b` and exported by
  `do_spl_doctree_export_md`) is updated in B15b (tiers, Q6 A, Q9 B, Q11 B,
  Q13 A) and B15c (Q10 C / Q12 C grace auto-unblock) to record this behaviour.

**Priority-1 preemption: pausing, resuming, and notifying (`do_spl_lane_preempt`).**

1. **Trigger & thrash guard.**
   - Fires inside `do_spl_spawn_place` (`orc/spl-spawn-place.func.sh:294-298`)
     only when the launchable head has `priority == 1` (or `class == "ci"`)
     and `spl_spawn_place_no_room` holds on a **capacity** limit (window
     ceiling `SPOOL_AGENT_CEILING` or fleet load/overflow hold).
   - **A row pinned to a full box (SPL-9736; HUM-10, t1 `6d00fb7f` msg
     `271f815d`, t1 `50130074` msg `968a7a95` "the check to not OVERLOAD").**
     A row hand-pinned to a box (`hand-<box>-<slug>`, `<box>hand-<slug>`)
     that is no review seat waits there while the box is at or over the
     **high mark** of its band (`spl_spawn_place_pin_full` with
     `SPAWN_PLACE_PIN_HIGH=1`: `box <b> at N% is at or over its high mark
     (H%)`); before, it waited only past the overflow mark (200 % of the high)
     and started on a full box as one lane more (example 38 of SPL-9729). It
     never moves to another box. When that row is at effective priority 1 and
     the box is full (its high or overflow mark, `NO ROOM`, its lane cap or
     its agent window ceiling; not a cordon, `DEGRADED`, `RECOVERING`,
     `HW THROTTLE`, the disk, memory or a weekly quota), the holder's tick
     calls the pause with that box named (`spl_spawn_place_pin_p1` ->
     `spl_spawn_place_preempt` with `PREEMPT_BOX = <pinned box>`), so a lane
     of that box makes room; at most one pause per tick and one per ask. A
     home placer asks no pause, as at the head. A lane of a box other than
     the placer's is paused by its own box (SPL-9735: the far facts and
     `spawn-remote.sh --preempt`); until that box answers, the lane is not
     paused and the hold names the box in its one blocker. A load that
     cannot be read, or a box whose free CPU decides (`LOAD NOT JUDGED`, spec
     157 section 4.7), keeps today's behaviour. Review seats keep their own
     marks (the overflow mark, or `env.box.fleet_load.review_seat_overflow_pct`,
     SPL-6521, SPL-9529). Tests: `spl-spawn-place-pin-p1.tst.sh` (red on
     origin/master `a8e642c29c`).
   - **Only when no box that may take it has room (SPL-9747; HUM-10, t1
     `159bec58` msg `99ff7e78`: "If you have enough resources, you don't
     have anything to pause"; t1 `d51bae23` msg `f60f6faa`).** Before it
     names a lane, `spl_spawn_place_preempt` asks the box pick's own answer
     (`spl_spawn_place_preempt_room`, the run's cached `do_spl_box_pick`
     output): on the window ceiling with this box left out, on the fleet load
     target with every box. A box named there has room: nothing is paused,
     and the line says so: `INFO priority 1 head: ask <ask8> would pause no
     lane: room on <box>` (`paused no lane` with `SPAWN_PREEMPT=live`). With
     this box at its ceiling and every other box held (any hold, or no other
     box with the CLI), only this box can take the job and a pause is named.
     On the fleet load target a hold a pause cannot lift (every box
     `CORDONED`, past the disk headroom mark, in its recovering hold, or out
     of its weekly quota) pauses nothing. The pick with no answer, or a box
     with no load sample (`WARN box <b>: no load sample`, it may have room):
     nothing is paused, one `WARN priority 1 head: ... nothing is paused`.
     A pinned job counts its own box only (SPL-9736, above). Tests:
     `spl-lane-preempt.tst.sh` case 13.
   - At most `SPAWN_PREEMPT_MAX_PER_TICK` (default `1`) lane is preempted per
     tick; at most one preemption per prio-1 ask; a resumed lane is immune
     for `SPAWN_PREEMPT_COOLDOWN_MIN` (default `5` min) after resume to
     prevent oscillation.
2. **Which running lanes are eligible vs protected.**
   - Live lanes and their priorities come from `GET /v1/operator/fleet-lanes`
     (`hub/fleet_lanes_view.go:158` `lanePrio`; a live worker lane whose
     issue has no priority counts as `3`).
   - **Eligible (SPL-9746, SPL-9747; HUM-10, 2026-12-27, t1 `159bec58`, msgs `99ff7e78`, `d7f064e8`; t1 `d51bae23`, msg `f60f6faa`: "prior 1 pauses prior 3 and prior 2 until there is capacity for prior 1")**: with enough room for both, nothing is paused; when a queued priority 1 job finds no room on any machine, live worker lanes with effective priority **5, 4, 3 or 2** are eligible, in that order (`5 -> 4 -> 3 -> 2`, SPL-9584, SPL-9674): a priority 2 lane only when no lane of 5, 4 or 3 is left to pause, and only as much as the job needs. Priority 1 work is **never** paused. `SPAWN_PREEMPT` defaults to `dry`.
   - **Protected (never preempted)**:
     - Priority **1** lanes (`ci` lanes count as 1). A priority **2** lane is not protected, it goes last (above).
       A running `ci` lane counts as 1 in the picker's `lprio` (SPL-9736),
       on every box: its fleet-lanes row carries no class and its issue's
       priority (3 or 5 by default), so the lane's own box reads its class
       into its facts (`spl_lane_preempt_facts`: `ci: true` from
       `<spool>/<id>/lifetime/class`, written by the placer's launch of a
       `ci` row, `spl_spawn_place_class_note`, else its brief's `Class:`
       line), and `spl_lane_preempt_ci` marks the lane from them. A lane of
       another box is a `ci` lane by the facts that box sent; facts not read:
       the lane is not paused, and the box asked to pause its own lane reads
       its facts again first. Test: `spl-lane-preempt.tst.sh` case 12.
     - A lane a priority 1 row waits on (SPL-9674, owner msg `5eeda7af`): one of
       its issues, or its slug (its worktree's branch), is an `After:` target of
       that row or of its chain; the review, takeover, rewrite and LAND lanes of
       a target slug's issue too (`spl_lane_preempt_waited`). One log line names
       it: `INFO prio-1 preemption: <id>@<box> (priority 5) is protected, it
       counts as 1: priority 1 ask <ask8> waits on <target>`. When the queue
       cannot be read, no lane is paused in that round.
     - Role seats (`RoleSeat == true`: orchestrator, dispatcher, failover, OD
       pool seats).
     - Lanes under a human hold (`$SPOOL_ROOT/<id>/.human-hold`,
       `do_spl_wd_hold`).
     - Lanes mid-push or mid-pre-push gate (`ROTATE_LANE_GATE_RE`, SPL-4820)
       or running a terraform/apply step.
     - Lanes whose work was already `ACCEPTED` (already closing).
     - A lane whose facts (hold, gate, `ACCEPTED`, idle) were not read: the
       next one is taken (SPL-9735).
   - **Every box (SPL-9735)**: the pick covers the live lanes of all boxes; for
     a head pinned to a box, the lanes of that box.
     - The hub's `fleet-lanes` view gives the lanes and priorities; the facts
       and the pause itself are asked of the lane's own box
       (`spawn-remote.sh --preempt ... facts|pause`), answered by its existing
       every-minute receiver, `spawn-remote.sh --serve`
       (`lib/spawn-remote-preempt.inc.sh`). Only the orch lease holder may
       ask. A box that does not know the request never answers, so its lanes
       are never paused.
     - The placer never waits inside a run: it asks, and a later run reads the
       answer. While the lane that would go first is on a box asked under
       3 min ago, nothing is paused; after that its lanes count as not read.
     - The other box checks for itself: it pauses only a live lane of its own,
       only for an ask it reads as queued at priority 1 in the hub's queue, on
       facts read again, and not for a request over 3 min old. No answer in
       5 min: the lane counts as running and the next one is taken.
     - One pause per ask on all boxes: just before `paused.json`, the pausing
       box creates the ask's one row on the hub (role `preempt`, an id made
       from the ask's); the hub creates it once, a second box pauses nothing.
       No answer from the hub: nothing is paused.
     - The priority 1 job starts on the paused lane's box, unless it is pinned.
   - **Victim selection order (SPL-9674: strict priority)**:
     1. **Qualifying box**: eligible lanes on any box; for a pinned head,
        only those of its box (SPL-9735).
     2. **Lowest priority first, then worker before review seat (SPL-9674, SPL-9746)**:
        **5**, then **4**, then **3**, then **2** (HUM-10 msg `f60f6faa`,
        SPL-9747; tests: `spl-lane-preempt.tst.sh` cases 1 and 13); only
        within one priority is a worker lane (coding, docs, etc.) paused before
        a review seat (`-reviewer` slug, or an R7 row). Thus a priority 5
        review seat is paused before a priority 3 coding lane. Owner HUM-10, t1
        `6d00fb7f`, msgs `0fdfadef` and `a7adc444`; it replaces Q8 = A.
        First of all within a priority goes a lane that was lowered to it
        (its brief's `Priority:` is more urgent; HUM-10's example 42, SPL-9735).
     3. **Box load tie-break**: on a global overflow hold, within the same
        priority and kind (worker or review), prefer the box with the
        highest load holding a candidate.
     4. **Pane state & age**: idle/waiting panes before active mid-turn panes;
        among equals, youngest (`AgeS` ascending) to minimize lost context.
        (Under Q11 = B / Q13 = A, a priority 4–5 author lane idling while its
        review seat waits behind higher-priority asks naturally falls into
        this idle-pane tier and is paused cleanly with WIP preserved before an
        active lane of the same priority.)
   - **No eligible victim** (every running lane is prio 1 or protected):
     preempt nothing, log `INFO prio-1 preemption: no eligible prio 2..5
     victim`,
     and send ONE rate-limited `blocker` to the dispatch lease holder naming
     the prio-1 ask and why no slot could be freed.
3. **How a victim lane is paused safely (zero lost WIP; decided Q7 = A, msg `9b05df65`).**
   - Named action `orc/spl-lane-preempt.func.sh` (`do_spl_lane_preempt`, dry
     run unless `DRY_RUN=0`):
     1. Sends the victim a spool `note` (on its own `--task`) + pane poke:
        `PAUSED for priority-1 ask <ask8> (topic <topic8>): finish current command, do not start new edits; pausing in <grace>s.`
     2. Waits up to `SPAWN_PREEMPT_GRACE_SEC` (default `60` s, event-driven
        poll for idle prompt / no active push or pre-push gate; never a blind
        `sleep`). If a push/gate starts during grace, aborts preempting that
        lane and picks the next victim.
     3. Saves unfinished work via `do_spl_lane_wip_push`
        (`orc/spl-lane-wip-push.func.sh`, spec 102 section 5.4) to
        `refs/heads/wip/<lane-branch>`. A secret-scan hit (exit 3) aborts
        preempting that victim, notifies the holder, and moves to the next
        victim.
     4. Writes `$SPOOL_ROOT/<id>/lifetime/paused.json` (`paused_at`,
        `paused_by`, `preempted_by_ask`, `preempted_by_topic`,
        `original_priority`, `original_issue`, `worktree`, `branch`,
        `wip_ref`, `session_id`, `vendor`, `box`, `resume_ask_id`). Keeps the
        worktree, branch, and `$SPOOL_ROOT/<id>` intact: does **not** run
        `agent-id-retire.sh`, and `csi-spl-utl/src/bash/scripts/workdir-sweep.sh`
        adds a `KEEP paused` rule while `paused.json` exists.
     5. Closes the tmux window cleanly via `tmux-close-window.sh --agent <id>`
        (no `SIGKILL`), freeing its window slot and CPU/RAM.
     6. Re-checks room and launches the prio-1 ask immediately (bypassing
        `SPAWN_PLACE_GAP_MIN`).
4. **How a paused lane resumes (decided Q7 = A, mandatory).**
   - Step 3.4 automatically re-enqueues a resume ask in `fleet_asks` carrying
     the victim's original `discussion`, `class`, `priority` (3/4/5), and
     `Resume-Lane: <id>` in its brief. The lane's issue stays `wip` (never
     `diss` or closed) so `lanePrio` and `/exit-clean` keep working unchanged.
   - **Front-of-priority placement**: because `PutFleetAsk` resets `EnqueuedAt`
     to zero (`store/fleet_ask.go:501`) and `UpdateFleetAsk(AskQueue)` stamps
     `EnqueuedAt = now` (`store/fleet_ask.go:459-460`), `do_spl_lane_preempt`
     places the resume ask at the **front** of its priority tier `P` using the
     hub's existing `ask_op position` (`hub/fleet_ask_order.go:223-267`,
     `MoveFleetAsk` / `askPlanMove`, `store/fleet_ask.go:619-661`), citing
     owner decision msg `9b05df65-2777-4d4e-843a-0dc6af103a36`, whenever at
     least one other queued ask already sits at priority `P`: `after` = the
     first queued ask at priority `P`, `before` = the queued ask directly
     above it (or `null` if none). Note: reusing `9b05df65` as `owner_msg` on
     every auto-resume is a standing-authorisation use of `ask_op position`
     (parallel to `SPL_SPAWN_REVIEW_SEAT_GO` on `SPAWN_BYPASS`), extending
     `hub/fleet_ask_order.go:36-39`'s per-move owner-ask use. This assigns the
     resume ask the lowest `QueueRank` in tier `P`, ahead of older rows and
     other classes in `askBefore` (`store/fleet_ask.go:354-365`). When no
     other queued ask sits at priority `P` yet, do **not** call `MoveFleetAsk`
     with a `P+1` ask as `after` (`store/fleet_ask.go:638-642` adopts `after`'s
     priority); the resume ask is already first in `P`, and
     `spl_spawn_place_band` (B16c) also prefers a queued `Resume-Lane:` row
     ahead of non-review unranked peers within its priority tier `P` (after any
     launchable logged review seat of tier `P`, ahead of within-tier class-band
     picks in tiers 4–5).
   - When resources free up and the placer reaches the resume ask under the
     1..5 rules (including Q9 = B's unfiltered barrier and Q10 = C / Q12 = C's
     grace auto-unblock for tiers 4–5):
     - On the original box: restores the lane in its preserved worktree and
       branch (`restore-<vendor>.sh`, reusing `session_id` if present, else a
       fresh session on the same worktree with a resume prompt referencing
       `paused.json` and `wip_ref`), deletes `paused.json`, and sends a
       resume `note`.
     - If the original box is unavailable: falls back to `do_spl_lane_handover`
       Mode B from `wip_ref`.
5. **Who is told.**
   - **Preempted lane**: spool `note` before window close (why paused, WIP
     preserved, resume ask id) and on resume.
   - **Dispatch lease holder** (`spl_spawn_place_dispatch`): one spool `note`
     on `spawn-queue` naming the preempting prio-1 ask + topic, paused lane
     `<id>@<box>` + priority + issue key, WIP ref (if pushed), and resume ask
     id (and one `note` on resume).
   - **Paused lane's issue**: one `do_spl_issue_comment` on pause and one on
     resume (never posting directly into a customer/owner topic).
   - **Audit / `#alerts`**: structured workspace log events
     `queue.lane_preempted` and `queue.lane_resumed`; `#alerts` only on
     preemption failure (no eligible victim or secret-scan abort), never
     routine pauses.

#### 3.4.2 Retiring the "prio" word rule (v1.8, poll `32527755` Q2 = B)

Owner HUM-10 (`c2838b08`, poll `32527755` Q2 answered **B Drop the word rule**,
msg `3ed8fd13`).

- **Where it lives today (`7481e6cac`)**:
  - Spec & active docs updated by B14:
    - `csi-spl-doc/specs/157-dispatch-automation/spec.md` **section 4.1**
      ("The owner's prio word puts its ask at the head of the queue (v0.7,
      SPL-5524)", lines 631-640) -> mark retired in B14;
    - `csi-spl-doc/doc/md/fleet-rules-index.md:56` -> remove prio word
      sentence and `owner_prio_word` code/test refs in B14;
    - `csi-spl-doc/doc/md/rounds-rulebook.md:320` -> remove "by the owner's
      prio word" (via its source Qto doc `e621cc32-df7f-49e9-a33c-6d1f872e985c`
      and `do_spl_doctree_export_md`) in B14;
    - `csi-spl-doc/specs/153-monitoring-lanes-tab/spec.md:2603` -> update
      C153's test citation from `TestOwnerPrioWordOperatorQueue` in
      `hub/owner_prio_word_test.go` to `TestTopicPriorityOperatorQueue` in
      `hub/topic_priority_test.go` in B14;
    - `csi-spl-doc/specs/177-reporter-role/checklist.md:151` -> remove
      "`1` on owner prio word, `SPL-5524`" in B14.
    - Historical references left unchanged as pre-v1.8 design context:
      `csi-spl-doc/specs/182-topic-loop-prompt/spec.md:334` and
      `csi-spl-doc/specs/185-message-forward/spec.md:321,406` (both explain
      why those features skipped `ownerPrioWord` at the time they were
      written; they describe no live trigger once `ownerPrioWord` is deleted).
  - Code & config: `hub/owner_prio_word.go` (`prioWordIn`, `ownerPrioWord`,
    `setPrioWord`, `logPrioWordAsks`), `hub/owner_prio_word_test.go`,
    `hub/wui.go:667` (`s.ownerPrioWord(...)`), `hub/server.go:116-118`
    (`Options.OwnerPrioWords`), `api/cmd/spool/hub.go:426`,
    `api/internal/config/config.go:391-394,788-796,808`
    (`SPOOL_HUB_OWNER_PRIO_WORDS`, `ownerPrioWordsOff`),
    `api/internal/config/owner_prio_words_test.go`, and `example.env.yaml:256`.
- **Shared helpers and tests to keep and relocate (do NOT delete)**:
  - `operatorOwner` (`hub/owner_prio_word.go:91-93`) and `prioWordOwners`
    (`:75-85`, renamed to `priorityOperatorTenant`) are still called by
    `hub/topic_priority.go:98` (`priorityToOperator`) and
    `hub/topic_priority_follow.go:237` (`opOwnerCached`) for the v1.6
    cross-workspace operator-owner rule -> relocate to `hub/topic_priority.go`.
  - `TestTopicPriorityOperatorQueue` (`hub/owner_prio_word_test.go:234`)
    proves `priorityToOperator` on `PUT /v1/topics/{task_id}/priority` ->
    **move into `hub/topic_priority_test.go`** in B14 before deleting
    `hub/owner_prio_word_test.go`.
  - `prioOwnText` and `prioFenceRe` / `prioCodeRe` / `prioQuoteRe`
    (`hub/owner_prio_word.go:34-45`) are still called by
    `hub/topic_create_prio.go:40` (`createPrioSuffix`) -> relocate to
    `hub/topic_create_prio.go`.
  - `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh` tests the
    placer's priority-1 head selection (not word scanning) and stays: B14
    updates its header comment (`:3-6`, removing the deleted
    `TestOwnerPrioWordMovesAskToHead` reference), and B15b flips its case 2b
    (`:66-70`, prio 3 strict FIFO under Q6 = A) and case 3 (`:12,72-76`, where
    priority 2 previously went through the bands).
- **What replaces it and why**:
  - **No automatic free-text word scanner replaces it.** Priority is set only
    through explicit controls:
    1. the **1..5 priority chooser** in the topic header (`PUT /v1/topics/{task_id}/priority`, section 3.3);
    2. the **explicit trailing `prio:N` token** of v1.7 on a new topic's
       first post (`prio:N`, `prio:0N`, `prio-N`, `prio-0N`, `prio N`,
       section 3.3.1, `hub/topic_create_prio.go`);
    3. the **channel default priority** for new topics (section 3.3.2);
    4. the issue priority field (bidirectional sync, section 3.4 item 4) and
       the operator queue priority/drag controls (`hub/fleet_ask_order.go`).
  - **Why**: under v1.8, priority 1 triggers preemption of running priority
    3..5 lanes. Scanning ordinary prose for words like `"prio"` or `"urgent"`
    causes false-positive escalations whenever the owner discusses priority
    rules or mentions urgency in passing. Keeping the trailing `prio:N` token
    of v1.7 gives fast keyboard entry with an unambiguous explicit digit
    `1..5` at the end of an opening post, stripped on store.

#### 3.4.3 The queue as a text graph (v2.8, SPL-9596)

Owner HUM-10 (t1 `2bd9d9df`, msg `8ca93ac9`): "Can you build now a console
like gragh of those dependencies and the prio order"; form `3cdbc423`, answer
A (msg `818895c2`): a command that prints it live in the terminal.
`cd csi-spl-orc && ./run -a do_spl_spawn_queue_graph`
(`orc/spl-spawn-queue-graph.func.sh`) is read-only and prints, at most 72
wide and in ASCII:

- the time of the read, then RUNNING NOW: priority, issue, title and box of
  each live lane, no role seat (`P-`: its issue is no longer open);
- per priority 1..5 the jobs that CAN START, in the order of 3.4.1 (a ci row,
  then review, takeover and LAND rows, then the queue's order; the class
  bands of priority 4 and 5 may still pick another row of the same priority).
  Priority 3..5 behind one that can start is a count; `GRAPH_FULL=1` lists it;
- those that WAIT: `A > B` means B starts only when A has landed, `-+->` that
  several follow one job, `> ...` that the chain goes on in a line below. A
  paused discussion, an issue on hold, a work window, a hold of the placer and
  a brief that is not on this box are said in words; a loop of `After:` lines
  reads "waits in a circle". "No room now" keeps a job at its place in line.

The issue on hold is the graph's own reading: the placer does not check it.
A read that fails (queue, lane map, issues) gives one line and no graph.

### 3.5 i18n

- New keys in `csi-spl-wui/i18n/locales/en.json` and the same keys in the
  other 18 locale files (19: bg el en es et fi he lt lv mk nl pl ro ru sk sr
  sv tr uk). `i18n-parity.test.mjs` refuses a missing key; the raw-text
  ratchet refuses a literal (developer guide 2.4). Row B4 landed them; the
  16 keys below, no slot-3 key (D12).

| key | en |
|---|---|
| `feed.topic_list.label` | Topic list |
| `feed.topic_list.filter` | Filter |
| `feed.topic_list.filter_new` | New |
| `feed.topic_list.filter_all` | All |
| `feed.topic_list.sort` | Sort by |
| `feed.topic_list.sort_last` | Last update |
| `feed.topic_list.sort_count` | Number of messages |
| `feed.topic_list.sort_prio` | Priority |
| `feed.topic_list.window` | Sorted: the {n} topics loaded |
| `feed.topic_list.window_new` | Showing new among the {n} topics loaded |
| `feed.topic_list.empty_new` | No new topics. |
| `topic.priority.label` | Priority |
| `topic.priority.short` | prio: (v1.5: lower case and a colon in every locale, e.g. fi "prior:"; v1.4: the chooser's label; `label` stays the badge's title) |
| `topic.priority.hint` | 1 is the most urgent, 5 the least. The orchestrator serves 1 first. (v1.8: "1 starts now (may pause 3–5), 2 next, 3 in queue order, 4 after 1–3, 5 after 1–4.") |
| `topic.priority.badge` | P{n} |
| `topic.priority.saved` | Priority set to {n}. |
| `topic.priority.failed` | Could not save the priority ({token}). |

**v1.8 channel default priority keys** (added in build row B19 across all 19 locales, reviewed via `do_spl_lang_review_gct` / agy at B21):

| key | en |
|---|---|
| `channels.properties.default_priority_label` | Default priority |
| `channels.properties.default_priority_hint` | New topics in this channel start at this priority (3 when unset). Changing it does not affect existing topics. |
| `channels.properties.default_priority_owner_only` | Only the workspace owner can change the default priority. |
| `channels.properties.default_priority_reset` | Reset to default (3) |
| `channels.properties.default_priority_saved` | Default priority saved. |
| `channels.properties.default_priority_failed` | Could not save the default priority ({token}). |
| `tenant_settings.col_default_priority` | Default priority |
| `tenant_settings.default_priority_unset` | 3 (default) |

agy reviews all 19 locales as the LAST step before the text ships (the
language rule, global CLAUDE.md "Spawn an agent"): build row B11.

## 4. Case table

- Each case has a red control: a change to the code under test that must
  turn the case red, so no case passes without testing anything.
- Nothing is built yet, so every case is **planned, not run**. On
  `25e1686d6` each case is red because its code or test file does not
  exist, except the guards C104, C202, C203 and C402, which hold today's
  behaviour and are green by design; their red control is the planted
  change in the table.
- The "test" column names the file the build row writes.

| id | part | case | expected | red control | test (planned) |
|---|---|---|---|---|---|
| C101 | 1 | channel page header | `topic-list-control` is in `feed-header`, before `card-clip-control` | remove the component from FeedHeader | `csi-spl-wui/tests/e2e/topic-list-control.test.mjs` |
| C102 | 1 | DM and lobby headers | the same control on both | mount it on the channel page only | same |
| C103 | 1 | keyboard | Tab lands on the filter group, the arrows move, Escape closes | drop `role="radiogroup"` | same |
| C104 | 1 | initial chunk | `ci_initial_gzip_kb` stays within its budget | a static import of the control in FeedHeader | `cd csi-spl-orc && ./run -a do_spl_perf_budget` (spec 027 `perf-budgets.json`) |
| C201 | 2 | filter New | only cards with `unreadOf` > 0 | the test always returns true | `csi-spl-wui/tests/unit/topic-list-order.test.mjs` |
| C202 | 2 | filter All | every card, in today's order | the New test applied under All | same |
| C203 | 2 | sort Last update | the same as `channelView` today | sort by first_ts | same |
| C204 | 2 | sort Messages | higher count first, ties by last update | ascending sort | same |
| C205 | 2 | sort Priority | 1 before 5; a topic with no priority sorts as 3, between a 2 and a 4 | no priority sorts first | same |
| C206 | 2 | stable ties | equal keys keep last-update order, then task_id | drop the tie-break | same |
| C207 | 2 | the loaded-topics line | shows under a sort and under New only when an older page exists, as a 1.5 s snackbar (SPL-6605) | always shown, or a permanent line | e2e as C101 |
| C208 | 2 | unread and the sort (SPL-9666, msg `7040e142`; was "unread edge with a sort") | the chosen sort alone orders the cards, unread or not: an unread P5 below a read P2, also when the message arrives while the list is open | compare unread before the sort key | unit as C201; `csi-spl-wui/tests/e2e/topic-list-sort-unread.test.mjs` |
| C209 | 2 | the choice survives a reload | same filter and sort after a reload in the same browser | not stored | e2e as C101 |
| C210 | 2 | New and the unread mark agree | every card `unreadFirst` counts as unread is kept by New | pass `channel.unreadFor` as `unreadOf` | unit as C201 |
| C301 | 3 | store set / read | `SetTopicPriority` 4, then read 4; an unset topic reads 3 | skip the write | `store/topic_priority_test.go` (Postgres + memory) |
| C302 | 3 | bounds | 0 and 6 refused, 1 and 5 accepted | widen the CHECK | same |
| C303 | 3 | change stamp | a set moves the tenant stamp; `TestChangeStampTriggerCatalogue` lists the table | drop the trigger | `store/change_stamp_test.go` |
| C304 | 3 | tenant isolation (RLS) | tenant B reads none of tenant A's rows | drop the RLS policy | `store/topic_priority_test.go`, as spec 099 7.4 |
| C305 | 3 | read door | a reader outside the channel gets 404 on PUT | skip the door check | `hub/topic_priority_test.go` |
| C306 | 3 | policy | with "Who can archive topics" = admins, a member gets 403 | skip `mayArchiveByPolicy` | same |
| C307 | 3 | list rows carry it | a `GET /v1/view/topics` row has `priority` | drop the join | same |
| C308 | 3 | delta | a set after the cursor lists the topic in a `since=` answer | no change kind | `hub/view_delta_test.go` (the delta has no test file of its own in `store/`) |
| C309 | 3 | live frame | a second client sees the new value without a refetch | no frame | `csi-spl-wui/tests/e2e/topic-priority.test.mjs` |
| C310 | 3 | header row 2 (v1.5) | the chooser is on the topic header's row 2, above the root, in both Message orders, one per pane | at the newest end | same |
| C311 | 3 | failed save | the old value comes back and the error line shows | keep the clicked value | same |
| C312 | 3 | card badge | `P2` on a card set to 2, `P5` at 5; `P3` at 3 and when nobody set it (SPL-9686) | no badge at 3 | `csi-spl-wui/tests/e2e/topic-priority-badge.test.mjs` |
| C315 | 3 | the label's place (B8b) | at 1440 and 390 px, sorted by last update and by priority, every card P1 to P5 has its label on its checkbox's centre (1 px), none in the header line; hover, focus and select show the checkbox instead; on a phone a selection moves nothing, no text is under the label and the text starts 25 px from the screen edge (SPL-10192); font sizes 1, 3 and 5, titles and rows, right to left; the paused and pinned-new badges stay in the header line; a priority that arrives late moves nothing | the label in the header line | `csi-spl-wui/tests/e2e/topic-priority-badge.test.mjs` |
| C314 | 3 | the bar on row 2 (v1.5) | at 360 and 390 px the bar is 177 x 32 px (+-3%; >= 1.5x the v1.4 height, >= 1.8x its width), at 1440 px 132 x 18, as tall as the card-size control (80 x 18 at 1440), bar left and control right on row 2 under the whole title, labelled "prio:"; every value taps and saves, also 15 px above its cell; after a pick "✓ N" is on the bar's line and on neither the bar nor the card-size control, adds no height and is gone by 1000 ms, reduced motion too; at 320 px and for el and he at 320/360 row 2 stays one 44 px line | the v1.4 centred 64 x 14 bar | `csi-spl-wui/tests/e2e/topic-priority-phone.test.mjs` |
| C422 | 3 | the phone's compact header (SPL-7320) | at 390 x 844 and 360 x 780, with a 100-character title, the header is at most 25% of the screen height; the title is alone with Back in its stripe (SPL-9713), 2 lines (SPL-9331; a tap shows it whole, a second cuts it; focused, it is a button with `aria-expanded`, Enter shows it whole and Space cuts it); the Pause button shows no text and is named "Pause agents"; the tag adder reads "T", named "Add tag"; at 1440 the title is at most 2 lines with the same toggle, Archive keeps its text and the tag adder has the new-topic (+) button's fill, text colour, shadow and round ends, less tall than it | before SPL-7320: 197 px at 360 x 780 (a 4-line title), the Pause and tag adder words | `csi-spl-wui/tests/e2e/phone-topic-head-compact.test.mjs` |
| C313 | 3 | i18n parity + raw text | all 19 locales hold every new key; the raw-text count does not rise | a literal "Priority" in the template | `csi-spl-wui/tests/unit/i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs` |
| C401 | 4 | queue order | of two queued asks in one class, the priority 1 ask is position 1 even when queued later | the rank ignores priority | `store/fleet_ask_queue_test.go` |
| C402 | 4 | no priority = today | asks with no discussion keep the class, EnqueuedAt order | the default ranks first | same |
| C403 | 4 | class vs priority | priority first (Q5 A): a priority 1 feature before a priority 3 bug and before a ci row with no priority | class first (Q5 B) | same |
| C404 | 4 | discussion resolve | `dispatch-<topic8>` with one match sets `discussion`; two matches leave it NULL | take the first match | `hub/box_ask_test.go` |
| C405 | 4 | queue table | the `PRIO` column shows 1..5 | the column dropped | `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh` |
| C406 | 4 | unanswered posts | a priority 1 post comes before an older priority 5 post | ORDER BY received_at only | `store/unanswered_test.go`, `csi-spl-orc/src/bash/tests/unanswered-sweep-pg.tst.sh` |
| C407 | 4 | lane follows its discussion (v1.2) | a priority set to 1 after the lane and its issue exist: the issue and the lane show 1; a later 3 follows; an issue on the default discussion only keeps 5 | the lane stays at 5 (master 77463637a) | `hub/topic_priority_follow_test.go` `TestTopicPriorityFollowsToIssuesAndLanes` (Memory + Postgres) |
| C408 | 4 | the 5-min sweep (v1.2) | `prio-sync` dry run lists the change and writes nothing; `--apply` writes it, counts the unset issues, walks every workspace from the operator one; a second run changes nothing | the op does not exist | `hub/topic_priority_follow_test.go` `TestTopicPrioritySyncOp`, `csi-spl-orc/src/bash/tests/spl-topic-prio-sync.tst.sh` |
| C409 | 4 | the PUT agrees with the sweep (v1.2, R7 W1) | an operator issue on a far priority 1 topic and an own topic: the own topic's PUT to 3 leaves it at 1, the next sweep changes nothing | the PUT's operator run reads its own workspace only: prio 3 (ca1176c0f) | `hub/topic_priority_follow_test.go` `TestTopicPriorityPutAgreesWithSync` |
| C410 | 4 | prio word rule retired (v1.8) | an owner browser post containing "prio", "priority one" or "urgent" leaves its topic at 3; a new topic ending with `prio:1` still sets 1; `priorityToOperator` still copies an operator owner's PUT across workspaces | restore `s.ownerPrioWord` call in `hub/wui.go` | `hub/topic_create_prio_test.go` `TestOwnerPrioWordRemoved`, `hub/topic_priority_test.go` `TestTopicPriorityOperatorQueue` (moved from `hub/owner_prio_word_test.go:234`) |
| C411 | 4 | prio 2 jumps bands and 3..5; a review-seat GO leads its own priority only (SPL-9674) | a queued prio 2 feature launches ahead of a queued prio 3 or 4 under-band refactor without preempting running lanes (`spl-spawn-place-owner-prio.tst.sh` case 3 `:72-76` flips from "goes through bands" to "launches ahead of bands"); a logged review seat on an owner GO goes ahead of the non-review asks of its own priority and waits behind a higher one (SPL-9674; `spl-spawn-place-owner-prio.tst.sh` cases 2 and 3) | keep `bf585dc99` `spl_spawn_place_band` (ignores `.priority` for prio 2..5) or let a prio 3 seat pass a prio 2 head | `csi-spl-orc/src/bash/tests/spl-spawn-place-prio-tiers.tst.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh` |
| C412 | 4 | prio 3 strict FIFO (Q6 = A); prio 4 & 5 unfiltered barrier (Q9 = B + table row 5) & prio 4–5 review-seat barrier (Q11 = B, Q13 = A) (v2.1) | prio 3 rows order and launch strictly in `QueueRank` / `EnqueuedAt` order with zero class-rank or class-band jump (`spl-spawn-place-owner-prio.tst.sh` case 2b `:66-70` flips from "band pick takes the bug" to "strict FIFO takes the prio 3 head"); a prio 4 row — including a prio 4 logged review seat (Q11 = B, in both `spl_spawn_place_band:465-469` and `spl_spawn_place_seat_take:295,552-560`) — launches ONLY when zero non-grace-exempt prio 1..3 rows are queued in the unfiltered queue (`After:` within grace, dark box within grace, pinned full/cordoned box within grace, agy/vendor quota within grace, brief on another box, missing CLI/login, or runtime launcher `HOLD` `rc == 10` in `spl_spawn_place_take_next` blocks launchable prio 4–5 rows and logs the blocking held ask); a prio 5 row — including a prio 5 logged review seat (Q11 = B behind 1..3; **Q13 = A** behind queued prio 4 even when zero prio 1..3 asks are queued, in both `spl_spawn_place_band:465-469` and `spl_spawn_place_seat_take:295,552-560`) — launches ONLY when zero non-grace-exempt prio 1..4 rows are queued; `spl_spawn_place_seat_alarm:624-667` suppresses `#alerts` when a prio 4–5 review seat waits solely on the Q11 = B / Q13 = A barrier; once unblocked, a tier's logged review seat launches ahead of non-review asks and class bands reorder only within prio 4 (or within prio 5) | filter holds (`:284-289`) before computing the 1..3 / 1..4 barrier, let `spl_spawn_place_take_next` (`:307-320`) fall through from a non-exempt held prio 1..3 row to a prio 4..5 row, let a prio 4–5 review seat launch via `spl_spawn_place_band:465-469` or `spl_spawn_place_seat_take:552-560` while a prio 1..3 ask is queued, let a prio 5 review seat launch while a prio 4 ask is queued (Q13 = A red control), fire `spl_spawn_place_seat_alarm` on an intentional Q11 = B / Q13 = A wait, or keep `askQueueRank` / `spl_spawn_place_band` class-band sorting active inside prio 3 | `store/fleet_ask_queue_test.go` `TestFleetAskQueuePrio3NoClassJump` (B15a), `csi-spl-orc/src/bash/tests/spl-spawn-place-prio-tiers.tst.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh` (B15b) |
| C420 | 4 | Q10 = C / Q12 = C auto-unblock after grace time for box cordon, vendor quota, silent-box, and stuck `After:` holds (v2.1) | reads `env.box.spawn_priority.unblock_grace_min` (default `120` min, `SPAWN_PRIO_UNBLOCK_GRACE_MIN` override, `0` = disabled); tracks first sighting in `<asks dir>/.place.prio-hold` (taking `first_epoch` from `.place.dark` field 3 and retaining `"silent box"` rows while `.place.dark` lists the ask so the 30-min `SPAWN_PLACE_DARK_RETRY_MIN` retry release never resets hold age); a prio 1..3 ask held on any of the four qualifying holds — box cordon (`*CORDONED*`), vendor quota outage (`*"agy "*quota*` or `*weekly*`, excluding `"the agy program or its login is missing"`), silent/dark box (`*"no reply from"*` via `spl_spawn_place_dark_hold` or runtime `spl_spawn_place_launch` exit 8 -> `rc == 10`, or active `.place.dark` row), or stuck `After:` prerequisite (`"held: waiting on "*` via `spl_spawn_place_after_hold`, excluding post-land delay `*"placed after its"*` from `spl_spawn_after_delay_state:230`) — stays blocking while `< unblock_grace_min` and becomes grace-exempt at `>= unblock_grace_min` (including a prio 1 row dark for 130 min that `spl_spawn_place_dark_hold` released for its 30-min retry window and was not tried in that tick), auto-unblocking launchable prio 4 asks (with a waiting prio 4 logged review seat picked ahead of prio 4 coding asks) and prio 5 asks when all prio 1..4 asks (including held prio 4) are grace-exempt (with a waiting prio 5 logged review seat picked ahead of prio 5 coding asks), across both pre-line holds and runtime `rc == 10` holds in `spl_spawn_place_take_next`; every held higher-priority ask keeps its queue position, priority, `.place.wait` line, and `queued` state, and immediately re-engages the barrier when its hold clears; existing `spl_spawn_place_dark_alarm` (`:1725-1735`) and `spl_spawn_after_alarm` (`orc/spl-spawn-after.func.sh:321-354`) blockers still fire unchanged; mixed blockers (one grace-exempt qualifying hold + one non-exempt launchable, under-grace, post-land `After:` delay, missing-CLI/login, away-box, `DEGRADED`/`RECOVERING`, `DISK`, or capacity-held ask) keep lower priorities blocked; emits a placer `INFO` log every unblocked tick and ONE spool `note` to `spl_spawn_place_dispatch` per continuous hold episode (never `#alerts`) | skip the grace check or measure hold age from `.place.wait`'s overwritten epoch (`:1742`), clear a silent-box hold on the 30-min `SPAWN_PLACE_DARK_RETRY_MIN` retry release instead of keeping `.place.dark` field 3 (R7 c-062 W1 red control: a prio 1 row dark for 130 min, released by the 30-min retry window and not tried in that tick, must still be grace-exempt), fail to auto-unblock a silent/dark-box hold or a stuck `After:` hold after `unblock_grace_min` (Q12 = C red controls), treat a post-land `After:` delay (`*"placed after its"*`, `spl_spawn_after_delay_state:230`) as a stuck `After:` hold (W2 red control), suppress `spl_spawn_place_dark_alarm` or `spl_spawn_after_alarm` on grace expiry, treat missing agy CLI/login / missing vendor CLI / away-box / `DEGRADED` / `DISK` as qualifying holds, unblock when a second 1..3 (or 1..4 for prio 5) ask is still non-exempt, drop or demote the held ask on unblock, or send the holder `note` on every tick | `csi-spl-orc/src/bash/tests/spl-spawn-place-prio-unblock.tst.sh` (B15c) |
| C421 | 4 | the link follows (SPL-7216) | a topic set to 1, then an issue at 5 linked to it: the issue and its lane read 1 at once, an issue linked to an unset topic keeps its 4, the next sweep changes nothing | `followIssue` not called from `changeDiscussion`: issue and lane 5, the sweep moves it | `hub/topic_priority_follow_link_test.go` `TestTopicPriorityFollowsOnLaterLink` |
| C413 | 4 | prio 1 preemption victim order, strict priority (SPL-9674) & protections, dry run (v1.9 / v2.0 / v2.1 / v2.10) | on a capacity hold with a launchable prio 1 head, the rule (SPL-9746, replacing msg `98ac9978`) pauses priority 5 first, then 4, then 3, and does not pause 1 or 2; today, until `SPL-9747` lands, `do_spl_lane_preempt` (dry run) still selects prio 5 before 4 before 3 before 2 (SPL-9584, msg `98ac9978`), a worker before a review seat only within one priority (SPL-9674: a prio 5 review seat is picked before a prio 3 coding lane; an idle prio 4–5 author lane waiting on a Q11 = B / Q13 = A-blocked review seat ranks in the idle-pane tier ahead of active peers of the same priority); today with only prio 2 lanes running it still picks the youngest idle one, and a prio 3 lane before a prio 2 one; never picks prio 1, role seat, `.human-hold`, mid-push/gate, or `ACCEPTED` lane; when none is eligible, picks nothing and alerts the dispatch holder once | remove priority filter or protection guard in victim picker, or sort non-review vs review ahead of priority (picking a prio 3 coding lane before a prio 5 review seat) | `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh` |
| C414a | 4 | prio 1 preemption WIP-safe pause & sweep guard (v1.9, Q7 = A) | under `DRY_RUN=0`, preempted lane receives a spool note, WIP is pushed to `refs/heads/wip/<branch>` (secret-scan hit aborts and tries next victim), `paused.json` is written, worktree is kept and protected by `workdir-sweep.sh` (`KEEP paused`), tmux window closes cleanly, holder + issue are notified, `queue.lane_preempted` is logged, and the prio 1 ask launches skipping `SPAWN_PLACE_GAP_MIN` | skip `do_spl_lane_wip_push`, skip `paused.json`, or let `workdir-sweep.sh` delete a paused worktree | `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh`, `csi-spl-orc/src/bash/tests/workdir-sweep.tst.sh` |
| C414b | 4 | prio 1 preemption auto-resume front-of-tier, barrier & restore (v1.9 / v2.0 / v2.1, Q7 = A, Q10 = C / Q12 = C, Q11 = B / Q13 = A) | pause enqueues a resume ask (`Resume-Lane: <id>`) preserving original discussion, class, and priority, and places it at the **front** of its priority tier (`ask_op position` via `hub/fleet_ask_order.go:223-267` citing `9b05df65` when peers at `P` are queued, without demoting when none exist); a prio 4–5 resume ask obeys the Q9 = B / Q10 = C / Q12 = C barrier (blocked behind non-exempt higher-priority asks, eligible once higher tiers drain or cross grace expiry on box cordon, vendor quota, dark box, or stuck `After:`); within an unblocked tier `P`, a launchable prio-`P` logged review seat launches ahead of a non-review `Resume-Lane:` ask (while a prio 5 review seat still waits behind a prio 4 `Resume-Lane:` ask per Q13 = A), which launches ahead of other tier-`P` class-band peers; on restore, placer restores the lane in its worktree via `restore-<vendor>.sh` (or `do_spl_lane_handover` Mode B from `wip_ref` if box unavailable), removes `paused.json`, notifies lane/holder/issue, and logs `queue.lane_resumed` | enqueue the resume ask at the back of its priority tier (omitting front-of-tier placement), demote it by passing a `P+1` ask as `after`, let a prio 4–5 resume ask bypass a non-exempt prio 1–3 ask or fail to unblock after a dark-box / `After:` grace expiry, let a prio 5 review seat jump a prio 4 `Resume-Lane:` ask (Q13 = A), let a resume ask jump a same-tier logged review seat once unblocked, drop `Resume-Lane:` handling in `spawn-window.sh`, or leave `paused.json` stale after restore | `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh` (case 9), `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-window-resume-lane.sh` |
| C415 | 3 | channel default priority store & RLS (v1.8) | unset channel returns `nil` (effective 3); set 1..5 round-trips on Memory and Postgres (including unseeded default channel); 0 and 6 refused; `nil` clears back to unset; tenant B reads none of tenant A's rows | widen `CHECK` or drop tenant scope | `store/channel_default_priority_test.go` (Memory + Postgres) |
| C416 | 3 | channel default priority API & owner-only gate (v1.8) | `PUT /v1/channels/{ch}/default-priority` succeeds for workspace owner (`TenantOwner`); returns 403 `tenant.owner` for admin, member, channel creator (non-owner), and demo visitor; 404 for unknown/archived; `GET /v1/channels/{ch}/members` and `GET /v1/tenant/channels` expose it with constant DB round trips | check `rbac.TenantSettings` instead of `s.workspaceOwner` | `hub/channel_default_priority_test.go`, `hub/n_plus_1_rt_test.go` |
| C417 | 3 | new topic inherits channel default; existing topics untouched (v1.8) | a new topic (browser or box send) in a channel with `default_priority = 2` starts at 2 and propagates to linked issues; a channel set explicitly to `4` (or `3`) writes a `topic_priorities` row that intentionally overrides SPL-4725's `bug`/`refactor` = 2 class default on issues born from it; a trailing `prio:4` token overrides the channel default; changing the channel's default later to 5 leaves previously created topics at 2; an unset channel (`null`) writes no `topic_priorities` row so SPL-4725 class defaults survive; a non-operator workspace owner's channel default never reorders the operator queue | skip the new-topic hook, backfill existing topics on PUT, or copy non-operator owner's default to op | `hub/channel_default_priority_test.go` |
| C418 | 3 | channel default priority WUI (v1.8) | workspace owner sets and resets default priority in Channel Properties -> Settings and Workspace Settings -> Channels; known non-owner admin sees read-only with owner-only hint; when `access.me` is not yet loaded (fail-open), a non-owner's PUT receives 403, rolls back, and shows the owner-only error; failed 500 PUT rolls back and shows error | enable the control for a known non-owner or skip rollback on 403/500 | `csi-spl-wui/tests/e2e/channel-default-priority.test.mjs` |
| C422 | 3 | a new discussion takes its origin's priority (v2.3, SPL-9415) | from a discussion at 1 (browser and box) the new one reads 1; an origin's explicit 3 beats a channel default of 2; an origin with none set leaves the channel default (or unset); from an issue at 1 it reads 1; an `#issues` topic takes its issue's 2 on its first comment (`is_parent` 0, browser and agent) with no claim, and a comment on an old discussion sets nothing; a `prio:4` token beats the origin; a later change of the origin does not move it; another workspace's topic, an unknown id and an unknown key read like no claim; an outsider of a private channel (a member, a guest, an agent), a guest on an issue or a public topic, and a non-owner on a topic of a locked box get nothing, while the channel's member and agent and the lock's owner get 1; a reply and a resend take nothing (Memory + Postgres) | drop the `originPriority` call (7 cases red, commit body), the `originReadable` check (the outsider reads 1), the `#issues` exception to the level gate (both first comments read 3), or the guest check (a guest reads 1); ask `canReadChannel` in place of `canReadTopic` (the locked box's topic counts for a non-owner) | `hub/topic_origin_priority_test.go` |
| C419 | 3 | v1.8 i18n parity, raw text & translation (v1.8) | all 19 locales hold all 8 new keys and updated `topic.priority.hint`; raw-text and untranslated ratchets do not rise; `do_spl_lang_review_gct` passes | drop a key from one locale or put a literal label in a `.vue` template | `csi-spl-wui/tests/unit/i18n-parity.test.mjs`, `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs`, `do_spl_lang_review_gct` |

## 5. Build rows

Parts 1-3 first (API, then WUI), part 4 last. Each row is one small task,
no two rows share a file, and a row lands green (served on dev and prd)
before a row that depends on it starts.

| row | part | task | files (only these) | depends on |
|---|---|---|---|---|
| B1 (Implemented, a63179997) | 3 | `topic_priorities` table with RLS and the change_stamp trigger, the store; C301-C304 | `rdb/0214_topic_priorities.sql`, `store/topic_priority.go`, `store/topic_priority_postgres.go`, `store/topic_priority_memory.go`, `store/topic_priority_test.go`, `store/change_stamp_test.go` | - |
| B2 (Implemented, 3267decb0) | 3 | the delta change kind; C308 | `store/view_changes.go`, `store/view_changes_postgres.go`, `hub/view_delta_test.go` | B1 |
| B3 (Implemented, e0ca5a3c4) | 3 | `PUT /v1/topics/{task_id}/priority` (door, policy), `priority` on the view rows, the `topic_priority` frame, openapi; C305-C307 | `hub/topic_priority.go`, `hub/topic_priority_test.go`, `hub/view.go` (the row field only), `hub/openapi.json`; widened by the dispatch holder (c-002 msg `b29b98fe`) so the priority rides the reads it is on with no round trip of its own (`TestRoundTripsPerRequest` budgets unchanged): `store/view.go` (`TopicRow.Priority`, the memory twin), `store/view_postgres.go` (`summary()`), `store/channel_humans.go` (`TopicAccess.Priority`), `store/channels_postgres.go` (the topic door read) | B1 |
| B4 (Implemented, SPL-4203) | 2-3 | the i18n keys of 3.5 in all 19 locales, one commit | `csi-spl-wui/i18n/locales/*.json` | Q2 answered |
| B5 (Implemented, d7e5d1ae8) | 2 | the `topicListView` pure function; C201-C206, C208, C210 | `wui/utils/topic-list-order.mjs`, `wui/types/mjs-shims.d.ts` (its declaration), `csi-spl-wui/tests/unit/topic-list-order.test.mjs` | Q2 answered |
| B6 (Implemented, 14fbb2b7b) | 1-2 | `TopicListControl` in FeedHeader, the MessageFeed wiring, the per-browser choice; C101-C104, C207, C209 | `wui/components/TopicListControl.vue`, `wui/components/FeedHeader.vue`, `wui/components/MessageFeed.vue`, `wui/composables/useTopicListChoice.ts`, `csi-spl-wui/tests/e2e/topic-list-control.test.mjs`; widened by the dispatch holder (c-002, msgs 6888e9b6, 11df38b3) so the hub's priority reaches the sort: `wui/utils/channel-feed-core.mjs` (`mergeTopicTotals` keeps it, `e6dbae4f9`, its case in `tests/unit/reply-counts.test.mjs`), `wui/stores/channel.ts` (`priorityFor`, `7b76e5aca`) | B4, B5 |
| B7 (Implemented, 1cb90a7bf) | 3 | `TopicPriorityChooser` in both topic panes, the client call and the mock; C309-C311 | `wui/components/TopicPriorityChooser.vue`, `wui/components/TopicPane.vue`, `wui/components/LiveTopicPane.vue`, `wui/utils/spool-client.mjs`, `wui/utils/spool-client-mock.mjs`, `csi-spl-wui/tests/e2e/topic-priority.test.mjs`; at build also `wui/utils/live-ws.mjs` (the `topic_priority` frame reached no listener, 4be2503fd), `wui/types/mjs-shims.d.ts` (the client's declarations) and `csi-spl-wui/tests/unit/spool-client.test.mjs`. The client keeps one priority per topic from every source (`topicPriorityOf`); `listMessages` `totals[id].priority` carries the hub's value for B6 (holder c-002 msg `b51d924f`) | B3, B4 |
| B8 (Implemented, e0f2a6ff5) | 3 | the card badge; C312 | `wui/components/MessageCard.vue`, `csi-spl-wui/tests/e2e/topic-priority-badge.test.mjs`. The card reads `topicPriorityOf` (B7), else `channel.priorityFor` (B6), and re-reads on `onTopicPriority` | B3, B4 |
| B8a (SPL-9665) | 1-2 | the list's sort picks the label or the time (3.3) | `wui/components/MessageCard.vue`, `wui/components/LiveFeed.vue`, `wui/components/MessageFeed.vue`, `csi-spl-wui/tests/e2e/topic-list-time-or-prio.test.mjs` | B6, B8 |
| B8b (SPL-9686) | 1-2 | the label stands where the checkbox appears, always (3.3); C315 | `wui/components/MessageCard.vue`, `csi-spl-wui/tests/e2e/topic-priority-badge.test.mjs`, `card-edge-inset.test.mjs` | B8a |
| B9 (Implemented, 2ab66feb2) | 4 | `fleet_asks.discussion`, the hub resolve, priority in `askPositions`; C401-C404 | `rdb/0241_fleet_ask_discussion.sql` (planned as 0215), `store/fleet_ask.go` (it also holds the memory store), `store/fleet_ask_postgres.go`, `store/fleet_ask_queue_test.go`, `hub/box_ask.go`, `hub/box_ask_test.go` | B1, Q5 answered |
| B10 (Implemented, 758cd4114, without the `ASK_DISCUSSION` pass-through: B10b) | 4 | the `PRIO` column, the rules-index row; C405 | `orc/spl-spawn-queue.func.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh`, `csi-spl-doc/doc/md/fleet-rules-index.md` | B9 |
| B10b | 4 | `ASK_DISCUSSION` from `do_spl_ask_put` and `do_spl_spawn_enqueue` through the journal and its sync to `spool ask put --discussion` | `api/cmd/spool/ask.go`, `api/internal/action/ask.go`, `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-asks.inc.sh`, `orc/spl-asks-open.func.sh`, `orc/spl-ask-put.func.sh`, `orc/spl-spawn-enqueue.func.sh`, and their tests; widened by the dispatch holder (c-002 msg `e9ef352f`) so enqueue reaches an ask already on the hub: `store/fleet_ask.go`, `store/fleet_ask_postgres.go`, `store/fleet_ask_queue_test.go`. A put on an existing row fills `discussion` only while it is NULL, never overwrites, `created` stays false. Widened by SPL-8975 (c-001 decision 3c40ab10, msg 86e24d62, item 2): the brief's `Priority:` ranks the row, see "B10b, the brief's priority" below | B10 |
| B11 | 2-3 | agy's language review of the 19 locales, the last step before the text ships | `csi-spl-wui/i18n/locales/*.json` (after B4, B6, B7 and B8 have landed) | B6, B7, B8 |
| B12 (Implemented, store half, bfc006e10) | 4 | unanswered posts by priority; C406 | `store/fallback_postgres.go`, `store/fallback_memory.go`, `store/unanswered_test.go`, `csi-spl-orc/src/bash/tests/unanswered-sweep-pg.tst.sh` | B1 |
| B13 (v1.2, SPL-4813) | 4 | issues and lanes follow the discussion's priority: at the PUT and by the 5-min `prio-sync` sweep; C407, C408 | `hub/topic_priority_follow.go`, `hub/topic_priority.go`, `hub/issues_agent.go`, `api/cmd/spool/issue.go`, `api/internal/action/issue.go`, `orc/spl-topic-prio-sync.func.sh`, `csi-spl-orc/src/bash/scripts/topic-prio-sync-cron.sh`, `csi-spl-orc/cnf/box-crons/box-crons.manifest`, and their tests | B1, B9 |
| B14 (v1.8) | 4 | retire the "prio" word rule: relocate `operatorOwner` / `priorityOperatorTenant` to `topic_priority.go`, move `TestTopicPriorityOperatorQueue` (`owner_prio_word_test.go:234`) into `topic_priority_test.go`, relocate `prioOwnText` to `topic_create_prio.go`, delete `owner_prio_word.go` / `owner_prio_word_test.go` / `SPOOL_HUB_OWNER_PRIO_WORDS`, update `spl-spawn-place-owner-prio.tst.sh` header, update spec 157 §4.1, `fleet-rules-index.md:56`, `rounds-rulebook.md:320` (via Qto doc `e621cc32` + `do_spl_doctree_export_md`), `spec 153:2603`, and `spec 177 checklist.md:151`; C410 | `hub/owner_prio_word.go` (delete), `hub/owner_prio_word_test.go` (delete), `hub/topic_priority.go`, `hub/topic_priority_test.go`, `hub/topic_create_prio.go`, `hub/topic_create_prio_test.go`, `hub/topic_priority_follow.go`, `hub/wui.go`, `hub/server.go`, `api/cmd/spool/hub.go`, `api/internal/config/config.go`, `api/internal/config/owner_prio_words_test.go` (delete), `example.env.yaml`, `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh` (header only), `csi-spl-doc/specs/157-dispatch-automation/spec.md`, `csi-spl-doc/doc/md/fleet-rules-index.md`, `csi-spl-doc/doc/md/rounds-rulebook.md`, `csi-spl-doc/specs/153-monitoring-lanes-tab/spec.md`, `csi-spl-doc/specs/177-reporter-role/checklist.md` | - |
| B15a (v1.9) | 4 | hub queue **Q6 = A** strict FIFO inside priority 3: skip `askQueueRank` (`store/fleet_ask.go:360-362`) when both asks have effective priority 3 so tier 3 orders strictly by `QueueRank`, `EnqueuedAt`, `AskID` (`PRE_PUSH_TIER=full`); done test & red control: C412 (store half: `TestFleetAskQueuePrio3NoClassJump`) | `store/fleet_ask.go`, `store/fleet_ask_queue_test.go` | - |
| B15b (v2.1) | 4 | placer 1..5 priority barrier, tier rules & **Q11 = B / Q13 = A** review-seat barrier + docs: prio 2 jumps bands/3..5 while preserving **prio 1–3** logged review-seat GO order; flip `spl-spawn-place-owner-prio.tst.sh` case 2b (`:66-70`, prio 3 FIFO) and case 3 (`:72-76`, prio 2 ahead of bands; case 2 `:60-65` prio-3 seat stays green); **Q6 = A** bypass `spl_spawn_place_band:472-482` for prio 3 (keep bands in supply blockers, idle filler, and within tiers 4–5); **Q9 = B** unfiltered barrier before `:284-289` hold filters and in `spl_spawn_place_take_next` (`:307-320`) so any queued prio 1..3 ask (held or launchable) blocks 4..5 and any queued prio 1..4 ask blocks 5, logging the blocking held ask; **Q11 = B / Q13 = A** block prio 4–5 logged review seats behind queued 1..3 asks and block prio 5 logged review seats behind queued 4 asks (even with zero prio 1..3 asks queued) in both `spl_spawn_place_band:465-469` and `spl_spawn_place_seat_take:295,552-560`, suppress `spl_spawn_place_seat_alarm:624-667` on intentional barrier waits, and pick a tier's review seat first once its tier unblocks; update `fleet-rules-index.md:57` (via Qto doc `9d7d5428` + `do_spl_doctree_export_md`); done tests & red controls: C411, C412 (placer half, including prio-5 review seat waiting behind prio-4 ask red control) | `orc/spl-spawn-place.func.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-owner-prio.tst.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-prio-tiers.tst.sh`, `csi-spl-doc/doc/md/fleet-rules-index.md` | B14, B15a |
| B15c (v2.1) | 4 | **Q10 = C / Q12 = C** auto-unblock grace timeout + docs: add cnf `env.box.spawn_priority.unblock_grace_min: 120` in `csi-spl-cnf/csi-spl/all.env.yaml` (check `ENV=<env> ./run -a do_tpl_gen` + `git diff --exit-code`), read with `SPAWN_PRIO_UNBLOCK_GRACE_MIN` override (`0` = off); classify the four qualifying holds directly from the `.place.wait` reason string (and add the `"held: waiting on "*` -> `"After: prerequisite"` arm to `spl_spawn_place_hold_class:564-579` so `After:` never falls into `"other"`): box cordon (`*CORDONED*`), vendor quota outage (`*"agy "*quota*` / `*weekly*`), silent/dark box (`*"no reply from"*` from `spl_spawn_place_dark_hold` and runtime `rc == 8 -> 10`, or an active `.place.dark` row), and stuck `After:` prerequisite (`"held: waiting on "*` from `spl_spawn_place_after_hold`, excluding post-land delay `*"placed after its"*` from `spl_spawn_after_delay_state:230`), excluding missing agy CLI/login, missing vendor CLI, away-box, `DEGRADED`/`RECOVERING`, `DISK`, and capacity holds; track them in `<asks dir>/.place.prio-hold`, taking `"silent box"` `first_epoch` from `.place.dark` field 3 and retaining the row while `.place.dark` lists the ask so the 30-min `SPAWN_PLACE_DARK_RETRY_MIN` retry window never resets hold age; compute `effective_barrier_prio` ignoring only grace-exempt asks across pre-line holds and runtime `rc == 10` holds in `spl_spawn_place_take_next` while held asks keep their queue place and existing `spl_spawn_place_dark_alarm` / `spl_spawn_after_alarm` blockers still fire; emit placer `INFO` log per unblocked tick and ONE dispatch holder `note` per continuous hold episode (never `#alerts`); update `fleet-rules-index.md:57` (via Qto doc `9d7d5428` + `do_spl_doctree_export_md`); done test & red control: C420 (including dark-box 130-min retry-release, stuck `After:` unblock, post-land delay excluded, and alarm-preserved tests and red controls) | `csi-spl-cnf/csi-spl/all.env.yaml`, `orc/spl-spawn-place.func.sh`, `csi-spl-orc/src/bash/tests/spl-spawn-place-prio-unblock.tst.sh`, `csi-spl-doc/doc/md/fleet-rules-index.md` | B15b |
| B16a (v2.1 / v2.10) | 4 | priority-1 preemption victim picker & protections (`do_spl_lane_preempt` dry-run log only: reads `GET /v1/operator/fleet-lanes`, protects prio 1, role seats, `.human-hold`, mid-gate, and `ACCEPTED`; `5 -> 4 -> 3 -> 2`, priority 2 last and 1 never (SPL-9747, msg `f60f6faa`), only while no box that may take the job has room (case 13), a worker before a review seat only within one priority (SPL-9674; Q8 = A before) — including idle prio 4–5 author lanes waiting on Q11 = B / Q13 = A-blocked review seats in the idle-pane tie-break, alerts holder once when no victim exists); done test & red control: C413 | `orc/spl-lane-preempt.func.sh`, `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh` | B15c |
| B16b (v1.9) | 4 | priority-1 live pause protocol (`DRY_RUN=0`, **Q7 = A**): spool notice, event-driven grace poll, WIP push (calling `orc/spl-lane-wip-push.func.sh`), `paused.json`, clean window close (calling `tmux-close-window.sh`), disk-sweep `KEEP paused` rule, placer capacity-hold trigger skipping `SPAWN_PLACE_GAP_MIN`, holder/issue notifications & `queue.lane_preempted` event; done test & red control: C414a | `orc/spl-lane-preempt.func.sh`, `orc/spl-spawn-place.func.sh`, `csi-spl-utl/src/bash/scripts/workdir-sweep.sh`, `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh`, `csi-spl-orc/src/bash/tests/workdir-sweep.tst.sh` (calls existing `orc/spl-lane-wip-push.func.sh` and `spawn-agents/scripts/tmux-close-window.sh`, unmodified) | B16a |
| B16c (v2.1, Implemented, SPL-8445) | 4 | priority-1 auto-resume ask & lane restore (**Q7 = A**, mandatory; **Q10 = C / Q12 = C** & **Q11 = B / Q13 = A** barrier-aware): enqueue resume ask (`Resume-Lane: <id>`) and place at the front of its priority tier (`ask_op position` via `hub/fleet_ask_order.go:223-267` using `9b05df65` as standing `owner_msg` authorisation when peers at `P` exist), keep prio 4–5 resume asks subject to the Q9 = B / Q10 = C / Q12 = C barrier (including dark-box and stuck `After:` grace expiry) and order unblocked tier `P` as `logged review seat -> Resume-Lane: -> class-band peers` in `spl_spawn_place_band` (while prio 5 review seats still wait behind a queued prio 4 `Resume-Lane:` ask per Q13 = A), restore in preserved worktree via `restore-<vendor>.sh` or handover Mode B fallback from `wip_ref`, clear `paused.json`, resume notifications & `queue.lane_resumed` event; done test & red control: C414b | `orc/spl-lane-preempt.func.sh`, `orc/spl-spawn-place.func.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh`, `csi-spl-orc/src/bash/tests/spl-lane-preempt.tst.sh` (calls existing `spawn-agents/scripts/restore-{agy,claude,codex,grok,mistral,qwen}.sh`, `restore-core.inc.sh`, and `orc/spl-lane-handover{,-agy,-mistral,-wip}.func.sh`). As built (SPL-8445): the box `spool ask` CLI has no `position` op, so the move is the operator door `PUT /v1/operator/fleet-asks/{ask_id}/position` (preceded by `.../priority` when the hub queued it at another priority), the identity that reads `fleet-lanes`; `9b05df65` is cited in the placer log, not in `rank_by`. The restore is `orc/spl-lane-resume.func.sh` (`do_spl_lane_resume`, new), which `spawn-window.sh` calls for a `Resume-Lane:` brief; handover Mode B is a fresh lane on the resume brief from `wip_ref`, not `do_spl_lane_handover` (claude only, over ssh to another box). Test also `spawn-agents/tests/test-spawn-window-resume-lane.sh` | B16b |
| B17 (v1.8) | 3 | channel `default_priority` migration (`rdb/<NNNN>_channel_default_priority.sql`) and store (`ChannelDefaultPriority`, batch read in `SetReads`); C415 (`PRE_PUSH_TIER=full`) | `rdb/<NNNN>_channel_default_priority.sql`, `store/channel_default_priority.go`, `store/channel_default_priority_test.go`, `store/channels.go`, `store/channels_memory.go`, `store/channels_postgres.go` | - |
| B18 (v1.8) | 3 | `PUT /v1/channels/{channel}/default-priority` (workspace owner only), read fields on channel members & tenant channels, new-topic inherit hook (browser & box), OpenAPI; C416, C417. The new-topic read rides the 5 s hot cache (`store/hotcache.go`, SPL-7008), so a default changed less than 5 s ago may miss a new topic opened on another hub instance (accepted, c-001 ruling `f23e348d`). | `hub/channel_default_priority.go`, `hub/channel_default_priority_test.go`, `hub/channel_members.go`, `hub/tenant_settings.go`, `hub/wui.go`, `hub/ws.go`, `hub/server.go`, `hub/openapi.json` | B14, B17 |
| B19 (v1.8) | 3 | v1.8 i18n keys (8 channel-default keys + updated `topic.priority.hint`) in all 19 locales; C419 | `csi-spl-wui/i18n/locales/*.json` | - |
| B20 (v1.8) | 3 | WUI channel default priority control in Channel Properties -> Settings and Workspace Settings -> Channels, client & mock helpers; C418 | `wui/components/ChannelPropertiesDialog.vue`, `wui/pages/tenant-settings/channels.vue`, `wui/utils/spool-client-lazy.mjs`, `wui/utils/spool-client.mjs`, `wui/utils/spool-client-mock.mjs`, `wui/utils/tenant-settings.mjs`, `wui/utils/tenant-settings-mock.mjs`, `wui/types/mjs-shims.d.ts`, `csi-spl-wui/tests/e2e/channel-default-priority.test.mjs` | B18 (live on dev & prd), B19 |
| B22 (v2.3, SPL-9415) | 3 | the new-topic origin priority (3.3.3): hub rule, the `origin` frame field (browser, box), `spool send --origin`; C422 | `hub/topic_origin_priority.go`, `hub/topic_origin_priority_test.go`, `hub/channel_default_priority.go`, `hub/wui.go`, `hub/ws.go`, `wire/wire.go`, `hubclient/{hubclient,submit,flush}.go`, `action/action.go`, `cmd/spool/main.go` | B18 |
| B21 (v1.8) | 3 | language review of the v1.8 keys across all 19 locales (`do_spl_lang_review_gct` / agy); C419 | `csi-spl-wui/i18n/locales/*.json` | B20 |

**v1.8 / v1.9 / v2.0 / v2.1 build order and gates.**

- Four independent starters can run immediately in parallel: **B14** (drop prio word), **B15a** (store Q6 strict FIFO inside prio 3, `PRE_PUSH_TIER=full`), **B17** (channel default rdb + store), and **B19** (i18n keys).
- Track A (priority semantics, Q6–Q13 all decided in msgs `9b05df65`, `fd876ec6`, and `877622f3`): `(B14 + B15a) -> B15b -> B15c -> B16a -> B16b -> B16c` (B16c is mandatory under Q7 = A). B15a touches `store/fleet_ask.go`, so run `PRE_PUSH_TIER=full` on B15a; B15b is placer + docs only; B15c touches `csi-spl-cnf/csi-spl/all.env.yaml`, so run `ENV=<env> ./run -a do_tpl_gen` then `git diff --exit-code` alongside orc tests. B14 and B18 both touch `hub/wui.go` and `hub/server.go`, so B18 runs after B14 lands.
- Track B (channel default priority): `B17 (+ B14) -> B18 -> (wait for dev & prd deploy) -> B20 (+ B19) -> B21`. B17 touches a migration and store (`PRE_PUSH_TIER=full`, claim migration number via `do_rdb_migration_next`); B20 runs WUI e2e on the generated bundle (`pnpm run test:e2e`); B21 runs `do_spl_lang_review_gct` last.

- Every row runs the module gate of the repo CLAUDE.md before its push.
- The default 3 (v1.1, SPL-4367) is one constant per side:
  `store.TopicPriorityDefault` (B1; B3, B9 and B12 read it) and
  `TOPIC_PRIORITY_DEFAULT` in `wui/utils/topic-list-order.mjs` (B5).
- B1, B2, B9 and B12 touch the store or a migration: `PRE_PUSH_TIER=full`.
- B12 landed the store half: `UnansweredPosts` (Postgres and memory) orders
  by the topic's priority, then `received_at`, so the hub's escalation
  (`hub/relay.go` `escalateUnanswered`) takes a priority 1 post first; C406 is
  `TestUnansweredPostsByTopicPriority` in `store/unanswered_test.go`. The
  sweep half is not built: `do_spl_unanswered_sweep` reads its own SQL
  (`orc/spl-unanswered-sweep.func.sh`) and sorts in
  `csi-spl-orc/src/bash/scripts/unanswered-sweep-classify.py`, neither in
  B12's file list, and its row format is read by 7 orc tests and the delta
  and measure actions. It needs its own row (the `PRIO` column, the delta on
  `topic_priorities.set_at`, the classifier sort, C406 in
  `unanswered-sweep-pg.tst.sh`).
- B10 as built (dispatch holder c-002 msg `38d0b1fc`): `do_spl_spawn_queue`
  prints `PRIO`, the hub's priority of each ask (`-` from a hub that sends
  none), and C405 is section 20 of `spl-spawn-queue.tst.sh`. The
  `ASK_DISCUSSION` pass-through could not be built in B10's files: the
  `spool ask` CLI has no `--discussion` flag (`grep -c discussion` on
  `cmd/spool/ask.go` and `internal/action/ask.go` -> 0 and 0), and the ask
  reaches the hub through the journal (`spool-asks.inc.sh`) and its sync
  (`spl-asks-open.func.sh`); it is row B10b. Until then an ask whose topic is
  `dispatch-<topic8>` already gets its discussion, and so its priority, from
  the hub's resolve (B9, C404); an ask with any other topic ranks at 3.
- B10b, the brief's priority (SPL-8975, rdb 0413): a row whose brief said
  `Priority: 2` and that had no discussion ranked at 3 (n=3: ask b9cb70e6,
  SPL-8962 row 69370571, SPL-8972 row 8ec6b88c), and a `Priority: 2` brief in
  a priority 1 discussion ranked at 1 and held every row (ask 94e5da68). Now
  `spool ask queue --brief <file>` (the enqueue's queue op) reads the brief's
  first `Priority: N` line (N 1..5, no digit after it, the form
  `spl_lane_issue_enqueue` reads) and sends it as `brief_priority`; the hub
  keeps it in `fleet_asks.brief_priority` (0 = none; a queue op without it
  keeps the stored one; outside 1..5 or off a queue op is `bad_frame`).
  `askFillPriorities` (`store/fleet_ask.go`): the operator's own priority
  still wins when it is newer than the discussion's; otherwise the brief's
  wins, `priority_source` `brief`, when the discussion has no priority or the
  brief is less urgent than it; else the discussion's, else 3. So a brief is
  never more urgent than its discussion, and never held at the discussion's
  priority 1 when it says 2. No row already queued is re-ranked (the column's
  default is 0). The hub side changed, the enqueue script only in its
  `@description`. Tests: `TestFleetAskBriefPriority` (Memory and Postgres),
  `TestCheckAskBriefPriority`, `TestBriefPriority`,
  `TestAskBriefUploadPriority`, `TestBoxFleetAskQueueBriefPriority`. The WUI
  (SPL-9072): `QUEUE_PRIO_SOURCES` in
  `csi-spl-wui/src/utils/monitoring-lanes.mjs` lists `brief`, so the Lanes
  view's prio tooltip on such a row reads `monitoring.lanes.prio_source_brief`
  ("The priority of its brief, never above its discussion's", every locale);
  case C161b in `csi-spl-wui/tests/unit/monitoring-lanes-queue.test.mjs`.
- B10b as built (SPL-4654): `ASK_DISCUSSION` on `do_spl_ask_put` goes into the
  journal record and, through the sync, to `spool ask put --discussion`; no
  discussion sends no flag, so a box with an older spool binary keeps syncing.
  `do_spl_spawn_enqueue` runs a direct put of the journal record, not the
  sync's replay, because a queued ask has no op to replay; a failed put or a
  discussion already set is one WARN and the ask still queues. The journal
  mirror carries `discussion`. The group path (`spl-spawn-group-put.func.sh`)
  is not in the row and takes no `ASK_DISCUSSION`. Tests:
  `TestFleetAskPutFillsDiscussion` (Memory and Postgres), `TestAsk`,
  `TestAskVerbDiscussion`, section 17 of `asks.tst.sh`, section 21 of
  `spl-spawn-queue.tst.sh`.
  Since the fill does not move `updated_at`, a discussion filled after
  another machine mirrored the ask reaches it only through the mirror's change
  key, which carries `discussion` (section 17 of `asks.tst.sh` fills one after
  the mirror). The hub's `dispatch-<topic8>` resolve runs on every put, so a
  re-put of a row whose discussion is still NULL (the sync puts each ask
  before it replays its ops) now stores the resolve too: an ask whose topic
  becomes resolvable after its first put gets its discussion, and its
  priority, then. The header of rdb `0241_fleet_ask_discussion.sql` ("the hub
  sets it once, when it writes the ask") predates this; the migration is
  forward-only, so this note is the record. Deploy order: the hub and the box
  spool binary ship before an orc that passes `ASK_DISCUSSION`. A spool binary
  without `--discussion` refuses the flag on every tick, so that ask stays
  `synced:false` and its later ops do not replay. An enqueue whose hub answer
  has no discussion logs "the hub did not store the discussion".
- B3 and B9 ship the hub (run 20); B6, B7, B8 and B11 ship the WUI (run
  30). A row is done when it is served on dev and prd.
- B4 and B11 both edit the locale files, never at the same time: B11 starts
  only after B4, B6, B7 and B8 have landed.
- B6, B7 and B8 run the WUI e2e on the generated bundle (repo CLAUDE.md),
  not only `pnpm run typecheck`.
- B6 as built: the priority sort reads `channel.priorityFor`, the hub's
  value on the topic totals, which B7's `listMessages` copies onto
  `totals[id].priority` (`spool-client.mjs`); a topic with none reads 3. (Until v2.5 LiveFeed then ordered the unread
  group by its unread count, `useUnreadOrder`, SPL-2506; since SPL-9666 a
  channel's list is drawn in the chosen sort alone.) C104's
  planted control (a static import in FeedHeader) did not move
  `ci_initial_gzip_kb` (153.8 KB both, n=1): FeedHeader is in the channel
  route's chunk, so that budget cannot see this defect.

## 6. Panel decisions

The questions of v0.1 section 6 (P1-P4) and the section 7 polls the panel
could settle on evidence. Each seat's vote and any dissent, with its msg id,
is in panel.md section 3.

| id | question | decision | reason (evidence on `25e1686d6`) |
|---|---|---|---|
| D1 (P1) | server sort or client sort | client sort and filter over the loaded pages for v1, with the "N topics loaded" line; no `sort=` on the API now. v2.7 (SPL-9668, owner msg `5efe624f`): Priority is a server sort, `sort=priority`, read band by band (section 3.2); Messages and Created stay client sorts | `topic_heads` has one index, `(tenant_id, last_at DESC, task_id DESC)` (`rdb/0144:78`); a sort by count or priority would read every topic of the channel, the walk spec 099 removed. A server sort is a later spec that starts with a measurement |
| D2 (P2) | where priority is stored | own table `topic_priorities` (0214), read for the page's task ids only | only the head trigger writes `topic_heads` (spec 099 4.1); a page read on the primary key costs one index probe per page |
| D3 (P3) | how an ask links its discussion | explicit `fleet_asks.discussion` (rdb 0241, planned as 0215), set by the hub at write | a read-time prefix lookup would run per queued row on every queue read; `TopicsByPrefix` (`store/issue_discussions.go:102-104`) already does the one lookup at write |
| D4 (P4) | issue priority vs discussion priority | separate; nothing copies (replaced in v1.2 by the owner, msgs `ee3d6efc`, `f061e485`: the issue follows its discussion, section 3.4 item 4) | two copies of one value drift; the queue reads the discussion's through D3 |
| D5 (Q1) | what "new" means in the filter | a topic with unread messages | the WUI's existing "new" is unread: `cardNew.unseen` / `openerNew` (`LiveFeed.vue:91-92, 295`) |
| D6 (Q6) | where the filter / sort choice is kept | per browser | the card-clip control beside it is kept per browser (`CardClipControl.vue:5`); no API, no migration |
| D7 (Q3) | a discussion nobody set | priority 3; no "None", no clear (v1.1; v1.0 had 5, as an issue) | the owner, msg `f5ed1396` (2026-10-29): "radio buttons whith default 3" (section 1). Issues keep 5 (`store/issues.go:63-65`, owner 2026-09-26) |
| D8 (Q4) | who may set it | the read door, then the workspace's "Who can archive topics" policy | one existing policy for topic changes (`hub/topic_archive.go:147-152`, CLE-77819); no new setting |
| D9 (Q7) | unread at the edge after a sort | yes; **ended for a channel's discussion list by v2.5** (SPL-9666, owner t1 `8359ccff`, msg `7040e142`: "this logic should disappear because now we have the setting for the sorting order"): there the chosen sort alone decides | owner rule SPL-2506: "every listing puts the items with unread at the edge" (`useUnreadOrder.ts:2-5`); still holds in the sidebar, a discussion's replies, DMs, `/tag/` and search |
| D10 (F5) | where the write route lives | `PUT /v1/topics/{task_id}/priority` | every `/v1/view/` route reads (`hub/view.go:48-62`) |
| D11 (Q8) | does the card show the priority | a small badge when not 3; since SPL-9686 always (B8b) | a list sorted by priority with no visible value cannot be read |
| D12 (Q2) | the third sort | none: three sorts (last update, messages, priority) | the owner, poll `b4e82851` msg `f6350266`: "Answer: A — There is no third sort: three sorts are enough"; then msg `603d2f64`: "can you proceed now" |

## 7. Questions for the owner

Only what the code cannot answer. Each poll holds one question; the dispatch
holder puts them to the owner, one form per post
(`csi-spl-doc/doc/help/how-to-post.md` section 7). Section 5 shows which
rows wait on each: Q2 holds B4 and B5 (and so B6, B7, B8); Q5 holds B9.

```poll
Q2. Your sort list reads "sort by time of last update, sort by amount of msgs, sort by ___, sort by prio". What is the third sort?
(A) There is no third sort: three sorts are enough
(B) Importance: topics that mention me or that I take part in first
(C) Kind: blockers and escalations first
```

Q2 answered **A** (msg `f6350266`): decision D12.

```poll
Q5. In the orchestrator's queue, how does a discussion's priority combine with the work class (CI, refactor, bug, feature)?
(A) Priority first: a priority 1 feature goes before a priority 3 bug
(B) Class first: priority orders the rows inside each class
(C) CI-red first, then priority, then class
```

Q5 answered **A** (poll `0709b075`).

### v1.8 questions (all answered in poll `42eb27c6`, msg `9b05df65`, 2026-11-25T21:19Z; folded into v1.9)

```poll
Q6. Inside priority 3 ("in queue order, no jumping"), how should the 20–30% refactor/bug class bands behave?
(A) Strict FIFO inside priority 3 (no class-band jumping; bands remain in supply blockers and idle filler only)
(B) Class bands still reorder within priority 3 (never across priorities 1, 2, 4 or 5)
```

Q6 answered **A** (msg `9b05df65`).

```poll
Q7. When a priority 1 ask needs a slot and pauses/stops a running priority 3–5 lane, how should it resume?
(A) Pause and auto-resume: push WIP to a wip/ ref, close the window, keep the worktree, and re-queue at the front of its priority
(B) Stop only: push WIP to a wip/ ref, close the window, and let the orchestrator decide later whether to restart
```

Q7 answered **A** (msg `9b05df65`).

```poll
Q8. May priority-1 preemption pause a running priority 3–5 review seat (-reviewer)?
(A) Only as a last resort, after all non-review priority 5, 4 and 3 lanes
(B) Never preempt review seats (they finish already-written work)
(C) Treat review seats the same as any other priority 3–5 lane
```

Q8 answered **A** (msg `9b05df65`); replaced 2026-12-26 by strict priority (SPL-9674, msgs `0fdfadef`, `a7adc444`).

```poll
Q9. When a queued priority 1–3 ask cannot start right now (waits on After:, pinned to a full or cordoned box, or vendor out of quota), should launchable priority 4 and 5 asks still wait?
(A) No: only launchable priority 1–3 asks block 4 and 5
(B) Yes: any queued priority 1–3 ask blocks 4 and 5, even when held
```

Q9 answered **B** (msg `9b05df65`; reverses v1.8's default reading A).

### v1.9 questions (all answered in poll `2846b563`, msg `fd876ec6`, 2026-11-26T05:1xZ; folded into v2.0)

```poll
Q10. Under Q9 = B (and the derived row-5 reading for held priority 4 asks), a held priority 1–4 ask (cordoned box, vendor out of quota, dark box, or stuck After:) can starve queued lower-priority (4–5) asks indefinitely. How should prolonged starvation be handled?
(A) Alert the dispatch holder and #alerts after 60 min of starvation while keeping lower-priority asks strictly blocked until the holder acts
(B) Keep lower-priority asks strictly blocked with placer log lines only (no new alert; rely on existing After:/dark-box/review-seat alarms)
(C) Auto-unblock launchable lower-priority asks after a grace timeout (e.g. 2 h) when the blocking 1–4 ask is held on a box cordon or vendor quota outage
```

Q10 answered **C** (msg `fd876ec6`).

```poll
Q11. Under Q9 = B, if a priority 1–3 ask is queued (and held) while a priority 4–5 logged review seat (-reviewer on the standing review-seat GO) is launchable, should that review seat still launch?
(A) Yes: review seats keep the standing review-seat GO so already-written work finishes and frees author lanes
(B) No: priority 4–5 review seats also wait behind any queued 1–3 ask
```

Q11 answered **B** (msg `fd876ec6`).

### v2.0 questions (all answered in poll `9813894b`, msg `877622f3`, 2026-11-26T10:40Z; folded into v2.1)

```poll
Q12. Q10 C auto-unblocks launchable lower-priority asks after the grace time (default 2 h) when a blocking priority 1–4 ask is held on a box cordon or a vendor quota outage. Should a dark (silent) box hold or a stuck After: prerequisite hold also auto-unblock after the same grace time?
(A) Keep Q10 C strictly to box cordon and vendor quota outage (dark box and After: keep blocking and rely on their existing alarms)
(B) Also auto-unblock on a dark (silent) box hold after the grace time (keep After: strictly blocking)
(C) Auto-unblock on both dark (silent) box and stuck After: holds after the grace time
```

Q12 answered **C** (msg `877622f3`).

```poll
Q13. Q11 B holds priority 4–5 review seats behind any queued priority 1–3 ask. When no priority 1–3 ask is queued, should a priority 5 review seat also wait behind a queued priority 4 ask (matching table row 5), or launch ahead of priority 4 non-review asks?
(A) Wait behind any queued priority 4 ask too (consistent with table row 5; subject to Q10 C grace time if all priority 4 asks are held on cordon/quota)
(B) Launch ahead of priority 4 non-review asks (only priority 1–3 asks block priority 4–5 review seats)
```

Q13 answered **A** (msg `877622f3`).

No open questions remain for v2.1 (Q1–Q13 all answered).

## 8. Signatures

v1.0 is signed when each seat has signed it by its own spool message.
The mistral seat signed this text as the local blob `3c3fab2b` (msg
`00f3e913`), before this section was written; it signs the landed commit
again by its own message, recorded in panel.md section 4.

| seat | vendor | agent | signed (msg id) |
|---|---|---|---|
| editor | claude | c-875 | the v1.0 commit |
| seat | mistral | m-876 | blob `3c3fab2b`: `00f3e913`; the landed sha: panel.md section 4 |
| seat | agy | - | dropped (c-002 msg `35e9ac0b`); agy reviews the UI text at B11 |
