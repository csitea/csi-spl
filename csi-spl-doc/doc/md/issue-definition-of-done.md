# Definition of Done: an issue is done only with evidence

SPL-8208, epic SPL-2383, spec `csi-spl-doc/specs/135-work-process`.

Owner HUM-10, t1 457d4cd2 (msg 864d29bd): a reader with a middle-level
knowledge of the spool hub must grasp from the issue alone why it exists,
what its scope is and when it is done. And t1 feb11733 (msgs 45d260ea,
d8e4385b): "An issue cannot be marked as done if it has not received their
review PASS and GO and it is not deployeed", "UNLESS the change is actually
deployed the issue cannot be marked as done".

## 1. The six values

Each value has its own field on the issue, and the field is the truth
(SPL-9355, spec 135 section 14.4): `dod_ac`, `dod_review`, `dod_go`,
`dod_checks`, `dod_trace` and `dod_deploy`, in the order of the lines below.
The description may hold them too, as a block of `<name>: <value>` lines
(owner msg 835e06b1); our scripts write the fields only and leave the block as
it is. The hub copies a new or changed line into its field; a
placeholder never replaces a value, and a removed line leaves its field as it
is. A field nobody has filled reads `to be defined`, whatever its line says.

```
Definition of Done:
- AC verified: <the test output, screenshot or log that proves each acceptance criterion>
- Review passed: <the R7 verdict line: reviewer, PASS, msg id>
- GO given: <the GO message id, after the PASS>
- Checks green: <the CI run links of the sha>
- Traceability complete: <the sha that cites the key and landed on master>
- Deployed: <sha on master, dev and prd deploy lag, docs path>
```

- A value with no evidence is `pending`. `pending`, an empty value, `-`,
  `tbd`, `todo`, `none` and a bare `n/a` are not evidence, and neither is a
  value whose first word is `pending`, `tbd`, `todo` or `none`
  (`pending prd`, `none yet`).
- `to be defined`, the value of a field nobody has filled, is no evidence
  either, in any case, alone or with text after it
  (`to be defined after the review`). Evidence that has these words only later
  in the line stays evidence.
- A line that does not apply says why, in brackets:
  `n/a (docs-only push, no deploy)`. An `n/a` with no brackets is no evidence.
- The line names are matched case-insensitively. A `- [ ]` / `- [x]`
  checkbox and `**bold**` are allowed.

## 2. What enforces it

| where | what it does |
|---|---|
| hub, `csi-spl-api/src/go/spool-hub-api/internal/hub/issue_dod.go` (`dodGate`, run by the store's `UpdateIssue` on the row it has locked) | An issue is gated when one of its six fields is set or its description has the block. A gated issue's move to `done` is refused, `409 dod_incomplete`, naming the first value with no evidence and listing the rest; it judges the fields as the request leaves them, so evidence and the move may come in one request. Dropping the block from the description is allowed: the fields keep its values. A request that clears fields so that no value and no block is left is refused, `409 dod_removed`; to withdraw the only evidence, write `pending`. Epics and features are not gated: they close with their issues. Other moves (`wip`, `diss`, ...) are not gated. |
| orc, `do_spl_issue_dod` (`csi-spl-orc/src/bash/run/spl-issue-dod.func.sh`, parse `csi-spl-orc/src/bash/scripts/issue-dod.py`) | writes `DOD_AC`, `DOD_REVIEW`, `DOD_GO`, `DOD_CHECKS`, `DOD_TRACE` and `DOD_DEPLOY` into the fields, all in one update; a field it was not given, or given blank, keeps its value. The description is never written: no block is added, an old one stays as it is. If the hub refuses the write, nothing is closed. `DOD_DEPLOY_SHA=<sha>` proves the Deployed value instead of taking it as text: `do_check_deploy_lag` (`GRACE_MINUTES=0`) must read every component `current` on dev AND prd, else exit 3 and nothing is written. With `DOD_CLOSE=1` it reads the issue again and moves it to done once every field has evidence (the block decides only when no field is set); a value with none is named and the exit code is 3. `DOD_CLOSE=1` alone writes nothing but the move; on an issue with no field set and no block it names all six and exits 3. A read that fails closes nothing. |
| orc, the closer `do_spl_issue_close_landed` | when the citing commit lands, it writes the sha of a gated issue into `dod_trace` (`spool issue update --dod-trace`) before the move to done; it does not write the description. An issue that is not gated gets no such write. An issue it cannot read gets no comment and no move; the next run tries again. If the hub refuses with `dod_incomplete`, it comments the missing lines and records a `dod-wait` ledger row: not a failure, and its cursor moves on. That sha never retries the move. The lane closes the issue with `do_spl_issue_dod DOD_CLOSE=1`. |

Not gated: an issue with no block and none of the six fields set. That is
every issue filed before SPL-8208, and every issue filed without a Definition
of Done value. The first value `do_spl_issue_dod` writes gates the issue.

## 3. A lane's landed result

After the push has landed, CI is green, the review gave PASS and GO, and dev
and prd serve the sha:

```
cd csi-spl-orc && ISSUE_REF=SPL-<n> \
  DOD_AC='<test command -> result>' DOD_REVIEW='R7 PASS <reviewer> msg <id>' \
  DOD_GO='GO msg <id>' DOD_CHECKS='<ci run url>' \
  DOD_DEPLOY_SHA=<landed sha> DOD_DEPLOY='docs <path>' \
  DOD_CLOSE=1 DRY_RUN=0 ./run -a do_spl_issue_dod
```

A dry run (`DRY_RUN=1`, the default) prints the six values as they would be and
writes nothing.

Until the owner rules on docs-only lands (no deploy, so no deploy lag to
read), such an issue writes `DOD_DEPLOY='n/a (docs-only push, no deploy)'`.
Issues that are not gated stay so until the owner decides on them (dispatch
holder, t1 457d4cd2).

## 4. Tests

- `csi-spl-api/src/go/spool-hub-api/internal/hub/issue_dod_test.go`
  (`TestIssueDoDGate`): the refusal names the line, a missing line counts as
  no evidence, `wip` and `diss` pass, evidence and the move in one patch pass,
  dropping the block is allowed and the issue stays gated, an issue with no
  block is not gated. `TestIssueDoDGateFields`: the same rules on the fields,
  through both doors. `TestIssueDoDGateTwoAtOnce`: a field cleared at the same
  time as the move.
- `csi-spl-api/src/go/spool-hub-api/internal/hub/issue_dod_parse_internal_test.go`
  (`TestDoDBlockParseEdges`): the parse edges, as a table (name neighbours,
  checkbox and bold, a colon in the evidence, empty, `n/a` with and without
  its why, a placeholder word, `to be defined`, CRLF, a heading, a head with text after it, a
  line after the block ends).
- `csi-spl-orc/src/bash/tests/spl-issue-dod.tst.sh`: a value goes into its
  field and the description is not sent, a refused write closes nothing, close only
  with full evidence (rc 3 otherwise), a bare `n/a` is no evidence, a dry run
  writes nothing, `DOD_DEPLOY_SHA` writes `dod_deploy` only when dev and
  prd both read `current` (cases 8, 9). Case 7 checks that the hub and the script list the same lines;
  case 10 runs the hub's parse-edge table on the script; cases 11 to 14 are the
  fields: gated by fields only, a field and a line that differ, a failed read.
- `csi-spl-orc/src/bash/tests/spl-issue-close-landed.tst.sh` case 26: the
  sha in `dod_trace`, the `dod-wait` row, and no write for an ungated issue.
  Case 27: the same by the fields, a failed read, and a refused `--dod-trace`
  (a warning, and the issue waits as `dod-wait`).
