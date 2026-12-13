# Row brief r20-02: r20-02-orc-spool-bin-and-wd-log-from-run-paths (refactor round 20, 2026-12-13)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r20-02 orc-spool-bin-and-wd-log-from-run-paths: refactor round 20 row, plan refactor-round-20-20261213-plan.md v1.0")
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-10T21:51:44+02:00
Plan: csi-spl-doc/doc/md/refactor-round-20-20261213-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 2, after r20-01 has landed (both edit `no-literal-paths-spelled.baseline`); place within 30 min of it (R16)
Vendor: claude (re-checked at placement; never mistral)
R7: a agy seat (cross-vendor; never mistral)
Box: the R7 agy seat where agy has quota (plan section 4 picked <box2> at 17:55Z; the holder re-reads `BOX_PICK_KIND=agy ./run -a do_spl_box_pick`); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `539d99c150` |
|---|---|
| F1 | `orc:src/bash/tests/no-literal-paths-spelled.baseline`, 6 lines, read by `orc:src/bash/tests/no-literal-paths.tst.sh` (`NLP_SPELLED_RX`, line 37). The tenants dir, 3 files with the same default: `orc:src/bash/run/spl-desk-rebox.func.sh:111`, `spl-invite-e2e.func.sh:118`, `spl-m3-e2e.func.sh:159`, each `${SPL_TENANTS_DIR:-/var/$org/$SPL_ORG_APP/tenants/$ENV}`. Two more: `spl-spool-refresh.func.sh:55` (`SPOOL_SHARED_BIN=/var/${org_app%%-*}/$org_app/spool/bin/spool`, a NOTE text) and `spl-wd-ensure.func.sh:194` (`${WD_CRON_LOG_DIR:-/var/${app%%-*}/$app/wd}`). The named fix, `spl_var_app_subdir` (`orc:lib/bash/funcs/spl-run-paths.func.sh:81`), sets a var to `$SPL_VAR_APP_DIR/<sub>`; r19-07 and r19-08 used it the same way. None of the 5 files sources `spl-run-paths` today (`grep -c spl_run_paths` -> 0 each). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 02 | `refactor(r20-02-orc-spool-bin-and-wd-log-from-run-paths)` | F1 | `orc:src/bash/run/spl-spool-refresh.func.sh:55`, `orc:src/bash/run/spl-wd-ensure.func.sh:194`, `orc:src/bash/tests/no-literal-paths-spelled.baseline` (its 2 lines) | As 01: the NOTE's `SPOOL_SHARED_BIN` path and the `WD_CRON_LOG_DIR` default come from `spl_var_app_subdir`; the env var still wins. **C2** as 01. **Red control** as 01 with these 2 lines. The baseline is then 1 line (`check-ysg-box-deps`, 7). Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `spl-spool-refresh.tst.sh`, `spl-spool-refresh-shared.tst.sh`, `spl-box-update.tst.sh`, `wd-ensure.tst.sh`, `wd-multi-daemon.tst.sh`, `wd-peer-restart.tst.sh`, `boot-cron-gate.tst.sh`. | simple_coding | claude | agy | 2, after 01 (one baseline file) |

- **r20-02:** the same for the spool bin NOTE and the wd log dir; delete 2 lines.

## Files: ONLY
- `csi-spl-orc/src/bash/run/spl-spool-refresh.func.sh`
- `csi-spl-orc/src/bash/run/spl-wd-ensure.func.sh`
- `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline` (these 2 files' lines only)

## NOT
- every other r20 row's files: `.gosec-baseline.txt`, `.shellcheck-warning-baseline.txt`, `csi-spl-api/src/go/spool-hub-api/internal/auth/idp.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/native.go`, `csi-spl-api/src/go/spool-hub-api/internal/auth/oidc.go`, `csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go`, `csi-spl-iac/src/bash/tests/check-pre-push.tst.sh`, `csi-spl-iac/src/bash/tests/check-weekly-full-scan.tst.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-iac/src/bash/tests/satellite-actions.tst.sh`, `csi-spl-iac/src/bash/tests/workflow-tool-checksums.tst.sh`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/agent-identity.py`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py`, `csi-spl-orc/src/bash/run/spl-desk-rebox.func.sh`, `csi-spl-orc/src/bash/run/spl-invite-e2e.func.sh`, `csi-spl-orc/src/bash/run/spl-m3-e2e.func.sh`, `csi-spl-orc/src/bash/scripts/latency-probe.py`, `csi-spl-orc/src/bash/scripts/perf-budget.py` (`csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`: only this row's lines, see the wave);
- round 19's open rows (r19-03 parked SPL-7624 on `wip/c-219-r19-03`, r19-05 after it, r19-09 live): `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`, `csi-spl-wui/i18n/locales/ro.json`, `sk.json`, `pl.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- r18-04's `csi-spl-iac/src/bash/run/provision-firebase-dns.func.sh` and `csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; r17-03's store DSN files (`c-845@<box2>`)
- `csi-spl-orc/src/bash/scripts/spec-import-issues.py` (`c-296@<box2>`, plan 2.2)
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/`, a locale file or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `refactor(r20-02-orc-spool-bin-and-wd-log-from-run-paths, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`. The baseline is then 1 line (`check-ysg-box-deps.func.sh`, plan section 7 item 1): leave that line.
4. Push `wip/<your id>-r20-02` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
