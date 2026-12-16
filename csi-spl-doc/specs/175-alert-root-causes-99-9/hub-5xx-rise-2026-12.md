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

## 6. Fix F1 (SPL-8189): why the count got slow, and the fix

What changed first was the database, not the data. prd's Postgres
restarted at 2026-12-13 03:08Z (`pg_postmaster_start_time()`) and runs
16.16; dev still runs 16.15 (started 2026-12-08). That the restart was the
minor upgrade is inferred from the two versions, not read from a Cloud SQL
log. It falls in the gap of table 2.1, between the 12-12 22:30Z and 12-13
18:30Z windows. Under row-level security, 16.16 keeps a computed key such as
`r.mark_key = 't:' || m.task_id::text` behind the policy quals as a Filter.
16.15 made that key the third column of the `read_marks_pkey` probe.

Each mark probe of the count then read all of the member's marks. The
`flow_counts` plan on prd t1, read with `do_spl_db_hot_measure`
(`MEASURE_PLANS=1`), had 2 477 marks filtered per probe for HUM-10 and
2 685 for HUM-51, hundreds of probes each. Proof on prd itself: the same
`EXPLAIN` gives `Filter (mark_key = ('t:' || v.task_id))` for the computed
key and `Index Cond (... mark_key = v.k)` when the key is a plain column.
The same probe on the two images gives a Filter on postgres:16.16-alpine and
an Index Cond on 16.15. The read marks grew too, but only by about 10..130
a day per member (`updated_at`), which is no step.

The fix (`flowMarkRowsSQL`,
`csi-spl-api/src/go/spool-hub-api/internal/store/flow_postgres.go`): every
mark probe of the counts and of the covered rule takes its key from its own
`OFFSET 0` subquery, a plain column, so the probe is a full-key index lookup
on 16.16 as on 16.15. The `read_marks` side is a `LATERAL ... OFFSET 0`
subquery on that column: as a plain `JOIN`, the gate's store group (other
tests' rows in the same database, other statistics) planned `read_marks` as
the outer side, one scan of all the member's marks per probe (759 loops) with
the key checked above it. No migration. prd, read only, the same minutes, n = 10
each:

| reader | before p50 / p95 | after p50 / p95 |
|---|---:|---:|
| HUM-10 | 1 579 / 8 736 ms | 122 / 221 ms |
| HUM-51 | 1 539 / 2 066 ms | 199 / 544 ms |

The "after" column is the plain `JOIN` form. The `LATERAL` form, measured
the same way at 2026-12-16 15:27Z (statement sha256 f39a768c): HUM-10
119 / 167 ms, HUM-51 117 / 159 ms. The landed statement names the five
`read_marks` columns instead of `SELECT *` (the clean-code gate; sha256
3856cf0c); it was not measured again on prd.

Test: `flow_counts_marks_plan_test.go`, `TestFlowCountsMarkProbesKeyed`.
It seeds a heavy reader (3 000 topics, a t: mark on each, 8 tenants). The
count's plan must have no per-loop `read_marks` scan without `mark_key` in
the index key, and no Seq Scan on `messages` or `flow_events`. It must
answer in 500 ms. The test runs without JIT, because prd's plans carry no
JIT section; the alpine image spends 3 s compiling this statement on a fresh
database. Red control on 16.16 with the old code: 7 probes flagged, 2 198..
2 999 marks filtered per loop, 926 ms. The test also shows that the check
catches the old probe form where the server has the defect. On 16.15 it says
the control cannot be shown.

Not in F1, reported to the dispatch holder: `threadReadSQL`
(`read_marks.go`, the channel views of C2) and the Flow page's release probe
(`flow_fold.go`, `'f:rel:' || r.version`) still compare a computed key, so on
16.16 they read all of the member's marks too. When dev's Postgres reaches
16.16, the same plans change there.
