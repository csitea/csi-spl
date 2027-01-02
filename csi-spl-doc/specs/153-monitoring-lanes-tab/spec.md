# 153 Monitoring: the tab row beside the heading, and a live Lanes tab

Addendum (2026-12-23, SPL-9316): section 3.43 "No queue row and no lane
without a live discussion": the enqueue, every spawn path and the restore
refuse, before anything is created, a row or a lane with no live discussion
or no issue; a hand placement carries the request's links into its lane row.
The hub's own refusal, its database constraint and what an archived or moved
discussion does to its queued rows are not built yet. Owner HUM-10, t1
`3830d600`, msg `21135251`. Cases C217-C225.

Addendum (2026-12-22, SPL-9013): section 3.42 "A restored lane writes its
row": `do_spl_agent_identity_restore` refuses a lane with no issue or no
discussion, and puts the hub lane row of each lane it resumes, falling back
to the issue's own discussion when the hub refuses the brief's topic. Owner
HUM-10, t1 `09da753a`, msg `0936b49f`. Cases C215-C216.

Addendum (2026-12-20, SPL-8683): section 3.41 "Live means a tmux window":
on a box whose own tmux report is fresh, the operator view marks a lane Live
only when its agent window exists, shows a live row with no window as
`no_window`, and lists a window with no lane row as its own row. Owner HUM-10,
t1 `f11c6364`, msgs `73d32c18`, `ceea4411`, `1671fb0d`, `264924cf`. Cases
C206-C212.

Addendum (2026-12-27, SPL-9721): section 3.41.4 "An agent with no id is a row
too" and 3.41.5 "The box compares windows, processes and lanes". Owner HUM-10,
t1 `f11c6364`, msgs `18a45213`, `8e3659e2`. Cases C255-C258.

Addendum (2026-12-15, SPL-8085): section 3.34.5 "The chain in the
database": a topic's priority set moves, by a Postgres trigger (rdb 0390),
the issues of its open lanes too, not only the issues that link it, and links
a waiting `dispatch-<topic8>` ask to it. Owner HUM-10, t1 `343d150f`. Cases
C203-C205.

Addendum (2026-12-03, SPL-7210): section 3.39 "A lane's Issues are its
own work" changes 3.3's `issues` and 3.14's prio rule: a row lists the
lane's own issue (a reviewer's row: "review of <the author's key>"), never
every issue its topic links, and its prio is that issue's. Owner HUM-10,
csitea topic `283e1d2c`, 2026-12-03 12:29-12:30Z. Cases C14c-C14f; C14,
C29, C61, C61b, C61c, C61d, C150-F1 and C190 restated.

Addendum (2026-12-03, SPL-7129): section 3.38 "Every role seat has its own
discussion" changes 3.11's design for role seats: a seat `<id>@<box>` now
carries a discussion in the channel `system`, made or found by
`do_spl_role_seat_discussion` whenever the seat is seated, and its Lanes
row links it instead of "unknown". Owner HUM-10, t1 `7eb7ac4f`, msgs
`102460bf` and `d27001a8`. Cases C51b, C51c, C51d.

Addendum (2026-11-30, SPL-6836): section 3.33 re-plans the open rows of
3.22.11 onto the Lanes tab, owner HUM-10, t1 `e3ea5f2a`, msg `3d965dcf`
("stop the Queue tab, Lanes is the only view"). Q4 superseded by Q14
(SPL-6740 `diss`); Q5, Q6, Q7 and Q11 kept with new files on
`pages/monitoring/lanes/index.vue`; Q8b dropped; Q10 unchanged. Cases
C184-C188.

Addendum (2026-11-29, SPL-6817): section 3.31 "Lanes is the one view of
the queue" (each queued request a row with its position `n/total`, the
placer's own numbers; its prio a 1..5 control, through the existing
`PUT /v1/topics/{task_id}/priority`, for whoever may set that discussion's
priority; read only with its reason otherwise), cases C156-C169, row Q14.
Owner HUM-10, t1 topic `e3ea5f2a`, msgs `8d7bc6e7`, `be086799`,
`7f43d055`, `0e6807c8`, `3d965dcf` (no separate Queue tab: it supersedes
3.22.3's tab) and `97314c6b` (one line per row; its done and feature
stages come in a follow-up lane).

Addendum (2026-11-29, SPL-6827): section 3.32 "Done and feature: a lane
that ended stays a row" (a lane that ended within the Ended window, 24 h by
default and kept in the address as `?ended=<hours>`, is a row after the
queue at `feature`, `done` or `ended`; its landed commit and the release
that carries it link their release notes), cases C170-C183, row Q15. Owner
HUM-10, t1 topic `e3ea5f2a`, msg `97314c6b`.

Addendum (2026-11-28, SPL-6750): section 3.14 "Every lane has a prio"
(no row shows a dash any more: a role seat 1, else its live issues, else
3; `priority_source` beside `priority`), cases C61, C61c, C61d, C62, C63,
C155. Owner HUM-10, t1 topic `af921177`, msgs `29c7b493`, `0618e746`,
`62051f1a`, `0b61a92a`, and `767fa777` (one prio per lane for the whole
instance, not per workspace). Placed by the dispatch holder as one lane
brief.

Addendum (2026-11-24, SPL-6383): section 3.30 (bulk Set priority, the
second action of spec 186's select phase: action value `priority`, the
existing `PUT /v1/topics/{task_id}/priority` per topic, its permission
unchanged), cases C146-C154, rows Q13a and Q13b. And the owner's answers to
the build plan's H1-H7 (HUM-10, t1 `906c1b28`, msg `5e11eca7`, form
`ced5bc93`; plan `doc/md/spec-153-build-plan.md` 6.1), all A. Where they
change this spec's text, that text carries a note:

- **H1 A**, keep the copy, drop the cross-workspace read: 3.22.6 "Across
  workspaces" no longer adds a read of other workspaces' topics to
  `askDiscussion` and `askListPriorities`. SPL-5905's copy of the operator
  owner's set into the operator workspace (`priorityToOperator`,
  `hub/topic_priority.go:97`) stands, and C113 tests that copy.
- **H2 A**: section 3.30 first (this addendum), then row Q13.
- **H3 A**: a `ci` row ranks first in the hub's order, as the placer
  already takes it (C121, row Q2).
- **H4 A**: Q8's filler gate passes only an issue whose priority 1 or 2 a
  person set, not one at 1 or 2 by a default (bugs default to 2, SPL-5930).
- **H5 A**: row Q10 writes the rollup with an operator PUT and Q11 reads it
  with a GET, both in `hub/fleet_flow.go`, registered in `hub/server.go`.
- **H6 A**: the WUI text rows (Q4, Q5, Q6, Q7, Q11, Q13b) land on the
  Google Cloud Translation check, `do_spl_lang_review_gct`, on their new
  keys; an agy review is optional and no row waits for one. This replaces
  the "agy language review BEFORE land" line of 3.22.11.
- **H7 A**: one plan, 13 rows in 8 batches (the plan's section 5).

Addendum (2026-11-13, SPL-5467): `SectionClose.vue` is deleted; no section
page has a close X (owner HUM-10 msg d93462e4). Where 3.1, 3.28 and the P/C
rows below cite it or an end close X, they record the header as it was.

Addendum (2026-11-12, SPL-5396): section 3.28 (no close X on the
Monitoring header; each gap around `>>` is as wide as "Monitor" in the
heading's font), cases C140-C142. A bug fix on 3.1 and SPL-4811, placed as
one lane brief, not a panel version.

Addendum (2026-11-12, SPL-5353): section 3.26 (a review-only lane whose put
names its report task's relay hash is refused; the spawn tries the reviewed
lane's discussion once, and a row still not written is one WARN line in
`<id>/lane-unlinked.log`), cases C133-C139. A bug fix on 3.21, placed as one
lane brief, not a panel version.

Addendum (2026-11-10, SPL-5080): section 3.24 (a put that resends the topic
its row already stores keeps it, so a lane whose discussion is a version-5
topic of the operator's own workspace can be closed), cases C129-C132. A bug
fix on 3.21, placed as one lane brief, not a panel version.

Addendum (2026-11-07, SPL-5007): section 3.23 (a launch that crosses boxes
carries the lane row's topic, scope and files; the ok reply reports a refused
row), cases C127-C128. A bug fix on 3.21, placed as one lane brief, not a panel
version.

Addendum (2026-11-07, SPL-4940): section 3.22 (a Queue tab next to Lanes:
requests and plans, a priority on a request, a plan or a lane, a request
dragged to an exact position, what priority does to resources, and a measured
view of why throughput changes), cases C102-C126, rows Q1-Q12. Owner HUM-10,
t1 topics `c1400bbb` and `906c1b28`. Placed by the dispatch holder as one lane
brief, not a panel version. Design only: none of it is built. The owner answered
O2 and O3 (section 7): A and A.

Addendum (2026-11-04, SPL-4798): section 3.19 (a lane row's discussion,
issue and `dispatch-<topic8>` task render as links on their workspace's
host, through the one `type:id` renderer), cases C88-C89. Owner HUM-10, t1
topic `0c2d08a2`, msgs `e7009f10` and `ea369ab0`. Placed by the dispatch
holder as one lane brief, not a panel version.

Addendum (2026-11-04, SPL-4810): section 3.20 (a lane opens in a dialog
from the Lanes table; its Console button shows the lane's live tmux screen,
masked on the box, and Save writes it to a local file), cases C90-C94, L1-L4,
W1-W2, in [lane-console.md](lane-console.md). Owner HUM-10, t1 topic
`27162335`, msgs `038fa412`, `8dd53bd9` and `3b2ba6f3`. Placed by the
dispatch holder as one lane brief, not a panel version.

Addendum (2026-11-04, SPL-4778): section 3.17 (a workspace's own boxes,
such as a box joined to it, show their lanes and their announced agents on
the workspace's Lanes tab and in the operator's, keyed by agent@box),
cases C71-C81. Owner
HUM-10, t1 topic `dc2d6c40`. Placed by the dispatch holder as one lane
brief, not a panel version.

Addendum (2026-11-04, SPL-4797): section 3.20 (every new lane is written
with its discussion and its issue, the placer refuses one that names
neither, a 15-minute check reports the gaps; `unknown` is plain text),
cases C90-C97. Owner HUM-10, t1 topic `0c2d08a2`, msgs `e7009f10`,
`08ac07da`, `937e89a4`. Placed by the dispatch holder as lane (a) of three:
(b) the renderer, (c) the NOT NULL migration.

Addendum (2026-11-03, SPL-4729): section 3.15 (the Lanes list's sort and
filters live in its URL, so the link can be shared), cases C64-C67. Owner
HUM-10, t1 topic `0a730c21`, msg `ea87c5c1`. Placed by the dispatch holder
as one lane brief, not a panel version.

Addendum (2026-11-03, SPL-4727): section 3.14 (every lane row carries its
prio, the highest among its issues, as the 3rd column, sortable), cases
C61-C63. Owner HUM-10, t1 topic `0d0bc34c`, msgs `136f2e49` and
`c78812f2`. Placed by the dispatch holder as one lane brief, not a panel
version.

Addendum (2026-11-03, SPL-4730): section 3.16 (Refresh, its age and Clear
filters on the tabs' row, on the right, on Lanes, Topics and Tokens), cases
C68-C70. Owner HUM-10, t1 topic `3238db2c`, msg `2dd25d62`. Placed by the
dispatch holder as one lane brief, not a panel version.

Addendum (2026-11-03, SPL-4705): section 3.13 (a lane on a
`dispatch-<topic8>` task names the workspace of that topic; a Workspace
filter), cases C58-C60. Owner HUM-10, t1 topic
`0ea86216`, msg `aa56f0b5`. Placed by the dispatch holder as one lane
brief, not a panel version.

Addendum (2026-11-02, SPL-4620): section 3.12 (a lane row names the issue
it came from, a dispatch task and its relay hash resolve to the discussion),
cases C54-C57. Owner HUM-10, t1 topic `4e9f7153`, msg `9a89d1e1`. Placed by
the dispatch holder as one lane brief, not a panel version.

Addendum (2026-10-30, SPL-4421): section 3.10 (the Topics tab, one row
per topic with its lanes and issues, and the `topic_channel` field on the
two lanes routes), cases C45-C48 and build row B10. Owner HUM-10, t1
topic `08213e0e`, msg `8caf41ec`. Placed by the dispatch holder as one
lane brief, not a panel version: v1.3 below is unchanged.

Version v1.3 (2026-10-27): v1.2 plus section 3.8 (every Lanes row names
its issue, its discussion and its workspace; queued asks show; a rotation
keeps the lane's topic), cases C36b (narrowed), C38-C44 and build row B8.
Owner HUM-10: csitea topic `a1ae72a7`, msgs `80e92ffb` + `a6c87420`; t1
topic `f94e07bf`, msgs `77d5b3ab`, `33f8eecb` and `67c63b8d`
(2026-10-27 10:01-10:1xZ). Issue SPL-3818.

Version v1.2 (2026-10-26): v1.1 plus section 3.7 (how a lane names the
workspace it works for), cases C28b and C31-C37, build row B7 and C28's
short-id clause, which B7 reverses. Owner HUM-10, topic
`f88d6ee4`, msg `694f9ede` (2026-10-26 09:52:36Z): "I want to see the
lanes working here as well" (the Monitoring > Lanes tab of a customer workspace, W below). Issue
SPL-3514. Nothing else changed.

Version v1.1 (2026-10-24): v1.0 plus the owner's answer to O1 = B
(section 7), which changes 3.2 "Who sees it" and adds section 3.6, cases
C25-C30 and build row B6. Nothing else changed. v1.1 is not reviewed yet:
the dispatcher places one cross-vendor reviewer on it before B6 is built.

v1.0 (2026-10-23) was the panel result, with the claude seat's D1
text fix (section 8). Step 2 of the owner rule for a
big change: the written spec, then the panel, then the build. v0.1
(`20b5d6eae`) plus the editor's findings, the claude seat's findings and
re-check, and the agy seat's findings (section 8). Signed by each seat's
own message on this sha (section 9). Built since: B1 `41087d88d`, B3
`b7fba33ad`, B5a `43ceebc3f`, B2 `cfc52d41c`.

Source: prd topic in the owner's workspace,
`topic:5e7b15c9-2995-427d-8b05-659762fbb9d8`. Issue: SPL-3075 (this spec),
epic SPL-2403. Each build row in section 5 gets its own issue when it is
placed.

Paths used below:

- `wui/` = `csi-spl-wui/src/`
- `hub/` = `csi-spl-api/src/go/spool-hub-api/internal/hub/`
- `store/` = `csi-spl-api/src/go/spool-hub-api/internal/store/`
- `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`
- `orc/` = `csi-spl-orc/src/bash/`

Every `file:line` was read on origin/master `848de71ef` (v0.1 read
`2343dadbe`; no cited code line moved between the two). The v1.0 changes
(the agy seat's findings) were checked on `369b25d5f`. Every prd count was
read on 2026-10-23 between 15:05Z and 15:40Z with
`ENV=prd ./run -a do_spl_db_query` (csi-spl-orc), n = 1 read each, by the
editor; the claude seat has no prd access and did not re-check them.

## 1. The owner's asks, verbatim

Owner HUM-10, in the topic above:

| msg | time (UTC) | text |
|---|---|---|
| `3cb1628e-c1ab-4ab0-9d5e-a51c913ea4e1` | 2026-10-20 16:46:05 | "the tabs for the monitoring should start some 5 mm next to the monitoring on the same row" |
| `98b31bae-ae5b-4ba5-baca-c601e3a200c0` | 2026-10-20 16:46:12 | (no text; one attachment `image.png`, 2560x1600: a screenshot of `/monitoring/tokens` with the "Monitoring" heading on one row and the tabs Agents, Boxes, Costs, Tokens on the row below it) |
| `5949d68e-4d4c-4ccb-b4ca-f204e21398e0` | 2026-10-20 16:46:31 | "and we should add the lanes tab ,, which will show each 1 minute the a active lanes ..." |
| `5c7d1395-2fc3-44e0-9b74-9ba3f32f3eee` | 2026-10-20 16:46:56 | "so that from an active lange row one could jump to the discussion and from there to the issues" |
| `7ea36ebd-b7a3-456b-b563-dbf1e443cc60` | 2026-10-23 12:15:41 | "Go for implementation." |

Read as three asks:

- **A1** The Monitoring tab bar moves onto the heading's row, starting
  about 5 mm to the right of the word "Monitoring".
- **A2** A new tab, Lanes, lists the active lanes and refreshes every
  minute.
- **A3** A lane row opens the lane's discussion (the topic it works for),
  and the discussion opens its issues.

## 2. What exists on master

### 2.1 The tab bar today (A1)

- `wui/utils/monitoring-tabs.mjs:16-23`: `MONITORING_TABS`, four tabs:
  agents, boxes, costs (`perm: 'costs.read'`, :20), tokens
  (`operatorsOnly: true`, :22). `ready: false` reserves a tab the bar
  never draws (:14-15). `visibleMonitoringTabs` filters by operator and
  perm (:34-37).
- `wui/pages/monitoring.vue:9-14`: the `<header class="feed-header">` holds
  `MobileBack`, `SectionClose side="start"`, the `<h2
  data-test="monitoring-heading">` (:12) and `SectionClose side="end"`.
- `wui/pages/monitoring.vue:16`: an empty summary strip, hidden while
  empty (`wui/assets/css/main.css:1580`).
- `wui/pages/monitoring.vue:17-27`: the `<nav class="monitoring-tabs"
  data-test="monitoring-tabs">` is a SIBLING after the header, so it sits
  on its own row below the heading. This is the owner's screenshot.
- `wui/assets/css/main.css:333-343`: `.feed-header` is a flex row,
  `align-items: center`, `gap: 12px`, `padding: 12px 20px`, `min-height:
  52px`. On a phone, `main.css:1003`: `padding: 4px 12px 4px 4px; gap:
  6px`.
- `wui/assets/css/main.css:344-350`: `.feed-header h2` has `min-width: 0;
  overflow-wrap: anywhere`, so in a crowded row it may shrink and break a
  word. This rule is shared by every section header.
- `wui/assets/css/main.css:1581-1584`: `.monitoring-tabs` (flex, `gap:
  4px`, `padding: 0 16px`, its own bottom border) and `.monitoring-tab`
  (`padding: 8px 12px`, `margin-bottom: -1px`, a 2px accent underline on
  the active one).
- The end close X: `wui/components/SectionClose.vue:9` renders it only off
  the phone (`v-if="!stack.isMobile.value"`); `margin-inline-start: auto`
  (`SectionClose.vue:33`) pushes it to the end.
- Tests that find the bar by `data-test=monitoring-tabs`:
  `csi-spl-wui/tests/e2e/monitoring-costs.test.mjs:107` and
  `csi-spl-wui/tests/e2e/rail-order-default.test.mjs:341`. The unit test
  `csi-spl-wui/tests/unit/monitoring-tabs.test.mjs:25` pins the order
  `['agents', 'boxes', 'costs', 'tokens']`.

### 2.2 Data an active-lane list could read (A2)

What the hub has:

- **`fleet_lanes`** (`rdb/0096_fleet_lanes.sql:15-29`; key `(tenant_id,
  fleet, agent_id, agent_box)` since `rdb/0102_agent_at_box_key.sql:22`;
  the agent id rule `rdb/0155_mistral_kind.sql:34-35`, a lane id is
  `[acgmq]-` and three digits): one row per agent, `repo, branch, scope,
  files, topic, state live|done, writer_box, updated_at`. No issue key, no
  start time.
- It is written and read only over the box WebSocket: `lane_op put` and
  `lane_op list` (`hub/box_lane.go:13-24`, the row `LaneRow` :27-39). The
  only non-test caller of `ListFleetLanes` is `hub/box_lane.go:132`. Only a
  box pinned in the tenant may call it (:23-24). **No HTTP route serves
  it, so the WUI cannot read it today.**
- `done` rows older than 7 days are pruned (`store/fleet_lane.go:33`
  `LaneDoneTTL`), but only inside a `put`
  (`store/fleet_lane_postgres.go:35-36`). `live` rows are never pruned.
- The spawn path writes the row: `_spawn_lane_put`
  (`orc/features/spawn-agents/scripts/spawn-core.inc.sh:277-293`, the put
  at :291-292) runs `lane-map.sh put ... --topic "${SPAWN_LANE_TOPIC:-}"`
  in the background, best effort. `lane-map.sh done` sets `done` at the
  lane's exit (`orc/features/spawn-agents/scripts/lane-map.sh:55-59`) and
  at retire (`orc/features/spawn-agents/scripts/agent-id-retire.sh:292-295`).

What the prd data says (tenant `t1`, fleet `main`):

| measure | value |
|---|---|
| rows `state = live` | 212 |
| of those, `updated_at` within 1 h / 24 h / 7 days | 23 / 31 / 40 |
| of those, with a non-empty `topic` | 5 |
| rows `state = done` | 1318, 14 with a topic |
| the 172 `live` rows older than 7 days: last written | all on or before 2026-10-14 (sat 113 rows, written 10-02..10-11; the second box 55 by its box desk on 10-02, and 4 more, 10-09..10-14) |
| of the 113 sat ids, in `/var/spool-hub/registry.retired.tsv` on sat | 3 |

So `live` alone is not "active": a lane that ends without `/exit-clean`
and is never retired stays `live`. And the topic is empty on 207 of 212
live rows. Where `SPAWN_LANE_TOPIC` is set (`git grep -n SPAWN_LANE_TOPIC
848de71ef`): read at `spawn-core.inc.sh:288,292` and
`spawn-window.sh:151,400,403,465`; set in two tests
(`test-spawn-dry-run.sh:165`, `spawn-window-journal.tst.sh:80`) and in the
hand commands of `csi-spl-doc/doc/md/runbook-dispatcher.md:225` and
`csi-spl-doc/doc/md/runbook-orchestrator.md:82`. **The queue placer, which
places most lanes, never passes it**: its launch
(`orc/run/spl-spawn-place.func.sh:547-552`) calls `spawn-window.sh` with
`SPAWN_BOX` and `SPOOL_AGENT_ID` only, on two lines: the test seam
`SPAWN_PLACE_LAUNCH_CMD` (:547-549) and the real call (:551-552). An ask's
topic is `^([A-Za-z0-9_-]{1,64})?$` (`rdb/0097_fleet_asks.sql:46`): a full
uuid, or another id such as a `dispatch-<topic8>` alias (the task the
queue's replies ride, `orc/run/spl-spawn-queue.func.sh:92-93`). This lane's own row is an example:
`c-898@sat`, `live`, topic `''`.

Other hub routes, none of which carries a lane's topic or issue:

- `GET /v1/view/roster` (`hub/view.go:50`, tenant members): boxes, their
  agents and each agent's presence. The Agents tab reads it through the
  roster store (`wui/pages/monitoring/agents/index.vue`). Lanes are often
  absent from it: a box may not announce its lanes
  (`orc/run/spl-lane-issue.func.sh:164-166`).
- `GET /v1/operator/fleet-tokens` (`hub/fleet_tokens.go:60`, operator
  admins only through `fleetLoadCaller`, `hub/fleet_load.go:120-139`): per
  agent `agent_id, vendor, model, box, last_active` and the burn.
  `last_active` is the last minute with token burn
  (`store/fleet_tokens.go:319`), pushed by the box cron every 30 s
  (`orc/.../token-burn-collect-cron.sh:2-5`). The burn rows are per
  `(box_tag, agent_id, minute_bucket)` with no tenant
  (`rdb/0199_fleet_token_burn.sql:6,11-12,23`). In prd `box_tag` and
  `fleet_lanes.agent_box` use the same box ids (2026-10-23 17:2xZ, n = 1:
  burn rows of the last day carry `box_tag` `sat` 5046 and the second box
  2781; `t1` live lane rows carry `agent_box` `sat` 132 and the second box
  78; no other value on either side). The Tokens tab polls it every
  `TOKENS_POLL_MS = 30000` (`wui/utils/monitoring-tokens.mjs:23`) while the
  page is visible (`wui/pages/monitoring/tokens/index.vue:96-119`).

What lives only on a box:

- `registry.tsv`, every agent id with its pane and run dir
  (`spawn-core.inc.sh:567,572`). Not pushed.
- The lane's issue key, `<spool root>/<id>/lifetime/issue`, written by
  `sw_issue` (`orc/features/spawn-agents/scripts/spawn-window.sh:382-417`)
  after the claim and before the window, so before `_spawn_lane_put` runs
  inside the window start (`spawn-core.inc.sh:539`). A dry run writes no
  file (`spawn-window.sh:393-395`, PLAN only); the seed then reads
  `SPAWN_ISSUE` or the brief's `Issue:` line (`_spawn_issue_block`,
  `spawn-core.inc.sh:351-356`). This lane's file reads `SPL-3075`. Not
  pushed to `fleet_lanes`.

### 2.3 Lane -> discussion -> issues (A3)

- An issue links its discussions in `issue_discussions(number, task_id)`
  (`rdb/0194_issue_discussions.sql:39-47`, `task_id uuid` at :42), indexed
  by topic (:49), tenant-scoped by RLS (:51-56).
- Issue routes: `GET /v1/view/issues`, `GET /v1/view/issues/{ref}`, and
  `POST` / `DELETE /v1/issues/{ref}/discussions` (`hub/issues.go:797-807`).
  The list filters by status, label, assignee, priority, level and
  deadline; it has **no filter by discussion**.
- The lane issue's `assignee` is meant to be the lane
  (`orc/run/spl-lane-issue.func.sh:163-171`), but the hub takes only
  agents its roster announces and a box may not announce its lanes, so the
  desk that placed the lane is set instead (:164-166). In prd: SPL-3075
  (this lane) reads `assignee = c-002@sat`, and of the 185 `wip` issues in
  `t1`, 0 have a lane id as assignee; 120 have a dispatch seat (`c-002` on
  its two boxes: 61 and 59) and 56 none. **So the hub cannot find a lane's
  issue from the issue side either.**
- All 185 `wip` issues have at least one `issue_discussions` row. SPL-3075
  links `5e7b15c9-...` (by `c-002`). So topic -> issues already works in
  the data.
- WUI links: a topic is `/t/<task_id>` (`wui/pages/t/[task_id].vue`;
  `discussionPath`, `wui/utils/issue-discussions.mjs:63-64`); an issue is
  `/issues?issue=<KEY>` (`issueHref(prefix, key, pathFor)`,
  `wui/utils/issue-key-links.mjs:40-44`, which needs the tenant's key
  prefix). An issue shows its discussions
  (`wui/components/IssueDiscussions.vue`); **a topic does not show its
  issues** (`git grep -n -i issue -- 'csi-spl-wui/src/pages/t/'
  csi-spl-wui/src/components/TopicPane.vue` prints nothing).

### 2.4 Spec 143's reserved `/reporting/lanes` (T053)

- `wui/utils/reporting-tabs.mjs:25-26`: `lanes`, `/reporting/lanes`,
  `operatorsOnly: true`, `ready: false`.
- `wui/pages/reporting/lanes.vue:1-16`: the stub (T053, `d27cc331e`).
- Its scope (`csi-spl-doc/specs/143-reporting-section/spec.md:713-720`) is
  history: lanes spawned per day, landing success rate, duration per kind,
  from `fleet_asks`, `box_beats` and registry logs.

No clash: Reporting `/reporting/lanes` stays the history (counts over
days); Monitoring `/monitoring/lanes` is the live list (now, refreshed
every minute). Different paths, different tab lists, different label keys
(`reporting.tab.lanes` vs `monitoring.tab.lanes`). The hub view of
section 3.3 serves the live list only (decision P6).

## 3. The design

### 3.1 The tab row on the heading's row (A1)

- `monitoring.vue`: the `<nav class="monitoring-tabs">` moves INSIDE the
  `<header class="feed-header">`, right after the `<h2>`, before
  `SectionClose side="end"`. The `data-test` values stay.
- 5 mm: a CSS millimetre is 3.78 px, so 5 mm is 18.9 px. The bar gets
  `margin-inline-start: 0.5rem` (8 px at the 16 px root), and the
  header's 12 px `gap` does not add to it (the nav's margin is the whole
  distance, e.g. a negative inline margin of the gap, or the gap moved to
  the other children). Every tab keeps its `padding: 8px 12px`, the first
  one too, so its underline and its tap target stay symmetric (agy seat).
  So the first LABEL starts 8 + 12 = 20 px (1.25rem) after the end of
  "Monitoring", which is what C2 measures.
- The heading never shrinks or breaks: on this page only
  (`.monitoring-page .feed-header h2`, since `.feed-header h2` is shared),
  `flex: none; white-space: nowrap`.
- The bar loses its own bottom border and side padding; the header's
  border is the one line. The nav takes `align-self: stretch` and puts its
  tabs at its bottom (`align-items: flex-end`), so the active tab's 2 px
  underline sits ON the header's bottom border despite the header's
  `align-items: center` and 12 px block padding (the header's block
  padding is cancelled for the nav, e.g. a negative block margin).
- The end close X stays at the far end: the nav takes `flex: 1 1 auto;
  min-width: 0`; the X keeps `margin-inline-start: auto`.
- Phone (the `main.css:1003` block, header gap 6 px): the same row, the
  first LABEL 12 px after the heading (decision P5): the nav's margin is
  0 and the header's 6 px gap does not add to it, so the 12 px is the
  first tab's own padding. There is no end X on a
  phone (`SectionClose.vue:9`), so the bar takes the rest of the row and
  scrolls sideways INSIDE itself (`overflow-x: auto`) when the tabs do not
  fit; the page never scrolls sideways. No scrollbar is shown, since it
  would crowd the 52 px header and the 2 px underline:
  `scrollbar-width: none` and `.monitoring-tabs::-webkit-scrollbar {
  display: none }`.
- The empty summary strip stays below the header, unchanged.
- SPL-4811 (owner HUM-10, t1 c7c44497, msg 416d130f: "the tabs must be in
  the same row as the "Reporting" - which should be Bold and 1px bigger
  font than "space space >> space space" than the tabs with their current
  size"): Monitoring and Reporting read `<title>  >>  <tabs>` on one row.
  - Between the `<h2 class="section-title">` and the bar, a
    `<span class="section-title-sep" aria-hidden="true">` holding the text
    `"  >>  "`, drawn with `white-space: pre` so both pairs of spaces show,
    muted, hidden from screen readers. The header's 12 px gap is cancelled
    on both sides of it (the separator's and the bar's
    `margin-inline-start: -12px`), so its spaces are the whole distance; the
    first label sits the first tab's border and padding (12 px) after it.
  - One rule in `main.css` sizes both pages: `--section-tab-fs` on
    `.monitoring-page, .reporting-page` (1rem on a desktop, 0.8rem at
    `max-width: 820px`, the sizes the tabs had before) sets the tabs and the
    separator; `h2.section-title` is `calc(var(--section-tab-fs) + 1px)`,
    weight 700.
  - Phone: the title and the separator are not drawn (CLE-77886, a section
    page shows no title); the bar is the row and scrolls inside itself.
  - Tests: `csi-spl-wui/tests/e2e/reporting.test.mjs` T1-T5 (both pages,
    1440, 390 and 320 px), and C2 here (the separator right after the
    heading, the first label 12 px +-2 after the separator).

### 3.2 The Lanes tab (A2)

- A fifth row in `MONITORING_TABS`, after tokens: `{ id: 'lanes', path:
  '/monitoring/lanes', labelKey: 'monitoring.tab.lanes', operatorsOnly:
  true, ready: true }`.
- Page `wui/pages/monitoring/lanes/index.vue`, its own chunk.
- One row per ACTIVE lane: agent `id@box`, vendor, the scope (the brief's
  title), the discussion (topic title, linked), the issue key(s) (linked),
  the time since the row was written, and the last token activity.
- Box (SPL-4458; owner HUM-10, t1 `0acd4eaa`, msg `97453531`: "the lanes
  should get also a box attribute on the listing - aka on which box the
  lane is working"): the box is its own column right after the agent,
  header `monitoring.lanes.col_box` (each locale's `filter_box` word),
  sortable like the others, the box select of the filter row under it,
  one line on a phone too. The operator route always sends it:
  `fleet_lanes.agent_box` is `NOT NULL` with a name check
  (`rdb/0096_fleet_lanes.sql:19`); prd 2026-10-31, n = 2143 rows, 0
  without a box. The workspace route (3.6) blanks it on purpose, so there
  the cell is a dash; a queued ask (3.8) has no box yet.
- **Active** (decision P1) = `fleet_lanes.state = 'live'` AND the agent is
  a lane id (`^[acgmq]-[0-9]{3}$`, the form of `rdb/0155:35`; the `BOX-0`
  box row and old upper-case ids are left out) AND either the agent's
  fleet-tokens `last_active` is within 15 min or `updated_at` is within
  60 min. A vendor with no burn parser falls back to the 60 min part. The
  join is `fleet_token_burn_events.agent_id = fleet_lanes.agent_id AND
  box_tag = fleet_lanes.agent_box` (the same ids, 2.2). Measured in prd
  2026-10-23 17:21Z, n = 1, over the 145 `t1` live rows with a lane id:
  burn within 15 min 25, `updated_at` within 60 min 24, active (either) 27.
  No new heartbeat column, no roster presence (lanes are often not in the
  roster, 2.2).
- Refresh (decision P4): the page fetches every 60 s while the browser tab
  is visible, the way Tokens does every 30 s (`tokens/index.vue:96-119`,
  with the visibility catch-up), with "updated N s ago" and the same amber
  / red lag marks. `LANES_POLL_MS = 60000` in
  `wui/utils/monitoring-lanes.mjs`.
- Long cells: the scope may be up to 500 characters
  (`rdb/0096_fleet_lanes.sql:22`) and a topic title is long too. The
  scope and discussion cells stay on one line (`white-space: nowrap;
  overflow: hidden; text-overflow: ellipsis`, a max width of about
  280 px) with the full text in a `title` attribute. The table sits in a
  wrapper that scrolls sideways inside itself, as the Tokens table does
  (`.tk-table-wrap { overflow-x: auto; max-width: 100% }`,
  `wui/components/monitoring/token-burn/token-burn.css:5`). On a phone
  (<= 820 px) the rows are dense cards instead, nothing scrolls sideways
  (3.25). An empty
  discussion or issue cell shows a muted dash.
- Text: `monitoring.tab.lanes` reuses each locale's existing
  `reporting.tab.lanes` word (19 locales, all present, e.g. en "Lanes",
  bg "Линии"). "updated N s ago" mirrors `monitoring.tokens.updated`
  (en "Updated {n} s ago") word for word in each locale; most use a short
  "s" with no plural forms (he and tr do not: "{n} שניות", "sn"; the
  agy seat's call).
- Sort: newest `updated_at` first. Empty list: one line, "No active lanes".
- Who sees it (owner O1 = B, section 7): an operator admin sees every
  active lane, as built (3.3). A workspace's owners and admins see only
  the active lanes working on that workspace's own topics (3.6, row B6).
  Every other member sees no tab. The hub's 403 is the control; hiding
  the tab is only the UI. Until B6 lands the tab stays `operatorsOnly:
  true` (B4).

### 3.3 The hub view the tab reads

- `GET /v1/operator/fleet-lanes`, gated by `fleetLoadCaller` (an operator
  admin session or the operator service account), the same gate as
  fleet-tokens. Route registered beside `routeFleetTokens`
  (`hub/server.go:487`).
- Answer: `{ as_of, lanes: [{ agent_id, agent_box, vendor, scope,
  topic_id, topic_title, issues: [{ key, status }], updated_at, age_s,
  last_active }] }`, active rows only (3.2's rule; the 15 and 60 min
  cut-offs are hub constants).
- `issues` = the lane's own issue key (3.4) plus every issue that
  `issue_discussions` links to `topic_id` (one indexed lookup,
  `issue_discussions_task`), each key once. **Superseded by 3.39**: the
  lane's own key only (a reviewer: the key it reviews first); the topic's
  other issues are not listed.
- **One tenant only.** The view reads the operator tenant's `fleet_lanes`,
  topics and issues, and never another tenant's. A lane whose topic is not
  a topic of the operator tenant (a lane working in a customer workspace)
  gets `topic_title ""`, its `topic_id` shown as text and not linked, and
  `issues` holding the lane's own key only.

### 3.4 Filling the row: topic and issue key (orc + rdb)

The view is empty of links while 207 of 212 rows carry no topic. So:

- `rdb/`: a new migration `<next>_fleet_lanes_issue_key.sql` adds
  `fleet_lanes.issue_key text NOT NULL DEFAULT ''` (CHECK `''` or
  `^[A-Z][A-Z0-9]{1,9}-[0-9]{1,9}$`). `<next>` is the next free number at
  B3's LAST rebase, re-checked after it: on `848de71ef` the last was
  `0213_box_locks.sql`; on `369b25d5f` `0214_topic_priorities.sql` has
  landed (`a63179997`, SPL-3052, agy seat), so the next is at least
  `0215`, and more unlanded worktrees plan numbers too.
- `LaneRow` gets `issue_key`; `lane_op put` stores it.
- `lane-map.sh put` gets `--issue K`.
- `_spawn_lane_put` fills `--topic` from, in order: `SPAWN_LANE_TOPIC`;
  the topic the lane issue links (`LANE_ISSUE_TOPIC`, the value
  `spawn-window.sh:400` passes); the brief's first HUB topic uuid, i.e. one
  written as `topic:<uuid>`, `topic <uuid>` or `/t/<uuid>`. Never the
  first bare uuid in the brief: a spool task alias such as
  `dispatch-5e7b15c9` maps to a spool uuid (`84f409b7-...` on this lane)
  that is not the hub topic.
- `_spawn_lane_put` fills `--issue` from `lifetime/issue` on a live spawn
  (already written before the put, 2.2: no reorder) and, in a dry run,
  from `_spawn_issue_block`'s fallback: `SPAWN_ISSUE`, then the brief's
  `Issue:` line.
- The queue placer (`orc/run/spl-spawn-place.func.sh:547-552`) sets
  `SPAWN_LANE_TOPIC` from the ask's topic ONCE, before the
  `SPAWN_PLACE_LAUNCH_CMD` branch, so the test seam and the real call
  carry the same value; only when the topic is a full uuid (a
  `dispatch-<topic8>` alias sets nothing). This is the path that places
  most lanes.
- A topic given as an 8-hex short id is passed to the put unchanged and
  resolved to the full uuid by the hub at `put`, or stored empty when it
  does not match exactly one topic of the tenant: a short id never reaches
  the WUI as a link.
- Stale rows (decision P2): no prd write. The view's activity cut-off
  hides them; retire already closes a row (2.2).

### 3.5 Discussion -> issues (A3)

- The lane row's discussion link opens `/t/<topic_id>`.
- `GET /v1/view/issues?discussion=<task_id>`: a new filter on the existing
  list, served from `issue_discussions_task`. The `ListIssues(ctx,
  tenantID)` signature (`store/issues.go:392`) does NOT change: it has
  about 20 callers outside the store (`git grep -n 'ListIssues(' --
  csi-spl-api | grep -v 'func '` -> 20 on `369b25d5f`). A new store
  method returns the issue numbers linked to one topic (interface, memory
  store and Postgres), and the hub's one list path, `listIssues`
  (`hub/issues.go:668`), keeps only those numbers. A value that is not a uuid
  is a 400 `bad_request`, checked before the query (the column is `uuid`:
  Postgres would throw 22P02). The issues list's access rules are
  unchanged.
- The topic header shows its linked issues as chips (`SPL-3075 wip`), each
  to `/issues?issue=<KEY>` (`issueHref` with the tenant's key prefix).
  None linked: no chip, no space. Each chip has an `aria-label` from a new
  key `topic.issue_chip_aria` ("Linked issue {key}: {status}"); the status
  code itself stays untranslated as in the issues list, its hover text the
  existing `issues.status_hint.<id>` (`wui/utils/issues-view.mjs:13,25`).
- The chip row starts folded (SPL-7853, owner HUM-10, t1 8a5df2c8 msg
  32558baa: "The issues bar should be collapsible. It just takes too much
  screen area."): one line, a button `<k> in progress of <n> issues`
  (key `topic.issue_chips_fold`) with a chevron and `aria-expanded`. A click or
  tap shows the chips in their groups, another folds them. It is folded each
  time a discussion is opened and nothing is stored (SPL-9810, owner HUM-10, t1
  88cf7e74 msg a0c67034): spec 039, below. Which issues show (all of them), the
  counts, the groups and the retry of a failed read: spec 039, "A discussion's
  issues row" (SPL-9716, SPL-9725).
- The pane's close X and the chip row (SPL-9147, owner HUM-10, t1
  2bee88ce msgs 607c60bd, 22210afa; t1 0d1b3830 msg 67a3f197: "the x button
  for closing the topic's msg card pane should be on the upper row of the
  open / close issues ... but the open close issues should start 1,5 x the
  size of this control to the right on the same line with it"). Since
  SPL-9804 (t1 88cf7e74 msg f3bd3264) the X stands in the title's stripe
  (spec 150 section 3.3) and this row starts at the header's edge. Only with
  newest last, where the title is at the pane's bottom, is the X still drawn
  on this row: at the start (Mac style, the default) the `<n> issues` button
  starts 1.5 x the X's width (32 px, so 48 px) to its right. The X stays in the
  header's DOM (Tab order, label, `data-test` unchanged). The title has one
  left edge and width, row or no row (SPL-9364). CSS only, in
  `wui/components/TopicIssueChips.vue`; proof
  `tests/e2e/topic-issue-row-close-x.test.mjs`.
- The lane row ALSO shows the issue keys (3.2), so the issue is one click
  away even before the topic chips land (decision P3).

### 3.6 A workspace's owners and admins see their own lanes (O1 = B, row B6)

What is on master, read on `0073343c2` (B1, B2, B3 and B5a landed; B4
not: `ls csi-spl-wui/src/pages/monitoring/` -> agents, boxes, costs,
tokens):

- **How a lane is tied to a workspace.** Only by its topic:
  `fleet_lanes.topic` (`rdb/0096_fleet_lanes.sql:15-29`), filled by
  `_spawn_lane_put` (`orc/features/spawn-agents/scripts/spawn-core.inc.sh:277-308`,
  B2): `SPAWN_LANE_TOPIC`, else `LANE_ISSUE_TOPIC`, else the brief's
  first `topic:<id>` / `/t/<id>`. The row itself lives in the tenant of
  the box that wrote it (`hub/box_lane.go:128-131`, `x.tenant`), i.e. the
  operator workspace for the fleet's boxes. An 8-hex short id resolves
  only among THAT tenant's topics (`hub/box_lane.go:22-23,154`), so a lane
  is tied to a customer workspace only when its topic is a full uuid. The
  lane's own issue key (rdb 0221) is an issue of the operator workspace,
  not of the customer's. A lane with no topic, or with a topic that is not
  one of the workspace's, is tied to no workspace: the workspace view
  shows nothing for it.
- **Why the hub must do the join.** `fleet_lanes` is tenant-scoped by RLS
  (`rdb/0096_fleet_lanes.sql:33-39`): a session in workspace w1 cannot read
  the operator's rows. Every piece the join needs already exists:
  `ListFleetLanes(ctx, op, fleet, now)` in the operator scope
  (`store/fleet_lane_postgres.go:55-58`), then `DiscussionStates(ctx, w1,
  topics)` (`store/issue_discussions.go:358`), which reads only w1's
  messages under w1's RLS (:350-355), so a topic it finds IS a w1 topic,
  then `canReadTopic(ctx, w1, task, hum)` (`hub/privacy.go:129`) and
  `FleetLaneIssues(ctx, w1, topics, nil)` (`store/fleet_lane_postgres.go:89`).
- **The gate today.** `GET /v1/operator/fleet-lanes` admits only
  `fleetLoadCaller` (`hub/fleet_load.go:120-139`): an admin of the
  operator workspace (`hub/operator_workspaces.go:99-106`) or the operator
  service account.
- **Who is "owner" and "admin".** `rbac.Access` (`rbac/rbac.go:207-212`):
  owner = `TenantOwner`, true when any role of the member's set is a tenant
  owner (the system role `biz_owner`, `rbac/rbac.go:68,153`); admin = the
  role id `admin` anywhere in the set, `Access.Has(rbac.Admin)`
  (`rbac/rbac.go:70,215`). The hub already gates on exactly that pair:
  `a.TenantOwner || a.Has(rbac.Admin)` (`hub/embed_staff.go:63`).
- **How the WUI decides today.** `monitoring.vue:51` passes
  `visibleMonitoringTabs({ operator: operator.visible, can })`;
  `operator.visible` is `operatorConsoleVisible` (`wui/utils/operator-console.mjs:63-64`,
  `wui/stores/operator-pane.ts:40`); an `operatorsOnly` tab needs it
  (`wui/utils/monitoring-tabs.mjs:34-37`). `normalizeMe`
  (`wui/utils/access.mjs:33-43`) keeps `role` (the primary one) and
  `tenantOwner` but drops `roles`, though `GET /v1/view/me` sends the
  whole set (`hub/rbac.go:96-100`): an admin whose primary role is not
  `admin` is not seen as one today.

The design:

- `GET /v1/view/lanes?fleet=<default main>`, a member session of
  workspace W. The gate: `TenantOwner || Has(rbac.Admin)` in W, else 403
  `forbidden`; the operator service account is refused here (it keeps
  3.3).
- The rows: the operator workspace's active lanes (3.2's rule, the same
  code path as 3.3, factored so both share it) whose `topic` is a topic of
  W that the caller may open (`DiscussionStates` + `canReadTopic` in W). A
  lane failing either is absent, never shown with a blank cell.
- The answer has 3.3's shape, so the page reuses its table, with three
  differences: `agent_box` is `""` (a fleet box name is the operator's);
  `issues` = W's issues that `issue_discussions` links to the topic, with
  their status; the lane's own key is left out (it is an operator
  workspace issue).
- Called in the operator workspace by its admin, the route answers the
  lanes on the operator's own topics; the WUI's operator path still reads
  3.3, which lists every lane.
- WUI: `normalizeMe` keeps `roles`; the Lanes tab row gets
  `operatorsOnly: false, staff: true`, and `visibleMonitoringTabs` draws a
  `staff` tab for an operator OR for `who.staff === true` (= `tenantOwner`
  or `roles` holds `admin`); `monitoring.vue` passes `staff`. The page
  reads 3.3 when `operator.visible`, else `/v1/view/lanes`. No new text
  key is planned (the tab, the columns and the empty line are B4's); a key
  B6 does add gets the agy review of the language rule.

### 3.7 A lane names the workspace it works for (v1.2, row B7)

Measured on prd 2026-10-26 10:08-10:12Z (`ENV=prd ./run -a
do_spl_db_query`, n = 1 read each, tree `a066b182e`). The lanes c-001
named as working for W are all rows of the operator workspace t1,
fleet `main`, state `live`, and all were active by 3.2's rule (a token-burn
minute 10:06-10:11Z):

| lane | row topic | why 3.6 lists it in W, or not |
|---|---|---|
| g-515, m-526, m-799 (seats) | `55fd7531-...`, a #development topic of W | listed: the seat briefs name the topic as a full uuid |
| c-425 (SPL-3501, W's site) | `""` | absent: its brief names the topic only as `topic 55fd7531.`, the 8-hex short id; the put resolved it among t1's topics only (`hub/box_lane.go:154-164` on `a066b182e`), found none and stored `""` |
| a-461 (SPL-3505, its Bulgarian reviewer) | `""` | absent: its brief names no topic at all |
| a-355 (SPL-3498) | `""` | absent, and rightly: rotation work, not W's |

The topic stays the one link between a lane and a workspace (no new
column, no human step): a lane works for the workspace that holds its
topic. Two gaps close:

- **Hub, at put.** An 8-hex short id that starts no topic of the writer's
  workspace is looked up in every other workspace (archived ones aside),
  each in its own scope, only when the writer is the operator workspace;
  exactly one match is stored as its full uuid, none or two store `""`.
  The operator's own topic still wins (C33). A customer box never resolves
  outside its own workspace (C34): it would learn another workspace's
  topic id. 19 workspaces on prd: at most 19 indexed reads per put, and a
  put is a spawn or a rotation, not a page view.
- **Orc, at spawn.** `_spawn_lane_put` takes, after the 3.4 sources, the 8
  hex of a line-start `Task: dispatch-<topic8>` line: a seat brief names
  its desk topic so (the dev-seat briefs of W), and the hub resolves
  it in the workspace that holds it. Prose that mentions a dispatch task,
  and a `dispatch-orc-<topic8>` relay task, set nothing (C36b).

Option (a), a workspace field set at spawn, was not taken: it needs a new
column, a CLI flag and every spawn caller to know the workspace, and a
caller can set it wrong; the topic is already in the brief and the hub
checks it against the workspace's own messages.

Isolation is 3.6's, unchanged: the workspace view shows the lane id, its
state, its one-line scope and W's own topic title and issues, never the
box, the lane's own (operator) key, another workspace's topic or text
(C31). The operator view of a lane on a workspace topic shows no title and
none of that workspace's issues: `DiscussionStates` reads the operator's
messages only (C35).

Not covered: a lane whose brief names no topic (a-461) stays tied to no
workspace; the brief has to name one. A row stored before B7 keeps its
`""` until its next put (a rotation keeps the old value).

### 3.8 Every row names its issue, its discussion and its workspace (v1.3, row B8)

The owner's rules, verbatim (HUM-10, t1 `f94e07bf`, 2026-10-27):

- msgs `77d5b3ab` + `33f8eecb`: "each lane must have at least 1 link to an
  issue WHAT It is doing and at least 1 link to a discusion from where did
  it originated".
- msg `67c63b8d`: "the lanes must have also to which workspace do they
  beong even if they are viewed from within that workspace - as their last
  right most column".
- csitea `a1ae72a7`, msg `80e92ffb`: "you stated that a new lane has been
  dedicated, but I cannot see any other lanes ... here": the lane promised
  was a queued ask, which no route listed.

Measured on prd 2026-10-27 10:28Z (`ENV=prd ./run -a do_spl_db_query`, the
3.2 active rule in SQL, n = 1 read, tree `2d74bdd49`): 38 active rows, 33
with topic `""`, 7 with issue key `""`, 33 missing either. 19 of the 33
are lanes of the box this was measured on; each one's task brief
(`<spool root>/<ID>/lifetime/brief.md`) was read: 15 name a topic by the
rule below (10 in a `topic` form, 5 only as a `dispatch-<topic8>` task),
4 name none. Why the 15 rows are blank:

- **A rotation blanks the topic.** The hourly rotation and a seat restart
  start the lane again through `spawn-window.sh` with a seed file as the
  brief ("you are c-NNN again ..."); `_spawn_lane_put` read the topic from
  that seed only, found none and put `""` over the row
  (`orc/run/spl-rotate-lib.func.sh` `spl_rotate_spawn`; the scope survives
  because `spl-lane-rotate.func.sh` passes it, the topic did not). Fix:
  `_spawn_lane_put` reads, after the brief, the lane's own task brief
  `$SPOOL_ROOT/<ID>/lifetime/brief.md` (C39).
- **A report task names the topic.** Most dispatcher lanes report on
  `dispatch-<topic8>`, written in prose ("Report on `--task
  dispatch-1be0e370`"). v1.2 took only a line-start `Task:`; v1.3 takes the
  first `dispatch-<topic8>` the brief names, as the last source, and the
  hub resolves the 8 hex as for every short id (3.4, 3.7). A
  `dispatch-orc-<topic8>` relay task still sets nothing (C36b, C38).
- **Queued asks are rows.** A spawn ask the placer holds
  (`fleet_asks.state = 'queued'`, role `orch`) is listed with state
  `queued`, after the live lanes: the scope is the ask's summary, the
  vendor its placement's, the time its `enqueued_at`. Its topic is the
  ask's `topic` when a full uuid, else the 8 hex of a `dispatch-<topic8>`
  topic resolved as a lane put resolves it (`laneTopic`); an ask whose
  topic names no hub topic (a `dispatch-<word>` task) takes its
  `discussion`, the owner topic it works for (SPL-8006, below); `gc-sat`
  with no discussion names none. The wait reason is the
  ask's stored reason; the placer keeps its HOLD reason on its own box
  (`<asks dir>/.place.wait`, not in the hub), so the row says "waiting for
  room" (C40, C41).
- **A queued row links what its ask holds, as a live row does**
  (SPL-8006; owner HUM-10, t1 `aab86a9a`, msg `cb7082d5`: "the queue must
  also show all of the linked objects the same way the live lanes do it").
  Measured on prd 2026-12-14 21:2xZ, n = 1 read of the hub's orch asks
  (`spool ask list --fleet main --role orch` through the desk, the call
  `do_spl_spawn_queue` makes): 44 queued; topic a full uuid 1, a
  `dispatch-<topic8>` 9, a `dispatch-<word>` 32, another task 2
  (`spawn-share`, `deb-gate-slots-held`); `discussion` set 39; `issue_key`
  set 0. So 34 rows had no topic, 29 of them although they name their
  discussion, and no row had an id. Re-measured 2026-12-21 21:2xZ, the same
  read, n = 1 (SPL-8006 re-land): 34 queued; topic a full uuid 12, a
  `dispatch-<topic8>` 6, another 16, 15 of those with a uuid `discussion`;
  `issue_key` set 33. The first 5 by position (SPL-8909, SPL-8827,
  SPL-8863, SPL-7597, SPL-8928): one topic a task name with a uuid
  discussion, four a uuid; all 5 carry their `issue_key` and a
  `<vendor>:<slug>` placement. So 15 rows
  still had no topic though they name their discussion, and no row an id.
  Now:
  - **topic**: the ask's topic as above, else its `discussion`: linked,
    titled and placed in its workspace like a live row's (C213);
  - **id**: a queued row has no agent; the id cell shows its brief slug,
    the placement after `<vendor>:` (`brief`, on the operator route only:
    a box's name for its work, never on the workspace route, C40), and
    the id column sorts and filters by it (C214);
  - **scope**: the ask's summary, else the brief slug;
  - **issue**: the ask's own `issue_key`, linked as a live row's (3.39,
    `fleet_lanes_view.go`, already on master before this change). On
    2026-12-14 the hub held none; on 2026-12-21 33 of 34 queued asks carry
    one, so this change adds nothing for the issue;
  - epic and spec: a live row shows neither, so a queued row neither.
- **Workspace column, last.** Every row on both routes carries
  `workspace` (id) and `workspace_name`: the workspace holding the row's
  topic, else the operator workspace, where the row lives. The workspace
  route (3.6) names W. The WUI shows it as the right-most column, also
  inside W and on a phone (on its card's third line, 3.25; the column is
  never dropped) (C42, C43).
- **A lane with no issue or no topic** shows a dash, as before. The defect
  is upstream: a brief with neither an `Issue:` line nor a topic should be
  refused where it is queued (`do_spl_spawn_enqueue` already refuses one
  with no `Epic:` / `Spec:` line); that check is another lane's file and is
  named, not built, here. Role seats (c-001, c-002, c-003) carry neither
  by design.
- **Several topics.** A lane links to ONE topic: `fleet_lanes.topic` is one
  column. A lane whose brief names several owner topics shows the first;
  listing all needs a `topics` column (rdb, store, put, both views) and is
  left to its own row.
- **The topic page** has no lanes strip (`grep -il lane
  csi-spl-wui/src/pages/t/*.vue` -> none). The smallest addition: under
  the topic header, the rows of `GET /v1/view/lanes` whose `topic_id` is
  this topic, reusing the Lanes table row; not built in this row.

### 3.9 The agent card's tabs: the lanes this agent works on (row B9, SPL-4206)

The owner's words, verbatim (HUM-10, prd t1 `fb9b6e4b`, 2026-10-29):

- msg `78f2071b` (on Monitoring -> Agents, an agent's card open on the
  right): "we should see from tis view also different tabs per agent ...
  the first tab should be - one which lanes this agent is working on".
- msg `470ae116`: "and of course the links to those lanes tot refer to the
  lanes section o fthe monitoring".

What is built (`csi-spl-wui/src/pages/monitoring/agents/[id].vue`,
`csi-spl-wui/src/utils/agent-card-tabs.mjs`):

- **Tabs.** The card gets a tab row: **Lanes** first and the default, then
  **Details** (the card as it was: kind, box, last seen, Message). The open
  tab is in the URL, `?tab=details` (Lanes drops the key), so a link opens
  the right tab; an unknown value opens Lanes.
- **Which lanes.** The card reads the lanes as the Lanes page does (3.6:
  the fleet route for an operator admin, else, after its 403, the
  workspace's own) and keeps the rows whose agent id is this agent's and
  whose box is this agent's box (a row with no box matches the id). The
  hub's lane row carries no spawner or owner field (`fleet_lanes_view.go`
  sends agent, box, vendor, scope, topic, issues, times, state,
  workspace), so a role seat (orchestrator, dispatcher) lists only its own
  lane rows, never the lanes it placed: listing those needs a spawner
  column in the hub first, left to its own row. No lane: "This agent works
  on no active lane."; a reader the lanes routes refuse sees their 403
  sentence.
- **The link rule.** Each lane links to Monitoring -> Lanes at
  `/monitoring/lanes?lane=<id@box>`. That page marks the row whose
  `laneName` equals the value (`data-selected`, `aria-current`, the
  selected-row background) and scrolls it into view once it is in the
  answer; an unknown value marks nothing.
- **Text.** Four new keys under `agents.`: `tabs_label`, `tab_lanes`
  (the locale's `monitoring.tab.lanes` word), `tab_details`, `lanes_none`,
  in all 19 locales; agy reviews them (the language rule).
- **Proof.** Unit: `csi-spl-wui/tests/unit/monitoring-lanes.test.mjs`
  (the tab rule, the lane match, the link, the keys). e2e:
  `csi-spl-wui/tests/e2e/monitoring-takeover.test.mjs` section 5 (Lanes
  first, the agent's lane only, a click lands on Monitoring -> Lanes with
  that row selected and in view, an agent with no lane says so; 1400x900
  and 390x844).

### 3.10 The Topics tab: one row per topic, its lanes and issues (row B10, SPL-4421)

The owner's words, verbatim (HUM-10, t1 `08213e0e`, msg `8caf41ec`,
2026-10-30 17:07Z, with a screenshot of /monitoring/lanes): "we need a new
topics tab in the monitoring section , which will have the same narrow
listing like the lanes , but for topics , and outline the issues and lanes
per discussion /topic".

What is built:

- **The tab.** **Topics**, right after Lanes, at `/monitoring/topics`
  (`csi-spl-wui/src/utils/monitoring-tabs.mjs`), for the same readers as
  Lanes: an operator admin, a workspace's owner or admin (3.6). Anyone else
  sees no tab, and the direct URL shows the Lanes 403 sentence.
  Its place in the bar is superseded by 3.35 (SPL-6995): Lanes is the
  first tab, and Topics now follows Tokens.
- **The data.** No new route. The page reads the Lanes answer (3.3 / 3.6,
  `readLanes`) and groups its rows by `topic_id`
  (`csi-spl-wui/src/utils/monitoring-topics.mjs`). The read, the minute
  poll, Refresh, the stale marker, the sort engine (`sortRowsBy`, factored
  out of `sortLanes` with no change to the Lanes order) and the links are
  `monitoring-lanes.mjs`'s, reused.
- **One row per topic**, narrow, one line: the title (linked to
  `/t/<uuid>` when the topic is this workspace's, as 3.2; else the id as
  text), the workspace, the channel (`#name`), the **last lane activity**,
  the lanes and the issues. Lanes on no topic share one "No discussion"
  row. Default order: newest lane activity first.
- **Last lane activity** is the newest token minute (`last_active`) or row
  write (`updated_at`) of the topic's lanes. It is lane activity, not the
  topic's last message: the hub sends no message time, and none is read.
- **Lanes** are `id@box` chips with the lane's state (Live / Queued), each
  linking to its row on Monitoring -> Lanes (`?lane=<id@box>`, 3.9).
- **Issues** are the topic's lanes' issues, each key once, as `SPL-n`
  chips with their status, linked to `/issues?issue=<KEY>` (a key with no
  status, another prefix, is text, as 3.2).
- **Sort and filter**, as the Lanes sheet: each column name sorts (▲, ▼,
  then the default order); the filter row keeps a topic when one of its
  lanes is on the box, of the vendor or in the state picked, by the age of
  its last lane activity, and by text (title, channel, workspace, lane ids,
  issue keys).
- **The channel field (hub).** Each lane row of
  `GET /v1/operator/fleet-lanes` and `GET /v1/view/lanes` carries
  `topic_channel`, filled from the same `DiscussionStates` read that fills
  `topic_title` (`fleetLaneLinks`), and only where the title is filled (the
  same door): `""` for another workspace's topic, a withheld title, a DM
  or no topic. No new route and no new query (GO: c-002, task
  `dispatch-08213e0e`, msg `321a1bee`).
- **Text.** One tab label `monitoring.tab.topics` and ten keys under
  `monitoring.topics.`, in all 19 locales; agy reviews them (the language
  rule). The page is its own chunk: nothing on the first screen imports
  `monitoring-topics.mjs`.
- **Proof.** Go: `csi-spl-api/src/go/spool-hub-api/internal/hub/lanes_topic_channel_test.go`.
  Unit: `csi-spl-wui/tests/unit/monitoring-topics.test.mjs`,
  `monitoring-tabs.test.mjs`. e2e: `csi-spl-wui/tests/e2e/monitoring-costs.test.mjs`
  (`topicsTab`, C3b with six tabs), 1400x900 and 390x844.

### 3.11 No empty discussion or issue cell without a reason (SPL-4457)

The owner's words, verbatim (HUM-10, prd t1 `0acd4eaa`, msg `69522885`,
2026-10-30T23:33Z): "the registration of the lanes should improve - chk
https://spool-hub.ai/monitoring/lanes there are still lanes without proper
links fo rthe discussions and empty discussions or issues values".

Measured on prd 2026-10-31 00:20Z (`ENV=prd ./run -a do_spl_db_query`,
csi-spl-orc; the 3.2 active rule in SQL; n = 1 read; tree `4cd5b29d2`):
39 active rows (t1, fleet `main`), 30 with a topic, 36 with an issue key.

| class | rows | why the cell is empty or not a link | fix |
|---|---|---|---|
| role seat | 3 (c-001, c-002, c-003) | no topic and no issue by design (until 3.38: since 2026-12-03 each seat `<id>@<box>` has its own discussion, owner msg `102460bf`) | the row carries `role_seat`; the page says "Role seat" in both cells (C51); 3.38: the Discussion cell links the seat's own discussion (C51b) |
| the topic is another workspace's | 10 (csitea 9, one customer workspace 1) | the title is read in the operator workspace only, so the cell shows the uuid as text, no link (3.3) | not in this row: a cross-workspace link needs the target workspace's host (`tenantHostUrl`); named for its own row |
| no topic, the issue links one | 1 (c-131: SPL-4438 links `021d4921`) | the brief named the topic in no form the spawn path reads | the view takes the first discussion the lane's own issue links, never the tenant's default one (C50) |
| no topic, the brief names only its report task's uuid | 1 (c-749: on task `e15a3002-...`) | `_spawn_lane_topic` reads no bare uuid; and this one is a version-5 uuid, `uuid5(NAMESPACE_URL, "spool-task:dispatch-lease-gate-cross-box")` (`spool-fleet-relay.sh`), a relay task's hash of its name, not a discussion (R7 c-287 W1) | the spawn path reads `task `<uuid>`` / `--task <uuid>` as the last source only when the uuid is not version 5 (C52, C52d); c-749's row is left to the issue fallback (C50) |
| no topic anywhere | 4 (c-739, c-145, c-097: refactor round 17 rows, report task `dispatch-r42`; c-988: an R7 seat) | the brief names no discussion (read for c-739; the other three are the second box's, not read from this one, classed by their scope), and the issue links only the default one (`fcf09921`, which 2823 t1 issues link; read for all four) | upstream: `do_spl_spawn_enqueue` should refuse a brief with no topic, as it refuses one with no `Epic:`; that file is another lane's, named here, not built |

Queued asks (3.8): 32 on prd, none with `issue_key`, and the page never
shows them: `fleetLanesOf` drops a row with no `agent_id`, and a queued
row has none. Named for its own row, not built here.

What changes:

- **Hub** (`hub/lanes_registration.go`): `laneTopicsFromIssues` fills the
  topic of an active lane with none from `IssueDiscussionLinks` of its own
  key (the tenant's prefix only), skipping `store.IssueDiscussionDefault`;
  `laneIsRoleSeat` (`agentid.IsRoleSeat`, or the role rotation's exact
  scope shape `^role [acgmq]-[0-9]{3} \(rotation `) sets `role_seat` on the
  row; a lane whose brief heading merely starts with "role " is no seat
  (R7 c-287 W2). Both routes
  (3.3, 3.6) share it through `activeFleetLanes`.
- **Spawn path** (`_spawn_lane_topic`, spawn-core.inc.sh): after the
  `dispatch-<topic8>` task, the full uuid of the first report task the
  brief names, never a version-5 one: that is the hash a relay makes of a
  task name (`spool-fleet-relay.sh`, `uuid5 "spool-task:<name>"`), not a
  hub topic. Measured by R7 c-287 over every brief (n = 2985 briefs on one box, 4678
  on the other, tree `5a5a1b955`): of the readings the fallback changed, 356 of
  429 and 449 of 632 were version 5. A bare uuid still sets
  nothing (C6b, C52c).
- **Page** (`pages/monitoring/lanes/index.vue`): a role seat's empty topic
  and issue cells read `monitoring.lanes.role_seat`; a lane's still read a
  dash. One key, 19 locales (agy reviews them, the language rule).
- **Backfill** (`cd csi-spl-orc && ./run -a do_spl_lane_backfill_links`,
  a dry run unless `DRY_RUN=0`): this box's live rows with no topic or no
  issue, role seats and rows whose agent has no pane on this box aside
  (a write would bump `updated_at` and bring a dead lane back onto the
  page, the 3.2 rule; 105 such rows on one box, 2026-10-31 05:30Z, n = 1),
  filled from `<spool root>/<ID>/lifetime/brief.md`
  and `lifetime/issue`; prints each row before and after and the counts,
  and writes a filled row with its other fields kept. It runs per box: the
  briefs live on the box that started the lane.

Cases:

- **C50** an active lane with no topic whose own issue links a topic shows
  that topic, titled; **C50b** one whose issue links only the default
  discussion, or a key of another prefix, shows none; **C50c** a stored
  topic is kept. (`hub/lanes_registration_test.go`)
- **C51** c-001, g-002 and a row with scope `role <id> (rotation ...)` carry
  `role_seat`; a lane does not, nor one whose scope is "role seats: ..."; the page shows the key in the topic and
  issues cells. (same file; `tests/unit/monitoring-lanes.test.mjs`)
  Amended by 3.38 (owner HUM-10, t1 `7eb7ac4f`, msgs `102460bf`,
  `d27001a8`): a role seat now carries its own discussion, so its topic
  cell links it (C51b); the issues cell still reads the key.
- **C52** a brief naming its report task as `on task `<uuid>`` or
  `--task <uuid>` puts that uuid as the topic; **C52c** a bare uuid puts
  none; **C52d** a version-5 task uuid puts none.
  (`spawn-agents/tests/test-spawn-dry-run.sh`)
- **C53** the backfill: dry run lists and writes nothing; `DRY_RUN=0`
  writes only the filled rows, every other field kept; a role seat, another
  box's row, a done row, a complete row and a row with no pane are left out.
  (`csi-spl-orc/src/bash/tests/lane-backfill-links.tst.sh`)

### 3.12 Every new lane links the discussion and the issue it came from (SPL-4620)

The owner's words, verbatim (HUM-10, t1 `4e9f7153`, msg `9a89d1e1`): "Once a
lane is created it it should add a link to both the discussions from where it
originated and to the issue from where it originated ..".

Measured on prd 2026-11-02 (`ENV=prd ./run -a do_spl_db_query`, csi-spl-orc;
t1, fleet `main`, role seats aside, rows written in the last 7 days; n = 1
read; tree `06c1fa804`): 1703 rows, 546 with a discussion, none with an origin
issue, because no column held one. Rows written since 2026-11-01 (after the 3.11
fix), each row's brief read on the box that started it (one box only, the other
box's 76 rows, 47 with a discussion, were not classed):

| class, n = 103 rows of that box | rows | discussion | what this section does |
|---|---|---|---|
| the brief names a topic | 36 | yes | nothing |
| the report task is a relay hash of `dispatch-<topic8>` | 7 | no | the hub resolves it |
| the report task is a relay hash of another name (`dispatch-r47`) | 31 | no | none exists: shows nothing |
| the report task is a name (`dispatch-r47`) | 28 | no | none exists: shows nothing |
| no brief left on the box | 1 | no | nothing |

Origin issue, the same 103 rows, by the rule below: 50 placed on an existing
issue, 53 name none and show nothing until their placer writes the line. Over
the 7 days, of 193 lanes whose brief names only a relay hash, 92 hash a real
`dispatch-<topic8>`.

What changes:

- **The column.** `fleet_lanes.origin_issue` (rdb 0253), next to `issue_key`,
  which stays the lane's own issue. No closed lane is backfilled.
- **Which issue**, the placer's words only (`li_origin_from_brief`,
  `lane-issue.inc.sh`): a brief line `Origin-Issue: <KEY>`; else `row N of
  <KEY>` or `review of <KEY>` in the brief's heading; else the existing issue the
  lane is placed on (an `Issue:` line or `SPAWN_ISSUE`). Never an epic, a key in
  the body or a key the lane files itself. `do_spl_lane_issue` writes it once to
  `lifetime/origin-issue`, because a rotation's brief carries the filed key too.
- **Which discussion.** An ask's `dispatch-<topic8>` topic launches with its 8
  hex, which the hub resolves as any short id (it set nothing before). Last
  source, a report task's relay hash: the hub stores the topic whose
  `dispatch-<topic8>` hashes to it (`laneTopicOfRelayHash`, one scan of the
  tenant's topics, 111 ms on prd, only on such a put), and nothing for any other
  hash or for two matches, so a lane's topic is still never a relay task's hash
  (3.11). `_spawn_lane_topic` is unchanged.
- **The page.** A column after Issues, `monitoring.lanes.col_origin_issue`, in
  all 19 locales, linked as 3.2 links an issue; another prefix is text; none
  leaves the cell empty, not a dash: nothing was lost. The workspace route (3.6)
  sends none: it numbers operator issues.
- **The issue.** Both links under the card's `## Source` (spec 135 7.1). A lane
  placed on an existing issue adds what its `## Source` lacks; an issue is no
  origin of itself. Not built: a lane whose only discussion source is a relay
  hash has that discussion on its row, not in its issue, whose Source is read
  before the lane's put.

Cases:

- **C54** a put carries `origin_issue` next to `issue_key`; none stores none; a
  bad key is refused. **C55** the view sends it with its status, absent for
  none, a key of another prefix with no status.
  (`hub/lanes_origin_test.go`)
- **C56** a short id and the relay hash of `dispatch-<topic8>` both store the
  full uuid; **C56b** the hash of any other name stores nothing; **C56c** a
  full topic uuid stays. (same file)
- **C57** the Origin cell links; another prefix is text; none is empty.
  (`tests/unit/monitoring-lanes.test.mjs`, `tests/e2e/monitoring-costs.test.mjs`)
- The brief rule, the card and a placed key's description:
  `csi-spl-orc/src/bash/tests/spl-lane-issue.tst.sh`; the put, done keeping it,
  and a box binary without the flag: `lane-map.tst.sh`; the ask's topic:
  `spl-spawn-queue.tst.sh`; the hash as last source: `test-spawn-dry-run.sh` C52d.

### 3.13 The workspace a lane works for, in sight (SPL-4705)

The owner, verbatim (HUM-10, t1 `0ea86216`, msg `aa56f0b5`, 2026-11-03
12:02Z): "we must have the workspace attribute in the lanes listing for hte
spool-hub https://spool-hub.ai/monitoring/lanes".

The column existed (3.8), last. Two gaps kept it out of sight or wrong:

- **A live lane on a `dispatch-<topic8>` task.** A put stores a bare 8-hex
  short id as the full uuid (3.7), but a topic sent as the task id
  `dispatch-<topic8>` is stored as sent; `laneWorkspaces` reads full uuids
  only, so the row fell back to the operator workspace. The view now
  resolves such a topic as a queued ask's (`askTopic` -> `laneTopic`): the
  operator's topic first, else the one topic of another non-archived
  workspace, else none (two topics with that prefix: none, never a guess).
  The row's `topic_id` becomes that uuid; another workspace's title stays
  withheld (3.3), only its workspace name shows
  (`laneDispatchTopics`, `hub/lanes_queued.go`). Queued asks already
  resolved this way (C40). Measured on prd 2026-11-03
  (`lane-map.sh list --all --json`, n = 1179 rows): of the live rows 34
  have a full uuid, 227 none and 1 a `dispatch-<8 hex>-build` topic (not
  this form): no live row on prd was in this form that day; this closes
  the gap for a put that sends the task id.
- **The column stays last.** The brief for this message moved it after
  Box; the dispatch holder dropped that (msg `e7b7da32`): the owner's own
  words in 3.8 (msg `67c63b8d`, "as their last right most column") stand,
  and `aa56f0b5` says nothing on position.
- **A Workspace filter** (owner HUM-10, t1 `0ea86216`, poll `33a36dde`,
  msg `c50a260f`: "C — I want to filter the list by workspace"). A select
  in the filter row under the Workspace column, beside box, vendor, state
  and age: "All", then each workspace of the answer once, by name (the id
  when it has none), sorted by name; it matches the row's workspace id, so
  two workspaces of one name stay apart. It combines with the other
  filters and Clear filters resets it (`LANES_NO_FILTER.workspace`,
  `laneFilterChoices().workspace`, `filterLanes`). No new text key: it is
  labelled by the column's name, as the box select is.
  SPL-8706 (owner HUM-10, t1 `593d3c3c`, msg `4d0cb15d`: "must add all of
  the other workspaces in the drop down for the workspaces on the lanes"):
  the select offers "All", then every workspace of the viewer, not only
  the answer's: the answer's workspaces plus the viewer's memberships, the
  rows of the top-left workspace switcher (`tenantSwitchOptions` over the
  session claims, no hub call), each once by id (case ignored, a lane's
  spelling wins), by name, sorted by name
  (`laneFilterChoices(lanes, viewerWorkspaces).workspace`). A workspace
  with no lane is offered and filters to an empty sheet; a `?workspace=`
  pick of it is kept. The list is the viewer's own memberships, so it
  never names a workspace the viewer is not in.

Cases:

- **C58** a live lane and a queued ask on `dispatch-<8 hex of a csitea
  topic>`: the operator route names workspace csitea and its name, the
  topic's uuid, no title. **C59** the 8 hex starts a topic in two other
  workspaces: the operator workspace, no topic. (`hub/lanes_workspace_resolve_test.go`,
  memory and Postgres; red on master `3da4fa390`: the live lane names the
  operator workspace.)
- **C60** the Workspace filter: one workspace's lanes by id (a name
  matches nothing), combined with vendor; the choices once each, by name,
  sorted; the select is the last filter cell and the column stays last.
  (`tests/unit/monitoring-lanes-sort-filter.test.mjs` "the Workspace
  filter", red on master: 5 fail; `tests/e2e/monitoring-costs.test.mjs`
  `lanesSortFilter` on the mock fleet's two workspaces.)
  SPL-8706: a workspace of the viewer with no lane is offered, per caller
  only that caller's memberships (`tests/unit/monitoring-lanes-ws-choices.test.mjs`,
  red on origin/master `50d8c65ab`: 7 fail, 4 pass).

### 3.14 Every lane shows its prio, 3rd, and sorts by it (SPL-4727)

The owner, verbatim (HUM-10, t1 `0d0bc34c`, msg `136f2e49`): "also the
lanes must have their prio attributes in the lanes hilisting and it should
be possible to sort them by prio"; msg `c78812f2`: "the prio shoud be the
3rd attribute".

The rule (the dispatch holder's reading, the lane brief):

- **A lane's prio is the prio of its issue.** (3.39: its OWN issue only;
  the issues its topic links no longer count.) A lane lists several issues
  (its own key and every issue its topic links, 3.3; a spec 169 lane lists
  7 or more): it shows the highest among them, prio 1 the highest. The
  origin issue (3.12) is where the lane came from, not its work: it does
  not count. A key of another prefix has no issue the hub can read, so no
  prio. A lane with no issue, or with none that has a prio, shows a dash.
  A role seat (3.11) names no issue, so it shows a dash, as today.
- **The hub sends it, in the read it already makes.** `FleetLaneIssues`
  (`store/fleet_lane.go`, both drivers) returns each issue's status AND
  `priority` (rdb 0055: 1..5, 0 read as the default 5) from the same one
  query; both routes (`GET /v1/operator/fleet-lanes`, `GET /v1/view/lanes`)
  send `priority` on every issue and on the row (`lanePrio`,
  `hub/fleet_lanes_view.go`), omitted when none. One issue read per GET
  whatever the row count (C62).
- **The table.** The columns read Agent, Box, Prio, then the rest
  (`LANE_COLUMNS`); the filter row gets an empty cell under Prio. The cell
  is the number in the Issues sheet's colours, a dash for none; the name is
  the Issues sheet's word (`issues.field_priority`), so no new text key and
  no language review. The phone keeps the prio first on each card's first
  line (3.25).
- **The sort.** The name is the sheet's sort button (`cycleSort`,
  `sortLanes`, sort key `priority`): ascending = prio 1 first, descending =
  5 first, a lane with no prio last both ways, ties in the hub's order. No
  sort is still the hub's order (newest write first): the default is
  unchanged. The page keeps no stored sort choice today; the URL state of
  the sort is SPL-4729's, which carries this key like the others.
- **Not** a placement rule: the queue and the placer do not read it.

**Every lane has a prio (addendum 2026-11-28, SPL-6750).** The owner,
verbatim (HUM-10, t1 `af921177`), on the Lanes tab sorted by prio with 18
dashed rows, msg `29c7b493`: "why there are so many lanes without priority
?"; msg `0618e746`: "each lane MUST have a priority !!!"; msg `62051f1a`,
on the dashed rows: "set the priority 3 for each one of them"; msg
`0b61a92a`: "if they are the lanes which MUST run in order for the whole
spool-hub to oeprate than their priority must be 1". The dashes were 11
lanes whose every issue was archived (`FleetLaneIssues` reads no archived
issue) and the 6 role seats. This replaces the rule's dash sentences above
("A lane with no issue, or with none that has a prio, shows a dash. A role
seat ... shows a dash") and "omitted when none":

- the row's `priority` is never absent; `lanePrio`
  (`hub/fleet_lanes_view.go`), in this order:
  1. a **role seat** (3.11: c-001 the orchestrator, c-002 / c-003 the
     dispatchers, on every box; `RoleSeat` or `agentid.IsRoleSeat`) is
     **1**, whatever its issues: the seats the hub needs to operate;
  2. else the highest among its **live** issues: not archived (never
     read), not `done`, not `diss`;
  3. else **3**, the owner's default: every lane whose issues are all
     archived, done or diss, a lane with no issue, a key of another prefix
     only.
- **One prio per lane for the whole instance**, never per workspace. The
  owner, verbatim (HUM-10, t1 `af921177`, msg `767fa777`): "and the
  priority should be global for the WHOLE cloud instance , not a
  particular workspace !!!". A lane's issues for rule 2 are every live
  issue that links its topic, in any workspace, and its own key in the
  workspace of its lane row, whoever reads and whatever the row shows
  (`lanesInstancePrio`, `hub/fleet_lanes_view.go`). So a lane reads the
  same prio on both routes and in every workspace's view; another
  workspace's lane in the operator view, or an operator lane in a
  workspace's view, is no longer 3 for want of the reader's issues. The
  `issues` column keeps 3.3's rule (only the reader's workspace's issues
  are listed), so a row may show a prio from an issue it does not list.
- `priority_source` beside it on every row of both routes: `role`,
  `issue` or `owner_default`. No read per row: each GET makes the view's
  one issue read, then one per workspace for the prio (C62).
- The cell shows the number as before; with source `owner_default` its
  `title` says it is the owner's default 3 (key
  `monitoring.lanes.prio_owner_default`, every locale, checked with
  `do_spl_lang_review_gct`). A dash is left only for a hub before this
  addendum. The sort is unchanged; the queue and the placer still do not
  read it.

Cases:

- **C61** the operator route: a lane whose topic links prio 3 and 4 and
  whose own key is prio 1 sends `priority` 1 and each issue's prio; the
  same topic without the own key sends 3; no issue, or a key of another
  prefix only, sends 3 (addendum SPL-6750; it sent none before).
  **C61c** (SPL-6750) a role seat with a prio-5 issue sends 1 `role`; a
  lane whose one issue is diss and archived sends 3 `owner_default`; a
  lane with no issue sends 3 `owner_default`; a lane with a live prio-2
  issue and a done prio-1 one sends 2 `issue` (`hub/lanes_prio_test.go`
  `TestFleetLanesPrioNeverAbsent`, memory and Postgres; red on master
  ce035a6cc: 5, 0, 0 and 1, no source). **C61b** the workspace route sends the lane's
  instance-wide prio (C61d); with only w1's issues on the topic, w1's 2
  (`hub/lanes_prio_test.go`, memory and Postgres; red with the prio left
  out of `laneIssues`: every value 0.) **C61d** (msg `767fa777`) an operator lane on w1's topic, w1's
  prio-2 issue linking it and its own operator key at prio 4, sends 2
  `issue` on the operator route and on w1's; the same lane with no own key
  sends 2 on both; a lane whose own operator key is prio 1 sends 1 on
  both, its own key beating w1's topic issue (`TestLanesPrioInstanceWide`;
  red on `7d83cf863`, the prio read in the reader's workspace only: 4 and
  3 `owner_default` on the operator route; the own-key case red with the
  own key left out of the read: 2 on both routes).
- **C62** each GET of either route makes as many `FleetLaneIssues` calls
  for 12 lanes as for 2 (the view's one read, then one per workspace for
  the instance prio; a counting store over memory and Postgres). Red
  control: a planted per-row call counts 10 more for 12 lanes.
- **C63** the Prio column is 3rd, its cells read 2, 1, dash, dash on the
  mock fleet's `topics` answer; a name click sorts prio 1 first and no
  prio last, a second click descending, a third the hub order; no sideways
  page scroll, at 1440 and 390 px (`tests/e2e/monitoring-costs.test.mjs`
  `lanesPrioSort`; unit `monitoring-lanes-sort-filter.test.mjs` "the Prio
  column"; red on master: no column). The dashes are a pre-addendum hub's
  answer, kept as the WUI's fallback.
- **C155** (SPL-6750) on the mock fleet's `prio` answer every row shows a
  prio, 2, 1, 3, 3; the two rows from an issue carry no title, the two
  owner's defaults carry `data-priority-source="owner_default"` and the
  title, at 1440 and 390 px (`monitoring-costs.test.mjs`
  `lanesPrioOwnerDefault`; unit "keeps the prio's source"; red on master:
  no title).

### 3.15 The list's sort and filters, in its URL (SPL-4729)

The owner, verbatim (HUM-10, t1 `0a730c21`, msg `ea87c5c1`, 2026-11-03):
"the full state of the lanes listing must be shareable via a link - aka
once the lanes have been sorted and filtered - the same link should be
possible to be shared from the url to another person or" (the post ends
there).

The list's state, and where it lives:

| state | decides | where | URL parameter |
|---|---|---|---|
| sort column and direction (3.2, SPL-3887) | the row order | `sort` ref of the page | `sort=<column>&dir=asc\|desc`, a column of `LANE_COLUMNS` |
| box, vendor, state, workspace selects | which rows | `filters` of the page (`lanesDefaultFilters(currentWorkspace)`, SPL-7079: `state='live'`, `workspace=currentWorkspace`, rest empty) | `box=`, `vendor=`, `state=` (`state=all` for All), `workspace=` (the workspace id, or `workspace=all` for All) |
| age select | which rows | `filters.age` | `age=1h\|24h\|older` |
| text filter | which rows | `filters.text` | `text=`, as typed (spaces kept), at most 200 characters |
| the selected lane (3.9) | which row is marked | the route | `lane=<id@box>`, unchanged |
| the read: fleet or workspace route (3.6) | which lanes the hub sends | `lanesRead.own` | none: it is who the reader is, not a choice |
| the answer, its age, the stale marker | n/a | `view`, `fetchedAt` | none: live data |

How it behaves (`utils/monitoring-lanes-url.mjs`, the page's
`readUrl` / `writeUrl`; the Issues list's twin is SPL-4648):

- A sort or filter change replaces the address (`router.replace`), never
  adds a history entry, also while typing; a default (no sort = Prio
  ascending, State = Live, Workspace = current workspace, every other
  filter on All, no text) writes no parameter; clearing a preset filter to
  All writes `all` (`?state=all`, `?workspace=all`). Clear filters returns to
  this preset and drops the filter parameters, while the sort stays. The
  minute's refresh and a reload keep them. Every other parameter, `lane`
  among them, passes through.
- A value the page cannot use (a column it does not sort, a direction
  other than `asc`/`desc`, an age outside the three, a box or vendor that
  is not a plain id, a text over 200 characters) reads as not named: no
  error, the list shows, the address drops it.
- **Another person.** The first answer sets back to its default each box,
  vendor, state or workspace it does not offer (leaving a preset already at
  its default untouched), and the address drops it. A
  member (3.6) reads the workspace route, which sends no box: an
  operator's link with `box=` shows that member's lanes under the other
  filters, never a false empty list. The same holds for a workspace the
  reader does not see. A later refresh does not re-check, so a lane that
  ends mid-session leaves the filter as the reader set it.
- No new column, filter, text key or hub change.

Cases:

- **C64** a URL naming every parameter, as an operator admin at 1440 and
  390: the selects, the text and the sort mark show them, only the
  matching row lists, the address keeps every parameter; reload and
  Refresh keep it.
- **C65** a filter change, the third sort click and typing rewrite the
  address with no new history entry; Clear filters drops the filter
  parameters.
- **C66** bad values (`sort=zzz&dir=up&age=2h&box=<x>&vendor=nope&workspace=w9&state=gone`)
  beside `lane=c-085@box-a`: every lane lists, no page error, the address
  keeps `lane` only and c-085 is selected; `lane=` with `box=` and a sort
  selects that lane in the filtered list.
- **C67** `box=box-a&vendor=claude&workspace=mock&sort=agent&dir=asc`
  opened by a workspace admin (the workspace route, no box): c-085 lists,
  the box select is All, the address keeps the rest.

(`tests/e2e/monitoring-lanes-url.test.mjs` on the mock bundle, 32 checks;
`tests/unit/monitoring-lanes-url.test.mjs`. Red control: a bundle whose
reader drops `?vendor=` and skips the offered check fails C64 and C67.)

### 3.16 Refresh and Clear filters on the tabs' row (SPL-4730)

The owner, verbatim (HUM-10, t1 `3238db2c`, msg `2dd25d62`, 2026-11-03):
"the refresh and clear filters buttons shoud be on the ame row as the tabs
, but on the right side", with a screenshot of `/monitoring/lanes` on a
wide screen where `Refresh`, `Updated 25 s ago` and `Clear filters` had a
row of their own under the tabs.

Read by the dispatch holder as: those controls move up to the tabs' row,
right-aligned, on Lanes and on the other tabs with this Refresh (Topics,
Tokens), so the tabs do not differ.

- **Where they go.** Into the header row's slot `#monitoring-head-actions`
  (`pages/monitoring.vue`, SPL-3250), after the tab bar and before the end
  close X, by a client-only `<Teleport defer>`, as Events' Clear log. Lanes
  and Topics: Refresh, its age, Clear filters. Tokens: Refresh and its age.
  The data-test names, the behaviour and when each is enabled or shown do
  not change; leaving the tab unmounts them with it.
- **What stays above the table.** Lanes and Topics: the red "Data stale"
  badge and "shown n of total", in `.ln-head` / `.tp-head`, which renders
  only while one of them shows, so no empty row is left. Tokens: the window
  pick and the red badge stay in `.tk-head`.
- **Phone.** The header dissolves on a section page (`display: contents`,
  the tab bar its own row with its bottom line); the slot and the bar then
  share that row, the bar scrolling inside itself as before and the slot at
  its right end. Refresh and Clear filters become 44 x 44 icon buttons
  whose words stay their accessible name, and the open tab is scrolled
  into the bar (whole pixels, so the last tab may overrun by < 1 px).
- Not moved: Events' Clear log is already in the slot (desktop) and at the
  bottom on a phone (SPL-2093); no other tab has a control of this shape.

Cases:

- **C68** Lanes, Topics, Tokens at 1440, 390 and 320 px: each control is in
  `#monitoring-head-actions`; its vertical middle lies in the tab bar's
  box; the controls start right of the bar and end at the row's right side
  (the header's content edge, or the close X after them); no page scroll;
  on a touch screen each button is >= 44 px tall. Red control (the three
  pages from master `53846f26e`): 90/135, the controls under the tabs.
- **C69** Refresh reads again (the age back to 0..2 s); Clear filters is
  disabled with no filter, a box filter enables it, a click brings every
  row back. Moving to the next tab leaves none of the controls behind.
- **C70** the states without a list: an empty answer (Refresh and the age,
  no Clear filters, no `.ln-head` row), forbidden (the sentence and Refresh
  only), first load (Refresh before the answer, the age only with it).
  (`tests/e2e/monitoring-head-actions-row.test.mjs` for C68-C70.)

### 3.17 A workspace's own boxes show their lanes (SPL-4778)

The owner (HUM-10, t1 `dc2d6c40`, 2026-11-04), with the workspace and the
box owner's name replaced by placeholders: "why the lanes in the <W> do not
show the newest added box on the <FirstName>'s mac" / "the whole <W>
workspace is not visible in the lanes"; on the poll that followed, "A — Yes,
an agent is working there".

Measured on master `af48d0fcb` (code), and on prd by the dispatch holder
(`do_spl_db_query`, 2026-11-04 09:2x-09:4xZ, n = 1 read each):

- A put (`spool lane`, lane_op put) is stored in the tenant of the writing
  box's verified pin (`hub/box_lane.go:126-143`, `x.tenant`). Any pinned
  box may put, a box joined to a workspace (spec 108) too. Only the
  fleet's spawn tooling calls it (`_spawn_lane_put`); a joined box running
  only `spool hub-run` never does: prd held no `fleet_lanes` row written by
  the joined box.
- Both views read the operator workspace's rows only:
  `activeFleetLanes(ctx, op, ...)` in 3.3 and in 3.6. A workspace's own
  rows were read by nobody.
- The joined box's `spool hub-run` announces its agent: prd `roster`
  (W, the joined box) held `c-001`, `running` NULL (a client too
  old to report it). The same workspace's roster also holds the fleet
  boxes' agents (their desks are pinned there: `c-001`, `c-002`, ... on
  the fleet boxes, running true).

The design (`hub/workspace_own_lanes.go`), on `GET /v1/view/lanes` in a
workspace W other than the operator's:

- **W's own box** = a box pinned in W that is not also pinned in the
  operator workspace. The fleet's boxes are pinned in many workspaces;
  their lanes stay the operator's (3.6: on W's topics only, without the
  box).
- **W's own lanes**: W's `fleet_lanes` rows written by an own box, by 3.3's
  active rule, read in W's own scope. Each row keeps its box (W's own), W's
  topic title when the caller may open it (else none, as 3.3), and its own
  issue key (a W issue, read in W).
- **Announced agents**: each roster agent of W's online own boxes
  (`boxOnlineLocked`, the presence stamp) whose box does not report it as
  not running (true, or unreported = NULL), with a lane id
  (`^[acgmoqu]-[0-9]{3}$`) and no own lane row of the same
  `<agent>@<box>`. It shows as live with its box, vendor and workspace, no
  topic, scope or issue (the roster carries none), and `updated_at` = the
  box's last presence stamp.
- **Keyed by `<agent>@<box>`**, never by the id alone: W's own `c-001` and
  the fleet's `c-001` on a W topic are two rows.
- The order: the operator's lanes on W's topics, W's own lanes (newest
  write first), the announced agents (box, then agent), the queued asks.
- Isolation: nothing of another workspace is read; the operator
  workspace's own route (3.6 in the operator workspace) is unchanged.
- **The operator view** (3.3, `GET /v1/operator/fleet-lanes`; owner
  HUM-10 on the choice, read as A by the dispatch holder: "it must be seen
  too .. as part of the cluster") lists, after the operator's lanes, every
  other non-archived workspace's own lanes and announced agents, by the
  rules above, each named by its workspace. 3.3's rule for another
  workspace's topic holds: its id as text, no title, no issue and no origin
  issue, and no scope either (that workspace's own text; dispatch holder's
  ruling on R7 W1). An announced agent shows once: a box pinned in two
  workspaces announces it in each, and a lane row of it in any workspace
  stands for it (R7 N1); each workspace's own view still lists its own.
  The token burn and the operator's pins are read once per call;
  per workspace one `fleet_lanes` read, one roster read and the topic and
  issue resolution of its lanes (3.11; 19 workspaces
  on prd). This widens 3.3's "One tenant only" for these rows alone. The
  operator's Agents and Boxes tabs still read the session's workspace
  (`GET /v1/view/roster`); their cross-workspace view is another lane.

A topic or scope for a joined box's lane needs a put on that box:
`spool lane --fleet main --agent <ID> --box <box> --scope "<one line>"
--topic <uuid> --state live`, renewed within 60 min (3.3's active rule;
such a box pushes no token burn), `--state done` at the end.

Cases (`hub/workspace_own_lanes_test.go`, memory and Postgres):

- **C71** W's admin reads the operator's lane on its topic (no box) and
  its own box's lanes (with the box, its title on a W topic, without a
  topic too). **C72** an own row naming another workspace's topic shows no
  title and no text of it. **C73** a done row and a row written 3 h ago:
  absent. **C74** w2's admin, the operator admin on this route and the
  operator workspace's admin on this route do not show W's own lanes or
  box. **C79** the operator view lists W's own lanes, named by W, the topic
  id as text, no W title, scope, text or issue.
- **C75** the joined box's announced `c-001` and the fleet's `c-001` are
  two rows; an agent with a lane row shows once; an unreported agent
  shows. **C76** an agent reported not running: absent. **C77** an
  announced agent of an offline own box: absent. **C78** the agents of a
  fleet box pinned in W: absent, its box id never in W's answer. **C80**
  the operator view holds the fleet's `c-001` and the joined box's `c-001`
  as two rows of W, never C76-C78's agents. **C81** a box pinned in w1
  and w2 announcing `c-709` and `c-711` in both, `c-711` with a w2 lane
  row: the operator view lists each once; w1's own view lists both.
- Red controls: C71 on master `af48d0fcb` (W's admin read `[c-501]`
  only); C75 with `rosterLanes` returning none (the joined box's `c-001`
  and the unreported `c-707` absent); C79 and C80 on the tree before the
  operator part (the operator view read W's own lanes as `[]`); C79's
  scope and C81 on `451145f8f` (the operator rows carried "scope of
  c-701".."c-703"; `c-709` and `c-711` twice each).

### 3.18 Every workspace's own boxes and agents, in the operator's Agents and Boxes (SPL-4786)

The owner, verbatim (HUM-10, a customer workspace, topic `d60646d9`): "but why the newly
registered agent cannot be seen" (msg `34c50576`), "it must be seen too ..
as part of the cluster" (msg `0443824f`), "ok, fix this bug" (msg
`4103e959`); t1 `dc2d6c40` the same for Lanes. A box pinned only in a
customer workspace (a Mac with `c-001`) was in no list of
the operator workspace: Agents and Boxes read `GET /v1/view/roster`, the
session's workspace only. The Lanes part is SPL-4778's.

- **The hub route.** `GET /v1/operator/fleet-roster`
  (`internal/hub/operator_roster_view.go`), behind the fleet-lanes doors
  (the operator workspace's admin or the operator service account; 403 for
  anyone else). It reads every non-archived workspace other than the
  operator one in its own tenant scope (`ViewBoxes`), leaves out a box
  locked to someone in that workspace, and answers
  `{boxes: [{workspace, workspace_name, box_id, revoked, last_hello_at,
  online, agents, agent_presence}], also_seated: {<box_id>: [{workspace,
  workspace_name}]}}`. A row carries no key, no host facts and no topic,
  issue or message of its workspace.
- **One row per box** (dispatch c-002, msg `a3d9b5c9`). A box the
  operator workspace has (pinned there, or a fleet desk box, spec 158) is
  no row of another workspace: it stays in the operator's own list, and
  `also_seated` names the workspaces it is also seated in. Only a box
  pinned in a customer workspace and not in the operator one is a row,
  under that workspace. Agents follow their box: `c-001@sat` and
  `c-001@<customer-box>` are two rows, `c-001@sat` once.

Cases (`internal/hub/operator_roster_view_test.go`, memory and Postgres):

- **C82** a customer-only box is one row under its workspace, named, with
  its agent and presence and no key or facts; the operator's box also
  seated there is no customer row and is in `also_seated`. Red controls:
  the loop limited to the operator workspace (the customer box absent);
  the own-box skip dropped (the shared box a customer row).
- **C83** an archived workspace's box and a locked box are absent. Red
  controls: the archived skip dropped; the lock filter dropped.
- **C84** a developer of the operator workspace and an admin of another
  one read 403.

The WUI (`stores/fleet-roster.ts`, `utils/fleet-roster.mjs`), read once
per page load and only for a reader `/v1/view/me` may name the operator
admin; a 403 or a hub without the route shows nothing more:

- **Agents.** After the workspace's own agents, one group per other
  workspace ("Workspace: <name>", its count), each row `id@box` with
  `data-workspace`. Its card is `/monitoring/agents/<id@box>?ws=<id>`.
- **The foreign card.** Kind, workspace, box (no link: the box card is
  this workspace's), online / not running / offline, last hello, and the
  line "This agent runs in the workspace <name>. Its lanes, topics and
  messages stay in that workspace." No tabs, no Message. A `ws` the
  roster does not hold shows one line, never an error.
- **Boxes.** An own box seated in other workspaces carries "Also seated in
  <n> other workspace(s)", their names on hover. After the own groups,
  one group per other workspace, each box with its agents (no card). The
  filter also matches the workspace's name or id; the count holds both.
- New text: `agents.workspace_group`, `agents.workspace`,
  `agents.foreign_note`, `agents.foreign_missing`, `boxes.also_seated`, in
  every locale, reviewed by agy before it lands (the language rule).

Cases (`tests/e2e/monitoring-boxes-align.test.mjs` on the mock bundle,
`tests/unit/fleet-roster.test.mjs`):

- **C85** Agents: `CLE-07@box-a` and `CLE-07@mac-01` are two rows, the
  second under Customer Space; Boxes: `mac-01` once under it, `box-a` once
  with its also-seated line; the filter `customer` leaves `mac-01`. Red
  control: the three pages from master (no foreign row).
- **C86** the foreign card names its workspace, has no tabs and no
  Message, and the list keeps its row selected; an unknown `ws` shows one
  line.
- **C87** a non-operator sees no other workspace; no page errors.

### 3.19 Every id in a lane row renders as a link (SPL-4798)

The owner, verbatim (HUM-10, t1 `0c2d08a2`, 2026-11-04): "there are still
lanes created without a proper link to their discusions" (msg `e7009f10`,
a screenshot of Monitoring -> Topics: the discussions of the other
workspaces shown as bare
uuids), and "whenever an agent adds those , there should be some kind of
mechanical code base trigger which conerts those ( or a renderer on the
page ) , which continas those to links" (msg `ea369ab0`). Placed by the
dispatch holder as lane (b) of three (c-001 `b06ce20d`): (a) the writers
and the 15-min check, (c) the NOT NULL migration that writes `unknown` into
old rows, (b) this renderer.

- **One renderer.** Lanes and Topics hand each id to
  `utils/note-links.mjs` `noteLinkHref`, the WUI's renderer of `type:id`
  objects (how-to-post.md rule 11), through
  `composables/useLaneLinks.ts`. The row gives the typed ref
  (`utils/monitoring-lanes.mjs` `laneTopicRef`, `laneIssueRef`); the page
  builds no host itself.
- **Discussion.** A topic uuid opens `/t/<uuid>` on the host of the
  workspace the hub placed the lane in (3.8, `workspace`): another
  workspace's topic now links on its own host, where that page's own access
  check applies; this replaces 3.3's and 3.17's "its id as text" for the id
  (owner HUM-10, t1 `0c2d08a2`, msg `ea369ab0`). The title, scope and issue
  of another workspace stay hidden. `dispatch-<topic8>` (a spool task, stored as sent, C7b)
  opens `/t/dispatch-<topic8>` on the page's workspace; `noteLinkPath`
  accepts that one task form beside a uuid. The link text is the title,
  else the id.
- **Issue.** A key the hub sent a status for is the page's workspace's and
  opens there. A key with none is another prefix: it opens in the lane's
  workspace when that is not the page's (e.g. `DVN-3` on a w2
  lane), else it stays text.
- **Text, never a guess.** `unknown` (lane (c)'s value), an 8-hex short id,
  a uuid the hub found in no workspace (no title, the page's own workspace)
  and any id whose workspace has no known host (tenant hosts off: every
  workspace but the page's) stay plain text.
- **Trigger: render time, not the row write.** Every row already written,
  by any writer and before lane (c) ran, links the same way; the host comes
  from the env when the page renders (`siteUrl`, the apex tenant), so no row
  stores an address that a host change would break. Lane (a) checks that
  each row names an id; this section only shows it.

Cases:

- **C88** unit (`tests/unit/monitoring-lane-links.test.mjs`): a w2
  topic uuid read on the spool-hub page links
  `https://w2.<site>/t/<uuid>`; the apex tenant's on the apex;
  `dispatch-0c2d08a2` links `/t/dispatch-0c2d08a2` on the page's
  workspace; `SPL-4791` (wip) on the page's workspace, `DVN-3` (no status)
  on the lane's. Controls: `unknown`, a short id, an untitled uuid of the
  page's workspace, and tenant hosts off for another workspace stay text;
  both pages call `laneTopicRef` / `laneIssueRef` and no longer
  `laneTopicPath` / `laneIssuePath` (red on master).
- **C89** e2e on the mock bundle (`tests/e2e/monitoring-lane-id-links.test.mjs`,
  mock `spool.mock.fleet_lanes=links`), 1440 and 390 px, Lanes and Topics:
  `dispatch-5e7b15c9` links the task, `SPL-4791` its issue; controls:
  `DVN-3` of the page's own workspace and `unknown` stay text. Red control:
  the pages from master print the task as text.

### 3.20 No new lane without its discussion and its issue; a 15-minute check (SPL-4797)

The owner's words, verbatim (HUM-10, t1 `0c2d08a2`): "there are still lanes
created without a proper link to their discusions" (msg `e7009f10`), "the
links must be enforced , by even some kind of dispatcher , cron scheduled
work to check them" (msg `08ac07da`), "for the already nulls , do not use
resources to search what they were related to -, use the unknown string"
(msg `937e89a4`). The standing rule (t1 `f94e07bf`, msg `33f8eecb`): "each
lane must have at least 1 link to an issue WHAT It is doing and at least 1
link to a discusion from where did it originated".

Measured on prd 2026-11-04 ~13:30Z, tree `022055fe6`, n = 1 read:
`ENV=prd SQL="select agent_id, agent_box, topic, issue_key, ... from
fleet_lanes where state='live'" ./run -a do_spl_db_query` (csi-spl-orc) ->
182 live rows, 147 with no topic, 144 with no issue, 135 with neither; all
but 13 of the 147 are rows of October lanes never marked done. The rows of
lanes placed on 2026-11-04 with no topic, each brief read in
`/var/spool-hub/dispatch/briefs/`:

| lane | what the brief names | why the row has no topic |
|---|---|---|
| c-089 | `topic ebb24c8d-b371-50bc-...`, a customer workspace's topic | the hub took the version-5 uuid for a relay hash and stored nothing (fixed below) |
| c-850, c-927 (other box) | only the task `dispatch-s169-rows` | no discussion named: refused from now on |
| c-084, c-092 | only the task `820ea59e-79ef-588b-...`, a relay hash of a name (t1, no channel) | no discussion named: refused from now on |
| a-924 (other box) | no task, no topic | no discussion named: refused from now on |
| c-001, c-002, c-003 (both boxes), g-00N | role seats | by design (below) |

What changes:

- **The hub keeps another workspace's topic.** A put whose topic is a
  version-5 uuid that is no relay hash of the tenant's `dispatch-<topic8>`
  stores it when it is a topic of another non-archived workspace
  (`laneTopicIsElsewhere`, `internal/hub/box_lane.go`; operator workspace
  only, as `laneTopicElsewhere`). a customer workspace's topic ids can be version 5.
- **The placer refuses a lane with no discussion or no issue**
  (`spl_spawn_place_no_links`, `spl-spawn-place.func.sh`): no discussion = the
  ask's topic is neither a hub uuid nor `dispatch-<topic8>`, the ask has no
  `discussion` and the brief names none (`li_discussion_from_brief`,
  `lane-issue.inc.sh`: a `Discussion:` line wherever it is, words before its
  uuid allowed, then `Topic:` / `topic <id>` / `Discussion:` / `/t/<id>`,
  else a `dispatch-<topic8>` task. A version-5 uuid counts only on a
  `Discussion:` line (a customer workspace's topic can be one), unless the
  word before it is `task`; there and on `Topic:` and `/t/` it is skipped, a relay task's hash (SPL-5099: a reviewer brief's `Topic: <author task>` beat its
  `Discussion:` line and blanked the row at every rotation); no issue = no `Issue:` key and no
  `Epic:` + `Spec:` pair the placer files one under. The row goes to the
  holder as a SPAWN QUEUE blocker naming the line to add; nothing launches.
- **What the placer accepts is what the row gets** (R7 c-343 W1). The
  spawn's row reader (`_spawn_lane_topic`, `spawn-core.inc.sh`) calls
  `li_discussion_from_brief` first, so the two cannot drift (before, a
  `Discussion: <id>` or `**Topic:** <id>` brief passed the placer and the row
  stored no topic). An ask that passes on its `discussion` (a full uuid or its
  8 hex) launches with that as `SPAWN_LANE_TOPIC` when its topic names none.
- **Role seats** (001-003 of any vendor, or a row the role rotation wrote,
  scope `role <id> (rotation ...)`): their defined value is the hub's
  `role_seat` mark (3.11), which the pages show as "role seat" in both cells.
  They get no topic and no issue key; the check below leaves them out.
- **`unknown`** is the value lane (c) writes into the old empty rows, without
  a search. The pages show it as plain text: a non-uuid topic is never a
  link (`laneTopicPath`) and a non-empty one is never "No discussion"; an
  issue key with no status is never a link (`laneIssuePath`). The check
  counts `unknown` as a value.
- **The 15-minute check** `cd csi-spl-orc && DELIVER=1 ./run -a
  do_spl_lane_links_check` lists every live lane row (role seats, legacy ids
  and rows older than `LINKS_CHECK_MAX_AGE_H`, default 24 h, aside) with no
  topic or no issue, one line each, and sends them in one note to the
  dispatch lease holder on task `lane-links-check`; it fills nothing and
  searches nothing. The same list is sent again only after
  `LINKS_CHECK_RESEND_MIN` (120); a lease on another machine sends from
  there. `unanswered-sweep-cron.sh` (the minute cron of
  `do_spl_unanswered_sweep`) runs it every `LINKS_CHECK_EVERY_MIN` (15).

Not built here: the Topics tab shows another workspace's topic as its bare
uuid with no channel. Its title and channel are filled in
`internal/hub/fleet_lanes_view.go`, which deliberately sends no other
workspace's title to the operator (case C58, SPL-4705); showing it is a
change of that rule, left to the dispatch holder (that file is lane
SPL-4778's). The link is lane (b)'s renderer.

Cases:

- **C90** a put of another workspace's version-5 topic uuid stores it;
  **C91** its `dispatch-<topic8>` 8 hex resolves to it; **C92** a version-5
  uuid that is no topic anywhere stores nothing.
  (`hub/lanes_topic_elsewhere_test.go`; RED on `022055fe6`: C90 stored "")
- **C93** a row whose ask topic is `dispatch-s169-rows` and whose brief names
  no discussion is handed to the holder, nothing launched (control: the same
  brief on `dispatch-<topic8>` launches); **C94** a brief with no `Issue:` key
  and no `Epic:`/`Spec:` pair is handed off with "no issue".
  (`csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh` case 16c)
- **C97** a brief naming `Discussion: <uuid>` or `**Topic:** <uuid>` passes the
  placer and `_spawn_lane_topic` reads that uuid; an ask on
  `dispatch-s169-rows` whose `discussion` is set launches with
  `SPAWN_LANE_TOPIC=<discussion>`. (case 16d; RED on `76d88cb1c`: row=[] for
  both briefs, SPAWN_LANE_TOPIC unset)
- **C95** the check names the gaps and leaves out role seats, legacy ids,
  done, complete, `unknown` and day-old rows; DELIVER=1 sends one note to the
  holder, not again within the resend window; the minute cron runs it once
  per 15 min. (`csi-spl-orc/src/bash/tests/lane-links-check.tst.sh`)
- **C96** `unknown` is no link and keeps its own Topics row, apart from "No
  discussion". (`csi-spl-wui/tests/unit/monitoring-lanes-unknown.test.mjs`)

### 3.21 The lanes table holds no lane without its discussion and its issue (SPL-4799)

The owner's words, verbatim (HUM-10, t1 `0c2d08a2`, 2026-11-04): "and the
tble of the lanes must not accept nulls , for neither discussions nor
issues" (msg `80bee509`) and "for the already nulls , do not use resources
to search what they were related to -, use the unknown string" (msg
`937e89a4`). Lane (c) of the three this ask was split into; (a) is 3.20,
(b) is 3.19.

Measured on prd 2026-11-04 16:36Z, n = 1 read, read-only:
`ENV=prd SQL="select count(*), count(*) filter (where topic is null), ...
from fleet_lanes" ./run -a do_spl_db_query` (csi-spl-orc) -> 1035 rows,
0 NULL in either column, `topic = ''` 533, `issue_key = ''` 151, live rows
with either empty 155. Both columns were `NOT NULL` already (rdb 0096,
0221); the empty string, their `DEFAULT ''`, was the "null" the owner saw.

What changes:

- **rdb 0264** (`0264_fleet_lanes_topic_issue_required.sql`, forward-only,
  idempotent) writes the literal `unknown` into every empty (or NULL)
  `topic` and `issue_key`, with no search; drops both `DEFAULT ''`, so an
  insert that names neither fails on `NOT NULL`; adds `CHECK (topic <> '')`;
  and replaces 0221's `issue_key` CHECK (`''` or a key) with "`unknown` or
  a key". The old CHECK is dropped first: it refuses the `unknown` the
  UPDATE writes. `origin_issue` (0253) stays optional. It applies with the
  normal hub deploy (`spool migrate`).
- **The store refuses** a put of a lane with no topic or no issue key,
  `store.ErrLaneUnlinked`, on both drivers (`laneLinked`,
  `internal/store/fleet_lane.go`). The hub answers it `400 bad_frame` with
  the field that is missing, or "topic X names no single discussion" when
  the sent topic resolved to none (`internal/hub/box_lane.go`).
  `lane-map.sh put` runs in the background of a spawn, so a refused put
  never stops a spawn; lane (a)'s placer refuses such a lane first.
- **The spawner is told** (R7 c-198 W2): every spawn path, not only the
  placer's, reaches `_spawn_lane_put` (`spawn-core.inc.sh`). A lane whose
  put would carry no topic or no issue prints `WARN: LANE ROW REFUSED:
  <id> has no discussion (topic) [and] no issue` on the spawner's stderr
  (dry runs too) and appends it to `<SPOOL_ROOT>/<id>/lane-unlinked.log`,
  because the put's own answer goes only to the background `lane.log` and
  the lane would be missing from `lane-map --check` unseen. It never sends
  `unknown` for a lane: that would dodge the owner's rule. Rows that are no
  lane (below) are not named.
- **The enqueue resolves the discussion** (SPL-9039): a placed brief
  whose `Topic:` was a spool task uuid (version 5) ran unmapped, its put
  refused "names no single discussion" in the background (c-370 SPL-8956,
  c-372 SPL-8957, 2026-12-22). When a `SPAWN_PLACE` brief names a
  `Discussion:` or `Topic:` id, `do_spl_spawn_enqueue`
  (`spl_spawn_q_enqueue_discussion`, `spl-spawn-enqueue.func.sh`) takes the
  first the hub's lane put would take, of: those lines, `ASK_DISCUSSION`,
  the discussions linked to the brief's `Issue:` key (the default one left
  out). A full uuid of another version is taken as the hub takes it; a
  version-5 uuid or 8 hex is read through the hub's lane-topic resolve (the
  archive read's `.topic`, as the lane put's `laneTopic`). It is written as
  the brief's first `Discussion:` line, where the spawn's lane write reads
  it (`li_discussion_named_in_brief`). None: ONE `FATAL` line naming the
  brief and the line, nothing queued; a read the hub did not answer: one
  `WARN`, then refused unless another discussion is named (3.43). A brief
  that names none keeps the links check of 3.20, then 3.43's. Tests: `csi-spl-orc/src/bash/tests/spl-spawn-queue.tst.sh`, the
  SPL-9039 cases.
- **`unknown` is a value**, not a gap: an old row's done write carries it,
  and the issue-discussion fill of 3.12 (`laneTopicsFromIssues`) treats it
  like none.
- **Rows that are no lane** store `unknown` for a missing link, never a
  refusal: a box's own load row (`BOX-<n>`), a role seat (001..003 of any
  vendor) and a row the role rotation wrote (scope `role <id> (rotation
  ...)`, `store.LaneRoleScope`, the same rule as 3.20's).

Cases:

- **C98** a lane put with no topic, with no issue key, or with neither
  (`c-004`, and `c-005` whose scope merely starts with "role ") is refused
  with `ErrLaneUnlinked`; a linked put is stored; an `unknown` row takes
  its done write. **C99** `BOX-0`, `c-001`, `g-002`, `CLE-003` and a
  `role c-462 (rotation ...)` row with no links store `unknown` in both.
  Memory and Postgres (`store/fleet_lane_test.go`,
  `TestFleetLaneLinksRequired`).
- **C100** on the table as 0221 left it, three inserts are stored: one
  naming neither column, one with `topic = ''`, one with `issue_key = ''`.
  After 0264 each empty column of the three reads `unknown` and the
  others keep their value (n = 3); the same three inserts are refused
  (`23502` NOT NULL; `23514` `fleet_lanes_topic_set_check`; `23514`
  `fleet_lanes_issue_key_check`); a second apply runs without error and a
  linked insert is still stored
  (`store/fleet_lanes_required_migrate_test.go`, Postgres only). Two more
  inserts pin each `DROP DEFAULT` alone (R7 c-198 N1): one naming only
  `issue_key`, one naming only `topic`, each refused `23502` after 0264,
  and its missing column reads `unknown`. Red control: either `DROP
  DEFAULT` taken out, its insert gets `23514` instead (n = 1 each).
- **C101** a dry-run spawn with a topic and an issue prints no `LANE ROW
  REFUSED`; with no issue, no topic, or neither, it prints the line naming
  what is missing; `SPAWN_LANE_TOPIC` + `SPAWN_ISSUE` silence it; a role
  seat (`c-002`) and a `role c-462 (rotation ...)` scope are not named, a
  scope that merely starts with "role " is
  (`spawn-agents/tests/test-spawn-lane-unlinked.sh`, n = 8). Red control:
  the call taken out, the 4 refused cases fail.
- Red controls: C98 before this change, the refused puts were stored
  (n = 3 per driver); C99's role-rotation row with the scope rule taken out
  (refused, `ErrLaneUnlinked`); C100 with 0221's CHECK still in place (the
  UPDATE failed on the first empty `issue_key`).

### 3.22 The Queue tab: requests and plans, priority, drag, resources, and why it slows (SPL-4940)

Design only. Nothing here is built; every "today" below is what was read.

#### 3.22.1 The owner's words, verbatim

| topic, msg | time (UTC) | text |
|---|---|---|
| t1 `c1400bbb`, `973a1643` | 2026-11-06 19:12:26 | "we need a way to visualize them , aka this whole pipeline and how do they turn into lanes .." |
| t1 `c1400bbb`, `5cbb2061` | 2026-11-06 19:13:36 | "or does it have it's now attributes - aka it needs to be a separate tab - the aim is to be able the change the priority on what things will go into the pipeline and become lanes" |
| t1 `c1400bbb`, `3270dbae` (form `cbf26da2`) | 2026-11-06 19:17:51 | "Answer 1: A — A separate Queue tab next to Lanes (recommended) Answer 2: B — Requests and plans together from the start Answer 3: B — Also drag a request to an exact position" |
| t1 `906c1b28`, `fdff1189` | 2026-11-06 23:50:25 | "the priority of the lanes and the future plans and request must be setable via the ui" |
| t1 `906c1b28`, `9543b6cb` | 2026-11-06 23:50:50 | "and lower priority would mean using more resources - aka more resource allocation for the lanes" |
| t1 `906c1b28`, `f4f10fd4` | 2026-11-06 23:51:03 | "even if that would require spawning new agents for subtasks" |
| t1 `c1400bbb`, `3ced3a4f` | 2026-11-07 00:07:39 | "put this one ahead of the queue" |
| t1 `c1400bbb`, `469bc55e` | 2026-11-07 00:08:07 | "I want to be able to see thtat queue and why things are getting slower and slower every day" |

The brief also quotes t1 `6a7d0160`, msg `c2d9f809`: "plans queue". Not
confirmed: on prd `messages` holds no row with that msg prefix and no owner row
on that topic prefix (2026-11-07 00:3xZ, n = 1 read each, 0 rows), so these
words are second-hand.

**Should this split?** Yes, in the build, not in the design: four tracks land
apart. The placer rule (Q1) is one function and fixes a bug the owner already
hit, so it goes first. Requests and drag (Q2-Q6), plans (Q7-Q8), resources (Q9)
and the throughput view (Q10-Q11) do not wait for each other, except where
3.22.11 says so.

#### 3.22.2 What was read

Code on origin/master `fe0455e48`. Every prd count: `ENV=prd SQL="..."
./run -a do_spl_db_query` (csi-spl-orc), read-only, 2026-11-07 00:17-00:40Z,
n = 1 read each. The brief's second-hand claims, re-checked:

| claim (c-002, 19:13Z) | read | verdict |
|---|---|---|
| 129 queued rows | `count(*) filter (where state='queued')` -> 123 at 00:17Z, 120 at about 00:30Z | the table moves; re-read before quoting |
| order is priority, class, time in line | `askPositions`, `store/fleet_ask.go:293` | yes |
| a request's priority is its discussion's, else 3 | `askPrio`, `store/fleet_ask.go:253`; `TopicPriorityDefault = 3`, `store/topic_priority.go`. The comments in rdb 0214 and 0241 still say "no row = 5" | yes; the two comments are stale |
| plans are not in that table | `fleet_asks` has 37 columns, no plan row kind; no table named `%plan%` but `hours_plan` | yes |
| no per-request position | no such column among the 37; the position is computed on read | yes |

More facts the design rests on:

- **Most queued rows cannot carry a priority.** Of 122 queued at 00:2xZ, 93
  have `discussion` NULL: 89 name a topic that is not `dispatch-<topic8>`
  (`spawn-share` 15, the rest other tasks) and 4 are `dispatch-<topic8>` that
  resolved to no topic. `askDiscussion` (`hub/box_ask.go:292`) looks only in the
  ask's own workspace, and `askListPriorities`
  (`store/fleet_ask_postgres.go:172`) reads only that workspace's
  `topic_priorities`. Whether those 4 are other workspaces' topics: not checked.
- **Every priority set in t1 is the owner's.** `select set_by, priority,
  count(*) from topic_priorities where tenant_id='t1'` -> HUM-10 on all 48 rows
  (13 at 1, 16 at 2, 15 at 4, 4 at 5). Agents have no door to it (the PUT takes
  a member session, `hub/topic_priority.go`).
- **The band pick ranks queue position last.** `spl-spawn-place.func.sh:366`:
  `sort_by(._t, -._s, ._o, .position)`; only a `ci` or flagged head skips it
  (`spl_spawn_place_band`, :349). So a priority 1 row is not safe at position 1.
- **The feature issue, read in the placer log** (`cron.out` on the holder's box,
  lines 67945-67950). This lane's ask `369f326d` got priority 1 at 00:07:22
  (`topic_priorities`). The next pick read "band pick: ask 881adc37 (bug at 37%,
  queue position 2)": a bug row still under its band beat position 1, whose
  feature class sorts with `_s` 0. `881adc37` was placed at 00:13:30. The next
  pick read "band pick: ask 369f326d (feature at 47%, queue position 1)", placed
  00:16:51. c-002 set the bypass flag at 00:15:05, but that line is the path
  only an unflagged head takes, so the flag did not decide that pick: bug had
  gone OVER (41%) once `881adc37` was placed. The row got through on the
  arithmetic.
- **The band pick reaches far down.** The same log, one pick earlier: "band pick:
  ask 892699a7 (feature at 46%, queue position 117)", placed 00:08:32.
- **The hub never hears why a row waits.** The placer's hold reason goes to
  `<asks dir>/.place.wait` on its own box (`spl_spawn_place_wait`, :1093), and
  the placer sends the hub no reason (`grep -nE 'ASK_REASON|--reason'
  spl-spawn-place.func.sh` -> 0). The Lanes table's `wait` is the ask's own
  reason field (`hub/lanes_queued.go:62`), so a held row reads "waiting for room"
  whatever holds it.
- **The placer log has no time on its lines**, so a hold cannot be counted per
  day from it. Over its last 14,000 lines, per row per tick, so not comparable
  with each other: agy out of quota 5309, pinned to a box past its overflow or
  cordoned 3635, claude weekly limit 977, fleet load target 944, the gap after a
  launch 188.
- **Plans cannot become requests while a queue exists.** The idle filler is on
  (`all.env.yaml:1190`), and it stops at any queued row
  (`spl-spawn-fill.func.sh:72`).

#### 3.22.3 The tab

> Superseded by 3.31 (owner HUM-10, t1 `e3ea5f2a`, msg `3d965dcf`: "stop
> the Queue tab, Lanes is the only view"): no separate tab; the queue's rows,
> positions and prio control are in the Lanes table. The route below stays.
>
> Its place "right after Lanes" is superseded by 3.35 (SPL-6995) too: Lanes
> is the first tab of the bar.

A tab **Queue** right after Lanes: `MONITORING_TABS` gets
`{ id: 'queue', path: '/monitoring/queue', labelKey: 'monitoring.tab.queue' }`,
its own chunk (C20's budget rule holds). Who reads it:

- **An operator admin** reads and changes every row (`operatorActor`, as
  `GET /v1/operator/fleet-lanes`).
- **A workspace's owners and admins** read the requests on their own topics, as
  3.8 already shows them on Lanes (C40), and set the priority of their own
  discussion through the door that exists. They do not drag: a position orders
  other workspaces' work. Row Q8b; the first build is operator only.

The page reads one route, every 60 s as Lanes does (P4):
`GET /v1/operator/fleet-queue`. Three blocks, top to bottom: the line "what the
placer did last" (3.22.8), the **Requests** table, then the **Plans** table
(3.22.5). The flow table of 3.22.8 sits under them, collapsed by default.

The Requests columns, in this order:

| column | value | source |
|---|---|---|
| Position | `n/total`, or `placing` | `askPositions`; state `acked` |
| Prio | 1..5, with a mark for where it came from: own, discussion, default | 3.22.6 |
| Class | ci, refactor, bug, feature, plus urgent / bypass | `class`, `flag` |
| Summary | the ask's summary | `summary` |
| Discussion | `type:id` link (3.19), a dash for none | `discussion` |
| Issue | the key as a link, a dash for none | `issue_key` |
| Vendor | before the `:` of the placement | `placement` |
| In line | since `enqueued_at` | hub clock |
| Waits on | the hold reason, or "room" | new, 3.22.8 |
| Lane | empty until placed, then the lane link | below |

**How a request links to its lane.** The placer closes an ask with reason
`placed: <ID>@<box>` (`spl-spawn-place.func.sh`, TAKE). The route parses that
one form and sends `lane: "<ID>@<box>"`. A **Placed** filter (off by default)
lists the closed rows, which the hub keeps a week (rdb 0097). The cell links to
`/monitoring/lanes?lane=<ID>@<box>` (`laneDeepLink`, 3.9); a lane no longer
active reads "ended" with its agent id as text. A reason of any other shape is
no link, and is never guessed from the summary.

#### 3.22.4 Which rows it lists

Only `role = 'orch'` rows in state `queued`, or `acked` with an `enqueued_at`,
exactly as `spl_spawn_q_rows` reads them, so the tab and `do_spl_spawn_queue`
agree (C103). The same rows; since SPL-9908 a box counts a row one priority
step higher per 48 h in the queue and puts it there in line, the tab shows the
filed priority and the hub's order ([spec 206](../206-delivery-throughput/spec.md) 4n).

#### 3.22.5 Plans

**What a plan is:** a piece of work someone decided on that has no spawn request
yet. Read from the tree and the hub, there are four places:

| where | what it holds | measured | priority today |
|---|---|---|---|
| open issues | status `todo` or `eval`, kind `issue` | t1: 276 open and not archived; `spec_path` set on 0 of them; 94 of 299 (no archive filter) carry the `[NNN id]` spec import prefix | yes, 1..5, settable, follows the discussion (spec 150 3.4 item 4) |
| round plan rows | `doc/md/*-round-*-plan.md` tables | rounds 20-26 among others, each plan's own table form | no |
| spec rows | `specs/*/tasks.md`, spec section 5 tables | 171 spec folders, 107 with a `tasks.md` | no |
| work groups | `<spool root>/dispatch/groups/<EPIC>.json` on the orch box | 14 files; rows carry class, placement and issue key (`do_spl_spawn_group_put`) | no; a width instead |

**The source is decided: open issues (O2 = A, section 7).** A planner files an
issue for each round and spec row when its plan is signed. Issues are the one place
with a priority, a UI door, a discussion link and tenant isolation, and "every lane
carries an issue" means a row needs a key before it lands anyway.

**Filing a signed plan (row Q12).** `do_spl_spec_import_issues` files the entries
of a `tasks.md` (or a `cases.tsv`), idempotent on the `[NNN <id>]` title prefix
(`orc/run/spl-spec-import-issues.func.sh:3-12`). It reads neither a round plan's
table nor a spec's section 5 table, so nothing files those rows today. Q12 adds
`SPEC_IMPORT_PLAN=<file>` and `SPEC_IMPORT_PLAN_TABLE=<heading>`: one issue per
row of that table, status `eval`, under the plan's epic, linking its discussion (a
plan's `Epic:` and `Topic:` lines, or the run's `ISSUE_DISCUSSIONS` for a spec). A
row that already names an `SPL-n` is not filed again; a plan with no epic or no
discussion is refused. The planner runs it as the last step of signing, a step
`lane-issue-and-docs.md` will name. Nothing detects a signed plan whose planner
skipped that step: its rows stay out of Plans until someone runs it.

**How it shows.** A second table under Requests, same page, sorted by priority
then age, 50 rows and a "show more". Columns: Prio, Kind (`plan`), Class (from
the label `bug`, `feature` or `refactor`; none is shown as none, never guessed),
Title, Issue, Discussion, Epic, Age. It leaves out what the filler's own rule
leaves out (`spl-spawn-fill.func.sh:184`): an issue a live lane or an ask already
holds, a label `needs-owner`, `blocker` or `epic`, a human assignee. So a row is
in one table only, the rule C110 pins.

**Priority on a plan** is the issue's priority, set through the issue door that
exists. If the issue follows a set discussion, the 5-minute sync
(`do_spl_topic_prio_sync`) would put the discussion's value back, so the chooser
sets the discussion instead and says so.

**How a plan becomes a request** ("what things will go into the pipeline").
Today it cannot while the queue is non-empty (3.22.2). New in Q8: an issue the
owner set to priority 1 or 2 passes the filler's "queue is empty" gate, still one
per tick (`SPAWN_FILL_MAX`), still with the filler's brief and class rules, and
still never one with no class label. (H4 A, msg `5e11eca7`, addendum
2026-11-24: only a priority a person set passes, never a default 1 or 2.) A plan at 3..5 waits for an empty queue, as
today. No drag on a plan: answer 3 names a request, and a plan has no place in a
line until it is a request.

#### 3.22.6 Priority: on a request, on a plan, on a lane

**On a request.** New nullable `fleet_asks.priority` (1..5) with `priority_by`
and `priority_at`. The effective priority, which `askPrio` returns and the row
carries with its `priority_source`:

1. the ask's own and the discussion's are both set: **the newer write wins**
   (`priority_at` against `topic_priorities.set_at`). Setting a discussion later
   overrides an older setting on one request of it, and the reverse;
2. only one is set: that one;
3. neither: 3, as today.

This keeps the owner's rule that discussion, issue and lane agree (spec 150 3.4
item 4) for everything that has a discussion, and gives a handle to the 93 rows
that have none. Setting 3 stores a 3; there is no clear, as for a topic. The ask's
own priority does not move its issue or discussion: it is about this request.

`PUT /v1/operator/fleet-asks/{ask_id}/priority`, body `{"priority": 1..5}`:
operator admin only, else 403; 404 for no such ask; 409 `not_queued` once placed;
400 outside 1..5. A change is logged in the hub's event log with who and the old
and new value.

> Answered (H1 A, msg `5e11eca7`, addendum 2026-11-24): this read is
> dropped. The operator owner's set is copied into the operator workspace
> (SPL-5905), and C113 tests the copy. The paragraph below is the v1.x text.

**Across workspaces.** `askDiscussion` and `askListPriorities` also read the
other workspaces' topics from the operator workspace, as `followTopicPriority`
already does, so a priority set on another workspace's discussion reaches its
ask. One match or none, never guessed (panel F3 stands). Row Q2.

**On a lane.** The Prio cell of the Lanes table (3.14) becomes the same 1..5
chooser for whoever may set it. A lane has no priority of its own (3.14: the
highest of its issues), so:

| the lane has | the chooser writes | so |
|---|---|---|
| a discussion | that topic's priority, in the workspace that holds it | its issues follow at once, and every lane and queued ask of that discussion with them (spec 150 3.4 item 4). The cell says so in its hint: this changes the discussion |
| only its own issue (topic `unknown`) | that issue's priority | that lane only |
| neither (a role seat, a `BOX-n` row) | nothing; a dash, no chooser | as 3.14 |

`PUT /v1/operator/fleet-lanes/{agent_id}@{agent_box}/priority`, operator admin,
because the plain topic PUT cannot reach a topic of another workspace from the
operator's session (its read door answers 404). A workspace's own staff use the
topic PUT, with its policy "Who can archive topics" (spec 150 D8).

Raising a running lane does nothing to the lane's work except what 3.22.9 gives it.

#### 3.22.7 Drag: a request's exact position

**What is stored.** New nullable `fleet_asks.queue_rank` (bigint), plus `rank_by`
and `rank_at`, which name who dragged **this** row. Order, `askPositions`:

1. effective priority (poll Q5 A stands: priority first);
2. `queue_rank`, ranked rows first, lower first;
3. the class rank, then `enqueued_at`, then `ask_id`, as today.

**The move.** `PUT /v1/operator/fleet-asks/{ask_id}/position`, body
`{"before": "<ask_id>"|null, "after": "<ask_id>"|null}`, the row's two neighbours
as the page saw them. In one transaction, with the role's queued rows locked:

- a neighbour that is no longer adjacent, or no longer queued: 409
  `stale_position`, nothing changes, the page re-reads and says so;
- the moved row **takes the priority of the row it now sits directly above**
  (of the row above it, when it lands last), written as its own priority, so a
  drop across a priority line is what it looks like;
- it gets a rank between its neighbours. Every unranked row of that priority above
  it gets a rank in its current order, because a rank cannot sit below an unranked
  row. Those rows get no `rank_by`: nobody dragged them, and their order has not
  changed;
- ranks use gaps of 1024; when a gap runs out, that priority's ranks are renumbered
  in the same transaction.

**How the placer honours it.** It already reads the hub's order. Only the band
pick changes (3.22.8, row Q1): a head with a `rank_by` is taken as it is.

**Against each thing the row can meet:**

| it meets | what happens |
|---|---|
| a band | a head that was dragged, or has priority 1, is taken past the bands. A dragged row that is **not** the head does not stop the band pick while the head has neither. So the position is exact in the line, and a band may still take a row out of the line below an undragged head. The owner's bands stay binding on everything he did not touch (msg `8cb6cc7d`) |
| a hold (vendor quota, a pinned box past overflow, weekly limit) | it keeps its place and the next row is tried, as today (`spl_spawn_place_take_next`, SPL-4265), and Waits on names the hold. A dragged row never stops the line |
| no room (ceiling 40, the gap after a launch, the load target) | it waits at its place: no row is placed, as today. Neither drag nor priority 1 makes room |
| a new arrival | it goes after every ranked row of its priority. An arrival of **higher** priority goes ahead of them, by rule 1, so a dragged row's number can grow; its place among its own priority does not |
| a new arrival behind a held row | the held row keeps its place in the line. A row behind it, a new arrival included, may be placed first while the hold lasts, as today, within `SPAWN_PLACE_HOLD_TRIES` tries a tick (default 5, `spl-spawn-place.func.sh:216`). The line's order does not change |
| its priority changing (set on the row, or its discussion's newer) | `queue_rank` and `rank_by` are cleared: a new decision, and it joins the new priority by rule 3. Other rows keep theirs |
| a discussion bound to it, where it had none (SPL-9217) | the same effective priority after the bind: it keeps its rank. When the discussion's decision is newer than the rank, `rank_at` moves to the time of that decision (its `set_at`), not to now, so any later change of the discussion's priority still clears the rank, one in the same instant as the bind too. Another effective priority: the rank is cleared, as in the row above. A rank already hidden before the bind does not come back |
| its discussion replaced by another (3.45, SPL-10313) | the same rule as a bind (`askFollowRank`, one function for both): the effective priority under the new discussion is compared with the one under the old. The same: the rank is kept, with `rank_at` moved to the new decision's `set_at` when that is newer. Another: the rank is cleared. A rank a list hid before the move stays hidden (cleared where the new discussion would show it). Several rows moved at once keep their order among themselves; a claimed row is ruled at the move and keeps that when it is put back |
| a stalled placement back in line | keeps its rank (the column is not touched, as `enqueued_at` is set once) |
| closing | the rank goes with the row; no renumbering, the gaps are harmless |

**Who may drag.** An operator admin, in the page. An agent has no drag door. When
the owner asks in words ("put this one ahead"), the dispatch holder uses the same
op through `ask_op position`, with the owner's msg id required and recorded in
`rank_by`, as `SPAWN_BYPASS` does today. The box CLI verb is
`spool ask position --id <ask> --by <ID>@<box> --owner-msg <uuid> --above|--below <ask>`
(SPL-8454): it reads the queue and sends both neighbours of that slot.
A dispatcher does not type that verb: from an agent shell it has no
`SPOOL_HUB_URL` and refuses "asks need hub mode". It runs
`cd csi-spl-orc && ASK_ID=<8 hex> ASK_ABOVE|ASK_BELOW=<8 hex> ASK_OWNER_MSG=<uuid> ./run -a do_spl_ask_position`
(SPL-8623), which reaches the hub through the desk the way every ask action
does, resolves both rows from the hub's queued rows and prints them; a dry run
unless `DRY_RUN=0`.

**Not only a mouse.** HTML drag does not fire on a phone and has no keyboard. Each
row also has Move up, Move down and "Move to position" (a number), all the same
PUT.

#### 3.22.8 The band pick, and why things slow

**An owner's top priority beats the band pick.** `spl_spawn_place_band` gets one
more early return, beside `ci` and flagged: a head with effective **priority 1**,
or with a `rank_by`, is returned as it is. All 48 t1 priorities are the owner's
(3.22.2), and he said a bypass is his to make explicitly (msg `8cb6cc7d`), so
setting 1 or dragging is that act. How often: of the 896 asks with an `enqueued_at`
the hub still keeps, 44 sit on a priority 1 discussion, about 5%. The bands keep
the rest. Priority 2 stays under the bands.

- A `ci` row ranks as priority 1 in `askPrio`, first by its class rank: trunk red
  must not wait behind the owner's priority 1 rows. The rules row says the placer
  "takes a `ci` row first"; priority first changed that without saying so. This is
  a choice this spec adds; the holder may ask the owner.
- "You have to keep track for me" (msg `8cb6cc7d`): each such pick writes a line to
  `bypass.tsv` (time, ask id, `prio1:<set_by>` or `drag:<rank_by>`, the holder)
  and one log line; `do_spl_spawn_share` counts it.
- The rule's one home is `fleet-rules-index.md` (the spawn queue row); Q1 changes it.

**A hold the hub can read.** One new column `fleet_asks.hold_reason`, written by a
new op `ask_op holds` with the whole map of asks to reasons, only when that map
changed since the last tick, so a quiet tick writes nothing. The Waits on column
reads it; empty means room.

**The last tick.** One row per fleet, overwritten: `fleet_place_state` (`at`, the
outcome class below, the free text of the log line, the ask). It is the line on top
of the page, "at 00:16:51Z the placer placed 369f326d", or "held: ...". It is
written at most once a minute by the tick that already runs.

**Why it slows: only what was measured.** What the tables can say today, the first
reading (all prd unless named; "placed" = `state='done'`, reason `placed:%`, by
`updated_at`; landed = `git log origin/master`, committer date, UTC, on
`fe0455e48`; load = mean of `load5 / cpus`, `box_stats`; CI = workflow 10 on
master, `gh api`, success and failure runs, median minutes, read for 11-03, 11-05
and 11-06 here, and 20 on 10-30):

| day | landed | enqueued | placed | median wait, min | p90 wait, min | load % sat | load % box-a | CI |
|---|---|---|---|---|---|---|---|---|
| 10-31 | 103 | 126 | 131 | 49 | 795 | 294 | 203 | - |
| 11-01 | 87 | 98 | 88 | 40 | 202 | 136 | 129 | - |
| 11-02 | 99 | 156 | 110 | 40 | 270 | 185 | 145 | - |
| 11-03 | 72 | 96 | 76 | 99 | 1815 | 119 | 162 | 19 |
| 11-04 | 113 | 162 | 128 | 167 | 2672 | 231 | 204 | - |
| 11-05 | 161 | 151 | 161 | 54 | 1264 | 212 | 169 | 21 |
| 11-06 | 35 | 71 | 52 | 119 | 1225 | 190 | 88 | 20 |

What this shows and does not:

- **More goes in than comes out:** 860 enqueued against 746 placed over those 7
  days, and 120 wait, 52 of them over 3 days.
- **The p90 wait rose,** from 202-795 min to 1225-2672 min from 11-03 on. The
  median did not rise steadily.
- **Landings did not fall day by day.** They swing from 72 to 161; 11-06 is the one
  low day, with no landing from 09 to 17Z. Its cause was not measured. box-a wrote
  112 `box_stats` samples that day against about 280 on most others, but 99 on 11-01
  with 87 landed, so that is no explanation. "Slower every day" is not shown over
  this week, and one week cannot prove or disprove a longer trend.
- **The CI gate did not slow:** median 19-21 min on the 4 days read (n = 44..78 runs
  a day). The pre-push hook's time is not stored anywhere, so it is **unknown**.
- **Load is high.** A daily mean of 88-294% of cores; box-a's high mark read 90% in
  the placer log, sat's was not read. What that costs in wait is not measured: the
  log has no time (3.22.2). That gap is the point of Q10.
- The wait counts only rows that were placed, so the 120 still waiting are left out
  and it reads low. Closed rows are pruned after a week, so 10-31 is partial.

**The view.** A flow table on the Queue tab, one row per day, 30 days, numbers and
no written cause: the page never says "because". Its reader compares columns. What
each column needs:

| column | source | exists today |
|---|---|---|
| enqueued, placed, waiting at day's end, wait p50 and p90 | `fleet_asks`, by a daily rollup before the week's prune | yes |
| landed | `git rev-list --count` on origin/master | yes |
| CI p50, p90 and reds, workflow 10 | `gh api`, once an hour at most (the shared token's limit) | yes |
| box load, per box | `box_stats` | yes |
| tick minutes per outcome: placed, ceiling, gap, load target, vendor limit, agy quota, pinned box, one at a time, empty | a new line per tick, with its time, in `<asks dir>/place-ticks.tsv` | **no** |
| pre-push minutes, p50 and p90 | a new line per push from `do_spl_push_master`, `<spool root>/push-times.tsv` | **no** |

`do_spl_flow_daily` (csi-spl-orc, hourly on the dispatch holder's box) reads them and
upserts `fleet_flow_daily` (fleet, day, metric, box, value, n), one row per metric
per day. It is a rollup, so the hub adds no per-tick writes. The tick outcome is the
one reason that tick took no row or placed one: exactly one per tick, so a day's
minutes add up and the row says how many ticks it saw. A day with fewer than 1000
ticks is marked partial, as the holder's box moves and its files stay behind.

#### 3.22.9 Resources: what priority gives a lane

**Decided (O3 = A, section 7): a lower number gets more.** The owner's "lower
priority would mean using more resources" means the number: priority 1, the highest
today (3.14), gets the most agents.

**What can be given,** read from the code:

| lever | today | with priority |
|---|---|---|
| place in line | priority first | as now, and 3.22.8 for priority 1 |
| agents for subtasks | a lane may ask for a spawn; nothing ties it to priority | new, below |
| width of a work group | `GROUP_WIDTH` 1..9 per epic, by hand | not tied in this spec: a group's rows run at their own priority |
| box room, the 40 ceiling, the load target | hard stops | **unchanged.** Priority takes room from other lanes; it never makes any |
| vendor quota, the data rule, the language rule | hard stops | unchanged |
| a running lane of another priority | runs on | unchanged: no lane is stopped to free room, because a stopped lane can lose its unpushed work |

**Agents for subtasks** ("even if that would require spawning new agents"). A lane
may queue helper lanes up to an allowance by its current priority, cnf
`env.box.prio_helpers` (starting values, for the owner to change):

| prio | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| helpers at once | 3 | 2 | 1 | 0 | 0 |

In code, not in a brief (the owner's rule: orchestration is if-else, not
judgement): `do_spl_spawn_enqueue` with `SPAWN_PARENT_LANE=<id>` reads the parent's
priority, counts its open helpers and refuses above the allowance. A helper is a
normal request: its own brief, issue and lane, `Kind:` and vendor by
`do_spl_lane_mix`, with the parent's discussion, so it follows the parent's
priority; the data, language and scope rules apply as to any lane. A row in the
Queue table shows its parent. Raising a lane changes its allowance on its next
enqueue; the lane is told once, by a spool note, that it now may. Lowering it stops
no helper already running.

What this costs: helpers count against the 40 and against the load target, so with
the queue full they slow everything else. Nothing here measures whether a helper
shortens a lane; Q11's table shows only the total.

#### 3.22.10 Cases

All planned. A red control is the check that fails on master today, or the plant
named.

- **C102** (Q3) `GET /v1/operator/fleet-queue` as an operator admin lists the rows;
  a member, or an admin of another workspace, 403. Red: no route.
- **C103** (Q3) the rows' order and count equal `do_spl_spawn_queue`'s
  on one seeded queue. Red control: a planted filter on `class` makes them differ.
- **C104** (Q3) an ask closed `placed: c-101@box-a` sends `lane`; a reason `dead:
  c-101@box-a` and `placed: nonsense` send none. Red: no field.
- **C105** (Q4) `MONITORING_TABS` has `queue` right after `lanes`; a plain member
  has no Queue tab. Red: `monitoring-tabs.test.mjs` order.
- **C106** (Q4) mock fleet: the columns in 3.22.3's order, a discussion and lane
  link, no sideways page scroll at 1440 and 390 px. e2e; red: page absent.
- **C107** (Q4) no Queue code in the initial download. `perf-budget.py` and the
  e2e chunk check. Red control: a planted static import.
- **C108** (Q7) the Plans route lists a `todo` and an `eval` issue
  by priority, then age. Red: no route.
- **C109** (Q7) a `needs-owner`, an `epic` and a human-assigned
  issue are absent. Red control: the filter taken out.
- **C110** (Q7) an issue an ask holds is in Requests only, an issue
  a live lane holds in neither; each row in one table. Red control: as C109.
- **C111** (Q2) effective priority on the memory store and Postgres: own only, 2;
  discussion only, 4; both, the newer; neither, 3, with each `priority_source`.
  Red: the own column absent.
- **C112** (Q2) the priority PUT: 1..5 stored with who; 0 and 6 are 400; a placed
  ask 409; a member 403. Red: no route.
- **C113** (Q2) an ask on `dispatch-<8 hex>` of another workspace's topic gets that
  discussion, and its priority reaches the queue; a prefix of two topics, none. Red
  on master: `discussion` NULL.
- **C114** (Q5) a lane on a discussion: the chooser writes the topic's priority, its
  issues and a queued ask of the topic follow; a lane on `unknown` with an issue
  writes the issue; a role seat shows no chooser. Red: no route.
- **C115** (Q2) a move: rows A B C D with no rank, D dropped between A and B: order A
  D B C, A has a rank and no `rank_by`, D has both; B and C unranked. Red: no route.
- **C116** (Q2) drop across a line: a prio 4 row dropped directly above a prio 2 row
  reads 2 with the source own. Red control: without the write it snaps back on read.
- **C117** (Q2) a stale neighbour is 409 and changes nothing; two moves at once both
  end in a valid order. Postgres. Red control: the lock taken out, the race test.
- **C118** (Q2) a new arrival of the same priority lands after the ranked rows; a
  higher one ahead; a priority change clears the rank; a stall back in line keeps it.
  Red: no ranks.
- **C119** (Q1) the band pick, `spl-spawn-place-argmax.tst.sh`: 3.22.2's two rows, a
  bug under its band at position 2 and a priority 1 feature at position 1: picks the
  feature. The same with priority 3: picks the bug, unchanged. Red on master: picks
  the bug, as the log of 00:13Z. A `bypass.tsv` line is written.
- **C120** (Q1) a dragged head is taken; a dragged row at position 3 under a plain
  head does not stop the band pick. The test stubs the row until Q2 lands. Red
  control: the early return taken out.
- **C121** (Q2) a `ci` row at no priority is position 1 ahead of a priority 1
  feature. Red on master: priority first puts the feature ahead.
- **C122** (Q3) `ask_op holds`: a map sets `hold_reason`, a second same map writes
  nothing (a counting store), a row left out is cleared. Red: no op.
- **C123** (Q10) a fixture of 3 days of `place-ticks.tsv`, `push-times.tsv`, a queue
  and `box_stats`: the rollup's metrics equal hand-counted values; a second run
  changes nothing. Red control: a tick counted twice.
- **C124** (Q11) the flow table on the mock: 30 rows, a partial day marked, no
  sentence of cause. Red: page absent.
- **C125** (Q9) `SPAWN_PARENT_LANE` at allowance is refused with a
  named reason, one under is queued with the parent's discussion; a lane raised
  from 4 to 1 may then queue 3. Red: no check.
- **C126** (Q12) a fixture plan of two rows, one already naming an `SPL-n`: a run
  files one issue, status `eval`, under the plan's epic and linking its discussion;
  a second run files none; a plan with no `Epic:` is refused. Red: the plan's rows
  are not read.

#### 3.22.11 Rows Q1-Q12

> Re-planned in 3.33 (owner HUM-10, t1 `e3ea5f2a`, msg `3d965dcf`: "stop
> the Queue tab, Lanes is the only view"): Q4 superseded by Q14, Q8b
> dropped, Q5, Q6, Q7 and Q11 on the Lanes page, Q10 unchanged. The table
> below is the v1.x text; where it names `pages/monitoring/queue/index.vue`
> or `monitoring-queue.mjs`, 3.33 holds.

> Answered (H6 A, msg `5e11eca7`, addendum 2026-11-24): the language
> check of these rows is `do_spl_lang_review_gct` on the new keys before
> the land; agy is optional and no row waits for it. The quoted line below
> is the v1.x text.

Disjoint where the order allows. Every row with web UI text carries: "agy language
review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer,
land only after its PASS".

| row | kind | files (only these) | tests and red control | after | cases |
|---|---|---|---|---|---|
| Q1 prio 1 beats the band | `simple_coding`, class bug | `orc/run/spl-spawn-place.func.sh` (`spl_spawn_place_band`); `orc/tests/spl-spawn-place-argmax.tst.sh`; `csi-spl-doc/doc/md/fleet-rules-index.md` (spawn queue row) | the argmax test; red on master: picks the bug | - | C119, C120 |
| Q2 store: priority and rank | `complex_coding` | new `rdb/<next>_fleet_ask_queue_order.sql` (`priority`, `priority_by`, `priority_at`, `queue_rank`, `rank_by`, `rank_at`, `hold_reason`, all nullable); `store/fleet_ask.go`, `store/fleet_ask_postgres.go`, the memory store; `hub/box_ask.go` (`askDiscussion`, `ask_op position`); new `hub/fleet_ask_order.go` + `_test.go`; one line in `hub/server.go`; `hub/openapi.json`. `PRE_PUSH_TIER=full` | Go, memory and Postgres; red: C111-C118's | - | C111-C113, C115-C118, C121 |
| Q3 the queue route, holds | `complex_coding` | new `hub/fleet_queue_view.go` + `_test.go`; one line in `hub/server.go`; `hub/openapi.json`; `hub/box_ask.go` (`ask_op holds`); `orc/run/spl-spawn-place.func.sh` (the holds send only); `orc/tests/spl-spawn-queue-holds.tst.sh` | Go; red: no route, C103's planted filter | Q2 | C102-C104, C122 |
| Q4 the tab, read only | `complex_coding` | `wui/utils/monitoring-tabs.mjs`; new `wui/pages/monitoring/queue/index.vue`, new `wui/utils/monitoring-queue.mjs`; the client call; `csi-spl-wui/i18n/locales/*.json` (new keys only); `tests/unit/monitoring-tabs.test.mjs`, new `tests/unit/monitoring-queue.test.mjs`; `tests/e2e/monitoring-costs.test.mjs`. agy language review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer, land only after its PASS | e2e and unit; red: page absent, C107's planted import | Q3 | C105-C107 |
| Q5 chooser on request and lane | `complex_coding` | `wui/pages/monitoring/queue/index.vue`, `wui/pages/monitoring/lanes/index.vue` (the Prio cell), `wui/utils/monitoring-queue.mjs`; the client call; new `hub/fleet_lane_priority.go` + `_test.go`; one line in `hub/server.go`; `hub/openapi.json`; locale keys. agy language review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer, land only after its PASS | Go and e2e; red: no route, no chooser | Q4 | C114 |
| Q6 drag | `complex_coding` | `wui/pages/monitoring/queue/index.vue`; `wui/utils/monitoring-queue.mjs` (the move's two neighbours, `stale_position`); locale keys; `tests/e2e/monitoring-costs.test.mjs`. agy language review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer, land only after its PASS | e2e, with the mouse and with Move to position, at 1440 and 390 px; red: no handle | Q5 | C115 through the page |
| Q7 Plans read | `complex_coding` | new `hub/fleet_queue_plans.go` + `_test.go`; `wui/pages/monitoring/queue/index.vue`; locale keys. agy language review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer, land only after its PASS | Go and e2e; red: C109's filter taken out | Q4 | C108-C110 |
| Q8 a set plan passes the filler | `simple_coding` | `orc/run/spl-spawn-fill.func.sh` (the gate at :72); `orc/tests/spl-spawn-fill.tst.sh`; `csi-spl-doc/doc/md/fleet-rules-index.md` (filler row) | the filler test: prio 2 with a queue queues one, prio 3 none; red on master: none | - | - |
| Q8b workspace readers | `complex_coding` | new `hub/workspace_queue_view.go` + `_test.go`; `wui/utils/monitoring-tabs.mjs`; `wui/pages/monitoring/queue/index.vue`. No new text key | Go, as C25/C26; red: a member of w2 reads w1's row | Q4 | - |
| Q9 helpers by priority | `complex_coding` | `orc/run/spl-spawn-enqueue.func.sh`; `orc/tests/spl-spawn-queue.tst.sh`; `csi-spl-cnf/csi-spl/all.env.yaml` (`prio_helpers`); `csi-spl-doc/doc/md/fleet-rules-index.md`. No UI text | the enqueue test; red: no check | - | C125 |
| Q10 flow record | `complex_coding` | `orc/run/spl-spawn-place.func.sh` (one line per tick, `fleet_place_state`); `orc/run/spl-push-master.func.sh` (one line per push); new `orc/run/spl-flow-daily.func.sh` + `orc/tests/spl-flow-daily.tst.sh`; new `rdb/<next>_fleet_flow_daily.sql`; new `hub/fleet_flow.go` + `_test.go`; `orc/cnf/box-crons/box-crons.manifest`. `PRE_PUSH_TIER=full` | the fixture; red: a tick counted twice | Q3 | C123 |
| Q11 flow view | `simple_coding` | `wui/pages/monitoring/queue/index.vue` or a new child component; `wui/utils/monitoring-queue.mjs`; locale keys. agy language review BEFORE land: push review/<slug>, ask the dispatch holder for the agy reviewer, land only after its PASS | e2e; red: no table | Q10, Q4 | C124 |
| Q12 a signed plan files its issues | `simple_coding` | `orc/run/spl-spec-import-issues.func.sh`; `orc/scripts/spec-import-issues.py`; `orc/tests/spec-import-issues.tst.sh`; `csi-spl-doc/doc/md/lane-issue-and-docs.md` (the signing step). No UI text | the import test; red: the plan's rows are not read | - | C126 |

Order: Q1 at once and alone. Q2, then Q3, Q4, Q5, Q6. Q10 after Q3 (both touch the
placer) and Q11 after it. Q7 after Q4. Q8, Q9 and Q12 at any time. Q4, Q5, Q6, Q7 and Q11 touch one
page and the locale files, so they land one after another.

### 3.23 A launch that crosses boxes keeps its lane row (SPL-5007)

`spawn-window.sh` hands the launcher `SPAWN_LANE_TOPIC`, `SPAWN_LANE_SCOPE` and
`SPAWN_LANE_FILES` through the pane's environment. A lane placed on another box
goes through `spawn-remote.sh` instead, whose request carried only kind, title,
workdir, slug and expiry, so the far launcher read the brief alone. A brief with
no discussion in it (c-023, `Topic: dispatch-refactor-r26`, n = 1) then lost its
row to 3.21 while the spawn reply still said ok.

- **The request carries them**: optional header lines `topic:` (from
  `SPAWN_LANE_TOPIC`, else `LANE_ISSUE_TOPIC`, the order `_spawn_lane_put` uses),
  `scope:` and `files:`, each only when set. A scope or a file list is flattened
  to one line, so it cannot add a header or end the header block, and the sender
  cuts a scope to the hub's 500 bytes on a character boundary, in any locale.
  Both sides refuse a topic outside the hub's `[A-Za-z0-9_-]`, up to 64, a scope
  over 500 bytes (the receiver's case is a request made by hand), and a control
  character in the other two.
- **Older ends keep working**: a request with none of the lines launches as
  before, and a receiver from before this ignores them. A sender's fix does
  nothing until the far box runs this code too.
- **The ok reply reports a refused row**: `warn: <line>` when this spawn wrote
  `<id>/lane-unlinked.log`, printed on the requester's stderr; stdout and exit 0
  stay, because the lane did start. The log is on the far box, out of the
  spawner's reach, which is how the case above went unseen. Best effort: only
  claude has a start check that waits for its launcher, so another kind's line
  can come too late for the reply, and a refusal only the hub sees (`lane.log`,
  e.g. a topic that names no discussion) is not reported.
- **The local case of 3.21 is narrower than it reads**: `spawn-window.sh` starts
  its launcher in a tmux pane, so that WARN goes to the pane's stderr, and reaches
  the spawner's only when the launcher is run directly. Read from the code, not
  changed here.
- **A second path, not fixed here**: a claude handover in mode A
  (`spl-lane-handover.func.sh`, op `resume`) starts `restore-claude.sh` over ssh.
  It sends no spawn request and runs no `_spawn_lane_put`, and it writes no
  `lifetime/brief.md` on the target, so the next rotation records "no brief was
  recorded at spawn". The mistral handover copies that brief; the claude one does
  not. It matches c-156 (branch `c-156-handover`, n = 1), read from the code; that
  lane's files were not read.

Cases (`spawn-agents/tests/test-spawn-remote.sh`):

- **C127** (case 10) the far launcher gets all three, with the receiver's
  environment cleared of them; with none set, none is invented; a request from an
  older sender is served; a `topic:` line in the brief is not a header; newlines
  in a scope cannot rewrite the slug or kind; a hostile topic, scope or files line
  is REJECTED and never spawned. Behind serve, the real `spawn-claude.sh` dry
  plans `--topic <uuid>`; its control, the same brief with no topic sent, prints
  `LANE ROW REFUSED`.
- **C128** (case 11) a refused row is on the requester's stderr with stdout and
  exit 0 unchanged; a line older than this spawn is not reported.
- Red control: the test on the code before this change, 17 of 77 failed, among
  them the far launcher's fields and the real launcher's `--topic`.

### 3.24 A lane's close keeps the topic its row already stores (SPL-5080)

Seen on prd 2026-11-08 (n = 3 lanes, from the lane brief): closing a lane
row was refused with `bad_frame (topic <id> names no single discussion (rdb
0264: a lane needs one))`, by `lane-map.sh done` (c-810, c-812) and by the
reaper (c-842), which retries from `.reap/lane-close.tsv` while the retired
seat still reads live on the map.

Why: a lane opened with its topic's 8 hex is stored with the full uuid
(`laneTopic`, `TopicsByPrefix` of the tenant). When that discussion is a
version-5 uuid of the operator's OWN workspace, a later put that resends the
stored uuid (`spl-lane-put.func.sh` reads the row and sends its topic back)
goes down the relay-hash path: it is no relay hash of a topic, and
`laneTopicIsElsewhere` skips the operator workspace, so it resolved to none
and 3.21 refused it. The live map read 2026-11-10 (`LANE_FORMAT=json
LANE_ALL=1 ./run -a do_spl_lane_map`, n = 1 read) held 8 of 953 rows with a
version-5 topic, c-842, c-381 and c-383 among them, all `live`.

What changes: when the sent topic resolves to none, the hub keeps it if the
row of that agent and box already stores exactly it (`laneTopicPut`,
`internal/hub/box_lane.go`): the hub took that topic when the row was
opened, so a close or a re-put of the same row is not refused. A new row,
and a put naming a topic its row does not hold, still go through 3.21
unchanged: the rule protects a lane's creation, and a relay hash is still
never stored as a new lane's discussion.

Not changed: a new lane that names a version-5 topic of the operator's own
workspace by its full uuid is still refused; by its 8 hex it is stored.

Cases (`internal/hub/lanes_topic_kept_test.go`,
`TestLanePutKeepsItsOwnV5Topic`; Memory, and Postgres under
`SPOOL_TEST_PG_DSN`):

- **C129** a live re-put with the stored full uuid keeps it.
- **C130** the close (`state: done`) with the stored full uuid keeps it.
- **C131** a new row naming that version-5 uuid is refused as before.
- **C132** a close naming a version-5 uuid its row does not hold is refused.
- Red control: on master 4522b6b1e, C129 and C130 were refused with "names
  no single discussion"; C131 and C132 passed.

### 3.25 A phone reads each lane as a dense card (SPL-5235)

Owner HUM-10, t1 389ad5fd, msg e3fad8e4: "The lanes view on mobile should
be improved similarly to how the releases listing was improved on mobile:
maximum utilization of space." No earlier lane or ref changed this layout
(searched: issues, the page's git log, every branch name; the only phone
change was SPL-4842, Refresh inside the tabs' row).

- At the one phone breakpoint (`max-width: 820px`) the same table, its
  cells, links, `data-test` names and the row's LaneDialog click unchanged,
  is laid out by CSS only (`pages/monitoring/lanes/index.vue`): table,
  head and body are blocks, each row a flex card across the list's whole
  width, in three short lines:
  1. prio, agent@box, vendor, state ... updated (end);
  2. discussion (cut, title holds it) ... issue keys, origin issue;
  3. scope (cut) ... box, workspace (cut at 35 %), last active (end).
  An empty origin cell is not drawn. The two ages carry their column name
  as a `title`. Card text 0.8125rem, issue keys 0.75rem.
- The three lines hold for any number of issue keys (W1 of the R7 review):
  the keys stay on line 2, at most 45 % of it, on one line; the keys that
  do not fit are cut with an ellipsis. The cell's `title` lists every key,
  and the LaneDialog (the agent's click) lists them all as well. Before
  this, a lane with 3 or more keys stacked them one per line, 4 to 6
  lines at 320 px.
- The sort names wrap above the cards as a row of buttons; the filter row
  wraps under them, the text search first on its own line. (Superseded by
  3.27: a phone sorts and filters in the Event log's bar and sheets, the
  names stay in the DOM for readers, visually hidden.)
- Nothing scrolls sideways at 320, 360 and 390 px, the page nor the list;
  the desktop table is unchanged.
- No new text key.
- Test: `csi-spl-wui/tests/e2e/monitoring-lanes-phone.test.mjs` (P1-P6 at
  320/360/390, D1 at 1440). Red control: on the code before it, P1b and P2
  fail at all three widths (the list 1703 px wide in a 308..378 px box).
  P6 reads the mock `spool.mock.fleet_lanes=keys`, which adds lane c-404
  with 4 issue keys; it is red on the card layout before the cut.

### 3.26 A review-only lane gets its row: a refused put tries the reviewed lane's discussion (SPL-5353)

Seen on one box 2026-11-12 (n = 1 lane): c-845, the R7 reviewer of SPL-5273,
had a worktree and no lane row (`lane-map.sh list --all --json`: a local
row only, no `issue_key`), and its exit-clean was refused with `bad_frame
(topic 8a8983d1-... names no single discussion)`.

Why: a review brief names its report task, not a discussion. c-845's
`Topic:` and `Ask-Topic:` lines carry `8a8983d1-eb0b-5577-ad9a-f04b4563feb9`,
which is the relay hash of the task `archived-seats-free` (uuid5 of
`spool-task:archived-seats-free`, recomputed), not of a `dispatch-<topic8>`
task. The ask sent it as `SPAWN_LANE_TOPIC`, the brief names no discussion
that beats it, so `_spawn_lane_put` sent the hash; the hub resolved it to
none (`laneTopic`, 3.12) and refused the row (3.21). The put runs in the
background and its answer went only to `<id>/lane.log`; the 3.21 WARN fires
only for a put that carries no topic at all, so nobody was told.

What changes (`spawn-core.inc.sh`, `_spawn_lane_put_live`):

- A put the hub refused for its topic (its output names no single
  discussion, needs its discussion, or topic is required) is tried once
  more with the discussion of the issue's other
  lane (`_spawn_lane_issue_topic`): from the fleet lane map, the row of the
  brief's `Author:` lane when it carries the same issue key (on the box the
  line names, `Author: c-815@<box>`: one id can hold a row on two boxes),
  else the one
  discussion every other row of that issue names. Two discussions and no
  Author, no other row, or no issue: no second put. `lane.log` names the
  refused topic and the one tried.
- A lane whose own discussion the hub takes puts once, as before; 3.21 is
  unchanged, the hub stores no hash and no `unknown` for a lane. A hub that
  did not answer, or a put cut by the 60 s timeout (the hub may have written
  it), refused nothing: its topic is never replaced, the row is the WARN
  below (R7 c-053 B1).
- A row still not written is ONE line, `WARN: LANE ROW REFUSED: <id>: the
  hub did not write its lane-map row with topic <t>[, nor with <alt>]
  (<lane.log>: <its last line>) ...`, in `<id>/lane-unlinked.log`, which
  spawn-remote relays to the requester (3.23) when the put ended before the
  launcher returned.

Not changed: the hub, rdb 0264, the 3.20 placer check. c-845's missing row
is the orchestrator's to handle; nothing edits prd rows.

Cases (`spawn-agents/tests/test-spawn-lane-review-row.sh`, a stub
`lane-map.sh` for the hub, n = 16):

- **C133** c-845's brief: the hash is refused, the second put names the
  Author lane's discussion and lands; no WARN; `lane.log` names the hash.
- **C134** no other lane of the issue: one put, one WARN line naming the hash.
- **C135** two other lanes of the issue on two discussions: no Author, no
  second put and a WARN; with the Author, its discussion; the lane's own row
  is never the other lane.
- **C136** control: a lane whose discussion the hub takes puts once, reads no
  map, writes no WARN.
- **C137** the second put refused too: one WARN line naming both topics.
- **C138** an outage, or a timeout, on a discussion the hub takes: one put,
  no map read, no other discussion, one WARN line. Red control: on
  0638ae228 both put the other lane's discussion (16 passed, 5 failed).
- **C139** `Author: c-815@box-a` with c-815 rows on box-b and box-a: the
  box-a row's discussion, whatever the order; a bare `Author: c-815` takes
  the first. Red control: on 4ef5b81c5 the box-b row won (22 passed, 1
  failed).
- Red control: on master 8fc74467b, 13 of 16 fail (one put of the hash, no
  second put, no WARN); the control C136 passes.

Amendment (2026-12-21, SPL-8774): the retry never takes an archived
discussion. Seen 2026-12-20: a-780@sat and a-783@sat, the R7 seats of
SPL-8737, were put on the archived t1 discussion feb11733: their brief's
topic was refused and the Author's DONE row still named feb11733
(`lane-map.sh list --all --json` on 2026-12-20 23:16Z and again 2026-12-21:
0 live rows and 316 done rows name it). Now `_spawn_lane_issue_topic`
reads the archive state of every candidate discussion in one call,
`lane-map.sh archived --topics <id,...>` (`do_spl_lane_map` with
`LANE_ARCHIVED_TOPICS`, the placer's read `spl_spawn_topics_state` /
`spl_spawn_topic_archived`), and takes only one the hub reads as live: the
Author's live row before its done one, else the one live discussion every
other row names. An archived discussion, or one whose state could not be
read, is skipped with one line in `lane.log`; nothing left is no second
put and the WARN above. Not changed: the hub still accepts a lane row on an
archived discussion; refusing it there is a `csi-spl-api` follow-up.
Cases: `test-spawn-lane-review-row.sh` section 7 (a done row on an
archived discussion is skipped, also as the Author's; a live discussion
beside it is taken; the Author's live row before its done one; an unread
state is no retry) and `tests/lane-map.tst.sh` section 24 (one line per id,
rc 0 archived / 1 live / 2 unread, one batch hub call). Red control: on
origin/master 6f3214754 the review-row file fails 11 of 35 and the lane-map
section 4 of 4.

### 3.27 Sort and filter as the Event log; Refresh where Clear log is (SPL-5276)

Owner HUM-10, t1 e1e97af9 (03:54Z): msg 7ccb6bfa "Sorting and filtering in
lanes should behave exactly as sorting and filtering for the event log.",
msg 2dedcc73 "Also, the refresh button should be in the same place where the
clear lock button is." The page has no "clear lock" button; the Event log's
**Clear log** (`pages/monitoring/events/index.vue`) is the one it names.

What differed, read on origin/master `9cda5fdae`:

| | Event log (the reference) | Lanes before |
|---|---|---|
| sort control | the column name is a button, ▲ / ▼ after the sorted one | the Issues sheet's `SheetSortButton` (a faint ▲ on hover) |
| sort cycle | none -> asc -> desc -> none, a new column asc | the same (`cycleSort`) |
| default order | newest first (When) | the hub's, newest write first |
| filters | one under every column: a text box (part, any case) or a select (exact, All first) | 6 controls: box, vendor, state, age, workspace selects and one text box over 4 columns; agent, prio and last active none |
| Clear filters (desktop) | on the tabs' row only while a filter is on, before Clear log | always on the row, disabled with no filter |
| phone | a bar "Sorted: <column>, <direction>" + Sort and Filters buttons (a dot while filtered), each a bottom sheet; Clear filters in the Filters sheet | the names and the filter row wrapped above the cards |
| URL | none | sort, dir and each filter (3.15) |
| Clear log / Refresh | Clear log last on the tabs' row (desktop), fixed at the bottom centre above the dock (phone) | Refresh first on the tabs' row, on a phone too |

Now:

- One column sheet for both tables, reused, never copied:
  `wui/utils/column-sheet.mjs` (the sort cycle, its mark and `aria-sort`,
  the phone bar's words, one text or choice filter per column, the values a
  choice offers), `wui/components/SheetHead.vue` (the names and the filter
  row), `SheetFilterField.vue` (one filter), `SheetPhoneBar.vue` (the bar and
  its two sheets), `PhoneDockButton.vue` (the bottom-centre action). The
  Event log's page and `utils/event-sheet.mjs` use them with their
  behaviour, text and `data-test` names unchanged.
- Lanes' columns (`LANE_SHEET_COLUMNS` in `wui/utils/monitoring-lanes.mjs`):
  text filters on agent (id@box), scope, discussion (title and id), issues
  (the keys), origin; choice filters on box, prio, vendor, state, workspace
  (by name, matched on the id), and on Updated and Last active an age
  (within 1 h, within 24 h, over 24 h; Last active against the answer's
  `as_of`, a lane with none matches no age). The one text box over four
  columns is gone. The sort values stay 3.14's (prio 1 first, an empty cell
  last both ways, names with numbers). No sort reads "Updated, newest first".
- The URL (3.15) keeps working: each filter is a parameter named as its
  column (`agent`, `box`, `priority`, ..., `workspace`); an old link's `age`
  reads as `updated`, its `text` is dropped, and neither is written back.
- Refresh takes Clear log's place: on a desktop the tabs' row reads the age,
  Clear filters (while a filter is on), Refresh last; on a phone the age
  stays on the row and Refresh is fixed at the bottom centre above the dock,
  with room under the last card. Every column, the LaneDialog, the deep link
  `?lane=`, the stale line and "n of total" are unchanged.
- A sort or filter picked in a phone sheet stays after the sheet closes.
  Closing steps Back over the sheet's history entry, and vue-router hears
  that popstate before `useMobileStack`'s capture listener (at the window,
  listeners fire in the order they were added; Chrome 154). The route then
  names the entry under the sheet while the address bar keeps the pick.
  When the route lags the address bar, the page has the router follow the
  address bar. The Event log keeps nothing in its URL, so it never hit this.
- No new text key.
- Tests: unit `tests/unit/column-sheet.test.mjs` (the shared rules, the same
  clicks and filters through both tables), `monitoring-lanes-sort-filter`,
  `monitoring-lanes-url`, `event-sheet` (unchanged, green); e2e
  `tests/e2e/monitoring-lanes-like-events.test.mjs` (S1-S4 the same steps on
  both pages at 1440 and 390, R1-R2 Refresh where Clear log is),
  `monitoring-lanes-phone`, `monitoring-lanes-url`,
  `monitoring-head-actions-row`, `monitoring-costs`. Red control: the bundle
  of origin/master fails S1, S3, S4, R1 and R2. The phone specs close a sheet
  with `tests/e2e/lib/sheet-scrim.mjs`: a tap on the scrim above the sheet,
  where a person taps. A click at the scrim's centre landed inside the
  12-row Sort sheet, on Prio. P5 (320, 360, 390) and C63 (390) fail on the
  bundle without the route fix: the sort is gone once the sheet closes.

### 3.28 No close X; the gaps around `>>` are "Monitor" wide (SPL-5396)

Owner HUM-10, t1 9d0d51e9 (2026-11-12): "the close button ( the x ) is not
needed , it should [close] whenever one clicks on any other section in the
section panel" and "there should be as much white space as now the length
of the "Monitor" string is in the Monitoring label, between it and the >>
and once again the same amount of white space till the tabs start".

- `pages/monitoring.vue` renders no `SectionClose` (neither end). The page
  closes the way every route does: a pick of any other section on the rail
  (Issues, Archive, People, Channels, ...) navigates away and unmounts it.
  The Esc close key has no X to click on Monitoring any more. Reporting and
  every other section kept their X then; since SPL-5467 (2026-11-13) no
  section page has one (see the addendum at the top).
- The separator is three spans: a gap, `>>` (`data-test="monitoring-title-mark"`),
  a gap. Each gap (`.section-title-gap::before` in `main.css`) draws the
  word "Monitor" with `visibility: hidden` in the heading's font (weight
  700, `calc(var(--section-tab-fs) + 1px)`), so it is that word's width at
  every font size and zoom, with no pixel constant. The separator's and the
  bar's -12 px margins (SPL-4811, kept) cancel the header gap, so the first
  gap starts at the heading text's end and the second ends on the first
  folder tab's left border (the tab's edge, not its label).
- Phone: unchanged; the heading and the separator are not drawn there
  (CLE-77886), so there is no gap to size.
- Reporting keeps its `"  >>  "` separator (the owner named Monitoring).
- No new text key: the gap word is CSS generated content, never read out
  (the separator is `aria-hidden`) and never copied (`user-select: none`).

| # | case | expected | red control |
|---|---|---|---|
| C140 | desktop 1280: `>>`'s left edge minus the heading text's right edge, minus the width of "Monitor" in the h2's computed font | 0 +-1 px | master: FAILS (the gap is two spaces, not the word) |
| C141 | desktop 1280: the first tab's left border minus `>>`'s right edge, minus that width | 0 +-1 px | master: FAILS (two spaces + 12 px) |
| C142 | 1440: Monitoring shows no close X; Monitoring -> rail Issues / Archive / People / Channels leaves it, the picked section open | 0 X; each pick lands | master: one X |

Tests: e2e `monitoring-costs` C2 (C140, C141) and C4 (no X, both close
button settings), `section-exit` (C142); unit `monitoring-tabs`
("SPL-5396").

### 3.29 Topics looks and behaves like Lanes, Refresh included (SPL-5430)

Owner HUM-10, t1 5804c44c (2026-11-12, msg b65c7989): "The visual layout of
the topics in the monitoring should be quite similar to the visual layout of
the lanes, and it should behave the same way, including the refresh button."

What differed, read on origin/master `ccef654f0`:

| | Lanes (3.27, the reference) | Topics before |
|---|---|---|
| sort control | `SheetHead.vue`: the name is the button, ▲ / ▼ | `SheetSortButton` per column |
| filters | one under every column (`SheetFilterField.vue`) | one text box over three columns, then age, box, vendor and state selects |
| phone | `SheetPhoneBar.vue` (Sort and Filters sheets) over dense cards (3.25) | the names and the filter row above a table that scrolls sideways |
| Clear filters (desktop) | on the tabs' row only while a filter is on, before Refresh | always on the row, disabled with no filter |
| Refresh | last on the tabs' row (desktop), `PhoneDockButton.vue` at the bottom centre (phone) | first on the tabs' row, on a phone too |
| URL | sort, dir and each filter (3.15) | none: a reload or a shared link lost the list |

Now:

- Topics uses the Lanes page's sheet and controls: `SheetHead.vue`,
  `SheetPhoneBar.vue`, `PhoneDockButton.vue` and `utils/column-sheet.mjs`,
  reused, never copied. The read, the minute's poll, the stale marker, the
  rows, their links and their `data-test` names are unchanged.
- Topics' columns (`TOPIC_SHEET_COLUMNS` in `wui/utils/monitoring-topics.mjs`):
  text filters on Discussion (title and id), Lanes (each lane's id@box,
  vendor and state, so it takes the old box, vendor and state selects) and
  Issues (the keys); choice filters on Workspace (by name, matched on the
  id), Channel and Last lane activity (an age: within 1 h, within 24 h, over
  24 h). No sort reads "Last lane activity, newest first".
- The address: the Lanes codec is now `wui/utils/sheet-list-url.mjs`, built
  per sheet from its columns (`LANES_URL_SPEC`, `TOPICS_URL_SPEC`); the sync
  (replace, never push; the phone sheet's Back; the first answer sets an
  unoffered choice back to All) is `wui/composables/useSheetListUrl.ts`,
  moved out of the Lanes page unchanged. Lanes' links, old ones included
  (`age`, `text`), read and write as before.
- A phone reads each topic as a card of three lines: the discussion and its
  last activity; its lane chips and its issue chips (cut, every key in the
  row); the channel and the workspace.
- A row does not open a dialog: the Lanes dialog is one lane's (its console),
  and a topic already links to its discussion and to each lane's row on
  Lanes.
- No new text key.

| # | case | expected | red control |
|---|---|---|---|
| C143 | 1440: Topics has 6 sort names and a filter row, Refresh last on the tabs' row; 390: the phone bar, cards, Refresh at the bottom centre | as Lanes at the same size | master: FAILS (`SheetSortButton`, Refresh in the row on a phone) |
| C144 | `?sort=lanes&dir=desc&lanes=claude&workspace=mock`, then Refresh, then reload | those controls set, one topic, the address kept | master: FAILS (no parameter read) |
| C145 | a filter change, the workspace select, Clear filters, three sort clicks | the address follows, no history entry, the third click drops sort and dir | master: the run stops (no Lanes filter to type in) |

Tests: e2e `monitoring-topics-like-lanes` (C143-C145, T1-T7 at 1440 and
390, Topics and Lanes side by side), `monitoring-head-actions-row` (Topics
now as Lanes: Clear filters only with a filter, a phone's Refresh off the
row), `monitoring-costs` C46, and the Lanes specs (`monitoring-lanes-url`,
`monitoring-lanes-phone`, `monitoring-lanes-like-events`, unchanged and
green); unit `monitoring-topics` (the per-column filters, the codec over
Topics' columns, the page reuses the sheet), `monitoring-lanes-url`
(unchanged).

### 3.30 Bulk Set priority on spec 186's select phase (SPL-6383)

Owner HUM-10, t1 `906c1b28`, msg `5e11eca7` (form `ced5bc93`), answer 2:
"A — Spec 153 section 3.30 first, then row Q13". The build plan
([spec-153-build-plan.md](../../doc/md/spec-153-build-plan.md) v1.0, H2 and
row Q13) asked for this section. Design only: nothing here is built.

Every `file:line` below was read on origin/master `09f137d40`.

#### 3.30.1 What spec 186 hands over

Spec 186 v0.6 section 8.3
([186 8.3](../186-multicast-prompt/spec.md)) builds the topic multi-select
once, as its row M3, and names this action as the select phase's second
user. It leaves four things to spec 153: the action, its route, its
`topic_select` action value and its permission. 186 fixes the rest:

- the selection (`stores/topicSelect.ts`), the bar (`TopicSelectBar.vue`),
  Select by title and "Select all N matching" (186 7.1.6);
- the registration, `useTopicSelect().registerAction({ id, icon, labelKey,
  run(selection) })`, and the rule that a finished action clears the
  selection (186 7.1.6);
- where the boxes show: topic opener cards of the reader's own channels and
  Monitoring -> Topics rows of the reader's own workspace, never another
  workspace's row, a DM card or an `issues` card (186 7.1.6);
- the `topic_select` frame and its resolver `resolveTopicSelector` (186
  7.1.2, row M4). An `action` the hub does not know answers `bad_json` 400.

So this action never reaches another workspace's topic. The operator's
cross-workspace door stays the one-row chooser of 3.22.6 "On a lane"
(row Q5).

#### 3.30.2 The action

- **Registration.** One line registers `{ id: 'priority', icon,
  labelKey: 'topic_priority_bulk.action', run }` with 186's
  bar, after Multicast in registration order. It shows wherever the bar
  shows.
- **The chooser.** `run(selection)` opens `TopicPriorityBulkDialog.vue`
  (new, lazy): the title "Set the priority of {n} topics", the same 1..5
  radio row as the one-topic chooser (`components/TopicPriorityChooser.vue`:
  one named radio group, its look, its hint `topic.priority.hint`) with
  **no value checked**, because the selected topics may differ, and a
  button "Set {n} topics to P{p}", disabled until a value is picked.
  Cancel, Esc or a click outside closes it with nothing written: the
  action is cancelled and the selection stays (186 7.1.6). On a phone it
  is a full-screen sheet, as Multicast's dialog (186 M11).
- **The write.** No bulk route: one `PUT /v1/topics/{task_id}/priority`,
  body `{"priority": p}`, per selected topic, through the client's existing
  `setTopicPriority(taskId, priority)` (`utils/spool-client.mjs:757`), run
  by `runBulk` (`utils/issues-bulk.ts:80`) at `BULK_PARALLEL` = 4 at a time
  (`:17`), as the issues bar runs its per-item calls (186 3.6). The bar's
  progress line reads "{done} of {n}".
- **Each write is a full single set.** The route
  (`hub/topic_priority.go:37-40`, handler `:52`) does what it does for one
  topic, nothing less: it stores the value with who and when, the topic's
  issues and their lanes follow (`followTopicPriority`, `:83`; spec 150
  3.4 item 4), the operator-workspace copy is written when the caller owns
  the operator workspace (`priorityToOperator`, `:84` and `:97`, SPL-5905;
  H1 A, addendum), and every open view gets the `topic_priority` frame.
- **The result.** All written: the result line reads "Priority set to
  {p} on {n} topics" and the action reports finished, so the selection
  clears. Any refused: the topics that were written leave the selection,
  the refused ones stay selected, the action reports not finished, and the
  result line names each refused topic by title with its reason ("Not set
  on {topic}: {reason}", the reason from the answer's token). A second run
  on what is left is the retry.
- **No cap.** A selection has no count limit (186 R2 QTA). 450 topics are
  113 rounds of 4 PUTs.

#### 3.30.3 The action value and the permission

**`topic_select` action `priority`.** The resolver keeps what it keeps for
any action (186 7.1.2: the reader's own scope, `NoIssues`, no DM, no
archived topic, the box owner lock), then applies the PUT's own caller
checks, which are per workspace, not per topic:

| PUT check (`hub/topic_priority.go`) | in `topic_select` action `priority` |
|---|---|
| a signed-in member session (`priorityCaller`, `:111`) | the socket is already a member session (186 7.1.2) |
| billing allows a write (`:121`) | not checked: the frame stores nothing. Each PUT answers 402, and the result line says so |
| a demo visitor never (`:127`, 403 `demo_read_only`) | `ok: false`, `error` = `demo_read_only`, nothing added |
| `notes.send` in the workspace (`s.permit(..., t.ID, ..., rbac.NotesSend)`, `:132`; tenant-wide, no channel) | no `notes.send`: `ok: true` with `topics` empty ("No topic matches") |
| the read door, 404 (`priorityDoor`, `:138`) | the resolver's own scope is that door (186 3.3) |
| the policy "Who can archive topics" (`priorityAllowed`, `:176`; `mayArchiveByPolicy`, `hub/topic_archive.go:172`) | `admins`: a reader who is neither owner nor admin gets `topics` empty. `everyone`: no filter. `starter`: no filter, see below |
| archived, 409 `topic_archived` (`topicOpenDoor`, `:56`) | the resolver already leaves archived topics out (186 M4) |

**The `starter` policy is not filtered in the select.** Under it a reader
who is neither owner nor admin may set only the topics they started.
`store.TopicRow` carries no opening author (`internal/store/view.go:70-84`:
`Parties` and, on Postgres, only the first message's subject), so the
filter would cost a read per topic. The select keeps those topics, and
their PUT answers 403 `not_allowed`, which the result line names. Q13 adds
no new store read for this.

**The permission of the action** is the PUT's, unchanged: the workspace's
members with `notes.send`, under the workspace's archive policy, never a
demo visitor. This section adds no permission, role or cnf key.

#### 3.30.4 Text

New en keys, every key in all 19 locale files (`i18n-parity.test.mjs`):
`topic_priority_bulk.action` "Set priority", `topic_priority_bulk.title`
"Set the priority of {n} topics", `topic_priority_bulk.apply` "Set {n}
topics to P{p}", `topic_priority_bulk.progress` "{done} of {n}",
`topic_priority_bulk.done` "Priority set to {p} on {n} topics",
`topic_priority_bulk.refused` "Not set on {topic}: {reason}". Reused:
`topic.priority.hint`, `topic.priority.label`, the bar's
`topic_select.*` (186 7.1.4). The language check is
`do_spl_lang_review_gct` on these keys before the land; an agy review is
optional (H6 A, addendum).

#### 3.30.5 Cases

All planned. A red control is the check that fails on master today, or the
plant named.

| # | case | expected | red control |
|---|---|---|---|
| C146 | Go, `topic_select` action `priority` as a member with `notes.send`, policy `everyone`: a public channel's topic, a members-only channel the reader is in, one the reader is not in, an archived topic, a DM | exactly the first two | master: `bad_json` (no action `priority`) |
| C147 | the same tenant, policy `admins`: a plain member, then an admin | the member gets `ok: true`, `topics` empty; the admin gets the two | drop the policy filter: the member's answer has two topics |
| C148 | the same tenant, policy `starter`: a plain member who started one of the two | both returned; a run of 2 PUTs stores 1 and the other answers 403 `not_allowed` | filter by author in the select: only one returned, the test fails |
| C149 | a member without `notes.send`; a demo visitor | the first `ok: true`, `topics` empty; the second `ok: false`, `demo_read_only` | drop the `notes.send` check: the first gets the topics |
| C150 | unit, mock client: 3 topics selected, open the action, pick 2, Set | 3 `setTopicPriority` calls with 2, at most 4 at a time; the line reads "Priority set to 2 on 3 topics"; the selection is empty | master: no action registered |
| C151 | unit, mock: of 3, the middle PUT answers 403 `not_allowed` | 2 written; only the middle topic stays selected; the line names it with its reason | clear the selection on any end: the refused topic is no longer selected |
| C152 | unit: open the dialog and close it with Esc; then with nothing picked | no call, the selection unchanged; Set is disabled with nothing picked | check a default value (3): Set is enabled with nothing picked |
| C153 | Go: a bulk run's PUT on a topic with an open issue and a queued ask, by the operator workspace's owner on another workspace's topic | each PUT is a single set: the issue follows, and the operator copy is written (as `TestTopicPriorityOperatorQueue`, `hub/topic_priority_test.go`) | none new: `topic_priority_test.go` stays green |
| C154 | e2e on the mock, 1440 and 390 px: tick 2 topics on Monitoring -> Topics and 1 on a channel page, Set priority, pick 1, Set | the bar shows Set priority after Multicast; each card's badge reads P1; on 390 the dialog is a full-screen sheet; no sideways scroll | master: no Set priority button |

#### 3.30.6 Row Q13

| row | kind | files (only these) | tests and red control | after | cases |
|---|---|---|---|---|---|
| Q13a the `priority` action value | `complex_coding` | `internal/hub/topic_select.go` (the action `priority` and its filter; 186 M4's new file) + `topic_select_test.go`; no `server.go` or `openapi.json` line: a frame's action value, no new route. No UI text | Go on Postgres, C146-C149, C153; red: master answers `bad_json` | 186 M4 | C146-C149, C153 |
| Q13b the action and its dialog | `complex_coding` | new `components/TopicPriorityBulkDialog.vue`; new `composables/useTopicPriorityBulk.ts`; the one registration line next to Multicast's (186 M11's line); `i18n/locales/*.json` (new keys only); new `tests/unit/topic-priority-bulk.test.mjs`; new `tests/e2e/topic-priority-bulk.test.mjs`. `do_spl_lang_review_gct` on the new keys before the land (H6 A) | unit and e2e, C150-C152, C154; red: no button | 186 M3 and M11 (the bar and the registration line), Q13a | C150-C152, C154 |

The plan's row Q13 named "after M3, M4 and Q5". This design needs no Q5
part: it reuses the one-topic chooser's look, not Q5's lanes chooser, and
the PUT it calls is on master today. The holder decides whether to keep
Q5 in the order for the page's sake.

### 3.31 Lanes is the one view of the queue: position, prio that moves it (SPL-6817)

#### 3.31.1 The owner's words, verbatim

Owner HUM-10, t1 topic `e3ea5f2a`, 2026-11-28:

- msg `8d7bc6e7`: "create me a table which shows these positions - 1 to 97 , with their priorities , their topics and their issues"
- msg `be086799`: "aka there is disconnect now between the lanes list and this queue , we must have them in the view in the lanes as a single view and the position must be shown"
- msg `7f43d055`: "I would expect the lanes view in the reporting do show also this info in this table"
- msg `0e6807c8`: "and I should be able to change the posstions by changing the prio"
- msg `3d965dcf` (answer to poll `116c8cc1` "Keep the separate Queue tab too?"): "NO — No: stop the Queue tab, Lanes is the only view"
- msg `97314c6b`: "visually it should be a single line which shows how the ideas and discussoins are assigned to topics and issues and get done and result into features"

**This supersedes 3.22.3's separate Queue tab.** There is no
`/monitoring/queue` page; SPL-6740's tab (row Q4, branch `review/s153-q4`)
does not land. Its route, `GET /v1/operator/fleet-queue` (3.22.3, row Q3),
stays: `do_spl_spawn_queue` and the tests compare against it.

#### 3.31.2 What was measured (origin/master `bcce387c8`)

- **The queued rows never showed.** 3.8 sends a queued ask as a row with
  `agent_id: ""` (`hub/lanes_queued_test.go`, C40 asserts it), and the
  WUI's `fleetLanesOf` dropped every row without an agent id. The rows were
  in the JSON and not on the page.
- **No position.** The store numbers each role's queued asks
  (`askPositions`: the effective prio, the dragged rank, the class except
  inside prio 3, the wait), the numbers `spl_spawn_q_rows` sorts by, but
  `queuedLanes` dropped them.
- **The wrong prio.** `lanesInstancePrio` (3.14 addendum) gave a queued row
  its issues' prio; the queue ranks by the ask's effective prio (own,
  discussion or default, 3.22.6).
- **No ask key, no discussion** on the row (`discussion` is the topic whose
  priority orders the ask; the row's `topic_id` is the resolved
  `dispatch-<topic8>`, often the same).
- **The set call exists:** `PUT /v1/topics/{task_id}/priority` (spec 150
  3.3, `TopicPriorityChooser.vue`), gated by the read door, `notes.send` and
  the workspace's "Who can archive topics"; it copies the operator owner's
  set into the operator workspace (SPL-5905).

#### 3.31.3 The design

One line per row, left to right, the stages the hub has: **discussion ->
issue -> queued n/total -> lane**. A queued row has no agent yet (a dash in
the agent cell) and its Position; a live lane has its agent and a dash for
Position. The last two stages of msg `97314c6b`, **done** and **feature**
(the landed commit, the release), have no source per row today: a lane row
ends with the lane, and a placed ask closes. They come in the follow-up lane
(dispatch ask `16bfafc9`, placement `c002-e3ea5f2a-lanes-pipeline-done-feature`);
this section renders no empty or placeholder cell for them.

**Hub, `GET /v1/operator/fleet-lanes`** (`hub/lanes_queued.go`,
`hub/lanes_queue_prio.go`). Each queued row adds:

| field | value |
|---|---|
| `ask_id` | the ask |
| `position`, `queue_len` | the store's `Position` and `QueueLen` of the orch role: the same numbers `do_spl_spawn_queue` and `GET /v1/operator/fleet-queue` show at that moment (one ordering, `askPositions`; no second sort). Another role's queued ask sends neither and lists after the orch line |
| `class` | ci, refactor, bug, feature |
| `discussion` | the ask's discussion, `""` for none |
| `priority`, `priority_source` | the ask's effective prio and its source `own`, `discussion`, `brief` (the brief's `Priority:`, spec 150 B10b, SPL-8975) or `default` (never the issues' prio of 3.14: a queued row's prio is the one its place ranks by) |
| `prio_set` | true when this reader passes the PUT's gates for that discussion today |
| `prio_lock` | when not: `no_discussion` (no topic priority orders it), `other_workspace` (the discussion is not a topic of the operator workspace this reader opens: a set here would not reach the row the queue reads), `not_allowed` (the role, the billing state, a demo visit or the archive policy refuses), `operator_queue` (on the workspace route, `GET /v1/view/lanes`: the queue's order is set on the operator's Lanes) |
| `issues` | as a live lane's, plus the ask's own `issue_key` when it has one (an od ask; an orch ask carries none today) |

`prio_set` grants nothing: the control calls the PUT that exists and the PUT
decides; a refused save shows its reason. The service account sets nothing.

**Another workspace's discussion (SPL-8677, owner HUM-10, t1 `5f8f3c32`, msg
`801c58c3`).** For an admin of the operator workspace a queued row that would
lock `other_workspace` gets `prio_set` and `prio_via: "ask"`: its Prio select
writes the ask's own priority, `PUT /v1/operator/fleet-asks/{ask_id}/priority`
(3.22.6), not the discussion's, and the table is read again. Any other reader
keeps the lock and its title; a live row keeps its lock. C207, C208. The row keeps reading the operator workspace's own discussion row (3.22.6, SPL-5905 / C417): the ask's own priority is how the admin overrides it.

**WUI, Monitoring -> Lanes** (`utils/monitoring-lanes.mjs`,
`pages/monitoring/lanes/index.vue`):

- `fleetLanesOf` keeps a queued row that has an `ask_id`; its key in the
  table is the ask. Monitoring -> Topics still counts lanes only.
- A **Position** column after State: `n/total`, a dash on a lane. It sorts
  (a dash last both ways) and filters as text, and the URL keeps both, as
  every column (3.15).
- **Prio**: on a queued row with `prio_set`, a 1..5 select at its value.
  A pick calls `setTopicPriority(discussion, n)`, then reads the table again
  at once, so the row shows its new place; a line above the table says
  saved, or why not. A read-only queued prio shows the number, its title the
  lock reason in words; a settable one's title says where the value came
  from.
- 11 new keys under `monitoring.lanes.*` in every locale, checked with
  `do_spl_lang_review_gct`.

#### 3.31.4 Cases

| # | case | expected | red control |
|---|---|---|---|
| C156 | Go, four queued orch asks (a bug with no discussion, two features on two operator topics, one on a uuid that is no operator topic): the lanes route and `GET /v1/operator/fleet-queue` | the same four asks in the same order at the same `n/total` | base `bcce387c8`: no `ask_id`, no position on the lanes route |
| C157 | Go, the same seed: the operator admin PUTs prio 1 on the third row's discussion | that row reads `1/4`, prio 1, source `discussion`, still equal to the queue route | base: no position; the prio is the issues' |
| C158 | Go: `prio_set` / `prio_lock` per row as the operator admin; a product owner under policy `admins` | admin: set on the two operator topics and (SPL-8677) on the topic elsewhere, `no_discussion`; product owner `not_allowed`, the topic elsewhere `other_workspace`, and the PUT refuses them too | base: no field |
| C159 | Go: the queued row's `discussion` and `class` | as queued | base: absent |
| C207 | Go hub (SPL-8677): that row on the lanes route as the operator admin, then the PUT of the ask's priority; as a product owner | admin: the operator workspace's own row 5 from `discussion` (SPL-5905 / C417 unchanged: a home workspace's 1 is not read), `prio_set`, `prio_via` `ask`, after the PUT the ask's 4 from `own`; product owner: `other_workspace`, the PUT 403 | base: `other_workspace` for the admin, no control |
| C208 | e2e, mock `queueask` mode, 1440 and 390 px (SPL-8677): the other workspace's queued row | a select, its title the ask door; set to 1, the PUT of the ask's priority, the row reads 1 from `own` | base: no control on that row |
| C160 | unit: `fleetLanesOf` on a queued row with no agent and an ask id | kept, keyed `ask:<id>`, `2/5`, settable, its source in the title | base: the row is dropped |
| C161 | unit: read-only rows | the lock's words; an unknown lock dropped; a lane has no position | base: no helper |
| C162 | unit: sort and filter by Position on the mock queue | `1/3, 2/3, 3/3` first ascending, reversed descending, lanes last both ways; the text `2/3` keeps one row | base: no column |
| C163 | unit: the mock queue after a set of 1 on its topic | that row `1/3` at 1 from its discussion | base: no queue mode |
| C164 | unit: Topics on the mock queue | counts the lanes only | guard (C): passes on both |
| C165-C169 | e2e on the mock bundle, 1440 and 390 px: places shown; the control set to 1 moves its row to `1/3` and the note says saved; the read-only rows show no control and name their reason; `?sort=position&dir=asc` puts the queue first and stays in the URL; no page error | as stated | base: no queued row on the page |

#### 3.31.5 Row Q14

| row | kind | files | after | cases |
|---|---|---|---|---|
| Q14 the queue in Lanes | `complex_coding` | `hub/fleet_lanes_view.go`, `hub/lanes_queued.go`, new `hub/lanes_queue_prio.go`, new `hub/lanes_queue_position_test.go`; `wui/utils/monitoring-lanes.mjs`, `wui/utils/monitoring-topics.mjs` (lanes only), `wui/utils/spool-client-lazy.mjs` (the mock's priorities), `wui/pages/monitoring/lanes/index.vue`, `i18n/locales/*.json` (new keys only), new `tests/unit/monitoring-lanes-queue.test.mjs`, new `tests/e2e/monitoring-lanes-queue.test.mjs`, the lanes unit tests the new column touches | c002-af921177-lane-prio-always (3.14 addendum) on master | C156-C169 |

### 3.32 Done and feature: a lane that ended stays a row (SPL-6827)

#### 3.32.1 The owner's words, verbatim

Owner HUM-10, t1 topic `e3ea5f2a`, 2026-11-28:

- msg `97314c6b`: "visually it should be a single line which shows how the ideas and discussoins are assigned to topics and issues and get done and result into features"
- msg `be086799`: "we must have them in the view in the lanes as a single view and the position must be shown"

3.31 built the stages the hub had (discussion -> issue -> queued n/total ->
lane). This section adds the last two, **done** and **feature**.

#### 3.32.2 What was measured (origin/master `a9111a9a7`)

- **An ended lane's row is still in the hub.** Exit-clean's `lane-map.sh
  done` sets the lane row's state to `done`; the row stays readable for
  `store.LaneDoneTTL` (7 days) before a write prunes it. The Lanes route
  dropped it (active = state live), so it vanished from the table.
- **The landed commit and its release are in the hub too.** Workflow 26
  (called by 16 on every master push) ingests each master commit as a
  release note: its kind and area (the subject's type and scope), the issue
  keys its message cites (`issue_keys`, rdb 0261) and, once a deploy tags
  it, its version, the first v-tag that carries it (spec 065 4.2). On prd,
  `GET /v1/release-notes/<sha>?scope=platform`, n=3: `45c5d684` feat
  `api, SPL-6817` keys [SPL-6817] version `v5.0.2-c4`; `a743bb4f` feat
  `wui, SPL-6817` `v5.0.2-c4`; `a9111a9a` fix `utl, SPL-6812` version null
  (in no tag yet).
- **Not picked:** the closer's done comment on the issue (free text, to
  parse); git tags (the hub has no repo); `do_release_note_link` (a box-side
  shell action).

So one source per stage, every one already in the hub:

| stage | source |
|---|---|
| ended lane | its lane row, state `done`, written within the window |
| done | the newest release note of the operator workspace that cites the lane's own issue key and closes it by the subject rule of the closer (`issue-close-landed.py`): a `fix`, `feat`, `perf` or `refactor` subject with the key in its scope. A commit that closes only by a `Closes:` trailer is not counted: the note keeps no trailer |
| feature | that same note's version. A lane whose newest landing is in no tag yet shows done, never an older commit's tag |

#### 3.32.3 The design

**Hub, `GET /v1/operator/fleet-lanes?ended=<hours>`** (`hub/lanes_ended.go`,
`store/release_note_landed.go`). `ended` is whole hours, 0..168 (the TTL),
default 24; anything else is a 400; 0 sends no ended row. After the queued
rows, the operator workspace's own lane rows with state `done` written
within the window, newest end first, each with its links (topic title,
issues, origin issue, workspace) as a live lane's, and:

| field | value |
|---|---|
| `state` | `feature` (landed, in a release), `done` (landed, in no release yet) or `ended` (no commit closes its issue: dropped, superseded, or not landed) |
| `landed_sha` | the landed commit, full sha (feature and done) |
| `release` | the version that carries it, the full tag (feature) |

One release note read per answer (`LandedNotes`: the cited keys, committed
since the window start minus the TTL). Another workspace's own lanes (3.17)
and the workspace route `GET /v1/view/lanes` (3.6) stay live only; the lane
console (3.20) reads live rows only.

**WUI, Monitoring -> Lanes** (`utils/monitoring-lanes.mjs`,
`pages/monitoring/lanes/index.vue`):

- State shows Feature, Done or Ended in words.
- Two columns after Origin issue: **Landed** (the sha's first 8, linked to
  `/releases/<sha>`) and **Release** (the version, linked to
  `/releases/<version>`), a dash on any other row (a phone: empty). Both
  sort (an empty cell last both ways) and filter as text, and the URL keeps
  both, as every column (3.15).
- An **Ended lanes** select above the table: None (the default, 3.37),
  Last 24 h, 72 h, 168 h. The address keeps it as `?ended=<hours>`; the
  default (`0`) writes no parameter; a value not offered reads as the
  default. The workspace route sends no ended lane, so a member does not see
  the select.
- Monitoring -> Topics and the agent card read the fleet route with
  `ended=0`: they count and list live lanes only, as before.
- 8 new keys under `monitoring.lanes.*` in every locale, checked with
  `do_spl_lang_review_gct`.

#### 3.32.4 Cases

| # | case | expected | red control |
|---|---|---|---|
| C170 | Go: an ended lane whose key a `feat(api, KEY)` note in `v5.0.2-c4` cites | state feature, its sha, `v5.0.2-c4` | base `a9111a9a7`: no ended row |
| C171 | Go: an ended lane whose newest landing (`fix`) is in no tag, an older `feat` of the same key in `v5.0.1-c4` | state done, the newest sha, no release | base: no ended row |
| C172 | Go: an ended lane whose key only a `test(...)` subject and another key's `feat` cite; one with no key | both state ended | base: no ended row |
| C173 | Go: the window | default 24 h keeps the 1 h old row, not the 30 h one; `ended=48` both; `ended=0` none; `x`, `-1`, `169`, `1.5` a 400 | base: 200 for each |
| C11 | Go: the active rule's case, a done row written a minute ago | the last row, state ended; the live rows as before | base: absent |
| C174 | unit: `fleetLanesOf` keeps `landed_sha` (40 hex only) and `release`; the two release paths | as stated | base: no fields |
| C175 | unit: Landed and Release follow Origin issue, before Updated | as stated | base: no column |
| C176 | unit: the mock pipeline at 24 h, 72 h, 0 | feature and done last; then the ended one too; none | base: no mode |
| C177 | unit: sort and filter by Landed, Release, State done | the released row first both ways; the text keeps one row | base: no column |
| C178 | unit: `?ended` read and written | default 24, unoffered values read as 24, the default writes nothing, other parameters kept | base: no helper |
| C179 | unit: `readLanes` passes the window to the fleet route only | as stated | base: no argument |
| C180-C183 | e2e on the mock bundle, 1440 and 390 px: feature and done rows with their links at 24 h; the select at 72 h shows the ended row and the URL keeps `ended=72`; `?ended=0` shows none; no page error | as stated | base: no ended row on the page |

#### 3.32.5 Row Q15

| row | kind | files | after | cases |
|---|---|---|---|---|
| Q15 done and feature | `complex_coding` | new `store/release_note_landed.go` (+ test), new `hub/lanes_ended.go` (+ test), `hub/fleet_lanes_view.go`, `hub/lane_console.go` (live rows only), `hub/openapi.json`; `wui/utils/monitoring-lanes.mjs`, `wui/utils/spool-client-lazy.mjs`, `wui/pages/monitoring/lanes/index.vue`, `wui/pages/monitoring/topics/index.vue` and `wui/pages/monitoring/agents/[id].vue` (ended=0), `i18n/locales/*.json` (new keys only), new `tests/unit/monitoring-lanes-ended.test.mjs`, new `tests/e2e/monitoring-lanes-pipeline.test.mjs`, the lanes unit tests the new columns touch | Q14 on master | C170-C183 |

### 3.33 Rows Q4-Q11 re-planned onto the Lanes tab (SPL-6836)

The owner stopped the Queue tab: HUM-10, t1 `e3ea5f2a`, msg `3d965dcf`
(2026-11-28 11:09:43Z, answer to poll `116c8cc1` "Keep the separate Queue
tab too?"): "NO — No: stop the Queue tab, Lanes is the only view". It
reverses answer 1 of form `cbf26da2` (2026-11-06, "A separate Queue tab
next to Lanes"); answers 2 (requests and plans together) and 3 (drag a
request to an exact position) are not reversed by it. Section 3.31 (row
Q14, SPL-6817) put the queue's rows, their `n/total` and a prio control in
the Lanes table. This section moves the open rows of 3.22.11 there. It
re-words nothing in 3.31. Where a row below and 3.22.11 differ, this
section holds; 3.22.11 stays as the v1.x text.

#### 3.33.1 What was read (origin/master `1dfd685d4`)

- Landed: Q1 (SPL-6736, `92a273e4a`), Q2 (SPL-6396, `208cb3e35`,
  `d9030330e`), Q3 (SPL-6596, `4609bb49e`), Q8 (SPL-6597, `500501d5d`),
  Q9 (SPL-6381, `17296f20a`), Q14 (SPL-6817, `45c5d6848`, `a743bb4fb`).
  Q12 (SPL-6382, `fcbaa79fd`, `fba94269d`).
- No `csi-spl-wui/src/pages/monitoring/queue/` and no
  `utils/monitoring-queue.mjs` exist; `pages/monitoring/` holds agents,
  boxes, costs, events, file-streams, invoices, lanes, tokens and topics.
- The ask routes exist: `PUT /v1/operator/fleet-asks/{ask_id}/priority`
  and `.../position` (`hub/fleet_ask_order.go:47-48`, Q2), and
  `GET /v1/operator/fleet-queue` (`hub/fleet_queue_view.go:73`, Q3).
- No lane priority route: `grep -n '"PUT /v1/operator' hub/*.go` lists no
  `fleet-lanes/.../priority`. No `fleet_queue_plans.go`,
  `workspace_queue_view.go`, `fleet_flow.go` or `spl-flow-daily.func.sh`.
- The Lanes Prio cell is a control only on a queued row with `prio_set`
  and a discussion (`lanePrioSettable`, `utils/monitoring-lanes.mjs:120`);
  it calls `setTopicPriority` (`pages/monitoring/lanes/index.vue:325`). A
  live lane's prio is read only.
- The workspace route `GET /v1/view/lanes` already sends a workspace's
  queued asks on its own topics (3.8, C40), each with its position and prio
  and the lock `operator_queue` (`hub/lanes_queue_prio.go:27`, 3.31.3).

#### 3.33.2 Per row

**Q4, the Queue tab: superseded** by Q14 (3.31), owner msg `3d965dcf`.
SPL-6740 ended `diss` and its branch `review/s153-q4` does not land. Its
cases C105-C107 are dropped: no `queue` entry in `MONITORING_TABS`, no
page. What Q4 carried that still matters went to Q14 (the rows, their
position, the prio) or to a row below (the placer's last tick, Q11).

**Q5, the chooser on a request and on a lane: kept, changed.** Still makes
sense: Q14 sets the prio only of a queued row whose discussion the reader may
set; the owner asked that "the priority of the lanes and the future plans
and request must be setable via the ui" (msg `fdff1189`). What is left:

- a queued row on the operator route locked `no_discussion` or
  `other_workspace` gets the same 1..5 select, and the pick calls the ask's
  own `PUT /v1/operator/fleet-asks/{ask_id}/priority` (built, Q2; operator
  admin only, as the route itself is). Its title says it sets this request
  only. A `not_allowed` row stays read only: the own PUT must not get round
  the archive policy that refused the discussion. The workspace route's
  `operator_queue` rows stay read only (3.31). This replaces, for
  `no_discussion` and `other_workspace` only, the 3.31.3 line "a read-only
  queued prio shows the number" and the read-only half of C165; 3.31 stays
  as written, C184 holds the new behaviour;
- a live lane's Prio cell becomes the chooser of 3.22.6 "On a lane": a lane
  with a discussion writes that topic's priority, one with only its own
  issue writes the issue's, a role seat or `BOX-n` row has none. New
  `PUT /v1/operator/fleet-lanes/{agent_id}@{agent_box}/priority`, operator
  admin.

Files: new `hub/fleet_lane_priority.go` + `_test.go`; one line in
`hub/server.go`; `hub/openapi.json`; `wui/pages/monitoring/lanes/index.vue`
(the Prio cell only); `wui/utils/monitoring-lanes.mjs` (`lanePrioSettable`
and which call a row's pick makes); `wui/utils/spool-client-lazy.mjs` (the
two calls and the mock); `i18n/locales/*.json` (new keys only);
`tests/unit/monitoring-lanes-queue.test.mjs`,
`tests/e2e/monitoring-lanes-queue.test.mjs`. After: Q14 on master. Cases:
C114 kept; C184, C185 new.

**Q6, drag: kept, changed.** Still makes sense: `3d965dcf` stops the tab,
not answer 3 of `cbf26da2`, and the route is built (Q2). On Lanes the table
sorts and filters by any column (3.15), so the rows on screen are not always
the queue's line. The move's two neighbours are therefore taken from the
orch line by `position`, never from the rows' order on screen:

- Move up, Move down and "Move to position" (a number) on every queued orch
  row with a position, in any sort and filter, on desktop and in the phone
  card (3.25);
- the mouse drag handle only while the table is sorted by Position ascending
  and no filter hides a queued row; otherwise no handle, and its title says
  why;
- a `stale_position` 409 re-reads the table and says so above it, as the
  Prio note does (3.31.3);
- the operator route only: no move on the workspace route (3.22.3: a
  position orders other workspaces' work).

Files: `wui/pages/monitoring/lanes/index.vue`; `wui/utils/monitoring-lanes.mjs`
(the neighbours from `position`, the handle rule); `wui/utils/spool-client-lazy.mjs`
(the call and the mock's move); locale keys; the two Q5 test files. After:
Q5 (one page, one Prio cell). Cases: C115 through the page; C186 new.

**Q7, Plans read: kept, changed.** Still makes sense: the owner's "requests
and plans together from the start" (answer 2) is not reversed, and msg
`97314c6b` asks for one line from discussion to issue to lane. A plan is
that line's issue stage before a request exists. On Lanes it is a row of
state `planned`: issue, discussion, epic, prio and age; no agent, no
position, no lane. 276 open issues would bury the lanes, so a **Plans**
state filter is off by default and the page reads the route only while it
is on (50 rows by priority then age, then "show more", as 3.22.5). The
plan's prio is read only here; its issue link opens the issue, whose
priority door exists (3.22.5). Monitoring -> Topics still counts lanes only.

Files: new `hub/fleet_queue_plans.go` + `_test.go`; one line in
`hub/server.go`; `hub/openapi.json`; `wui/pages/monitoring/lanes/index.vue`
(the filter and the read); `wui/utils/monitoring-lanes.mjs` (the `planned`
rows); `wui/utils/spool-client-lazy.mjs` (the call and the mock); locale
keys; a new `tests/unit/monitoring-lanes-plans.test.mjs` and the Q5 e2e
file. After: Q6 (the page). Cases: C108, C109 kept; C110 changed: an issue an
ask holds is a queued row only, an issue a live lane holds is no planned
row; C164's guard covers `planned` rows too; C187 new.

**Q8b, workspace readers: dropped** (owner msg `3d965dcf`). Its new route
`workspace_queue_view.go` and the tab rule served the Queue tab only. A
workspace's owners and admins already read the requests on their own topics
in their Lanes tab, with position and prio (3.8 C40, 3.31 `operator_queue`),
and set their discussion's priority through the topic's own door (spec 150
3.3). Nothing of Q8b is left to build.

**Q10, the flow record: unchanged.** It touches no tab: the placer, the
push action, `do_spl_flow_daily`, the rdb table, `hub/fleet_flow.go` (the
PUT and the GET of H5 A) and the cron manifest. Its "after Q3" is met (Q3
landed). C123 as written.

**Q11, the flow view: kept, moved.** Still makes sense: msg `469bc55e` "I
want to be able to see that queue and why things are getting slower" is
not reversed. A day of flow is not a lane, so it is no row of the Lanes
table: a **Flow** block under the table, collapsed by default, operator
route only. Its header is the placer's last tick (`fleet_place_state`,
3.22.8, the line Q4 would have shown); opened, it reads Q10's GET and shows
the 30-day table of 3.22.8, numbers only. Its code is loaded when it is
opened, so the initial download does not grow (C20's rule).

Files: new `wui/components/monitoring/LanesFlow.vue`; new
`wui/utils/monitoring-flow.mjs` (with its mock, as `monitoring-lanes.mjs`
holds its own); `wui/pages/monitoring/lanes/index.vue` (one lazy mount);
`wui/utils/spool-client-lazy.mjs` (the call); locale keys; a new
`tests/unit/monitoring-flow.test.mjs`; a new
`tests/e2e/monitoring-lanes-flow.test.mjs` (a new e2e file: run
`node --test tests/unit/e2e-shard-pack.test.mjs` before the push). After:
Q10 and Q7 (the page). Cases: C124 kept, on the Lanes tab; C188 new.

Every row with UI text (Q5, Q6, Q7, Q11) checks its new keys with
`do_spl_lang_review_gct` before the land (H6 A); agy is optional.

#### 3.33.3 New cases

| # | row | case | expected | red control |
|---|---|---|---|---|
| C184 | Q5 | unit + e2e, mock queue, operator route: a `no_discussion` and an `other_workspace` row | each a 1..5 select; a pick calls the ask's own priority PUT, the row reads its new place, source `own`; a `not_allowed` row has no control | base `1dfd685d4`: no control on a locked row |
| C185 | Q5 | Go: the lane PUT as an operator admin on a lane with a discussion, one with only its own issue, a role seat; as a member | the topic's priority; the issue's; the role seat refused with nothing written; a member 403 | base: no route |
| C186 | Q6 | e2e, 1440 and 390 px: Move up on `2/3` while sorted by Agent; the drag handle sorted by Position ascending, and absent sorted by Agent | the row reads `1/3`; the move PUT carried the orch line's neighbours, not the screen's; no handle out of Position order | base: no move control |
| C187 | Q7 | e2e, mock: the Plans filter off, then on | off: no `planned` row and no plans read; on: the planned rows after the lanes, issue and discussion links, a dash for agent and position | base: no filter |
| C188 | Q11 | e2e, mock: the Flow block | collapsed with the last tick's line; opened, 30 day rows, a partial day marked, no sentence of cause; its chunk absent from the initial download | base: no block |

#### 3.33.4 Order

Q5, then Q6, then Q7, then Q11: one page, one Prio cell, the locale files.
Q10 at any time (no page). Q11 after Q10 and Q7. The follow-up lane of 3.31.3
(ask `16bfafc9`, done and feature stages; SPL-6827) touches the same page: whichever
is placed later lands after the earlier one.

#### 3.33.5 Rows Q5-Q11, as now planned

| row | state | kind | after | cases |
|---|---|---|---|---|
| Q4 | superseded by Q14, SPL-6740 `diss`, msg `3d965dcf` | - | - | C105-C107 dropped |
| Q5 chooser on a request and a lane | open | `complex_coding` | Q14 | C114, C184, C185 |
| Q6 drag | open | `complex_coding` | Q5 | C115 (page), C186 |
| Q7 Plans as `planned` rows | open | `complex_coding` | Q6 | C108-C110, C164 (guard on `planned` rows), C187 |
| Q8b workspace readers | dropped, msg `3d965dcf` | - | - | - |
| Q10 flow record | open, unchanged | `complex_coding` | Q3 (landed) | C123 |
| Q11 the Flow block | open | `simple_coding` | Q10, Q7 | C124, C188 |

### 3.34 A Live row's Prio is a control (SPL-6994)

#### 3.34.1 The owner's words, verbatim

Owner HUM-10, t1 topic `202514b9`, 2026-11-30, with a screenshot of
Monitoring -> Lanes (Live rows show a plain number in Prio; Queued rows show
the 1..5 select):

- 23:06:23Z, msg `c25f5951`: "also the live rows in the lanes must have setable priority"
- 23:07Z, msg `9053d274`: "and the chaning of a topic's priority should be reflected to it's lanes as well"

Owner HUM-10, t1 topic `b9e4d0f4`, msg `72f12378`, with a screenshot of
`/monitoring/lanes?sort=priority&dir=asc`:

- "it should be also sorted by default by prio as follows"

#### 3.34.2 What was measured (origin/master `7e8877c50`)

- `lanePrioSettable` (`wui/utils/monitoring-lanes.mjs`) was true only for a
  queued row; a Live row got the plain number.
- The hub (`hub/fleet_lanes_view.go`) set `discussion`, `prio_set` and
  `prio_lock` on queued rows only (`queuedPrioSettable`, 3.31). A Live row's
  `priority` is `lanePrio` (3.14 addendum): a role seat 1; else the highest
  of its live issues; else the owner's default 3.
- The second sentence already held for a lane whose issue links the topic:
  `PUT /v1/topics/{task_id}/priority` calls `followTopicPriority` (spec 150
  3.4 item 4), which moves the open issues linking the topic, and
  `lanePrio` reads them. C190 proves it on the route; it was green before
  this section's code (the red control removes the follow call).
- A URL with no `sort` showed the hub's order (live, newest write first,
  then the queue, then the ended lanes).

#### 3.34.3 The design

**Hub, `GET /v1/operator/fleet-lanes`.** A Live lane row with a topic, not a
role seat, whose reader may set that topic's priority today (the 3.31
queued `prio_set` rule, the same lock reasons) carries `discussion` = its
topic and `prio_set: true`. The check is `queuedPrioSettable`'s, run on the
Live rows too (`liveDiscussion` leaves them at `operator_queue` for it); no
new route, no new store write, no migration. Read only, with `prio_lock`:

| lock | when |
|---|---|
| `role_seat` | a role seat: its prio is always 1 (3.14 addendum) |
| `no_discussion` | the lane names no topic |
| `other_workspace` | its topic is not one the reader opens in the operator workspace |
| `not_allowed` | the reader may not set it (role, billing, demo, archive policy) |

**WUI, Monitoring -> Lanes.** `lanePrioSettable` takes a Live row too (not a
role seat, a discussion, `prio_set`); one setter serves both kinds of row.
The save is the same `PUT /v1/topics/{topic}/priority`, which follows to the
topic's issues and so to the lane (spec 150 3.4 item 4); then the table is
read again. A read-only Live prio's title says why (the lock in words).

When the row read again is not at the value set, the note line says so,
never a silent no-op: a lane's prio is the highest of its live issues, so
when ANOTHER of its issues (another topic) is higher, the note names that
issue ("Priority 2 saved; SPL-4421 keeps this lane at 1"); when none of its
issues carries the lane's prio (no issue of the lane links the topic), the
note says the lane stays where it is because none of its issues follows that
topic. 4 new keys under `monitoring.lanes.*` in every locale, checked with
`do_spl_lang_review_gct`.

**The default sort.** Owner HUM-10, t1 `b9e4d0f4`, msg `72f12378`: "it
should be also sorted by default by prio as follows". A URL with no `sort`
shows Prio ascending, 1 first, exactly as `?sort=priority&dir=asc`; ties
keep the hub's order within a prio, a row with no prio is last. The head
marks Prio ▲, the phone sort bar names it (Prio, 1-9). A column name's
click starts from the sort shown: ▲, ▼, then back to this default, which
the URL keeps as no `sort`; from the default, Prio goes ▼ first. A URL that
names a sort still wins, so shared links keep working.

**Q5 (3.33.2).** This section is the "a lane with a discussion writes that
topic's priority" half of Q5's Live chooser, through the existing topic
PUT instead of a new lane route. Q5's other parts (a lane with only its own
issue, the locked queued rows) stay open there.

#### 3.34.4 Cases

| # | case | expected | red control |
|---|---|---|---|
| C189 | Go: four live lanes (one on an operator topic, the role seat c-002, one with no topic, one on a uuid that is no operator topic) as the operator admin; a product owner under policy `admins` | admin: `prio_set` and `discussion` on the first; `role_seat`, `no_discussion`, `other_workspace`; product owner `not_allowed`, and the PUT refuses them too | `liveDiscussion` not called: no field on any live row |
| C190 | Go, the owner's second sentence: PUT the topic's priority 2 | the live lane on it reads 2, source `issue` | the follow call removed from the PUT: the lane stays 3 |
| C191 | unit: `lanePrioSettable` and the title on live, queued, role seat, no-topic, locked and ended rows | settable on the live and queued rows the hub opened only; each lock in words | base: false on every live row |
| C192 | unit: `lanePrioHeld`; the mock `liveprio` mode after a set of 2 | null at the value set; else the issue at the lane's prio, `''` for none; c-493 held by SPL-4421 | base: no helper, no mode |
| C193 | unit: no sort | equals `priority asc`, ties in the hub's order, no prio last; the cycle from the default; the phone words | base: the hub's order |
| C194-C198 | e2e on the mock bundle (`liveprio`), 1440 and 390 px: no query shows the prio-1 rows first and writes no sort; c-492's select set to 2 reads 2 after the refresh; c-493 set to 2 stays 1 and the note names SPL-4421; the role seat and the no-topic lane have no select and a title; no page error | as stated | base: no select on a live row, the hub's order |

#### 3.34.5 The chain in the database (SPL-8085)

The owner, HUM-10, t1 `343d150f`, 2026-12-15: "the lanes priority is NOT
updated , when the user changes the priority in the topics and it MUST
change dynamically" (msg `1c1631e5`); "once the user changes the priority
in the topics level , it MUST get reflected to the wole chain - discussion
- linked inssues , lanes , use db triggers for this implmentation" (msg
`4302970b`); "if not they must be linked on the db level" (msg `b32c65f9`).

**Measured on prd** (read only, 2026-12-15 ~15:40Z, origin/master
`dbad446e7`): C190 held only for an issue that links the lane's topic. Lane
c-121's topic (a csitea topic, op copy in t1) was set to 3; its issue
SPL-8062 linked another topic only, stayed 5, and the Lanes tab showed 5 (the
same for c-047 and c-049: topic 2, SPL-7712 at 5). A lane named its topic
and issue only as text, so nothing joined them. And a queued ask
`dispatch-<topic8>` for another workspace's topic had no `discussion`, so it
ranked at the default whatever the owner set.

**The design** (rdb `0390_topic_priority_chain.sql`):

- **The link.** `fleet_lanes` gets `topic_task` (uuid) and `issue_number`
  (int), generated from `topic` and `issue_key`, and an index on
  `(tenant_id, topic_task)`. No writer changes.
- **The trigger** `topic_priority_chain`, after every set of
  `topic_priorities` (the PUT, the operator copy, an inherit), in that row's
  workspace: every open issue that links the topic or is the issue of an
  open lane (live or paused) on it takes the highest set priority of all its
  topics (links and lanes); the issue history records the setter. Every
  waiting ask (open, acked, queued, paused) with no discussion whose topic is
  `dispatch-<topic8>` takes the topic as its discussion, unless another set
  topic of the workspace starts the same; the queue then ranks it on the
  topic's priority at once.
- **Manual changes are kept: the last change wins** (spec 150 3.4 item 4
  v1.3, 3.22.6 here). An issue whose own change (`priority_set_at`) is as
  new as every set row of its topics or newer keeps its own priority; an ask
  whose own priority is newer keeps it. Done and diss issues never move, a
  role seat stays 1.
- **An unstamped issue counts its creation only at a chosen priority**
  (rdb 0446, SPL-8291; c-001 ruling f6c3db50): with `priority_set_at` NULL,
  the issue's own change is its `created_at` when it was created at a
  priority other than the default 5 and has no priority event since; at the
  default it follows its topics. The same rule in the trigger
  (`issue_priority_own_at`), the Memory twin and the hub's sweep
  (`ownNewerThan`, a creation never sets a topic).
  prd 2026-12-17: SPL-8258, created at 1 after its topic's set to 2, keeps 1;
  SPL-8280, created at 5 after the owner's set to 1, follows to 1. Known
  limit: an issue deliberately created at 5 reads as the default.
- **The hub agrees with the trigger**: the follow and the 5-min sweep read
  the lane's topic as a link of its issue (`addLaneTopicLinks`), so the sweep
  never moves the issue back; a spread never writes a lane's topic, so an
  agent's own change of its issue never sets the owner's discussion through
  its lane. A new ask resolves `dispatch-<topic8>` from the workspace's set
  priority rows when no topic of its own workspace starts with it
  (`askDiscussion`). The Memory store does the same in Go
  (`store/topic_priority_chain.go`).
- **The WUI** reads the lanes on its minute's refresh and after its own set;
  no cache keeps the old value, so it is unchanged. The note of 3.34.3 for
  "none of its issues follows that topic" now applies only to an issue with a
  newer own change.

| # | case | expected | red control |
|---|---|---|---|
| C203 | store, Memory and Postgres: issues linked to topic A, carried only by a live lane on A, with a newer own change, done, linked to A and B (B = 2), carried by a done lane; a queued ask `dispatch-<A8>` with no discussion; A set to 4, then 1 | 4, 4, own kept, 5, 2, 5; then 1 for the two-topic and the own issue; the lane issue's last event is priority -> 1 by the setter; the ask's discussion is A at priority 1 | no 0390 / no Memory twin: the lane issue stays 5, the ask has no discussion |
| C204 | hub: a lane's issue linking only the default discussion, PUT its lane topic 2, then the sweep | the issue and the lane read 2; the sweep changes nothing | no 0390 (Postgres): issue and lane read 5 |
| C205 | hub: asks `dispatch-2405a5ac` (only a set priority row in the workspace) and `dispatch-<two set rows>` | the first takes the topic and ranks at its 1; the second has none | no fallback: no discussion, rank 3 |
| C206 | store, Memory and Postgres; hub sweep: a topic set at t0, written after issues created at t0+5h at 5, at 1, at 3 then moved to 1 unstamped, and at t0-5h at 5 and at 1; the topic set to 2 | 2, 1, 2, 2, 2; the sweep's dry run lists only the default issue, and its apply keeps the chosen one at 1 and the topic at 2 | 0390 alone, or ownNewerThan on the stamp only: the issue created at 1 goes 1 -> 2 |

### 3.35 Monitoring opens on the Lanes tab (SPL-6995)

The owner, HUM-10, t1 `b9e4d0f4`, msg `84c89759` (2026-11-30 23:1xZ, with a
screenshot of `/monitoring/lanes`, whose bar read Agents, Boxes, Events,
Tokens, Lanes, Topics, File streams, Invoices):

> "the first tab when opening of the monitoring should be the lanes tab"

It supersedes SPL-1991 Q1 A ("Agents comes first and is where /monitoring
lands") for the landing tab only; the rest of Q1 A (no Overview tab, the
summary strip) holds.

- **Order**: Lanes is the first tab of the bar, on a desktop and on the
  phone strip; the others keep their order after it: Lanes, Agents, Boxes,
  Events, Tokens, Topics, File streams, Invoices
  (`MONITORING_TABS` in `csi-spl-wui/src/utils/monitoring-tabs.mjs`).
- **Landing**: `/monitoring` lands on the first tab THIS reader sees,
  `monitoringLandingPath(who)` = `visibleMonitoringTabs(who)[0]`: Lanes for
  whoever sees Lanes (3.6: an operator admin, the workspace's owner or an
  admin; SPL-5181: the operator workspace's product owner), Agents for a
  plain member. Never a tab the reader cannot see, so never a 403 on landing.
  `MONITORING_DEFAULT_PATH` is now the tab every reader sees (Agents).
- **When**: `pages/monitoring.vue` redirects only once `/v1/view/me` has
  answered (its `meRead` flag), never before: until then an owner reads as a
  plain member and would land on Agents. A failed me read lands on Agents,
  the tab everyone sees. The operator admin's console probe is not waited
  for: it runs only for a reader whose role is admin (or unknown), and an
  admin is staff, so me alone already shows Lanes.
- **Bounded wait** (SPL-7045, N2 of SPL-6995): the wait on me is never
  forever. `monitoringMeWait(access.load(), signal)` (`monitoring-tabs.mjs`,
  on the WUI's `boundedWait` of `utils/i18n-more-boot.mjs`) ends when the
  read settles or after `MONITORING_ME_WAIT_MS`, the boot read budget
  (`BOOT_READ_TIMEOUT_MS` in `utils/fetch-timeouts.mjs`, 10 s), whichever
  is first. A read with no answer by then lands as a failed one, on Agents;
  before, bare `/monitoring` kept an empty body for good. Leaving the page
  first aborts the wait: its timer is cleared and nothing is set on the
  unmounted page.
- **Links**: the rail's Monitoring entry and every other `/monitoring` link
  go through `/monitoring`, so they follow; unchanged.
- **Cases**: unit `csi-spl-wui/tests/unit/monitoring-tabs.test.mjs` (the
  order; the landing per reader: owner, admin, operator admin, product
  owner, and the CONTROL plain member on Agents); e2e (mock)
  `csi-spl-wui/tests/e2e/monitoring-landing.test.mjs` at 1440 and 390: an
  admin's `/monitoring` lands on `/monitoring/lanes` with Lanes first and
  current, `/fi/monitoring` on `/fi/monitoring/lanes`; a member's on
  `/monitoring/agents`, bar Agents, Boxes, Events, no refused lanes read.
  SPL-7045: unit, a me read that never settles ends the wait at the bound
  (a hand-fired timer), an answer or a failure ends it at once, and an
  abort clears the timer and leaves the wait unresolved; e2e case
  3, a mock me that never answers (`spool.mock.me.hang`) lands on
  `/monitoring/agents` within 15 s (CONTROL, before the fix: still on
  `/monitoring` at 15 s, 1440 and 390).

### 3.36 Workspace first, Scope last, tight Box/prio and pos, Issues at most 30vw, striped rows (SPL-6996)

The owner, verbatim (HUM-10, t1 `5b4dde68`, 2026-11-30 23:4xZ, with a
screenshot of `/monitoring/lanes?sort=priority&dir=asc&state=live`):

- msg `8f1c2f5e`: "fix the lane listing ui as follows :"
- msg `d9cca925`: "the workspace should be the first col ..."
- msg `b7ef1f20`: "three should not be so much white space between the box
  and the prio values in the cols"
- msg `7e138740`: "also too much empty space in before the Position , use the
  \"pos\" in the col name only"
- msg `53805809`: "the scope column should be at the end"
- msg `b44fd055`: "the width of the issues column must be no wider than 30%
  of the width of the whole screen ..."
- msg `642afed7`: "also the rows should be alternating the same way the
  events listing is"

This supersedes 3.13's "the column stays last" (SPL-4705) for the column
order only; the Workspace filter (a select of the answer's workspaces by
name, matching the row's id; since SPL-8706 also every workspace of the
viewer) is unchanged.

- **Order** (`LANE_SHEET_COLUMNS`, `utils/monitoring-lanes.mjs`): Workspace,
  Agent lane, Box, prio, Agent type, State, pos, Discussion, Issues, Origin,
  Landed, Release, Updated, Active, Scope. The header, the filter row and
  the cells follow it; the sort, the URL and the phone bar read the same
  list. The workspace route (a member, no box) shows Workspace first too.
  The phone card (3.25) places each cell by its own `order`, so it is
  unchanged.
- **Box and prio sit close**, and so do **State and pos**: the band between
  them came from the filter row (`.sheet-filter`, `min-width: 5rem` under
  every name, so each column was at least 5 rem plus padding, wider than a
  box name or a 1..5 digit) and from the numeric cells' end alignment (the
  prio and the position sat at the far right of their column). Four
  filters are narrower (3.5 rem): Box, prio, State and pos; the State filter
  too, else the State to pos gap stays above 100 px. The prio and pos values
  start at the column's start; no other column's width changes.
- **pos**: the Position column's header reads the short key
  `monitoring.lanes.col_position_short` ("pos" in English); the cell values,
  the filter and the lane dialog's field label (`col_position`) stay.
- **Issues** is at most `30vw` wide on a desktop; its keys wrap inside it,
  none is cut. The phone card keeps its own 45 % line (3.25).
- **Rows alternate** with the Event log's rule
  (`pages/monitoring/events/index.vue`: `tbody tr:nth-child(even)` on
  `--color-row-alt`, SPL-2120), dark and light theme; a selected row's fill
  paints over it.

- **Cases**: C199-C201 (unit, `csi-spl-wui/tests/unit/monitoring-lanes-columns.test.mjs`:
  the order, the Workspace and Scope filters, the pos key in every locale);
  C202 (e2e on the mock bundle, `csi-spl-wui/tests/e2e/monitoring-lanes-columns.test.mjs`,
  L1-L7 at 1280 and 1920 px: Workspace first and Scope last; Box to prio
  and State to pos at most 40 px apart; the header "pos"; the Issues cell
  of the mock `many_keys` lane, 12 keys, at most 30 % of the viewport with
  every key inside it; two neighbouring rows unfilled then
  `--color-row-alt`, dark and light; no page error). Red on the base: L1-L6.

### 3.37 First-load preset: State Live, Ended None, Prio ascending, current Workspace (SPL-7079)

Owner HUM-10, t1 `0b27a95d`:

- msg `68c1c386` (2026-12-02T14:42:01Z, with a screenshot): "the default
  view for the lanes should look like this on the first load , preset like
  this" (Ended lanes = None, State = Live, sorted by Prio ascending, all
  other filters All/empty).
- msg `a1cb8faa` (2026-12-02T15:10Z): "also the current workspace should
  be selected in the workspace column filter".

This supersedes 3.32's default Ended window (24 h -> `0` / None) and 3.15's
empty initial `state` and `workspace` filters:

- **Defaults on first load (no URL parameters):** Ended lanes = None
  (`'0'`), State = Live (`'live'`), Workspace = current workspace
  (`api.mock ? (session.claims?.t || api.tenant) : (hostTenant() || api.tenant || session.claims?.t)`, matching `useLaneLinks`), sort = Prio ascending
  (3.34), every other filter All/empty.
- **Deep link (`?lane=<id@box>`, 3.9):** a load carrying `?lane=` skips
  the State and Workspace filter preset (`state = ''`, `workspace = ''`) so
  a linked lane of another workspace or state stays visible and selected
  while keeping the bare `?lane=<id@box>` URL clean; explicit filter
  parameters alongside `?lane=` still apply.
- **URL rules (3.15):** the defaults write no URL parameter (`?ended=0`,
  `?state=live`, `?workspace=<current>` are omitted). Explicit links win:
  `?ended=24` / `72` / `168` selects that Ended window, `?state=all` /
  `?workspace=all` clears that column to All (`''`) and stays in the URL.
- **Clear filters:** returns the filter row to this preset (State = Live,
  Workspace = current workspace, all others empty) and drops filter URL
  parameters; the Clear filters button (and phone filter dot) shows only
  when the active filters differ from the preset, while the `"n of total"`
  count shows whenever any filter is active (including at the preset).
- **Proof:** unit `tests/unit/monitoring-lanes-default-view.test.mjs`, e2e
  `tests/e2e/monitoring-lanes-default-view.test.mjs` at 1440 and 390 px.

### 3.38 Every role seat has its own discussion (SPL-7129)

Owner HUM-10, t1 `#system` topic `7eb7ac4f`, 2026-12-03 07:37-07:38Z, with
a screenshot of the Lanes page where every role seat row (c-001, c-002 and
c-003, on each box) read Discussion "unknown", Issues "Role seat":

- msg `102460bf`: "create the discussions for each role seat which are
  missing in ths one", "so that each time a new role seat is seated it will
  get it's own discussion", "and we will refine the operation of that role
  in this discussion as well , create those in this channel".
- msg `d27001a8`: "this is prio-01 and should by-pass everything else".

This replaces 3.11's "no topic by design" for role seats; their issue
stays `unknown` (the issues cell still reads "Role seat").

- **One discussion per seat and box.** The lane map keys a row by
  `<agent_id>@<agent_box>` (`store.FleetLane`), so `c-002@<box-a>` and
  `c-002@<box-b>` are two seats with two discussions, as the screenshot
  lists them. The title is `Role seat <id>@<box> - <role>`, the role from
  [fleet roles](../../doc/md/SPEC-spool-fleet-roles.md) section 1 by the
  seat number under any vendor letter: 001 orchestrator, 002 master
  dispatcher, 003 failover dispatcher.
- **The action** (`cd csi-spl-orc && ROLE_SEAT=<id>[@<box>] ./run -a
  do_spl_role_seat_discussion`, a dry run unless `DRY_RUN=0`; the box
  defaults to this machine's desk box): the seat's lane row already names a
  discussion: kept; else the channel `system` (`ROLE_SEAT_CHANNEL`) has a
  topic of that title: that one; else it posts it (`do_spl_desk_post`, as
  the seat itself on this machine's desk). Then it puts the seat's row with
  that topic (`do_spl_lane_put`), every other field kept. A second run posts
  and puts nothing. It prints `{seat, box, title, topic, source}`, source
  `row`, `channel`, `created` or `none` (a dry run that would post).
  A desk that moved under another user's 0700 state root (spec 069
  8.3.1, `do_spl_desk_move`) is read and signed only as that user: the
  action then re-runs as that user (`spl_desk_action_hop`, as
  `do_spl_desk_post` does) before it reads a topic or posts, with only the
  row fields its caller set (an empty one would blank the row's). Its
  FATAL lines go to stderr, so a failed run says why in the spawn's
  `lane-unlinked.log` line (R7 a-299, W1 and W2).
- **Every seating calls it.** The one writer of a seat's lane row at seating
  is `_spawn_lane_put` (spawn-core.inc.sh): the hourly rotation and the
  failover (`spl_rotate_spawn` -> `spawn-window.sh`) and a fresh spawn of a
  role id all reach it. For a role seat whose put names no topic it now runs
  the action with the spawn's repo, branch, scope and files instead of the
  plain put; if that run fails (the hub down), the plain put follows and
  one `WARN: ROLE SEAT DISCUSSION` line goes to `<ID>/lane-unlinked.log`, so
  the next seating tries again. A restart writes no lane row (the row it
  had, with its topic, stays); an identity restore of a lane writes it
  (3.42).
- **The page** needs no change: a stored topic with its title already links
  (3.11 `laneTopicRef`); a seat still without one keeps reading `unknown`.
- **The live seats** get theirs once this lands: the action with
  `DRY_RUN=0` per seat on each box (the brief's "create those now").

Cases:

| # | case | expected | where | red control |
|---|---|---|---|---|
| C51b | a role seat's row names its own discussion (c-002, and a rotation scope's c-603) | `topic_id` it, `topic_title` the post's title, `role_seat` true, no issue; the WUI links it (`laneTopicRef`), `unknown` links nothing | `hub/lanes_registration_test.go` `TestFleetLanesRoleSeatOwnDiscussion`; `tests/unit/monitoring-lanes.test.mjs` | none: green on master `c679b5af0` (the view links any stored topic); it guards the link |
| C51c | the action: create (no row topic, no titled topic: one post as the seat into `#system`, the row put with it, scope and branch kept); a second run (no post, no put); the row lost it but the channel has it (no post, one put, that seat's topic, not another box's); a dry run (nothing posted or put); a lane id, a bad box, a bad channel refused; the spawn's fields beat the row's | as stated | `csi-spl-orc/src/bash/tests/spl-role-seat-discussion.tst.sh` | master `c679b5af0`: no action, 21 of 25 checks fail |
| C51e | a moved desk: the action re-runs as the desk's user (`spl_desk_action_hop`) before any topic read, post or put, the seat, box, channel and only the set row fields going along; a failed lane map, topic list or post prints its FATAL | as stated | `csi-spl-orc/src/bash/tests/spl-role-seat-discussion.tst.sh` cases 6, 6b, 7 | `f556bc0f25` (no hop, FATAL on stdout inside `$(...)`): 8 checks of cases 6 and 7 fail |
| C51d | the seating path: a rotation of c-002 (and g-003) runs the action with the spawn's fields and no plain put; a lane and a seat with a topic put as before; a failed run falls back to the plain put with one WARN; the dry-run plan names it for a seat only | as stated | `spawn-agents/tests/test-spawn-role-seat-discussion.sh` | master `c679b5af0`: 6 of 10 fail (`put <none>`, no call) |

### 3.39 A lane's Issues are its own work (SPL-7210)

#### 3.39.1 The owner's words, verbatim

Owner HUM-10, csitea topic `283e1d2c`, 2026-12-03 12:29-12:30Z, on a
screenshot of Monitoring -> Lanes:

- "the issues do not have assignmens and multiple agents are working on
  different issues"
- "now everyone is woriog on almost everything and I cannot track who does
  what and why , who is performing and how not"

#### 3.39.2 What was measured (origin/master `0ed2312ec3`, n=1 page view)

- The screenshot (read by the topic's seat): every row of topic `283e1d2c`
  (c-377, a-370, c-280, a-394, c-385) listed CSI-145, CSI-146, CSI-147 and
  CSI-148 under Issues; a-396 (topic `ef232b15`) listed CSI-146, 147, 149,
  150; Origin issue was empty on every row.
- Cause: `laneIssues` (`hub/fleet_lanes_view.go`) listed every issue
  linked to the lane's topic, when the topic is the reader's, plus the
  lane's own key: 3.3 as written. Every lane on one discussion therefore
  showed the same set, whatever it worked on.
- The CSI keys mean the page read csitea's workspace route
  (`GET /v1/view/lanes`, 3.6): there an operator lane's own key and origin
  are blanked (`workspace_lanes_view.go`, they number operator issues), so
  only the topic's csitea issues were left, and Origin was empty on every
  row. On the operator route the lane rows of `283e1d2c` carry their own
  keys (`lane-map.sh list --json --all`, 2026-12-03: c-377 SPL-7164,
  a-370 SPL-7158, c-385 SPL-7158 with origin SPL-7158, c-280@sat SPL-7162
  with origin SPL-7162). An author whose brief says "the spawn files it"
  has no origin by 3.12's rule (never one it files itself): 9 of the 68
  live lanes carried one that day.

#### 3.39.3 The design

- **Issues = what this lane works on.** `issues` holds the lane's own key
  (`fleet_lanes.issue_key`), with its status and prio, a key of another
  prefix as sent. The other issues its topic links are the discussion's,
  not the lane's work: they are **dropped** from the column, not put
  behind a disclosure. The Discussion cell already links the topic, whose
  page shows its linked issues (the topic's issue chips); a second list in
  the lanes row would again read as "this lane works on these".
- **A reviewer's row: "review of <key>".** A row whose scope (the brief's
  heading, 3.4) is an R7 reviewer's (`laneReviewRe`: "R7 REVIEW (agy
  seat) of SPL-n", "..., R7 reviewer: grok (cross-vendor), code review
  only", "R7 RE-review: claude"; measured on 3998 brief headings of this
  box's spawn queue, 1240 match; the 286 of them headed bug, feature,
  fix, refactor, spec or docs, read by hand, are all reviewers; a lane
  fixing "R7 notes" or building "the R7 review queue" does not match)
  first lists the issue it reviews, `review: true`: its origin issue (the
  author's key it was placed on, 3.12), else its own key. Its own key
  follows when it differs. The page reads the entry as `review of <key>`
  (`monitoring.lanes.review_of`, all 19 locales, checked with
  `do_spl_lang_review_gct`).
- **Prio (3.14) follows.** A lane's prio is its own issue's while that is
  live (not done or diss), else its topic's set prio (spec 177 4.2), else
  the owner's default 3; a role seat stays 1. Still one prio per lane for
  the whole instance (3.14 addendum): the own key is read in the
  workspace of its lane row, the topic's set prio in any workspace. The
  issues a topic links are no longer read for it.
- **Pause / set on-hold (SPL-6895)** holds the row's open issues the hub
  answered with a status, never the one a reviewer reviews: that is its
  author's (`laneHoldKeys`).
- **The workspace route (3.6).** An operator lane on the workspace's topic
  lists no issue: its own key numbers an operator issue (kept out, 3.6's
  rule, C29) and the workspace's issues on the topic are not its work. A
  workspace's own lane (3.17) lists its own key.
- **Not changed:** the Origin issue column (3.12) and the store read
  (`FleetLaneIssues`, now called with no topics, so one query reads only
  the rows' own and origin numbers).

Decided by the owner (HUM-10, poll `e5fbdcb9`, answer A, msg
`0f5334bf`, 2026-12-03): 3.6's leak rule (C29) stays. On a customer
workspace's Lanes view an operator lane shows a dash under Issues and
Origin, as built: operator keys never reach a customer's answer, not
even as text.

#### 3.39.4 Cases

| # | case | expected | where | red control |
|---|---|---|---|---|
| C14c | operator route: a topic links 4 issues (prio 2..5); c-541 owns the prio-4 one; c-542 (`..., R7 reviewer: grok ...`) placed on it; c-543 (`R7 REVIEW (agy seat) of <it>`, own key the prio-5 one); c-544 fixes "R7 notes" (no reviewer); c-545 owns none | c-541 `[k 4]`; c-542 `[k 4 review]`; c-543 `[k 4 review, k5 5]`; c-544 its own key only; c-545 none | `hub/fleet_lanes_own_issue_test.go` `TestFleetLanesOwnIssueOnly` | `0ed2312ec3`: every row listed the 4, no review flag (12 failures) |
| C14d | the same rows' prio | c-541 and c-542 4 (own issue), c-544 3, c-545 3 `owner_default` | same test | `0ed2312ec3`: each 2, the topic's highest |
| C14e | workspace route: w1's topic links 4 w1 issues; w1's own lane c-741 owns one; the operator lane c-546 on it | c-741 its key only; c-546 none | `TestWorkspaceLanesOwnIssueOnly` | `0ed2312ec3`: both listed the 4 |
| C14f | WUI: the mapper keeps `review` only when true; `laneIssueText` reads `review of <key>`; a reviewer's `laneHoldKeys` omits the reviewed key; every locale has `review_of` with `{key}` | as stated | `tests/unit/monitoring-lanes-own-issue.test.mjs` | `0ed2312ec3`: no `laneIssueText` (the file fails to load) |

Restated, same tests: C14 (own key only), C29 (no issue on w1's view),
C61 (own key's prio, a new lane c-615 at its own 4), C61b, C61c (a lane
owning a done prio-1 issue reads 3), C61d (4 / 3 / 1 on both routes),
C150-F1 and C190 (the lanes own the topic's issue the PUT moves).

### 3.40 A topic's menu jumps to its lane (SPL-7228)

Owner HUM-10, t1 `6731a275`, 2026-12-03 18:5xZ, msgs `fa73f592` (with a
screenshot of a topic's right-click menu) and `b255805e`: "there should be
the "jump to lane" option in the right click menu of the topics", "which
will open the lanes view with the lane of the topic selected ( if it
exists )".

- **The entry.** A topic card's menu (right-click, the `⋯` button,
  `Shift + R`) lists **Jump to lane** right after **Open** (and **Open in
  ... view**), on a desktop only: the phone sheet is measured to fit whole
  (`phone-card-menu.test.mjs`), as for Pause agents and Discussion loops.
  A reply's menu has no such entry. The menu is `MessageMenu.vue`; the
  entry, its rule and its read are `csi-spl-wui/src/utils/topic-lane.mjs`.
- **Which lane.** When the menu opens, the lanes are read once, as this page
  reads them with no ended lane (3.32): `/v1/view/me` picks the fleet route
  or the workspace's own (3.6, `readLanes`). A row is the topic's when its
  topic or its discussion is the topic's task id, or its topic is the spool
  dispatch task of it (`dispatch-<topic8>`, 3.20). Several: a live lane
  first, else the first other row with an agent, each in the hub's order
  (newest write first). A queued request (3.31) has no agent yet, so it
  names no row `?lane=<id@box>` can select: it is not a lane to jump to.
  No hub route is added: the rows already carry the topic.
- **The jump.** The entry opens this page at `?lane=<id@box>` (3.9): every
  filter cleared (3.37), the row selected and scrolled into view.
- **No lane: shown disabled.** The entry stays listed for every viewer, as
  every topic card entry does (CLE-77891), disabled with its reason: "No lane
  for this topic"; while the read runs "Loading…"; for a reader the lanes
  are not shown to, the page's own refusal (`monitoring.lanes.forbidden`);
  a failed read, the page's own error (`monitoring.lanes.error`).
- **First download unchanged.** `ci_home_gzip_kb` sits at its ceiling and
  is not raised for features (owner t1 `2b61230c`): `utils/topic-lane.mjs`
  is on-demand for the catalogue split (`utils/i18n-first-screen.mjs`), so
  its two new strings (`feed.msg_menu.jump_lane`, `feed.msg_menu.no_lane`)
  and the lanes page's keys wait in the second catalogue, and the menu
  lists the entry once `te()` holds them; the lanes and gate code load on
  the open. Measured on a box generate (node 22.23.5, n=1 each side, the
  two trees at different paths): 360588 B on trunk `f00023bef`, 360597 B
  with the entry (+9 B, chunk-name noise), 352.1 KB both; the core key set
  is the same 1738 keys.

Cases:

| # | case | expected | where | red control |
|---|---|---|---|---|
| C52 | a topic with a live lane, right-clicked on a desktop | Jump to lane right after Open, usable; a click lands on this page at `?lane=<id@box>` with that one row selected | `tests/e2e/topic-menu-jump-lane.test.mjs` J1; `tests/unit/topic-lane.test.mjs` | master `f00023bef`: no entry |
| C53 | a topic with no lane | the entry listed, disabled, "No lane for this topic"; a click goes nowhere | `tests/e2e/topic-menu-jump-lane.test.mjs` J2 | master `f00023bef`: no entry |
| C54 | the rule: topic id, discussion or `dispatch-<topic8>`; live first; a queued ask never | as stated | `tests/unit/topic-lane.test.mjs` | none: new code |
| C55 | the first download | the two keys and the lanes page's keys out of the core catalogue | `tests/unit/topic-lane.test.mjs`, `tests/unit/i18n-split.test.mjs` | none |

### 3.41 Live means a tmux window (SPL-8683)

Owner HUM-10, t1 `f11c6364`, 2026-12-20 11:49Z, msg `73d32c18` (a
screenshot of `/monitoring/lanes?sort=box&dir=asc`): "stil lthe lanes do not
show the real situation on the boxes - check this"; msg `ceea4411` (the
second box's tmux tree): "and compare it to this"; msgs `1671fb0d` and
`264924cf` (the other two boxes' trees): "/and this".

#### 3.41.1 What was measured (prd, 2026-12-20 14:06:43-14:07:10Z, n = 1)

The view (`GET /v1/operator/fleet-lanes`, 415 rows, 34 live and 1 paused)
against the agent windows of each box's tmux (the window-name pattern of the
40-window count) and the raw `fleet_lanes` rows (1432):

| box | windows | live or paused rows in the view | window, no row in the view | row in the view, no window |
|---|---|---|---|---|
| box 1 (home) | 10 | 10 | 0 | 0 |
| box 2 | 15 | 14 | 1, its row written done 42 s after its box's report: timing | 0 |
| box 3 | 25 | 11 | 14 | 0 |

The 14 of box 3: 10 rows are `live` and written 1.1 to 51 h ago, their
agents with no token burn for 15 min, so 3.2's activity rule drops them
although their windows are open; 2 windows have a `done` row; 2 have no row
at all. Separately, 8 rows of boxes 1 and 2 are listed in workspace
`csitea`, so the page's Workspace preset (3.37) hides them for a reader in
the operator workspace: that is the filter working, not a defect. And 4
role-seat rows (`a-001`, `a-002`, `a-003`) are `live` for 38 to 58 h with no
window: the activity rule hides them, so nothing on the page said they are
stale.

The page does not read tmux, but the hub already holds it: every box
writes its load row `BOX-0@<box>` (`spl_lane_box_report`,
`csi-spl-orc/src/bash/run/spl-lane-map.func.sh`) from the box-stats cron
every 5 min (`spl_lane_box_refresh`), and that row's scope ends `live=<the
agent ids of the box's live tmux panes>` (`spl_lane_live_here`, the id is
the window name's first token). At the read the three rows were 75, 180
and 125 s old, their scopes 227, 311 and 316 characters of the 500 the box
cuts at. The view drops the `BOX-0` row (3.2, C13) and decides Live by the
burn and the write alone.

#### 3.41.2 The design

- **The report.** For each box, the newest `BOX-0@<box>` row in state
  `live`, written within `fleetLaneWindowsFresh` (15 min, three box-stats
  ticks), whose scope has a `live=` field, is that box's window report: the
  set of lane ids (`^[acgmoqu]-[0-9]{3}$`) in `live=`, and the time the row
  was written. A `BOX-0` row with no `live=` field is no report. A scope of
  500 characters or more whose last field is `live=` was cut by the box: the
  report is **partial** (its last id is dropped, it may have lost others).
  No new column, no new box write: the box already sends it.
- **Live needs a window.** On a box with a full report, a `live` row written
  before the report is Live exactly when its id is in the report, whatever
  its burn or its age; when it is not, the row is listed with state
  `no_window` (a stale row, or an agent that quit without `/exit-clean`). A
  row written after the report keeps 3.2's rule: the report cannot know a
  lane spawned since. On a box with a partial report, an id in the report is
  Live, and a row not in it keeps 3.2's rule. A box with no fresh report
  keeps 3.2's rule for every row. A `paused` row stays as it is (spec 179).
- **A window with no row.** An id in a box's report (full or partial) with
  no `live` or `paused` row of `<id>@<box>`, and no row of it written after
  the report (a `done` written since says the window closed after the box
  read tmux), is its own row: state `live`, `no_lane_row: true`, the box,
  the vendor from the id (or the burn), no scope, no topic, no issue,
  `updated_at` the report's time, `last_active` from the burn, the operator
  workspace. Its prio is 3.14's (a role seat 1, else the owner's default),
  read only (`prio_lock: no_discussion`). Rows of that agent that ended
  (3.32) are still listed after the queue.
- **Where.** Only the operator route (3.3) adds the window rows; the rule
  for Live and `no_window` sits in the shared active-lane filter, so the
  workspace views (3.6, 3.17) and the lane console (its active lanes) read
  the same truth. Code: `hub/lanes_tmux.go`.
- **The page (row W1, built, SPL-9611).** `no_window` reads "No window";
  its reason, "This agent has no open window on its box.", is the cell's
  title and opens under the words on a click, a tap or Enter. The empty
  discussion and issue cells of a `no_lane_row` row read "No lane", in place
  of the dash; a role seat's keep "Role seat" (3.11). In every locale. The
  preset State (3.37) is Live and No window together (`live:no_window`,
  written in no address): it reads "Live, No window", is always the first
  choice after All, and with no `no_window` row lists what Live lists; a
  state picked by hand, Live included (`?state=live`), shows only that state.
- **When a box last reported** (SPL-9611; owner, t1 `f11c6364`, msg
  `c1796d8f`). The operator answer carries `boxes`: one
  `{box, reported_at, fresh}` per box, sorted by box, `[]` for none. It is
  the box's newest `live` `BOX-0` row with a `live=` field, of any age, in
  the operator workspace; `reported_at` is the time it was written (RFC 3339,
  UTC), `fresh` is false once it is older than `fleetLaneWindowsFresh`
  (exactly 15 min is still fresh). A stale report still decides no lane's
  state: 3.2's rule does. The workspace route never carries the field, a
  box's name is for the operator view only.
- **A box that stopped reporting, on the page** (built, SPL-9611). For each
  entry of `boxes` with `fresh: false` the page says once, above the table,
  "box-a: no report since 06:50Z": the time in UTC for every reader, with its
  date (`2026-12-25 23:55Z`) when that is not the day of the answer's
  `as_of`. A `live` row of that box reads "No report", never Live; its
  reason, "This agent's box has stopped reporting, so the agent may no longer
  be running.", is its title and opens as `no_window`'s does. The page sets
  this state (`no_report`), the hub never sends it; every other state of that
  box's rows (paused, queued, ended) stays. The default list keeps these
  rows and its State reads "Live, No window, No report" while there is one;
  Live picked by hand drops them, `?state=no_report` lists only them. Their
  Prio stays a control and their console opens; their State is no control
  (it would have to read Live). An answer without `boxes`, `[]`, or a box
  not in the list changes nothing, and a box that reports again loses the
  line at the next read. Only the Lanes page does this; Monitoring > Topics
  and the agent card show the hub's state.
- **Not done here.** Closing or retiring the agents found without a row,
  or the rows found without a window: c-001 decides. The box's 500-character
  cut (a box with about 45 agents would reach it): a follow-up row if a
  partial report is ever measured.

#### 3.41.3 Cases

| # | case | expected | where | red control |
|---|---|---|---|---|
| C206 | a box with a full fresh report naming `c-401`; `c-401` live, written 3 h ago, no burn | listed, state `live` | `hub/lanes_tmux_test.go` | master: absent (3.2's rule) |
| C207 | the same report; `c-402` live, written 2 min before the report, burnt a minute ago, not in the report | listed, state `no_window` | same | master: state `live` |
| C208 | the same report; `c-403` live, written after the report, not in it | state `live` (3.2's rule) | same | none (C): the rule kept |
| C209 | the report names `c-404` (no row) and `c-405` (a `done` row written before the report) | each one row, state `live`, `no_lane_row` true, no issue, the operator workspace; `c-405`'s ended row still listed too | same | master: neither listed live |
| C210 | the report names `c-406`, whose `done` row was written after the report | no window row | same | none (C) |
| C211 | a box whose `BOX-0` row is 20 min old, or has no `live=` field | 3.2's rule for every row of it, no window row | same, and C13 of `fleet_lanes_view_test.go` unchanged | none (C) |
| C212 | a partial report (500 characters, ending in `live=`) on a box with `c-407` live 3 h old not in it | `c-407` absent (3.2's rule), never `no_window` | same | the full-report twin lists it `no_window` |
| C230 | no `BOX-0` row | `boxes` is `[]` | same | master: no `boxes` field (C230 to C236) |
| C231 | a box that reported 3 h ago and one that reported 1 min ago | both, sorted by box; `fresh` false and true | same | same |
| C232 | a box reports 40 min ago, then 2 min ago (the store keeps one row per box) | one entry, the newer time, `fresh` true | same | same |
| C233 | a `BOX-0` row with no `live=` field | no entry | same | also without the `live=` check: listed |
| C234 | a report exactly 15 min old, and one a second older | `fresh` true, and false | same | also with `<` for `<=`: false |
| C235 | a report with an empty `live=` on a box with no lane | an entry | same | same |
| C236 | a `BOX-0` row in state `done` | no entry | same | also without the state check: listed |
| C237 | `GET /v1/view/lanes` as w1's admin, a lane on a w1 topic and its box's report | the lane, no `boxes` field, no box name; the operator route names the box | same | without the clearing in `activeFleetLanes`: w1 reads the box |
| C226 | a `no_window` row, at 1440, 412 and 360 px | State reads "No window"; the reason is its title and shows after a click or tap | `monitoring-lanes-windows` (unit, e2e) | master: `no_window`, no reason |
| C227 | a `no_lane_row` row; a role seat's; an ordinary lane with no topic and no issue | "No lane" in both cells; "Role seat"; a dash | same | master: a dash in both cells of the first |
| C228 | the three texts | in all 19 locales, none left in English | same (unit) | master: absent |
| C229 | the longest locale of each text at 360 and 412 px | no sideways scroll, no cut text, no page error | same (e2e) | none (C) |
| C238 | the default address with a `no_window` row; Live picked by hand; `?state=live`, at 1440, 412 and 360 px | the row listed with the live lanes, State reads "Live, No window"; the row gone and `?state=live` written; the row gone | `monitoring-lanes-windows` (unit, e2e) | 252ed2f224: the row hidden, State "Live" |
| C246 | `boxes` with a stale box and a fresh one; lanes in each state, one of a box not listed | the stale box's `live` row is `no_report`, all others as sent; the box named once | `monitoring-lanes-box-report` (unit) | master: `live`, no box named |
| C247 | the default filter, Live and `no_report` over C246's rows | kept; dropped; only it. Its State is no control, its Prio is | same | master: Live lists it |
| C248 | no `boxes`, `null`, `[]`, junk entries, the box fresh again | the rows as sent, no box named | same | master: no `silent` |
| C249 | a report time read in three time zones; on the day before; with no `as_of` | `06:50Z`; with its date; with its date | same | master: absent |
| C250 | the three texts | in all 19 locales, none left in English, `{box}` and `{time}` kept | same | master: absent |
| C251 | a box whose report is 20 min old, the reader in Auckland, at 1440, 412 and 360 px | one line with its UTC time, none for the fresh box | `monitoring-lanes-box-report` (e2e) | master: no line |
| C252 | that box's two live lanes and its paused one; the fresh box's live one, on the default list | "No report" twice, its reason on hover and after a click or tap; Paused; Live; at 1440 px State reads "Live, No window, No report" | same | master: Live |
| C253 | the longest locale of each text at 360 and 412 px | no sideways scroll, no cut text, no page error | same | none (C) |
| C254 | the box reports again, Refresh | the line gone, its lane Live, no page load | same | master: no line before |

#### 3.41.4 An agent with no id is a row too (SPL-9721)

Owner HUM-10, t1 `f11c6364`, 2026-12-27, msg `18a45213`: "I do not want any
of the work of the agents to be hidden , it MUST be visible and modifiable
both via the terminal and the WUI of the spool-hub". Measured that day: two of
three boxes ran a session a person had opened by hand; it carries no agent id,
so neither `live=` nor a lane row named it.

- **The box.** `spl_lane_idless_here` lists each vendor CLI process with no
  agent id (in `--name` or `SPOOL_AGENT_ID`) that no other vendor CLI
  started. Its plain name is its `--name`, else its tmux window's name, else
  its CLI; a second one of a name gets `-2`. The load row carries them before
  `live=`: `noid=<vendor>:<name>:<w|n>,...`, `w` = in a tmux window. A process
  whose environment cannot be read is left out: that proves no missing id.
  So is the login check's own probe, for its first 60 minutes (spec 058
  section 9.5, SPL-10042).
- **The hub.** The operator route gives each one of a fresh report a row: no
  `agent_id`, the name in `brief`, the box, the vendor, `no_lane_row` true, no
  topic, no issue; state `live` in a window, `no_window` without one.
- **The page** shows the name in the agent cell, as a queued row's brief.
  With no id there is no console, no Pause and no Prio control: the row is
  shown, never ended. Ending one stays `do_spl_idless_process_close`, with an
  approval (SPL-8449).

| # | case | expected | where | red control |
|---|---|---|---|---|
| C255 | a fresh report with `noid=` naming one agent in a window, one without, and two malformed entries | two rows by their names, `live` and `no_window`; no row for the malformed | `hub/lanes_tmux_test.go` | master: no row |
| C256 | a report 20 min old with `noid=` | no row | same | none (C) |
| C257 | the two rows on the page's own reading | their names, a key each, no control | `monitoring-lanes-windows` (unit) | master: neither row read, the page drops a row with no id |
| C258 | the two rows at 1440, 412 and 360 px | the name and box, Live and "No window", no button or select | same (e2e) | master: no such row |

#### 3.41.5 The box compares windows, processes and lanes (SPL-9721)

Owner HUM-10, t1 `f11c6364`, msg `8e3659e2`: "compare the amount of agents in
the tmux and the processes and the lanes , it should be +-10% the same".

The box-stats tick (`do_post_box_stats`, every 5 min) counts, on the rows it
has just read, the agent ids with a live window, those with a vendor CLI
process, and the box's lanes: live rows, and a paused one that still runs. An
agent with no id (3.41.4) is a process and a lane, and a window when it has
one. `spl_lane_compare_tick` raises ONE #alerts post naming each agent that is
not in all three and what it lacks, when:

- the numbers are at least 2 AND more than 10 % of the highest apart on two
  readings in a row (at most 15 min between them), or
- a live lane has had no window and no process for 30 min.

A lane that its work window closed (spec 166 row B10: the record
`<spool>/<ID>/lifetime/work-window-held`, and no process) is in order with a
window and no process (SPL-10331). It is in none of the three numbers and on
neither list, with a window or without one; the line and the alert end with
"; 3 held by their work window". A held lane that still runs is counted, and a
record whose agent has no live or paused row here hides nothing.

A reading in order edits that post to Cleared. tmux, `/proc` or the hub not
read = no reading, never a verdict. It stops no process, closes no window and
writes no lane row. By hand, no alert: `./run -a do_spl_lane_compare`
(csi-spl-orc). Test: `csi-spl-orc/src/bash/tests/spl-lane-compare.tst.sh`.

### 3.42 A restored lane writes its row (SPL-9013)

Owner HUM-10, t1 `09da753a`, 2026-12-22, msg `0936b49f`: "A lane without a
discussion link or id and issue MUST NOT EXIST". That morning
`do_spl_agent_identity_restore` resumed 7 lanes on one box with a tmux
window and no hub row, so the page listed them empty; 5 of their briefs
named a spool task id (a version-5 uuid) as their topic, which the hub
refuses (`bad_frame`, rdb 0264). c-001 put the 7 rows by hand, the 5 with
their issue's own discussion.

- **Before the start.** A lane (not a role seat 001..003, not `BOX-<n>`)
  whose task brief (`<id>/lifetime/brief.md`, else `<id>/brief.md`) and
  `lifetime/issue` name no issue, or no discussion while its issue has none
  of its own, is not resumed: one `REFUSE` line names it and why, and a real
  run sends the same to the orchestrator (kind blocker, task
  `restore-lane-row-<id>`).
- **After the start.** The spawn's own read and put
  (`_spawn_lane_fields`, `_spawn_lane_put`, spawn-core.inc.sh), in the
  foreground: issue, topic, the worktree's branch and repo. A topic the hub
  refuses is tried again with the discussion of the issue's other lane
  (3.26), then with the issue's own discussion (its `task_id` in
  `#issues`, `do_spl_issue_status ISSUE_STATUS_TOPIC=1`); the spawn's put
  takes the same last step. A row still not written is a `FAILED` line, the
  orchestrator told, and a non-zero exit; the lane keeps its window.
- **Dry run.** One `LANE <id>: lane-map.sh put ...` line per lane, the row a
  real run would put; nothing is put or sent.

| # | case | expected | where | red control |
|---|---|---|---|---|
| C215 | restore of a lane with `Issue:` and `Topic:`; one whose `Discussion:` is a task id the hub refuses; one whose `Topic:` is only a task id; a role seat; the first, the last and a refused put again with `SPOOL_ROOT` unset, as the `@reboot` row runs it (SPL-10350) | one put with topic, issue, branch, repo; refused, then put with the issue's own discussion; put with the issue's own discussion; no put; with no root the same rows, origin issue included, exit 0, and the refused one still `FAILED` | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-agent-identity-restore-lane-row.sh` | master `1f30f2044`: 14 of 19 checks fail; root unset, master `7e07d006a`: 7 of 35 |
| C216 | a lane with no issue; a lane with no topic whose issue has none; a put refused for every topic | REFUSE, not started, one blocker each; FAILED, the orchestrator told, exit non-zero | same | same run |

### 3.43 No queue row and no lane without a live discussion (SPL-9316)

Owner HUM-10, t1 `3830d600`, 2026-12-23, msg `21135251`. On that day's queue
30 of 108 rows showed a dash for their discussion: the enqueue read the
brief's discussion (3.21) and wrote it into the brief, never onto the hub
row. An archived discussion, and the workspace's issue backlog, count as none.

- **One resolver** (`spl_spawn_links_discussion`, `spl-spawn-links.func.sh`):
  the first LIVE one of the row's own discussion, `ASK_DISCUSSION` /
  `SPAWN_LANE_TOPIC`, the brief's `Discussion:` and `Topic:` lines and `/t/`
  link, the ask's topic (a uuid or `dispatch-<topic8>`), the issue's
  discussions, a `dispatch-<topic8>` in the brief. Each id is resolved as the
  lane put does. A full uuid whose archive state the hub did not answer is
  taken, one `WARN`. A full uuid the hub holds no message of is no discussion:
  the hub's archive read answers any full uuid back with no stamp, which reads
  as live, so its first 8 hex are looked up too and must answer the same uuid
  (`spl_spawn_links_unknown`). The 8 hex answer none for none and for two
  topics alike (SPL-9651), so on that answer the hub's messages of the full
  uuid tell (`spool tail --url <uuid>` through the desk): one message, live;
  "no messages visible", no discussion; no readable answer, taken, one `WARN`.
- **The enqueue** (`spl_spawn_links_row`, also for a work group's rows) puts
  that discussion on the hub row before an issue is filed or the row queued.
  One `FATAL` line, nothing queued: none is live; the hub answered for none
  of them ("run it again"); the hub did not store it, or the row keeps
  another one; an ask with no `SPAWN_PLACE` and no `SPAWN_ISSUE`.
- **Every spawn** (`spawn-window.sh`: the placer, a hand placement, a remote
  request, a handover) asks `do_spl_spawn_links` before it claims the ask, an
  id or a window, or sends a remote request. Refused: exit 20, one `REFUSED`
  line. Linked: the request's discussion and issue go into the lane row. The
  placer hands an exit 20 to the holder; a retry would change nothing.
- **The lane row first.** The launcher waits for the hub's answer to its lane
  put and refuses the start without it (exit 19), so no CLI runs in a lane
  nobody sees.
- **A refused start leaves nothing** (exit 19, whatever step refused): the
  launcher removes the worktree and the branch that start made
  (`_spawn_undo_worktree`), `spawn-window.sh` the id dir it claimed
  (`sw_release_start`), so a retry can take the same id. A hand spawn's window
  stays, for a human to read. Kept, and named in the `REFUSED` line: a
  worktree or branch that was there before, one that holds a commit or any
  file git did not check out (its id stays too), a respawn's or a fixed id's,
  an id dir with a message in it.
- **Not judged:** a role seat (001-003), a respawn, a dry run, a box with no
  fleet, an od pool seat. When the action cannot judge, one `WARN` and the
  lane put decides.
- **The restore** (3.42) also refuses a lane whose discussion is archived; an
  archive state the hub did not answer refuses nothing.
- **The back-fill** (3.11, `do_spl_lane_backfill_links`) also takes a lane
  with a window here and no live hub row, when its files name both links, and
  reads a stored `unknown` as missing.

**Not built yet**: the hub refusing such a row or lane itself, the database
constraint with its back-fill, and queued rows leaving the queue when their
discussion is archived, or following it when it is moved.

| # | case | expected | where | red control |
|---|---|---|---|---|
| C217 | links of an ask by id and by slug; of a brief; of an epic + spec brief; an archived first candidate with a live later one | the live discussion and the issue (`file` for the epic + spec one) | `csi-spl-orc/src/bash/tests/spl-spawn-links.tst.sh` | master: no such action |
| C218 | only an archived discussion; only the issue backlog; no issue; neither | refused, one line naming each missing link | same | the archive read answering live: linked |
| C219 | enqueue of a row with no discussion; the hub not storing it; the row keeping an archived one; no hub row; no placement and no issue | the discussion is on the hub row; the others refused, nothing queued | same | without `spl_spawn_links_row` the row stays empty |
| C220 | a spawn whose links are refused, here and for another box | exit 20, no id, no window, nothing sent | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-lane-links.sh` | without `sw_links` the lane starts |
| C221 | a hand placement whose brief names no links; a lane put the hub does not write | the row carries the request's discussion and issue; exit 19, the CLI never started | same | `SPAWN_LANE_LINKS=0` (tests only): the lane starts with no row |
| C222 | restore of a lane whose discussion is archived; one whose archive state is unread | REFUSE, no row; restored | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-agent-identity-restore-lane-row.sh` | the unread twin |
| C223 | back-fill: a window with no row; with an old done row; just closed; naming no issue; a role seat | the first two get a row; the others none | `csi-spl-orc/src/bash/tests/lane-backfill-links.tst.sh` | without `lane_backfill_window_only` none |
| C224 | a start refused at the lane put, and at a later step, in both spool layouts, by a request and by hand; one whose worktree holds a file or a commit; an earlier worktree or branch; a respawn; a fixed id; a message in the id dir | no worktree, branch or id dir of that start, and a retry starts with the same id; the others kept, the line naming what and why | `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-refused-start-leaves-nothing.sh` | `b87d6600d9` leaves all three |
| C225 | a full uuid the hub holds no message of, alone and with a live later candidate; its 8-hex read unanswered; the hub rows of a reflection and of a work group; a live uuid whose 8 hex another topic shares (SPL-9651) | refused by name; the live one; taken with one `WARN`; each row carries its discussion; linked, a twin with no message refused | `csi-spl-orc/src/bash/tests/spl-spawn-links.tst.sh`, `spl-reflection-gather.tst.sh`, `spl-spawn-group.tst.sh` | a hub that names no topic: linked; master: the rows carry none |

### 3.44 The hub and its database refuse a row without its links (SPL-9351)

Owner HUM-10, t1 `3830d600`, 2026-12-23: the link is NOT NULL in the hub's
database, so an agent or a spawner without it fails before the row is there.
3.43 made the tools refuse; here the hub refuses, whoever calls. It lands in
parts; each adds its lines below.

- **A queue row** is an ask in state `queued`, or `paused` (parked by its
  topic's pause or archive, and put back by its end). It names its discussion
  and its issue. An `open` or `acked` ask is a message, or a request being
  placed: not judged.
- **The queue op** (`spool ask --op queue`) without them answers 409
  `ask_unlinked` and names what is missing: the discussion, the issue or both.
  A declined row that `pause` would park needs both too; an old row already in
  line without them may still be paused.
- **A discussion the hub holds nowhere** (in the row's workspace or, for the
  operator workspace, in another live one): a NEW queue row (never in line
  before) on it is refused the same way, naming it. The answer says only
  that, nothing of another workspace.
- **An archived discussion** (the hub's `TopicArchived` rule) refuses no row,
  of any kind (hand-queued, land, review, supply). The queue op parks it,
  `paused`, with the archive's own write, and its answer says so in `parked`,
  naming the discussion; the unarchive puts it back. The archive is read
  after the write, so the row ends parked whether the archive came just
  before or just after the op. A row of a non-operator workspace is left as
  the archive leaves it.
- **The tools say so.** Each tool that queues a row and reports it (the
  enqueue, the lander, the rewrite after failed reviews, the two review seats,
  the restore of a parked row, the resume of a preempted lane and of a paused
  discussion's lane) says PARKED with the hub's reason, never queued. It keeps
  its own record as for a queued row: the hub holds the ask and the unarchive
  queues it, so no later run enqueues it again.
- **No endless retry.** The hub's refusal of a queue row for a missing link,
  409 `ask_unlinked`, is final. The placer ticks that put a claimed row back
  in line (`spl_spawn_q_requeue`) decline such a row once, with the reason;
  the enqueue stops at the first such answer.

| # | case | expected | where | red control |
|---|---|---|---|---|
| C238 | the queue op with no discussion, no issue, neither; on a discussion the hub holds nowhere | 409 `ask_unlinked` naming it, the ask stays open; a linked one is queued; a message ask without links is acked and closed | `csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_row_links_test.go` | without `askLinkGate` all are queued |
| C238b | the gate both store drivers share: a claimed row put back in line with its stored links or without one; `pause` of a declined row and of an old queued or parked row without links | put back; `ErrAskUnlinked`; the declined one refused, the old ones parked | `csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask_links_test.go` | without `askLinkGate` no case is refused |
| C239 | a queue op on an archived discussion of another workspace: a new row, a row claimed before the archive | `paused` with `parked`, stored as the row the archive parked; the unarchive queues all three | `csi-spl-api/src/go/spool-hub-api/internal/hub/fleet_row_links_test.go` | part 4 (`901e090145`): both queued |
| C242 | a claimed row the hub refuses as `ask_unlinked` at a placer tick | `declined` once, not named by the next tick | `csi-spl-orc/src/bash/tests/spl-spawn-place-acked-row.tst.sh` | without `spl_spawn_q_requeue` it stays acked and is refused at every tick |

### 3.45 Queue rows follow their discussion (SPL-9351)

Owner HUM-10, t1 `3830d600`, msg `21135251`: "if all of the discussions for
those issues have been archived : Those queued lanes MUST not exist If their
discussions have moved , the new discussions MUST be re-linked to the issues
and re-added to the queue". A queue row is 3.44's: `queued`, or `paused`.

- **The open issues of a discussion move** to its re-incarnation (spec 034,
  `POST /v1/topics/{task_id}/issues/move` and `spool issue move-open`): the
  queue rows of the moved issues go with them (`store.RelinkTopicAsks`). A row
  keeps its place: the time it entered the queue, its own priority, and its
  rank while its effective priority under the new discussion is the one it
  had (3.22.7, SPL-10313: a new discussion decided after the drag no longer
  hides it); another effective priority clears the rank. A
  parked one is back in the queue, unless the new discussion is paused. One
  paused by hand stays paused until a queue op (spec 179 section 8). A
  claimed row keeps its state and is put back under the new discussion. The
  answer counts them, `asks_moved`.
- **What stays**: the row of an issue that did not move (closed), an ask that
  never was in the queue, and the operator's own rows when a discussion of
  another workspace has the same id.
- **Lanes stay** on the discussion they were opened for: a lane that still
  runs writes its own row again, with the discussion of its brief.

| # | case | expected | where | red control |
|---|---|---|---|---|
| C243 | the store moves the rows of one issue: queued, parked, claimed; to a paused discussion | linked to the new one at their old place, paused under a paused one; another issue's, another topic's and a message ask stay | `csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask_relink_test.go` | with `enqueued_at` written the place is lost |
| C243b | SPL-10313: four rows, two dragged, moved to a discussion of the same priority decided after the drag; of another priority; no priority; found by topic; claimed; paused; a rank hidden before the move; a later change | the same order and ranks; the rank cleared on another priority or a later change; a hidden rank stays hidden. Memory and Postgres | `csi-spl-api/src/go/spool-hub-api/internal/store/fleet_ask_relink_rank_test.go` | master: 6 of 10 cases per store, the dragged place lost |
| C244 | the issues of a discussion with queue rows are moved; another workspace moves a topic with the id of an operator's | the open issue's row is on the new one, `asks_moved` 1, the closed one's stays; `asks_moved` 0 | `csi-spl-api/src/go/spool-hub-api/internal/hub/topic_asks_relink_test.go` | without `relinkAsks`: 0 moved; without its workspace check: 1 moved |

## 4. Cases

Every case is **planned**: none is built. "Master today" was read on
`848de71ef` (code) and prd on 2026-10-23 (data). Each red control is the
check that FAILS on master today and passes once its row lands; (C) marks
a control that must pass on both. A case whose master value is "n/a" (the
route does not exist yet) is a real control only with its "without the
rule" twin, named in its control column.

| # | row | case | master today | expected | red control |
|---|---|---|---|---|---|
| C1 | B1 | `/monitoring/agents`, desktop 1280 px: `[data-test=monitoring-tabs]` is inside the header | a sibling after it | inside, same row | e2e: `nav.closest('header')` is null today |
| C2 | B1 | the same page: left edge of the first tab label minus right edge of the heading text (SPL-4811: of the separator's text, which starts at the heading's end +-1 px) | the bar is on the next row | 20 px +-2 (SPL-4811: 12 px +-2), the two `top`s within 4 px | e2e: the two rects' `top`s differ by a row today |
| C2b | B1 | the same page: the active tab's rect `bottom` vs the header's rect `bottom` | the tab is below the header | equal +-1 px | e2e: today the tab's bottom is a row below |
| C3 | B1 | phone, 4 tabs (B1 lands before B4): narrow the viewport until the tabs overflow (320 px, the longest locale): heading and bar on one row, `scrollWidth <= innerWidth`, the h2's height is one line | two rows | one row, the bar scrolls inside itself | e2e: the same-row check fails today |
| C3b | B4 | C3 again with 5 tabs as an operator admin, 360 px | n/a | as C3 | the C3 e2e, run with the lanes tab |
| C4 | B1 | with `close_buttons: 'windows'`, the end close X is the last element of the header row on desktop | yes | yes (C) | e2e sets the claim, reads `[data-close-side=end]` as the header's last child (desktop only: no X on a phone). The default `'mac'` renders the start X only (`wui/utils/view-prefs.mjs:77-79`, `UiCloseButton.vue:18` `v-if="shown"`): twin C4b |
| C4b | B1 | the default `close_buttons: 'mac'`: the start X comes before the heading, no end X, the bar runs to the row's end | yes (start X first) | yes (C) | the same e2e with the default claim: `[data-close-side=start]` precedes the h2, `[data-close-side=end]` absent |
| C5 | B1 | `monitoring-costs.test.mjs` and `rail-order-default.test.mjs` find the bar by data-test | pass | pass (C) | the two files, unchanged |
| C6 | B2 | a dry-run spawn with `SPAWN_ISSUE=SPL-n` and a brief naming `topic:<uuid>`: the lane-map put line | `--topic ''`, no `--issue` | `--topic <uuid> --issue SPL-n` | `test-spawn-dry-run.sh` case greps the PLAN line |
| C6b | B2 | a brief carrying a spool task alias uuid and a `/t/<uuid>` topic | `--topic ''` | `--topic` = the `/t/` uuid, never the alias uuid | the same test, the alias uuid planted first in the file |
| C6c | B2 | the queue placer launches an ask whose topic is a full uuid | no `SPAWN_LANE_TOPIC` | `SPAWN_LANE_TOPIC=<uuid>` in the launch env | placer test with `SPAWN_PLACE_LAUNCH_CMD` recording its env (valid only because the value is set before the branch, 3.4); twin: an ask topic `dispatch-5e7b15c9` sets none |
| C7 | B2 | the brief names only an 8-hex short id | `--topic ''` | `--topic <8 hex>`, unchanged | the dry-run test greps the PLAN line |
| C7b | B3 | `lane_op put` with an 8-hex topic: one match, and two topics sharing the prefix | stored as sent | the full uuid; `''` for two matches | Go test, memory store and Postgres |
| C8 | - | `agent-id-retire.sh c-NNN` closes its lane row | yes (`agent-id-retire.sh:292-295`) | yes (C) | the retire test's `lane-map.sh done` step |
| C9 | B3 | `lane_op put` with `issue_key: "SPL-3075"`, then `list` | field dropped | returned | Go test on the memory store and on Postgres |
| C10 | B3 | `issue_key: "spl 1"` | n/a | refused, row unchanged | Go test; twin: `"SPL-1"` is stored |
| C11 | B3 | `GET /v1/operator/fleet-lanes` as an operator admin | no route | 200, active rows only | Go test: a `live` row 2 h old with no token burn for 2 h is absent |
| C11b | B3 | a `live` row 3 h old, `agent_box` `sat`, whose agent burned tokens 5 min ago under `box_tag` `sat` | no route | present | Go test on Postgres; twin: the same burn under another `box_tag` leaves the row absent |
| C12 | B3 | the same as a non-admin member of the operator workspace, and as an admin of another tenant | no route | 403 | Go test |
| C13 | B3 | a `BOX-0` row and an upper-case `CLE-77` row, both live and fresh | n/a | absent | Go test; twin: a fresh `c-077` row is present |
| C14 | B3 | a lane whose topic links SPL-1 and whose own key is SPL-2 | n/a | `issues` = SPL-1, SPL-2, each once; **3.39: SPL-2 only** | Go test; twin: a lane with SPL-1 as both lists it once |
| C14b | B3 | a lane whose topic belongs to tenant B | n/a | `topic_title ""`, `issues` = the lane's own key only, no tenant B data | Go test on Postgres; twin: the same topic in the operator tenant is titled |
| C15 | B4 | `MONITORING_TABS` ids | 4, no lanes | `[..., 'tokens', 'lanes']`, lanes `operatorsOnly` | `monitoring-tabs.test.mjs:25` order assertion |
| C16 | B4 | `visibleMonitoringTabs({ operator: false })` | no lanes | no lanes (C) | unit test |
| C17 | B4 | the Lanes page, a mock fleet of 3 lanes: a row's discussion link | page absent | `href` = `/t/<uuid>` | e2e on the mock bundle |
| C18 | B4 | a fake clock: the page fetches at 0 s and at 60 s, not at 30 s; none while hidden | n/a | as stated | unit test on the poll helper |
| C19 | B4 | i18n: `monitoring.tab.lanes` and the page keys in all 19 locales | missing | present; the `i18n-untranslated` and `i18n-no-raw-text` counts not raised | the two ratchet tests |
| C20 | B4 | initial JS budget (`ci_initial_gzip_kb`) | n/a | not raised: the page is its own chunk | `csi-spl-orc/src/bash/scripts/perf-budget.py` |
| C21 | B5a | `GET /v1/view/issues?discussion=<uuid of topic 5e7b15c9>` | no such filter | the issues linked to that topic only, SPL-3075 among them | Go test: an unlinked issue is absent |
| C21b | B5a | `?discussion=abc` | ignored | 400 `bad_request`, never 500 | Go test on Postgres (the memory store would not throw) |
| C22 | B5a | the filter with a topic of another tenant | n/a | empty list, never that tenant's issues | Go test; twin: the same link in the caller's tenant is listed |
| C23 | B5b | topic `/t/<uuid>` with a linked issue: a chip `SPL-n` to `/issues?issue=SPL-n`, with its `aria-label` | no chip | the chip | e2e on the mock bundle |
| C24 | B5b | a topic with no linked issue | no chip | no chip, no empty row (C) | e2e |
| C25 | B6 | two active operator lanes, one on a w1 topic, one on a w2 topic: `GET /v1/view/lanes` as an `admin` of w1 | no route | 200, the w1 lane only, `agent_box ""` | Go test on Postgres (RLS, tenant scope); twin: the same call as an admin of w2 lists the w2 lane only. Master today 404 on the route |
| C25b | B6 | C25 as w1's owner (`biz_owner`, no `admin` role), and as a member whose primary role is `developer` with `admin` as a second role | no route | both as C25 | Go test; twin: the same member without the `admin` role gets 403 (C26) |
| C26 | B6 | a plain member of w1 (`developer` only): the route, and the tab | no route; no tab | 403 `forbidden`; `visibleMonitoringTabs({ staff: false })` has no lanes | Go test + unit test; twin: `{ staff: true }` has lanes |
| C26b | B6 | `normalizeMe` on a me body with `roles: ['developer', 'admin']` | `roles` dropped, not staff | staff | unit test on `wui/utils/access.mjs` |
| C27 | B6 | an operator admin: `GET /v1/operator/fleet-lanes` still lists the w1 AND the w2 lane, with `agent_box` and the own keys; the WUI tab reads that route | as B3 | unchanged (C) | B3's `fleet_lanes_view_test.go` unchanged and green; WUI e2e on the mock bundle as an operator |
| C28 | B6 | an active lane with no topic, one on an operator topic | no route | neither in w1's view | Go test; twin: the same lane with the w1 topic's full uuid is listed. v1.1 also had a lane put with an 8-hex short id of a w1 topic, stored `""`; B7 reverses that (C28b) |
| C29 | B6 | a w1 lane whose own key is SPL-2 (operator) and whose topic links w1's issue 5 | no route | `issues` = w1's key for 5 with its status only; SPL-2 absent | Go test on Postgres; twin: the operator view of the same lane lists SPL-2 |
| C30 | B6 | a w1 lane on a w1 topic the calling admin may not open (`canReadTopic` false) | no route | absent | Go test; twin: a topic the caller may open is listed |
| C28b | B7 | an operator box puts a lane with the 8-hex short id of a w1 topic | stored `""` | stored as the w1 topic's full uuid | Go test on Postgres (`TestWorkspaceLanesShortID`) |
| C31 | B7 | C28b's lane: `GET /v1/view/lanes` as w1's admin, and as w2's | w1 empty | w1 lists it with w1's title, no box; w2 lists nothing; neither sees C32-C34's lanes | Go test on Postgres |
| C32 | B7 | the short id starts a w1 AND a w2 topic | `""` | `""` | Go test; red control: accepting more than one match stores one |
| C33 | B7 | the short id starts an operator AND a w1 topic | the operator's | the operator's | Go test |
| C34 | B7 | a box of workspace `other` puts the short id of a w2 topic | `""` | `""` | Go test; red control: no operator-only check stores w2's uuid |
| C35 | B7 | the operator view (3.3) of C28b's lane | n/a | listed, no w1 title or text | Go test; red control: titles read in every workspace leak `W1 build` |
| C36 | B7 | a brief whose only topic source is `Task: dispatch-55fd7531` | `--topic ''` | `--topic '55fd7531'` | dry-run test (`test-spawn-dry-run.sh`); twin C36b: `Task: dispatch-orc-...` and a longer word (`dispatch-55fd7531x`) give `--topic ''` (v1.3: prose `on task dispatch-...` now fills it, C38) |
| C37 | B7 | owner HUM-10, discussion `7e25d7ab`, msg `bd450d6a`: one person, a `regular_user` of the operator workspace and an `admin` of w1, with a w1 lane and a w2 lane active | 403 on both routes in the operator workspace; w1 lists its lane | unchanged (C): `GET /v1/operator/fleet-lanes` and `GET /v1/view/lanes` in the operator workspace 403; in w1 the w1 lane only | Go test `TestLanesAllWorkspacesOperatorAdminOnly`; red control: dropping the admin check in `operatorActor` lists both lanes; twin: the operator admin lists both |
| C38 | B8 | a brief whose only topic source is the prose report task `--task dispatch-1be0e370` | `--topic ''` | `--topic '1be0e370'` | dry-run test (`test-spawn-dry-run.sh`) |
| C39 | B8 | a rotation: the seed names no topic, `<spool root>/<ID>/lifetime/brief.md` names `topic <uuid>` | `--topic ''` | `--topic '<uuid>'` | dry-run test |
| C40 | B8 | an ask queued on `dispatch-<8 hex of a w1 topic>`: `GET /v1/view/lanes` as w1's admin | absent | a row, `state queued`, scope = the summary, `topic_id` = the w1 topic, `wait ""` | Go test (`TestLanesQueuedAsk`); twin: the same as w2's admin lists nothing |
| C41 | B8 | the same ask: `GET /v1/operator/fleet-lanes` | absent | a `queued` row after the live ones; an ask on `gc-sat` too, with no topic | Go test |
| C42 | B8 | a live lane on a w1 topic: the operator route | no workspace | `workspace` w1, `workspace_name` its name; a lane with no topic names the operator workspace | Go test |
| C43 | B8 | the Lanes table, operator and w1 admin | no column | the last `th` is the workspace column, every row's last cell its name; at 360 px the column is still in the DOM | WUI unit (`monitoring-lanes.test.mjs`, `fleetLanesOf` keeps the fields) + e2e |
| C44 | B8 | a `queued` row in the table | n/a | the agent cell says queued, the wait cell "waiting for room" when `wait` is empty | WUI unit + e2e |
| C45 | B10 | `MONITORING_TABS` ids, and who sees Topics | no topics | `[..., 'lanes', 'topics', 'file-streams']`; Topics shows exactly when Lanes does | `monitoring-tabs.test.mjs`; e2e C3b (six tabs for an operator admin); control: a plain member has neither |
| C46 | B10 | the Topics page on the mock fleet with a fourth lane on c-085's topic | page absent | 3 rows for 4 lanes, newest activity first; the shared topic lists c-085@box-a and c-733@box-a (Live), SPL-3075, SPL-3215 and SPL-4421 each once, `#monitoring`, its workspace, "1 min ago"; the no-topic lane in a "No discussion" row | e2e `topicsTab` on the mock bundle + unit `topicsOf`; control: another workspace's topic links nothing and shows no channel |
| C47 | B10 | initial JS budget | n/a | not raised: no Topics code in the initial download | e2e chunk check + `perf-budget.py` |
| C48 | B10 | `topic_channel` on both lanes routes | absent | the channel where the title is set; `""` for another workspace's topic and no topic | Go `TestLanesTopicChannel`; red on master (every channel `""`) |
| C213 | SPL-8006 | asks queued on `dispatch-<word>` with an operator discussion, with a w1 discussion, and `gc-sat` with no discussion and no summary: `GET /v1/operator/fleet-lanes`, then `GET /v1/view/lanes` as w1's admin | `topic_id ""`, no `brief` | `topic_id` = the discussion with its title and workspace (op, w1), `brief` = the slug, scope = the summary else the slug; `gc-sat` no topic; w1 lists its row with no slug | Go test (`TestLanesQueuedLinkedObjects`) |
| C214 | SPL-8006 | a queued row with `brief`, topic and issue in the Lanes table | `brief` dropped, the id cell a dash | the id cell shows the slug (no brief: a dash), the topic and issue are links, the id column sorts and filters by the slug | WUI unit (`monitoring-lanes-queued-links.test.mjs`) + e2e (`monitoring-lanes-queue.test.mjs`) |

## 5. Build rows

Disjoint files per row. B1 goes first and alone: it needs no data.

| row | area | files (only these) | after | cases |
|---|---|---|---|---|
| B1 tab row | wui | `wui/pages/monitoring.vue`; `wui/assets/css/main.css` (the `.monitoring-tabs` / `.monitoring-tab` rules at :1580-1584 with the scrollbar rule, one `.monitoring-page .feed-header h2` rule, one line in the phone block near :1003); the cases go into the existing `csi-spl-wui/tests/e2e/monitoring-costs.test.mjs` (a new e2e file moves the shard spread: if one is added, `node --test tests/unit/e2e-shard-pack.test.mjs` runs before the push) | - | C1-C5 |
| B3 hub view | rdb, api | a new `rdb/<next>_fleet_lanes_issue_key.sql` (3.4); `hub/box_lane.go`; new `hub/fleet_lanes_view.go` + `_test.go`; `store/fleet_lane.go`, `store/fleet_lane_postgres.go` and the memory store's fleet-lane methods; one line in `hub/server.go` (:487) | - | C7b, C9-C14b |
| B2 lane row data | orc | `orc/features/spawn-agents/scripts/lane-map.sh`, `spawn-core.inc.sh` (`_spawn_lane_put` only), `orc/run/spl-spawn-place.func.sh` (the launch at :547-552 only), the lane-put run action, their tests under `orc/features/spawn-agents/tests/` and the placer's test | B3 on master (the issue field, the short-id resolution) | C6-C7 |
| B4 Lanes tab | wui | `wui/utils/monitoring-tabs.mjs`; new `wui/pages/monitoring/lanes/index.vue`; new `wui/utils/monitoring-lanes.mjs`; the hub client's fleet-lanes call; `csi-spl-wui/i18n/locales/*.json` (new keys only); `csi-spl-wui/tests/unit/monitoring-tabs.test.mjs`; new `tests/unit/monitoring-lanes.test.mjs`; C17 and C3b in an existing monitoring e2e file (or a new one plus the shard-pack test) | B1, B3 | C3b, C15-C20 |
| B5a issues by discussion | api | `hub/issues.go` (the list filter only), its test; `store/issues.go` (one NEW interface method beside `ListIssues` at :392, which keeps its signature, and its memory store body) and `store/issues_postgres.go` (the new method only) | - | C21-C22 |
| B5b topic issue chips | wui | `wui/pages/t/[task_id].vue` (or its header component), new `wui/components/TopicIssueChips.vue`, its locale keys, its tests | B5a | C23-C24 |
| B6 workspace lanes (O1 = B, 3.6) | api, wui | `hub/fleet_lanes_view.go` (factor the active rule and the row fill out of `fleetLanesView`; 3.3's behaviour unchanged); new `hub/workspace_lanes_view.go` + `_test.go`; one line in `hub/server.go` beside `routeFleetLanes` (:488); `hub/openapi.json` (the new path); `wui/utils/access.mjs` (`normalizeMe` keeps `roles`) and its unit test; `wui/utils/monitoring-tabs.mjs` (the lanes row and the `staff` rule); `wui/pages/monitoring.vue` (pass `staff`); `wui/pages/monitoring/lanes/index.vue` (pick the route); the hub client's lanes call in `wui/utils/spool-client-lazy.mjs`; `csi-spl-wui/tests/unit/monitoring-tabs.test.mjs`; the B4 lanes e2e file (C27's operator case). No store, rdb or orc file | B2, B3 and B4 on master (B4 owns the tab row, the page and the client call that B6 changes) | C25-C30 |
| B7 workspace a lane works for (3.7) | api, orc | `hub/box_lane.go` (`laneTopic`, new `laneTopicElsewhere`); `hub/workspace_lanes_view_test.go`; `orc/features/spawn-agents/scripts/spawn-core.inc.sh` (`_spawn_lane_put` only); `orc/features/spawn-agents/tests/test-spawn-dry-run.sh`. No store, rdb or wui file, no new text key | B6 on master | C28b, C31-C37 |
| B8 rows complete (3.8) | orc, api, wui | `orc/features/spawn-agents/scripts/spawn-core.inc.sh` (`_spawn_lane_put`, new `_spawn_lane_topic`) and `test-spawn-dry-run.sh`; `hub/fleet_lanes_view.go`, `hub/workspace_lanes_view.go`, new `hub/lanes_queued.go` and their tests; `wui/pages/monitoring/lanes/index.vue`, `wui/utils/monitoring-lanes.mjs`, its unit test, the lanes e2e, `csi-spl-wui/i18n/locales/*.json` (new keys only, agy review). No rdb, no store, no placer file | B7 on master | C36b, C38-C44 |
| B10 Topics tab (3.10) | api, wui | `hub/fleet_lanes_view.go`, `hub/workspace_lanes_view.go` (`topic_channel` only), new `hub/lanes_topic_channel_test.go`, `hub/fleet_lanes_view_test.go` (the decoded field); `wui/utils/monitoring-tabs.mjs`; new `wui/pages/monitoring/topics/index.vue`, new `wui/utils/monitoring-topics.mjs`; `wui/utils/monitoring-lanes.mjs` (`sortRowsBy`, `uniqSorted`, `ageMatches` exported; `topicChannel`; the `topics` mock); `csi-spl-wui/i18n/locales/*.json` (new keys only, agy review); `tests/unit/monitoring-tabs.test.mjs`, new `tests/unit/monitoring-topics.test.mjs`; `tests/e2e/monitoring-costs.test.mjs`. No rdb, store or orc file | B9 on master | C45-C48 |
| B9 agent card tabs (3.9) | wui | `wui/pages/monitoring/agents/[id].vue`; new `wui/utils/agent-card-tabs.mjs`; `wui/utils/monitoring-lanes.mjs` (`agentLanes`, `laneDeepLink`, `readLanes`); `wui/pages/monitoring/lanes/index.vue` (the `?lane=` deep link); `csi-spl-wui/i18n/locales/*.json` (four new keys, agy review); `tests/unit/monitoring-lanes.test.mjs`; `tests/e2e/monitoring-takeover.test.mjs`. No hub, rdb or orc file | B8 on master | - |

Order: B1, B3 and B5a may run at once (B3's store interface is
`store/fleet_lane.go:65`, B5a's `store/issues.go:392`: different files); B2 after B3; B4 after B1 and B3;
B5b after B5a. B4 and B5b both add locale keys: they land one after the
other, and each ends with an agy review of its text (the language rule).
B6 after B2, B3 and B4, and after the v1.1 review.

## 6. Panel decisions

Seats: editor c-898@sat (claude), seat c-228 (second box) (claude,
msgs `a7c15b01`, `abea4bdc`), seat a-277 (second box) (agy, msg
`1c6e077e`). The mistral seat (m-039, second box) was voided after two
failed tries (c-002 msg `54ed5f39`). All three seats: P1-P6 no dissent.

| # | question | decision | reason | dissent |
|---|---|---|---|---|
| P1 | what is "active" | `live` AND a lane id AND (fleet-tokens `last_active` within 15 min OR `updated_at` within 60 min), joined on `agent_id` + `box_tag = agent_box`; the row field is `last_active`, not `online` | lanes are often not in the roster (`spl-lane-issue.func.sh:164-166`), so presence reads false; the token burn is already a per-agent heartbeat every 30 s behind the same gate (2.2); the join matches in prd (25 of 27 active rows by burn, 3.2) | none |
| P2 | the 172 stale `live` rows | the view's cut-off hides them; no close action, no prd write | all last written on or before 2026-10-14 (2.2); retire already runs `lane-map.sh done` (`agent-id-retire.sh:292-295`) | none |
| P3 | issue keys on the lane row | yes, as well as through the discussion | the view already computes them, and the lane's own issue is often not linked to the row's topic | none |
| P4 | poll or push | poll every 60 s | it matches Tokens and needs no socket change; the claude seat believes, unchecked, that no fleet-lane frame exists on the WUI socket | none |
| P5 | the phone | one row, 12 px after the heading, the bar scrolls inside itself with no scrollbar shown | no end X on a phone (`SectionClose.vue:9`); the h2 rule of 3.1 keeps the heading whole | none |
| P6 | does Reporting T053 reuse B3's view | no, it keeps its own history query | spec 143:720 names `fleet_asks`, `box_beats` and registry logs; `fleet_lanes` keeps a `done` row only 7 days | none |

## 7. Owner questions

Only the owner can answer these. The dispatcher posts them after v1.0.
The build does not wait on O1: v1.0 builds (A), the safe side (3.2), and
(B) would be its own later row. The agy seat recommends (A): lane rows
name fleet boxes, branches and agent ids, and (B) needs cross-tenant
filtering out of this spec's scope. The claude seats raised no
dissent on (A) as the default.

```poll
O1. Who may see the Monitoring Lanes tab?
(A) Operator admins only, like the Tokens tab
(B) Also each workspace's admins, for the lanes working on that workspace's own topics only
```

**O1 answered: B** (v1.1). Owner HUM-10, in the topic above:

| msg | text |
|---|---|
| `4982c60e` (poll `a063c1ac`) | "Answer: B — Also each workspace's admins, for the lanes working on that workspace's own topics only" |
| `1b07dd26` | "O1. Who may see the Monitoring Lanes tab? Actually, both the business owners and admins can see them." |

So: an operator admin sees every lane (3.3, as built); each workspace's
owners (`TenantOwner`) and admins (`admin`) see only the lanes working on
that workspace's own topics (3.6, row B6). B1-B5 are unchanged.

**O2 and O3 (3.22).** Asked as one form through the dispatch holder:

```poll
O2. Where do the Queue tab's plans come from?
(A) Open issues; a planner files an issue for each round and spec row when its plan is signed (recommended: the one place that already has a priority and a UI)
(B) Read the plan files in git as they are; no priority can be stored on those rows
(C) A new plans table, with its own priority beside the issues'
(D) Only the work groups' waiting rows
```

```poll
O3. "Lower priority would mean using more resources": which way?
(A) A lower NUMBER gets more: prio 1, the highest today, gets the most agents
(B) A lower IMPORTANCE gets more: prio 5 gets the most agents
```

**O2 and O3 answered: A and A.** Owner HUM-10, t1 topic `c1400bbb`, poll `ea4fd300`:

| msg | text |
|---|---|
| `9d3f3f35` | "Answer 1: A — Open issues; a planner files an issue for each round and spec row when its plan is signed (recommended) Answer 2: A — A lower NUMBER gets more: priority 1, the highest today, gets the most agents" |

So: plans are open issues (3.22.5, rows Q7, Q8), and the filing is row Q12. A lower
number gets more agents (3.22.9, row Q9). No row waits on the owner now.

## 8. Panel record

| when (UTC) | who | what |
|---|---|---|
| 2026-10-23 15:26 | c-898@sat | v0.1 landed, `20b5d6eae` |
| 2026-10-23 17:07 | c-898@sat | panel sha `20b5d6eae` and editor findings 1-3 to the claude seat (msg `5a638be8`) |
| 2026-10-23 17:10 | c-228 (second box) | claude seat findings (msg `a7c15b01`): 33 rows checked; gaps folded in as 2.1 h2, 3.1 underline, 3.3 one tenant, 3.4 sources and dry run, 3.5 400, C2b, C3/C3b, C6b, C6c, C7b, C11b, C14b, C21b, B1 shard note, B3 `<next>` and `server.go` |
| 2026-10-23 17:2x | c-228 (second box) | re-check of v0.2 (msg `abea4bdc`): 8 rows; folded in as the placer seam (:547-552, set once before the branch), the C6c alias twin, the burn join key with its prd measure (2.2, 3.2, C11b), B5a's store files; P1-P6 and O1 no dissent |
| 2026-10-23 22:38 | c-898@sat | panel sha `35a7f08fd` confirmed to the agy seat a-277 (second box) (msg `9960aade`) |
| 2026-10-23 22:42 | a-277 (second box) | agy seat findings (msg `1c6e077e`), checked on `369b25d5f`: 12 rows, 7 OK; folded in as 3.1 first-tab padding kept and no scrollbar, 3.2 long cells and table wrap (the cited lines corrected to `0096:22` and `token-burn.css:5`), 3.2 text reuse, 3.4 `0214` landed, 3.5 chip `aria-label`, C4 under `'windows'` plus C4b, 3.5 and B5a `ListIssues` kept (20 callers by the editor's count; the seat said 23); P1-P6 no dissent; O1 recommends (A) |
| 2026-10-23 22:4x | a-277 (second box) | signs `a60967dab` (msg `9305635a`), no dissent |
| 2026-10-23 22:4x | c-228 (second box) | signs `a60967dab` with dissent D1 (msg `f6fc3588`): 3.1 gave the bar both a 20 px and an 8 px margin, and the phone's 12 px was ambiguous; fixed in 3.1 (bar margin 8 px, label at 20 px; phone: label at 12 px, nav margin 0). Also folded: the he and tr forms in 3.2 |
| 2026-10-23 22:5x | c-898@sat | D1 fix landed `5a8621a23`; re-sign asks to both seats (msgs `4c458805`, `efdf7279`) |
| 2026-10-23 22:5x | c-228, a-277 (second box) | both sign `5a8621a23`, no dissent (msgs `0ed0fbf6`, `9f5cd2dd`). Panel closed |
| 2026-10-23 22:54 | c-002@sat | ACCEPTED the panel result on `0b4e55c9f` (msg `64bc4a7e`); O1 goes to the owner, the build rows get placed |
| 2026-10-24 | c-995@sat (claude) | v1.1, SPL-3210: O1 = B recorded (section 7), 3.2 changed, 3.6, C25-C30 and B6 added; code read on `0073343c2`; no prd read. One cross-vendor review of v1.1 to follow |
| 2026-10-26 | c-283@sat (claude) | v1.2, SPL-3514: 3.7, C28b, C31-C36 and B7 added, C28 narrowed; code read on `a066b182e`; prd read 10:08-10:12Z (3.7). One cross-vendor review (R7) before B7 lands |
| 2026-10-26 | c-283@sat (claude) | v1.2, SPL-3514: C37 added (owner msg `bd450d6a`: only the operator admin sees every workspace's lanes); master already holds it, the test pins it |

Editor findings folded in: retire already closes the lane row (C8 is a (C)
control, no build); the stale-row data of 2.2 (P2); the migration number is
not pinned (3.4).

## 9. Signatures

v1.0 is signed by each seat's own message; the editor records each
message id here after it arrives.

| seat | on `a60967dab` | on the D1 text fix `5a8621a23` |
|---|---|---|
| editor c-898@sat (claude) | the v1.0 commit | the D1 fix commit |
| c-228 (second box) (claude) | `f6fc3588`, dissent D1 | `0ed0fbf6`, no dissent, D1 resolved |
| a-277 (second box) (agy) | `9305635a`, no dissent | `9f5cd2dd`, no dissent |
