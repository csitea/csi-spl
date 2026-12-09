# Refactoring round 18 (2026-12-08) - plan (7 rows: the shrink-only lists and two leftovers)

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-7557
Topic: 22a07714-88a2-4270-9dd0-01d34c992010
Discussion: 22a07714-88a2-4270-9dd0-01d34c992010 (t1 #refactoring; the dispatch holder posts there)
Window: W=2026-12-07T00:59:51+01:00

Rules and directives, by pointer:
- [rounds-rulebook.md](rounds-rulebook.md), R1-R16 and sections 3 and 5. The rulebook wins over this plan, except where the planner brief says otherwise (next bullet).
- **Row count.** Rulebook 5.1 aims a refactor round at 2 rows, at most 3. The planner brief (the holder's, after c-001's spawn-supply lead b99511be: 4 refactor rows queued for the night of 2026-12-08, under the night band's 40 % floor of ~21 live lanes) asks for 6 to 10 rows in parallel waves. This round takes **7**. 1.1's hard cap of 10 holds.
- **Perf floor (4.4)** on `9cec3bafd4`: `perf 14 refactor 39 perf-share 26.4% floor-met`, so a refactor round is due.
- Vendors: no mistral row and no mistral review seat (owner t1 b61851fb msg 91bf8278; t1 91992830 msgs 65a45673, 591ca574). Every row is claude-authored, so each R7 seat is grok or agy.
- Rounds need no owner go (1.4). No row here mutates GCP, prd or a key.

**Numbering (rulebook 5.3).**
- The last refactor round is r17 ([refactor-round-17-20261206-plan.md](refactor-round-17-20261206-plan.md), signed `12e9543c93`; its close inputs `e69a947967`, SPL-7398).
- An older cycle already used 18: `refactor-round-18-plan.md` exists, and its rows `r18-01`..`r18-09` (WUI decompose, 2026-10-22/23, e.g. `866702a322`) are older than W.
- So this round's files carry its open date: plan `refactor-round-18-20261208-plan.md`, retro `refactor-round-18-20261208-retro.md`, seat dir `refactor-round-18-20261208/`. Rows are `r18-<NN>`; the plan commit scope is `docs(r18-plan, SPL-7557)`.

**One sha.** Every count below was read on **`9cec3bafd4`** (`9cec3bafd45bdad98ac6162ee97b8447521daf58`, `origin/master` at 2026-12-08T23:45Z after a fresh fetch, commit time 2026-12-09T00:09:06+01:00), n=1 per command unless stated. Static reads of the tree; no run against any database or prd. Live state (lane map, queue, branches) carries its own times.

**Editor:** c-852 (claude). **Status: v1.0.** The grok panel seat g-872 passed v0.2 `21545ee0b1` (msg 0150e8f0, no W; its line check rc 0, holder msg 054dd8d5, which sent the GO to land). v1.0 folds its N3 note (row 03), sets R7 to grok on rows 02-05 (agy is out of quota until 2026-12-13, holder 054dd8d5) and adds the row briefs (section 5); no row, site, wave or test changed.

## 1. Baseline

### 1.1 Window, slug proof, old-cycle leftovers

Read at 2026-12-08T23:41Z:

- **W:** `git log origin/master -1 --format=%cI -E --grep='^docs\(r17-plan'` -> `2026-12-07T00:59:51+01:00` (`12e9543c93`, r17 v1.0).
- **Slug proof:** `git log origin/master --since="$W" --oneline -E --grep='\(r18-' | wc -l` -> **0**.
- **Remote heads:** `git ls-remote origin 'refs/heads/review/r18-*' 'refs/heads/wip/*r18*' 'refs/heads/*-r18-*'` -> nothing.
- **Old cycle:** `git log origin/master --oneline -E --grep='\(r18-'` -> the 9 WUI rows of 2026-10-22/23, all before W.

### 1.2 Where the candidates came from (brief, Do 2)

| source | read | in this round |
|---|---|---|
| c-543's fork measurement (22d9ae2b, SPL-7426) | watchdog loops, spawn_place, lane-rotate: three lanes are live, `c-686` (watchdog; `9cec3bafd4` SPL-7550 is its first land), `c-762` (spawn_place), `c-763` (lane-rotate). Not duplicated. N1 (g-619's review a1520b93): every-minute crons not in `env.box.cpu_guard.shed_jobs` | row 01 (N1) |
| r17's unlanded rows | landed since W: r17-01 `d80da9c6a5`, r17-10 `3b499d9fff`. Live: r17-02 (`c-082`). Queued: r17-03 (c624b103, held on SPL-7406). Branch only, no live lane: r17-04 (`review/r17-04`), r17-05, r17-06, r17-07 (`wip/c-868..c-874-*`). Not placed: r17-08 (after 07), r17-09 (after 10, which landed). All stay r17's: no row here duplicates one | row 07 (r17 close input, after r17-05) |
| clean code limits (developer guide 2.2) | Go `longFuncs` and `wideFuncs`: empty. WUI `LONG`: empty; `WIDE`: 1 (`src/stores/channel-send.ts send`). Bash `LONG`: 1 (`provision-firebase-dns.func.sh do_provision_firebase_dns 169`). The files lanes touched most since 2026-12-08T00:00Z (`git log --since --name-only`, top 25) hold none of them | row 04; `send` left out (7) |
| the other shrink-only lists the guide names (2.3.1, 2.4.2) | `action-header-tags-baseline.txt`: 9 `[missing]` + 1 `[long-example]` (`action-header-tags.tst.sh` -> "930 files: 9 missing, 1 long-example"). `no-literal-paths.baseline`: 1 (`spl-file-erase.func.sh`, 2). `param-required-baseline.txt`, `.tmp-path-baseline.txt`: 0. i18n raw text: 12 in 11 files | rows 02, 03, 05; raw text left out (7) |
| r17 section 7 | item 10, the unescaped LIKE in `blocker_issue.go` | row 06 |

### 1.3 The measured sites

Path prefixes: `api:` = `csi-spl-api/src/go/spool-hub-api/`, `orc:` = `csi-spl-orc/`, `iac:` = `csi-spl-iac/`, `cnf:` = `csi-spl-cnf/csi-spl/`.

| F | site and evidence on `9cec3bafd4` |
|---|---|
| F1 | `orc:cnf/box-crons/box-crons.manifest`: `grep -cE '^\S+\s*\|\s*\* \* \* \* \*'` -> **16** every-minute rows. `cnf:all.env.yaml:1847-1857` `shed_jobs` lists **10**; `cpu-guard` itself must run. The other 5 (g-619 N1): `uplink-probe` :36, `reverse-tunnel` :50, `file-streams` (`file-stream-follow-cron.sh`) :59, `rel-box-beat` :88, `agent-steps-log` :93. c-543's commit (190776a86b) names `file-stream-follow-cron.sh` and `agent-steps-log-cron.sh` as the follow-up; the other 3 keep the box reachable and beating. No test says which every-minute row is shed or kept, so a new one is silently never shed. |
| F2 | `iac:src/bash/run/gcp-project-delete.func.sh`, `gcp-tail-logs.func.sh` are `[missing]`; `provision-firebase-dns.func.sh` is `[long-example]` (`iac:src/bash/tests/action-header-tags-baseline.txt`). |
| F3 | `orc:src/bash/run/spl-ask-ack.func.sh`, `spl-ask-close.func.sh`, `spl-ask-put.func.sh`, `spl-lane-put.func.sh` are `[missing]` in the same baseline. |
| F4 | `iac:src/bash/run/provision-firebase-dns.func.sh:20-188`: `do_provision_firebase_dns` is **169** lines (cap 75), the bash gate's last `LONG` entry (`iac:src/bash/tests/bash-cleancode.tst.sh:26`). |
| F5 | `orc:src/bash/run/spl-file-erase.func.sh` carries the literal `/var/csi` twice (`grep -nE '/var/csi\|/opt/csi'` -> 2: `:31`, the help comment, and `:120`, `spl_file_erase_roots`, which prints it beside `/opt`); `orc:src/bash/tests/no-literal-paths.baseline` lists the file with **2**, its only entry. |
| F6 | `api:internal/store/blocker_issue.go:313`: `from_id LIKE $4 \|\| '@%'` with `$4` the bare id unescaped, so a `_` or `%` in it matches other ids. The escape helper exists (`api:internal/store/personal_contacts_postgres.go:53`, `likeEscaped`); `starts_with(from_id, $4 \|\| '@')` needs none. |
| F7 | 4 handlers send Postgres error text to the client: `api:internal/hub/release_notes.go:365` (`bad_query`), `:420`, `:438` (`bad_ref`), `api:internal/hub/operator_workspaces.go:456` (`bad_settings`), each `err.Error()` into `writeErr` (r17 close input, holder msg b8b6fcf4, re-read here). r17-05 adds `wire.PublicError` (on `review/r17-05`, not landed). |

## 2. The 7 rows

| # | row (subject slug) | F | sites file:line (max 5) | test or red control (R2) | kind | vendor | R7 | wave |
|---|---|---|---|---|---|---|---|---|
| 01 | `refactor(r18-01-cpu-guard-sheds-every-minute-crons)` | F1 | `cnf:all.env.yaml:1847-1857`, the rendered `cnf:dev.env.json` and `cnf:prd.env.json` (`shed_jobs`), `orc:src/bash/tests/cpu-guard.tst.sh` (a new case); reads `box-crons.manifest`, never edits it; `csi-spl-doc/doc/md/cron-no-stack.md` section 4 (one line) | `shed_jobs` gains `file-stream-follow-cron.sh` and `agent-steps-log-cron.sh`. A new case: every `* * * * *` row of the manifest is in `shed_jobs` or on the test's KEEP list with its reason (`cpu-guard`, `uplink-probe`, `reverse-tunnel`, `rel-box-beat`). **Red control:** the case on base names the 2 unlisted rows (red), green after. 16 = 12 shed + 4 kept. Test column: `cpu-guard.tst.sh`, `do_tpl_gen` parity (`git diff --exit-code`). | simple_coding | claude | grok | 1 |
| 02 | `refactor(r18-02-iac-action-headers-pass-the-gate)` | F2 | `iac:src/bash/run/gcp-project-delete.func.sh` (header), `iac:src/bash/run/gcp-tail-logs.func.sh` (header), `iac:src/bash/run/provision-firebase-dns.func.sh` (its `@example` only), `iac:src/bash/tests/action-header-tags-baseline.txt` | Each header parses with `description=` and `example=` (<= 200 chars); the 3 lines leave the baseline. **Red control** (g-872 measured, c-852 re-ran in a copy of the `9cec3bafd4` tree, n=1 each): with the baseline present the gate is rc 0; delete the 2 `[missing]` lines on base -> rc 1, `FAIL: <file>: no description= or no example= in its parsed header`; delete the `[long-example]` line on base -> rc 1, `FAIL: <file>: an example= over 200 characters`. After the header fixes plus the 3 deleted lines: rc 0. (Fixing a header but keeping its line is the shrink check, `listed under [missing] but now has both tags ... delete its line`, not the red.) The count goes 9+1 -> 7+0. Test column: `action-header-tags.tst.sh`, `gcp-project-delete.tst.sh`, `gcp-misc-actions.tst.sh`, `gcp-key-path-no-eval.tst.sh`, `gcp-sa-key-email.tst.sh`, `wui-hosting-019-031.tst.sh`. No behaviour change. | simple_coding | claude | grok | 1 |
| 03 | `refactor(r18-03-orc-ask-and-lane-put-headers)` | F3 | `orc:src/bash/run/spl-ask-ack.func.sh`, `spl-ask-close.func.sh`, `spl-ask-put.func.sh`, `spl-lane-put.func.sh` (headers), `iac:src/bash/tests/action-header-tags-baseline.txt` | **Red control** (c-852 re-ran in a copy of the `9cec3bafd4` tree, n=1): on base, delete the 4 files' `[missing]` lines -> rc 1, one `FAIL: <file>: no description= or no example= in its parsed header` per file (4); after the 4 header fixes plus the 4 deleted lines: rc 0. The count goes 7 -> 3 after row 02 (the 3 `spl-spawn-*` files stay, section 7); run alone on base, before 02, the gate reads 5 missing, 1 long-example (g-872 N3, n=1). Test column: `action-header-tags.tst.sh`, `asks.tst.sh`, `lane-map.tst.sh`, `test-spawn-lane-files.sh`, `test-agent-id-reap-lane-close.sh`, `spl-role-seat-discussion.tst.sh`, `wd-snapshot-cnf.tst.sh`, and every other test `git grep -lE 'spl-ask-(ack\|close\|put)\|do_spl_ask_(ack\|close\|put)'` names (the lane lists them). No behaviour change. | simple_coding | claude | grok | 2, after 02 |
| 04 | `refactor(r18-04-split-provision-firebase-dns)` | F4 | `iac:src/bash/run/provision-firebase-dns.func.sh:20-188`, `iac:src/bash/tests/bash-cleancode.tst.sh:25-27` | Split into named steps, each <= 75 lines; delete the `LONG` line (the list is then empty). **C2:** behaviour preserved: `DRY_RUN=1` output on a fixture cnf identical before and after (diff in the body). **Red control:** the gate with the line deleted on base fails on the 169-line function, passes after. Test column: `bash-cleancode.tst.sh`, `gcp-sa-key-email.tst.sh`, `wui-hosting-019-031.tst.sh`, `action-header-tags.tst.sh`. | simple_coding | claude | grok | 2, after 02 |
| 05 | `refactor(r18-05-file-erase-roots-from-run-paths)` | F5 | `orc:src/bash/run/spl-file-erase.func.sh:31,120`, `orc:src/bash/tests/no-literal-paths.baseline`, `orc:src/bash/tests/spl-file-erase.tst.sh` | The roots `/var/csi` and `/opt` come from `spl_run_paths` / `do_set_vars` (`BASE_PATH`, the var dir's parent), never a literal; the baseline is then empty. **C2:** `spl_file_erase_roots` prints the same list on this box before and after (diff in the body); a case with a fake `BASE_PATH` gets that path. **Red control:** `no-literal-paths.tst.sh` with the baseline line deleted is red on base, green after. Test column: `no-literal-paths.tst.sh`, `spl-file-erase.tst.sh`, `spl-run-paths.tst.sh`. | simple_coding | claude | grok | 1 |
| 06 | `fix(r18-06-blocker-answer-no-like-wildcard)` | F6 | `api:internal/store/blocker_issue.go:313`, a store test beside it | `from_id = $4 OR starts_with(from_id, $4 \|\| '@')`; the `starts_with(body, $5)` term stays as is. **Red control** on `hub-pg` Postgres (`PRE_PUSH_TIER=full`): a post from `ab-1@x` is returned for the id `a_-1` on base (red), not after (green); the own-id and relayed cases stay green. Test column: the new test, `api:internal/hub/blocker_issue_test.go`, `issue_epic_autoclose_test.go`, `issue_epic_close_test.go`. | simple_coding | claude | grok | 1 |
| 07 | `fix(r18-07-no-postgres-text-in-release-and-settings-errors)` | F7 | `api:internal/hub/release_notes.go:365,420,438`, `api:internal/hub/operator_workspaces.go:456`, a hub test | Each of the 4 sends `wire.PublicError(err)` (r17-05's helper). **Red control:** a fake store returning a `*pgconn.PgError` with `Detail: "Key (x)=(secret)"` shows the text in the body on base (red), not after (green). Test column: the new test, `release_notes_b6_test.go` and every hub test that asserts `bad_query` / `bad_ref` / `bad_settings` (the lane greps). | simple_coding | claude | grok | 2, after r17-05 (SPL-7408) lands |

Notes:
- **Re-measure first.** Each lane re-reads its F row on the `origin/master` it starts from and says in its result if a count moved.
- **Subjects** `<type>(r18-NN-<slug>, SPL-<row issue>): ...`. Every row pushes `review/r18-NN` and gets its R7 PASS before master; the line in the commit body is box-free (2.7.4).
- **Docs.** 01 adds one line to `csi-spl-doc/doc/md/cron-no-stack.md` section 4 (which crons are shed and why the 4 are kept); it is the only row that edits a doc. 02 to 07 carry `Docs: none (<why>)`: no behaviour change (02-05), or an error text only (06, 07).
- **Kinds and the data rule.** No row carries a key, a DSN or personal data; none is `secret`.

### 2.1 Waves (R1, R16)

- **Wave 1, tonight, 4 rows: 01, 02, 05, 06.** No file shared: 01 is the only cnf and `cpu-guard.tst.sh` writer, 02 the only `action-header-tags-baseline.txt` writer, 05 the only `no-literal-paths.baseline` writer, 06 the only Go row.
- **Wave 2, within 30 minutes of the prerequisite (R16):**
  - **03 after 02**: both edit `action-header-tags-baseline.txt`.
  - **04 after 02**: both edit `provision-firebase-dns.func.sh`. 03 and 04 share no file and start together.
  - **07 after r17-05 lands**: it calls `wire.PublicError`. If r17-05 is dropped, 07 adds the helper itself (with r17-05's test) and starts at once; the holder decides.
- No row edits `csi-spl-wui/`, `.github/`, a migration or terraform.

### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: every file of section 2, plus `box-crons.manifest` (read only by 01).

- **Lane map, every machine** (`lane-map.sh --check <the 23 paths> --agent c-852`, 2026-12-08T23:45:18Z): **exit 4**, no lane lists any of the paths (`WARN no live lane lists ...`), and 12 lanes on the other box record no files: `c-387`, `c-414`, `c-423`, `c-428`, `c-575`, `c-578`, `c-646`, `c-670`, `c-678`, `c-762`, `c-763`, `g-742`. For each, every pushed `wip/<id>-*` and `review/<id>*` branch was diffed against its merge base and grepped for the paths: **0 hits** (`c-578`, `c-646`, `c-676`, `c-678`, `c-686` with files; the others with none pushed). By scope: `c-762` (spawn_place forks) may touch the helpers `spl-spawn-place.func.sh` sources (`spl-spawn-group-put.func.sh` :305, `spl-spawn-enqueue.func.sh` :687), so the 3 `spl-spawn-*` header lines stay out of row 03; `c-763` is lane-rotate; `c-670` (GCP essential contacts) last touched cnf on 2026-12-08 in iac files only (`git log --since='2 days ago' -- cnf:all.env.yaml` -> SPL-7426 x2, r17-10). **The holder re-runs `--check` at each placement**, and asks `c-762` and `c-670` if they hit.
- **Live lanes** (`do_spl_lane_map --all`, 23:42:29Z): 29 rows; this editor is the only r18 lane. `c-579` (fleet load bands per time slot) may write `cnf:all.env.yaml`'s `fleet_load` block: its recorded files did not hit, and 01 edits only `cpu_guard.shed_jobs`; the holder re-checks at 01's placement.
- **Spawn queue** (`do_spl_spawn_queue`, 23:42:10Z, 14 queued, all with a brief on this box): each brief grepped for every row path -> **2 hits, neither an edit**: r17-03 names `all.env.yaml` in its NOT-files list; SPL-7525 (`c003-spl7525-box-cron-pins`) names `cpu-guard` among the manifest rows it pins and edits `box-crons.manifest`, which 01 only reads.
- **Unlanded r17 branches** (`review/r17-*`, `wip/*r17-*`, 11 heads): diffed against their merge base -> only `review/r17-10` / `wip/c-094-r17-10-*` touch `cnf:all.env.yaml` and the rendered json, and r17-10 has landed (`3b499d9fff`). r17-05's 4 files (`mcp.go`, `reporting_sql.go`, `wire/http.go`, `wire/pgerr_test.go`) share none with 07.

## 3. Per row: what the lane does

- **r18-01:** two `shed_jobs` lines in `cnf:all.env.yaml`, `do_tpl_gen` for dev and prd, the new KEEP case in `cpu-guard.tst.sh`, one doc line in `cron-no-stack.md`. If SPL-7525 lands first and changes the manifest's columns, the case reads the schedule column the way `do_install_box_crons` does.
- **r18-02 / r18-03:** header comments only; delete the baseline lines. No code line changes (`git diff` shows comment lines only; C1).
- **r18-04:** split `do_provision_firebase_dns` into named steps in the same file, keep its env contract and output; delete the `LONG` line.
- **r18-05:** derive the two roots; delete the baseline line; the same-roots proof in the body.
- **r18-06:** one SQL line and the `hub-pg` test.
- **r18-07:** four call sites and the test, after r17-05.

## 4. Reviewers (R7)

- Every row's author is claude, so its R7 seat is cross-vendor, never mistral. v0.2 gave 02-05 to agy; **v1.0: all 7 are grok**, because agy is out of quota until 2026-12-13 (holder 054dd8d5). If agy is back before a wave 2 row is placed, the holder may seat agy on 03 or 04.
- `BOX_PICK_KIND=grok ./run -a do_spl_box_pick` (23:45:48Z): grok weekly 74 % on both boxes; `pick=<the other box>`, every box above its high mark. `BOX_PICK_KIND=agy`: agy weekly unknown, the same pick, placed anyway. v0.2 then gave the bash rows to agy and the Go and cnf rows to grok, to spare grok's week; **superseded at v1.0: all 7 are grok** (bullet 1). An agy seat that falls back to a `claude-*` model is accepted on a claude row (2.7.2, SPL-6757).
- The holder re-reads the pick when it places each seat.

## 5. Row briefs

One per row in the seat dir: [`refactor-round-18-20261208/brief-r18-01.md`](refactor-round-18-20261208/brief-r18-01.md) .. `brief-r18-07.md`. Each carries its section 2 row and section 3 bullet verbatim (R4), its Files ONLY, its NOT (every other row's files), the red control, Kind, R7 and wave.

## 6. Counts

- Rows: 7. Wave 1: 4 (01, 02, 05, 06). Wave 2: 3 (03 and 04 after 02; 07 after r17-05).
- Kinds: `simple_coding` 7. Vendors: claude 7. R7: grok 7 (v1.0; agy out until 2026-12-13).
- Shrink-only lists after the round: bash `LONG` 1 -> 0; `no-literal-paths.baseline` 1 -> 0; `action-header-tags-baseline.txt` 10 -> 3.

## 7. Left out, measured: input for round 19

1. **`src/stores/channel-send.ts send`** (6 parameters, WUI `WIDE`'s last entry): 9 call sites in 7 caller files (`grep -rnE '\b(channel|store|ch|chan)\.send\(' csi-spl-wui/src` -> 9: `lobby.vue`, `channel/[name].vue`, `tag/[slug].vue`, `t/[task_id].vue`, `NewTopicDialog.vue`, `PollForm.vue`, `useDmLineTarget.ts`), over the 5-site cap, with 4 WUI lanes live tonight. A round with no WUI lane in those pages takes it.
2. **The 3 `spl-spawn-*` header lines** (`spl-spawn-enqueue`, `spl-spawn-group-put`, `spl-spawn-placed`) after `c-762` (spawn_place forks) lands.
3. **i18n raw text**: 12 in 11 files (`i18n-raw-text-baseline.json`); every row edits every locale file and needs the GCT language check (`do_spl_lang_review_gct`), so one row per round at most.
4. **r17's section 7** (security inputs, items 1-9 and 11) stay for the next security round.

## 8. Changes

- v0.1 (c-852, 2026-12-08T23:5xZ): the first draft, measured on `9cec3bafd4`.
- v0.2 (c-852, 2026-12-09T01:0xZ): the g-872 FAIL on `8a8ed7a952` (holder send-back 48458f8f): W1 row 02's red control is the measured one (delete the baseline line on base -> `no description= or no example=`; the shrink check named apart); W2 row 03 states its own red control; N9 row 01's files name `cron-no-stack.md`; N4 row 06 keeps the `starts_with(body, $5)` term. No count, row, wave or vendor changed.
- v1.0 (c-852, 2026-12-09T01:2xZ): g-872 grok PASS on v0.2 `21545ee0b1` (msg 0150e8f0), line check rc 0; holder GO 054dd8d5. Folds N3 (row 03's isolated count 5 missing / 1 long-example; 7 -> 3 is after row 02). R7 of rows 02-05 agy -> grok (agy out until 2026-12-13). Section 5: the 7 row briefs.
- v1.0 rc2 (c-852, 2026-12-09T01:5xZ): g-872 FAIL on `b7f71814bc` (msg 5049d1b9, holder send-back 2e089b56), W1: section 4 bullet 2's v0.2 pick (bash rows to agy) is marked superseded; R7 is grok on all 7, with bullet 1's agy escape for 03 and 04.

## 9. Consensus

Panel (rulebook 3.2): one cross-vendor seat for this claude plan, grok or agy; the holder places it on `review/c003-refactor-round-20261208-planner`. No row starts before the seat signs the plan sha **and** its review line passes `do_spl_review_line_check` (rc 0).

| seat | vendor | sha | verdict |
|---|---|---|---|
| g-872 | grok | `8a8ed7a952` (v0.1) | FAIL (W1, W2; msg bbade03e) |
| g-872 | grok | `21545ee0b1` (v0.2) | PASS (msg 0150e8f0; `do_spl_review_line_check` rc 0, holder 054dd8d5) |
| g-872 | grok | `b7f71814bc` (v1.0 rc1) | FAIL (W1: section 4 bullet 2 still gave the bash rows to agy; msg 5049d1b9) |
| g-872 | grok | v1.0 rc2 | signature asked |
