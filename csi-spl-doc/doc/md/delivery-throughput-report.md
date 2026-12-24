# Delivery throughput report

The weekly report of every measure in
[spec 206](../../specs/206-delivery-throughput/spec.md) section 2 (row R00):
the "before" of each of the owner's seven changes F1..F7, and the "after"
once a change lands. Read only: it writes nothing, never calls the hub and
never touches prd.

## 1. Run it

`cd csi-spl-orc && ./run -a do_report_delivery_throughput`

The window is the last 7 days by default. A fixed week:

`cd csi-spl-orc && SINCE=2026-12-05 UNTIL=2026-12-12 ./run -a do_report_delivery_throughput`

Run it as the box user whose gate log you want (the gate log lives in that
user's cache). A run over this box's sources takes about 40 s.

## 2. The lines

| line | F | what it counts | source |
|---|---|---|---|
| `F1 gate runs_per_lane` | F1 | gate runs per lane: distinct (HEAD, tier, hour) per lane; the lane is `lane=` on the PART line, else `tree=` (the lane's worktree) | `DT_GATE_LOG` |
| `F1 gate ref` | F1 | the runs per `ref=` (review, master, other; `unset` until row R01 writes it) | `DT_GATE_LOG` |
| `F1 gate slot_wait_h` | F1 | the summed `slot-wait=` of the PART lines, in hours | `DT_GATE_LOG` |
| `F2 review_go` | F2 | GO records (`PASS` lines) and the holds (`action=refused`) by rc | `DT_REVIEW_LOG` |
| `F4 stage ask_placed` | F4 | ask created -> placed (the ask done with reason `placed: ...`) | `DT_ASKS` |
| `ALL stage placed_pass` | all | placed -> the first `review: <id> <vendor> PASS <sha>` line | `DT_ASKS`, `DT_MSGS` |
| `F2 stage pass_go` | F2 | the first PASS -> the first message whose body starts with `GO` | `DT_MSGS` |
| `F3 stage go_landed` | F3 | the first GO -> the first closing commit on master | `DT_MSGS`, `DT_GIT_LOG` |
| `ALL stage landed_accepted` | all | landed -> the first body starting with `ACCEPTED` | `DT_GIT_LOG`, `DT_MSGS` |
| `ALL stage placed_landed` | all | end to end | `DT_ASKS`, `DT_GIT_LOG` |
| `F6 seats` | F6 | keys with 2 or more distinct reviewers, and the extra seats | `DT_MSGS` |
| `F7 issue_lines` | F7 | state-changing instructions (first word GO, SLOT, ACCEPTED, HOLD, SEND-BACK, DECLINE, STOP) with an issue line on the same key within 15 min | `DT_MSGS`, `DT_ISSUE_LINES` |
| `F5 red` | F5 | wf 10 on master: red from a failed run's end to the next green run's end; episodes, episodes over 1 h, red hours inside the window | `DT_CI_RUNS` |
| `W_CATEGORIES` and `W1`..`W5` | W | the top 5 categories of the W findings of the R7 verdicts, what enforces each, and a task text for each that nothing enforces (section 6) | `$SPOOL_ROOT` |

A stage line reads `n=<n> median_h= p90_h= mean_h= out_of_order=<n>`
(p90 by nearest rank).

## 3. How the stages are joined

- Every event is tied to an issue key (`SPL-<n>`). A message takes the keys
  its body names; one that names more than two keys (an orch summary) is
  left out; one that names none takes the key of its task id
  (`dispatch-spl7780` -> `SPL-7780`). An ask reads its summary, then its
  topic.
- "Landed" is the committer time of a `fix|feat|perf|refactor` commit with
  the key in its scope, or with the key in its `Closes:` trailer: the two
  forms that close an issue. A push lands 10..30 min after that time.
- A stage takes the key's first start event and its first end event. It is
  counted only when both exist, the end is at or after the start, and the
  end falls inside the window. An end before its start is counted in
  `out_of_order`, never as a duration. `DT_LOOKBACK_DAYS` (default 14) is
  how far before the window a start is read.
- A message is read once per `msg_id`; a reviewer counts once per key
  however often its line is relayed.

## 4. The sources

Every source can be pointed at a file, so the report also runs on an
export from another box. A source that is missing prints
`n/a (no source: <VAR>)`, never a zero.

| variable | default | form |
|---|---|---|
| `DT_GATE_LOG` | `$XDG_CACHE_HOME/csi-spl/pre-push.log` | the gate's own log |
| `DT_REVIEW_LOG` | `$SPOOL_ROOT/dispatch/automation.log` | review-go's own log |
| `DT_MSGS` | every `$SPOOL_ROOT/*/outbox/*.json` | a dir of spool messages, or one JSON message per line |
| `DT_ASKS` | `$SPOOL_ROOT/asks` | the asks book |
| `DT_GIT_LOG` | `git log origin/master` | TSV: committer epoch, subject, `Closes:` values |
| `DT_CI_RUNS` | `gh run list --workflow 10_ci-quality.yml --branch master` | the JSON of `--json updatedAt,status,conclusion` |
| `DT_ISSUE_LINES` | none | TSV: ISO time, key, the line |

## 5. Limits

- One box per run: the outboxes and the gate log are this box's. A review
  or a GO sent on the other box is missing here, so `pass_go` and the seat
  count read low until both boxes' messages are passed in `DT_MSGS`.
- `F7 issue_lines` has no default source: the issue line is row R15's, and
  until it ships the measure is `n/a`.
- `F1 gate ref` reads `unset` until row R01 adds `ref=` and `lane=` to the
  PART line.
- A key that went through two rounds is measured from its first start to its
  first end; a later round does not add a second duration.

## 6. The top 5 W categories

Spec 208 section 2.3 (owner: "Weekly top 5 W categories, each turned into a
check or a brief rule"). The report ends with them; alone, in about 3 s:

`cd csi-spl-orc && ./run -a do_spl_report_w_categories`

- **A verdict** is a message that opens with a
  `review: <id> <vendor> PASS|FAIL <sha>` line. A brief or a relay that quotes
  one is none. It reads the inboxes, outboxes and archives of this box's spool
  root, retired agents included, once per `msg_id`; the same verdict sent
  again under another `msg_id` (same reviewer, sha and result) counts once.
- **A finding** is a line of a FAIL that starts with `W<n>`, else a `W<n>`
  clause of the `read:` part. One marked closed, folded, fixed or resolved is
  out. On a PASS only a `W<n>` called open, blocking or not closed counts. A
  finding still open in the next round's FAIL counts again.
- **Its category** is the one of `csi-spl-cnf/csi-spl/w-categories.yaml` whose
  pattern matches earliest in the finding's first 350 characters. What matches
  none is listed under `uncategorized`: read that list, and add a category
  when a kind of finding repeats there.
- **`enforced=`** is `gate`, `brief-rule` or `none`, with the file in `by=`.
  Each top-5 category with `none` prints a `TASK` .. `END TASK` text to queue
  as a brief. The report queues and files nothing. The change that builds the
  check or the rule sets `enforced:` and `by:` in the table.
- **`files_skipped`** counts the files and folders it could not read (no
  access, not JSON, not UTF-8). `boxes read` names this box: a verdict that
  only another box holds is missing, so run it there too.

Code: `csi-spl-orc/src/bash/run/spl-report-w-categories.func.sh` and
`spl-report-w-categories.py` beside it; test:
`csi-spl-orc/src/bash/tests/spl-report-w-categories.tst.sh`.

## 7. Wrong W findings per reviewer vendor

Spec 208 section 3.4 (owner: "Count wrong W findings per reviewer vendor;
above 15% the prompt is tightened"). Two actions, not part of the weekly
report:

- **Record a ruling**, when the dispatch holder, the second reviewer of a pair
  or the owner says that a `W<n>` was wrong. A finding the author fixed was
  right: never record it. The author does not rule on their own change.

  `cd csi-spl-orc && FALSE_W_MSG=<msg_id> FALSE_W_REF=W2 FALSE_W_VENDOR=grok FALSE_W_BY=<id> FALSE_W_REASON="<why>" ./run -a do_spl_review_false_w`

  It adds one row to `$SPOOL_ROOT/dispatch/false-w.tsv`, once per message and
  number, and refuses a finding that the message does not hold open. Run it on
  a box that holds the review message.
- **Print the rate**, default the last 14 days, in about 2 s, read only:

  `cd csi-spl-orc && ./run -a do_spl_report_reviewer_false_w`

  Verdicts and findings are counted as in section 6. A vendor with fewer than
  10 findings is `too few to judge`; above 15% it is `ALERT tighten-prompt`,
  and one `TASK` .. `END TASK` text to queue as a brief is printed. The report
  changes no prompt and queues nothing.
- **A rate of 0** means that nobody ruled as much as that all were right; with
  no ruling at all a `NOTE` says so. Rulings live on the box that recorded
  them, and `rulings_outside` counts those not in the window or not on this box.

Code: `csi-spl-orc/src/bash/run/spl-review-false-w.func.sh`,
`spl-report-reviewer-false-w.func.sh` and `spl-review-false-w.py` beside them;
test: `csi-spl-orc/src/bash/tests/spl-review-false-w.tst.sh`.

Code: `csi-spl-orc/src/bash/run/report-delivery-throughput.func.sh`; test:
`csi-spl-orc/src/bash/tests/report-delivery-throughput.tst.sh`.

<!-- version: 1.1 · updated: 2026-12-24 · last-edit: 2026-12-24T20:30:00Z -->
