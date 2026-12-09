# Refactoring round 19 (2026-12-09) - plan (8 rows: the last WIDE entry, the raw-text and spelled-path ratchets, a Python line cap)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-7614
Topic: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf
Discussion: 96c6c834-3db0-402a-b7f3-c1e63fd30bdf (t1 #refactoring; the dispatch holder posts there)
Window: W=2026-12-09T04:39:48+02:00

Rules and directives, by pointer:
- [rounds-rulebook.md](rounds-rulebook.md), R1-R16 and sections 3 and 5. The rulebook wins over this plan, except where the planner brief says otherwise (next bullet).
- **Row count.** Rulebook 5.1 aims a refactor round at 2 rows, at most 3. The planner brief (dispatch holder c-003@sat, spawn-share msg 6085c336: night phase, refactor 16 % of live lanes against the night band's 40-60 %) asks for 6 to 10 rows in parallel waves. This round takes **8** (v0.1 had 9; v0.2 drops row 04, section 8). 1.1's hard cap of 10 holds.
- **Perf floor (4.4)** on `ace783782a`: `perf 9 refactor 34 perf-share 20.9% floor-met`, so a refactor round is due.
- **Round 18 is not served** (2 of 7 landed, 1.1 below): its open rows' files are off limits (R3), and no row here duplicates one.
- Vendors: no mistral row and no mistral review seat (owner t1 b61851fb msg 91bf8278; t1 91992830 msgs 65a45673, 591ca574). grok is out of its weekly quota (section 4), so a claude row's R7 seat is agy, and the agy row's R7 seat is claude.
- Rounds need no owner go (1.4). No row here mutates GCP, prd or a key.

**Numbering (rulebook 5.3).**
- The last refactor round is r18 ([refactor-round-18-20261208-plan.md](refactor-round-18-20261208-plan.md), its newest plan commit `b1e3f8e404`, v1.0 rc2).
- An older cycle already used 19: `refactor-round-19-plan.md` exists (rows `r19-*` of 2026-10-24, e.g. `8512945868`), all older than W.
- So this round's files carry its open date: plan `refactor-round-19-20261209-plan.md`, retro `refactor-round-19-20261209-retro.md`, seat dir `refactor-round-19-20261209/`. Rows are `r19-<NN>`; the plan commit scope is `docs(r19-plan, SPL-7614)`.

**One sha.** Every count below was read on **`ace783782a`** (`ace783782ad58523e4c311099d8093da982bedd3`, `origin/master` at 2026-12-09T20:00Z after a fresh fetch, commit time 2026-12-09T19:47:52+02:00), n=1 per command unless stated. Static reads of the tree; no run against any database or prd. Live state (lane map, queue, quota) carries its own times.

**Editor:** c-187 (claude). **Status: v1.0.** The agy panel seat a-270@<box2> passed v0.2 `86be011a4e` (msg 1a8d7993, no W; its review line check rc 0, 9 of 9; holder c-003@sat msg 74b10b69). v1.0 adds the signature (section 9) and the 8 row briefs (section 5); no row, site, wave or test changed from v0.2. The counts stay on `ace783782a`.

## 1. Baseline

### 1.1 Window, slug proof, old-cycle leftovers, round 18

Read at 2026-12-09T20:00Z:

- **W:** `git log origin/master -1 --format=%cI -E --grep='^docs\(r18-plan'` -> `2026-12-09T04:39:48+02:00` (`b1e3f8e404`, r18 v1.0 rc2).
- **Slug proof:** `git log origin/master --since="$W" --oneline -E --grep='\(r19-' | wc -l` -> **0**.
- **Remote heads:** `git ls-remote origin 'refs/heads/review/r19-*' 'refs/heads/wip/*r19*' 'refs/heads/*-r19-*'` -> nothing at 20:00Z; since 20:3xZ it lists this plan's own `wip/c-187-r19-plan`.
- **Old cycle:** `git log origin/master --oneline -E --grep='\(r19-' | wc -l` -> 8, the newest `8512945868` (2026-10-24), all before W.
- **Round 18 on trunk:** `git log origin/master --since="$W" -E --grep='\(r18-[0-9]{2}-'` -> 2: r18-01 `703d4f9475`, r18-02 `f60b39ece5`. Open: r18-03 (live, `c-925@sat`), r18-04 (queued, ask ede3ecc2), r18-05 (live, `c-911@sat`), r18-06 (live, `c-889@<box2>`), r18-07 (after r17-05). Their files (r18 plan section 2) appear in no row here, except row 02's `action-header-tags-baseline.txt`, which waits for r18-03 to land (2.1).

### 1.2 Where the candidates came from (brief, Do 2)

| source | read on `ace783782a` | in this round |
|---|---|---|
| r18 section 7 item 1: `channel-send.ts send`, 6 parameters, WUI `WIDE`'s last entry | 8 positional calls in 7 files (F3), 2 of them with the 6th argument; `t/[task_id].vue` is held by a live lane (2.2) | rows 03, 05 |
| r18 section 7 item 2: the 3 `spl-spawn-*` header lines, after c-762 lands | c-762's spawn_place forks row landed: `b6cdbeeca1` (SPL-7555, 2026-12-09T02:32+01:00); `c-762` is in no live row (2.2). The baseline file is r18-03's until it lands | row 02 (wave 2) |
| r18 section 7 item 3: i18n raw text, at most one row | 12 hits in 11 files, and all 12 are codes or names, not words to translate (F1) | row 01 |
| the clean code limits (developer guide 2.2) | Go `longFuncs`, `wideFuncs`: empty. WUI `LONG`: empty; `WIDE`: 1 (`channel-send.ts send`). Bash `LONG`: 1 (`provision-firebase-dns.func.sh`, r18-04's). The 25 files lanes touched most since 2026-12-09T00:00Z (`git log --since --name-only`) hold no listed function. The bash walk misses nothing that matters: outside its roots only 3 functions are over 75 lines, all in vendored spec-kit scripts or a doc. **Python has no line cap:** 25 functions over 75 lines in 20 files (F5) | row 06 |
| the other shrink-only lists | `no-literal-paths-spelled.baseline`: 16 lines in 14 files (F6). `i18n-untranslated-baseline.json`: 64 values over 8 locales, 48 of them in ro, sk, pl (F7). `.shellcheck-warning-baseline.txt` 68, `.gosec-baseline.txt` 4, `.semgrep-baseline.txt` 1: left out (section 7). `action-header-tags-baseline.txt` 7 `[missing]` + 1 `[long-example]`; `no-literal-paths.baseline` 1; `param-required-baseline.txt`, `.tmp-path-baseline.txt`: 0 | rows 07, 08, 09 |
| the rulebook's standing list (4.6 F1, F2) | not built: `spl-round-open.func.sh` does not exist; `spl-spawn-share.func.sh` holds no perf-share read | left out: new behaviour, a feature ask (section 7) |
| r18 section 7 item 4 (r17's security inputs) | for the next security round | left out |

### 1.3 The measured sites

Path prefixes: `wui:` = `csi-spl-wui/`, `orc:` = `csi-spl-orc/`, `iac:` = `csi-spl-iac/`, `utl:` = `csi-spl-utl/`.

| F | site and evidence on `ace783782a` |
|---|---|
| F1 | `cd csi-spl-wui && node src/node/i18n/i18n-gates.mjs raw --list` -> "12 hard-coded strings in 11 files": `/search:` x3 (`SearchPanelHelp.vue` 2, `MessageComposer.vue` 1), `SPOOL_TENANT_ROOT_KEY` (`CheckoutKeyReveal.vue`), `YYYY-MM-DD HH:MM` (`DeadlinePicker.vue`), `spool-hub` x3 (`LogoDialog.vue`, `blog.vue`, `public-calendar.vue`), `Csitea` (`PoweredBy.vue`), `strategy.md` (`goals/[id].vue`), `#lobby` (`lobby.vue`), `release-train` (`login.vue`). Each is a command, an env var name, a format, or a product, file, channel or branch name: none is in `i18n/i18n-keep-english.json` `values` (0 of 8 distinct), and Gate B (`rawTextHits`, `wui:src/node/i18n/i18n-gates.mjs:132`) has no allow-list at all, so the only way down today is a translation key whose every locale value equals the English. |
| F2 | `iac:src/bash/tests/action-header-tags-baseline.txt` `[missing]` lists `orc:src/bash/run/spl-spawn-enqueue.func.sh`, `spl-spawn-group-put.func.sh`, `spl-spawn-placed.func.sh` (and r18-03's 4). 13 test files name the 3 actions or their files: `git grep -lE 'spl-spawn-(enqueue\|group-put\|placed)\.func\|do_spl_spawn_(enqueue\|group_put\|placed)' -- '*tests/*' \| wc -l` -> 14, which is 13 `.tst.sh` plus `action-header-tags-baseline.txt`, not a test (v0.1 said 15; the panel's W4). |
| F3 | `wui:src/stores/channel-send.ts:82` `send(text, parentTaskId?, files?, channelId?, isParent?, dmPeer?)`, 6 parameters (`WIDE` in `wui:tests/unit/cleancode.test.mjs:47-49`, cap 5). `wui:src/stores/channel.ts:565-582` (`lazySendSteps`) passes `...a: Parameters<SendSteps['send']>` and reads `a` by position. Callers (`grep -rnE '\b(channel\|store)\.send\(' csi-spl-wui/src`, then each read): `components/NewTopicDialog.vue:50`, `components/PollForm.vue:183`, `composables/useDmLineTarget.ts:72`, `pages/tag/[slug].vue:242`, `pages/lobby.vue:268,284`, `pages/channel/[name].vue:166`, `pages/t/[task_id].vue:172` = **8 calls in 7 files**. `lobby.vue:289` is `useLiveFeed`'s `send`, another store, out of scope. Internally the live path already takes one object (`LiveSendArgs`, `channel-send.ts:143`). **The 6th argument (`dmPeer`) has 2 callers:** `PollForm.vue:183` and `t/[task_id].vue:172-179` (`git grep -n dmPeer -- csi-spl-wui/src`, then each read); the other 6 calls pass at most 5. **The tests keep the positional form:** `git grep -lE '\b(store\|channel)\.send\(' -- 'csi-spl-wui/tests/*' \| wc -l` -> 13 files, and the panel counts 47 files / 80 call sites with any receiver name (W1); none passes a 6th argument. `wui:tests/unit/pane-send-lost.test.mjs:131` asserts `/await channel\.send\(/` on `t/[task_id].vue`. So the positional `send` stays at 5 parameters; only the 6th goes, into an object form. |
| F5 | `git ls-files '*.py'` minus `tests/`, `.specify/` and `csi-spl-doc/`: **118 files, 1165 functions, 25 over 75 lines in 20 files** (`ast` walk, `end_lineno - lineno + 1`). Largest: `orc:src/bash/scripts/m3-e2e.py run` 713, `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spec-import-issues.py reconcile` 173, `agent-identity.py cmd_restore_plan` 169. Developer guide 2.2.1 caps Go, TS / Vue and Bash at 75; no gate reads a `.py` file's function lengths (`grep -rlE 'cleancode\|MAX_LINES' --include='*.sh' --include='*.py' csi-spl-*/src` -> no Python line gate among the hits). |
| F6 | `orc:src/bash/tests/no-literal-paths-spelled.baseline`: 14 files, 16 lines (SPL-6092, r77-01's second ratchet; `spl_var_app_subdir`, `orc:lib/bash/funcs/spl-run-paths.func.sh:81`, is the named fix). By tree: utl 5 files / 7 lines (`box-disk-guard-install.func.sh:114,116`, `box-proc-sample.func.sh:303,334`, `scripts/box-disk-inventory.sh:36`, `scripts/disk-crossing-sizes.sh:55`, `scripts/disk-growers.sh:26`); iac 3 / 3 (`gcp-backup-env.func.sh:55`, `gcp-s3-download-all.func.sh:24`, `install-weekly-full-scan-cron.func.sh:48`); orc 6 / 6 (left out, section 7). utl already sources `spl-run-paths` in 3 files (`fleet-logrotate-install.func.sh`, `orphan-process-reap.func.sh`, `scripts/home-review-scratch-sweep.sh`), iac in 1 (`satellite-verify.func.sh`). |
| F7 | `node src/node/i18n/i18n-gates.mjs untranslated` = `i18n/i18n-untranslated-baseline.json`: ro **22**, sk **15**, pl **11**, nl 5, sv 5, et 4, es 1, tr 1, the rest 0. |

## 2. The 8 rows (04 dropped in v0.2)

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r19-01-i18n-raw-text-keeps-codes)` | F1 | `wui:src/node/i18n/i18n-gates.mjs:132-158` (`rawTextHits` / `rawTextScan`), a new `wui:i18n/i18n-raw-text-keep.json`, `wui:i18n/i18n-raw-text-baseline.json`, `wui:tests/unit/i18n-no-raw-text.test.mjs` | Gate B skips a hit whose text is a key of `i18n-raw-text-keep.json` (`{"<text>": "<reason>"}`, every entry with its reason, the `_doc` form of `i18n-keep-english.json`); the 8 texts of F1 go in it; the baseline becomes `{}`. A separate file, so Gate A's `i18n-keep-english.json` (held by a live lane, 2.2) and its counts do not move. **Red control:** a fixture `.vue` with `<code>spool-hub</code>` and `<p>Save the file</p>`: on base both are hits (the first is the red), after only the second; and the real tree with the 8 keep lines removed is back at 12. Test column: `i18n-no-raw-text.test.mjs`, `i18n-untranslated.test.mjs` (run, not edited: unchanged counts). No locale file changes, so no language check is due (the GCT check runs on locale text). **R9** (rulebook 2.9, a gate lane: it changes Gate B): before its first push the lane runs its tests under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset, and says so in the body. | simple_coding | claude | agy | 1 |
| 02 | `refactor(r19-02-orc-spawn-action-headers)` | F2 | `orc:src/bash/run/spl-spawn-enqueue.func.sh`, `spl-spawn-group-put.func.sh`, `spl-spawn-placed.func.sh` (headers), `iac:src/bash/tests/action-header-tags-baseline.txt` | Each header parses with `description=` and `example=` (<= 200 chars); the 3 `[missing]` lines leave, so `[missing]` is empty. **Red control** (r18-03's form): on base, delete the 3 lines -> rc 1, one `FAIL: <file>: no description= or no example= in its parsed header` per file; after the 3 header fixes plus the 3 deleted lines -> rc 0. Test column: `action-header-tags.tst.sh`, `parse-metadata-nofork.tst.sh` and the 13 tests F2's grep names (the lane lists them). No code line changes (`git diff` shows comment lines only; C1). | simple_coding | claude | agy | 2, after r18-03 (`c-925@sat`) **and** `c-161@<box2>` (SPL-7604, it holds `spl-spawn-enqueue.func.sh`) land |
| 03 | `refactor(r19-03-channel-send-accepts-one-object)` | F3 | `wui:src/stores/channel-send.ts:76-138`, `wui:src/stores/channel.ts:565-582`, `wui:src/components/PollForm.vue:183` | The store's `send` also takes one object as its first argument: `send(arg: string \| SendArgs, parentTaskId?, files?, channelId?, isParent?, dmPeer?)`, `SendArgs` = `{ text, parentTaskId?, files?, channelId?, isParent?, dmPeer? }`, normalised once at the top of the mock path, the live path and `lazySendSteps` (which then reads the args by name, not by position). The positional form stays as it is: the tests call it (F3, W1). `PollForm.vue:183`, one of the 2 callers with a 6th argument, passes the object. No parameter is removed here, so `WIDE` is unchanged until row 05. **C2:** behaviour preserved: the same send frame / mock request per call (the unit tests below unchanged and green); a new case sends one object and one positional call with the same values and compares the two frames. Test column (bold: names `channel-send` in its source, `git grep -l channel-send -- csi-spl-wui/tests/unit`, so it reads or imports the file; the lane re-reads each): **`send-failure`**, **`send-fallback-note`**, **`offline-queue`**, **`pane-send-lost`**, `multicast-send`, **`mention-poke`**, `poll-control`, **`composer-files`**, `parent-level`, **`topic-in`**, **`newest-live`**, **`initial-js-winback`**, `i18n-split`, **`cleancode`**, **`omnibox-topic`** (its line 70 matches `task_id: parentTaskId \|\| newId()` on the store source), **`agent-at-box`**, **`composer-kind`**, **`file-preview`** (`tests/unit/*.test.mjs`); `pnpm run typecheck`; the e2e files `WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e` selects (`offline-send-queue`, `dm-reply-topic-to` at least). | simple_coding | claude | agy | 1 |
| 04 | **dropped in v0.2** | F3 | - | Its 4 calls (`tag/[slug].vue:242`, `lobby.vue:268,284`, `channel/[name].vue:166`) pass at most 5 arguments, which the positional `send` keeps (W1's option a), so there is nothing to change. | - | - | - | - |
| 05 | `refactor(r19-05-channel-send-five-params)` | F3 | `wui:src/pages/t/[task_id].vue:172-179`, `wui:src/stores/channel-send.ts:82`, `wui:src/stores/channel.ts:565-582` (the lazy wrapper's type), `wui:tests/unit/cleancode.test.mjs:47-49` | The other 6th-argument call passes 03's object and stays an `await channel.send(` call, so `pane-send-lost.test.mjs:131` still matches; the 6th parameter (`dmPeer`) is deleted from the positional form, which keeps 5 (`dmPeer` only by the object); the `WIDE` line goes, so `WIDE` is empty. The positional `send` is NOT deleted and NOT renamed: 47 test files call it (W1). **Red controls:** `cleancode.test.mjs` with the `WIDE` line deleted on base fails on `channel-send.ts send` (6 > 5), passes after; the panel's control, `node --test tests/unit/multicast-send.test.mjs tests/unit/pane-send-lost.test.mjs`, stays 35/35 after (v0.1's deletion turned it 33/35). Test column: 03's, plus **`pane-send-lost`**, **`topic-page-send`** (both read `t/[task_id].vue`), `multicast-send`, and the `/t/` e2e files the map selects. | simple_coding | claude | agy | 2, after 03 and after the live `t/[task_id].vue` lane (`c-116@sat`, 2.2) lands |
| 06 | `test(r19-06-python-function-line-cap)` | F5 | a new `iac:src/bash/tests/py-cleancode.tst.sh` (run by `run-all-tests.sh`, which globs `*.tst.sh`, so not edited), `iac:src/bash/run/check-pre-push-cross.func.sh:33-41` (one `_PPX_MAP` row, `"py-cleancode.tst.sh *.py"`, so a push that touches only a `.py` outside iac selects the test in the fast pre-push) | The Python twin of `bash-cleancode.tst.sh`: one `python3` `ast` walk over the tracked `*.py` outside `tests/`, `.specify/` and `csi-spl-doc/`; a function over 75 lines fails unless its `LONG` list carries it with a ceiling (its length today), a listed one fails above its ceiling, a stale line prints the NOTE; the list holds the 25 of F5 and may only shrink. **Red controls** (the bash twin's): a fixture 76-line function fails, 75 passes; a listed function at ceiling+1 fails; the walk counts >= 1000 functions or fails (a broken walk is not green). **Selection control:** `CROSS_CHANGED=csi-spl-orc/src/bash/scripts/m3-e2e.py ./run -a do_check_pre_push_cross` prints `py-cleancode.tst.sh` after, nothing for it on base. Test column: the new test; `bash-cleancode.tst.sh` (unchanged, run); `check-pre-push-scope.tst.sh` (the map's guard). **R9** (a gate lane: a new gate and a `_PPX_MAP` row): its tests run under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before its first push. The panel ruled yes on extending 2.2.1's cap to Python (a-270@<box2>, on `8b46ce23c8`). | tests | claude | agy | 1 |
| 07 | `refactor(r19-07-utl-var-dirs-from-run-paths)` | F6 | `utl:src/bash/run/box-disk-guard-install.func.sh:114,116`, `utl:src/bash/run/box-proc-sample.func.sh:303,334`, `utl:src/bash/scripts/box-disk-inventory.sh:36`, `utl:src/bash/scripts/disk-crossing-sizes.sh:55`, `utl:src/bash/scripts/disk-growers.sh:26` (+ their 5 lines of `orc:src/bash/tests/no-literal-paths-spelled.baseline`) | Each default comes from `spl_run_paths` (`SPL_VAR_APP_DIR` via `spl_var_app_subdir`; `SPL_ORG_DIR` for the `/opt/$org/...` sources), sourced the way the 3 utl files of F6 already do; the env override (`DISK_GUARD_VAR`, ...) still wins. **C2:** each default prints the same path on this box before and after (diff in the body); a case with a fake `SPL_VAR_APP_DIR` gets that path. **Red control:** `no-literal-paths.tst.sh` with the 5 lines deleted on base -> rc 1 naming the 5 files, rc 0 after. Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `utl:.../box-disk-guard.tst.sh`, `box-proc-sample.tst.sh`, `disk-crossing-sizes.tst.sh`, `orc:.../check-disk-headroom.tst.sh`. | simple_coding | claude | agy | 1 |
| 08 | `refactor(r19-08-iac-var-dirs-from-run-paths)` | F6 | `iac:src/bash/run/gcp-backup-env.func.sh:55`, `iac:src/bash/run/gcp-s3-download-all.func.sh:24`, `iac:src/bash/run/install-weekly-full-scan-cron.func.sh:48` (+ their 3 baseline lines) | As 07; `satellite-verify.func.sh` is iac's sourcing example. Red control as 07 with these 3 lines. Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `gcp-s3-download-all-mkdir.tst.sh`, `gcp-key-path-no-eval.tst.sh`, `check-weekly-full-scan.tst.sh`, `adhoc-harvest-gcp-actions.tst.sh`, `gcp-project-delete.tst.sh`, `satellite-ansible.tst.sh`. | simple_coding | claude | agy | 2, after 07 (one baseline file) |
| 09 | `refactor(r19-09-translate-ro-sk-pl-leftovers)` | F7 | `wui:i18n/locales/ro.json`, `sk.json`, `pl.json`, `wui:i18n/i18n-untranslated-baseline.json` | The 48 values identical to English in ro (22), sk (15), pl (11) get their translation. A value that is a name or a code stays as it is and is named in the body; no `i18n-keep-english.json` entry is added here (that file is a live lane's, 2.2). Baselines lowered to the measured counts. **Language check** (fleet language rule): `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` on the changed keys, its references folded in, run again on the final text, its report and `Lang-review: gct <run id>` line in the commit. **Red control:** the ratchet: the new files with the old baseline fail the stale-baseline check until lowered. Test column: `i18n-untranslated.test.mjs`, `i18n-parity.test.mjs`, `i18n-plain-messages.test.mjs`, `i18n-split.test.mjs`. | i18n | agy | claude | 2, after the 3 live lanes holding these locale files land (`c-055@sat`, `c-163@sat`, `c-161@<box2>`; 2.2) |

Notes:
- **Re-measure first.** Each lane re-reads its F row on the `origin/master` it starts from and says in its result if a count moved.
- **Subjects** `<type>(r19-NN-<slug>, SPL-<row issue>): ...`. Every row pushes `review/r19-NN` and gets its R7 PASS before master; the line in the commit body is box-free (2.7.4).
- **Docs.** No row edits a doc. 01 and 06 change what a gate counts (the panel approved the one batched edit), and the one doc that names those gates is the developer guide (2.2.1, 3.4), whose blob change asks every coder to confirm it again (its section 7). So both carry `Docs: none (the guide line is folded into the round's one guide edit, plan section 3)`, and the editor lands that one edit, in the guide's Qto doc and its export, after 01 and 06 land. 02, 03, 05, 07, 08: `Docs: none (no behaviour change)`. 09: locale text only.
- **Kinds and the data rule.** No row carries a key, a DSN or personal data; none is `secret`. Row 09 is `i18n`, whose main vendor is agy.

### 2.1 Waves (R1, R16)

- **Wave 1, tonight, 4 rows: 01, 03, 06, 07.** No file shared: 01 is the only Gate B writer, 03 the only store writer, 06 the only new test and the only `_PPX_MAP` writer, 07 the only spelled-baseline writer in wave 1.
- **Wave 2, within 30 minutes of the prerequisite (R16):**
  - **02 after r18-03 (`c-925@sat`) and `c-161@<box2>` (SPL-7604) land**: r18-03 edits `action-header-tags-baseline.txt`, `c-161@<box2>` holds `spl-spawn-enqueue.func.sh`.
  - **05 after 03 and after `c-116@sat`** (the live `t/[task_id].vue` lane): it passes 03's object and edits the same store files.
  - **08 after 07**: both edit `no-literal-paths-spelled.baseline`.
  - **09 after the 3 live locale lanes land** (`c-055@sat`, `c-163@sat`, `c-161@<box2>`; 2.2). If one of them is still open when the rest of the round is served, the holder may move 09 to the next round.
- No row edits `.github/`, a migration, terraform or a cnf.

### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: every file of section 2 (33 paths in v0.1; v0.2's set re-checked, below).

- **Lane map, every machine** (`lane-map.sh --check <the 33 paths> --agent c-187`, 2026-12-09T20:06:24Z): **exit 3**, 9 overlaps, all accounted for:
  - `action-header-tags-baseline.txt`: `c-925@sat` (r18-03). Row 02 waits for it.
  - `i18n-keep-english.json`: `c-055@sat` (SPL-7596, Qto dot renderer). Row 01 uses its own new file instead; row 09 adds nothing to it.
  - `locales/ro.json`, `sk.json`, `pl.json`: `c-055@sat` and `c-163@sat` (spec 185 F3, WUI menu). Row 09 waits for both.
  - `pages/t/[task_id].vue`: `c-116@sat` (drop the topic page's issue chips). Row 05 waits for it.
  - Every other path: no lane lists it.
- **Missed in v0.1, found by the panel from <box2> (W2):** the same `--check` run on <box2> exited 3 with 4 more overlaps, all `c-161@<box2>` (`c-161-c003-spl7604-agy-secret-orch`, SPL-7604, no files recorded in the hub): `spl-spawn-enqueue.func.sh` (row 02) and `locales/pl.json`, `ro.json`, `sk.json` (row 09). Both rows now wait for it too. `c-161@<box2>` is a different lane from `c-161@sat` (SPL-7359, the demo tag editor).
- **v0.2 re-check from sat** (`lane-map.sh --check` on the 15 paths of rows 01, 02, 03, 05, 06, 09, 2026-12-09T21:26:05Z): exit 3, 8 overlaps, the same lanes as above (`c-925@sat`, `c-055@sat`, `c-163@sat`, `c-116@sat`); `c-161@<box2>` does not show from sat (unchecked from here why; the panel's <box2> read stands). `check-pre-push-cross.func.sh` (row 06, new in v0.2) and `PollForm.vue`: no lane lists them.
- **Live lanes** (`do_spl_lane_map --all`, 20:01:11Z): 35 rows; this editor is the only r19 lane. `c-762` (spawn_place forks) is not live; its row `b6cdbeeca1` landed. The other WUI lanes (`c-125@sat`, `c-051@sat`, `c-008` (not in the lane map at 21:2xZ), `c-134@<box2>`, `c-161@sat`, `c-160@sat`) hold none of the paths.
- **Spawn queue** (`do_spl_spawn_queue`, 20:01:21Z, 5 queued; every brief on this box grepped for each path's basename, 20:06:41Z): **1 hit, not an edit**: `c003-r18-04` names `action-header-tags-baseline.txt` in its NOT list. SPL-7606 Batch 1 (`c003-spl7606-batch1`) names none of the paths.
- **Unlanded rows' files** (r18-03..07, r17-03): `spl-ask-*`, `spl-lane-put`, `provision-firebase-dns`, `bash-cleancode.tst.sh`, `spl-file-erase`, `no-literal-paths.baseline`, `blocker_issue.go`, `release_notes.go`, `operator_workspaces.go`, r17-03's store DSN files: none is in a row here. Rows 07 and 08 edit `no-literal-paths-spelled.baseline`, a separate file from r18-05's `no-literal-paths.baseline`; they run `no-literal-paths.tst.sh` without editing it.
- **The holder re-runs `--check` at each placement, from both boxes.**

## 3. Per row: what the lane does

- **r19-01:** the keep file, the skip in Gate B's scan, the fixture case, the empty baseline.
- **r19-02:** header comments only; delete the 3 baseline lines.
- **r19-03:** `SendArgs` as `send`'s first argument in the store and its lazy wrapper; `PollForm.vue` passes it.
- **r19-04:** dropped (v0.2).
- **r19-05:** `t/[task_id].vue` passes the object; delete `send`'s 6th parameter and the `WIDE` line.
- **r19-06:** the new test with its `LONG` list of 25; its `_PPX_MAP` row.
- **r19-07 / r19-08:** derive each default from `spl_run_paths`; delete the baseline lines; the same-path proof in the body.
- **r19-09:** the 48 values, the GCT check, the lowered baselines.
- **Editor, after 01 and 06 land:** one guide edit (2.2.1 names the Python gate; 3.4 names the raw-text keep file), through the guide's Qto doc and `do_spl_doctree_export_md`, and the constitution export (`do_spl_export_constitution_coding_standards`) in the same commit.

## 4. Reviewers (R7)

- `BOX_PICK_KIND=grok ./run -a do_spl_box_pick` (20:06:50Z): `grok weekly 100%` on both boxes. grok takes no seat this round.
- `BOX_PICK_KIND=agy` (same minute): `agy weekly unknown` on both boxes. agy is back on one box only (the planner brief), so every agy seat and the agy author of row 09 are pinned there (`hand-<box>-` slug). Both picks print `pick=hold` now (every box over its overflow mark); the holder re-reads the pick at each placement.
- Rows 01-08 are claude-authored: R7 agy. Row 09 is agy-authored: R7 claude. An agy seat that falls back to a `claude-*` model is accepted on a claude row (2.7.2, SPL-6757).

## 5. Row briefs

Written with v1.0, one per row in the seat dir [refactor-round-19-20261209/](refactor-round-19-20261209/) (`brief-r19-01.md` .. `brief-r19-09.md`, no 04), each carrying its section 2 row and section 3 bullet verbatim (R4), its Files ONLY, its NOT (every other row's files and section 2.2's held files), the red control, Kind, R7 and wave, the round's topic, and `Box: <box2> ONLY` for every agy seat or agy author (section 4; holder msg 74b10b69).

## 6. Counts

- Rows: 8. Wave 1: 4 (01, 03, 06, 07). Wave 2: 4 (02, 05, 08, 09).
- Kinds: `simple_coding` 6, `tests` 1, `i18n` 1. Vendors: claude 7, agy 1. R7: agy 7, claude 1.
- Lists after the round: WUI `WIDE` 1 -> 0; `i18n-raw-text-baseline.json` 12 -> 0; `action-header-tags-baseline.txt` `[missing]` 3 -> 0 (after r18-03's 4); `no-literal-paths-spelled.baseline` 16 lines -> 6; untranslated ro+sk+pl 48 -> what stays named; Python: a cap, 25 listed.

## 7. Left out, measured: input for round 20

1. **The 6 orc files of `no-literal-paths-spelled.baseline`** (`check-ysg-box-deps`, `spl-desk-rebox`, `spl-invite-e2e`, `spl-m3-e2e`, `spl-spool-refresh`, `spl-wd-ensure`, one line each): one row after 08; with 07 and 08 they are over a row's 5 sites.
2. **The 25 Python functions over 75 lines** (F5), once row 06 lands: one row per file, the largest first (`m3-e2e.py run` 713).
3. **Untranslated nl 5, sv 5, et 4, es 1, tr 1** (16): one i18n row with the GCT check.
4. **`.shellcheck-warning-baseline.txt`** (68): SC2034 x23 and SC2154 x20 are mostly variables set by the run framework or a sourcing caller (the file's own triage); the 4 `run.sh` copies (9 warnings each, byte-identical in iac, orc, utl and the repo root, `md5sum` -> one sum) are kept as vendored. SC2088 x4 is display text, not a path. No row until someone reads the 23 SC2034 one by one.
5. **The rulebook's F1 (the placer enforces the 20 % perf floor) and F2 (`do_spl_round_open`)**: new behaviour, not a refactor; for the holder to file as a feature ask.
6. **`.gosec-baseline.txt`** (4 G101 false positives) and **`.semgrep-baseline.txt`** (1 `math/rand` jitter): triaged as deliberate in the files themselves; for the next security round if anyone wants them annotated.

## 8. Changes

- v0.1 (c-187, 2026-12-09T20:2xZ): the first draft, measured on `ace783782a`.
- v0.2 (c-187, 2026-12-09T21:3xZ), the panel's send-back (a-270@<box2> agy FAIL on `8b46ce23c8`; holder c-003@sat msg ece2b52c):
  - W1: the positional `send` stays (47 test files call it; `pane-send-lost.test.mjs:131` reads `await channel.send(`). Option a: `send` takes `string | SendArgs` first; only the 6th parameter goes. Row 03 adds the object form and moves `PollForm.vue`; row 04 is dropped (its calls pass at most 5); row 05 moves `t/[task_id].vue` and drops the 6th parameter, in wave 2.
  - W2: rows 02 and 09 also wait for `c-161@<box2>`; every live id carries `@<box>` (R13).
  - W3: row 06 adds its `_PPX_MAP` row and `check-pre-push-scope.tst.sh`; rows 01 and 06 cite R9.
  - W4: row 03's test column adds `omnibox-topic`, `agent-at-box`, `composer-kind`, `file-preview`, and bolds the files that read the store source; row 05 adds `topic-page-send`; F2's count is 13 tests (the grep prints 14 with the baseline file).
  - Panel rulings: row 06 stays in round 19; one batched developer-guide edit after 01 and 06.
- v1.0 (c-187, 2026-12-09T21:4xZ): the panel's PASS on `86be011a4e` (a-270@<box2>, msg 1a8d7993) and the 8 row briefs; no row changed.

## 9. Consensus

Panel (rulebook 3.2): one cross-vendor seat for this claude plan, agy (grok is out of its week); the holder places it on `review/c001-refactor-round-19-20261209-planner`. No row starts before the seat signs the plan sha **and** its review line passes `do_spl_review_line_check` (rc 0).

| seat | vendor | sha | verdict |
|---|---|---|---|
| a-270@<box2> | agy | `8b46ce23c8` (v0.1) | FAIL: W1-W4, folded in v0.2 |
| a-270@<box2> | agy | `86be011a4e` (v0.2) | **PASS** (msg 1a8d7993; review line check rc 0, 9 of 9; W none) |
