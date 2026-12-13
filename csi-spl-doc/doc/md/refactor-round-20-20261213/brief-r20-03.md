# Row brief r20-03: r20-03-agent-identity-py-under-75 (refactor round 20, 2026-12-13)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r20-03 agent-identity-py-under-75: refactor round 20 row, plan refactor-round-20-20261213-plan.md v1.0")
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-10T21:51:44+02:00
Plan: csi-spl-doc/doc/md/refactor-round-20-20261213-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 1, tonight
Vendor: claude (re-checked at placement; never mistral)
R7: a agy seat (cross-vendor; never mistral)
Box: the R7 agy seat where agy has quota (plan section 4 picked <box2> at 17:55Z; the holder re-reads `BOX_PICK_KIND=agy ./run -a do_spl_box_pick`); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `539d99c150` |
|---|---|
| F2 | `iac:src/bash/tests/py-cleancode.tst.sh:24-50` `LONG`, 25 entries. A listed function under its ceiling, or gone, prints a NOTE, not a FAIL (lines 112, 114), so a row can shrink a function without editing the list. The 7 functions taken here (`ast` walk, `end_lineno - lineno + 1`): `orc:src/bash/features/spawn-agents/scripts/agent-identity.py` `facts` 479-568 (90), `merge` 631-721 (91), `cmd_restore_plan` 991-1159 (169), `main` 1301-1379 (79); `orc:src/bash/features/spawn-agents/scripts/spool-mirror.py` `post_one` 852-983 (132); `orc:src/bash/scripts/perf-budget.py` `live_report` 356-452 (97); `orc:src/bash/scripts/latency-probe.py` `main` 227-327 (101). Tests that name each file (`git grep -l <basename> -- '*tests/*'`, minus `py-cleancode`): agent-identity 12, spool-mirror 16, perf-budget 6, latency-probe 2. Of perf-budget's 6, one is a comment only (`csi-spl-wui/tests/e2e/topic-list-control.test.mjs:21`, panel N2): row 05's test column lists the 5 that run it. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 03 | `refactor(r20-03-agent-identity-py-under-75)` | F2 | `orc:src/bash/features/spawn-agents/scripts/agent-identity.py:479-568` (`facts`), `:631-721` (`merge`), `:991-1159` (`cmd_restore_plan`), `:1301-1379` (`main`) | Each of the 4 is split into named helpers of at most 75 lines; no behaviour change. `py-cleancode.tst.sh` is not edited here (its 4 lines then print the NOTE; row 09 deletes them). **Red control:** `py-cleancode.tst.sh` with the 4 lines deleted (a local copy, not committed) fails on base, 4 FAILs; passes after. **C2:** the 12 tests below unchanged and green. Test column: `test-agent-id.sh`, `test-agent-id-reap.sh`, `test-agent-id-reap-corrupt-registry.sh`, `test-agent-id-retire.sh`, `test-agent-id-retire-partial.sh`, `test-agent-id-retire-worktree.sh`, `test-agent-identity-resolve.sh`, `test-agent-identity-restore.sh`, `test-agent-identity-restore-grok.sh`, `test-agent-name-shape.sh` (`orc:src/bash/features/spawn-agents/tests/`), `orc:src/bash/tests/agent-mcp.tst.sh`, `spl-work-windows.tst.sh`; `py-cleancode.tst.sh`. | simple_coding | claude | agy | 1 |

- **r20-03 .. r20-06:** split the named functions; leave `py-cleancode.tst.sh` alone; the red control on a local copy of the list.

## Files: ONLY
- `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py`

## NOT
- every other r20 row's files: `.gosec-baseline.txt`, `.shellcheck-warning-baseline.txt`, `csi-spl-api/src/go/spool-hub-api/internal/auth/idp.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/oidc.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`, `csi-spl-iac/src/bash/tests/check-pre-push.tst.sh`, `csi-spl-iac/src/bash/tests/check-weekly-full-scan.tst.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh`, `csi-spl-iac/src/bash/tests/workflow-tool-checksums.tst.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py`, `csi-spl-orc/src/bash/run/spl-desk-rebox.func.sh`, `csi-spl-orc/src/bash/run/spl-invite-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-m3-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-spool-refresh.func.sh`, `csi-spl-orc/src/bash/run/spl-wd-ensure.func.sh`, `csi-spl-orc/src/bash/scripts/latency-probe.py`, `csi-spl-orc/src/bash/scripts/perf-budget.py`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`;
- round 19's open rows (r19-03 parked SPL-7624 on `wip/c-219-r19-03`, r19-05 after it, r19-09 live): `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`, `csi-spl-wui/i18n/locales/ro.json`, `sk.json`, `pl.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- r18-04's `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` and `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; r17-03's store DSN files (`c-845@<box2>`)
- `csi-spl-orc/src/bash/scripts/spec-import-issues.py` (`c-296@<box2>`, plan 2.2)
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `refactor(r20-03-agent-identity-py-under-75, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. 4 functions in one file are one logical change (one file, one limit). Do not edit `py-cleancode.tst.sh`: row 09 does.
4. Push `wip/<your id>-r20-03` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
