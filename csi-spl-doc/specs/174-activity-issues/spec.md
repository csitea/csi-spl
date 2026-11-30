# 174 Issues of kind `activity`: what each role seat is there to do

Version: v0.3 rc2 (2026-11-30, folds the owner's four answers of 2026-11-26,
section 0.1), spec only: nothing below is built and no activity issue is
filed. Epic SPL-2398 · Issue SPL-5170 · Class feature · Kind specs_and_docs ·
Topic ab86c60e · Task `dispatch-ab86c60e` · Author c-562 (v0.1, v0.2), c-912
(v0.3).

History: v0.1 rc `7c8bbf508`; v0.2 rc `26953161e` (R7 review W1-W10 and N1-N7
of c-573); v0.3 rc: the answers to 7.1, 7.4, 7.5 and 7.6; 7.5 B (one copy per
workspace) rewrites 3.2, 3.4 and 3.6 and adds 3.7; 7.6 B drops the role table
change from row C4; section 4 is rebuilt so a build round can be planned.
v0.3 rc2: R7 review W1-W6 and N1-N5 of c-990 (FAIL on `adc523aa2`): the sync
writes every workspace through a new operator-scope activity write (row A5),
not through desks; both spec 153 edits move to row C4; `workspace_own_lanes.go`
goes to row B3; four line numbers fixed.

Builds on [spec 060](../060-role-rotation/spec.md) (rotation),
[spec 153](../153-monitoring-lanes-tab/spec.md) section 3.11 (the role seat
mark) and [fleet roles](../../doc/md/SPEC-spool-fleet-roles.md). When built it
amends 153 section 3.11 (C51) and section 3.6 (a workspace's view shows the
role seats; both edits in row C4), 060 FR-040 (the seed gains a list), and adds a pointer to
the catalog in fleet roles (row C4). It adds no row to the fleet roles table
(7.6 B).

## 0. The owner's words (HUM-10, t1 ab86c60e, 2026-11-09)

- 93a458e9: "we should have issues of kind "activity" with the pre-defined
  activities which each one of those is supposed to be doing anyways :",
  followed by a paste of the lanes list, where a role seat reads
  `c-002@<box> <box> — claude Live role c-002 (rotation 20261109T1145Z-master) unknown Role seat`.
- 324a3a6b: "based on the requirements of the spool-hub and whenever a new
  orchestrator or dispather is instantiating it should refer to those
  activities in the lanes view"
- ab666ad6: "so those should be defined properly based on the REAL task which
  each one of the dispather or garbage collector or orehsestrator is running"

### 0.1 The owner's answers (HUM-10, t1 ab86c60e, msg 8d5f5521, 2026-11-26 15:01Z)

The form was poll `5968e056` (posted by c-003, 2026-11-09 13:23Z). It asked
four of section 7's six questions. The mapping below was read from the
form's own text in the hub (`do_spl_db_query`, prd, read-only, 2026-11-30),
not inferred from its numbering:

| answer | form question, its words | closes | owner's choice | v0.2 recommendation |
|---|---|---|---|---|
| 1 | "A standby seat in the lanes view: what should it show?" | 7.1 | **A**: its own short list (S1, S2, R1) | the same |
| 2 | "The garbage collector exists only during its pass. When should it have a row?" | 7.4 | **A**: only while it runs, with the last pass's time in the box row | the same |
| 3 | "Seats serve the whole fleet. Which workspace holds the activity issues?" | 7.5 | **B**: each workspace holds its own copy | A, one: t1 |
| 4 | "Should "accept results and give GO" be written into the dispatcher's role table?" | 7.6 | **B**: no, leave it in the runbook only | A, yes |

The holder's reply (msg 406c40e6): the answers go into this spec first, then
the build round is planned from it. 7.2 and 7.3 were not asked; their
recommendations stand (section 7).

## 1. What is there today

Tree for the file citations: `01ef3d550` (origin/master, 2026-11-30). v0.1
read them at `819870ce6` and the v0.2 review at `53befd522`; v0.3 re-read every
citation at `01ef3d550` and moved the line numbers that had shifted.

| fact | check |
|---|---|
| The kinds are `epic`, `feature`, `issue`; no later migration changes them | `csi-spl-rdb/src/sql/postgres/spool-hub/0053_issue_kinds.sql:16-17`; a grep for `issues_kind` over the migrations finds no other issue kind constraint |
| The statuses are `eval, todo, wip, diss, blocked, onhold, qas, done` plus legacy ones | `0061_issue_blocked_onhold.sql:14-16`, the last migration that adds `issues_status_check` |
| Issues, their labels and their counters are per workspace, behind RLS | `0047_issues.sql:33-36` (`issue_labels.tenant_id`); `:83-106` (`tenant_scope` and `operator_scope` on `issue_counters`, `issue_labels`, `issues`) |
| `Role seat` in the lanes view is a fixed label | `csi-spl-wui/src/pages/monitoring/lanes/index.vue:181,185`; `csi-spl-wui/i18n/locales/en.json:3975` |
| `unknown` is the topic cell of a seat: rdb 0264 stored the word, and the template tests `l.topicId` before `l.roleSeat`, so the word wins | `store/fleet_lane.go:28,42`, `index.vue:180-181` |
| A seat is recognised by its number or its scope | `hub/lanes_registration.go:29-31`; `store/fleet_lane.go:52`; the rotation writes the scope at `spl-rotate-lib.func.sh:1542` |
| The hub knows who holds each fleet lease, per workspace (`tenant_id` is in the key) | `store/fleet_lease_postgres.go:25` (`FleetLeases(ctx, tenant, now)`; the memory driver's at `store/fleet_lease.go:83`), `0094_fleet_leases.sql:16-24` |
| Two lanes views. The operator workspace's, `GET /v1/operator/fleet-lanes`, for its admins and product owners. A workspace W's, `GET /v1/view/lanes`, for W's owner and admins: it shows a fleet lane only when the lane's topic is one of W's, so a role seat (topic `unknown`) never appears there | `hub/fleet_lanes_view.go:110-152`; `hub/workspace_lanes_view.go:43,97,117-120` |
| The workspaces are listed by the operator store | `store/operator_workspaces.go:122` (`ListWorkspaces`); `hub/operator_workspaces.go:609` (`GET /v1/operator/workspaces`) |
| A lane's issue is filed through a seated desk of its workspace **on the box the action runs on**. The one hop goes to another OS user's state root on the same box (a moved desk), never to another box | `csi-spl-orc/src/bash/run/spl-lane-issue.func.sh:147-151` (passes the same `$box`); `csi-spl-orc/lib/bash/funcs/spl-desk-moved.func.sh:115` (`spl_desk_action_hop_to`) |
| There is no operator-scope issue write: issues are written by `POST /v1/issues`, in the caller's own workspace; the one `/v1/operator/issues/…` route is the origin-discussion link | `hub/issues.go:884`; `hub/issue_origin_discussion.go:28` |
| The operator already writes into one named workspace per call elsewhere: the calendar's operator writes (`operatorAuth`, one workspace, a host of another workspace is 403 `tenant_mismatch`) | `hub/calendar_operator_write.go:15-23` |
| Not every live workspace has a desk on the dispatch holder's box: prd has 23 live workspaces, 12 with a desk there | measured by the v0.3 review (c-990, 2026-11-30, n=1, read-only): `select count(*) from tenants where tenant_id <> 'system' and archived_at is null` -> 23; 13 `desk/*/*/pinned` files over both users' prd state roots |
| The GC has no agent id, so it has no lanes row | `csi-spl-doc/doc/md/gc-agent.md` section 1.3 |
| No page shows the box row `BOX-0@<box>`: its scope is load data for the placer | `spl-lane-map.func.sh:549`; `grep -rln mem_kb csi-spl-wui/src csi-spl-api/src/go/spool-hub-api/internal/hub` -> no file |

`store/` and `hub/` are under `csi-spl-api/src/go/spool-hub-api/internal/`.

## 2. Inventory: the real recurring work

### 2.1 How it was measured

Window: the 7 days up to 2026-11-09 about 12:30Z.

| source | n | limit |
|---|---|---|
| Outbox of the seats on one standby box (`<spool root>/<id>/outbox`) | c-001 5,477; c-002 496; c-003 611 | This box held neither lease when read. The holders' outboxes were not read: the box has no ssh alias for the holder's box. The c-001 and c-003 directories also hold messages sent as `g-001` / `g-003` |
| Hub `messages`, read-only (`do_spl_db_query`, prd), `from_id` a seat, by `from_box` | holder's box: c-001 1,586; c-002 3,360; c-003 439. Standby box: c-001 3,121; c-002 550; c-003 278 | Counts of a 26-character normalised opener; what a message means is my reading of the opener, not a classification by anyone who sent it. Openers under 12 messages are not listed |
| Seat transcripts, `./run -a do_*` in Bash calls, standby box, each call filtered by its own time (2026-11-02 12:30Z to 11-09 12:30Z) | c-002: 139 sessions, 1,682 Bash calls; c-003: 192 sessions, 2,412 Bash calls | One count per command per action. Claude sessions on the standby box only, so a `D` row's transcript count shows what a seat did there, including while it was not the holder. The orchestrator's transcripts were not counted: its working directory is not per-seat |
| GC | `<spool root>/dispatch/gc/` state and logs; c-001 outbox openers | One box |

Three results shape the design:

1. **The outbox is not the seat's work.** At least 3,598 of c-001's 5,477
   outbox messages on the standby box (65.7%) are sent by scripts under the
   seat's id: `rotation at` 1,969 (`spl-lane-rotate.func.sh`), `spawn-reply`
   492 (`spawn-remote.sh`), `FLEET LEASE` 436 (`spl-dispatch-lease.func.sh`),
   GC bodies 455 (`spl-gc.func.sh`), `WATCHDOG RESTART` 131
   (`spl-agent-restart.func.sh`), login check 67, done-claim check 48. The
   number counts only the openers whose sender a grep found, and only the 22
   most common openers, so it is a floor.
2. **A seat's work depends on the lease, not only on its number.** The seats
   exist on every box. The most run action on the standby seats is the lease
   check (2.5), and most of their outbox is rotation acks and forwards to the
   holder.
3. **A large item is missing from the role table.** The holder's
   acceptance of lane results and its GO on reviews (2.3 D4) is frequent and
   is not a row of [fleet roles](../../doc/md/SPEC-spool-fleet-roles.md)
   section 1. The owner decided it stays that way (7.6 B): the dispatcher
   runbook stays the one home of `ACCEPTED`, and D4 is an activity of the
   catalog, nothing more.

### 2.2 Orchestrator, while it holds the orch lease

| key | activity | source | evidence, 7 days |
|---|---|---|---|
| O1 | Answer the asks raised to it and close them | `runbook-orchestrator.md` section 2.2; `spl-wd-orch-outcome.func.sh` counts `asks_closed` | not counted separately |
| O2 | Spawn, re-seat, restart and close agents | `runbook-orchestrator.md` sections 1, 2.3, 5 | not counted: the `spaw` openers on the holder's box (552) are likely the `spawn-remote.sh` reply, so script traffic (2.1 result 1) |
| O3 | Keep the hanging-agent roster, at least every 5 minutes | `runbook-orchestrator.md` section 2.4 | not counted |
| O4 | Run the prd operations the other seats' harnesses refuse | `runbook-orchestrator.md` section 6 | not counted |
| O5 | Verify "live" claims before they reach a human | `runbook-orchestrator.md` section 1 | not counted |
| O6 | Backstop: take a post unanswered after 2 minutes, and a post that names it | `runbook-orchestrator.md` section 1; `brief-dispatcher.tpl.md` section "The owner's rule" | hub take-line notes from c-001: 1 |
| O7 | Decide what is not the owner's: placement, priority, close or keep | `runbook-orchestrator.md` section 1 | `Your` 202, `revi` 67 (openers; meaning not checked) |

### 2.3 Dispatcher, while it holds the dispatch lease (master or failover)

Master and failover do the same work; only the lease differs
(`SPEC-spool-fleet-roles.md` section 1). Every `transcripts` count in this table
comes from the standby box (2.1), so it shows less of this work than a holder
does.

| key | activity | source | evidence, 7 days |
|---|---|---|---|
| D1 | Take every new post within 3 minutes (`do_spl_take`) | `brief-dispatcher.tpl.md` section "The owner's rule"; `runbook-dispatcher.md` section 1 | hub take-line notes: c-002 75, c-003 29; transcripts (standby box) `do_spl_take` 2 + 3 |
| D2 | Answer in the topics it owns (`do_spl_desk_reply`) | `runbook-dispatcher.md` section 1 | transcripts (standby box): c-002 20, c-003 58 |
| D3 | Spawn a new lane for real lane work (`do_spl_spawn_enqueue`) | `brief-dispatcher.tpl.md` section "What to do with each message" | `Lane <id> placed on SPL-` c-002 161; transcripts (standby box) `do_spl_spawn_queue` 12 + 0, `do_spl_spawn_enqueue` 0 |
| D4 | Accept lane results and give the GO on reviews (`do_spl_review_line_check`) | `runbook-dispatcher.md:139` defines `ACCEPTED`; not in the role table, and stays out of it (7.6 B) | holder's box openers: `ACCE` c-002 423, c-003 62; `GO` c-002 139; transcripts (standby box) `do_spl_review_line_check` 4 + 0 |
| D5 | Route a follow-up to the lane that owns it | `brief-dispatcher.tpl.md` section "What to do with each message" | openers starting with a lane id: c-002 1,727, c-003 192 (my reading of the opener) |
| D6 | Check every "done / live" claim before posting it (`do_check_deploy_lag`) | `brief-dispatcher.tpl.md` section "Verify"; `runbook-dispatcher.md` section 4 | transcripts (standby box): c-002 1, c-003 1 |
| D7 | Keep the owner's topics current: status card, planned, in progress | `runbook-dispatcher.md` section 2.2 | `Status card` 67, `Planned` 79, `In progress` 39 |
| D8 | Escalate decisions and refused prd operations to the orchestrator | `brief-dispatcher.tpl.md`; `runbook-dispatcher.md` section 8 | not counted |
| D9 | Act on the unanswered sweep (`do_spl_unanswered_sweep`; the cron runs every minute) | `SPEC-spool-fleet-roles.md` section 3.2; crontab tag `csi-spl:unanswered-sweep`, `* * * * *` | transcripts (standby box): c-002 5, c-003 1 |
| D10 | Work the open asks (`do_spl_asks_open`, `do_spl_ask_close`) | `SPEC-spool-fleet-roles.md` section 4.3 | transcripts (standby box) `do_spl_asks_open` 2 + 8, `do_spl_ask_close` 0 + 6 |

### 2.4 Garbage collector, per box, one pass per slot

| key | activity | source | evidence, 7 days |
|---|---|---|---|
| G1 | Scan every agent of the box (`GC_CMD=scan`) | `gc-prompt.md` section 1; slots in `csi-spl-orc/cnf/gc/gc.conf` (`:00` claude, `:30` grok) | one box: `GC <box>` summaries 269 |
| G2 | Help a stuck agent, at most 3 minutes each (`begin`, `poke`) | `gc-prompt.md` section 2 | `GC (<box>…): y` openers 108, task `gc-<id>` 111 |
| G3 | Restart an agent an earlier poke did not move (`restart`) | `gc-prompt.md` section 2 | not counted |
| G4 | Ask to close a done and idle agent (`close-ask`) | `gc-prompt.md` section 2 | `GC (<box>…): c` openers 78 |
| G5 | Report the pass and the work share, then close (`done`, `do_spl_spawn_share`) | `gc-prompt.md` section 3 | the `DONE` line of `dispatch/gc` log, one per pass |

### 2.5 A seat on standby: the box does not hold the lease

| key | activity | source | evidence, 7 days |
|---|---|---|---|
| S1 | Check the lease; stay ready; do not route | `brief-dispatcher.tpl.md` section "Master / failover"; `runbook-orchestrator.md` section 4 | transcripts `do_spl_dispatch_lease`: c-002 259, c-003 321 (the top action of both) |
| S2 | Forward to the holder what reached only this seat | `SPEC-spool-fleet-roles.md` section 4.2 | c-002 outbox with a `(standby)` opener: at least 100 |

### 2.6 Every seat

| key | activity | source | evidence, 7 days |
|---|---|---|---|
| R1 | Take the rotation: read the handoff, ack, retire the old session, keep breadcrumbs (`do_spl_agent_handoff_note`) | spec 060; `SPEC-spool-fleet-roles.md` section 4.4 | `ACK rotation`: c-002 137, c-003 187 |

### 2.7 Looked at and left out

- **Cron jobs** (`csi-spl-orc/cnf/box-crons/box-crons.manifest`, the `csi-spl:*`
  crontab tags) are the box's work, not a seat's, even when they send under a
  seat's id (2.1). A seat's activity may name the cron it reads, as D9 does.
- **The night's reflection** is a lane with its own brief and issue
  (`brief-reflection.tpl.md`), not a seat.
- **The watcher seat** (`spl-watcher-feed.func.sh`, spec 165 row B5): the feed
  exists; no window named `watch*` runs on the standby box, the other box was
  not read. Question 7.3.
- `do_spl_rhythm_phase` (spec 166) ran twice in c-002's transcripts. Too thin
  to call an activity from this data; whoever reviews this may say otherwise.

**This inventory cannot prove it is complete.** It lists what the sources show.
Activities with "not counted" rest on the runbook alone.

## 3. The specification

### 3.1 The kind

`activity` is a fourth value of `issues.kind`.

| | epic / feature | issue | activity |
|---|---|---|---|
| means | a body of work | one thing to do | standing work a role always does |
| level | 1 | 2 or 3 | 1, no parent, no children |
| ends | when its issues end | when a commit lands or it is ended | does not end; retired only when the role stops doing it |
| statuses | all | all | `wip` (in force), `diss` (retired); every other value is refused |
| closer `do_spl_issue_close_landed` | refuses by kind | closes on a landing commit | never closes it; a commit citing it links only |
| assignee | any | any | none: it belongs to a role |
| issues board and "my issues" | shown | shown | hidden unless `kind=activity` is asked for |

An activity is a definition, not a work item: there is no run of it to close,
and no count of its passes on the row. Work that comes out of an activity (a
bug the GC finds) is an ordinary issue.

### 3.2 The one home of the set

`csi-spl-orc/cnf/role-activities/activities.tsv`, beside `cnf/gc/gc.conf` and
`cnf/box-crons/`, one row per activity:

| column | example |
|---|---|
| `slug` | `dispatcher-accept-results`: `[a-z0-9-]`, at most 31 characters, stable, never reused |
| `role` | `orchestrator`, `dispatcher`, `gc`, `standby`, `seat` |
| `title` | shown in the lanes view |
| `body` | one paragraph, becomes the issue description |
| `source` | the file or action that defines it |
| `signal` | zero or more `do_*` actions that show it happening (3.5) |
| `status` | `active` or `retired` |

The file is the one home; the issue rows are its projection, **one copy in
every workspace** (7.5 B, section 3.7). `do_spl_activity_sync` (dry run unless
`DRY_RUN=0`) creates, updates and retires the rows of each workspace, matching
on the label `activity-<slug>`, so no new column is needed and a key never
changes inside a workspace. The role goes on the label `role-<role>`. Labels
are `^[a-z0-9][a-z0-9-]{0,39}$` (`store/issues.go:120`; `activity-` plus a
31-character slug is 40) and must exist in that workspace's label catalogue
(`store/issues.go:691-694`, the memory driver), so the sync creates them in
each workspace first (A5's write does it in the same call).
An activity is exempt from the rule "no issue without an epic and a git spec"
and from the `Source:` card: the catalog row's `source` is its reference. A
row edited by hand is put back on the next sync, which logs that it did
(question 7.2, git only).

The body of a row does not restate a rule that has a home elsewhere: D4's row
says "accept lane results and give the GO" and links
`runbook-dispatcher.md` section on `ACCEPTED`; the runbook stays the one home
of what `ACCEPTED` means (7.6 B).

### 3.3 How a seat binds

A seat stores no binding. The view derives its activities from the seat number
and the hub's lease, so a rotation, a vendor switch (`c-002` -> `g-002`) or a
lease flip cannot leave the view stale. A stale lease (older than 180 s,
`runbook-orchestrator.md` section 4) reads as `standby`:

| seat | lease on this seat | role | activities |
|---|---|---|---|
| 001 | holds orch | `orchestrator` | O1-O7, R1 |
| 002, 003 | holds dispatch | `dispatcher` | D1-D10, R1 |
| 001-003 | does not hold | `standby` | S1, S2, R1 (7.1 A: its own short list, never the holder's list greyed) |
| `GC-0@<box>` | none | `gc` | G1-G5 |

The lease a seat is judged against is the lease of the fleet the seat belongs
to: a seat of the operator workspace's fleet against `FleetLeases(op)`; a seat
on a workspace W's own box (spec 153 3.17) against `FleetLeases(W)`, and with no
lease row there it reads `standby`.

Every start reads the same set, so a new session is told what it is for.
`do_spl_activity_brief ROLE=<orchestrator|dispatcher|gc>` prints keys and
titles from the operator workspace's copy (the seats are its fleet). For a
seat it prints the role's list and the standby list, and says which applies
follows the lease, because a seed is written once and a lease flips later.
Each of these includes it: the orchestrator seed (`spl_orch_rotate_seed`,
`spl-orch-rotate.func.sh:661`), the dispatcher brief
(`csi-spl-orc/src/bash/features/dispatch/brief-dispatcher.tpl.md`), the
dispatcher rotation (`spl-dispatch-rotate.func.sh`), the restore path and the
GC's first prompt (`csi-spl-orc/src/bash/features/gc/gc-prompt.md`). If the hub
cannot be read it prints the catalog without keys and the start goes on: a
rotation never fails over this list.

### 3.4 The lanes view

Each view reads **its own workspace's copy** (3.7): the operator view links
the operator workspace's keys, W's view links W's keys. A key of one workspace
is never shown in another's view.

For a role seat's row:

| cell | today | new |
|---|---|---|
| Scope | `role c-002 (rotation …)` | unchanged, `LaneRoleScope` depends on it |
| Topic | `unknown` | the role: `Dispatcher`, `Orchestrator` or `Standby`, from the hub's lease state; never the word `unknown` |
| Issues | `Role seat` | the activity keys of the reader's workspace as links, with the title on hover; the list folds to a count when long |

The hub adds `role` and `activities: [{key, title, status, last_seen}]` to the
row and returns an empty topic for a seat. `Role seat` stays only as the
fallback when the set cannot be read. The new label strings are translation
keys in every locale, checked by Google Cloud Translation
(`do_spl_lang_review_gct`, the fleet's language rule).

**The operator view** (`GET /v1/operator/fleet-lanes`): its own fleet's seats
with the operator workspace's keys. The rows of another workspace's own lanes
(`otherWorkspacesOwnLanes`, `hub/workspace_own_lanes.go:97`, row B3) follow
the same rule as spec 153 section 3.3 (a lane not of the operator workspace
gets no link), applied here to activities: a seat among them shows its role and the activity titles, no
link (their keys number that workspace's issues).

**A workspace W's view** (`GET /v1/view/lanes`): today it drops every fleet
lane whose topic is not W's (`workspace_lanes_view.go:97,117-120`), so the
seats never show. New: it shows the operator fleet's role seat rows, with
`agent_box` empty as 3.6 of spec 153 does for a fleet row, the role from
`FleetLeases(op)` and the activities from **W's copy**. W's own boxes' seats
(3.17, `ownWorkspaceLanes`, `hub/workspace_own_lanes.go:50`, changed in row
B3) show with W's copy and W's leases (3.3). A workspace whose copy is not
written yet (a new workspace before its first sync) shows the role and the
titles from the catalog with no link, never another workspace's key.

**The GC row** (7.4 A). `do_spl_gc` writes `GC-0@<box>` on `GC_CMD=start` and
clears it on `done`: the row exists only while a pass runs. The id passes the
column check (rdb 0238, `[A-Z]{2,4}-[0-9]{1,9}`), but today nothing would show
it: `hub/fleet_lanes_view.go:264` keeps only `laneIDRe` ids and `LaneIsNotLane`
(`store/fleet_lane.go:59-60`) knows only `BOX-`. Row C2 changes both. The GC
still has no agent id: `GC-0` is a row name, like `BOX-0`.

**The last pass's time in the box row** (7.4 A). `done` also writes
`gc=<UTC time>` into the box row's scope (`BOX-0@<box>`, whose token format is
`spl-lane-map.func.sh:549`). No page shows the box row today (section 1), so
the hub reads that token into a per-box `gc_last_pass` of the lanes answer and
the page shows it beside the box's name, as `GC last pass 12 min ago`, when no
`GC-0` row of that box is live. A box row without the token shows nothing.

### 3.5 What a seat is doing right now

**It cannot be known in general, and the view must not claim it.** A model
session interleaves its inbox; `heartbeat.json` gives only `progress_ts`,
`turn_since`, `tool`, `tool_since` and hashed calls.

What can be known, without a model:

- **Last seen, per activity.** The steps log (spec 160 section 3.9) names the
  tools a session ran. Matching those `do_*` actions against the `signal`
  column gives one time per activity, shown as `last seen 4 min ago`, never
  `doing`. An activity with no `signal` shows a dash, and a dash does not mean
  the work did not happen. **This has no data source today:** the log is off
  (`env.box.agent_steps_log.agents` is `[]`, `csi-spl-cnf/csi-spl/all.env.yaml:1484-1485`), it
  matches only `-wt*-<id>` claude directories, so the orchestrator and
  non-claude seats get none, and nothing carries it to the hub. Row C3 builds
  the path for claude dispatchers; every other seat shows a dash until its
  source exists. The times are the seat's, not a workspace's: they are kept
  once, in the operator workspace, and every workspace's view shows the same
  time beside its own key.
- **The GC** is exactly known: its `BEGIN <id>` / `END <id>` log lines.
- **A rotation in progress** is exactly known from `dispatch/rotate.log`.

A signal is evidence of a command, not of the job done well. Judging output
stays with the outcome checks (`spl-wd-orch-outcome.func.sh`).

### 3.6 When a role changes

1. A commit changes the role's definition and its catalog rows together, as
   one change (`Spec:` or the role runbook cited). A row is never deleted: a
   retired one stays with `status=retired` in the file, and the sync sets
   `diss` in every workspace.
2. A box cron row `role-activity-sync` runs the sync on the dispatch holder's
   box every 15 minutes, as the other holder-box rows do. Each run reads every
   workspace's activity rows and writes only what differs from the catalog, so
   an unchanged catalog and untouched rows mean no write, and a hand edit or a
   new workspace is caught at the next run (v0.2 skipped the run on an
   unchanged catalog hash; that would miss both). The next start of each seat
   picks up the new list. The lanes views change at the sync.
3. A test checks every `source` path and `signal` action still exists, and
   every role has at least one row. It cannot see an activity nobody wrote
   down, so completeness stays a review item when a runbook changes.

### 3.7 One copy per workspace (7.5 B)

**Where each copy lives.** In each workspace's own `issues`, `issue_labels`
and `issue_counters` rows (`0047_issues.sql`), behind that table's
`tenant_scope` RLS policy, numbered by that workspace's counter and keyed with
its prefix. The same activity is `SPL-<n>` in the operator workspace and
`<W's prefix>-<m>` in W; only the label `activity-<slug>` is the same. Nothing
links one copy to another, so no row crosses the tenant line.

**Which workspaces.** Every workspace `ListWorkspaces`
(`store/operator_workspaces.go:122`) returns that is not archived. An archived
workspace's copy is left as it is (no write into an archived workspace). A new
workspace gets its copy at the next sync.

**How the sync writes N workspaces.** Not through desks: a desk writes only
its own workspace, the sync can reach only the desks of the box it runs on
(the hop of `spl_desk_action_hop_to` stays on that box, section 1), and about
half the live workspaces have no desk there. A desk path would leave those
workspaces without the copy the owner chose and turn the cron red on every
run. So the hub gets one narrow operator-scope write (row A5), modelled on the
calendar's operator writes (section 1):

- `GET /v1/operator/activities?tenant=<W>`: W's `kind=activity` rows with
  their labels.
- `PUT /v1/operator/activities/{slug}` `{tenant, role, title, body, status}`:
  creates or updates W's row labelled `activity-<slug>`, creating the
  `activity-<slug>` and `role-<role>` labels in W when missing, in one
  transaction under `app.tenant_id=W`.
- `operatorAuth` only; it writes `kind=activity` and nothing else, so it is no
  general cross-workspace issue write; an archived workspace is 409, a
  workspace that does not exist 404.

`do_spl_activity_sync` reads the list of workspaces through
`GET /v1/operator/workspaces` as the operator service account, then, per live
workspace, lists its activity rows and `PUT`s the difference. The run prints
one line per workspace (`created`, `updated`, `retired`, `restored`,
`unchanged`) and one `not served: <n> archived` line that does not change the
exit code. A workspace whose write fails (hub down, a 5xx) is a
`WARN <tenant> write failed` line, the others are still written, and the run
exits non-zero; it is tried again at the next run. Every live workspace is
served, so in steady state the run exits 0 and a red cron log means something.
Dry run prints the same lines and writes nothing.

**How the views pick the copy.** By the reader's workspace, never by the
seat: 3.4. The hub matches a seat's activities to issues by the label
`activity-<slug>` inside the tenant it already reads (`fleetLaneLinks`,
`hub/fleet_lanes_view.go:316`, returns that tenant's prefix).

**Cost.** N workspaces hold N copies of 25 rows (the 25 keys of section
2 today). Every catalog change is N writes, made by one cron run. Because the
run no longer skips on an unchanged catalog (3.6 rule 2), every 15-minute run
also makes N list calls (23 today) even when nothing changed; writes stay at
zero then.

## 4. Build rows

Each is one small lane. The files of every row are disjoint from every other
row's, so the rows of one wave can run at once; the only shared file is named
in the row that waits for it. Kinds and vendors follow the fleet's kind table:
`tests`, `simple_coding` and `complex_coding` are authored by claude (agy the
backup after 2 failed tries); `specs_and_docs` by agy (claude the backup). The
R7 review is cross-vendor: never the author's vendor, never mistral; the
holder names the seat at placement. Every new test lands with its red control
(developer guide 2.12.1): RED on the planted defect, then GREEN, both outputs
in the commit body.

Waves: **1** A1. **2** (A1 deployed on dev and prd) A2, A3, A4, A5, B1, B4,
C2. **3** B2 (needs A5, B1), B3 (needs A2, A5, C2), C1 (needs B1). **4** B5,
B6 (need B3), C3 (needs B3). **5** C4 (needs all; it also carries both edits
of spec 153, so no code row touches that file).

The only files two rows share, each named in the later row: `hub/openapi.json`
(A5 adds its two routes, B3 its new fields after A5 has landed) and
`hub/lanes_activities.go` (B3 creates it, C3 fills `last_seen` after B3).

| row | kind, author / R7 | files (only these) | scope | test and red control |
|---|---|---|---|---|
| A1 store | complex_coding, claude / cross-vendor | next free migration under `csi-spl-rdb/src/sql/postgres/spool-hub/` (head today `0335`); `store/issues.go`; `store/issues_postgres*.go`; their tests | Add `activity` to the kind check. Store validation at `store/issues.go:508-509` (the kind refusal; `:501-507` fills the default kind); refuse any status but `wip`/`diss`; a `treeLevel` case (`store/issues.go:258`) gives level 1 without touching `IsEpic` (`:245`), so an activity cannot be a parent | Store tests on Postgres and memory: accepted, level 1, bad status refused, parent refused, used as a parent refused, kind change refused; **two workspaces each with `activity-x`: independent numbers, and under `app.tenant_id=W` only W's row reads** (RLS). `PRE_PUSH_TIER=full`. Red: the kind check without `activity` refuses the insert |
| A2 hub issues | simple_coding, claude / cross-vendor | `hub/issues.go` and its tests | Input `hub/issues.go:227`, filter `:665-670`, `treeKind` (`:118`); excluded from the default list | Hub tests: `kind=activity` lists it, the default does not, `done` refused 4xx; W's member reading the operator workspace's activity number gets 404. Red: the default list without the exclusion shows it |
| A5 hub operator activity write | complex_coding, claude / cross-vendor | new `hub/operator_activities.go`; its tests; its two routes in `hub/openapi.json` | `GET /v1/operator/activities`, `PUT /v1/operator/activities/{slug}` (3.7): `operatorAuth`, one workspace per call, `kind=activity` only, labels created in the same transaction | Hub tests on Postgres: a `PUT` for W lands in W only and under `app.tenant_id=W2` nothing reads; a second `PUT` with the same body writes nothing; a body asking another kind is 400; an archived W is 409, an unknown W 404; a member token (not operator) is 401/403. Red: a write that skips setting `app.tenant_id` lands the row in the operator workspace and fails the "W only" test |
| A3 closer | simple_coding, claude / cross-vendor | `csi-spl-orc/src/bash/scripts/issue-close-landed.py`; its test | The closer (`:198-205`) and the epic cascade skip activities | A citing `feat(x, SPL-n)` commit leaves an activity `wip`. Red: without the skip it goes `done` |
| A4 orc readers | simple_coding, claude / cross-vendor | `issue-epic-backfill.py`, `issue-discard-select.py` and the other open-status readers a re-grep finds in `csi-spl-orc/src/bash`, except A3's and B2's files; their tests | Skip activities in `issue-epic-backfill.py:119,240` (level 1 reads as an epic), `issue-discard-select.py:35,66` (no kind test) and the rest | Each reader's test with an activity row. Red: without the skip each picks the row |
| B1 catalog | tests, claude / cross-vendor | `csi-spl-orc/cnf/role-activities/activities.tsv`; its validity test | The catalog from section 2 (D4's body links the runbook, 3.2) | Each `source` and `signal` exists, every role has a row, a slug fits the label rule. Red: a row with a bad path, a 32-character slug |
| B2 sync | complex_coding, claude / cross-vendor | new `csi-spl-orc/src/bash/run/spl-activity-sync.func.sh`; the `role-activity-sync` row of `cnf/box-crons/box-crons.manifest`; its test | `do_spl_activity_sync` for N workspaces (3.6, 3.7) | On a stub hub of 4 workspaces (one archived, one with no desk on the box, one whose `PUT` returns 503): run twice = one set per live workspace, each with its own numbers; the deskless one served like the others (steady state, exit 0 when nothing fails); the archived one untouched and counted on the `not served` line, exit unchanged; the 503 one `WARN … write failed` and exit non-zero while the others are written; a hand edit in one workspace restored there only; a retired row goes `diss` everywhere; a new workspace gets its copy on the next run; the cron does nothing off the holder's box. Red: a sync that writes only the operator workspace fails the per-workspace count |
| B3 hub operator view | complex_coding, claude / cross-vendor | `hub/fleet_lanes_view.go`; `hub/workspace_own_lanes.go` (both `ownWorkspaceLanes` and `otherWorkspacesOwnLanes`); new `hub/lanes_activities.go`; the new fields in `hub/openapi.json` after A5; their tests | `role`, `activities`, empty topic for a seat, `gc_last_pass` per box (3.4); role from `FleetLeases`; the `GC-0` read past `laneIDRe` (`:264`) | Hub tests: holder, standby, a stale lease reads standby, a lease flip changes the set with no write, vendor letter `g-002`, another workspace's own seat shows titles and no key, `GC-0` returned, `gc_last_pass` from the token. Red: a seat linked with the wrong tenant's number |
| B4 WUI issues | simple_coding, claude / cross-vendor | `csi-spl-wui/src/utils/issues.mjs`; its unit test | `ISSUE_KINDS`, `isTopKind` and normalisers at `issues.mjs:13-14,32,251,339`; hidden from board and count | Unit tests, `pnpm run typecheck`, e2e. Red: the board count includes an activity |
| B5 WUI lanes | complex_coding, claude / cross-vendor | `csi-spl-wui/src/pages/monitoring/lanes/index.vue`; `csi-spl-wui/i18n/locales/*.json` (the new keys only); `tests/unit/monitoring-lanes.test.mjs` | Topic and Issues cells at `index.vue:178-186`, `GC last pass` beside the box; locale keys checked with `do_spl_lang_review_gct` (spec 153's C51 text: row C4) | `monitoring-lanes.test.mjs:52` (C51) rewritten to the new cells; unit tests; e2e in Chrome against the generated bundle: no `unknown` on a seat row. Red: the old template shows `unknown` |
| B6 hub workspace view | complex_coding, claude / cross-vendor | `hub/workspace_lanes_view.go`; its tests | Role seat rows in W's view with W's copy (3.4); W's own seats come from B3's `ownWorkspaceLanes` change, which B6 waits for and does not edit (spec 153's 3.6 text: row C4) | Hub tests on Postgres: W sees the seats with W's keys and prefix, never the operator workspace's; W2 sees W2's; a W with no copy yet shows titles, no link; a non-admin member of W gets 403 as today. Red: reading the operator workspace's copy shows an `SPL-` key in W |
| C1 seat start | simple_coding, claude / cross-vendor | new `csi-spl-orc/src/bash/run/spl-activity-brief.func.sh`; the include lines in `spl-orch-rotate.func.sh`, `spl-dispatch-rotate.func.sh`, `brief-dispatcher.tpl.md`, `gc-prompt.md`, the restore path; spec 060 FR-040 | `do_spl_activity_brief` and its includes (3.3) | `orch-rotate.tst.sh`, `dispatch-rotate.tst.sh`: the seed carries the role's and the standby keys; hub down still rotates. Red: the seed without the include lacks the keys |
| C2 GC row | simple_coding, claude / cross-vendor | `csi-spl-orc/src/bash/run/spl-gc.func.sh`; `spl-lane-map.func.sh` (the `gc=` token); `store/fleet_lane.go` (`LaneIsNotLane`); `gc-agent.md`; their tests | `GC-0@<box>` on `start`, cleared on `done`; `gc=<time>` in the box row on `done`; `LaneIsNotLane` knows `GC-` | `gc-agent.tst.sh`: a row during the pass, none after, a dead pass ages out, the box row carries `gc=` after `done`; store test that `GC-0` is no lane. Red: without the clear a row stays after `done` |
| C3 last seen | complex_coding, claude / cross-vendor | the steps-log box config for claude dispatcher seats; a new store file and migration for the seen times (kept in the operator workspace, 3.5); the `last_seen` fill in `hub/lanes_activities.go` after B3 has landed | Turn the steps log on for claude dispatcher seats; carry each activity's time with the seat's lane write; other seats stay a dash | One action maps to one activity; no signal gives a dash; `c-001` and `g-002` give a dash; W's view shows the same time as the operator view. Red: an unmapped action sets a time |
| C4 docs | specs_and_docs, agy / cross-vendor | `SPEC-spool-fleet-roles.md`; `runbook-dispatcher.md`; `runbook-orchestrator.md`; `csi-spl-doc/specs/153-monitoring-lanes-tab/spec.md` (C51 and section 3.6) | Fleet roles and both runbooks point to the catalog; spec 153 C51 gets the new cells (B5) and its 3.6 the role seats in W's view (B6). **No D4 row in the role table (7.6 B):** the dispatcher runbook stays the one home of `ACCEPTED` | `do_check_fleet_rules_drift`. Red: a pointer to a catalog path that does not exist fails the drift check |

## 5. Not in scope

Scheduling or triggering work from an activity; counting passes; SLA reports
per activity; activities for lane agents (a lane has its one issue); writing
D4 into the fleet roles table (7.6 B).

## 6. Risks

- **The list drifts from what seats do.** The catalog says what a seat is for;
  section 3.6's test catches only broken references.
- **A signal reads as proof of work.** 3.5 fixes the wording to `last seen`.
- **Kind switches are scattered.** Section 4 lists the ones found by grep over
  `epic`, `level` and `IssueKind*`; A1, A2, A3, A4 and B4 must re-grep at build
  time.
- **N copies drift apart** (7.5 B). One catalog and one sync writing every
  workspace keep them equal; a workspace whose write failed lags until the
  next run, and the sync's non-zero exit says so. No workspace depends on a
  desk (3.7).
- **A new operator-scope write** (A5) crosses the tenant line by design. It is
  narrowed to `kind=activity`, one named workspace per call and the operator's
  token; A5's red control proves the row lands in W only.
- **A key leaks across workspaces.** A view that read the wrong tenant would
  link a number that means another issue there; A1's RLS test and B3's and
  B6's red controls guard it.

## 7. Open questions for the owner

All closed; 7.2 and 7.3 were not asked, and their recommendations stand.

| # | question | answer |
|---|---|---|
| 7.1 | Show a standby seat with its own short list (S1, S2, R1), or the same list as the holder, greyed? | **A, own short list** (owner, msg 8d5f5521, answer 1). 3.3, 3.4 |
| 7.2 | May someone edit an activity in the web UI, or only through git? | **Not asked, recommendation stands: git only.** It follows from the one-home rule, the sync restores a hand edit, and comments stay open |
| 7.3 | Is the watcher a standing seat that needs activities? | **Not asked, recommendation stands: not yet.** No such window on the standby box (other box unread). A fact to check at build, not a decision; add it to the catalog if it runs as a seat |
| 7.4 | The GC exists only during its pass. Show a `GC-0` row only while it runs, or always, with the last pass? | **A, only while it runs, the last pass's time in the box row** (msg 8d5f5521, answer 2). 3.4, rows B3, B5, C2 |
| 7.5 | Which workspace holds the activity issues? Seats serve the whole fleet | **B, each workspace holds its own copy** (msg 8d5f5521, answer 3; against the recommendation "one: t1"). 3.2, 3.4, 3.6, 3.7, rows A1, A5, B2, B3, B6 |
| 7.6 | Should D4 (accept results, give GO) be written into the dispatcher's role table? | **B, no: it stays in the runbook only** (msg 8d5f5521, answer 4; against the recommendation). 2.1 result 3, 3.2, row C4 |
