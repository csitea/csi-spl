# Row brief r21-04: r21-04-spec-tasks-reconcile-under-75 (refactor round 21, 2026-12-17)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r21-04 04-spec-tasks-reconcile-under-75: refactor round 21 row, plan refactor-round-21-20261217-plan.md v1.0")
Topic: the round 21 discussion the holder opens (round 20's was 61260ef8-afec-42bd-ab3c-3214234da67c); the holder may open a row topic and link it (rulebook 4.3)
Window: W=2026-12-16T07:39:50+01:00
Plan: csi-spl-doc/doc/md/refactor-round-21-20261217-plan.md (v1.0; sections 1.4, 2, 2.1, 2.2, 3, 4)
Wave: 1, **placed only once the rulebook 4.4 count prints `floor-met`** (holder ruling, msg 7e372458; it printed `under-20` at plan v1.0)
Vendor: claude (never mistral)
R7: a fresh claude seat under owner rule bf1d6795 while agy and grok are out (plan section 4); an agy or grok seat instead if one is live at placement; never the author, never mistral
Box: any box with room; the holder re-runs `lane-map.sh --check csi-spl-orc/src/bash/scripts/spec-tasks-reconcile.py` from each box at placement (plan 2.2)

## The finding, verbatim (plan 1.4)

| F | site and evidence on `db38fc6771` |
|---|---|
| F1 | The 18 Python functions over 75 lines (an `ast` walk of every tracked `*.py` outside `tests/`, `.specify/`, `csi-spl-doc/`; `end_lineno - lineno + 1`, as `py-cleancode.tst.sh` measures). Taken here, each with a test that runs it (`git grep -l <basename> -- '*tests/*'`, minus `py-cleancode` and `orc-shard-weights.txt`): `orc:src/bash/scripts/spec-import-issues.py` `reconcile` 820-992 (173) and `main` 1262-1372 (111), tests `spec-import-issues.tst.sh` (821 lines, runs the script, `PY=` line 8), `spec-tasks-reconcile.tst.sh`; `orc:src/bash/scripts/issue-epic-close-probe.py` `main` 66-185 (120), test `spl-issue-epic-close-probe.tst.sh` (runs `python3 "$SCRIPT"` against a fake hub, lines 98, 110); `iac:src/bash/scripts/sa-usage-report.py` `main` 95-191 (97), test `iac:src/bash/tests/gcp-report-sa-usage.tst.sh` (runs `do_gcp_report_sa_usage`, which runs the script, `gcp-report-sa-usage.func.sh:67`); `orc:src/bash/scripts/spec-tasks-reconcile.py` `reconcile` 132-209 (78), test `spec-tasks-reconcile.tst.sh`. **Not taken, measured:** `invite-e2e.py agent_answers` 196-302 (107): the offline test skips it (`invite-e2e.tst.sh:101` asserts `SKIPPED 6-agent-answers`), so no test proves a split keeps its behaviour. `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spool-mcp-probe.py main` 154, `vendor-terms-check.py main` 151: no test runs them (`spl-probe-actions.tst.sh` checks only the action's script path; `spl-vendor-terms-check.tst.sh` checks the cron row and the wrapper). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 04 | `refactor(r21-04-spec-tasks-reconcile-under-75)` | F1 | `orc:src/bash/scripts/spec-tasks-reconcile.py:132-209` (`reconcile`) | As 01. Test column: `orc:src/bash/tests/spec-tasks-reconcile.tst.sh`, `orc:src/bash/tests/spec-import-issues.tst.sh` (it imports `spec-import-issues.py` as `mod`, so it runs beside row 01's file; neither row edits the other's file); `py-cleancode.tst.sh`. | simple_coding | claude | claude (fallback) | 1 |

Row 01, which "As 01" points to (for its red control and C2 form only; its file is not yours):

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r21-01-spec-import-issues-py-under-75)` | F1 | `orc:src/bash/scripts/spec-import-issues.py:820-992` (`reconcile`), `:1262-1372` (`main`) | Each is split into named helpers of at most 75 lines; no behaviour change. `py-cleancode.tst.sh` is not edited (its 2 lines then print the NOTE; row 07 deletes them). **Red control:** `py-cleancode.tst.sh` with the 2 lines deleted (a local copy, not committed) fails on base, 2 FAILs; passes after. **C2:** the test column unchanged and green. Test column: `orc:src/bash/tests/spec-import-issues.tst.sh`, `orc:src/bash/tests/spec-tasks-reconcile.tst.sh`; `iac:src/bash/tests/py-cleancode.tst.sh`. | simple_coding | claude | claude (fallback) | 1 |

- **r21-03, r21-04:** the same for one function each.

## Files: ONLY
- `csi-spl-orc/src/bash/scripts/spec-tasks-reconcile.py`

## NOT
- the other rows of this round: `csi-spl-orc/src/bash/scripts/spec-import-issues.py`, `csi-spl-iac/src/bash/scripts/sa-usage-report.py`
- the next refactor round's rows (plan 7.1) and the lanes before them: `csi-spl-orc/src/bash/scripts/issue-epic-close-probe.py`, `csi-spl-orc/src/bash/tests/no-literal-paths.tst.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-orc/src/bash/run/check-ysg-box-deps.func.sh`, `csi-spl-orc/src/bash/run/spl-spec-import-issues.func.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/trust-workdir.sh`, `csi-spl-orc/src/bash/features/spawn-agents/lib/spool-mirror-hooks.inc.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-top.sh`, `.shellcheck-warning-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`
- SPL-8203's open branch (`review/c-186-spl8203-p1`) and r20-08 (`c-314`) hold some of those files: none is yours
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F1 numbers for your file on the `origin/master` you start from (the `ast` walk, `end_lineno - lineno + 1`); say in your result if a count or a line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2): `py-cleancode.tst.sh` in a local copy without your file's `LONG` line(s) FAILs on the base and passes after.
3. One logical change. Subject `refactor(r21-04-spec-tasks-reconcile-under-75, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. Do not edit `py-cleancode.tst.sh`: its stale line prints a NOTE until the next round's list row deletes it (plan 7.1 row 07). Row 04 runs `spec-import-issues.tst.sh` too: it imports `spec-import-issues.py` as `mod`; do not edit that file (row 01's).
4. Push `wip/<your id>-r21-04` and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
