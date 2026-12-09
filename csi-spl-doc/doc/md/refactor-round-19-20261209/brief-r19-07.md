# Row brief r19-07: r19-07-utl-var-dirs-from-run-paths (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r19-07 utl-var-dirs-from-run-paths: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
Topic: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-09T04:39:48+02:00
Plan: csi-spl-doc/doc/md/refactor-round-19-20261209-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 1, tonight
Vendor: claude (re-checked at placement; never mistral)
R7: an agy seat (cross-vendor; never mistral)
Box: <box2> ONLY for the R7 agy seat (the box where agy has quota; `hand-<box2>-` slug); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `ace783782a` |
|---|---|
| F6 | `orc:src/bash/tests/no-literal-paths-spelled.baseline`: 14 files, 16 lines (SPL-6092, r77-01's second ratchet; `spl_var_app_subdir`, `orc:lib/bash/funcs/spl-run-paths.func.sh:81`, is the named fix). By tree: utl 5 files / 7 lines (`box-disk-guard-install.func.sh:114,116`, `box-proc-sample.func.sh:303,334`, `scripts/box-disk-inventory.sh:36`, `scripts/disk-crossing-sizes.sh:55`, `scripts/disk-growers.sh:26`); iac 3 / 3 (`gcp-backup-env.func.sh:55`, `gcp-s3-download-all.func.sh:24`, `install-weekly-full-scan-cron.func.sh:48`); orc 6 / 6 (left out, section 7). utl already sources `spl-run-paths` in 3 files (`fleet-logrotate-install.func.sh`, `orphan-process-reap.func.sh`, `scripts/home-review-scratch-sweep.sh`), iac in 1 (`satellite-verify.func.sh`). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 07 | `refactor(r19-07-utl-var-dirs-from-run-paths)` | F6 | `utl:src/bash/run/box-disk-guard-install.func.sh:114,116`, `utl:src/bash/run/box-proc-sample.func.sh:303,334`, `utl:src/bash/scripts/box-disk-inventory.sh:36`, `utl:src/bash/scripts/disk-crossing-sizes.sh:55`, `utl:src/bash/scripts/disk-growers.sh:26` (+ their 5 lines of `orc:src/bash/tests/no-literal-paths-spelled.baseline`) | Each default comes from `spl_run_paths` (`SPL_VAR_APP_DIR` via `spl_var_app_subdir`; `SPL_ORG_DIR` for the `/opt/$org/...` sources), sourced the way the 3 utl files of F6 already do; the env override (`DISK_GUARD_VAR`, ...) still wins. **C2:** each default prints the same path on this box before and after (diff in the body); a case with a fake `SPL_VAR_APP_DIR` gets that path. **Red control:** `no-literal-paths.tst.sh` with the 5 lines deleted on base -> rc 1 naming the 5 files, rc 0 after. Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `utl:.../box-disk-guard.tst.sh`, `box-proc-sample.tst.sh`, `disk-crossing-sizes.tst.sh`, `orc:.../check-disk-headroom.tst.sh`. | simple_coding | claude | agy | 1 |

- **r19-07 / r19-08:** derive each default from `spl_run_paths`; delete the baseline lines; the same-path proof in the body.

## Files: ONLY
- `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`
- `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`
- `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`
- `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`
- `csi-spl-utl/src/bash/scripts/disk-growers.sh`
- `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline` (the 5 utl files' lines only)

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
- `csi-spl-wui/i18n/i18n-keep-english.json` (`c-055@sat`)
- `csi-spl-wui/i18n/locales/*.json` except a row's own (`c-055@sat`, `c-163@sat`, `c-161@<box2>`)
- `csi-spl-wui/src/pages/t/[task_id].vue` until `c-116@sat` lands (row 05 only after)
- `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt` until r18-03 lands (row 02 only after)
- `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh` until `c-161@<box2>` lands (row 02 only after)
- every file of the open round 18 rows r18-03..07 (refactor-round-18-20261208-plan.md section 2: `spl-ask-*`, `spl-lane-put`, `provision-firebase-dns.func.sh`, `bash-cleancode.tst.sh`, `spl-file-erase*`, `no-literal-paths.baseline`, `blocker_issue.go`, `release_notes.go`, `operator_workspaces.go`) and r17-03's store DSN files
- nothing under `.github/`, `csi-spl-rdb/`, `csi-spl-cnf/` or terraform; no other file.

## Do
1. Re-measure first: re-read the F row above on the `origin/master` you start from; say in your result if a count or line moved.
2. The red control RED on the base, then GREEN after the change, both shown in the commit body (R2).
3. One logical change. Subject `refactor(r19-07-utl-var-dirs-from-run-paths, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. 6 files, one over rulebook 3.1's 5 sites: the baseline is the same change (panel N4, accepted). `spl_run_paths` also exports `SPL_DESK_DIR` (for `box-proc-sample.func.sh:303`) and `spl_main_checkout` (for `box-disk-guard-install.func.sh:114`), panel N4. `Docs: none (no behaviour change)`.
4. Push `wip/<your id>-r19-07` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
