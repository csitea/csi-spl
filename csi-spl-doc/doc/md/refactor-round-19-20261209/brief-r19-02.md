# Row brief r19-02: r19-02-orc-spawn-action-headers (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r19-02 orc-spawn-action-headers: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
Topic: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-09T04:39:48+02:00
Plan: csi-spl-doc/doc/md/refactor-round-19-20261209-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 2, within 30 min after r18-03 (`c-925@sat`) AND `c-161@<box2>` (SPL-7604, it holds `spl-spawn-enqueue.func.sh`) have landed
Vendor: claude (re-checked at placement; never mistral)
R7: an agy seat (cross-vendor; never mistral)
Box: <box2> ONLY for the R7 agy seat (the box where agy has quota; `hand-<box2>-` slug); the claude author may sit on either box

## The finding, verbatim (plan 1.3)

| F | site and evidence on `ace783782a` |
|---|---|
| F2 | `iac:src/bash/tests/action-header-tags-baseline.txt` `[missing]` lists `orc:src/bash/run/spl-spawn-enqueue.func.sh`, `spl-spawn-group-put.func.sh`, `spl-spawn-placed.func.sh` (and r18-03's 4). 13 test files name the 3 actions or their files: `git grep -lE 'spl-spawn-(enqueue\|group-put\|placed)\.func\|do_spl_spawn_(enqueue\|group_put\|placed)' -- '*tests/*' \| wc -l` -> 14, which is 13 `.tst.sh` plus `action-header-tags-baseline.txt`, not a test (v0.1 said 15; the panel's W4). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 02 | `refactor(r19-02-orc-spawn-action-headers)` | F2 | `orc:src/bash/run/spl-spawn-enqueue.func.sh`, `spl-spawn-group-put.func.sh`, `spl-spawn-placed.func.sh` (headers), `iac:src/bash/tests/action-header-tags-baseline.txt` | Each header parses with `description=` and `example=` (<= 200 chars); the 3 `[missing]` lines leave, so `[missing]` is empty. **Red control** (r18-03's form): on base, delete the 3 lines -> rc 1, one `FAIL: <file>: no description= or no example= in its parsed header` per file; after the 3 header fixes plus the 3 deleted lines -> rc 0. Test column: `action-header-tags.tst.sh`, `parse-metadata-nofork.tst.sh` and the 13 tests F2's grep names (the lane lists them). No code line changes (`git diff` shows comment lines only; C1). | simple_coding | claude | agy | 2, after r18-03 (`c-925@sat`) **and** `c-161@<box2>` (SPL-7604, it holds `spl-spawn-enqueue.func.sh`) land |

- **r19-02:** header comments only; delete the 3 baseline lines.

## Files: ONLY
- `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh` (header)
- `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh` (header)
- `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh` (header)
- `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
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
3. One logical change. Subject `refactor(r19-02-orc-spawn-action-headers, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. `Docs: none (no behaviour change)`.
4. Push `wip/<your id>-r19-02` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
