# Row brief r20-04: r20-04-spool-mirror-post-one-under-75 (refactor round 20, 2026-12-13)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r20-04 spool-mirror-post-one-under-75: refactor round 20 row, plan refactor-round-20-20261213-plan.md v1.0")
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-10T21:51:44+02:00
Plan: csi-spl-doc/doc/md/refactor-round-20-20261213-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 1, tonight
Vendor: claude (re-checked at placement; never mistral)
R7: a grok seat (cross-vendor; never mistral)
Box: the R7 grok seat where grok has quota (plan section 4 picked <box2> at 17:55Z; the holder re-reads `BOX_PICK_KIND=grok ./run -a do_spl_box_pick`); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `539d99c150` |
|---|---|
| F2 | `iac:src/bash/tests/py-cleancode.tst.sh:24-50` `LONG`, 25 entries. A listed function under its ceiling, or gone, prints a NOTE, not a FAIL (lines 112, 114), so a row can shrink a function without editing the list. The 7 functions taken here (`ast` walk, `end_lineno - lineno + 1`): `orc:src/bash/features/spawn-agents/scripts/agent-identity.py` `facts` 479-568 (90), `merge` 631-721 (91), `cmd_restore_plan` 991-1159 (169), `main` 1301-1379 (79); `orc:src/bash/features/spawn-agents/scripts/spool-mirror.py` `post_one` 852-983 (132); `orc:src/bash/scripts/perf-budget.py` `live_report` 356-452 (97); `orc:src/bash/scripts/latency-probe.py` `main` 227-327 (101). Tests that name each file (`git grep -l <basename> -- '*tests/*'`, minus `py-cleancode`): agent-identity 12, spool-mirror 16, perf-budget 6, latency-probe 2. Of perf-budget's 6, one is a comment only (`csi-spl-wui/tests/e2e/topic-list-control.test.mjs:21`, panel N2): row 05's test column lists the 5 that run it. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 04 | `refactor(r20-04-spool-mirror-post-one-under-75)` | F2 | `orc:src/bash/features/spawn-agents/scripts/spool-mirror.py:852-983` (`post_one`) | As 03 for one function. **Red control** as 03 with its 1 line. Test column: the 16 files `git grep -l spool-mirror.py -- '*tests/*'` names, minus `py-cleancode` (all 16 listed in `brief-r20-04.md`, panel N3; `test-spool-mirror.sh`, `test-spool-discussion-mirror.sh`, `test-agent-mirror-check.sh`, `desk-mirror-actions.tst.sh` among them); `py-cleancode.tst.sh`. | simple_coding | claude | grok | 1 |

- **r20-03 .. r20-06:** split the named functions; leave `py-cleancode.tst.sh` alone; the red control on a local copy of the list.

## Files: ONLY
- `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py`

## Test column, all 16 files (panel N3)

`git grep -l spool-mirror.py 539d99c150 -- '*tests/*'` minus `py-cleancode.tst.sh`; re-read it on your base and say if it moved:

1. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-agent-hook.sh`
2. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-agent-id.sh`
3. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-agent-mirror-check.sh`
4. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-enc-side-files.sh`
5. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-agent.sh`
6. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-discussion-mirror.sh`
7. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-harness.sh`
8. `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spool-mirror.sh`
9. `csi-spl-orc/src/bash/features/spool-install/tests/test-claude-config.sh`
10. `csi-spl-orc/src/bash/features/spool-install/tests/test-install.sh`
11. `csi-spl-orc/src/bash/features/spool-install/tests/test-y12-vibe-push-guard.sh`
12. `csi-spl-orc/src/bash/tests/agent-mcp.tst.sh`
13. `csi-spl-orc/src/bash/tests/desk-mirror-actions.tst.sh`
14. `csi-spl-orc/src/bash/tests/desk-move.tst.sh`
15. `csi-spl-orc/src/bash/tests/desk-root-readers.tst.sh`
16. `csi-spl-orc/src/bash/tests/enc-dirs-untouched.tst.sh`

Plus `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh` (run, not edited).

## NOT
- every other r20 row's files: `.gosec-baseline.txt`, `.shellcheck-warning-baseline.txt`, `csi-spl-api/src/go/spool-hub-api/internal/auth/idp.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/oidc.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`, `csi-spl-iac/src/bash/tests/check-pre-push.tst.sh`, `csi-spl-iac/src/bash/tests/check-weekly-full-scan.tst.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh`, `csi-spl-iac/src/bash/tests/workflow-tool-checksums.tst.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py`, `csi-spl-orc/src/bash/run/spl-desk-rebox.func.sh`, `csi-spl-orc/src/bash/run/spl-invite-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-m3-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-spool-refresh.func.sh`, `csi-spl-orc/src/bash/run/spl-wd-ensure.func.sh`, `csi-spl-orc/src/bash/scripts/latency-probe.py`, `csi-spl-orc/src/bash/scripts/perf-budget.py`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`;
- round 19's open rows (r19-03 parked SPL-7624 on `wip/c-219-r19-03`, r19-05 after it, r19-09 live): `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`, `csi-spl-wui/i18n/locales/ro.json`, `sk.json`, `pl.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- r18-04's `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` and `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; r17-03's store DSN files (`c-845@<box2>`)
- `csi-spl-orc/src/bash/scripts/spec-import-issues.py` (`c-296@<box2>`, plan 2.2)
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `refactor(r20-04-spool-mirror-post-one-under-75, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. Do not edit `py-cleancode.tst.sh`: row 09 does.
4. Push `wip/<your id>-r20-04` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
