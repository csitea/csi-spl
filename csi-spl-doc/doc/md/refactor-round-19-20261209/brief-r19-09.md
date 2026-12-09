# Row brief r19-09: r19-09-translate-ro-sk-pl-leftovers (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: i18n
Issue-Note: the spawn files it ("r19-09 translate-ro-sk-pl-leftovers: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
Topic: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-09T04:39:48+02:00
Plan: csi-spl-doc/doc/md/refactor-round-19-20261209-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 2, after the 3 live lanes holding these locale files have landed: `c-055@sat`, `c-163@sat`, `c-161@<box2>`. If one is still open when the rest of the round is served, the holder may move this row to the next round
Vendor: agy (re-checked at placement; never mistral)
R7: a claude seat (cross-vendor; never mistral)
Box: <box2> ONLY (the agy author: the box where agy has quota; `hand-<box2>-` slug)

## The finding, verbatim (plan 1.3)

| F | site and evidence on `ace783782a` |
|---|---|
| F7 | `node src/node/i18n/i18n-gates.mjs untranslated` = `i18n/i18n-untranslated-baseline.json`: ro **22**, sk **15**, pl **11**, nl 5, sv 5, et 4, es 1, tr 1, the rest 0. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 09 | `refactor(r19-09-translate-ro-sk-pl-leftovers)` | F7 | `wui:i18n/locales/ro.json`, `sk.json`, `pl.json`, `wui:i18n/i18n-untranslated-baseline.json` | The 48 values identical to English in ro (22), sk (15), pl (11) get their translation. A value that is a name or a code stays as it is and is named in the body; no `i18n-keep-english.json` entry is added here (that file is a live lane's, 2.2). Baselines lowered to the measured counts. **Language check** (fleet language rule): `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` on the changed keys, its references folded in, run again on the final text, its report and `Lang-review: gct <run id>` line in the commit. **Red control:** the ratchet: the new files with the old baseline fail the stale-baseline check until lowered. Test column: `i18n-untranslated.test.mjs`, `i18n-parity.test.mjs`, `i18n-plain-messages.test.mjs`, `i18n-split.test.mjs`. | i18n | agy | claude | 2, after the 3 live lanes holding these locale files land (`c-055@sat`, `c-163@sat`, `c-161@<box2>`; 2.2) |

- **r19-09:** the 48 values, the GCT check, the lowered baselines.

## Files: ONLY
- `csi-spl-wui/i18n/locales/ro.json`
- `csi-spl-wui/i18n/locales/sk.json`
- `csi-spl-wui/i18n/locales/pl.json`
- `csi-spl-wui/i18n/i18n-untranslated-baseline.json`
- the report `do_spl_lang_review_gct` writes, committed with the change

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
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
3. One logical change. Subject `refactor(r19-09-translate-ro-sk-pl-leftovers, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. Language check (fleet language rule): `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` on the changed keys, its references folded in, run again on the final text, its `Lang-review: gct <run id>` line in the commit. Locale text only, so `Docs: none (locale text only)`.
4. Push `wip/<your id>-r19-09` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names; `pnpm run typecheck` and the e2e files the map selects.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
