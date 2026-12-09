# Row brief r19-01: r19-01-i18n-raw-text-keeps-codes (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r19-01 i18n-raw-text-keeps-codes: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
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
| F1 | `cd csi-spl-wui && node src/node/i18n/i18n-gates.mjs raw --list` -> "12 hard-coded strings in 11 files": `/search:` x3 (`SearchPanelHelp.vue` 2, `MessageComposer.vue` 1), `SPOOL_TENANT_ROOT_KEY` (`CheckoutKeyReveal.vue`), `YYYY-MM-DD HH:MM` (`DeadlinePicker.vue`), `spool-hub` x3 (`LogoDialog.vue`, `blog.vue`, `public-calendar.vue`), `Csitea` (`PoweredBy.vue`), `strategy.md` (`goals/[id].vue`), `#lobby` (`lobby.vue`), `release-train` (`login.vue`). Each is a command, an env var name, a format, or a product, file, channel or branch name: none is in `i18n/i18n-keep-english.json` `values` (0 of 8 distinct), and Gate B (`rawTextHits`, `wui:src/node/i18n/i18n-gates.mjs:132`) has no allow-list at all, so the only way down today is a translation key whose every locale value equals the English. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r19-01-i18n-raw-text-keeps-codes)` | F1 | `wui:src/node/i18n/i18n-gates.mjs:132-158` (`rawTextHits` / `rawTextScan`), a new `wui:i18n/i18n-raw-text-keep.json`, `wui:i18n/i18n-raw-text-baseline.json`, `wui:tests/unit/i18n-no-raw-text.test.mjs` | Gate B skips a hit whose text is a key of `i18n-raw-text-keep.json` (`{"<text>": "<reason>"}`, every entry with its reason, the `_doc` form of `i18n-keep-english.json`); the 8 texts of F1 go in it; the baseline becomes `{}`. A separate file, so Gate A's `i18n-keep-english.json` (held by a live lane, 2.2) and its counts do not move. **Red control:** a fixture `.vue` with `<code>spool-hub</code>` and `<p>Save the file</p>`: on base both are hits (the first is the red), after only the second; and the real tree with the 8 keep lines removed is back at 12. Test column: `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs` (run, not edited: unchanged counts). No locale file changes, so no language check is due (the GCT check runs on locale text). **R9** (rulebook 2.9, a gate lane: it changes Gate B): before its first push the lane runs its tests under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset, and says so in the body. | simple_coding | claude | agy | 1 |

- **r19-01:** the keep file, the skip in Gate B's scan, the fixture case, the empty baseline.

## Files: ONLY
- `csi-spl-wui/src/node/i18n/i18n-gates.mjs` (Gate B: `rawTextHits` / `rawTextScan`)
- `csi-spl-wui/i18n/i18n-raw-text-keep.json` (new)
- `csi-spl-wui/i18n/i18n-raw-text-baseline.json`
- `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`
- a new fixture `.vue` beside that test, if the test reads fixtures from a file (else inline)

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/src/stores/channel-send.ts`, `csi-spl-wui/src/stores/channel.ts`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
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
3. One logical change. Subject `refactor(r19-01-i18n-raw-text-keeps-codes, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. R9 (rulebook 2.9, a gate lane): before the first push run the test column under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset; say so in the body. `Docs: none (the guide line is folded into the round's one guide edit, plan section 3)`.
4. Push `wip/<your id>-r19-01` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names; `pnpm run typecheck` and the e2e files the map selects.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
