# Hub 5xx rate pages, 2026-12-13 .. 2026-12-16: why they rose

SPL-8183 (epic SPL-2364), read-only analysis. Policy `rate_5xx` of step 070
(`csi-spl-iac/src/terraform/070-gcp-monitoring/05-policies.tf`, SPL-6724):
"HTTP 5xx in at least 3 of the last 10 minutes", prd hub. Nothing was changed
in GCP, terraform, cnf or the alert policies.

## 1. The count of record: the alert mails

`do_gcp_list_alert_incidents` cannot replay this PromQL policy, so the alert
mails are the count. Searched in the owner's alert mailbox (all mail, read
only) on 2026-12-16 for the condition text:

| day (UTC) | paged incidents |
|---|---:|
| 2026-12-13 | 6 |
| 2026-12-14 | 13 |
| 2026-12-15 | 5 |
| 2026-12-16 (to 12:00Z) | 1 |
| before 2026-12-13 (40-day search) | 0 |

n = 25. First open 2026-12-13T19:12Z, last 2026-12-16T02:02Z (open time =
the first message of each alert conversation). The prd "at least 3
/v1/view/* 5xx in five minutes" warning mails also start on the evening of
2026-12-13 and co-fire with most of these pages.

## 2. What the logs show

Each paged window was read with
`ENV=prd REQ_SINCE=<open-10m> REQ_MINUTES=30 REQ_JSON_OUT=<file> ./run -a do_spl_hub_request_minutes`
(csi-spl-orc, env SA, no read truncated), and the saved reads were grouped by
route, status, latency, revision and error line. Windows overlap; totals below
are de-duplicated by log entry id.

- 254 distinct 5xx in the 25 windows, all 503.
- 199 of 254 (78 %) are `GET /v1/view/flow?counts_only=true` (the Flow badge
  count), every one answered after 5.0-6.0 s: the hub's view limit
  (`SPOOL_HUB_VIEW_TIMEOUT` 5s, SPL-2866) cut it to `503 view_timeout`.
- The hub's own lines for the same minutes: `flow read: canceling statement
  due to statement timeout (SQLSTATE 57014)` x 203, `flow read: context
  deadline exceeded` x 21.
- Callers of those 199: browsers only, 10 distinct callers, the top two 88 %.
- 23 of 25 windows have 3 or more minutes with a Flow count 5xx on their own;
  the other 2 (12-15 10:08Z, 12-15 21:14Z) have 1-2 such minutes plus a
  `/v1/ws` 503 minute during a Cloud Run autoscaling instance start.
- Revisions serving: 02356, 02368, 02381 (three hub releases); the 5xx follow
  no one revision.

### 2.1 Since when: the Flow count got slow over about one day

Latency of `/v1/view/flow?counts_only=true` in 30-minute windows (n = the
requests in the window):

| window start (UTC) | n | p50 | p95 | max |
|---|---:|---:|---:|---:|
| 2026-12-12 19:00 (control) | 82 | 0.22 s | 0.64 s | 0.75 s |
| 2026-12-12 22:30 (control) | 326 | 0.41 s | 1.19 s | 1.47 s |
| 2026-12-13 18:30 (control) | 101 | 1.54 s | 3.55 s | 4.88 s |
| 2026-12-13 19:02 (first page) | 109 | 1.95 s | 5.68 s | 6.02 s |
| the 25 paged windows | 34..155 each | 0.34..3.35 s | 3.54..6.00 s | 5.02..20.44 s |

The control windows 12-13 06:30, 12:00 and 15:00 had no Flow count request
(no web user), so the climb between 12-12 22:30 and 12-13 18:30 cannot be
cut finer from the request log.

## 3. Causes

| # | cause | paged windows | first / last seen | evidence | since when |
|---|---|---:|---|---|---|
| C1 | The Flow badge count query (`counts_only`) runs past the 5 s statement limit for the heaviest members | 25 of 25 (23 alone) | 12-13 19:06Z / 12-16 02:03Z | 199 of 254 5xx; SQLSTATE 57014 lines; latency table 2.1 | p50 0.22 s on 12-12 19Z, 1.54 s on 12-13 18:30Z, at the 5 s cap from 19Z |
| C2 | Other views time out in the same minutes (the Flow page, topics, topic, channels, issues, tags, lanes, roster) | 11 of 25 | 12-13 19:06Z / 12-16 02:03Z | 39 of 254; `topics per_topic` and `box locks list` deadline lines; bursts of 21 (12-14 18:34Z) and 9 (12-14 20:04Z, 12-15 22:34Z) in one minute | with C1 |
| C3 | `/v1/ws` and `/v1/pins` 503 at a Cloud Run autoscaling instance start | adds the third minute in 2 of 25 | 12-13 21:44Z / 12-15 21:10Z | 15 of 254; in the 3 windows checked (12-14 01:17Z, 12-15 10:08Z, 12-15 21:14Z) the system log has "Starting new instance. Reason: AUTOSCALING" within 2 min | known (SPL-6724) |

Shown: C1 is the route, status and SQL error of 78 % of the 5xx and is
present in every paged window; C3 is the instance-start pattern SPL-6724
already describes.

Only suggested, not shown:

- Why the count got slow. The climb is gradual over about a day, not a step
  at one deploy, which suggests the data behind one or two members' Flow
  grew (the counts are per member). The two most recent changes to the
  counts SQL, SPL-7689 (2026-12-11, `loop_id` in the flow door) and SPL-7654
  (2026-12-12, silent loops), land before the climb and are candidates; no
  query plan was read.
- C2 as a spill-over of C1: slow counts hold a pool connection for 5 s each,
  and the badge is re-read on every WebSocket reconnect
  (`csi-spl-wui/src/stores/flow.ts`, `readCounts`).
- 12-15 21:14Z and 22:39Z show p50 back near 0.35 s with p95 still at the
  cap, after the 2026-12-15 channel-retention change (SPL-7921); one window
  each (n = 95 and 48), not a trend.

## 4. Fixes proposed (drafts, for the dispatch holder to place)

1. **F1, the counts query (complex_coding, csi-spl-api).** Read the plan of
   `flowCountsSQL` / `flowEventCountsSQL`
   (`csi-spl-api/src/go/spool-hub-api/internal/store/flow_postgres.go`) for
   the slowest members, on dev with prd-shaped volume, and bound the count by
   an index or by counting only what the read marks leave unread. Test: a PG
   store test with a large per-member flow that asserts the count's plan has
   no sequential scan of `messages` / `flow_events`, and a timing budget well
   under the 5 s view limit.
2. **F2, one count read at a time (simple_coding, csi-spl-wui).**
   `stores/flow.ts` `readCounts` runs on startup and on every reconnect; keep
   one in flight, skip it when a live `flow` frame already brought the
   counts, and back off after a `503 view_timeout`. Test: a unit test that
   counts the `counts_only` calls over a burst of reconnects.

No alert policy change is proposed: each of these 503s is a real answer a
member saw. C3 stays with SPL-6724.

### 4.1 A needless caller: the agent hook asked about a hashed task id (SPL-9756)

Each lane's hook (`spool-agent-hook.sh`, `brief_topic`) asks the hub once a
minute whether its discussion is paused. It took the brief's `Ask-Topic:`
first, also when that is a version-5 id, the hash of a task name. The hub
resolves such an id by reading every topic id of the workspace (`TopicIDs`,
from `laneTopicOfRelayHash`), and a hash that names no topic reads "live", so
the lane worked on while the discussion on its `Topic:` line was paused. A
sample on one box (SPL-9751's lane, n = 17 hook reads in about 350 s) had 8
such ids. Now a version-5 id gives way to a real one in the brief; the exit
gate (`kill-your-self-report.sh`) had the same fault and the same repair:

| brief lines | id asked before | id asked now |
|---|---|---|
| `Ask-Topic:` v5, `Topic:` v4 or 8 hex | the v5 hash | the `Topic:` id |
| `Ask-Topic:` v5, `Discussion:` only | the v5 hash | the `Discussion:` id |
| `Ask-Topic:` v4 or 8 hex, any `Topic:` | the `Ask-Topic:` id | the same |
| `Ask-Topic:` v5, no real topic | the v5 hash | the same |
| no `Ask-Topic:`, `Task:` v5 first, `Topic:` v4 | the v5 hash | the `Topic:` id |

A review seat's `Topic:` is the discussion it reviews, so its hook now tells it
of that pause, as the minute run of spec 179 3.3.2 already does. The hook also
keeps that section's exception: a lane placed after the pause is there on
purpose and is told nothing. Not changed: the hub's read of every topic id for
a hash. Test: `test-agent-hook.sh` 16g and 16h, `test-exit-clean-paused.sh` 7e.

## 5. Fix F2: the browser asks for the count once (SPL-8190)

Before: `readCounts` in `csi-spl-wui/src/stores/flow.ts` sent one
`counts_only` request at startup, one per WebSocket reconnect and one per
archived topic, with no limit: a burst of reconnects (an instance start, a
tab waking) was a burst of count reads, each holding a hub connection up to
the 5 s view limit, and a `503 view_timeout` was simply asked again at the
next reconnect. Now every one of those reads goes through one gate
(`csi-spl-wui/src/utils/flow-counts-gate.mjs`): one read in flight; a
reconnect or an archive asks after a 2 s settle, so a burst is one read, and
none at all when a live `flow` frame or a Mine page brings the counts in that
time (a frame from before the ask does not count: the socket was down since,
and the hub pushes no counts on connect, so a reconnect during a pending
wait keeps its read too); after a 503 or 429 the next read
waits 10 s, 30 s, 90 s, then 300 s (the cap), and reconnects during the wait
add none. The badge shows the same counts. The mock bundle still re-reads at
once after a mark. Test: `csi-spl-wui/tests/unit/flow-counts-gate.test.mjs`
(8 reconnects -> 1 read; the back-off steps; red with the store reverted to
master, 3 of 13 fail, and with the gate replaced by a read per ask, 5 of 13
fail; the reconnect-during-a-wait case is the 14th, red on the first
landed gate). Landed `cd67e23add` (R7 agy PASS); the reconnect-during-a-wait
fix is its follow-up, review finding N1. The query itself is F1
(`csi-spl-api`), a separate lane.

## 6. Fix F1: the count's mark probes seek on the whole key (SPL-7865)

The prd "hub views slow" policy (`view_slow`,
[hub sign-in and slow-view alerts](../../doc/md/hub-signin-view-alerts.md))
kept paging after F2: `do_gcp_list_alert_incidents` (ENV=prd, SINCE=5d, on
2026-12-17) replayed 41 incidents from 2026-12-13T19:09Z to
2026-12-16T23:19Z. In the request log (2 days to 2026-12-17T09:41Z) every
slow or 5xx `/v1/view/flow` call after the F2 deploy was
`counts_only=true`: 150 in about 17 hours, 29 of them 503.

Cause, read in the plan (`do_spl_db_hot_measure`, ENV=prd, t1, HUM-10,
`flow_counts`, n=5: p50 1 843 ms, p95 3 187 ms on a quiet DB). Each per-line
`read_marks` probe built its key in the qual, `mark_key = 'f:' ||
e.msg_id::text` (also `'t:'`, `'ch:'`, `'dm:'`). On prd's Postgres 16.16 that
qual is kept behind the row-level security policy (`textcat` is not
leakproof), so `read_marks_pkey` seeks on (tenant_id, member_id) only and
every probe reads all the member's marks: 227 probes x 2 506 marks for the
`f:` arm alone. A minimal correlated probe on prd, read only, 50 lines:
6.6 ms each as written (a Seq Scan, 7 321 rows removed), 0.013 ms each with
the key taken from a column. Postgres 16.15 (this box's cached
`postgres:16-alpine`) still made the written form an index key; 16.16 does
not. The count grows with the member's marks, which matches the gradual
climb of section 2.1.

The fix: every such probe takes its key as a column and reads the mark
through a LATERAL subquery keyed on it,
`(SELECT <key> OFFSET 0) mk(k) CROSS JOIN LATERAL (SELECT r.at, r.msg_id FROM read_marks r WHERE ... AND r.mark_key = mk.k OFFSET 0) r`
(`markProbeSQL` in `csi-spl-api/src/go/spool-hub-api/internal/store/read_marks.go`),
in the Flow counts (`flowCoveredSQL`, the place marks, the channel keys) and in
the channel stats' thread probe (`threadReadSQL`). Same rows, same counts.
A plain `JOIN read_marks r ON r.mark_key = mk.k` was tried first and is not
enough: under other table statistics (the store suite's shared database) the
planner scanned the member's marks first and joined the key afterwards.

Test: `flow_marks_plan_test.go` (`TestFlowCountsMarkProbesKeyOnMarkKey`): a
member with 3 000 marks planted after the ANALYZE (the planner believes they
have almost none); every `read_marks` probe that runs per line must have
`mark_key` in its index condition, and the unread counts after one `f:`,
`t:`, `ch:` and `dm:` mark stay right. On `postgres:16.16-alpine`, each on a
fresh database: master's code red (4 of 4 probes on (tenant_id, member_id)
only), the plain JOIN red (5 of 5), the LATERAL form green; also green on
16.15.

## 7. The Flow's re-read after a live event goes through a gate (SPL-9750)

Before: each hub `flow` frame with an event made the tab re-read its newest
folded Flow page (`GET /v1/view/flow`, fold) 400 ms later. Nothing waited
for a read still in flight. A `503 view_timeout` was asked again at the next
event. After the Flow pane had been opened once, a closed pane or a hidden
tab still re-read on every event for the life of the tab. Now
`csi-spl-wui/src/utils/flow-refold-gate.mjs`, wired in
`csi-spl-wui/src/stores/flow.ts`, makes those re-reads, and the one after a
reconnect: one read in flight, with an event during it read once after it;
a burst is one read, and a read starts at least 5 s after the one before;
after a 503 or 429 it waits the badge's steps (10, 30, 90, 300 s), each
from half to the whole of the step; with the pane closed or the tab hidden
it does not read, and reads once when the pane shows again; showing the pane
again also ends a standing pause after a 503 or 429, with one read that keeps
the 5 s gap, and a 503 on it starts the pause again. A person's own
reads (a chip, Load more, opening the Flow) are not gated. Counted in 5
simulated minutes by one page (`csi-spl-wui/tests/unit/flow-refold-gate.test.mjs`,
origin/master's 400 ms timer and the gate), requests to that route:

| case | before | after |
|---|---|---|
| idle | 0 | 0 |
| 503 view_timeout, 10 events a minute | 50 | 4 |
| hub slow (4 s), 50 events a minute | 250 (up to 4 at once) | 60 (1 at once) |
| live drops and returns, 10 times | 10 | 10 |
| 50 live events a minute | 250 | 60 |
| tab hidden, 50 events a minute | 250 | 0 |
| 5 tabs, one shown, 50 events a minute | 1250 | 60 |

These numbers come from the simulation, not from prd. How much of the prd
flow.go load came from this route is not measured. The other askers named in
SPL-9750 (the channel list's topic read under the Priority sort, and the
reads of the channels and DMs) are not in this change.
