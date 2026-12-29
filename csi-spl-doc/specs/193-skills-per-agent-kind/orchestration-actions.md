# Spec 193 row B7: the three orchestration actions

The orchestration kind gets three `./run` actions, not skills ([spec 193](spec.md)
section 4.7, owner answer Q4 A: orchestration is code, not intelligence). All
three live in `csi-spl-orc/src/bash/run/`, each with its test in
`csi-spl-orc/src/bash/tests/`. O1 and O2 are dry runs unless `DRY_RUN=0`. O3
only reads.

| action | what it does | test |
|---|---|---|
| O1 `do_spl_plan_rows_parallel_place` | places every row of a build plan that can run now, in one sweep | `spl-plan-rows-parallel-place.tst.sh` |
| O2 `do_spl_owner_ask_sweep_enqueue` | an answered owner message gets an enqueue call or one blocking poll question, never neither | `spl-owner-ask-sweep-enqueue.tst.sh` |
| O3 `do_spl_brief_header_check` | checks a brief's header lines before its placement is enqueued | `spl-brief-header-check.tst.sh` |

## 1. O1: place a plan's rows in parallel

Run it when a plan gets its GO, and again each time one of its rows lands.

```bash
cd csi-spl-orc && PLAN_ROWS_FILE=<plan>.tsv ./run -a do_spl_plan_rows_parallel_place
```

The rows file has one row per line, tab-separated: `row`,
`vendor:slug`, `class`, `ask_id`, `after` (an issue key, a row name or a
slug of the plan, or `-`) and `paths` (comma-separated files and dirs the row
owns). A line starting with `#` is a comment. One malformed line refuses the
whole file, so a half-read plan is never placed.

Each row, in file order, gets one line:

- `LANDED`: the row's own work is on `origin/master`, judged by its
  `review/<slug>` branch as `spl-spawn-after.func.sh` judges it. Its paths are
  free for later rows.
- `HELD` with what it waits on:
  - an earlier row of the plan that shares a path (equal, or one under the
    other);
  - an `after` that has not landed;
  - a live lane: `lane-map.sh --check` exit 3 names that lane. Exit 4 (lanes
    that recorded no files) and exit 5 (`LOCAL-ONLY`) hold the row too,
    because the fleet rule says neither one is free.
- `PLACE`: all clear. `DRY_RUN=1` prints the `do_spl_spawn_enqueue` call.
  `DRY_RUN=0` runs it, so every brief check of the enqueue still applies.
- `FAILED`: the enqueue refused the row (rc 1). The rows after it still run.

A `TOTAL` line closes the output. The read-only companion is
`do_spl_spec_rows_unqueued`.

## 2. O2: an owner ask gets an enqueue call or one question

This is the companion of `do_spl_unanswered_sweep`. It reads the answered
owner messages from `OWNER_ASK_SWEEP_FILE`, one JSON object per line with
these fields: `msg_id`, `topic`, `body`, `answered`, `ask_state`, `issue`,
`issue_status`, `issue_labels`, `place`, `class`, and optionally `question`,
`options` and `panel`. The dispatcher writes this file from its sweep.

```bash
cd csi-spl-orc && OWNER_ASK_SWEEP_FILE=<file>.jsonl ./run -a do_spl_owner_ask_sweep_enqueue
```

Each message gets one verdict, checked in this order:

1. `SKIP`: the message is not answered yet, its ask is already queued or
   placing, its issue is done, diss or archived, or its issue already
   carries `needs-owner`.
2. `ASK`: the message has an open question. That is the item's
   `question`, else the first sentence of the body that ends in `?`. A
   question wins over a placement. A panel the work-process rules want
   also gives `ASK`: the item's `panel`, or a body that names a spec, plan
   or panel. The action prints the one question as a poll form
   ([how to post](../../doc/help/how-to-post.md) section 7). The options
   are the item's `options`, else `(Y) Yes` and `(N) No`; a panel question
   is a single `(GO) Go`. It also prints the issue's
   `do_spl_issue_needs_owner` call.
3. `ORDER`: a clear order with a placement and a class. The action prints
   the `do_spl_ask_put` and `do_spl_spawn_enqueue` calls, in the same sweep.
4. `DRAFT`: a clear order without a placement or a class. The same two
   calls are printed with the gaps marked, for the dispatcher to fill in.

`DRY_RUN=0` runs the `ORDER` enqueues and the `ASK` needs-owner calls. The
action never posts: each poll form goes to stdout, and with
`OWNER_ASK_SWEEP_OUT` also to `<msg8>.poll.md` in that directory, for the
dispatcher's desk reply.

## 3. O3: the brief header check

```bash
cd csi-spl-orc && BRIEF_SLUG=<slug> ./run -a do_spl_brief_header_check
```

`BRIEF_FILE=<path>` checks a file directly. A brief passes when its header
has all of these lines, bare or bold (`**Kind:**`):

| field | accepted form |
|---|---|
| Issue | `Issue: <KEY>`, an `Issue-Note:` line, or a line saying the spawn files it ("the spawn files it/this") |
| Epic | `Epic: <KEY>` |
| Spec | `Spec: csi-spl-doc/specs/<NNN-slug>` |
| Kind | one of the keys of cnf `env.box.agent_split_by_kind`, read from `csi-spl-cnf/csi-spl/all.env.yaml` on each run and never hard-coded (`BRIEF_HEADER_CNF` overrides the path) |
| Topic | `Topic:` or `Discussion:` with a full uuid, its 8 hex, `topic <uuid>` or `dispatch-<topic8>` |

A brief that misses any of them is refused with rc 1 and one FATAL line
naming every missing or malformed field. If the cnf has no kinds, the check
refuses every brief (it fails closed).

`BRIEF_HEADER_QUEUE=1` runs the same check over the brief of every queued or
placing row of `do_spl_spawn_queue`. It prints `OK`, `REFUSE` or `SKIP` for
each row, then a `TOTAL` line. It only measures and returns 0.

### 3.1 The enqueue check and its switch

`spl_spawn_q_enqueue` (`spl-spawn-enqueue.func.sh`) runs the check on every
`SPAWN_PLACE` brief, inside its `if [[ -n "$place" ]]` block right after
`li_brief_epic_spec`. `SPAWN_HEADER_CHECK` picks what happens:

| value | effect |
|---|---|
| `warn` (default) | one WARN line naming the missing fields; the ask is queued |
| `refuse` | the ask is not queued: one `FATAL ask not queued, brief header (spec 193 O3)` line |
| `off` | the check is skipped |

The default is `warn`, not `refuse`, because of a measurement taken before
the wiring. On 2026-12-02 at 12:08Z, `BRIEF_HEADER_QUEUE=1` over the live
queue counted 48 rows: 20 passed and 28 would have been refused. 27 of those
28 lack only `Issue:`. That is the normal path today: when a brief has no
`Issue:` line, the placer files the lane's issue (`li_brief_epic_spec`).
Refusing by default would stop those queued lanes and the enqueue tests
whose fixture briefs carry no `Kind:` or `Topic:`. The switch goes to
`refuse` only with the dispatcher's GO, after those briefs and fixtures
carry the lines.

### 3.2 The coding contract (spec 208 section 1.2, SPL-9259)

A brief whose `Kind:` is in cnf `env.box.brief_contract.kinds`
(`simple_coding`, `complex_coding`, `tests`) also names its contract before
code is written. Write it from the template
`csi-spl-orc/src/bash/run/assets/spl-brief-header-check/coding-brief-template.md`.
Each of the five fields needs a body:

| field | what it names |
|---|---|
| Inputs | what the code reads: env vars and their defaults, files, cnf keys, endpoints, flags |
| Outputs | what it writes or prints: files, log lines, exit codes, hub rows, messages |
| Edge cases | each case and what must happen |
| Touched modules | the paths the lane edits, and the paths it must not touch |
| Red test | the test and its cases that fail on `origin/master` and pass on the head |

A field is a `## <Field>` section (any heading level, an optional number
such as `### 3. Red test`, an optional `(note)`) whose first line is its
body, or a `<Field>: <text>` line, bare, bold or a list item; an empty
`**Edge cases:**` line takes the list item under it. The case is ignored.
An empty body, `TBD`, `TODO`, `n/a`, `-`, `?`, a one-line `<placeholder>`
or a bare `none` is missing; `none (<why>)` is not.

Not checked: a kind outside the list (docs, i18n, orchestration, secret)
and a brief whose placement slug matches one of
`env.box.brief_contract.exempt_slugs`. Those are the briefs code writes:
review, R7 and panel seats, the standing review, landers
(`<holder>-<issue>-land-<sha8>`), takeovers, resumes, rebases, and the
alert, supply and fill rows.

The mode is its own cnf switch, `env.box.brief_contract.mode`
(`BRIEF_CONTRACT_CHECK` overrides it for one run):

| mode | `do_spl_brief_header_check` | the enqueue |
|---|---|---|
| `warn` (the cnf value) | one `WARN brief contract (spec 208 1.2, mode warn)` line, rc 0 | one WARN line, the ask is queued |
| `refuse` | one `FATAL brief contract refused` line, rc 1 | the ask is not queued: one `FATAL ask not queued, brief contract (spec 208 1.2)` line |
| `off` | skipped | skipped |

`SPAWN_HEADER_CHECK=refuse` does not turn the contract to `refuse`.
`SPAWN_HEADER_CHECK=off` skips both: `do_spl_archived_queue_park` puts a
parked row back that way. The check runs at the enqueue of a NEW row only.
The placer never reads it, so a row queued before the rule is placed as
before. `BRIEF_HEADER_QUEUE=1` counts the rows without a contract in
`no_contract=`. On 2026-12-24, over the live queue, it read `rows=109
would_refuse=0 no_brief=0 ok=109 no_contract=59`. That is why the mode
starts at `warn`; the dispatch holder sets `refuse` once new briefs carry
the fields.

### 3.3 The brief's text (spec 157 row J7.1, SPL-9995)

With cnf `env.box.brief_text.mode: refuse` (`BRIEF_TEXT_CHECK` overrides it
for one run) the action and the enqueue also refuse a brief, in one FATAL
line that names each fault:

| fault | refused when |
|---|---|
| Body | the text under the header lines is under 200 bytes |
| Task | there is no task section (`## Do`, `## Task`, `## Scope`, ...) |
| NOT-touch | no line says what the lane must not do or touch |
| Done | no line says how the work is proven done or handed over |
| Credential path | an instruction names a key or login file (`~/.ssh/id_*`, `~/.gcp/...`) |
| Private | private work together with a push to csi-spl, which is public |

A path in a `do not` or `never` clause or section, in a `>` quote or in a
section on a fault or finding is no instruction and passes. The slugs of
`brief_contract.exempt_slugs` (review, land and panel briefs, and those
written by code) are held to the last two rows only. `off`, the cnf value,
checks nothing and says so in one INFO line. `SPAWN_HEADER_CHECK=off` skips
this check too.

## 4. join.py: the window start for the 14-day re-measure

`join.py` takes an optional third argument, the window start (ISO UTC), for
the re-measure of spec 193 Appendix A.1:

```bash
SPAWN_DIR=<spawn dir> python3 -I csi-spl-doc/specs/193-skills-per-agent-kind/join.py <raw> "$E" "$S"
```

With the third argument, the lanes are those spawned in `[S, E)`, the
baseline `labels.tsv` lookup is skipped (`labels` is empty) and
`window_start` is printed. With two arguments the output is byte-identical
to the baseline: `spl-brief-header-check.tst.sh` case 9 checks the sha256
of the output on a fixture against the one that `join.py` gave at `9af22344e`,
before the window start was added.
