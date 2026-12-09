# Row brief r19-03: r19-03-channel-send-accepts-one-object (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r19-03 channel-send-accepts-one-object: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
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
| F3 | `wui:src/stores/channel-send.ts:82` `send(text, parentTaskId?, files?, channelId?, isParent?, dmPeer?)`, 6 parameters (`WIDE` in `wui:tests/unit/cleancode.test.mjs:47-49`, cap 5). `wui:src/stores/channel.ts:565-582` (`lazySendSteps`) passes `...a: Parameters<SendSteps['send']>` and reads `a` by position. Callers (`grep -rnE '\b(channel\|store)\.send\(' csi-spl-wui/src`, then each read): `components/NewTopicDialog.vue:50`, `components/PollForm.vue:183`, `composables/useDmLineTarget.ts:72`, `pages/tag/[slug].vue:242`, `pages/lobby.vue:268,284`, `pages/channel/[name].vue:166`, `pages/t/[task_id].vue:172` = **8 calls in 7 files**. `lobby.vue:289` is `useLiveFeed`'s `send`, another store, out of scope. Internally the live path already takes one object (`LiveSendArgs`, `channel-send.ts:143`). **The 6th argument (`dmPeer`) has 2 callers:** `PollForm.vue:183` and `t/[task_id].vue:172-179` (`git grep -n dmPeer -- csi-spl-wui/src`, then each read); the other 6 calls pass at most 5. **The tests keep the positional form:** `git grep -lE '\b(store\|channel)\.send\(' -- 'csi-spl-wui/tests/*' \| wc -l` -> 13 files, and the panel counts 47 files / 80 call sites with any receiver name (W1); none passes a 6th argument. `wui:tests/unit/pane-send-lost.test.mjs:131` asserts `/await channel\.send\(/` on `t/[task_id].vue`. So the positional `send` stays at 5 parameters; only the 6th goes, into an object form. |

## The plan row, verbatim (R4)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 03 | `refactor(r19-03-channel-send-accepts-one-object)` | F3 | `wui:src/stores/channel-send.ts:76-138`, `wui:src/stores/channel.ts:565-582`, `wui:src/components/PollForm.vue:183` | The store's `send` also takes one object as its first argument: `send(arg: string \| SendArgs, parentTaskId?, files?, channelId?, isParent?, dmPeer?)`, `SendArgs` = `{ text, parentTaskId?, files?, channelId?, isParent?, dmPeer? }`, normalised once at the top of the mock path, the live path and `lazySendSteps` (which then reads the args by name, not by position). The positional form stays as it is: the tests call it (F3, W1). `PollForm.vue:183`, one of the 2 callers with a 6th argument, passes the object. No parameter is removed here, so `WIDE` is unchanged until row 05. **C2:** behaviour preserved: the same send frame / mock request per call (the unit tests below unchanged and green); a new case sends one object and one positional call with the same values and compares the two frames. Test column (bold: names `channel-send` in its source, `git grep -l channel-send -- csi-spl-wui/tests/unit`, so it reads or imports the file; the lane re-reads each): **`send-failure`**, **`send-fallback-note`**, **`offline-queue`**, **`pane-send-lost`**, `multicast-send`, **`mention-poke`**, `poll-control`, **`composer-files`**, `parent-level`, **`topic-in`**, **`newest-live`**, **`initial-js-winback`**, `i18n-split`, **`cleancode`**, **`omnibox-topic`** (its line 70 matches `task_id: parentTaskId \|\| newId()` on the store source), **`agent-at-box`**, **`composer-kind`**, **`file-preview`** (`tests/unit/*.test.mjs`); `pnpm run typecheck`; the e2e files `WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e` selects (`offline-send-queue`, `dm-reply-topic-to` at least). | simple_coding | claude | agy | 1 |

- **r19-03:** `SendArgs` as `send`'s first argument in the store and its lazy wrapper; `PollForm.vue` passes it.

## Files: ONLY
- `csi-spl-wui/src/stores/channel-send.ts`
- `csi-spl-wui/src/stores/channel.ts` (`lazySendSteps`)
- `csi-spl-wui/src/components/PollForm.vue` (line 183)
- `csi-spl-wui/tests/unit/send-one-object.test.mjs` (new: the C2 case, one object and one positional call with the same values give the same frame)

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/src/pages/t/[task_id].vue`, `csi-spl-wui/tests/unit/cleancode.test.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`;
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
3. One logical change. Subject `refactor(r19-03-channel-send-accepts-one-object, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. Keep the positional `send` and its 6 parameters as they are (row 05 removes the 6th); never rename `send`. `Docs: none (no behaviour change)`.
4. Push `wip/<your id>-r19-03` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names; `pnpm run typecheck` and the e2e files the map selects.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
