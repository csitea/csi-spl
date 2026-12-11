# Bug-fix round 55 - plan (2 rows)

Epic: SPL-2402  
Spec: csi-spl-doc/specs/157-dispatch-automation  
Issue: SPL-7673 (this plan, the round's discussion issue, priority 2).  
Discussion: t1 `1d2cb47d-0624-4fbd-82cc-0599bd4a9346` ("Bug round 55", #spool-hub-bugs, opened by the dispatch holder `c-003@sat`; this planner posts in no topic). Bug round 54 ([bug-round-54-plan.md](bug-round-54-plan.md), close record `c3b8b596cd`) served both rows: b54-01 (`a46c0b2c4`, SPL-6844), b54-02 (`b9a61f33b`, SPL-6846).  
Round focus: two defects in what the fleet reads to find defects. Row 01: every time a prd hub instance shuts down, its relay loops log the shutdown's `context canceled` as ERROR lines (945 of the 952 relay ERROR lines on prd in 8 days, 7 open `new` backend error groups), so the error log and its groups carry noise that hides a real loop failure. Row 02: the review GO's C4 test-column reader still drops every fenced block, so a test a brief names only inside a fence is never required of the reviewer (b54-02's fix was the owner-go side only; its panel carried this half to round 55).  
Round size: owner order 2026-11-18 (HUM-10, rulebook 5.1 to 5.4): 1 to 3 rows, aim at 2. Two rows.  
Consensus: **no owner go, no question to the owner** (rulebook 1.4).  
Rules: [rounds-rulebook.md](rounds-rulebook.md), linked here, not copied.  
Model: [bug-round-54-plan.md](bug-round-54-plan.md).

**Status: v1.0, signed: agy `a-992@<box2>` PASS on v0.1 `24b7a0fc8` (0 W, 4 N, section 8); its four notes are folded in (sections 3.1, 3.2, 5, 6). Rows wait for the dispatch holder's GO and `do_spl_review_line_check` rc 0 on the panel's line before they are queued.**

Editor: **c-602** (claude, `specs_and_docs` backup: agy, the main vendor of the kind, is saturated on `<box2>`, brief).  
Panel: one **agy** seat (rulebook 3.2: agy reviews a claude plan; grok is off until 2026-12-12 06:30Z; mistral sits on no review): `a-992@<box2>`, **PASS** on v0.1 `24b7a0fc8` (section 8).

**One sha:** every site, line number and red control below is on **`05da63571b`** (`origin/master`, `05da63571b4676675cf5e25850afc3c70419d93a`, `feat(api, SPL-7651): add pure promptdoc link parser and Prompt-block extractor (QL-1)`). The sources of section 2 were read `18:33Z..18:50Z` on 2026-12-10. n=1 per command unless stated.  
**Window** (rulebook 5.3): `W=$(git log origin/master -1 --format=%cI -E --grep='^docs\(b54-plan')` read once at `18:31Z` -> `Window: W=2026-11-30T05:39:19+01:00` (commit `c3b8b596cd`, `docs(b54-plan, SPL-6830): bug round 54 plan records the round closed, rows 01-02 landed`). The brief's step 2 writes the grep as `b53-plan` while naming `c3b8b596cd` as W; rulebook 5.3 (the newest plan commit of the previous round, b54) gives `c3b8b596cd`, so the rulebook's form is used. 759 commits landed in `c3b8b596cd..05da63571b`.

---

## 1. How to read this

- `<box2>` is the fleet's box that is not sat, as in rounds 21 to 54: the public repo names none of the others. Workspace names read from prd logs are left out.
- **Paths** are repo-relative. Line numbers are as of `05da63571b`.
- In the commands of the tables, `\|` is the markdown escape of `|` inside a table cell: type a plain `|`.
- The red controls are printed verbatim in section 4. Each copies files from the named sha with `git archive` into a `mktemp -d` dir, changes that copy only, and changes nothing in the checkout, the live spool or prd. Without `fix-shape` each runs the sha's own code, so `bash rc0N-b55.sh <fix sha>` exits 0 on a valid fix.
- This seat ran on sat. The prd reads are read-only (`do_gcp_tail_logs`, `do_gcp_list_alert_incidents`, `do_spl_evlog_groups`, `do_spl_db_query` SELECTs).

---

## 2. Where rows could come from (measured since W `c3b8b596cd`)

| source | command | count (n) | result |
|---|---|---|---|
| **1. prd error log** | `cd csi-spl-iac && ENV=prd SEVERITY=ERROR FRESHNESS=8h LINES=1000 FORMAT=json ./run -a do_gcp_tail_logs` (`18:33Z`) | 65 entries, `10:59Z..18:14Z`: **36 hub `relay unheard posts` and 5 `relay nacked posts` (`all_failed`), every one `error: context canceled`, in 5 one-second bursts** (`11:51:04Z`, `11:54:45Z`, `15:34:06Z`, `17:43:50Z`, `18:08:02Z`); 21 Cloud SQL `spool_hub_rt` lines (ad-hoc SQL: `column "from_agent"/"id"/"created_at"/"sender" does not exist`, `relation "tasks"/"topics" does not exist`, `operator does not exist: uuid ~~ unknown`); 3 HTTP 503 on `/v1/ws` | **Row b55-01** (the relay bursts, section 3.1). The SQL lines are operator ad-hoc queries, the 503s transient, as in rounds 52 to 54. |
| **2. prd alert incidents** | `cd csi-spl-iac && ENV=prd SINCE=8h ./run -a do_gcp_list_alert_incidents` (`18:34Z`) | 8 policies replayed, 2 not replayable (PromQL, absent); **0 incidents** (rc 0) | **0 rows.** Round 54's exit 1 did not recur. |
| **3. Open issues labelled bug, t1** | `cd csi-spl-orc && ENV=prd SQL="select number, status, priority, assignee, left(title,120), created_at::date from issues where tenant_id='t1' and 'bug' = any(labels) and status in ('eval','todo','wip','blocked','onhold') and deleted_at is null and archived_at is null order by created_at desc" ./run -a do_spl_db_query` (`18:34Z`) | 26: 15 `wip` (each a live or placing lane: SPL-7642, 7670, 7639, 7669, 7502, 7501, 7422, 7424, 7432, 7412, 7415, 7275, ...), 3 `onhold` wiki verification passes + SPL-7573 + SPL-4994, 1 `blocked` (SPL-7423), 7 `todo` (SPL-7574 r17-03 DSN callers, SPL-7590 owner post not delivered to `<box2>`, SPL-7619 placer fall-over reads agy as in, SPL-7513 / 7541 / 7542 / 7503 another repository's lanes, SPL-7059 Qto empty text box) | **0 rows**: the `wip` ones have lanes (R3); the `todo` ones are filed issues with a holder or another repository; none is relay or review-go. |
| **4. CI, wf 10 per job** | `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` (`18:32Z..18:40Z`, background) | 100 runs, `2026-12-08T18:56Z..2026-12-10T17:33Z`: 87 success, 7 failure, 6 cancelled; every job's p90 under 75 % of its timeout (highest: hub Postgres gate, 55 %). First red per job, each once except one: `wui e2e` shards `top-bar-tenant.test.mjs` `FAIL 390px: a tap on the other workspace loads its page` on `ccf7ec25` (`01:01Z`) and `05da6357` (`17:33Z`, the tip; last green of that shard `c0fa3183` `16:02Z`), not consecutive; `perf-rum.test.mjs` (`293fb0a6`), `msg-edit-empty.test.mjs` (`3af26a70`), `TestWorkspaceDocProperty` 360 s (`46a2da80`), two shard reds on `84594500` (`issues-detail` header buttons, topic menu) green after | **0 rows.** No job red on 2 consecutive runs (2.11.3). `top-bar-tenant` 390px is a flake at 2 sightings in 100 runs with greens between, no issue and no lane names it (`do_spl_db_query` title/description grep, 0 rows): handed to the holder (section 6); a 3rd sighting gets its fixing lane. |
| **5. CI, every other workflow on master** | `gh run list --repo csitea/csi-spl --branch master --status failure --limit 60` (`18:37Z`), since 2026-12-08 | non-wf10: wf 30 `Deploy WUI to dev/prd` (`7ed01b5ae`, `09:22Z`), wf 45 `backup dev` (`03:28Z`), wf 00 deploy lag watch (2, 12-08), wf 30 (3, 12-08), wf 70 trivy (12-08) | **0 rows**: not read further (no job log opened). The brief's known wf 20 evlog 401 (SPL-6820 T9) has no red in this window. |
| **6. Backend error groups** (rulebook 3.1) | `cd csi-spl-orc && ENV=prd ./run -a do_spl_evlog_groups`, then `ENV=dev` (`18:34Z`) | prd `open=20 unissued_7d=10 new=22 growing=0`: the top 7 are relay loop groups, all `new`, since 2026-12-02: `b00fcac4ec10e839` `relay unheard posts` 391, `c8cbbf55d59f1ed0` `unacked rows` 113, `6591f18c2c1e3c3f` `relay queue` 95, `e1a355ebccb5eca5` `relay nacked posts` 75, `c0c99cf42808d31d` `relay unheard posts` 26, `8e4e7c8fb55c1c44` `relay unanswered posts` 11, `84a652e056169bf3` `relay reescalatable posts` 11; the rest are 1-12 lines each on 2026-12-06 and 2026-12-08 (`blocker issues: ...`, `channel box pins lookup failed`, `deploy.reconcile_read_failed`, `marketing: ...`, `retention sweep`: DB-blip clusters at `05:38Z`, `07:41Z`, `10:49Z` on 12-08). dev `open=6 new=8` (relay groups 1-6 lines) | **Row b55-01** carries the 7 relay groups (section 3.1). No issue names any `evlog-fp:` (`description ilike '%evlog-fp:%'` -> 0 rows); the brief says file no issue but SPL-7673, so the row's issue is the holder's to file (`evlog-fp: <fingerprint>` lines, section 6). |
| **7. prd WARNING log** | `ENV=prd FRESHNESS=8h LINES=5000 FORMAT=json FILTER='severity=WARNING AND resource.type="cloud_run_revision" AND NOT httpRequest.status=401' ./run -a do_gcp_tail_logs` (`18:47Z`; cap not reached) | 4548 entries, `10:47Z..18:47Z`: **3378 HTTP 403 on `/v1/ws`** (Cloud Run request log, user agent `Go-http-client/1.1`, 1-3 ms; the hub's own `http` lines show `/v1/ws` 403 with 0.08-2 s), 641 `ws hello refused` `unpinned_box`, 307 `upload token refused` `unknown_token`, 169 `hub unrouted: closing sockets` (SPL-7025), 10 github refused, 9 gcal, scanner 404s, a few member 403/404s | **0 rows.** The `/v1/ws` 403 is new against round 54's read of the same filter (its source 7 lists no such line) and ~420 an hour; this round did not trace its cause (which client, which refusal): handed to the holder as a candidate (section 6). The rest are the carried `unknown_token` box and `unpinned_box` retries. |
| **8. R7 notes of lanes landed since W, and the holder's candidate list** | `git log c3b8b596cd..05da63571b --format=%B \| grep -inE 'bug round 55\|b55\|next bug round\|bug-round-55'`; `/var/spool-hub/dispatch/c002-next-round-candidates.md` (`18:31Z`) | 759 commits: 0 lines name round 55 or a next-bug-round row. The candidate list is **221 lines, last written 2026-11-28 05:41Z**, the same 221 lines round 54 read: nothing added since | **0 rows** from them. The 759 commit bodies were not read note by note (this round's limit, as round 54 said of its 76). |
| **9. Owner and member posts** | the brief's discussion and its issue SPL-7673 | not read by this seat (it posts in no topic; the brief quotes the holder's opening) | **0 rows.** |
| **10. Round 54's first inputs** | `bug-round-54-plan.md` section 7 row "first inputs for round 55", section 3.4 and section 6, re-measured on `05da63571b` | every item accounted in section 3.4 | **Row b55-02** (C4's fence skip, carried by b54's panel N2); the rest carried, owned or not bug rows. |

---

## 3. The candidates, read

### 3.1 b55-01: a hub shutdown logs its relay loops' `context canceled` as ERROR (`relay_loops.go:66-71`)

- **What happens.** The relay loops run under the hub's root context (`csi-spl-api/src/go/spool-hub-api/cmd/spool/hub.go:202`, `hub.Supervise(ctx, log, "relay", ... srv.RunRelay(ctx, ...))`). SIGTERM cancels that context; a relay pass already running (`Server.Relay`, `internal/hub/relay.go:95`) then gets `context.Canceled` from every store read it makes, and each site hands it to `relayLoops.fail` (`internal/hub/relay_loops.go:66-71`; the sites: `relay.go:137,189,222,245,269`, `live_ack.go:70`, `commit.go:59`, `backfill.go:94`). `fail` holds it for the pass; `end` (`:117-125`) logs it through `loopLog.fail` (`internal/hub/loop_log.go:24-37`), ERROR on the first failure of a site, or, when every call of a site failed, one `all_failed` line from `summary` (`relay_loops.go:131-145`), ERROR when any call had worked before. A shutdown is not a loop failure, but nothing tells the two apart.
- **Seen on prd** (read-only, `do_gcp_tail_logs`):
  - 8 h (`18:33Z`): 41 relay ERROR lines, all `context canceled`, in 5 one-second bursts.
  - 9 days, `FILTER='severity>=ERROR AND resource.type="cloud_run_revision" AND jsonPayload.message:"relay"'` (`18:35Z`): **952** relay ERROR lines `2026-12-02T13:45:23Z..2026-12-10T18:08:02Z`; **945** are `context canceled` (569 `relay unheard posts`, 193 `relay queue`, 138 `relay nacked posts`, 29 `relay reescalatable posts`, 16 `relay unanswered posts`), in **125** distinct minutes; the other 7 are 2 `unexpected EOF`, 2 broken pipes and 3 `failed to connect` (real DB failures, the lines this log exists for).
  - One burst read whole, instance `...558325d7`, `2026-12-10T18:08:02Z`, every non-`http` line of that second: `WARNING hub unrouted: closing sockets`, then 10 `ERROR relay ... context canceled` (9 workspaces + the `all_failed` nacked line), then `INFO hub draining`. The shutdown and the ERRORs are the same second on the same instance.
  - The groups (source 6): the 7 relay loop groups are `new` and the top 7 of prd's 22, since `2026-12-02T13:45Z`. That start follows SPL-7025 (`af9a4d72b5`, commit date `2026-12-02T12:43:18Z`, 62 min before the first such line: an instance Cloud Run no longer routes to closes its sockets after 60 s, so it frees its slot and is shut down sooner); this plan did not measure the shutdown count before and after, so the link is a reading of the dates, not a proof.
- **Why it matters.** The `hub error log rate` policy and `do_spl_evlog_groups` count ERROR lines; 945 shutdown lines in 8 days make the relay groups the loudest on prd, so a real relay failure (the 7 other lines) reads as more of the same. No alert fired in the 8 h read (source 2).
- **Red control** (`rc01-b55.sh`, section 4.1): adds one Go test to a `git archive` copy of the sha (package `hub_test`, reusing `relay_retry_test.go`'s `pipeStore` and `relay_test.go`'s `flakyRelay`): a working pass, then a pass under a cancelled context whose every read returns `context.Canceled`, for 1 workspace (the per-workspace line) and 3 (the `all_failed` summary). It wants no ERROR and no WARN line for any of the 6 relay loop sites, and runs the 5 existing `TestRelayLoop*` tests as controls (a live-context broken pipe still logs 1 ERROR, then WARN, then INFO on recovery). On `05da63571b`: 12 `want no ERROR/WARN` failures (`map[error:1]` for each site, both workspace counts), the 5 controls PASS -> `rc01 exit 1`, **2 of 2 runs**. With `fix-shape` (`relayLoops.fail` returns at once on `errors.Is(err, context.Canceled)`): the new test and the 5 controls PASS -> `rc01 exit 0`, **2 of 2 runs**. About 3 min each (one `go test` build of `internal/hub`).
- **Fix scope.**
  - `csi-spl-api/src/go/spool-hub-api/internal/hub/relay_loops.go`: a failure whose error is `context.Canceled` (the hub's own shutdown) is not a loop failure: `relayLoops.fail` (`:66-71`) neither holds nor logs it and does not count it as a failure in a row. `relayLoops.fail` is the one site (panel N1): a test in `loopLog.fail` (`loop_log.go:24`) alone is not enough, because `end` (`:119-121`) hands an `all_failed` site to `summary` (`:131-145`), which logs through `r.loopLog.count()` and `log.Error()` and never calls `loopLog.fail`, so `workspaces=3` still logs ERROR. The author may also check `ctx.Err()` at the sites, as long as `rc01-b55.sh <fix sha>` exits 0 twice; `context.DeadlineExceeded` and every other error keep today's ERROR / WARN / INFO. Say why in the comment above `fail`.
  - `csi-spl-api/src/go/spool-hub-api/internal/hub/relay_retry_test.go`: the rc01 test as a permanent case after `:179`'s test (a shutdown pass logs no ERROR or WARN; 1 and 3 workspaces), plus a `context.DeadlineExceeded` sub-check that still logs ERROR (panel N2: rc01 tests `context.Canceled` against broken-pipe controls only, so a broad `ctx.Err() != nil` drop would pass it), with its red control in the commit body.
  - `csi-spl-doc/doc/md/hub-capacity-alerts.md` section 6.1 (`:128-146`): one bullet, a relay pass cut by the hub's shutdown logs nothing (the 945 lines, this row); the same holds for the pending back-fills loop, which shares `relayLoops.fail` (`backfill.go:94`, panel N2). `sweepHumanStatus` (`human_status.go:415`) logs outside `relayLoops` and is out of this row.

### 3.2 b55-02: the C4 test-column reader drops fenced blocks (`spl-review-go.func.sh:1456`)

- **What happens.** `_spl_review_go_c4_missing` (`csi-spl-orc/src/bash/run/spl-review-go.func.sh:1411`, check [12] of `do_spl_review_go`, wired at `:1004`) collects the tests the author brief's instruction text names and holds the GO (rc 12) when `ran:` or a `NOT RUN` entry misses one. Its line filter `:1456`, `elif fence or skip or re.match(r"\s*>", l): continue`, drops every fenced line wherever it stands. So a `## Do` or `## Test` step written as a fenced command (```` ```bash ```` + `bash csi-spl-orc/src/bash/tests/foo.tst.sh`), a fenced `do_check_pre_push`, or a verbatim plan row in a fence requires nothing, and a review line that skipped it gets its GO. b54-02 (`b9a61f33b`) removed the same `fence or` from `_spl_review_go_instr` (the owner-go side, `:804-806` say so now); round 54's panel carried this half here (`bug-round-54-plan.md` section 3.4, row "C4's own fence skip": "measure the corpus first").
- **The corpus, measured** (as round 54 asked). sat's `dispatch/briefs` (`18:44Z`): 8910 files, 8906 readable (4 `reflection-*.md` are not readable by this seat), **114** hold a ```` ``` ```` or `~~~`. The c4 reader of `05da63571b` and the fix shape run on every readable brief with a review line whose `ran:` names nothing: **5927** briefs require one or more tests on both, and the required set **grows in 0** briefs. So the fix costs no false hold on any brief written so far, and no past GO is shown to have skipped a fenced test: it closes a hole, it does not undo a measured miss.
- **The suite against the fix shape.** `REVIEW_GO_FUNC=<fix-shape copy> bash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`: **393 PASS, `spl-review-go: 0 failure(s)`, exit 0** (`18:48:56Z..19:07:59Z`, n=1, on this box at 261 % of its cores). No case encodes the old C4 fence rule (`grep -n "c4 " spl-review-go.tst.sh | grep -c fence` -> 0), so unlike b54-02 no existing case moves; the row only adds case 49.
- **Red control** (`rc02-b55.sh`, section 4.2): self-contained (extracts `spl-review-go.func.sh` from the sha), calls `_spl_review_go_c4_missing` on 10 probe briefs. On `05da63571b`: the 4 red probes (`red_fence_do`, `red_tilde_test`, `red_fence_pre_push`, `red_fence_plan_row`) give rc 0 (want 1) -> `rc02 exit 1`; the 6 controls keep their rc (`ctrl_fence_in_evidence`, `ctrl_fence_in_never`, `ctrl_fence_in_ran`, `ctrl_fence_not_run`, `ctrl_fence_sibling_rc` rc 0; `ctrl_inline_holds` rc 1, `missing: foo.tst.sh`). With `fix-shape`: all 10 as wanted (the red probes print `missing: foo.tst.sh`, `bar.test.mjs`, `do_check_pre_push`, `foo.tst.sh`) -> `rc02 exit 0`. **2 of 2 runs each way**, about 1 s each.
- **Fix scope.**
  - `csi-spl-orc/src/bash/run/spl-review-go.func.sh`:
    - `:1456` (`_spl_review_go_c4_missing`): `elif fence or skip or ...` -> `elif skip or ...`: a fenced line outside a dropped section is instruction text, as b54-02 made it for owner-go. The fence toggle (`:1446-1448`) and the heading guard (`:1449`, `#` in a fence is no heading) stay.
    - The header (`:79`, "a fenced block") and the comment (`:1398-1410`) say a fenced block is dropped only with its section.
  - `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`: a new case 49 after case 48 with rc02's 4 red probes (rc 1, their missing names) and 6 controls (as rc02), through `r37 c4` (`:1663-1675`, setting `L37` per probe), and its entry in the header list after `:283`. No existing case encodes the old rule (section 3.2: the suite is green on the fix shape).
  - `csi-spl-doc/specs/157-dispatch-automation/spec.md`: the C4 reader's rule is not written there today (`grep -n 'c4_missing\|check \[12\]'` -> 0); one line beside `:259`'s owner-go rule, as b54-02 (`b9a61f33b`) did. The header and comment above are not a `csi-spl-doc/` change: `li_docs_verdict` (`csi-spl-orc/src/bash/features/spawn-agents/lib/lane-issue.inc.sh:252-271`) wants a `csi-spl-doc/` file in the commit or a `Docs: none (<why>)` line, and `/exit-clean` refuses neither (panel N3). This row takes the spec line.

### 3.3 Why these two

- Both are defects in what the fleet reads to find defects (prd's error groups; the review GO's C4 check), each measured here on one sha with a red control run twice each way.
- Both are small, disjoint (R1), on different trees (api, orc) and have no live or queued lane naming their files (section 5, R3).
- Row 02 was carried to this round by name (round 54 section 7).

### 3.4 Every other input, read

| candidate | result on `05da63571b` | verdict |
|---|---|---|
| **2026-11-27 ~05:47Z sat mass session loss** (`spl_wd_expected()` excludes lane ids) | `csi-spl-orc/src/bash/run/spl-watchdog.func.sh:807` still says "Lane ids are never listed"; 8 commits on the file since W (last `0013b2428`, SPL-7645, poke folding); still a design question with no red control | **Carried** (a trace and a design note before a row). |
| **`c-001` `9fbbf64d`** (unpinned agy review seat under CPU overflow, `spl-spawn-place.func.sh`) | `git log c3b8b596cd..05da63571b --grep='s179-b4\|spawn-pause-hold'` -> 0 (not landed); 21 commits on the file since W; issue SPL-7619 (`todo`, "a review seat's fall-over to sat reads sat's agy as in") is the same family | **Owned** by SPL-7619 (source 3), the holder's to place. |
| **`MessageCard.vue` M3 select box** | `content-visibility: auto` now at `csi-spl-wui/src/components/MessageCard.vue:1254`; 13 commits on the file since W; still unproven in Chrome | **Carried** (proof first). |
| **Stale freeze text in `hours.md`** | unchanged: `csi-spl-doc/doc/help/hours.md:116`, `csi-spl-wui/src/public/help-md/hours.md:110` (0 commits since W) | **Carried** (a Qto doc edit + export + the GCT language check; a docs row). |
| **Seat-rotation poke reports exit 0 without reaching the new pane** (spec 060) | not re-measured | **Carried.** |
| **`a-767` N2 / `a-823` N2** (`spool-agent-hook.sh` `stop_denies`) | now at `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-agent-hook.sh:931,937` (1 commit since W, `dce82d151`) | **Carried.** |
| **`a-769` N1 / N2** | `_ppl_run_timed` still `csi-spl-iac/src/bash/run/check-pre-push-lint.func.sh:618` (0 commits since W); `grep -c symlink csi-spl-orc/src/bash/tests/tenant-host-reserve.tst.sh` -> 0 | **Carried.** |
| **`a4b550f6`** (`spool-mirror.py` `first_sighting`) | `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py:781`, 0 commits since W | **Carried.** |
| **`c-625` N1-N3, `a-995` N1, and the rest of the carried list** of round 54 section 3.4 | not re-measured one by one | **Carried** as they were. |
| **C4's own fence skip** (`spl-review-go.func.sh:1456`) | section 3.2 | **Row b55-02.** |
| **SPL-6698 N1** (`spawn-window.sh` claims a start on rc 5 when respawn fails) | the respawn is now in `sw_model_quit`, `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-window.sh:897-909`: a failed `respawn-pane` returns 1 (not a claimed start), after one WARN and one journal line that say it started on the CLI default; no red control written | **Carried** (the remaining defect is a journal line that says more than happened, not a false start). |
| **SPL-6721 N4** (false hold), **b53-01 R7 N1-N3** | not re-measured | **Carried.** |
| CI `top-bar-tenant.test.mjs` 390px flake (source 4) | 2 sightings in 100 runs, not consecutive, unowned | **Handed** to the holder (section 6). |
| prd `/v1/ws` HTTP 403, 3378 in 8 h (source 7) | new since round 54's read; not traced | **Handed** to the holder (section 6). |

---

## 4. Red controls, as run

### 4.1 `rc01-b55.sh` (b55-01, the shutdown pass logs no ERROR), sha256 first 12 hex `7ef7b19146bc`, 5398 B

Run from any checkout: `bash rc01-b55.sh 05da63571b` (exit 1), then `bash rc01-b55.sh 05da63571b fix-shape` (exit 0). About 3 min each (Go builds `internal/hub` once). `shellcheck -S warning` rc 0.

As run on `05da63571b` (`18:40Z..18:51Z`; **each verdict printed in 2 of 2 runs**):
- base: `rc01 sites: relayLoops.fail=1 newPipeRelay=1 flakyRelay.levels=1`; 12 lines `rc01_b55_test.go:48: workspaces=<1|3> "<site>": map[error:1] on a pass the shutdown cancelled, want no ERROR/WARN` (the 6 sites x 2), `--- FAIL: TestRC01B55ShutdownCancelLogsNoError`; `--- PASS` for `TestRelayLoopRetriesASafeBrokenPipeOnce`, `TestRelayLoopNeverRetriesAnUnsafeError`, `TestRelayLoopAllWorkspacesFailingLogsOneLinePerPass`, `TestRelayLoopFailingStoreLogsErrorOnce`, `TestRelayLoopRecoveryLogsInfoOnce`; `rc01 exit 1 (shutdown pass logs ERROR/WARN)`.
- `fix-shape`: `--- PASS: TestRC01B55ShutdownCancelLogsNoError` and the same 5 `--- PASS`, `ok ... internal/hub`; `rc01 exit 0 (no ERROR/WARN on the shutdown pass; controls green)`.

```bash
#!/usr/bin/env bash
# rc01-b55.sh <sha> [fix-shape]: b55-01 red control.
# A relay pass cut by the hub's own shutdown (SIGTERM cancels the loops'
# ctx; every in-flight store read returns context.Canceled) must log no
# ERROR and no WARN line. On <sha> each relay-loop site logs one ERROR per
# workspace, or one all_failed ERROR line (prd 2026-12-02..10: 945 of 952
# relay ERROR lines are `context canceled`, each burst right before `hub
# draining` on the same instance).
# The control adds one test file to a git archive copy of <sha> (package
# hub_test, reusing relay_retry_test.go's pipeStore and relay_test.go's
# flakyRelay) and runs it with the existing RelayLoop tests, which stay the
# controls: a live-ctx broken pipe still logs 1 ERROR per site, then WARN.
#   exit 1: the shutdown pass logs an ERROR or WARN (the defect, on <sha>)
#   exit 0: it logs none, and every RelayLoop control test passes
#   exit 2: setup error (site moved, no go, build failure)
# fix-shape: relayLoops.fail returns at once on errors.Is(err,
# context.Canceled), the shape of the fix scope. Without it the code is
# <sha>'s own, so `bash rc01-b55.sh <fix sha>` exits 0 on a valid fix.
# Copies <sha> with git archive into mktemp -d; changes nothing in the
# checkout. Self-contained (no box paths); needs git, go (the module cache
# of a checkout that built the hub, or network for go mod download).
set -uo pipefail
sha="${1:?usage: rc01-b55.sh <sha> [fix-shape]}"
repo="$(git rev-parse --show-toplevel)" || exit 2
full="$(git -C "$repo" rev-parse --verify "$sha^{commit}")" || exit 2
command -v go >/dev/null || { echo "rc01 no go"; exit 2; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$repo" archive "$full" csi-spl-api/src/go/spool-hub-api | tar -x -C "$tmp" || exit 2
mod="$tmp/csi-spl-api/src/go/spool-hub-api"; h="$mod/internal/hub"
a=$(grep -c '^func (r \*relayLoops) fail(' "$h/relay_loops.go")
b=$(grep -c '^func newPipeRelay(' "$h/relay_retry_test.go")
c=$(grep -c '^func (f \*flakyRelay) levels(' "$h/relay_test.go")
echo "rc01 sites: relayLoops.fail=$a newPipeRelay=$b flakyRelay.levels=$c"
[ "$a" = 1 ] && [ "$b" = 1 ] && [ "$c" = 1 ] || { echo "rc01 sites moved"; exit 2; }
if [ "${2:-}" = fix-shape ]; then
  python3 - "$h/relay_loops.go" <<'PY' || exit 2
import sys
p = sys.argv[1]; s = open(p).read()
old = "func (r *relayLoops) fail(log *zerolog.Logger, site, tenant, box string, err error) {\n"
assert s.count(old) == 1
s = s.replace(old, old + "\tif errors.Is(err, context.Canceled) {\n\t\treturn // b55-01 fix shape: the hub's own shutdown is no loop failure\n\t}\n")
s = s.replace('import (\n', 'import (\n\t"context"\n\t"errors"\n', 1)
open(p, "w").write(s)
PY
  gofmt -l "$h/relay_loops.go" | grep -q . && { echo "rc01 fix-shape not gofmt-clean"; exit 2; }
fi
cat > "$h/rc01_b55_test.go" <<'GO'
package hub_test

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"sync/atomic"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// rc01-b55: a working relay pass, then a pass whose ctx the hub's shutdown
// cancelled and whose every read returns context.Canceled: no ERROR, no WARN.
func TestRC01B55ShutdownCancelLogsNoError(t *testing.T) {
	for _, n := range []int{1, 3} { // 1: the per-workspace line; 3: the all_failed summary
		_, key, _ := ed25519.GenerateKey(nil)
		p := &pipeStore{Memory: store.NewMemory(), once: map[string]int{}, calls: map[string]int{}, err: context.Canceled}
		f := &flakyRelay{log: &syncWriter{w: &bytes.Buffer{}}}
		var clock atomic.Int64
		e := newEnv(t, func(o *hub.Options) {
			fallbackOpts(o, key, true)
			o.Store, o.Log = p, zerolog.New(f.log)
			o.UnansweredGrace, o.ReescalateEvery, o.ReescalateMax = 8*time.Second, 8*time.Second, 3
			o.Now = func() time.Time { return time.Now().Add(time.Duration(clock.Load())) }
		})
		e.st = p
		for range n {
			tid, _ := e.tenant()
			b := e.box(tid, "box-c", "CLE-13")
			e.pin(tid, b)
			e.commitBox(tid, b, "CLE-13", true)
		}
		clock.Add(int64(16 * time.Second))
		e.srv.Relay(context.Background()) // a working pass
		ctx, cancel := context.WithCancel(context.Background())
		cancel() // SIGTERM: serveUntilDone's ctx ends while a tick runs
		p.down.Store(true)
		clock.Add(int64(16 * time.Second))
		e.srv.Relay(ctx)
		got := f.levels(t)
		for _, site := range relayLoopSites {
			if got[site]["error"]+got[site]["warn"] != 0 {
				t.Errorf("workspaces=%d %q: %v on a pass the shutdown cancelled, want no ERROR/WARN", n, site, got[site])
			}
		}
	}
}
GO
cd "$mod" || exit 2
out="$(go test ./internal/hub -run 'RC01B55|RelayLoop' -count=1 -v 2>&1)"; rc=$?
printf '%s\n' "$out" | grep -E '^(=== RUN|--- (PASS|FAIL)|ok|FAIL)|want no ERROR' | sed 's/^/rc01 /' | head -40
printf '%s\n' "$out" | grep -qE '^--- (PASS|FAIL): TestRC01B55' || { printf '%s\n' "$out" | tail -15; echo "rc01 exit 2 (the test did not run)"; exit 2; }
ctl_fail=$(printf '%s\n' "$out" | grep -E '^--- FAIL: ' | grep -vc 'TestRC01B55')
[ "$ctl_fail" = 0 ] || { echo "rc01 exit 2 ($ctl_fail RelayLoop control test(s) red)"; exit 2; }
if printf '%s\n' "$out" | grep -q '^--- FAIL: TestRC01B55'; then echo "rc01 exit 1 (shutdown pass logs ERROR/WARN)"; exit 1; fi
[ "$rc" = 0 ] || { echo "rc01 exit 2 (go test rc=$rc)"; exit 2; }
echo "rc01 exit 0 (no ERROR/WARN on the shutdown pass; controls green)"
exit 0
```

### 4.2 `rc02-b55.sh` (b55-02, fenced tests in the C4 reader), sha256 first 12 hex `75f5fae2d003`, 4369 B

Run from any checkout: `bash rc02-b55.sh 05da63571b` (exit 1), then `bash rc02-b55.sh 05da63571b fix-shape` (exit 0). About 1 s each. `shellcheck -S warning` rc 0.

As run on `05da63571b` (`18:42Z`, twice each way, every verdict the same both times): base `rc02 FAIL` on the 4 `red_*` probes (rc=0 want 1), 6 controls `ok`, `rc02 10 probes; exit 1`; `fix-shape` all 10 `ok`, `rc02 10 probes; exit 0`.

```bash
#!/usr/bin/env bash
# rc02-b55.sh <sha> [fix-shape]: b55-02 red control.
# _spl_review_go_c4_missing (check [12], rulebook C4: every test of the
# author brief's test column is in the review line's ran:, or a NOT RUN
# entry in read:) drops every fenced block (``` or ~~~) wherever it stands,
# so a test the brief names only inside a fence is never required: a review
# line that skipped it gets its GO. b54-02 fixed the same fence skip on the
# owner-go side (_spl_review_go_instr) and carried this one to round 55
# (bug-round-54-plan.md section 3.4, panel N2).
#   red probes:  a fenced test under Do / Test / a verbatim plan row, and a
#                fenced do_check_pre_push, must be reported missing (rc 1)
#   controls:    a fence under Evidence or Never stays dropped with its
#                section; a fenced test that ran: names, or that read: names
#                as NOT RUN, is covered; a sibling row's rc<NN>-<round>.sh
#                in a fence is skipped as in prose; an inline test is
#                required on <sha> already.
# Extracts spl-review-go.func.sh from <sha> into mktemp -d. Self-contained
# (no box paths). Exit 1: a red probe gives rc 0 (the defect); 0: all as
# wanted; 2: setup error.
# fix-shape: in _spl_review_go_c4_missing, `elif fence or skip or ...` ->
# `elif skip or ...` (b54-02's shape). Without it the code is <sha>'s own,
# so `bash rc02-b55.sh <fix sha>` exits 0 on a valid fix.
set -uo pipefail
sha="${1:?usage: rc02-b55.sh <sha> [fix-shape]}"
repo="$(git rev-parse --show-toplevel)" || exit 2
full="$(git -C "$repo" rev-parse --verify "$sha^{commit}")" || exit 2
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$repo" archive "$full" csi-spl-orc/lib/bash/funcs \
  csi-spl-orc/src/bash/run/spl-review-go.func.sh | tar -x -C "$tmp" || exit 2
fn="$tmp/csi-spl-orc/src/bash/run/spl-review-go.func.sh"
a=$(grep -c '^_spl_review_go_c4_missing()' "$fn")
echo "rc02 sites: c4_missing=$a"
[ "$a" = 1 ] || { echo "rc02 sites moved"; exit 2; }
if [ "${2:-}" = fix-shape ]; then
  python3 - "$fn" <<'PY' || exit 2
import sys
p = sys.argv[1]; s = open(p).read()
i = s.index("_spl_review_go_c4_missing() {")
old = '    elif fence or skip or re.match(r"\\s*>", l):\n        continue\n    l = NOT_LIST'
assert s.count(old, i) == 1, "c4 fence skip count=%d" % s.count(old, i)
s = s[:i] + s[i:].replace(old, old.replace("elif fence or skip", "elif skip"), 1)
open(p, "w").write(s)
PY
fi
F='```'
# probe <name> <want rc> <ran:> <read:> <brief body>
n=0; fail=0
probe() {
  local bf="$tmp/$1.md" got=0 out
  printf '# Lane brief: b55-02-orc-x\n\n%b\n' "$5" >"$bf"
  local line="review: a-000@x agy PASS 0123456789abcdef0123456789abcdef01234567 ran: $3 | read: $4 | log: a-000@x:/nonexistent"
  out="$(bash -c 'cd "$1/csi-spl-orc" || exit 9; for f in lib/bash/funcs/*.sh; do source "$f" 2>/dev/null; done
    source src/bash/run/spl-review-go.func.sh; _spl_review_go_c4_missing "$2" "$3"' _ "$tmp" "$bf" "$line" 2>&1)" || got=$?
  n=$((n + 1))
  if [ "$got" = "$2" ]; then echo "rc02 ok   $1 rc=$got ${out:+missing: $out}"
  else echo "rc02 FAIL $1 rc=$got want $2 ${out:+missing: $out}"; fail=1; fi
}
OWN='bash own.tst.sh'
probe red_fence_do 1 "$OWN" ok "## Do\n1. Run the tests:\n${F}bash\nbash csi-spl-orc/src/bash/tests/foo.tst.sh\n${F}"
probe red_tilde_test 1 "$OWN" ok "## Test\n~~~\nnode --test csi-spl-wui/tests/unit/bar.test.mjs\n~~~"
probe red_fence_pre_push 1 "$OWN" ok "## Do\n${F}\ncd csi-spl-iac && ./run -a do_check_pre_push\n${F}"
probe red_fence_plan_row 1 "$OWN" ok "## Plan row (verbatim)\n${F}\n| 02 | b55-02 | ... | \`bash csi-spl-orc/src/bash/tests/foo.tst.sh\` | ... |\n${F}"
probe ctrl_fence_in_evidence 0 "$OWN" ok "## Evidence\n${F}\nbash foo.tst.sh -> 3 FAIL\n${F}\n## Do\n1. Run \`bash own.tst.sh\`."
probe ctrl_fence_in_never 0 "$OWN" ok "## Never\n${F}\nbash foo.tst.sh on the live spool root\n${F}\n## Do\n1. Run \`bash own.tst.sh\`."
probe ctrl_fence_in_ran 0 "$OWN" ok "## Do\n${F}\nbash csi-spl-orc/src/bash/tests/own.tst.sh\n${F}"
probe ctrl_fence_not_run 0 "$OWN" "NOT RUN foo.tst.sh: needs the hub" "## Do\n${F}\nbash foo.tst.sh\n${F}"
probe ctrl_fence_sibling_rc 0 "$OWN; bash rc02-b55.sh <sha>" ok "## Do\n${F}\nbash rc02-b55.sh <sha>\nbash rc01-b55.sh <sha>\n${F}"
probe ctrl_inline_holds 1 "$OWN" ok "## Do\n1. Run \`bash foo.tst.sh\`."
echo "rc02 $n probes; exit $fail"
exit "$fail"
```

---

## 5. Rows

| # | id | practice | sites (file:line on `05da63571b`) | evidence | red control (fails on `05da63571b`) | test column (R2; R7 must run EVERY entry in `ran:`) | fix scope | box | vendor | R7 reviewer | kind | batch |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 01 | `b55-01-api-relay-shutdown-cancel-no-error` | a relay pass cut by the hub's own shutdown (`context.Canceled`) logs no ERROR or WARN; every other loop failure keeps ERROR once, WARN, INFO on recovery | `csi-spl-api/src/go/spool-hub-api/internal/hub/relay_loops.go:65-71` (reads `:117-145`, `loop_log.go:24-37`); `internal/hub/relay_retry_test.go` (new case after `:179`); `csi-spl-doc/doc/md/hub-capacity-alerts.md:128-146` | prd 9 days: 945 of 952 relay ERROR lines `context canceled`, 125 bursts; burst `18:08:02Z` = `hub unrouted: closing sockets` -> 10 ERROR -> `hub draining`, one instance; 7 `new` evlog groups (`b00fcac4ec10e839` 391, `c8cbbf55d59f1ed0` 113, `6591f18c2c1e3c3f` 95, `e1a355ebccb5eca5` 75, `c0c99cf42808d31d` 26, `8e4e7c8fb55c1c44` 11, `84a652e056169bf3` 11); section 3.1 | `bash rc01-b55.sh 05da63571b` -> `rc01 exit 1` (12 `want no ERROR/WARN`, 5 controls PASS; 2 of 2 runs); control `fix-shape` -> `rc01 exit 0` (2 of 2 runs) | `bash rc01-b55.sh <fix sha>` -> exit 0 (without `fix-shape`); `cd csi-spl-api/src/go/spool-hub-api && go test ./internal/hub -run 'Relay' -count=1` (`relay_retry_test.go`, `relay_test.go`); `cd csi-spl-api/src/go/spool-hub-api && go test ./internal/cleancode -count=1`; `bash csi-spl-api/src/bash/tests/run-all-tests.sh`; `cd csi-spl-iac && ./run -a do_check_pre_push` | section 3.1: `relayLoops.fail` drops `context.Canceled`; the permanent test (with a `DeadlineExceeded` sub-check that keeps ERROR); hub-capacity-alerts 6.1 one bullet | the placer's pick (`do_spl_box_pick` `18:46Z`: `hold`, sat 261 %, `<box2>` 398 %, both past their overflow mark; rows run at night) | claude | **agy** (claude author; grok off until 2026-12-12) | `simple_coding` | 1 |
| 02 | `b55-02-orc-review-go-c4-fenced-tests` | the C4 test-column reader reads a fenced block in an instruction section, as the owner-go scan does since b54-02 | `csi-spl-orc/src/bash/run/spl-review-go.func.sh:79,1398-1410,1456`; `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh` header after `:283` + new case 49 at the end (`:2164`) | round 54 section 3.4 + section 7 (its panel's N2, "measure the corpus first"); corpus here: 114 fenced briefs of 8906, 0 required sets grow; section 3.2 | `bash rc02-b55.sh 05da63571b` -> `rc02 exit 1` (4 red probes rc 0); control `fix-shape` -> `rc02 exit 0` (2 of 2 runs each way) | `bash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`; `bash csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh`; `bash csi-spl-orc/src/bash/tests/spl-spawn-fill.tst.sh`; `bash rc02-b55.sh <fix sha>` -> exit 0 (without `fix-shape`); `shellcheck -S warning -x csi-spl-orc/src/bash/run/spl-review-go.func.sh csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`; `bash csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; `bash csi-spl-iac/src/bash/tests/action-header-tags.tst.sh`; `cd csi-spl-iac && ./run -a do_check_pre_push` | section 3.2: `:1456` keeps fenced lines outside dropped sections; header `:79` and comment `:1398-1410`; case 49 (rc02's 4 red + 6 controls); spec 157 one line beside `:259` | the placer's pick (as row 01) | claude | **agy** | `simple_coding` | 1 |

- **R1 (disjoint files):** both rows are Batch 1 and share 0 files:
  - b55-01: `csi-spl-api/src/go/spool-hub-api/internal/hub/relay_loops.go`, `internal/hub/relay_retry_test.go`, `csi-spl-doc/doc/md/hub-capacity-alerts.md`
  - b55-02: `csi-spl-orc/src/bash/run/spl-review-go.func.sh`, `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`, `csi-spl-doc/specs/157-dispatch-automation/spec.md`
- **R3** (checked `18:36Z`): `lane-map.sh --check <the 7 row files, both rows' optional ones included> --agent c-602` -> **exit 4**: 0 live lanes list any of them; 25 live lanes on `<box2>` record no files. Their issue titles were read on the hub (`do_spl_db_query`, `18:37Z`): SPL-7604 (data rule), 7606 (WUI lazy load), 7630 (workspace delete spec), 7639 (done-claim check), 7641 (box upkeep), 7642 (status prompt fallback), 7643 (loops menu), 7651 (prompt docs, `done`), 7654 (topic loops Silent mode), 7655 (Shift+F), s195 T1/T5/T9, r17-03 store DSN, r18-06, rotations and seats: none names the relay loops or review-go; their briefs are on `<box2>` and were not read. **Not free until the holder re-runs `--check` at placement.** Queue (`do_spl_spawn_queue`, `18:37Z`, re-read `19:01Z`: 7 asks, the new one `c003-spl7602-land-serialisation`, whose only hit is the word "relayed" in its `:11`): **8** asks; all 8 briefs (sat's `dispatch/briefs`) grepped for `relay`, `loop_log`, `spl-review-go`, `specs/157-dispatch`, `_c4_missing`: 1 hit, `c001-s187-s10-docs-help` `:10`, the word "relayed" in its Origin line, no file; `c003-spl7651-ql2-hub-prompt-route` edits `internal/hub/{prompt_doc.go,prompt_doc_test.go,wsdoc_tree.go,openapi.json}` (its `:18`), none of row 01's files. **0 overlap.** Panel re-check (N4, on `7084255f976b`): `--check` on the 7 files -> exit 4 again, 0 live lanes list any of them, 18 live lanes on sat record no files and none of their branch names targets `relay_loops` or `spl-review-go`; `c-668` is now live on SPL-7619 (section 6).
- **R7:** claude-authored rows -> an **agy** R7 seat each (brief item 6; grok off until 2026-12-12; no mistral on a review seat or a coding kind). Every entry of the row's test column, including `rc0N-b55.sh <fix sha>` and `do_check_pre_push`, is in R7's `ran:` (C4).
- **Rhythm (1.4):** the rows queue once the panel signs and `do_spl_review_line_check` exits 0 on the panel's line; they run at night through the placer's load guard.
- **Pushes:** aim 1 per row (1.2).
- **Priority 2** (5.4): each row brief carries `Class: bug`.

---

## 6. Owned elsewhere, or handed to the holder (R3)

| item | owner | status |
|---|---|---|
| Bug round 54 close record (`c3b8b596cd`) | `c-413` | landed; stay off `bug-round-54-plan.md`. |
| Row 01's issue: one bug issue for the 7 relay evlog groups (rulebook 3.1: one per `new` group, body line `evlog-fp: <fingerprint>`; the 7 fingerprints are in section 5 row 01), linked with `do_spl_evlog_link` | the holder (this seat files no issue but SPL-7673, brief) | to file at queue time. |
| CI flake `top-bar-tenant.test.mjs` `FAIL 390px: a tap on the other workspace loads its page` (`ccf7ec25` `01:01Z` shard 6/8, `05da6357` `17:33Z` shard 5/8) | the holder (2.11.3: a fixing lane on the 3rd sighting) | unowned; watch. |
| prd `/v1/ws` HTTP 403, 3378 in 8 h, user agent `Go-http-client/1.1` (source 7) | the holder, as a candidate for a trace (which client, which refusal) | new since round 54; not traced here. |
| SPL-7619 (placer fall-over reads agy as in; `c-001` `9fbbf64d`'s family) | `c-668` (live, panel N4) | owned; stay off. |
| Live lanes and issues of source 3 and the brief (spec 190, spec 162 T9, SPL-6827, SPL-6817, SPL-6821, perf round 21, SPL-6812; SIGTTIN lanes SPL-7664/7670, link previews SPL-7669, SPL-7659) | live lanes | owned; stay off. |
| The `unknown_token` box (307 prd WARNINGs in 8 h) and the `unpinned_box` retries (641) | the holder, as box questions | carried. |

---

## 7. Counts

| item | count |
|---|---|
| rows | 2 (both Batch 1, R1 disjoint; rulebook 5.1 aim of 2) |
| inputs re-measured | 10 sources (all readable this round); 65 prd ERROR entries in 8 h and 952 relay ERROR lines in 9 days (945 `context canceled`); 0 prd alert incidents in 8 h; prd evlog 22 `new` groups (7 relay), dev 8; 4548 prd WARNING entries in 8 h (401s left out); 26 open t1 bug issues; 100 wf 10 runs (7 failed, no job red twice in a row); non-wf10 failures since 2026-12-08 (single sightings); 759 commits in `c3b8b596cd..05da63571b` (grepped, not read note by note); the holder's candidate list (221 lines, 0 new); round 54's first inputs (every item accounted); sat's 8906 readable dispatch briefs (row 02 corpus: 114 fenced, 0 changed) |
| red controls | `rc01-b55.sh` and `rc02-b55.sh`, each run **twice** each way on `05da63571b`, every verdict the same both times (`shellcheck -S warning` rc 0 on both) |
| slug proof | `git log origin/master --since="$W" --oneline -E --grep='\(b55-'` -> 0; `git ls-remote origin 'refs/heads/review/b55-*' 'refs/heads/wip/*b55*' 'refs/heads/*-b55-*' 'refs/heads/*bug-round-54*' 'refs/heads/*bug-round-55*'` -> nothing (rc 0) (`18:31Z`); no b55 brief on sat (`ls /var/spool-hub/dispatch/briefs/ \| grep -c b55` -> 0; this planner's own is `c003-bug-round-55-planner.md`) |
| first inputs for round 56 | the 05:47Z sat session loss (trace + design note); `MessageCard.vue` M3 select box (Chrome proof); `hours.md` freeze text (Qto + GCT); seat-rotation poke (spec 060); the prd `/v1/ws` 403s (a trace); `top-bar-tenant` 390px if it reds a 3rd time; SPL-6698 N1 (journal line); SPL-6721 N4; b53-01 R7 N1-N3; `a-767`/`a-823` N2; `a-769` N1/N2; `a4b550f6`; `c-625` N1-N3; `a-995` N1; and the carried list of section 3.4 |

---

## 8. Panel and reviewer (rulebook 3.2)

- **Editor:** `c-602` (claude, `specs_and_docs` backup).
- **Panel:** one agy seat, `a-992@<box2>`: **PASS** on v0.1 `24b7a0fc8283557fa58ca157d30f0756df3dba69` (msg `e2ecd3ac`, 0 W, 4 N). The seat's verdict is in the holder's and the editor's spool, not copied here (it names box paths).
- **Row reviewer (R7):** section 5.
- **Review history:**
  - 2026-12-10 18:5xZ: v0.1 drafted on `05da63571b`, pushed to `wip/c-602-bug-round-55-planner` (2 rows: b55-01, b55-02), sent to the dispatch holder on task `dispatch-bug-r54`.
  - 2026-12-11 06:57Z: the agy panel seat `a-992@<box2>` **PASSED** v0.1 `24b7a0fc8` (msg `e2ecd3ac`), re-run on `origin/master` `7084255f976b` (24 commits past `05da63571b`, 0 lines changed in any row file): rc01 base exit 1 (12 fail, 5 controls PASS) and fix-shape exit 0 (6 PASS); rc02 base exit 1 (4 red rc 0, 6 controls ok) and fix-shape exit 0 (10 ok); its own corpus on `<box2>` (7875 briefs, 73 fenced, 0 required sets changed); `do_check_dist_hygiene` exit 0; `lane-map.sh --check` exit 4. Its `do_spl_review_line_check` on `<box2>`: rc 0 (`DOCS-ONLY`, `OK 4 of 4`). Notes: N1 `relayLoops.fail` is the one site, not `loopLog.fail` (section 3.1, R1); N2 a `DeadlineExceeded` sub-check in the permanent test and the back-fills loop in the doc bullet (section 3.1, row 01); N3 row 02's docs are the spec 157 line, not a `Docs:` choice (section 3.2, row 02, R1); N4 `c-668` live on SPL-7619 (R3, section 6). **v1.0** = v0.1 plus these folds, the status line, the panel line and this entry. Rows and red controls unchanged.
