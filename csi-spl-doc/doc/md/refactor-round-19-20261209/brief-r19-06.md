# Row brief r19-06: r19-06-python-function-line-cap (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: tests
Issue-Note: the spawn files it ("r19-06 python-function-line-cap: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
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
| F5 | `git ls-files '*.py'` minus `tests/`, `.specify/` and `csi-spl-doc/`: **118 files, 1165 functions, 25 over 75 lines in 20 files** (`ast` walk, `end_lineno - lineno + 1`). Largest: `orc:src/bash/scripts/m3-e2e.py run` 713, `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spec-import-issues.py reconcile` 173, `agent-identity.py cmd_restore_plan` 169. Developer guide 2.2.1 caps Go, TS / Vue and Bash at 75; no gate reads a `.py` file's function lengths (`grep -rlE 'cleancode\|MAX_LINES' --include='*.sh' --include='*.py' csi-spl-*/src` -> no Python line gate among the hits). |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 06 | `test(r19-06-python-function-line-cap)` | F5 | a new `iac:src/bash/tests/py-cleancode.tst.sh` (run by `run-all-tests.sh`, which globs `*.tst.sh`, so not edited), `iac:src/bash/run/check-pre-push-cross.func.sh:33-41` (one `_PPX_MAP` row, `"py-cleancode.tst.sh *.py"`, so a push that touches only a `.py` outside iac selects the test in the fast pre-push) | The Python twin of `bash-cleancode.tst.sh`: one `python3` `ast` walk over the tracked `*.py` outside `tests/`, `.specify/` and `csi-spl-doc/`; a function over 75 lines fails unless its `LONG` list carries it with a ceiling (its length today), a listed one fails above its ceiling, a stale line prints the NOTE; the list holds the 25 of F5 and may only shrink. **Red controls** (the bash twin's): a fixture 76-line function fails, 75 passes; a listed function at ceiling+1 fails; the walk counts >= 1000 functions or fails (a broken walk is not green). **Selection control:** `CROSS_CHANGED=csi-spl-orc/src/bash/scripts/m3-e2e.py ./run -a do_check_pre_push_cross` prints `py-cleancode.tst.sh` after, nothing for it on base. Test column: the new test; `bash-cleancode.tst.sh` (unchanged, run); `check-pre-push-scope.tst.sh` (the map's guard). **R9** (a gate lane: a new gate and a `_PPX_MAP` row): its tests run under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before its first push. The panel ruled yes on extending 2.2.1's cap to Python (a-270@<box2>, on `8b46ce23c8`). | tests | claude | agy | 1 |

- **r19-06:** the new test with its `LONG` list of 25; its `_PPX_MAP` row.

## Files: ONLY
- `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh` (new; fixtures in a mktemp dir, no fixture file)
- `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh` (one `_PPX_MAP` row: `"py-cleancode.tst.sh *.py"`)

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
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
3. One logical change. Subject `test(r19-06-python-function-line-cap, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. R9 (rulebook 2.9, a gate lane): before the first push run the test column under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset; say so in the body. The panel ruled yes on extending the 75-line cap to Python (a-270@<box2>). `Docs: none (the guide line is folded into the round's one guide edit, plan section 3)`.
4. Push `wip/<your id>-r19-06` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
