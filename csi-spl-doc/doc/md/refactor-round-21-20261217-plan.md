# Refactoring round 21 (2026-12-17) - plan (3 rows: 3 long Python files; held until the perf floor is met; 4 more measured rows for the next refactor round; 6 carried r20 rows)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-8371
Discussion: round 21's, opened by the dispatch holder (not yet named to this seat); round 20's was 61260ef8-afec-42bd-ab3c-3214234da67c
Window: W=2026-12-16T07:39:50+01:00

Rules and directives, by pointer:
- [rounds-rulebook.md](rounds-rulebook.md), R1-R16 and sections 3 and 5. The rulebook wins over this plan, except where the planner brief says otherwise (next bullet).
- **Row count (rulebook 5.1, owner poll 73ec6b7a A): 3.** v0.1 and v0.2 took 7 on the planner brief's "4 to 8" and the holder's ruling 4 (c427a1c8). Panel W2 (c-357): no owner message lifts 5.1, and the brief and the class bands are dispatcher text. The holder agreed (msg 7e372458 withdrew its ruling 4, the row count, with ruling 2, the floor; ruling 1, fresh claude seats, stands; msg 2a5055b2) and cut the round to **01, 03, 04**; 02, 05, 06 and 07 are the next refactor round's first rows (7.1).
- **Perf floor (4.4, owner HUM-10 msg 98dedfc4, poll 81980f01): r21 WAITS.** On full history (`git rev-parse --is-shallow-repository` -> `false`, read at 2026-12-18T02:12Z) the 4.4 command prints `perf 2 refactor 22 perf-share 8.3% under-20` on `d1ac08f978` and `perf 2 refactor 23 perf-share 8.0% under-20` on `f35c1bcb63` (origin/master). The two perf rows are p24-02 (`0604525f7`, 2026-12-04T05:26Z) and p25-01. (The window is `--since='14 days ago'` from the time of the run, not from the sha.) **Correction:** v0.1-v1.0 quoted `perf 1 ...` (4.3%, 4.2%), and v1.0 replaced the first panel's 8.3% with 4.3% on the second panel's W1. Both lower numbers came from a shallow clone on this box (boundary `18255ffc7`, 2026-12-04T15:13Z, c-001 msg e6581563): it cut p24-02 out of the window, and `--is-ancestor 0604525f7 origin/master` printed rc 1 there. The first panel's 8.3% was right. By 4.4 and the 1.4 exception, refactor round N+1 waits while the share is under 20%. Holder ruling (msg 7e372458, which withdraws ruling 2 of c427a1c8): **no r21 row is placed until the 4.4 count prints `floor-met`**; the holder requests the perf round's planner now. This plan is signed ahead so the rows are ready when the floor is met; each lane re-measures (2, notes).
- **Carried rows** from round 20 are recorded, not re-planned (section 1.3).
- Vendors: no mistral row and no mistral review seat (owner t1 b61851fb msg 91bf8278; t1 91992830 msgs 65a45673, 591ca574). Every row is claude-authored. Neither cross-vendor R7 pool is live tonight, so each R7 seat is the owner's fallback, a fresh claude seat (section 4).
- Rounds need no owner go (1.4). No row mutates GCP, prd or a key.

**Numbering (rulebook 5.3).**
- The last refactor round is r20 ([refactor-round-20-20261213-plan.md](refactor-round-20-20261213-plan.md)); its newest plan commit is `173baa2e0` (`docs(r20-plan, SPL-7864)`, its close record and retro), so W is that commit's time.
- An older cycle already used 21: `refactor-round-21-plan.md` and `refactor-round-21-retro.md` exist, with no `(r21-` commit on trunk at all (below).
- So this round's files carry its open date: plan `refactor-round-21-20261217-plan.md`, retro `refactor-round-21-20261217-retro.md`, seat dir `refactor-round-21-20261217/`. Rows are `r21-<NN>`; the plan commit scope is `docs(r21-plan, SPL-8371)`.

**One sha.** Every count below was read on **`db38fc6771`** (`db38fc6771a8cbe2f37699340de380e24821dd76`, `origin/master` at 2026-12-18T01:05Z after a fresh fetch, commit time 2026-12-18T01:43:05+01:00), n=1 per command unless stated. Static reads of the tree; no run against a database or prd. Live state (lane map, queue, vendor quota) carries its own times.

**Editor:** c-325 (claude). **Status: v1.0**, signed by the panel (section 9) on v0.3.1; the row briefs are in `refactor-round-21-20261217/`. **No row starts before the 4.4 count prints `floor-met`** (holder ruling, msg 7e372458). The row briefs come with v1.0, after the panel signs.

## 1. Baseline

### 1.1 Window and slug proof

Read at 2026-12-18T01:05Z:

- **W:** `git log origin/master -1 --format=%cI -E --grep='^docs\(r20-plan'` -> `2026-12-16T07:39:50+01:00` (`173baa2e0`).
- **Slug proof:** `git log origin/master --since="$W" --oneline -E --grep='\(r21-' | wc -l` -> **0**.
- **Remote heads:** `git ls-remote origin 'refs/heads/review/r21-*' 'refs/heads/wip/*r21*' 'refs/heads/*-r21-*'` -> nothing.
- **Old cycle:** `git log origin/master --oneline -E --grep='\(r21-' | wc -l` -> **6** on full history (2026-12-18T02:1xZ), the newest `8db6820ab6` (2026-10-25), all before W: the old `refactor-round-21-plan.md` cycle used the same ids, so every read of this round uses W (5.3). v1.0 said 0 and "no window is needed": a shallow-clone artefact (boundary 2026-12-04, header). The slug proof above stands (0 since W).

### 1.2 Where the candidates came from (brief, Do 3)

| source | read on `db38fc6771` | in this round |
|---|---|---|
| r20 retro 6.1: the 6 carried rows | 04, 05, 06 landed since the retro; 08 and 09 are live lanes | 1.3, not re-planned |
| r20 retro 6.3 / plan 7.1: `check-ysg-box-deps.func.sh:39`, the last spelled line | still the 1 line of `no-literal-paths-spelled.baseline` (F2) | 7.1 row 05 |
| r20 retro 6.3 / plan 7.2: the other long Python functions | `py-cleancode.tst.sh` -> PASS with 7 `NOTE LONG ... delete its line` (r20-09's, live). 18 functions over 75 lines remain in 16 files (F1; panel N1: v0.2 said 15) | rows 01, 03, 04 (4 functions in 3 files); 7.1 rows 02, 07 |
| r20 retro 6.3 / plan 7.4: the other SC2034 lines | `.shellcheck-warning-baseline.txt` 68 data lines; SC2034 82 warnings in 24 lines, 4 of them r20-08's. 4 files hold 9 warnings; 8 are a var a caller or a callee reads, 1 (`SMH_WHERE`) is read by a test only (F3, panel W1) | 7.1 row 06 |
| r20 plan 7.3: untranslated nl 5, sv 5, et 4, es 1, tr 1 | not re-read: r19-09 is still not on trunk (`git log origin/master -E --grep='\(r19-09-'` -> 0), and it holds `i18n-untranslated-baseline.json` | left out (7) |
| r20 retro 6.2: r20-07 line check on a-019's box | not a row: a check, for the holder | 7 |
| r20 retro 6.3: rulebook F1, F2; semgrep `math/rand` | new behaviour / a deliberate line | left out (7) |
| the clean code limits (developer guide 2.2), in the files lanes touched most | `git log origin/master --since='3 days ago' --name-only --format= \| grep -v '\.md$' \| sort \| uniq -c \| sort -rn \| head -15`: 3 cnf files (35-38 commits), then `spl-spawn-place.func.sh` 14, `lane-rebase-tick.sh` 14, `test-lane-rebase-tick.sh` 14, `check-pre-push.func.sh` 13, `spl-review-go.func.sh` 12. Bash `LONG` holds 1 entry (`provision-firebase-dns.func.sh`, r18-04's); WUI `LONG` 0, `WIDE` 1 (`channel-send.ts send`, r19-05's); Go `longFuncs` and `wideFuncs` empty. So no hot file holds a listed or a new long function | nothing new |
| the rulebook's standing list | 4.6 F1, F2 unbuilt (`ls csi-spl-orc/src/bash/run/spl-round-open.func.sh` -> none) | left out: new behaviour (7) |

### 1.3 Carried from round 20 (recorded, not re-planned)

R6 since round 20's plan: `git log origin/master --since=2026-12-13 --format='%h %cI %s' | grep -E '\(r20-0'` -> 7 commits.

| row | issue | state at 01:05Z | evidence |
|---|---|---|---|
| r20-02 | SPL-8095 | **landed** | `0b6dca840` (2026-12-17T05:29Z) |
| r20-04 | SPL-7874 | **landed** | `cff4011f7` (2026-12-17T22:26Z) |
| r20-05 | SPL-7876 | **landed** | `7dbd3d113` (2026-12-17T23:10Z) |
| r20-06 | SPL-7878 | **landed** | `a92f8579b` (2026-12-17T23:00Z) |
| r20-08 | SPL-7881 | live: `c-314` (takeover, branch `c-314-c003-takeover-r20-08-r21`); its worktree changes `.shellcheck-warning-baseline.txt` | lane map 01:05:46Z; worktree diff 01:07Z |
| r20-09 | SPL-8369 | **landed** after v0.3: `8a73e72f88` (2026-12-18T01:35Z), "test(r20-09-py-long-list-shrinks, SPL-8369)", the 7 stale `LONG` lines gone (holder msg 218ef055) | `git merge-base --is-ancestor 8a73e72f88 origin/master` -> rc 0; `LONG` 18 entries; `py-cleancode.tst.sh` -> `PASS: all`, no stale NOTE (its 2 NOTE lines are its own controls) |

Their files are off limits to this round's rows (R1, R3). r20-09 has landed; 7.1's rows 06 and 07 waited on r20-08 and r20-09 (7.1).

### 1.4 The measured sites

Path prefixes: `orc:` = `csi-spl-orc/`, `iac:` = `csi-spl-iac/`.

| F | site and evidence on `db38fc6771` |
|---|---|
| F1 | The 18 Python functions over 75 lines (an `ast` walk of every tracked `*.py` outside `tests/`, `.specify/`, `csi-spl-doc/`; `end_lineno - lineno + 1`, as `py-cleancode.tst.sh` measures). Taken here, each with a test that runs it (`git grep -l <basename> -- '*tests/*'`, minus `py-cleancode` and `orc-shard-weights.txt`): `orc:src/bash/scripts/spec-import-issues.py` `reconcile` 820-992 (173) and `main` 1262-1372 (111), tests `spec-import-issues.tst.sh` (821 lines, runs the script, `PY=` line 8), `spec-tasks-reconcile.tst.sh`; `orc:src/bash/scripts/issue-epic-close-probe.py` `main` 66-185 (120), test `spl-issue-epic-close-probe.tst.sh` (runs `python3 "$SCRIPT"` against a fake hub, lines 98, 110); `iac:src/bash/scripts/sa-usage-report.py` `main` 95-191 (97), test `iac:src/bash/tests/gcp-report-sa-usage.tst.sh` (runs `do_gcp_report_sa_usage`, which runs the script, `gcp-report-sa-usage.func.sh:67`); `orc:src/bash/scripts/spec-tasks-reconcile.py` `reconcile` 132-209 (78), test `spec-tasks-reconcile.tst.sh`. **Not taken, measured:** `invite-e2e.py agent_answers` 196-302 (107): the offline test skips it (`invite-e2e.tst.sh:101` asserts `SKIPPED 6-agent-answers`), so no test proves a split keeps its behaviour. `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spool-mcp-probe.py main` 154, `vendor-terms-check.py main` 151: no test runs them (`spl-probe-actions.tst.sh` checks only the action's script path; `spl-vendor-terms-check.tst.sh` checks the cron row and the wrapper). |
| F2 | `orc:src/bash/tests/no-literal-paths-spelled.baseline`: 1 data line, `1 csi-spl-orc/src/bash/run/check-ysg-box-deps.func.sh`. The line is `orc:src/bash/run/check-ysg-box-deps.func.sh:39`, `pat="${YSG_BOX_DEPS_PATTERN:-ysg-box(-[a-z]+)?/\|/opt/$box_user/}"`: an ERE that finds a user's own `/opt/<user>/` checkout in other users' crontabs and processes, not a var dir the action reads or writes. `NLP_SPELLED_RX` (`no-literal-paths.tst.sh:37`) cannot tell a pattern from a path, and `spl_var_app_subdir` does not apply. Test of the action: `orc:src/bash/tests/check-ysg-box-deps.tst.sh` (101 lines). |
| F3 | `.shellcheck-warning-baseline.txt`, SC2034 lines of 4 orc files, each warning read with `shellcheck -S warning -i SC2034 -f gcc <file>` (0.10.0) and the reader found by `grep`: `orc:src/bash/run/spl-spec-import-issues.func.sh:347-351` (4: `DRY_RUN`, `ISSUE_ASSIGNEE`, `ISSUE_EPIC`, `ISSUE_SORT`, set in a subshell and read by the `do_spl_issue_list` it calls at 353); `orc:src/bash/features/spawn-agents/scripts/trust-workdir.sh:368` (2: `SPOOL_AGENT_USER`, `SPOOL_AGENT_PTY`, read through `spool_agent_exec` at 371 by `spool_agent_argv`, `lib/spool-env.inc.sh:693,702`); `orc:src/bash/features/spawn-agents/lib/spool-mirror-hooks.inc.sh:169,177` (2: `SMH_ARGS` at 169, read by `spool-harness.sh:250`; `SMH_WHERE` at 177, the other output its header names at lines 24-25, which **no production code reads**: `git grep -n SMH_WHERE` -> its own assignments and header, an old r70 plan, and one test reader, `agent-mcp.tst.sh:423`. v0.2 said both were read by `spool-harness.sh:250`: wrong, panel W1); `orc:src/bash/features/spawn-agents/scripts/agent-top.sh:77` (1: `AGENT_TOP_TAG`, read by `an_tag`, `lib/agent-state.inc.sh:34`). 4 baseline lines (51, 55, 70, 80), 9 warnings. Row 06 takes the 8 with a production reader: 3 lines leave (55, 70, 80) and line 51 drops 2 -> 1. `SMH_WHERE` stays in the baseline: a test-only output is not "read by a caller", and whether it should go is its own question (7). |

## 2. The 3 rows

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r21-01-spec-import-issues-py-under-75)` | F1 | `orc:src/bash/scripts/spec-import-issues.py:820-992` (`reconcile`), `:1262-1372` (`main`) | Each is split into named helpers of at most 75 lines; no behaviour change. `py-cleancode.tst.sh` is not edited (its 2 lines then print the NOTE; row 07 deletes them). **Red control:** `py-cleancode.tst.sh` with the 2 lines deleted (a local copy, not committed) fails on base, 2 FAILs; passes after. **C2:** the test column unchanged and green. Test column: `orc:src/bash/tests/spec-import-issues.tst.sh`, `orc:src/bash/tests/spec-tasks-reconcile.tst.sh`; `iac:src/bash/tests/py-cleancode.tst.sh`. | simple_coding | claude | claude (fallback) | 1 |
| 03 | `refactor(r21-03-sa-usage-report-main-under-75)` | F1 | `iac:src/bash/scripts/sa-usage-report.py:95-191` (`main`) | As 01. Test column: `iac:src/bash/tests/gcp-report-sa-usage.tst.sh`; `py-cleancode.tst.sh`. The action's live mode reads GCP: not run; the test's stubbed run is what proves C2. | simple_coding | claude | claude (fallback) | 1 |
| 04 | `refactor(r21-04-spec-tasks-reconcile-under-75)` | F1 | `orc:src/bash/scripts/spec-tasks-reconcile.py:132-209` (`reconcile`) | As 01. Test column: `orc:src/bash/tests/spec-tasks-reconcile.tst.sh`, `orc:src/bash/tests/spec-import-issues.tst.sh` (it imports `spec-import-issues.py` as `mod`, so it runs beside row 01's file; neither row edits the other's file); `py-cleancode.tst.sh`. | simple_coding | claude | claude (fallback) | 1 |

Notes:
- **Re-measure first.** Each lane re-reads its F row on the `origin/master` it starts from and says in its result if a count moved.
- **Subjects** `<type>(r21-NN-<slug>, SPL-<row issue>): ...`. Every row pushes `review/r21-NN` and gets its R7 PASS before master; the line in the commit body is box-free (2.7.4). Before it asks, the lane runs `do_spl_review_ready` and puts its `self-check:` line in the ready result (2.7.4).
- **Docs.** No row changes a documented behaviour: 01, 03, 04 split code. Each carries `Docs: none (<why>)`.
- **Kinds and the data rule.** No row carries a key, a DSN or personal data; none is `secret`. Row 03's script reads GCP audit data only in the live action, which no row runs.
- **IDs.** The rows keep the ids they were measured under (01, 03, 04); 02 is not reused in this round.

### 2.1 Waves (R1, R16)

- **One wave, 3 rows: 01, 03, 04, placed when the floor is met** (holder ruling, msg 7e372458). No file shared: each owns one `.py` file and none edits `py-cleancode.tst.sh`. None touches r20-08's or r20-09's files. Row 04 only runs `spec-import-issues.tst.sh`, row 01's test; it edits no file of row 01.
- R16 does not apply: no row depends on another.
- No row edits `.github/`, a migration, terraform, a cnf or a locale file.

### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: every edited file of v0.2's 7 rows plus this plan (14 paths). The 3 rows of section 2 edit 3 of them (`spec-import-issues.py`, `sa-usage-report.py`, `spec-tasks-reconcile.py`); the others are 7.1's.

- **Panel re-check** (c-357, `lane-map.sh --check <wave-1 paths>`, 2026-12-18T01:33:00Z): rc 4, no owner, 21 unknown lanes; its scan of every worktree on its box: 0 hits. Neither the panel nor this editor read the third box's unknown lanes directly (panel W5): the holder's re-check at placement stays required.
- **Lane map, every machine** (`lane-map.sh --check <14 paths> --agent c-325`): 01:07:02Z **exit 4**, "no live lane lists" any of them; again with the final 14 paths at 01:10:39Z: **exit 4**, 32 `unknown:` lanes (live, no files recorded), no owned path.
- **The unknown lanes on this box, read directly** (01:07Z): each of the 153 worktrees under the lane worktree root, `git diff --name-only origin/master...HEAD`, `git diff --name-only HEAD` and the untracked files, grepped for the 14 basenames: **2 hits, both expected**: `c-314` `.shellcheck-warning-baseline.txt` (r20-08) and `c-324` `py-cleancode.tst.sh` (r20-09). Rows 06 and 07 wait for them.
- **The unknown lanes on the other two boxes: not read directly.** This seat has no ssh route to them (`ssh <box2>` -> `Could not resolve hostname`). In their place, their scopes from the lane map (01:05:46Z): `c-225`, `c-227`, `c-660`, `c-999` (<box2>) and `c-670`, `c-752`, `c-822`, `c-863`, `c-875`, `c-893` (<box3>) work on spec 150 rows, lane pause, WIP push, a watchdog broadcast, the gate parts, review depth, an answer in another workspace, standing review seats and a spec 187 e2e resume; no scope title names a row file (a title is no file list). **The holder re-runs `--check` from each box at placement.**
- **Every brief of the last 4 days** (`find <spawn briefs> -name '*.md' -mtime -4` -> 315 files, 01:08Z), grepped for the row basenames: 13 hits, **none an edit**: 5 r19-09 / r20 row briefs list `no-literal-paths-spelled.baseline` or `spec-import-issues.py` under their NOT lists; 7 R7 review briefs name `no-literal-paths*` or `spec-import-issues.py` (the SPL-7794 review); a role-failover brief (2026-12-14) names `trust-workdir.sh` as a step it runs.
- **Spawn queue** (`do_spl_spawn_queue`, 01:06Z): 27 queued, 0 placing; no r20, r21 or refactor row except `claude:reflection-2026-12-17` (docs).
- **An unlanded branch on rows 01 and 06's files.** `git ls-remote origin 'refs/heads/*c-296*'` -> 3 heads of SPL-7794 ("the hub's own issues open with a Why: paragraph"); the newest, `review/c-296-issue-why-7794` at `090e1ed41` (2026-12-14T19:36Z), is not on trunk and changes 28 files, among them `spec-import-issues.py` (+/- 40 lines) and `spl-spec-import-issues.func.sh` (4). `c-296` is in no lane map row (01:05Z, 01:10Z). The issue's status was **not read**: `do_spl_issue_list` needs a desk, and this seat may not bring one up. **SPL-7794 is ended** (holder, msg 93a9aa45, correcting its ruling 3 of c427a1c8: diss 2026-12-16, superseded by SPL-8203; c-001 04d43998), never to land: it holds no row (row 01 here, and 7.1's row 06).
- **SPL-8203, its successor, is not on trunk** (`git log origin/master --grep=SPL-8203` -> 0, 01:2xZ) and its heads `review/c-186-spl8203-p1` (`075c20777`, 2026-12-17T06:35Z) and `-wip` (`c6456ee2a`) change two row files: `issue-epic-close-probe.py` inside `main` (`git diff -U0`: hunks at 66, 74-75, 109; row 02's function) and `spl-spec-import-issues.func.sh` at 250 and 398-411 (row 06's lines are 347-351, no overlap). It does not touch `spec-import-issues.py`. `c-186` is in no lane map row (01:05Z) and has no worktree on this box. **Holder ruling** (c-003, msg a7d1ceff): SPL-8203 is `wip` (hub read 01:3xZ, assignee c-186, priority 2) though c-186 has no lane, so 7.1's row 02 waits until SPL-8203 lands or is ended; the holder raises it to c-001 as stalled. 7.1's row 06 does not wait for it (comment lines only, other hunks). The panel (c-334, 01:59Z) found that SPL-8203's heads touch none of the 3 files of section 2.
- **Older open rows**, not on trunk and not in this round: r18-04 (`provision-firebase-dns.func.sh`, `bash-cleancode.tst.sh`), r19-03, r19-05 (`channel-send.ts`), r19-09 (`i18n-untranslated-baseline.json`): `git log origin/master --since=2026-12-08 --oneline -E --grep='\((r18-04\|r19-0[359])-'` -> 0 (without `--since`, full history shows 3 commits of 2026-10-23/24, an older cycle's rows with the same ids; v1.0's unbounded read gave 0 only because of the shallow clone). Their files are in no row here.

## 3. Per row: what the lane does

- **r21-01:** split `reconcile` and `main` of `spec-import-issues.py`; leave `py-cleancode.tst.sh` alone; the red control on a local copy of the list.
- **r21-03, r21-04:** the same for one function each.

## 4. Reviewers (R7)

- `BOX_PICK_KIND=grok ./run -a do_spl_box_pick` (01:07:54Z): `grok weekly 100% >= 90%` on all 3 boxes, `pick=hold`.
- `BOX_PICK_KIND=agy` (same minute): `agy weekly unknown` on all 3, `pick=<box3>`; the brief says agy is out of quota until 2026-12-20T03:01Z. "Unknown" is no proof it is back, so this plan does not count on it.
- So each row's R7 is the owner's fallback ("USE THE NEXT ONE"): a **fresh claude seat**, never the author and never mistral. Rulebook 2.7.2 refuses a claude seat on a claude author's row outside the agy model fallback (`agy-fallback.json`). The holder's ruling 1 (msg c427a1c8) rests on **owner rule bf1d6795**: per the holder (msg 7e372458), c-001's relay (2026-12-17T10:01Z, a spool archive file named for `bf1d6795`) of HUM-10's words "when Grok is out we use agy, when agy is out we use claude", written into the global CLAUDE.md fragment 20. **Not read by this editor:** no file named for `bf1d6795` is under this box's spool root (`find <spool root> -maxdepth 3 -name '*bf1d6795*'` -> nothing; one dir, `wt-salvage`, is not readable by this seat), and `grep -ril 'when agy is out'` on this tree's `spool-install/assets/claude/` -> nothing. Panel W4 did not read it either. 2.7.5's vendor-pair count will flag every claude-on-claude row; the retro records each one with bf1d6795, and names it not verified until someone reads that message. If agy or grok is live at a row's placement, the holder takes it instead.

## 5. Row briefs

Written with v1.0, one per row in the seat dir `refactor-round-21-20261217/` (`brief-r21-01.md`, `brief-r21-03.md`, `brief-r21-04.md`), each carrying its section 2 row and section 3 bullet verbatim (R4), its Files ONLY, its NOT (every other row's files, 7.1's rows' files, r20-08's, r20-09's and the older open rows'), the red control, Kind, R7, and the floor condition.

## 6. Counts

- Rows: 3 (01, 03, 04), one wave, held until the perf floor is met. Moved to the next refactor round: 4 (7.1). Carried: r20-08, r20-09 (live).
- Kinds: `simple_coding` 3. Vendors: claude 3. R7: fresh claude seat 3 (fallback, section 4).
- Lists after the round, if every row lands: Python `LONG` 25 -> 18 (r20-09, landed) -> 14 (the 4 lines of 01, 03, 04 go with 7.1's list row, or with the next refactor round's).

## 7. Left out, measured: input for the next refactor round and for the holder

### 7.1 The next refactor round's first rows (moved here by the holder's ruling, msg 7e372458)

Measured on `db38fc6771` and folded with the panel's W1 and W3. Their ids are the next round's to give; the R3 check and the waves are its planner's.

| was | row (subject slug as planned here) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave as planned here |
|---|---|---|---|---|---|---|---|---|
| 02 | `refactor(r<next>-NN-issue-epic-close-probe-main-under-75)` | F1 | `orc:src/bash/scripts/issue-epic-close-probe.py:66-185` (`main`) | As 01 for one function. Test column: `orc:src/bash/tests/spl-issue-epic-close-probe.tst.sh`; `py-cleancode.tst.sh`. | simple_coding | claude | claude (fallback) | 2, after SPL-8203 lands or is ended (same function, 2.2) |
| 05 | `test(r<next>-NN-nlp-spelled-keeps-a-pattern)` | F2 | `orc:src/bash/tests/no-literal-paths.tst.sh` (`nlp_check`, the spelled mode, line 63), `orc:src/bash/run/check-ysg-box-deps.func.sh:39`, `orc:src/bash/tests/no-literal-paths-spelled.baseline` | The spelled ratchet learns one keep form for a line that is a search pattern, not a path (e.g. a trailing `# nlp-keep: <why>` on that line; the lane names the form in the test's header), and `check-ysg-box-deps.func.sh:39` carries it. The baseline's last data line goes (1 -> 0). **The keeps are ratcheted too (panel W3):** the baseline pins their number (e.g. a `keep <n>` line, here `keep 1`) under the same NEW / MORE / STALE rules, so a second keep FAILs until the baseline says so in its own diff. The keep form is read only by the spelled ratchet, never by the literal `/opt/<org>`, `/var/<org>` check. **Red control:** a fixture line with the spelled `/opt/$x/` and no keep form FAILs as NEW; the same line with it passes; a keep form with no reason FAILs; a second keep line over `keep 1` FAILs; a keep form on a literal `/opt/<org>/` line still FAILs the literal check; a malformed `keep` line FAILs (panel c-334 N1: today `nlp_check`'s baseline reader, `split(l, a, " "); want[a[2]] = a[1]`, would read `keep 1` as a file named `1` and print `STALE baseline: 1 has none`, so the row teaches the reader that line). On base, `no-literal-paths.tst.sh` with the baseline line deleted fails naming the file; after, passes. Test column: `no-literal-paths.tst.sh`, `orc:src/bash/tests/check-ysg-box-deps.tst.sh`, `orc:src/bash/tests/spl-run-paths.tst.sh`. **R9** (it changes a gate's rule): its tests run under `PRE_PUSH_TIER=full` and once with every `PRE_PUSH_*` unset before its first push. | tests | claude | claude (fallback) | 1 |
| 06 | `refactor(r<next>-NN-orc-sc2034-read-by-caller)` | F3 | `orc:src/bash/run/spl-spec-import-issues.func.sh:347-351`, `orc:src/bash/features/spawn-agents/scripts/trust-workdir.sh:368`, `orc:src/bash/features/spawn-agents/lib/spool-mirror-hooks.inc.sh:169` (`SMH_ARGS` only, not 177), `orc:src/bash/features/spawn-agents/scripts/agent-top.sh:77`, `.shellcheck-warning-baseline.txt` (its 4 SC2034 lines) | Each of the 8 assignments with a production reader keeps its form and gets a `# shellcheck disable=SC2034  # read by <reader>` line above it (the r20-08 form); no code line changes (C1: comments and the baseline only). No disable names a reader that does not read the var: `SMH_WHERE` (177) gets none (panel W1). 3 baseline lines leave (`spl-spec-import-issues.func.sh`, `trust-workdir.sh`, `agent-top.sh`) and `spool-mirror-hooks.inc.sh`'s SC2034 count goes 2 -> 1. **Red control:** `do_sec_shellcheck` on base with those 3 lines deleted and that count at 1 fails naming the 4 files; after, passes; one disable removed after -> fails again. Test column: `cd csi-spl-iac && SEC_SHELLCHECK=1 ./run -a do_sec_shellcheck`, `./run -a do_check_pre_push_lint`, and the tests that name each file: `spec-import-issues.tst.sh`; `test-trust-parallel.sh`, `test-trust-grok-worktree.sh`, `test-trust-codex.sh`, `test-spawn-dry-run.sh`, `test-agent-user-default.sh`, `test-harness-parity.sh`; `agent-mcp.tst.sh`, `desk-mirror-actions.tst.sh`, `test-agent-hook-main-checkout.sh`; `test-agent-top.sh`, `test-agent-top-race.sh` (the full list, from `git grep -l <basename> -- '*tests/*'`, goes in the row brief). | simple_coding | claude | claude (fallback) | 2, after r20-08 lands (both edit `.shellcheck-warning-baseline.txt`) (SPL-8203's open branch also edits this file, other lines: 2.2) |
| 07 | `test(r<next>-NN-py-long-list-shrinks)` | F1 | `iac:src/bash/tests/py-cleancode.tst.sh` (`LONG`) | Deletes the `LONG` lines rows 01-04 made stale (5 if all four land; the NOTE lines name them), so the list goes 18 -> 13 after r20-09's 7. **Red control:** the stale-line NOTE count: 5 before, 0 after; and each deleted line's function at 76 lines in a fixture copy fails. Test column: `py-cleancode.tst.sh`, `bash-cleancode.tst.sh` (run, unchanged). | tests | claude | claude (fallback) | 2, after 01-04 land (a row still open then keeps its lines for the next round); its wait on r20-09 is met (`8a73e72f88` on trunk, 1.3) |

- **Row 06 and W1:** it takes the 8 warnings with a production reader; `SMH_WHERE` (`spool-mirror-hooks.inc.sh:177`, read by `agent-mcp.tst.sh:423` only) stays out of it (item 5).
- **Row 07** deletes the `LONG` lines of 01, 03, 04 too, once they land.

### 7.2 Other input

1. **Perf floor:** under 20% (header). r21 waits; the holder requests the perf round's planner (msg 7e372458).
2. **R7 fallback on claude rows:** a fresh claude seat under owner rule bf1d6795 (4), not read by this editor; the retro cites it for each claude-on-claude row (2.7.5).
3. **r20-07's line check** on a-019's box (r20 retro 1): still not run; for the holder.
4. **The other long Python functions** (13 once 7.1's row 02 and this round's 3 land): `m3-e2e.py run` 713 (its own decomposition plan); `invite-e2e.py agent_answers` 107 once a test runs step 6 offline; `desk-probe.py main` 264, `msg-edit-probe.py main` 208, `spool-mcp-probe.py main` 154, `vendor-terms-check.py main` 151 once a test runs each; `check-qto-doc-drift.py main` 93 (in the pre-push hygiene path; its test `check-qto-doc-drift.tst.sh` runs it); `delivery-probe.py main` 102, `m3-e2e.py FakeHubHandler.handle` 81, `spl-doctree-wiki-map.py rows` 86, `move-notice-probe.py main` 83, `lang-review-gct.py main` 85, `issue-epic-backfill.py plan` 78.
5. **The other SC2034 lines** after 7.1's row 06 and r20-08: `spool-mirror-hooks.inc.sh:177` `SMH_WHERE`, read by `agent-mcp.tst.sh:423` only (drop it, or keep it as a test probe with that reason); the 9 spawn and restore launchers (6-8 each) and 5 single lines; one launcher per row.
6. **Untranslated nl 5, sv 5, et 4, es 1, tr 1:** after r19-09 lands.
7. **The rulebook's F1 and F2**: new behaviour, for the holder to file as a feature ask. **`.semgrep-baseline.txt`**: deliberate jitter, for a security round.

## 8. Changes

- v0.1 (c-325, 2026-12-18T01:1xZ): the first draft, measured on `db38fc6771`.
- v0.2 (c-325, 2026-12-18T01:2xZ): the holder's rulings 1-4 (c-003, msg c427a1c8; 2 and 4 withdrawn in v0.3, 3 corrected by 93a9aa45, 1 stands): fresh claude seats; perf round next; rows 01 and 06 after SPL-7794, corrected by msg 93a9aa45 (SPL-7794 ended: they keep their waves); SPL-8203 on row 02's function: 02 to wave 2 (msg a7d1ceff); 7 rows kept. The sha stays `db38fc6771`: `git diff --stat db38fc6771 d1ac08f978 -- <the 13 row files>` -> empty (01:25Z), so every F count stands.

- v1.0.1 (c-325, 2026-12-18T02:1xZ): every history read re-run on full history after this box's clone was unshallowed (c-001 msg d2bddc7c). Shallow-clone artefacts of v1.0 corrected: the 4.4 count (8.3% on `d1ac08f978`, 8.0% on `f35c1bcb63`, `under-20`; v1.0 said 4.3% / 4.2%), p24-02's rc 1 (it is on master), the old r21 cycle (6 commits, not 0; 1.1), the older-rows read (now bounded by `--since`; 2.2). Re-run unchanged: the slug proof (0 since W), R6 of r20. No row, wave or decision changes.
- v1.0 (c-325, 2026-12-18T02:0xZ): the panel's PASS on v0.3.1 `8084b60dd7` (c-334, msg f578589f) and its text fixes. Ledger:

| W/N | what changed | check command -> result |
|---|---|---|
| W1 | header "Perf floor": the count is quoted as re-run, with its sha | v1.0 quoted 4.3% / 4.2% from a shallow clone; v1.0.1 re-runs on full history: `d1ac08f978` -> `perf 2 refactor 22 perf-share 8.3% under-20`, `f35c1bcb63` -> `perf 2 refactor 23 perf-share 8.0% under-20` |
| W2 | section 8, v0.3 entry: 7e372458 withdrew rulings 2 and 4; ruling 1 (the seat) stands | `grep -c 'withdraws ruling 2' <this plan>` -> 2 (the v0.3 entry, and this cell) |
| N1 | 7.1 row 05: a red control for a malformed `keep` line; the reader is taught that line | review only (a row for the next round) |
| N2 | 1.2, 1.3, 2.2: v0.2's row text now points at 7.1 | review only |
| N3 | none: the seat's own grep slip, reported by it | - |

  Also fixed: v0.3.1's changelog time (it said 02:0xZ; the commit was at 01:52Z).
- v0.3.1 (c-325, 2026-12-18T01:5xZ; v0.3.1 wrote 02:0xZ, wrong): r20-09 landed (`8a73e72f88`, holder msg 218ef055): 1.3, 6 and 7.1 row 07 say so; nothing else changes.
- v0.3 (c-325, 2026-12-18T01:5xZ): the panel's FAIL on v0.2 `8c1758ae84` (c-357, msg 04ca101e) folded, and the holder's new ruling (msg 7e372458), which withdraws ruling 2 (r21 runs under the floor) and ruling 4 (7 rows stay) of c427a1c8; ruling 3 (rows 01 and 06 behind SPL-7794) was corrected earlier by msg 93a9aa45 (SPL-7794 ended, the rows keep their waves); ruling 1 (fresh claude seats) stands. (7e372458 itself says "my rulings 1 and 2" while it describes 2 and 4; v0.3 copied that numbering: v1.0 panel W2.) Ledger:

| W/N | what changed | check command -> result |
|---|---|---|
| W1 | F3 and row 06 (now 7.1): `SMH_WHERE` is test-only and stays out; 8 warnings | `git grep -n SMH_WHERE -- '*.sh' ':!*spool-mirror-hooks.inc.sh'` -> 1 line, `agent-mcp.tst.sh:423` |
| W2 | header "Row count" and "Perf floor": 3 rows, r21 waits for the floor; 02, 05, 06, 07 to 7.1 | the 4.4 command on `d1ac08f978`, full history (v1.0.1) -> `perf 2 refactor 22 perf-share 8.3% under-20` |
| W3 | row 05 (now 7.1): the keep count is pinned in the baseline (`keep 1`, NEW / MORE / STALE); red controls for a second keep and a keep on a literal line | review only (a plan row) |
| W4 | section 4: bf1d6795 cited next to 2.7.2, as the holder quoted it, marked not read | `find <spool root> -maxdepth 3 -name '*bf1d6795*'` -> nothing |
| W5 | 2.2: the panel's re-check added; the third box's unknown lanes are still unread, the holder re-checks at placement | review only |
| N1 | 1.2: 16 files, not 15 | the ast walk -> `16 files` |
| N2 | header: the share on `d1ac08f978` is 8.3% (full history; v1.0 wrongly said 4.3%, corrected in v1.0.1) | as W2 |

## 9. Consensus

Panel (rulebook 3.2): one cross-vendor seat for this claude plan; agy and grok are out (4), so the holder placed the owner's fallback seat on `review/c003-refactor-round-21-20261217-planner` (v0.2) and, after the rebase, `review/c003-refactor-round-21-20261217-planner-v3` (v0.3.1). No row starts before the seat signs the plan sha **and** its review line passes `do_spl_review_line_check` (rc 0).

| seat | vendor | sha | verdict |
|---|---|---|---|
| c-357@<box2> | claude (fallback, 4) | `8c1758ae84` (v0.2) | **FAIL**, W1-W5, N1-N4 (msg 04ca101e; review line check rc 0, 4 of 4, on the seat's box); folded in v0.3 |
| c-334@<box1> | claude (fallback, 4) | `8084b60dd7` (v0.3.1) | **PASS**, W1-W2 (text), N1-N3 (msg f578589f; review line check rc 0, 6 of 6, on the seat's box); folded in v1.0 |

The review line, as the seat sent it (its `read:` cut here; the full line is in the seat's message):

```text
review: c-334@<box1> claude PASS 8084b60dd71ee00ecd034c0103e22e615360b89d ran: bash csi-spl-iac/src/bash/tests/py-cleancode.tst.sh ; bash csi-spl-orc/src/bash/tests/spec-import-issues.tst.sh ; bash csi-spl-orc/src/bash/tests/spec-tasks-reconcile.tst.sh ; bash csi-spl-iac/src/bash/tests/gcp-report-sa-usage.tst.sh ; ./run -a do_check_dist_hygiene ; bash csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh
```

The box and the transcript path are left out here (public repo).
