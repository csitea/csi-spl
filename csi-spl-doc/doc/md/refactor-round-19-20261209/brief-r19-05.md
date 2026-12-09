# Row brief r19-05: r19-05-channel-send-five-params (refactor round 19, 2026-12-09)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: simple_coding
Issue-Note: the spawn files it ("r19-05 channel-send-five-params: refactor round 19 row, plan refactor-round-19-20261209-plan.md v1.0")
Topic: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf (the round discussion; the holder may open a row topic and link it, rulebook 4.3)
Window: W=2026-12-09T04:39:48+02:00
Plan: csi-spl-doc/doc/md/refactor-round-19-20261209-plan.md (v1.0; sections 1.3, 2, 2.1, 2.2, 3)
Wave: 2, after r19-03 has landed AND the live `t/[task_id].vue` lane (`c-116@sat`) has landed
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
| 05 | `refactor(r19-05-channel-send-five-params)` | F3 | `wui:src/pages/t/[task_id].vue:172-179`, `wui:src/stores/channel-send.ts:82`, `wui:src/stores/channel.ts:565-582` (the lazy wrapper's type), `wui:tests/unit/cleancode.test.mjs:47-49` | The other 6th-argument call passes 03's object and stays an `await channel.send(` call, so `pane-send-lost.test.mjs:131` still matches; the 6th parameter (`dmPeer`) is deleted from the positional form, which keeps 5 (`dmPeer` only by the object); the `WIDE` line goes, so `WIDE` is empty. The positional `send` is NOT deleted and NOT renamed: 47 test files call it (W1). **Red controls:** `cleancode.test.mjs` with the `WIDE` line deleted on base fails on `channel-send.ts send` (6 > 5), passes after; the panel's control, `node --test tests/unit/multicast-send.test.mjs tests/unit/pane-send-lost.test.mjs`, stays 35/35 after (v0.1's deletion turned it 33/35). Test column: 03's, plus **`pane-send-lost`**, **`topic-page-send`** (both read `t/[task_id].vue`), `multicast-send`, and the `/t/` e2e files the map selects. | simple_coding | claude | agy | 2, after 03 and after the live `t/[task_id].vue` lane (`c-116@sat`, 2.2) lands |

- **r19-05:** `t/[task_id].vue` passes the object; delete `send`'s 6th parameter and the `WIDE` line.

## Files: ONLY
- `csi-spl-wui/src/pages/t/[task_id].vue` (lines 172-179)
- `csi-spl-wui/src/stores/channel-send.ts` (line 82)
- `csi-spl-wui/src/stores/channel.ts` (the lazy wrapper's type)
- `csi-spl-wui/tests/unit/cleancode.test.mjs` (lines 47-49, the `WIDE` entry)

## NOT
- every other r19 row's files: `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh`, `csi-spl-iac/src/bash/run/gcp-backup-env.func.sh`, `csi-spl-iac/src/bash/run/gcp-s3-download-all.func.sh`, `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh`, `csi-spl-iac/src/bash/tests/action-header-tags-baseline.txt`, `csi-spl-iac/src/bash/tests/py-cleancode.tst.sh`, `csi-spl-orc/src/bash/run/spl-spawn-enqueue.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-group-put.func.sh`, `csi-spl-orc/src/bash/run/spl-spawn-placed.func.sh`, `csi-spl-orc/src/bash/tests/no-literal-paths-spelled.baseline`, `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`, `csi-spl-utl/src/bash/run/box-proc-sample.func.sh`, `csi-spl-utl/src/bash/scripts/box-disk-inventory.sh`, `csi-spl-utl/src/bash/scripts/disk-crossing-sizes.sh`, `csi-spl-utl/src/bash/scripts/disk-growers.sh`, `csi-spl-wui/i18n/i18n-raw-text-baseline.json`, `csi-spl-wui/i18n/i18n-raw-text-keep.json`, `csi-spl-wui/i18n/i18n-untranslated-baseline.json`, `csi-spl-wui/i18n/locales/pl.json`, `csi-spl-wui/i18n/locales/ro.json`, `csi-spl-wui/i18n/locales/sk.json`, `csi-spl-wui/src/components/PollForm.vue`, `csi-spl-wui/src/node/i18n/i18n-gates.mjs`, `csi-spl-wui/tests/unit/i18n-no-raw-text.test.mjs`, `csi-spl-wui/tests/unit/send-one-object.test.mjs`;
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
3. One logical change. Subject `refactor(r19-05-channel-send-five-params, SPL-<row issue>): ...`; release note per csi-spl-doc/doc/help/release-notes.md. The call in `t/[task_id].vue` stays an `await channel.send(` call (`pane-send-lost.test.mjs:131`). `Docs: none (no behaviour change)`.
4. Push `wip/<your id>-r19-05` (not `review/`: holder rule c-003 msg 942a721f, the pre-push hook skips the gate on `wip/*`) and send the R7 seat that sha; land on master only with its PASS and the holder's GO (`do_spl_push_master`, rebase, no force).
5. Gates: `cd csi-spl-iac && ./run -a do_check_pre_push`, and every test the row's test column names; `pnpm run typecheck` and the e2e files the map selects.

## Never
Read no key, print no secret, name no host, OS user, box, bucket or live identifier (PUBLIC repo). No GCP or prd mutation. No owner-topic post. Report to the dispatch holder on the row's task.
