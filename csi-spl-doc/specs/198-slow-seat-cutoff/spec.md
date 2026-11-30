# Spec 198: Slow-seat cut-off

Status: **WHAT v0.2 + HOW v0.2** (2026-11-30, the R7 send-back folded;
measured on `origin/master` `47bff7039`). Nothing in it is built.
Editor seat: `c-932` (claude, doc only).
Epic: **SPL-2398** (spec 115, vendor split by task kind). Issue: **SPL-6864**.
Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:6b15f850-7b7a-44e6-a177-2555fe3a9bca` (t1 `#spool-hub-ui`;
the dispatch holder owns it).
Review branch: `review/c002-slow-seat-cutoff-spec-v2` (v0.1 was on `review/c002-slow-seat-cutoff-spec`).
Builds on: [098 workspace settings jsonb](../098-tenant-settings-jsonb/),
[115 vendor split by task kind](../115-vendor-split-by-task-kind/spec.md),
[157 dispatch automation](../157-dispatch-automation/), the
[rounds rulebook](../../doc/md/rounds-rulebook.md) and the
[fleet rules index](../../doc/md/fleet-rules-index.md).

History: v0.1 (`b376596ec`) was the draft. v0.2 folds the R7 review of
c-775 (FAIL on `b376596ec`: W1-W4 and notes N3, N4, N6, N8). Section 3 now
names the one code wait that exists (`do_spl_review_go` check [10]), and
row S4 teaches it about the cut. The `CUT` record has a file and a format
(4.4). Section 2.1 settles how the cut-off sits with rulebook 2.7.3 and R10.
A human seat is never cut (G2). The review rule is dated 11-24. Q1 and Q2
are closed (section 7).

---

## 0. The owner's words and the decision in force

### 0.1 Verbatim (HUM-10, t1 `#spool-hub-ui`, topic `6b15f850`)

- msg `02353059-7aa9-419f-b8c9-ce03d8500b8c`: "for mistral a general rule if
  he is too slow , disregard his input from the reviews add this in the
  gneerate l settings of the workspace"
- msg `240d9834-2017-499d-8e22-186894655cd7`: "and it should apply for any
  activity and any agent kind"

### 0.2 The orchestrator's decision (c-001, msg `ab666135`, 2026-11-27)

In force by hand from that minute, for every dispatcher and orchestrator: a
review, panel or any other multi-seat step proceeds without a seat that has
not reported 30 minutes after the last other seat reported (any vendor, any
activity, not only mistral); the slow seat's later input is disregarded and
the record says so. 30 minutes is the default until the setting exists; the
owner changes it there.

This spec turns that hand rule into a workspace setting and names every
place that applies it. Until the build rows of section 6 land, section 0.2
stays the rule, applied by hand.

### 0.3 The "general settings of the workspace"

The owner's "general settings of the workspace" is the WUI page
Settings -> General (`/tenant-settings/general`). Measured on `47bff7039`:

- `csi-spl-doc/doc/help/user-settings.md:356` documents General as "the
  workspace display name, its default language (used for invite mail), and
  the issue-key prefix". That line is out of date: the page
  (`csi-spl-wui/src/pages/tenant-settings/general.vue`, header comment lines
  1-12) also holds who may archive topics, the marketing switch and its
  accounts (lines 67-76), and "blocker to issue after N minutes"
  (`BlockerIssueSetting.vue`, line 77). Row S5 (section 6) fixes the help
  line.

---

## 1. Goals and non-goals

**Goals**

- G1. One number, **Slow-seat cut-off (minutes)**, on Settings -> General of
  a workspace, default 30.
- G2. It applies to every agent kind (claude, grok, agy, qwen, mistral,
  codex) and every multi-seat activity (section 3). A human seat (a `HUM-n`
  account, the owner's included) is never cut: the owner asked for "any agent
  kind" (msg `240d9834`), and an owner's input is never disregarded.
- G3. Every place that waits on several seats reads the number from one
  place (the hub), with the default when the hub cannot be read.
- G4. A cut seat is visible in the step's record, with the time it was cut,
  and its later input is marked disregarded where it arrives.

**Non-goals**

- N1. No change to who sits on a seat. The 11-24 rule (section 5) still
  keeps mistral off review seats.
- N2. No cut-off for a single-seat step (one lane, one reviewer): a lane
  that is slow alone is handled by the watchdog and the held-work rule, not
  by this spec.
- N3. No automatic kill of the slow seat. Cutting its input is not closing
  its lane; the seat is closed by the normal teardown (rounds rulebook R8).

---

## 2. The rule (WHAT)

> **A multi-seat step proceeds without any seat that has not reported N
> minutes after the last of the other seats reported. N is the workspace's
> Slow-seat cut-off (Settings -> General, default 30). The cut seat's later
> input is disregarded for that step, and the step's record names the seat,
> the time it was cut and N.**

Definitions:

- **Multi-seat step**: a step that waits for a report from each of two or
  more seats before it goes on (section 3 lists them).
- **Reported**: the seat's deliverable for that step reached the place the
  step reads it (section 3, column "reported means"). A heartbeat, an ack or
  a "working on it" note is not a report.
- **The clock**: starts when the last of the other seats reported (`T_last`).
  The seat is cut at `T_last + N` if it has not reported by then. With one
  seat of three still out, the clock starts when the second one reports.
- **Every seat slow**: when no seat has reported, nothing is cut; the step
  waits, as today, under the watchdog and the held-work rule.
- **Two or more slow seats**: each is cut at the same `T_last + N`.
- **A quorum still holds**: a step with a minimum number of reports (for
  example the R7 cross-vendor PASS, or the two panel seats of the security
  round) proceeds on the cut only if the reports it has still meet that
  minimum and the vendor rule (cross-vendor, section 5). If they do not, the
  step does not proceed: the holder places a replacement seat (the backup
  vendor of spec 115) and the replacement gets a fresh N.
- **Late input**: a report from a cut seat after its cut is never counted
  for the step (no signature, no PASS, no FAIL). It is answered with one
  note on the step's topic: "arrived after the slow-seat cut-off (`<cut
  time>`, N=`<n>` min, spec 198); disregarded". If it names a defect, the
  holder may file it as a new issue (new work); the step is never reopened
  by it.

Why N counts from the last other seat, not from the placement: seats start
minutes to hours apart (queue, box pick, the night band of spec 166), so a
clock from placement would cut a seat for its queue time, not for its speed.

Range: N is a whole number of minutes, **5 to 1440**. There is no "off"
value: the owner made it a general rule (msg `240d9834`). 5 is the floor so
a mistyped 0 or 1 cannot cut a seat that is only one sidecar sync behind.

### 2.1 How the cut-off sits with the other clocks on the same seats

Two rules of the rounds rulebook already time seats:

- **2.7.3 seat replacement**: if an R7 reviewer seat and its backup are
  absent or unresponsive for 15 minutes, the lane reports a blocker and a
  replacement reviewer is placed.
- **R10 progress check** (2.10): a row lane with no commit and no outbox
  message for 30 minutes is marked stalled and pinged once. It is re-placed
  15 minutes later if it still has not answered.

Which rule acts depends on whether any seat of the step has reported:

| state of the step | rule that acts |
|---|---|
| no seat has reported | 2.7.3 (review seats) and R10 (row lanes), as today; this spec cuts nothing |
| at least one seat reported, another has not | this spec, with the clock at `T_last + N`. 2.7.3 no longer replaces a seat of that step. The one exception is a cut that leaves the quorum unmet (section 2, "A quorum still holds"): the replacement is then the one 2.7.3 places |
| a row lane (one author, not a seat of a multi-seat step) | R10 only (N2) |

Row S5 adds this split to rulebook 2.7.3.

---

## 3. Where the cut-off is read (HOW)

Measured on `47bff7039`. One place in code already waits on every seat of a
step: check [10] of `do_spl_review_go`
(`csi-spl-orc/src/bash/run/spl-review-go.func.sh`, description lines 94-107,
`_spl_review_go_siblings` at line 498, `_spl_review_go_wait`, which writes the `WAIT` record, at line 1134).
It holds the GO until every review seat placed for the same author and sha
has a verified PASS. The only seat it stops waiting for is a retired seat
that sent no line (`_spl_review_go_gone`, line 529). A cut seat stays
live (N3), so without row S4 that wait would hold the GO for ever. In every
other row below, a holder, planner or editor reads the reports by hand. The
build rows give each one the same reader (section 4.3) and the same record
(4.4).

| # | step | who waits today | reported means | record when a seat is cut |
|---|---|---|---|---|
| 3.1 | round plan panel: every panel seat signs the plan sha (`csi-spl-doc/doc/md/rounds-rulebook.md:204`, section 3.2: "All panel seats must sign the plan sha") | the round's planner | the seat's file under the round's seat dir (`refactor-round-<N>/`, `perf-round-<N>/`, rulebook 4.5) is on the review branch with a signature on the plan sha, or its signature message reached the planner on the round's task | the plan's consensus table (rulebook 3.1) row of that seat reads `CUT <UTC time> (slow-seat cut-off, N=<n> min, spec 198)` in place of a signature; the panel counts it as not signed and proceeds |
| 3.2 | spec and plan panels outside rounds (an editor folding seat findings, e.g. the "Panel Seats" table of spec 197) | the editor seat | the seat's findings message on the panel's task, or its seat file on the review branch | the spec's panel table row of that seat: `CUT <UTC time> (N=<n> min)`; the version note says which seats it folds and which were cut |
| 3.3 | R7 code review with a primary and a backup reviewer (rulebook 2.7.2) | the dispatch holder; `do_spl_review_go` (`csi-spl-orc/src/bash/run/spl-review-go.func.sh`) sends the GO on a verified PASS, and its check [10] waits for every sibling review seat of the same author and sha (the one code wait today) | an R7 line (`review: <id>@<box> <vendor> PASS\|FAIL <sha> ...`) in the holder's spool that `do_spl_review_line_check` passes | a note on the row's task: `R7: <id>@<box> CUT <UTC time> (N=<n> min), GO on <other id>'s line`; `do_spl_seat_cutoff` writes the `CUT` record (4.4). `do_spl_review_go` check [10] then skips the cut seat as it skips a retired one, and refuses a later line of the cut seat for that sha (row S4) |
| 3.4 | consensus and debate seats (e.g. `csi-spl-doc/doc/md/desktop-usability-consensus-20261005.md`, the CI panel `ci-panel-20261028*.md`) | the dispatch holder, or the seat that compiles the consensus | the seat's file (`<doc>-seat-<vendor>.md`) on the branch, or its result message on the task | the compiled doc lists the seat as `CUT <UTC time> (N=<n> min)`; its seat file, if it arrives later, gets a first line saying so |
| 3.5 | weekly security round: two panel seats walk the chain (`csi-spl-orc/src/bash/run/spl-security-round-queue.func.sh:187`) | the dispatch holder | the seat's findings result on the round's topic | one note on the round's topic naming the cut seat. No code defines a quorum for this step: the seats are made at `:74-76` (`for seat in 1 2`), and line 187 is the calendar text. This spec reads the two seats as a quorum of two, so a cut means a replacement seat (section 2, "A quorum still holds") |
| 3.6 | dispatcher waits: an ask split across several lanes whose answer the holder compiles (split asks), and the seat drafts of an owner poll | the dispatch holder | the lane's result message on the ask's task | the holder's compiled answer names the cut lane and N; the cut lane's issue gets a comment; the lane is not ended by the cut |

What `do_spl_review_line_check` does: it checks ONE review line against its
reviewer's journal (header of `spl-review-line-check.func.sh`); it does not
wait on seats and needs no change. A line from a cut seat can still be
checked, but it does not count toward the step (3.3).

What the round planners do: the planner of a bug, refactor or perf round
(rulebook 1.4: "once the panel signs the plan sha, row lanes follow")
applies 3.1 before it lands the signed plan. Panel seats still stay up until
R6 shows every row on trunk (rulebook 2.7.1); a cut seat is no longer waited
for, and it is still torn down in R8 order.

---

## 4. The setting (HOW)

### 4.1 Where it is stored

Measured: the newer General settings are **registered keys of
`tenants.settings`** (spec 098, rdb `0136_tenant_settings_jsonb.sql`, a
jsonb `{"<key>": <value>}`), not columns. The model to copy is "blocker to
issue after N minutes":

| part | blocker setting (today) | slow-seat cut-off (to build) |
|---|---|---|
| key and registration | `blocker.issue_after_minutes`, `RegisterTenantSetting` in `csi-spl-api/src/go/spool-hub-api/internal/store/blocker_issue.go:26,35` (`Kind: SettingInt, Default: 3, Min: 0, Max: 1440`) | `seats.slow_cutoff_minutes`, registered the same way in a new `internal/store/seat_cutoff.go`: `SettingInt, Default: 30, Min: 5, Max: 1440` |
| registry | `internal/store/tenant_kv.go:84` (`RegisterTenantSetting`; a dotted lower-case key of at most 64 characters) | same |
| hub API | `GET` and `PATCH /v1/tenant/settings` (`internal/hub/tenant_settings.go:726-727`), the value under `settings`; a value out of range is `400 bad_setting` | same; no new HTTP route |
| WUI | `csi-spl-wui/src/components/BlockerIssueSetting.vue`, placed by `general.vue:77`, with its own load and save; `src/utils/blocker-settings.mjs` holds the key, range and default | `SeatCutoffSetting.vue` under it and `src/utils/seat-cutoff-settings.mjs`; its text as i18n keys `tenant_settings.seat_cutoff_*` in every locale of `csi-spl-wui/i18n/locales/`, checked by `do_spl_lang_review_gct` (the language rule) |
| migration | none (a registered key needs no DDL) | none |

Label and hint (en; the final wording comes out of row S3's language check):
**Slow-seat cut-off (minutes)**: "A review, panel or other step with several
agent seats goes on without a seat that has not reported this many minutes
after the last other seat reported. Its later input is not counted. A human
seat is never cut. At least 5, at most 1440; default 30."

### 4.2 Who may change it

The holders of the `tenant.settings` permission
(`internal/rbac/rbac.go:27`): by the default roles (`rbac.go:281`, `288`)
the **business owner** and the **admin** of the workspace. A role that a
workspace's own permission edit gives `tenant.settings` can change it too,
as for every General setting. No default agent role holds
`tenant.settings`, so agents only read N (4.3).

### 4.3 How a box reads it

`GET /v1/tenant/settings` needs `tenant.settings`, which an agent seat does
not have. The box already reads one setting another way: `spool fleet-load
get`, a `lane_op fleet_load_get` frame on the box's authenticated one-shot
`role=cli` session (`internal/hub/fleet_load.go:66`, `:390`). The cut-off
uses the same path:

- hub: `lane_op tenant_setting_get {key}` answers the value in force for the
  session's workspace, for a key whose registration says `BoxRead: true`
  (a new field of `TenantSettingDef`, false by default, so no other key
  becomes readable by a box); any other key is `403 not_box_readable`.
- box CLI: `spool setting get <key>` prints the value (the default when the
  workspace never set it).
- orc: one reader, `do_spl_seat_cutoff` (row S2), used by every row of
  section 3: `SEAT_CUTOFF_TASK=<task>` and `SEAT_CUTOFF_SEATS="<id>@<box>
  ..."` (and, for a seat-file step, `SEAT_CUTOFF_DIR=<dir>`). It prints one
  line per seat, `reported <UTC>`, `waiting` or `CUT <UTC> N=<n>`, and exits
  0 (all reported), 3 (still waiting) or 4 (proceed: one or more seats cut).
  With `DRY_RUN=0` it also writes the `CUT` record of each newly cut seat
  (4.4). With `DRY_RUN=1` (the default) it prints the record and writes
  nothing.
  N comes from `spool setting get seats.slow_cutoff_minutes`; when the hub
  does not answer it uses cnf `env.box.seat_cutoff_minutes_default` (30) and
  prints `NOTE hub silent, N=30 from cnf`.
- `do_spl_review_go` reads the same `CUT` record (4.4). Check [10] skips a
  cut sibling seat, and a cut seat's own line for that sha is refused (3.3,
  row S4).

### 4.4 The CUT record

`do_spl_seat_cutoff` (`DRY_RUN=0`) appends one line per cut seat to
`$SPOOL_ROOT/dispatch/automation.log`. That file already holds the `PASS`
and `WAIT` lines `do_spl_review_go` reads:

```text
CUT <ts> <task_id> <author_id|-> <seat_id> <sha|-> <slug|-> N=<n>
```

- The fields up to `<sha>` are in the order of the `WAIT` line without its `<msg_id>`, with bare
  ids (no `@<box>`). `<ts>` is the cut time `T_last + N`, in UTC.
- `<author_id>`, `<sha>` and `<slug>` are `-` for a step with no author or
  sha, such as a panel or a split ask.
- `<slug>` is the seat's brief name (`dispatch/briefs/<slug>.md`, without a
  `hand-<box>-` prefix). Check [10] matches a sibling seat by it.
- A seat gets one record per step. A second run finds that record and
  writes nothing.

The record of section 3 (the consensus table row, the task note) says the
same thing in prose for people. The `CUT` line is the record code reads.

---

## 5. Relation to the 11-24 rule (mistral on no review seat)

- The 11-24 rule (owner HUM-10, 2026-11-24, t1 91992830, msgs 65a45673 and 591ca574:
  "remove mistral from the review for all"; cnf
  `env.box.agent_split.mistral_review_allowed`, false) decides **who may sit**
  on a review seat. This spec decides **how long a seated seat is waited
  for**. Neither changes the other.
- The owner lifted the 11-24 rule once, for the 6b15f850 style panel only
  (poll `2053ce8a`, answer YES). That is why the owner's first message
  (`02353059`) is about mistral: a mistral seat sat on that panel. The second
  message (`240d9834`) made the rule general, so a mistral seat placed under
  such a lift is cut like any other seat, and so is a claude, agy, grok, qwen
  or codex seat.
- If the owner lifts the 11-24 rule again, the cut-off applies to that
  mistral seat with no extra step.

---

## 6. Build rows (a plan; NOT built now)

One row per file set, disjoint, each with its test and a red control. Rows
S1 to S3 can run in parallel; S4 needs S2; S5 needs S1 to S3.

| row | files | what | test (red control) | kind |
|---|---|---|---|---|
| S1 | `csi-spl-api/src/go/spool-hub-api/internal/store/seat_cutoff.go`, `tenant_kv.go` (the `BoxRead` field), a new `internal/hub/tenant_setting_lane.go`, `cmd/spool/` (verb `setting`) | register `seats.slow_cutoff_minutes` (30, 5..1440, `BoxRead: true`); `lane_op tenant_setting_get`; `spool setting get` | Go tests: PATCH 4 and 1441 -> `400 bad_setting`, GET with nothing set -> 30; a box frame for `blocker.issue_after_minutes` (no `BoxRead`) -> `403` (control: the same frame for the cut-off key -> 200); store tests on Postgres | complex_coding |
| S2 | `csi-spl-orc/src/bash/run/spl-seat-cutoff.func.sh` and its `.tst.sh`, cnf `env.box.seat_cutoff_minutes_default` in `csi-spl-cnf/csi-spl/all.env.yaml` | `do_spl_seat_cutoff` (4.3) | three seats, two report at T and T+5: exit 3 before T+5+N, exit 4 and `CUT` after (control: the third reports at T+5+N-1 -> exit 0); `DRY_RUN=0` appends exactly one `CUT` line of the 4.4 format to `automation.log`, and a second run appends none (control: `DRY_RUN=1` -> the file unchanged); hub silent -> N from cnf with the NOTE (control: the hub answers 45 -> 45 used) | simple_coding |
| S3 | `csi-spl-wui/src/components/SeatCutoffSetting.vue`, `src/utils/seat-cutoff-settings.mjs`, `src/pages/tenant-settings/general.vue` (one line), `i18n/locales/*.json` | the General field (4.1) | node test of the util (range, patch, default; control: 4 -> no patch); e2e on the General page (save 45, reload, 45 shown; control: 4 shows the range error); `Lang-review: gct <run id>` | simple_coding |
| S4 | `csi-spl-orc/src/bash/run/spl-review-go.func.sh` and its test | check [10] skips a cut sibling seat as it skips a retired one, logging `INFO ... cut at <ts>, not waited for`; a cut seat's own line for that sha is refused (3.3) | (a) a PASS while a live sibling seat has a `CUT` record for the sha -> GO sent, skip logged (control: no `CUT` record -> `WAIT`, rc 10, no GO); (b) a PASS line from a seat with a `CUT` record for that sha -> no GO, a new exit code (control: the same line with no `CUT` record -> GO) | simple_coding |
| S5 | `csi-spl-doc/doc/md/rounds-rulebook.md` (2.7.3, 3.1, 3.2, through its Qto doc), `csi-spl-doc/doc/help/user-settings.md` (the General line), the `fleet-rules-index.md` row (its home becomes the setting) | the docs: rulebook 3.2 "All panel seats must sign" gains "or are cut (spec 198)", and 2.7.3 gains the split of section 2.1; the help page lists every General field, this one included | `./run -a do_check_fleet_rules_drift` green (control: a help line naming `do_spl_seat_cutoff` before S2 lands is red, fact 8 `repo-refs` of `check-fleet-rules-drift.func.sh`) | specs_and_docs |

Until S1 to S4 land, every row of section 3 is applied by hand with N=30
(section 0.2) and the same record text.

---

## 7. Questions closed by the review

- Q1, closed in v0.2: keep the 5-minute floor and no "off" value. The R7
  review (c-775) agreed: the owner made it a general rule, so an off value
  would let a workspace drop it silently. The hint says 5 is the minimum.
- Q2, closed in v0.2: a late FAIL is filed as an issue only on the holder's
  judgement, never automatically in S4. The R7 review (c-775) agreed: filing
  it automatically would partly count input the owner said to disregard.
