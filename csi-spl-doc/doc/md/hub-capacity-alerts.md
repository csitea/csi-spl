# Hub capacity alerts (Cloud Run radar step 5, SPL-2542)

Two alert policies in `csi-spl-iac/src/terraform/070-gcp-monitoring/05-policies.tf`,
beside the five of row R03 (health check, 429 streak, 5xx rate, error logs,
Cloud SQL down). They page the same channels (cnf `env.gcp.alert_email_<n>` /
`alert_sms_<n>`).

| policy | condition | cnf (`steps.070-gcp-monitoring`) |
|---|---|---|
| `<org>-<app>-<env> hub at max instances` | `run.googleapis.com/container/instance_count`, max per minute, summed per revision, at `hub.cloud_run.max_instances`, AND `container/cpu/utilizations` p99 per minute, max per revision, above the CPU threshold (SPL-3424) | `instances_at_max_seconds` (3600), `instances_at_max_cpu_p99` (0.6) |
| `<org>-<app>-<env> hub memory high` | `container/memory/utilizations` p99 per minute, max per revision, above the threshold | `memory_utilization_threshold` (0.8), `memory_high_seconds` (300) |

`max_instances` is per revision, so both group by revision: during a roll or a
canary two revisions run side by side, each under its own ceiling. The ceiling
reaches 070 as `hub_max_instances`, rendered from `hub.cloud_run.max_instances`,
never a second literal.

## 1. Why these numbers

Measured read-only as each env's service account, 7 days to
2026-10-19T10:50Z, one point a minute (n = 10080 minutes per env):

| | dev | prd |
|---|---|---|
| minutes a revision ran at max (2) | 45 | 1346 (13 %) |
| episodes at max lasting >= 60 / 120 / 180 / 240 min | 0 / 0 / 0 / 0 | 6 / 4 / 3 / 0 |
| p99 memory utilisation per minute: p99 / max | 0.25 / 0.28 | 0.33 / 0.56 |

- At 3600 s the instance alert would have paged prd 6 times that week, dev
  never. prd runs at its ceiling for hours most days: the alert says the
  headroom of max 2 is gone, before the 429 streak policy fires. A quieter
  setting is a cnf change: 10800 s would have paged 3 times, 14400 s never.
- 0.8 is above anything measured (0.56) and under the hub's `GOMEMLIMIT`
  (460 MiB of 512 Mi = 0.9), past which the Go GC fights for memory and the
  next step is an OOM kill that drops every socket on the instance.

### 1.1 At max AND busy (SPL-3424)

At max alone paged 7 times from 2026-10-21, when it went live, to the
alerts fix round, each time on an idle hub (CPU p99 <= 0.06 in the measured
episode, plan section 4). The owner chose Q1 = A (msg e13d9db4;
[alerts fix round plan](alerts-fix-round-plan.md) row 01): page only when
the hub is at max AND busy. The policy now has two conditions with
`combiner = "AND"`, both per revision and for `instances_at_max_seconds`:
the instance count at its max, and the p99 container CPU utilisation above
`instances_at_max_cpu_p99` (0.6, cnf `steps.070-gcp-monitoring`). An idle
hour at max stays quiet; a busy one pages. Live only after the owner's go
for the 070 apply, dev then prd.

## 2. First response

- At max: `cd csi-spl-orc && ENV=<env> REQ_SINCE=<start> REQ_MINUTES=60 ./run -a do_spl_hub_run_metrics`
  (instances, requests in flight, CPU). Raising `hub.cloud_run.max_instances`
  needs a bigger DB tier first (the DB budget in
  `csi-spl-iac/src/bash/tests/hub-startup-probe-030.tst.sh`).
- Memory high: the hub's logs for the revision, and `do_gcp_hub_instance_health`.

## 3. Test

`csi-spl-iac/src/bash/tests/monitoring-capacity-070.tst.sh`: the two
conditions, the rendered `hub_max_instances`, the memory threshold under
`GOMEMLIMIT`; controls: a "greater than max" condition (never fires) and a
policy with no channels fail the rule, a planted 0.1 memory threshold fires on
a dev-shaped series where 0.8 stays quiet. SPL-3424: the at-max policy ANDs a
CPU p99 condition on `var.instances_at_max_cpu_p99` and the rendered tfvars
carry the cnf value; controls: combiner `OR` and a literal CPU threshold fail
the rule, an idle at-max hour (CPU p99 0.06) stays quiet where a busy one
(0.75) fires.

## 4. What fired: the alert incidents of a window

`cd csi-spl-iac && ORG=csi APP=spl ENV=<dev|prd> SINCE=24h ./run -a do_gcp_list_alert_incidents`
(SPL-2886) prints, per alert policy, how many incidents opened in the window,
the first and last minute, the series read and the resource, then one line per
incident with its peak value. Read-only, as each env's own service account.

Cloud Monitoring has no public API that lists incidents
(`v3/projects/<p>/incidents` answers 404, measured 2026-10-22) and logs none,
so the action replays every enabled policy: it reads each threshold condition's
time series with the condition's own filter and aggregation and finds where
the condition held for its duration
(`csi-spl-iac/src/bash/scripts/alert-incidents.py`). It is a rebuild, not the
alert log: an absence or ratio condition is named "not replayed", and
`SERIES 0` means the metric had no data in the window, not that no incident
was proven. Test: `csi-spl-iac/src/bash/tests/gcp-list-alert-incidents.tst.sh`.

## 5. Severity (SPL-3477)

Every alert policy of step 070 sets `severity`, so the alert email subject
names it instead of "No severity" (owner answer A, msg 917de544, 2026-10-25):

| severity | policies (`google_monitoring_alert_policy.<name>`) |
|---|---|
| `CRITICAL` | `uptime` (hub down), `sql_down`, `signin_5xx`, `fleet_silent` (section 7) |
| `ERROR` | `rate_5xx`, `error_logs`, `rate_429` |
| `WARNING` | `instances_at_max`, `memory_high`, `view_slow` |

Test: section 8 of `csi-spl-iac/src/bash/tests/monitoring-incident-070.tst.sh`
holds each policy to exactly its row; a policy without severity, a swapped one
and a policy outside the table each fail it. A new policy gets a row here and
in the test's map.

## 6. Error log rate: only when it lasts 10 minutes (SPL-3963)

`error_logs` (`<org>-<app>-<env> hub error log rate`) pages when the hub writes
at least `error_logs_per_5min` (10) error log entries in a 300 s window AND
that holds for `error_logs_duration_s` (600) seconds, for every cause. Before
SPL-3963 its `duration` was `"0s"`: one window over the threshold paged.

- Why: owner answer C ("Both") to Q2 of `alerts-fix-round-plan.md` (poll
  48c29645, 2026-10-25). Part A, the snooze around a planned 040 apply, is
  `planned-apply-alert-snooze.md`; this is part B. A database restart of a
  few minutes stays quiet even outside a snoozed apply.
- What it costs: an error storm that does start is paged about 10 minutes
  later than before.
- cnf `steps.070-gcp-monitoring.error_logs_duration_s`, the terraform
  variable of the same name (a whole number of minutes, validated),
  `duration = "${var.error_logs_duration_s}s"` in `05-policies.tf`. A
  change is a cnf edit, `ENV=<env> ./run -a do_tpl_gen`, then a 070 apply
  with the owner's go, dev first.
- Test: section 9 of `csi-spl-iac/src/bash/tests/monitoring-incident-070.tst.sh`:
  the duration is the variable, the variable is validated, the rendered
  dev/prd tfvars carry the cnf value; controls: `"0s"` and a literal `"600s"`
  fail the rule, and on a modelled series (300 s sums one point a minute) a
  5-minute error burst stays quiet at 600 s where 12 minutes pages and the
  old `0s` paged the burst.

### 6.1 A relay loop and a dropped DB connection (SPL-4490)

The hub's own loops keep their ERROR count down, so a short outage does not
reach the threshold above. Measured on prd (c-732's api top-10, SPL-4420):
96 `write: broken pipe` ERROR lines from the relay loops, 92 of them one
burst on 2026-10-22T22:38Z where every loop logged once per workspace, and
4 a pooled connection the server had dropped, which pgx reused.

- A relay-loop or back-fill sweep read that fails before anything reached
  the server (`pgconn.SafeToRetry`) runs once more, on another connection;
  a read that may have reached the server is never retried.
- A pass in which a site fails for every workspace logs one line for that
  site (`all_failed`, `workspaces`, `calls`): ERROR the first pass, WARN
  while it keeps failing. A pass where only some fail still logs each one,
  with the ERROR once, WARN, recovered INFO of SPL-3194.
- Code: `csi-spl-api/src/go/spool-hub-api/internal/hub/relay_loops.go`.
  Test: `internal/hub/relay_retry_test.go` (a safe broken pipe is retried
  once and logs nothing; an unsafe one is read once; 3 failing workspaces
  log 1 line per site per pass).

### 6.2 A stopped context is not an error (SPL-8155)

The alert of 2026-12-16T08:15Z on prd was a rollout, not a fault: all 56
error lines of 08:00Z..08:35Z were `context canceled` from the relay loops
(`relay unheard posts`, `unacked rows`, `relay queue`, `relay nacked
posts`), each one a read the hub's shutdown cancelled mid-tick. On
2026-12-17 in the one minute 08:57Z, 74 more were `moved check` reads whose browser
had gone.

- A relay-loop or back-fill read that fails after its own context ended
  logs one INFO line with `stopped=true` and counts no failure, so the next
  real failure still logs ERROR (as `reconcileStopped`, SPL-8159).
- A `moved check` read on an ended request or socket context does the same.
- The blocker sweep's reads (`blocker issues: posts`, `tenant list`, `issue
  lookup`, `answer lookup`, `open issues`) do the same, and the sweep ends at
  the read the shutdown cut (SPL-8557: all 59 `blocker issues: posts` errors on
  prd from 2026-12-02 to 2026-12-25 fell in the second their own instance
  logged `hub draining`). The next hub process's first sweep looks back 24 h,
  so no blocker is missed. Tests: `internal/hub/blocker_issue_stop_test.go`.
- A failure on a live context stays ERROR, even when its error text is
  `context canceled`.
- Code: `stopped` and `errOrStopped` in
  `csi-spl-api/src/go/spool-hub-api/internal/hub/loop_log.go`. Tests:
  `TestRelayLoopStoppedContextLogsNoError` (`internal/hub/relay_retry_test.go`),
  `TestErrOrStoppedFollowsTheCallersContext`
  (`internal/hub/loop_log_internal_test.go`).

## 7. Every box of a fleet silent (SPL-4632)

On 2026-11-01 one box was benched at 10:16Z while the other had been offline
since 02:45Z; the only `#alerts` line came at 11:45Z and said the benched
alert "could not be delivered". Every box alert is posted by a box through
the hub, so with every box silent nobody posts, and no policy of this step
read the box beats.

- **The signal.** A policy cannot read the `box_beats` table, so the hub
  writes one info line per stored beat, message `box beat` with its `tenant`
  and `box` (`boxBeatLogMsg`,
  `csi-spl-api/src/go/spool-hub-api/internal/hub/box_beat.go`). A refused or
  unstored beat writes none.
- **The metric.** `box_beats` (`<org>-<app>-<env>-hub-box-beats`) counts
  those lines, labelled by tenant.
- **The page.** `fleet_silent` is an absence condition on that metric,
  summed per tenant: it fires when a tenant that was beating gets no beat
  for cnf `steps.070-gcp-monitoring.fleet_silent_seconds` (600 s, 5 times
  the box health `max_gap_s`). One box up keeps the tenant's series alive,
  so it stays quiet. Cloud Monitoring sends the page to the channels of this
  step, so no box has to be up to deliver it.
- **The hub down.** A hub that is down stores no beat either, so
  `fleet_silent` fires too, about 8 minutes after `uptime` (CRITICAL, two
  regions failing for `uptime_fail_seconds`) has paged. With both open, fix
  the hub first. A hub that is up while its Cloud SQL is down stores no beat
  either; `sql_down` pages that.
- **Where it can fire.** Measured read-only on 2026-11-26T17:34Z: prd
  `box_beats` held one tenant, 2 boxes, 34386 beats in 2 days (about 6 a
  minute per box). dev held none, so dev has no series and never fires.
- **First response.** Read which tenant the incident names
  (`metric.label.tenant`), then each of its boxes: power, uplink, the
  watchdog's beat (`spl_wd_beat`).

Test: `csi-spl-iac/src/bash/tests/monitoring-fleet-silent-070.tst.sh` (the
hub's message is read from the Go source; the metric, the policy, the
variable and the rendered tfvars; on minute series, both boxes silent past
the limit fires and one box up stays quiet; controls: a threshold condition,
grouping by box, a literal duration, no channels, another message and a
metric without the tenant label each fail). Hub:
`internal/hub/box_beat_log_test.go` (2 stored beats write 2 lines, a refused
one writes none).

## 8. 5xx rate: minutes with a 5xx, not a 5-minute count (SPL-6724)

`rate_5xx` (`<org>-<app>-<env> hub 5xx rate`) pages when at least
`rate_5xx_minutes` (3) of the last `rate_5xx_window_minutes` (10) minutes each
carry an HTTP 5xx from the hub's Cloud Run service. Before SPL-6724 it paged
on at least 5 5xx in one 300 s window.

- Why: the prd pages of 11-27 21:18Z and 11-28 01:33Z (SPL-6707) were one
  burst each: a Cloud Run cold start, during a box's redial burst on
  `/v1/ws`, answered 5 to 6 requests within about 4 s with the front end's
  own 503 ("malformed or connection") and 500 ("aborted after waiting too
  long for an available instance"). The hub stalls of 10-20 and 10-22 gave
  1 to 3 5xx a minute, minute after minute. The number of minutes tells them
  apart; the count in a window does not.
- Measured on prd, 42 days to 2026-11-28T03:37Z
  (`run.googleapis.com/request_count`, 5xx, one point a minute, n = 158
  minutes with a 5xx, 214 5xx): the old rule had 9 episodes, 3 of them
  one-minute bursts (11-17 03:01Z on `/v1/pins`, 11-27, 11-28). 3 of 10 is
  true on 10-20 (08:30Z..09:38Z), 10-21 18:44Z (three single 5xx in a row)
  and 10-22 (from 09:47Z, 2 minutes after the first 5xx), and on none of the
  bursts. The same PromQL query, run read-only over the 42 days, gave the
  same episodes.
- Why not the other shapes: `request_count` has no label for a startup
  abort or for the path; a separate `/v1/ws` threshold needs a log metric and
  still pages a burst on another path (11-17 was `/v1/pins`); a threshold
  `ALIGN_COUNT` counts every minute, because Cloud Run writes zero-valued
  points; a `duration` on the 300 s sum stays true for the whole 5 minutes
  a burst is in the window.
- What it costs: a 5-minute outage that keeps answering 5xx pages at its
  third minute (plus Monitoring's lag); one with a 5xx every other minute
  at its fifth. The health check (`uptime`) still pages a hub that is down.
  5xx that fall in fewer than 3 distinct minutes of a 10-minute window no
  longer page, however many there are: one burst of any size, or two bursts
  in the same 10 minutes.
  `do_gcp_get_alert_incident` replays threshold conditions only, so it lists
  this one as "not replayed".
- cnf `steps.070-gcp-monitoring.rate_5xx_minutes` / `rate_5xx_window_minutes`,
  the terraform variables of the same names (validated: at least 2 minutes, a
  window of at most 10), the `condition_prometheus_query_language` of
  `rate_5xx` in `05-policies.tf`. A change is a cnf edit,
  `ENV=<env> ./run -a do_tpl_gen`, then a 070 apply with the owner's go, dev
  first.
- Test: section 10 of `csi-spl-iac/src/bash/tests/monitoring-incident-070.tst.sh`
  (the query is the variables, both validated, the rendered dev/prd tfvars
  carry the cnf; controls: the old threshold and literals fail the rule; on
  the measured series the three bursts stay quiet, the 10-22 stall and a
  5-minute outage page by minute 10, and the old rule paged the 11-27 burst).

## 9. One box benched: the owner page (SPL-8042)

On 2026-12-14 sat was benched at 23:55Z (its journald wedged). The `#alerts`
bench line landed at 00:01Z, and the owner found out at 09:49Z. Two gaps:

- an `#alerts` line notifies only an open web UI;
- the 60 min escalation (`LEASE_ALERT_ESCALATE_S`) did not fire until sat
  beat again at 09:54Z. A box with no beat in the whole health read
  (hold + window, 41 min) drops out of the verdicts, so the bench tick saw no
  "still benched" row for it.

`fleet_silent` (section 7) stays quiet while one box of the fleet still beats.

- **The detection.** `spl_box_benched DIR NOW`
  (`csi-spl-orc/lib/bash/funcs/spl-box-bench.func.sh`) prints one line per
  benched box, `<box> <since_epoch> <benched_s>`. It reads the bench tick's
  records (`fleet.bench.sent.<box>`), which stay until the box is back after
  the hold, so a box silent for hours stays benched. This one function is
  called by the page and by the GCP VM auto-reset lane.
- **The page.** `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_bench_page`. A box
  benched 15 min (`BENCH_PAGE_AFTER_S`, 900) pages the owner once. It pages
  again every 60 min (`BENCH_PAGE_EVERY_S`, 3600) while it stays benched, and
  sends one `BOX BACK` line when the bench tick clears it. A page goes out two
  ways, and either one is enough:
  - a mail to every cnf `env.gcp.alert_email_<n>`, the recipients of this
    step's channels, through the hub's relay (`do_spl_mail_send`, the env's
    service account). It needs no hub and no open browser.
  - an `#alerts` post naming `@<ASKS_OWNER>`.

  It is not a blocker DM: the hub refuses a follow-up DM, and a blocker
  becomes an issue.
- **Who sends.** Every box keeps the record `fleet.bench.page.<box>`
  (`<since> <last page> <pages>`), but only the pager sends. The pager is the
  first box of the orch order that `fleet.bench` reads ok and is not the
  benched box. A `LEASE_INTERMITTENT` box (a laptop) is never paged. A page
  that does not go out is not recorded, so the next run retries it. The same
  holds when there is no pager (no other box reads ok): the page is not
  recorded, and a `BOX BACK` line keeps its record until a pager sends it.
- **When it runs.** The lease loop starts it each tick in its own process,
  and only while a bench or page record exists; its output goes to
  `<lease dir>/bench-page.out`. Turn it off with `LEASE_BENCH_PAGE=0`.

Test: `csi-spl-orc/src/bash/tests/spl-bench-page.tst.sh`. It covers:

- 14 min benched: no page; 16 min: one page; a 2nd run at 17 min: no duplicate;
  76 min: page 2;
- back: one line, then nothing; never paged: no back line;
- only the pager sends; an intermittent box gets no page;
- the dry run; a failed page is retried; with no pager, the page and the back
  line are retried once a pager exists;
- the two real legs, senders stubbed: either one is enough, and no recipient
  address is in the output;
- a box silent 10 h is still benched;
- the lease tick starts the action only with a record.

Red controls: without the page record, the 17 min run pages twice; a page
record written with nothing sent blocks the retry, and a back record removed
with no pager loses the `BOX BACK` line.
