# Refactoring round 20 (2026-12-13) - plan (9 rows: 5 spelled var dirs, 7 long Python functions, the 4 G101 findings, 4 iac SC2034 warnings)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-7864
Topic: 61260ef8-afec-42bd-ab3c-3214234da67c
Discussion: 61260ef8-afec-42bd-ab3c-3214234da67c (t1 #refactoring; the dispatch holder posts there)
Window: W=2026-12-10T21:51:44+02:00

Rules and directives, by pointer:
- [rounds-rulebook.md](rounds-rulebook.md), R1-R16 and sections 3 and 5. The rulebook wins over this plan, except where the planner brief says otherwise (next bullet).
- **Row count.** Rulebook 5.1 aims a refactor round at 2 rows, at most 3. The planner brief (dispatch holder c-003, spawn-share msg 90d24bed: the night starts within 120 min, refactor is 0 of 18 live lanes, under the band) asks for 6 to 10 rows in parallel waves. This round takes **9**. 1.1's hard cap of 10 holds.
- **Perf floor (4.4)** on `539d99c150`: `perf 7 refactor 16 perf-share 30.4% floor-met`, so a refactor round is due.
- **Round 19 is not served:** r19-03 is parked (SPL-7624, branch `wip/c-219-r19-03`), r19-05 waits for it, r19-09 is live (`a-687@<box2>`). Their files are off limits (R3) and no row here duplicates one (2.2).
- Vendors: no mistral row and no mistral review seat (owner t1 b61851fb msg 91bf8278; t1 91992830 msgs 65a45673, 591ca574). Every row is claude-authored; its R7 seat is agy or grok, both live (section 4).
- Rounds need no owner go (1.4). No row mutates GCP, prd or a key.

**Numbering (rulebook 5.3).**
- The last refactor round is r19 ([refactor-round-19-20261209-plan.md](refactor-round-19-20261209-plan.md)); its newest plan commit is `c9a24e0812` (`docs(r19-plan, SPL-7614)`, the round's one guide edit), so W is its commit time.
- An older cycle already used 20: `refactor-round-20-plan.md` exists (6 commits `(r20-`, the newest `781b56c11` of 2026-10-25), all older than W.
- So this round's files carry its open date: plan `refactor-round-20-20261213-plan.md`, retro `refactor-round-20-20261213-retro.md`, seat dir `refactor-round-20-20261213/`. Rows are `r20-<NN>`; the plan commit scope is `docs(r20-plan, SPL-7864)`.

**One sha.** Every count below was read on **`539d99c150`** (`539d99c1509d035a543ce39c7efd218a076fbbed`, `origin/master` at 2026-12-13T17:51Z after a fresh fetch, commit time 2026-12-13T17:27:32+02:00), n=1 per command unless stated. Static reads of the tree; no run against a database or prd. Live state (lane map, queue, vendor quota) carries its own times.

**Editor:** c-689 (claude). **Status: v1.0**, signed by the panel (section 9); the row briefs are in `refactor-round-20-20261213/`.

## 1. Baseline

### 1.1 Window, slug proof, round 19

Read at 2026-12-13T17:51Z:

- **W:** `git log origin/master -1 --format=%cI -E --grep='^docs\(r19-plan'` -> `2026-12-10T21:51:44+02:00` (`c9a24e0812`).
- **Slug proof:** `git log origin/master --since="$W" --oneline -E --grep='\(r20-' | wc -l` -> **0**.
- **Remote heads:** `git ls-remote origin 'refs/heads/review/r20-*' 'refs/heads/wip/*r20*' 'refs/heads/*-r20-*'` -> nothing. Re-read at v1.0 (19:2xZ, panel N1): all 4335 refs of `git ls-remote origin` hold no `r20`. The two names the panel saw, `a-043-c002-r20-agy-r7-reviewer` and `c-170-c002-r20-05-api-split-trim-wui-env`, are **local** branches of the shared clone (`git for-each-ref`), not heads on origin; their tips `0073343c2` and `7491f8e50` are on `origin/master`, both 2026-10-24, before W. Old cycle, no clash (5.3).
- **Old cycle:** `git log origin/master --oneline -E --grep='\(r20-' | wc -l` -> 6, the newest `781b56c11` (2026-10-25), all before W.
- **Round 19 on trunk:** `git log origin/master --since=2026-12-09T04:39:48+02:00 -E --grep='\(r19-[0-9]{2}-'` -> rows 01, 02, 06, 07, 08. Open: 03 (parked), 05 (after 03), 09 (live, `a-687@<box2>`). Their files: r19 plan section 2; none is in a row here.
- **Older open rows:** r17-03 (live, `c-845@<box2>`, store DSN) and r18-04 (`provision-firebase-dns.func.sh`, `bash-cleancode.tst.sh`, not on trunk). Their files are in no row here.

### 1.2 Where the candidates came from (brief, Do 2)

| source | read on `539d99c150` | in this round |
|---|---|---|
| r19 section 7 item 1: the 6 orc files of `no-literal-paths-spelled.baseline` | still 6 lines in 6 files (F1). 5 are a var dir spelled by hand; `check-ysg-box-deps.func.sh:39` is a grep pattern for a user's `/opt/<user>/` path, not a var dir | rows 01, 02; `check-ysg-box-deps` left out (7) |
| r19 section 7 item 2: the 25 Python functions over 75 lines | `bash csi-spl-iac/src/bash/tests/py-cleancode.tst.sh` -> `PASS: all py-cleancode.tst.sh assertions`; `LONG` holds 25 entries in 20 files, unchanged (F2) | rows 03-06 (7 functions in 4 files), 09 |
| r19 section 7 item 3: untranslated nl 5, sv 5, et 4, es 1, tr 1 | `i18n-untranslated-baseline.json` unchanged. That file is r19-09's (live) | left out: r19-09's file (7) |
| r19 section 7 item 4: `.shellcheck-warning-baseline.txt` | 68 lines; SC2034 82 warnings in 23 lines. Read one by one in the 4 iac test files: 3 are vars a sourced function reads, 1 (`naked`) is a guard that is computed and never asserted (F4) | row 08 |
| r19 section 7 item 6: `.gosec-baseline.txt` 4 G101, `.semgrep-baseline.txt` 1 | gosec: 4 lines, 1 each in `internal/auth/idp.go`, `native.go`, `oidc.go`, `internal/wire/wire.go`. The house form for a false positive is on trunk: `cmd/spool/hub.go:584` `// #nosec G101 -- an env-var name, not a secret` (r17-02) (F3). semgrep's 1 is deliberate jitter | row 07; semgrep left out (7) |
| the clean code limits (developer guide 2.2) | Go `longFuncs`, `wideFuncs`: empty. WUI `LONG`: empty; `WIDE`: 1, r19-05's. Bash `LONG`: 1, r18-04's. The files lanes touched most since 2026-12-10 (`git log --since='3 days ago' --name-only`, top 12) are docs, cnf, locale and shard-weight files: no listed function | nothing new beyond F2 |
| the rulebook's standing list (4.6 F1, F2) | not built: `spl-round-open.func.sh` does not exist | left out: new behaviour (7) |

### 1.3 The measured sites

Path prefixes: `orc:` = `csi-spl-orc/`, `iac:` = `csi-spl-iac/`, `api:` = `csi-spl-api/src/go/spool-hub-api/`.

| F | site and evidence on `539d99c150` |
|---|---|
| F1 | `orc:src/bash/tests/no-literal-paths-spelled.baseline`, 6 lines, read by `orc:src/bash/tests/no-literal-paths.tst.sh` (`NLP_SPELLED_RX`, line 37). The tenants dir, 3 files with the same default: `orc:src/bash/run/spl-desk-rebox.func.sh:111`, `spl-invite-e2e.func.sh:118`, `spl-m3-e2e.func.sh:159`, each `${SPL_TENANTS_DIR:-/var/$org/$SPL_ORG_APP/tenants/$ENV}`. Two more: `spl-spool-refresh.func.sh:55` (`SPOOL_SHARED_BIN=/var/${org_app%%-*}/$org_app/spool/bin/spool`, a NOTE text) and `spl-wd-ensure.func.sh:194` (`${WD_CRON_LOG_DIR:-/var/${app%%-*}/$app/wd}`). The named fix, `spl_var_app_subdir` (`orc:lib/bash/funcs/spl-run-paths.func.sh:81`), sets a var to `$SPL_VAR_APP_DIR/<sub>`; r19-07 and r19-08 used it the same way. None of the 5 files sources `spl-run-paths` today (`grep -c spl_run_paths` -> 0 each). |
| F2 | `iac:src/bash/tests/py-cleancode.tst.sh:24-50` `LONG`, 25 entries. A listed function under its ceiling, or gone, prints a NOTE, not a FAIL (lines 112, 114), so a row can shrink a function without editing the list. The 7 functions taken here (`ast` walk, `end_lineno - lineno + 1`): `orc:src/bash/features/spawn-agents/scripts/agent-identity.py` `facts` 479-568 (90), `merge` 631-721 (91), `cmd_restore_plan` 991-1159 (169), `main` 1301-1379 (79); `orc:src/bash/features/spawn-agents/scripts/spool-mirror.py` `post_one` 852-983 (132); `orc:src/bash/scripts/perf-budget.py` `live_report` 356-452 (97); `orc:src/bash/scripts/latency-probe.py` `main` 227-327 (101). Tests that name each file (`git grep -l <basename> -- '*tests/*'`, minus `py-cleancode`): agent-identity 12, spool-mirror 16, perf-budget 6, latency-probe 2. Of perf-budget's 6, one is a comment only (`csi-spl-wui/tests/e2e/topic-list-control.test.mjs:21`, panel N2): row 05's test column lists the 5 that run it. |
| F3 | `.gosec-baseline.txt`: `G101|internal/auth/idp.go|1`, `G101|internal/auth/native.go|1`, `G101|internal/auth/oidc.go|1`, `G101|internal/wire/wire.go|1`; its own triage: "entropy false positives on OAuth/field-name string constants". The candidate constants (`grep`, not gosec): `idp.go:58` `googleTokenURL`, `:70` `GoogleTokenPath`, `:73` `FacebookTokenPath`; `native.go:31-35` the `ErrTok*` error tokens; `oidc.go:114` `linkedinTokenURL`; `wire.go:41` `TToken`, `:272` `TokenFromNotAnnounced`. Which line gosec flags per file is **not measured**: `gosec -severity high -include=G101 ./internal/auth/ ./internal/wire/` ran out of a 300 s budget on this box (17:57Z); the lane reads it with the gate (`cd csi-spl-iac && SEC_GOSEC=1 ./run -a do_sec_gosec`, CI `62_gosec.yml`). A count below its baseline line fails the gate (r5-05), so the annotation and the baseline line go in one commit. |
| F4 | `.shellcheck-warning-baseline.txt` (68 lines, `do_sec_shellcheck`, counts per code and file must equal it). `shellcheck -S warning -i SC2034` (0.10.0) on the 4 iac test lines: `iac:src/bash/tests/check-pre-push.tst.sh:56` `APP_PATH="$T"` and `check-weekly-full-scan.tst.sh:29` `APP_PATH=...` (read by the function each sources next), `satellite-actions.tst.sh:46` `GCP_ACCOUNT=...` inside the `do_gcp_pin_account` stub (read by the action under test), and `workflow-tool-checksums.tst.sh:33` `naked=$(grep -nE 'curl .*releases/download/.*\.(tar\.gz\|tgz)' "$WF" \| wc -l)`: the comment above it says "Guard against a future step that curls a release asset raw", and no line reads `naked` (`grep -n naked` -> line 33 only). So the guard is dead. Today no workflow curls a tarball (`grep -cE` of that pattern on each `.github/workflows/*.yml` -> 0 each), so asserting it is green now. |

## 2. The 9 rows

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r20-01-orc-tenants-dir-from-run-paths)` | F1 | `orc:src/bash/run/spl-desk-rebox.func.sh:111`, `orc:src/bash/run/spl-invite-e2e.func.sh:118`, `orc:src/bash/run/spl-m3-e2e.func.sh:159`, `orc:src/bash/tests/no-literal-paths-spelled.baseline` (its 3 lines) | The tenants dir default comes from `spl_var_app_subdir <var> "tenants/$ENV"` (sourced the way r19-07's utl files do); `SPL_TENANTS_DIR` still wins; with no derivable dir the action says so as it does today for a missing dir. **C2:** each default prints the same path on this box before and after (diff in the body); a case with a fake `SPL_VAR_APP_DIR` gets that path. **Red control:** `no-literal-paths.tst.sh` with the 3 lines deleted on base -> rc 1 naming the 3 files; rc 0 after. Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `desk-rebox.tst.sh`, `desk-rebox-pg.tst.sh`, `desk-cron-trunk.tst.sh`, `desk-up-all.tst.sh`, `enc-dirs-untouched.tst.sh`, `invite-e2e.tst.sh`, `m3-e2e-none.tst.sh`, `m3-e2e-prd.tst.sh` (`orc:src/bash/tests/`). | simple_coding | claude | grok | 1 |
| 02 | `refactor(r20-02-orc-spool-bin-and-wd-log-from-run-paths)` | F1 | `orc:src/bash/run/spl-spool-refresh.func.sh:55`, `orc:src/bash/run/spl-wd-ensure.func.sh:194`, `orc:src/bash/tests/no-literal-paths-spelled.baseline` (its 2 lines) | As 01: the NOTE's `SPOOL_SHARED_BIN` path and the `WD_CRON_LOG_DIR` default come from `spl_var_app_subdir`; the env var still wins. **C2** as 01. **Red control** as 01 with these 2 lines. The baseline is then 1 line (`check-ysg-box-deps`, 7). Test column: `no-literal-paths.tst.sh`, `spl-run-paths.tst.sh`, `spl-spool-refresh.tst.sh`, `spl-spool-refresh-shared.tst.sh`, `spl-box-update.tst.sh`, `wd-ensure.tst.sh`, `wd-multi-daemon.tst.sh`, `wd-peer-restart.tst.sh`, `boot-cron-gate.tst.sh`. | simple_coding | claude | agy | 2, after 01 (one baseline file) |
| 03 | `refactor(r20-03-agent-identity-py-under-75)` | F2 | `orc:src/bash/features/spawn-agents/scripts/agent-identity.py:479-568` (`facts`), `:631-721` (`merge`), `:991-1159` (`cmd_restore_plan`), `:1301-1379` (`main`) | Each of the 4 is split into named helpers of at most 75 lines; no behaviour change. `py-cleancode.tst.sh` is not edited here (its 4 lines then print the NOTE; row 09 deletes them). **Red control:** `py-cleancode.tst.sh` with the 4 lines deleted (a local copy, not committed) fails on base, 4 FAILs; passes after. **C2:** the 12 tests below unchanged and green. Test column: `test-agent-id.sh`, `test-agent-id-reap.sh`, `test-agent-id-reap-corrupt-registry.sh`, `test-agent-id-retire.sh`, `test-agent-id-retire-partial.sh`, `test-agent-id-retire-worktree.sh`, `test-agent-identity-resolve.sh`, `test-agent-identity-restore.sh`, `test-agent-identity-restore-grok.sh`, `test-agent-name-shape.sh` (`orc:src/bash/features/spawn-agents/tests/`), `orc:src/bash/tests/agent-mcp.tst.sh`, `spl-work-windows.tst.sh`; `py-cleancode.tst.sh`. | simple_coding | claude | agy | 1 |
| 04 | `refactor(r20-04-spool-mirror-post-one-under-75)` | F2 | `orc:src/bash/features/spawn-agents/scripts/spool-mirror.py:852-983` (`post_one`) | As 03 for one function. **Red control** as 03 with its 1 line. Test column: the 16 files `git grep -l spool-mirror.py -- '*tests/*'` names, minus `py-cleancode` (all 16 listed in `brief-r20-04.md`, panel N3; `test-spool-mirror.sh`, `test-spool-discussion-mirror.sh`, `test-agent-mirror-check.sh`, `desk-mirror-actions.tst.sh` among them); `py-cleancode.tst.sh`. | simple_coding | claude | grok | 1 |
| 05 | `refactor(r20-05-perf-budget-live-report-under-75)` | F2 | `orc:src/bash/scripts/perf-budget.py:356-452` (`live_report`) | As 03. Test column: `orc:src/bash/tests/perf-budget.tst.sh`, `spl-review-line-check.tst.sh`, `iac:src/bash/tests/check-pre-push-e2e.tst.sh`, `check-pre-push-e2e-baseline.tst.sh`, `ci-build-once.tst.sh`; `py-cleancode.tst.sh`. | simple_coding | claude | agy | 1 |
| 06 | `refactor(r20-06-latency-probe-main-under-75)` | F2 | `orc:src/bash/scripts/latency-probe.py:227-327` (`main`) | As 03. Test column: `orc:src/bash/tests/latency-probe.tst.sh`, `chat-latency-budget.tst.sh`; `py-cleancode.tst.sh`. The probe's live mode is not run (prd); its fixture mode is what the two tests run. | simple_coding | claude | grok | 1 |
| 07 | `refactor(r20-07-gosec-g101-false-positives-annotated)` | F3 | `api:internal/auth/idp.go`, `api:internal/auth/native.go`, `api:internal/auth/oidc.go`, `api:internal/wire/wire.go` (the 1 flagged line each, read with the gate), `.gosec-baseline.txt` | Each flagged constant gets `// #nosec G101 -- <why it is no credential>`, the r17-02 form; the 4 lines leave the baseline and its triage comment says none is left. No code line changes (C1: `git diff` shows comments and the baseline only). **Red control:** on base, delete one baseline line -> `do_sec_gosec` fails naming that file; after, the empty baseline passes; and an annotation removed after -> fails again. Test column: `cd csi-spl-iac && SEC_GOSEC=1 ./run -a do_sec_gosec` (the lane names its gosec version), `go build ./...`, `go vet ./internal/auth/ ./internal/wire/`, `go test ./internal/auth/ ./internal/wire/`. Budget a slow first gosec run on a cold Go build cache: the planner's ran out of 300 s (panel N5). | simple_coding | claude | agy | 1 |
| 08 | `test(r20-08-iac-tests-sc2034-and-dead-curl-guard)` | F4 | `iac:src/bash/tests/workflow-tool-checksums.tst.sh:33`, `iac:src/bash/tests/check-pre-push.tst.sh:56`, `iac:src/bash/tests/check-weekly-full-scan.tst.sh:29`, `iac:src/bash/tests/satellite-actions.tst.sh:46`, `.shellcheck-warning-baseline.txt` (their 4 lines) | `workflow-tool-checksums.tst.sh` asserts `naked` is 0 (PASS/FAIL like its other checks). The 3 others keep their assignment with a `# shellcheck disable=SC2034  # read by the sourced <function>` line above it. The 4 lines leave the baseline (68 -> 64). **Red control:** a copy of the workflow with one raw `curl ... releases/download/x.tar.gz` line -> the test FAILs on the new assert (on base it passes: the dead guard); the real workflow -> PASS. And `do_sec_shellcheck` on base with the 4 lines deleted -> fails naming the 4 files; after -> passes. Test column: the 4 tests themselves, `cd csi-spl-iac && SEC_SHELLCHECK=1 ./run -a do_sec_shellcheck`, `./run -a do_check_pre_push_lint`. **R9** (a gate lane: it changes a test's assertion and a scanner baseline): its tests run under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before its first push. | tests | claude | grok | 1 |
| 09 | `test(r20-09-py-long-list-shrinks)` | F2 | `iac:src/bash/tests/py-cleancode.tst.sh:24-50` | Deletes the `LONG` lines rows 03-06 made stale (7 if all four land; the NOTE lines name them), so the list is 25 -> 18. **Red control:** the stale-line NOTE count: 7 before, 0 after; and each deleted line's function at 76 lines in a fixture copy fails. Test column: `py-cleancode.tst.sh`, `bash-cleancode.tst.sh` (run, unchanged). | tests | claude | agy | 2, after 03, 04, 05, 06 land (a row still open then: its lines stay for the next round) |

Notes:
- **Re-measure first.** Each lane re-reads its F row on the `origin/master` it starts from and says in its result if a count moved.
- **Subjects** `<type>(r20-NN-<slug>, SPL-<row issue>): ...`. Every row pushes `review/r20-NN` and gets its R7 PASS before master; the line in the commit body is box-free (2.7.4). Before it asks, the lane runs `do_spl_review_ready` and puts its `self-check:` line in the ready result (2.7.4).
- **Docs.** No row changes a documented behaviour: 01, 02 change where a default comes from, not the default; 03-06 and 09 split code and shrink a list; 07 adds comments; 08 makes a test check what its comment says. Each carries `Docs: none (<why>)`.
- **Kinds and the data rule.** No row carries a key, a DSN or personal data; none is `secret`. Row 07 touches auth code but only comments on constants that are no credential.

### 2.1 Waves (R1, R16)

- **Wave 1, tonight, 7 rows: 01, 03, 04, 05, 06, 07, 08.** No file shared: 01 is the only spelled-baseline writer, 03-06 each own one `.py` file, 07 the only Go and gosec-baseline writer, 08 the only shellcheck-baseline writer. None of 03-06 edits `py-cleancode.tst.sh`.
- **Wave 2, within 30 minutes of the prerequisite (R16):**
  - **02 after 01**: both edit `no-literal-paths-spelled.baseline`.
  - **09 after 03, 04, 05 and 06**: it deletes their `LONG` lines.
- No row edits `.github/`, a migration, terraform, a cnf or a locale file.

### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: every edited file of section 2 plus this plan (22 paths).

- **Lane map, every machine** (`lane-map.sh --check <paths> --agent c-689`):
  - 17:55:13Z, first set (with `orc:src/bash/scripts/spec-import-issues.py`): **exit 3**, `spec-import-issues.py owned by c-296@<box2>` (changed in its worktree). That candidate (`reconcile` 173, `main` 111) is dropped (7).
  - 17:57:02Z, the final 22 paths: **exit 4**, "no live lane lists" any of them, but 19 live lanes record no files.
- **The 19 unknown lanes, read directly** (17:58Z): each worktree's `git diff --name-only origin/master...HEAD` and `git diff --name-only HEAD` on both boxes (the other box over ssh with `-c safe.directory=*`, this one locally). **181 worktrees here and 116 there scanned for the 22 paths: 4 hits, none live:**
  - `c-273@sat` `no-literal-paths-spelled.baseline`: r19-08's worktree, its row landed (`0259328cb`).
  - `a-473@<box2>` `api:internal/wire/wire.go`: SPL-7647's 3 commits, all on trunk under the same subjects (`91c792806`, `dd50601f6`, `539d99c15`).
  - `c-367-rv@<box2>` `perf-budget.py` (last commit 2026-11-04), `CLE-77855@<box2>` `check-weekly-full-scan.tst.sh` (2026-10-01): old worktrees kept for the sweep, not live.
  - My first read of the other box came back empty for every lane: git refused each worktree (`detected dubious ownership`) and the errors were dropped. Re-read with `safe.directory`, as above.
- **Live lanes** (`do_spl_lane_map --all`, 17:52:16Z): 41 rows; this editor is the only r20 lane. The auth / hub lanes (`c-714@sat` SPL-7854, `c-580@sat` SPL-7841, `c-599@sat` SPL-7851, `c-068@sat`, `c-541@sat`, `c-548@sat`, `c-840@sat`) change none of row 07's 4 Go files.
- **Spawn queue** (`do_spl_spawn_queue`, 17:55:22Z): 17 queued, 1 placing; no r19 or refactor row among them. Every brief under `spawn-remote/briefs/` of the last 3 days (107) grepped for each path's basename (17:56Z): **1 hit, not an edit**: r19-09's brief names `no-literal-paths-spelled.baseline` and `py-cleancode.tst.sh` in its NOT list.
- **Re-checked at v1.0** on `origin/master` `eb0d333848` (fetched 19:21Z): `git diff --stat 539d99c150 eb0d333848 -- <the 21 row files>` -> empty, so every F count stands. `lane-map.sh --check` (19:22:47Z): **exit 4** again, no live lane lists a path, 16 record no files. Those 16 read directly (19:23Z): 15 on sat, each worktree's diff (1 to 35 files, so git read them) holds **0** of the 22 paths; `c-049@<box2>` has no csi-spl worktree (another repo). `do_spl_spawn_queue` (19:22Z): 19 queued, 0 placing, no r19, r20 or refactor row.
- **The holder re-runs `--check` at each placement, from both boxes.**

## 3. Per row: what the lane does

- **r20-01:** `spl_var_app_subdir` for the tenants dir in 3 actions; delete their 3 baseline lines; the same-path proof in the body.
- **r20-02:** the same for the spool bin NOTE and the wd log dir; delete 2 lines.
- **r20-03 .. r20-06:** split the named functions; leave `py-cleancode.tst.sh` alone; the red control on a local copy of the list.
- **r20-07:** read the 4 flagged lines with the gate; annotate each with its reason; empty the baseline.
- **r20-08:** assert `naked`; 3 disable lines with their reason; delete 4 baseline lines.
- **r20-09:** delete the stale `LONG` lines.

## 4. Reviewers (R7)

- `BOX_PICK_KIND=agy ./run -a do_spl_box_pick` (17:55:59Z): `agy weekly unknown` on both boxes, `pick=<box2>` (sat at its lane cap and its disk mark). An agy lane is live on <box2> now (`a-687@<box2>`, r19-09).
- `BOX_PICK_KIND=grok` (same minute): `grok weekly 32%` (sat), `33%` (<box2>), `pick=<box2>`. Two grok R7 seats are live on <box2> now (`g-666`, `g-682`).
- Every row is claude-authored, so every R7 seat is cross-vendor: agy on 02, 03, 05, 07, 09; grok on 01, 04, 06, 08. An agy seat that falls back to a `claude-*` model is accepted on a claude row (2.7.2, SPL-6757). The holder re-reads both picks at each placement.

## 5. Row briefs

Written with v1.0, one per row in the seat dir `refactor-round-20-20261213/` (`brief-r20-01.md` .. `brief-r20-09.md`), each carrying its section 2 row and section 3 bullet verbatim (R4), its Files ONLY, its NOT (every other row's files, r19-03/05/09's, r18-04's and r17-03's), the red control, Kind, R7 and wave, and the round's topic.

## 6. Counts

- Rows: 9. Wave 1: 7 (01, 03, 04, 05, 06, 07, 08). Wave 2: 2 (02, 09).
- Kinds: `simple_coding` 7, `tests` 2. Vendors: claude 9. R7: agy 5, grok 4.
- Lists after the round: `no-literal-paths-spelled.baseline` 6 -> 1; Python `LONG` 25 -> 18; `.gosec-baseline.txt` 4 -> 0; `.shellcheck-warning-baseline.txt` 68 -> 64 lines.

## 7. Left out, measured: input for round 21

1. **`check-ysg-box-deps.func.sh:39`**, the last spelled line: `${YSG_BOX_DEPS_PATTERN:-ysg-box(-[a-z]+)?/|/opt/$box_user/}` is a pattern that finds a user's path, not a var dir. Its fix is a keep form in `no-literal-paths.tst.sh` (a pattern is not a path), not `spl_var_app_subdir`.
2. **The other 18 Python functions** once 09 lands: `m3-e2e.py run` 713 needs its own decomposition plan (one sub-step per row); `spec-import-issues.py` (`reconcile` 173, `main` 111) after `c-296@<box2>` lands; then `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spool-mcp-probe.py main` 154, `vendor-terms-check.py main` 151.
3. **Untranslated nl 5, sv 5, et 4, es 1, tr 1** (16): one i18n row with the GCT check, after r19-09 lands (it holds `i18n-untranslated-baseline.json`).
4. **The other SC2034 lines** (78 warnings in 19 lines), mostly the spawn and restore launchers (6-8 each, `restore-*.sh`, `spawn-*.sh`) and `orc:src/bash/run/spl-spec-import-issues.func.sh:347-351` (4, subshell vars read by `do_spl_issue_list`). The launchers are fleet-critical; one launcher per row, each read line by line.
5. **The rulebook's F1 and F2**: new behaviour, not a refactor; for the holder to file as a feature ask.
6. **`.semgrep-baseline.txt`** (1 `math/rand` jitter in `hubclient/backoff.go`): deliberate, triaged in the file; for the next security round if anyone wants it annotated.

## 8. Changes

- v0.1 (c-689, 2026-12-13T18:0xZ): the first draft, measured on `539d99c150`.
- v1.0 (c-689, 2026-12-13T19:3xZ): the panel's PASS on `aa8f369c62` (a-729@<box2> agy, W0) and the 9 row briefs; no row changed. Its notes:
  - N1: the two r20 names it saw are local branches, not origin heads (1.1); both pre-W.
  - N2: perf-budget's 6th test match is a comment (F2).
  - N3: row 04's 16 tests are listed in its brief.
  - N4: the review branch's head after `aa8f369c62` was `acac13e0f`, the 18:51Z rotation's `editor-state.md` only; the plan text the panel signed is `aa8f369c62`'s.
  - N5: row 07 budgets a slow cold-cache gosec run.
  - R3 re-checked on `eb0d333848` (2.2).

## 9. Consensus

Panel (rulebook 3.2): one cross-vendor seat for this claude plan, agy; the holder places it on `review/c003-refactor-round-20-20261213-planner`. No row starts before the seat signs the plan sha **and** its review line passes `do_spl_review_line_check` (rc 0).

| seat | vendor | sha | verdict |
|---|---|---|---|
| a-729@<box2> | agy | `aa8f369c62` (v0.1) | **PASS**, W0, N1-N5 folded in v1.0 (msgs 4006df5a, c9c56c6e; review line check rc 0, 4 of 4) |

The review line, as the seat sent it:

```text
review: a-729@<box2> agy PASS aa8f369c62ea8945dc7aec0ca6e928b1701d7bfd ran: bash csi-spl-iac/src/bash/tests/py-cleancode.tst.sh ; bash csi-spl-orc/src/bash/tests/no-literal-paths.tst.sh ; ./run -a do_check_dist_hygiene ; bash <checkout>/csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh | read: py-cleancode PASS rc 0; no-literal-paths red control rc 1 then rc 0; do_check_dist_hygiene clean rc 0; lane-map wave-1 rc 4 (16 unknown), spec-import-issues rc 3 (c-296@<box2>); perf floor 7/23 30.4% floor-met
```

`do_spl_review_line_check` on that line, run by the editor at 19:22Z: rc 0, `OK 4 of 4 named in ran: are commands in` the seat's transcript (20 commands read). The box, the checkout path and the transcript path are replaced by placeholders here (public repo).
