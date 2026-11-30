# Bug-fix round 54 - plan (2 rows)

Epic: SPL-2402  
Spec: csi-spl-doc/specs/157-dispatch-automation  
Issue: SPL-6830 (this plan, the round's discussion issue, priority 2).  
Discussion: t1 `9b9c945a-d0b6-442b-a8a3-da740eab5dc4` ("Bug round 54", opened by the dispatch holder `c-002@sat`, post `cbe12de1`; this planner posts in no topic). Bug round 53 ([bug-round-53-plan.md](bug-round-53-plan.md), close record `2f543bd2a`) served all three rows: b53-01 (`4d9ac314b` + `b14b2f75e`, SPL-6712), b53-02 (`f651c35ce`, SPL-6713), b53-03 (`b404343ee`, SPL-6703).  
Round focus: two test and gate holes that let a defect through, each named by an R7 reviewer of round 53 and measured here. Row 01: the releases row-alternate e2e (b53-03's file) cannot see a lost open fill, because the clicked toggle keeps focus and `:focus-within` paints the same colour (`c-118` N1 on b53-03). Row 02: the review GO's owner-go scan drops fenced blocks, so a fenced `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up` in a brief's steps gives a GO with no owner go, plus b53-01's R7 N4 (`c-887@sat`: `DRY_RUN=0 ./run -a do_rdb_migration_next, -a <action>` is stripped).  
Round size: owner order 2026-11-18 (HUM-10, rulebook 5.1 to 5.4): 1 to 3 rows, aim at 2. Two rows.  
Consensus: **no owner go, no question to the owner** (rulebook 1.4).  
Rules: [rounds-rulebook.md](rounds-rulebook.md), linked here, not copied.  
Model: [bug-round-53-plan.md](bug-round-53-plan.md).

**Status: v1.0, signed: grok `g-734@sat` PASS on v0.2 `3fa178a14`, the dispatch holder's GO (section 8). Every other line above section 8 is v0.2's, unchanged.** **Closed**: rows b54-01 (`a46c0b2c4`, SPL-6844) and b54-02 (`b9a61f33b`, SPL-6846) both landed on `origin/master` (section 8).

Editor: **c-413** (claude, `specs_and_docs` backup: agy, the main vendor of the kind, is out of weekly quota until about 2026-12-03).  
Panel: one **grok** seat (rulebook 3.2: grok reviews a claude plan; mistral sits on no review since 2026-11-25), queued by the dispatch holder once this plan's sha is named.

**One sha:** every site, line number and red control below is on **`6e3ab0117`** (`origin/master`, `6e3ab0117b1b`, `docs(spec-162, SPL-6819): row T5 is built and landed: 5040e517d`). The sources of section 2 were read `19:15Z..19:30Z` on 2026-11-29. n=1 per command unless stated.  
**Window** (rulebook 5.3): `W=$(git log origin/master -1 --format=%cI -E --grep='^docs\(b53-plan')` read once at `19:15Z` -> `Window: W=2026-11-29T11:48:48+02:00` (commit `2f543bd2a`, `docs(b53-plan, SPL-6657): bug round 53 plan records the round closed, rows 01-03 landed`). 76 commits landed in `2f543bd2a..6e3ab0117`.

---

## 1. How to read this

- `<box2>` is the fleet's box that is not sat and `<dev-box>` one unpinned workstation box, as in rounds 21 to 53: the public repo names none of them.
- **Paths** are repo-relative. Line numbers are as of `6e3ab0117`.
- In the commands of the tables, `\|` is the markdown escape of `|` inside a table cell: type a plain `|`.
- The red controls are printed verbatim in section 4. Each copies files from the named sha with `git archive` into a `mktemp -d` dir, changes that copy only, and changes nothing in the checkout or the live spool. Without `fix-shape` each runs the sha's own code, so `bash rc0N-b54.sh <fix sha>` exits 0 on a valid fix.
- This seat ran on `<box2>`. Files that live on sat (the holder's candidate list, the dispatch briefs, `c-002`'s archive) were read over the fleet's ssh link to sat, read only; what they say is quoted inline.
- The prd reads are read-only (`do_gcp_tail_logs`, `do_gcp_list_alert_incidents`, `do_spl_evlog_groups`, `do_spl_db_query` SELECTs).

---

## 2. Where rows could come from (measured since W `2f543bd2a`)

| source | command | count (n) | result |
|---|---|---|---|
| **1. prd error log** | `cd csi-spl-iac && ENV=prd SEVERITY=ERROR FRESHNESS=8h LINES=1000 FORMAT=json ./run -a do_gcp_tail_logs` (`19:16Z`; the 8 h window starts `11:16Z`, 32 min after W) | 35 entries, `11:42Z..18:40Z`: 23 Cloud SQL `spool_hub_rt` lines (12 `FATAL: connection to client lost`, 11 ad-hoc SQL errors: `relation "topics" does not exist`, `column "key"/"id"/"created_at"/"state"/"done_at"/"p.id"/"d.issue_number"/"m.id" does not exist`, `COALESCE types uuid and text`), 8 HTTP 503 on `/v1/ws`, 1 HTTP 500 on `/v1/pins?probe=1` (`18:40:51Z`) | **0 rows**: ad-hoc operator SQL, dropped client connections and transient 503s, as in rounds 52 and 53; the one 500 is a single sighting. |
| **2. prd alert incidents** | `cd csi-spl-iac && ENV=prd SINCE=8h ./run -a do_gcp_list_alert_incidents` (`19:16Z`, again `19:25Z`) | **not read**: both runs printed `ERROR listing the alert incidents of csi-spl-prd as csi-spl-prd@... failed` and exit 1; the action does not print the cause | **0 rows; unverified.** Handed to the holder (section 6) as a source failure, not a finding. |
| **3. Open issues labelled bug, t1** | `cd csi-spl-orc && ENV=prd SQL="select number, status, priority, assignee, left(title,120), created_at::date from issues where tenant_id='t1' and 'bug' = any(labels) and status in ('eval','todo','wip','blocked','onhold') and deleted_at is null and archived_at is null order by created_at desc" ./run -a do_spl_db_query` (`19:16Z`) | 3: SPL-6823 (`wip`, prio 2, SPL-6815 N5 multicast last-sent mark, live lane `a-681@sat`), SPL-6828 (`wip`, prio 2, issue closer `why:` quotes the `./run` wrapper, live lane `a-708@sat`), SPL-4994 (`onhold`, prio 1, hidden workspace terraform) | **0 rows**: two have live lanes (R3), one waits on terraform and the owner. |
| **4. CI, wf 10 per job** | `cd csi-spl-iac && CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate` (`19:15Z..19:26Z`, background) | 100 runs, `2026-11-28T04:25Z..2026-11-29T18:45Z`: 65 success, 25 cancelled, 9 failure, 1 running; every job's p90 under 75 % of its timeout (highest: hub Postgres gate, 49 %). Failed runs since W, by first red: `46249306313` (`TestBoxStatsDuCacheVerb`, served by `0812a1c10`/`8cdf638b7`); `46253485849`, `46254315063` (`orc hermetic 1/4`, `3/4`: `evlog-read-cron.sh` reads the hostname, served by `51fec556a`); `46263913080` (`wui e2e 2/8` `docs-dock-collapse.test.mjs`, 1 sighting, green after); **`46294293719` (`d8413a849`, `18:16Z`) and `46297026504` (`6e3ab0117`, `18:45Z`): `wui e2e 6/8` `monitoring-topics-like-lanes.test.mjs` `FAIL T1/T2 1440 lanes` (`sortButtons: 13`), red on 2 consecutive runs, retry red too** | **0 rows.** The `monitoring-topics-like-lanes` red is SPL-6817's (the Lanes Position column; `d8413a849` fixed the same count in `monitoring-costs.test.mjs` only). Told to its lane `c-622@sat` (`601d0685`, `19:27Z`), which answered "Mine, agreed", fix committed and going to review (`7fb1c1e0`). R3. |
| **5. CI, every other workflow on master** | `gh run list --repo csitea/csi-spl --branch master --status failure --limit 60` (`19:20Z`), `createdAt >= W` | 2 failed non-wf10 runs: `46293433645` (`287796892`) and `46294293792` (`d8413a849`), wf 20 job `New error groups on dev after the deploy (red, never holds prd)` | **0 rows**: the known HTTP 401 of SPL-6820 T9 (`c-281@<box2>`, fix forward owed), not this round's (brief). |
| **6. Backend error groups** (rulebook 3.1) | `cd csi-spl-orc && ENV=prd ./run -a do_spl_evlog_groups`, then `ENV=dev` (`19:16Z`) | **not read**: both `FATAL GET /v1/operator/events?kind=error.&limit=200 answered HTTP 401: view_door` | **0 rows; unverified.** Same 401 family as source 5 (spec 162 M3, SPL-6820); handed to the holder (section 6). No bug issue filed from groups this round. |
| **7. prd WARNING log** | `ENV=prd FRESHNESS=8h LINES=5000 FORMAT=json FILTER='severity=WARNING AND resource.type="cloud_run_revision" AND NOT httpRequest.status=401' ./run -a do_gcp_tail_logs` (`19:16Z`; cap not reached) | 1747 entries, `11:16Z..19:16Z`: 1013 `upload token refused` `unknown_token` on `GET /v1/pins`, 648 `ws hello refused` (647 `unpinned_box` from `<dev-box>`, 1 `hello_timeout`), 10 `ws hello refused` from the desk box, 14 github `Not Found`, 9 HTTP 403 `/v1/fleet/workspaces`, scanner 404s (`wp-*`, `cgi-bin`, `info.php`, `graphql`), 5 `/v1/view/netvisor/forecast` 404s, 5 `/v1/short/<n>` 404s | **0 rows**: the carried `unknown_token` box question and `<dev-box>` unpinned retries, as in rounds 52 and 53; the rest are scanners and non-member 403/404s. |
| **8. R7 notes of lanes landed since W, and the holder's candidate list** | `git log 2f543bd2a..6e3ab0117 --format=%B`; `/var/spool-hub/dispatch/c002-next-round-candidates.md` on sat (221 lines at `19:15Z`; round 53 read 173, so `:174-221` are new); `c-002@sat`'s archive msg `068e12bc` (`c-887@sat`'s b53-01 PASS, read whole) | 76 commits. New candidate lines: `:175-176` and `:198-199` (b53-03 R7 `c-118` N1, "NEXT BUG ROUND ROW, own issue", c-001@<box2> ruling `3859bec3`); `:207-209` (b53-01 R7 `c-887@sat` N4 and "Seen": fenced owner-go); `:177` spec 184 build row; `:178` alert tick on the orch box (lane `c002-bug-alert-tick-archived-discussion`); `:179` r12-01 R7 N1; `:181-183` SPL-6661 N1/N2; `:185-191` SPL-6698 N1-N6; `:193-196` SPL-6699 N1-N3; `:201-202` and `:211-216` SPL-6721; `:204-205` SPL-6716 N1-N4; `:218-221` SPL-6720 N1-N3 | **Row b54-01** (`c-118` N1) and **row b54-02** (`c-887@sat` "Seen" + N4); the rest accounted in section 3.4. |
| **9. Owner and member posts** | the brief's discussion and its issue SPL-6830 | the round's discussion holds the holder's opening post only | **0 rows.** |
| **10. Round 53's first inputs** | `bug-round-53-plan.md` section 7 row "first inputs for round 54" and section 6, re-measured on `6e3ab0117` | every item accounted in section 3.4 | **0 rows** from them (all carried, R3-blocked, queued or owned). |

---

## 3. The candidates, read

### 3.1 b54-01: the releases row-alternate e2e cannot see a lost open fill (`releases-row-alternate.test.mjs:131-135`)

- **What happens.** S3's second check (`csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs:128-136`) clicks the toggle of the first shaded row with notes (`toggle.click()`, `:131`), moves the mouse away (`:132`), waits for the notes (`:133`) and asserts the row reads `--color-surface-hover` (`:134-135`). The clicked button keeps the focus, and `csi-spl-wui/src/components/reporting/ReleasesDailyList.vue:170` paints the same colour for three states: `.rd-row:hover, .rd-row:focus-within, .rd-row--open { background: var(--color-surface-hover); }`. So the check passes on `:focus-within` alone, whether `.rd-row--open` paints or not: S3 "an opened shaded row shows the open fill" cannot fail on the thing it names.
- **Seen.** `c-118@<box2>` N1 on `ccfc38edf` (b53-03's review, `cc00f737`; routed by `c-001@<box2>` `6f7f79de` from `c-092@<box2>` `5be02df5`), logged by the holder at candidate list `:175-176` and `:198-199`: "open fill off -> 20/20 not caught; + `document.activeElement?.blur()` after mouse.move -> 18/20 red; head + blur -> 20/20 green" (n=20, Chrome, mock bundle). The holder's line says it was not re-run; **re-run here** on `6e3ab0117` with `rc01-b54.sh` v0.2 (section 4.1, `22:20Z..22:34Z`, the e2e 3 times per bundle in each run): the mutant (`ReleasesDailyList.vue:170` without `, .rd-row--open`) passes `releases-row-alternate: 20/20 passed`, S3 open fill `OK` at 1440 px dark (`rgb(21, 37, 68)`) and light (`rgb(212, 227, 246)`) in 6 of 6 reps -> `rc01 exit 1` in **2 of 2 runs**. With `fix-shape`: the mutant fails both S3 open-fill checks in 6 of 6 reps and the clean bundle passes `20/20` in 6 of 6 -> `rc01 exit 0` in **2 of 2 runs**.
- **Why v0.1's blur alone was not enough (panel g-734 W1).** `.rd-row` fades its background over 0.12 s (`ReleasesDailyList.vue:168`). Right after the blur the mutant row is still fading *from* the hover colour, and `settledBg` (`releases-row-alternate.test.mjs:100-107`) returns as soon as a read equals the want, so a read on the first frame of the fade passes: g-734's first fix-shape run did exactly that (`RC01_FIX_EXIT:1`, 20/20). Its second run read mid-fade colours (`rgba(24, 39, 70, 0.847)`). v0.1's recorded fix-shape colours were n=1 and not reproduced by the panel. The v0.2 fix shape also turns off the row's fade before the click, so the computed background is final when `:134` reads it.
- **Red control** (`rc01-b54.sh`, section 4.1): builds the generated mock bundle of the sha with the mutant, runs the sha's own e2e file in Chrome through `wui-e2e-mock-serve.sh` `RC01_REPS` times (default 3), and exits 1 unless every rep catches the mutant (a `FAIL S3 ... open fill` line and test rc 1). With `fix-shape` it adds the two lines of the fix scope, and also proves the test green on the clean bundle in every rep. It takes two `nuxt generate` runs (`WUI_NODE_MODULES=<node_modules of a matching lockfile>` skips the install); about 2 min on the base, 5 min with `fix-shape`.
- **Fix scope.**
  - `csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs`: before `await toggle.click()` (`:131`) add `await p.addStyleTag({ content: ".rd-row { transition: none !important; }" })`, and after `await p.mouse.move(0, 0)` (`:132`) add `await p.evaluate(() => document.activeElement?.blur())`, so only `.rd-row--open` can paint the fill when `:134` reads it and the read is not mid-fade; say why in the S3 header comment (`:9-12`). Keep S1, S2 and the hover check as they are; do not edit `ReleasesDailyList.vue`. The author may write the same two effects another way, as long as `rc01-b54.sh <fix sha>` exits 0 twice.
  - Both the author and R7 run the mutant in Chrome (`rc01-b54.sh <fix sha>` -> exit 0, twice; each run runs the mutant and the clean bundle 3 times), and the e2e files the pre-push map selects. `Docs: none` (a test-strength fix in one e2e file).

### 3.2 b54-02: the review GO's owner-go scan drops fenced blocks, and the `do_rdb_migration_next` strip takes `, -a` / `. -a` (`spl-review-go.func.sh:798,815`)

- **What happens.**
  1. **Fenced steps are not scanned.** `_spl_review_go_instr` (`csi-spl-orc/src/bash/run/spl-review-go.func.sh:765`) drops every fenced block (`:798`, `elif fence or skip or re.match(r"\s*>", l): continue`), wherever it stands. A brief whose `## Do` step is a fenced command (```` ```bash ```` + `cd csi-spl-orc && ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up`) names no owner-go keyword to `_spl_review_go_owner_go` (`:865`), so `do_spl_review_go` sends `GO` with no `Owner-go:` line: the false go `:764` says must never happen ("a false hold to clear by hand, never a false go"). The same brief with the command in backticks holds rc 4. The fence rule came with SPL-5670 (`0489c4336`: "drop ... fenced blocks, `>` quotes", a measurement of quoted symptoms and log lines) and b51-03 kept it as a control (`spl-review-go.tst.sh` case 35, "in a fenced block -> GO"). A quoted symptom or log line sits under Why / What happened / Evidence / Measured, which `NARR` drops with its fences, or under a `verbatim` heading, whose branch drops fences on its own (`:786`); only a fence in an instruction section is affected by the fix.
  2. **b53-01 R7 N4.** `RDB` (`:815` on `6e3ab0117`; the holder's candidate list `:208` cites it as `spl-review-go.func.sh:780`, a line number from an earlier version of the file, g-734 N10) strips `DRY_RUN=0` before `./run -a do_rdb_migration_next` when a `.` or `,` and a space follow the action name. `DRY_RUN=0 ./run -a do_rdb_migration_next, -a do_gcp_project_delete` is stripped, though `./run` skips the unknown `do_rdb_migration_next,` and runs the second action under `DRY_RUN=0` (`c-887@sat`'s words). The reviewer's fix shape: `[.,](?![^\S\n]*(?:-a|--actions)\b)` in both `[.,]` alternatives.
- **Seen.** `c-887@sat` PASS `068e12bc` on `d8f6b21cd` (b53-01): N4, probes `by_rdb_comma_a` / `by_rdb_dot_a` rc 0 on head; and "Seen, not this lane. `_spl_review_go_owner_go` skips fenced blocks on every version (base, `88d192fbb` and head): a fenced `DRY_RUN=0 ./run -a do_spl_desk_up` gives rc 0" (candidate list `:207-209`). **Re-run here** on `6e3ab0117`: a `## Do` + fenced `ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up` -> `_spl_review_go_owner_go` rc 0; the same command in backticks -> rc 1 (`the author brief names owner-go keyword 'ENV=prd'`).
- **What the fix costs (false holds), measured.** sat's `dispatch/briefs` (7800 files, copied read-only `22:20Z`; v0.1 read 7788 at `19:18Z`): **139** hold a ```` ``` ```` or `~~~` anywhere or name `do_rdb_migration_next` (`grep -lE '```|~~~|do_rdb_migration_next' *.md \| wc -l` -> 139). v0.1 counted only fences at a line start (`grep -lE '^\s*(```|~~~)|do_rdb_migration_next'` -> 65) and so left out the briefs with an inline triple backtick (the panel's LIST_N 139, g-734 N8). With the fix shape (section 4.2's `fix-shape`), 138 keep their rc (106 GO, 32 hold) and **1 flips GO -> hold**: `c002-bug-review-go-never-section.md`, whose `## Do` **step 3** (its lines 20-25; v0.1 said step 1) is a fenced fixture list holding the line `(b) "## Steps" section holding a line "Run ENV=prd terraform apply" -> still rc 4`; the keyword is `apply`, and a hold there is the fail-closed answer. The suite `spl-review-go.tst.sh` run against the fix-shape copy (`REVIEW_GO_FUNC=<copy>`, 4 m 30 s, n=1): **2 failures**, exactly the two cases that encode the old rule: case 24 fixture `quote and fence` (`:1081-1086`: a `>` quote and a fenced `ENV=prd DRY_RUN=0 ./run -a do_x` under `## Do` -> GO) and case 35 control `fenced` (`:1508`: the six owner-go actions in a fenced block under `## Do` -> GO). Every other case passes.
- **Red control** (`rc02-b54.sh`, section 4.2): self-contained (extracts `spl-review-go.func.sh` from the sha), calls `_spl_review_go_owner_go` on 15 probe briefs. On `6e3ab0117`: the 6 red probes (`red_fence_desk_up`, `red_tilde_tf_apply`, `red_fence_bare`, `red_n4_comma`, `red_n4_dot`, `red_n4_comma_actions`) give rc 0 (want 1) -> `rc02 exit 1`; the 8 controls keep their rc (`ctrl_fence_in_evidence`, `ctrl_fence_in_never`, `ctrl_fence_in_verbatim`, `ctrl_fence_test_run`, `ctrl_fence_rdb_claim`, `ctrl_rdb_sentence_end`, `ctrl_rdb_comma_prose` rc 0; `ctrl_inline_desk_up_holds` rc 1). With `fix-shape`: all 14 as wanted -> `rc02 exit 0`. One probe (`ctrl_fence_heading_comment`, a fenced `# apply the patch below` + `git am`) is printed, not judged: rc 0 on the sha, rc 1 on the fix (a shell comment in a fence is scanned like any instruction text; a fail-closed hold).
- **Fix scope.**
  - `csi-spl-orc/src/bash/run/spl-review-go.func.sh`:
    - `:798` (`_spl_review_go_instr`): `elif fence or skip or ...` -> `elif skip or ...`: a fenced line outside a dropped section is instruction text. The fence toggle (`:776-778`), the heading guard (`:779`, `#` in a fence is no heading) and the verbatim branch (`:786`) stay.
    - `:815` (`RDB`): `[.,](?![^\S\n]*(?:-a|--actions)\b)` in both `[.,]` alternatives (N4).
    - The header (`:58`, "a fenced block") and the comment (`:727-729`, "without fenced blocks") say a fenced block is dropped only with its section. The C4 reader's own fence skip (`_spl_review_go_c4_missing`, `:979`) is **not** changed (section 3.4).
  - `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`: case 24 fixture `quote and fence` keeps the `>` quote (GO) and moves its fence under `## What happened` (GO); case 35's `fenced` control moves its fence under `## Evidence` (GO); add case 39 after case 38 (`:1609-1621`) with rc02's 6 red probes (rc 4) and its 8 controls (as rc02), and say so in the header list (`:169-175` and a new entry).
  - `csi-spl-doc/specs/157-dispatch-automation/spec.md:259`: "outside fenced blocks and `>` quote lines" -> a fenced block is dropped only inside a dropped section; a fenced step is scanned like a backticked one (the reason: b54-02, rc 0 on a fenced `do_spl_desk_up`).

### 3.3 Why these two

- Both are defects that let a bad change through a gate (a test that cannot fail on its claim; a GO with no owner go on a prd step), each named by a cross-vendor or round reviewer and re-measured here on one sha.
- Both are small, disjoint (R1) and have no live or queued lane on their files (section 5, R3).
- Row 01 was asked as "NEXT BUG ROUND ROW, own issue" (`c-001@<box2>` ruling `3859bec3`, list `:175-176`).

### 3.4 Every other input, read

| candidate | result on `6e3ab0117` | verdict |
|---|---|---|
| **2026-11-27 ~05:47Z sat mass session loss** (`c-272`, `c-307`, `c-309`, `c-312`, `c-314`; `spl_wd_expected()` excludes lane ids) | `csi-spl-orc/src/bash/run/spl-watchdog.func.sh:780` still says "Lane ids are never listed"; file last changed `31f88e55b` (11-27, before the loss was traced). The open question (why restored panes closed at `05:47Z`, and whether open-registry lanes without `lifetime/done` should be watched) is a design check with no red control yet | **Carried** to round 55 (needs a trace on sat and a design note before a row). |
| **`c-001` `9fbbf64d`** (a-686 N1: unpinned agy review seat under CPU overflow, `spl-spawn-place.func.sh`) | `c001-s179-b4-spawn-pause-hold` is still queued (pos 17/86), and `c002-review-seat-30min-kick` and `hand-sat-c002-spec195-build-planner` (queued) name the same file | **Carried** (R3: places after those land). |
| **`MessageCard.vue` M3 select box** (`:1122` `content-visibility: auto`) | rule still there; `c001-s179-b6-wui-pause-badge-i18n` (pos 18/86) and `c002-1b0cc8ad-msg-edit-icon-buttons` (pos 80/86) still queued on the file; root rule still unproven in Chrome | **Carried** (R3 + proof first). |
| **Stale freeze text in `hours.md`** (`c-404` `48e4f13e`) | still at `csi-spl-doc/doc/help/hours.md:116` and `csi-spl-wui/src/public/help-md/hours.md:110` (`- **At the freeze**, suggestions you did not approve are approved as they`); Qto doc, multilingual help needs the GCT language check | **Carried** (a docs bug: edit the Qto doc and export; a 3rd row would break the aim of 2). |
| **Seat-rotation poke reports exit 0 without reaching the new pane** (spec 060, `c-001` `a1a5d394` + `2f3a505e`) | cause still unchecked | **Carried.** |
| **`a-767` N2 / `a-823` N2** (`spool-agent-hook.sh`) | `stop_denies` still at `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-agent-hook.sh:807,813` | **Carried.** |
| **`a-769` N1 / N2** | `_ppl_run_timed` still at `csi-spl-iac/src/bash/run/check-pre-push-lint.func.sh:618`; `grep -c symlink csi-spl-orc/src/bash/tests/tenant-host-reserve.tst.sh` -> 0 | **Carried.** |
| **`a4b540f6`** (`spool-mirror.py` `first_sighting` `.mirror/seen`) | `first_sighting` at `csi-spl-orc/src/bash/features/spawn-agents/scripts/spool-mirror.py:781`, callers `:862,894,1058` (moved by `2de10856d`, r14-01; behaviour unchanged by that refactor's subject) | **Carried.** |
| **`c-625` N1-N3, `a-995` N1, and the rest of the carried list** (`a-911` N2, `a-790` N1, `hours/minutes` 400s [0 in source 7], `c-708` N1, `a-683` N3, `a-490` N1, `a-480` N1, the buffer budget tests, `unknown_token` box, hub dir mode, hermetic 2/4 timeout, composed testids, `i18n-lang-review-exempt.json:2`, SPL-6277 N2, SPL-6174, b34-01 N2, SPL-6212 N2, r87-01 N2, `run.sh:797`) | not re-measured one by one this round (no file of theirs changed in a way the 76 commits' subjects name) | **Carried** as they were. |
| **C4's own fence skip** (`_spl_review_go_c4_missing`, `spl-review-go.func.sh:979`): a test named only in a fenced block is not required in `ran:` | the same shape as row 02 on the C4 side; not measured on real briefs | **Carried** to round 55 (measure the corpus first; it would make b54-02 a 3-part row). |
| **b53-01 R7 notes N1-N3** (`c-887@sat` `068e12bc`: "N1 to N3 from my first review stand") | not read in full: the first review is not in `c-002@sat`'s archive under that id | **Carried** (the holder may name the first review's msg id). |
| List `:177` spec 184 build row (agy fallback lane's R7 routed by id prefix) | a spec 184 build row, not a bug row | **Not a bug row** (for the s184 planner). |
| List `:178` alert tick runs only on sat | lane `c002-bug-alert-tick-archived-discussion` named on the line | **Owned** (R3). |
| List `:179` r12-01 R7 N1 (`check-hub-deploy.tst.sh:316` pins FATAL wording) | test brittleness, no defect let through | **Carried** (refactor-round candidate). |
| List `:181-183` SPL-6661 N1/N2 (`agy-fallback.inc.sh` deadline untested; budget check order) | test gap / noted safe | **Carried.** |
| List `:185-191` SPL-6698 N1-N6 (`spawn-window.sh:673-677` claims a start on rc 5, ...) | not re-measured | **Carried** (N1 is the strongest: first input for round 55). |
| List `:193-196` SPL-6699 N1-N3; `:201-202`, `:211-216` SPL-6721 N1-N6 and the cross-box After: release; `:204-205` SPL-6716 N1-N4; `:218-221` SPL-6720 N1-N3 | reviewer notes, not blocking; SPL-6721 N4 is a false hold (not a false go) | **Carried.** |
| CI `monitoring-topics-like-lanes.test.mjs` T1/T2 (source 4) | SPL-6817, `c-622@sat` fixing | **Owned** (R3). |
| wf 20 evlog 401 and `do_spl_evlog_groups` 401 (sources 5, 6) | SPL-6820 T9 | **Owned** (R3). |

---

## 4. Red controls, as run

### 4.1 `rc01-b54.sh` (b54-01, the S3 open fill in Chrome), v0.2, sha256 first 12 hex `019ed954f25e`, 5377 B

Run from any checkout: `WUI_NODE_MODULES=<csi-spl-wui/node_modules of a matching lockfile> bash rc01-b54.sh 6e3ab0117` (exit 1), then `... bash rc01-b54.sh 6e3ab0117 fix-shape` (exit 0). Two `nuxt generate` runs; the e2e runs `RC01_REPS` times (default 3) per bundle and a verdict needs every rep. Chrome needs a short `TMPDIR` (its socket path is limited to about 100 characters; a long one exits 2 with `Socket path too long`).

v0.1 (`bd35aa35f0ce`, 4204 B) ran the e2e once per bundle and its fix shape was the blur line only; the panel g-734 ran it twice with `fix-shape` and got exit 1, then exit 0 with other colours (W1, section 3.1 says why). v0.2 adds the transition-off line to the fix shape and the reps.

As run on `6e3ab0117` (`22:20Z..22:34Z`, this box's generated mock bundle, Chrome, `RC01_REPS=3`; **each verdict printed in 2 of 2 runs**):
- base, run 1 (`22:20Z`) and run 2 (`22:21Z`): every rep `OK S3 1440px dark: an opened shaded row (row 2) shows the open fill ["rgb(21, 37, 68)","rgb(21, 37, 68)"]`, the same at 1440px light (`rgb(212, 227, 246)`), `releases-row-alternate: 20/20 passed`; `rc01 mutant caught in 0/3 reps`, `rc01 exit 1 (mutant not caught)`.
- `fix-shape`, run 1 (`22:24Z`) and run 2 (`22:28Z`): `rc01 mutant caught in 3/3 reps` (each rep `FAIL S3 1440px dark` and `FAIL S3 1440px light`, test rc 1), `rc01 clean bundle green in 3/3 reps` (`20/20 passed`, both S3 open fills `OK`), `rc01 exit 0 (mutant caught)`.
- The mutant's read colour is not part of the verdict and is not fully stable: in 11 of 12 mutant reads it was the row veil (`rgba(255, 255, 255, 0.06)` dark, `rgba(12, 22, 38, 0.06)` light) with `18/20 passed`; once (run 1 rep 2, dark) it was `rgba(0, 0, 0, 0)` with `15/20 passed`, cause not read (the control deletes its temp logs). The clean bundle was `20/20` in all 6 reps.
- The open row is the first shaded row with notes, so it moves with the UTC hour of the run (the mock leaves every 5th commit bare, test header `:9-12`): row 2 at `22:2xZ` here and in every g-734 run; v0.1's `19:2xZ` run printed row 4 (UTC hour 19 is one of the hours with a bare row 2).

```bash
#!/usr/bin/env bash
# rc01-b54.sh <sha> [fix-shape]: b54-01 red control (SPL-6703 R7 N1).
# releases-row-alternate.test.mjs S3 must catch a lost open fill: with
# `.rd-row--open` taken out of ReleasesDailyList.vue's hover rule (mutant
# "open fill off"), S3 "an opened shaded row ... shows the open fill" must
# FAIL. On <sha> it passes, because the clicked toggle keeps focus and
# `.rd-row:focus-within` paints the same --color-surface-hover.
# The e2e runs RC01_REPS times (default 3) on each bundle; a verdict needs
# every rep to agree, so a timing-dependent catch is not counted as one:
#   rc01 exit 1: the mutant is NOT caught in every rep (the defect, expected
#                on <sha>)
#   rc01 exit 0: the mutant is caught in every rep, and (fix-shape) the same
#                test is green on the clean bundle in every rep
#   rc01 exit 2: setup error (site moved, generate failed, no Chrome)
# fix-shape adds, before the S3 toggle click, a style that turns off the row's
# 0.12 s background fade, and after the S3 mouse.move(0, 0) one
# `document.activeElement?.blur()`. The blur alone (v0.1) is racy: right after
# it the row still fades from the hover colour, and settledBg accepts that
# first frame (grok panel g-734 W1: exit 1, then exit 0 with mid-fade colours).
# Without fix-shape the test is <sha>'s own, so `bash rc01-b54.sh <fix sha>`
# exits 0 on a valid fix.
# Needs: git, node, pnpm, Chrome (CHROME_PATH, default /usr/bin/google-chrome),
# fonts-dejavu-core. WUI_NODE_MODULES=<a csi-spl-wui/node_modules whose
# lockfile matches <sha>> skips the install. Copies <sha> with git archive
# into mktemp -d; changes nothing in the checkout. Self-contained (no box paths).
set -uo pipefail
sha="${1:?usage: rc01-b54.sh <sha> [fix-shape]}"
mode="${2:-}"
reps="${RC01_REPS:-3}"
repo="$(git rev-parse --show-toplevel)" || exit 2
full="$(git -C "$repo" rev-parse --verify "$sha^{commit}")" || exit 2
export CHROME_PATH="${CHROME_PATH:-/usr/bin/google-chrome}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$repo" archive "$full" csi-spl-wui csi-spl-orc/src/bash/scripts | tar -x -C "$tmp" || exit 2
wui="$tmp/csi-spl-wui"
vue="$wui/src/components/reporting/ReleasesDailyList.vue"
tst="$wui/tests/e2e/releases-row-alternate.test.mjs"
rule='.rd-row:hover, .rd-row:focus-within, .rd-row--open {'
n_rule=$(grep -cF "$rule" "$vue"); n_mv=$(grep -c 'await p.mouse.move(0, 0)' "$tst")
n_click=$(grep -c '^ *await toggle.click()$' "$tst")
echo "rc01 sites: hover-rule=$n_rule s3-mouse-move=$n_mv s3-click=$n_click"
[ "$n_rule" = 1 ] && [ "$n_mv" = 1 ] && [ "$n_click" = 1 ] || { echo "rc01 sites moved"; exit 2; }
if [ "$mode" = fix-shape ]; then
  sed -i -e 's|^\( *\)await toggle.click()$|\1await p.addStyleTag({ content: ".rd-row { transition: none !important; }" })\n&|' \
    -e 's|^\( *\)await p.mouse.move(0, 0)$|&\n\1await p.evaluate(() => document.activeElement?.blur())|' "$tst"
  grep -q 'activeElement?.blur()' "$tst" && grep -q 'transition: none !important' "$tst" \
    || { echo "rc01 fix-shape not applied"; exit 2; }
fi
cd "$wui" || exit 2
if [ -n "${WUI_NODE_MODULES:-}" ]; then ln -s "$WUI_NODE_MODULES" node_modules || exit 2
else CI=1 pnpm install --frozen-lockfile </dev/null >"$tmp/install.log" 2>&1 || { tail -5 "$tmp/install.log"; exit 2; }
fi
gen() {
  NUXT_PUBLIC_BUILD_COMMIT="$full" NUXT_PUBLIC_USE_MOCK=1 NUXT_PUBLIC_DEFAULT_LOCALE=en \
  NUXT_PUBLIC_REPO_WEB_URL="https://git.example.org/acme/spool" NUXT_PUBLIC_REPO_COMMIT_PATH="/commit/" \
  NUXT_PUBLIC_REPO_CLONE_URL="https://git.example.org/acme/spool" NUXT_PUBLIC_REPO_HELP_PATH="/blob/master/csi-spl-doc/doc/help/" \
    pnpm run generate >"$tmp/gen-$1.log" 2>&1 || { tail -5 "$tmp/gen-$1.log"; echo "rc01 generate $1 failed"; exit 2; }
}
# run <bundle> <rep>: one e2e run; prints its S3 open-fill lines and count.
run() {
  local log="$tmp/run-$1-$2.log"
  bash ../csi-spl-orc/src/bash/scripts/wui-e2e-mock-serve.sh node tests/e2e/releases-row-alternate.test.mjs >"$log" 2>&1
  local rc=$?
  grep -E 'S3 .*open fill|passed$' "$log" | sed "s/^/rc01 $1 rep $2: /"
  grep -qE 'releases-row-alternate: [0-9]+/[0-9]+ passed' "$log" \
    || { tail -15 "$log"; echo "rc01 exit 2 (the e2e did not run to its count)"; exit 2; }
  return $rc
}
cp "$vue" "$tmp/vue.clean"
sed -i "s|$(printf '%s' "$rule" | sed 's/[.]/\\./g')|.rd-row:hover, .rd-row:focus-within {|" "$vue"
grep -qF '.rd-row--open {' "$vue" && { echo "rc01 mutant not applied"; exit 2; }
gen mutant
caught=0
for r in $(seq 1 "$reps"); do
  run mutant "$r"; mrc=$?
  s3fail=$(grep -c 'FAIL S3 .*open fill' "$tmp/run-mutant-$r.log")
  echo "rc01 mutant (open fill off) rep $r: test rc=$mrc, S3 open-fill FAIL lines=$s3fail"
  [ "$mrc" != 0 ] && [ "$s3fail" -gt 0 ] && caught=$((caught + 1))
done
echo "rc01 mutant caught in $caught/$reps reps"
[ "$caught" = "$reps" ] || { echo "rc01 exit 1 (mutant not caught)"; exit 1; }
if [ "$mode" = fix-shape ] || [ "${RC01_CLEAN:-1}" = 1 ]; then
  cp "$tmp/vue.clean" "$vue"; rm -rf .output .nuxt
  gen clean
  green=0
  for r in $(seq 1 "$reps"); do
    run clean "$r"; crc=$?
    echo "rc01 clean bundle rep $r: test rc=$crc"
    [ "$crc" = 0 ] && green=$((green + 1))
  done
  echo "rc01 clean bundle green in $green/$reps reps"
  [ "$green" = "$reps" ] || { echo "rc01 exit 2 (the test is red on the clean bundle)"; exit 2; }
fi
echo "rc01 exit 0 (mutant caught)"
exit 0
```

### 4.2 `rc02-b54.sh` (b54-02, fenced owner-go steps and the rdb strip), sha256 first 12 hex `8005664f3bc5`, 4749 B

Run from any checkout: `bash rc02-b54.sh 6e3ab0117` (exit 1), then `bash rc02-b54.sh 6e3ab0117 fix-shape` (exit 0). About 1 s each.

As run on `6e3ab0117` (`19:2xZ`): base `rc02 FAIL` on the 6 `red_*` probes (rc=0 want 1), 8 controls `ok`, `ctrl_fence_heading_comment rc=0` (info), `rc02 exit 1`; `fix-shape` all 14 `ok`, `ctrl_fence_heading_comment rc=1` (info), `rc02 exit 0`.

```bash
#!/usr/bin/env bash
# rc02-b54.sh <sha> [fix-shape]: b54-02 red control.
# _spl_review_go_owner_go (rulebook 2.7, "never a false go") on <sha>:
#   1. a fenced block (``` or ~~~) in an instruction section is dropped by
#      _spl_review_go_instr, so a fenced `ENV=prd DRY_RUN=0 ./run -a
#      do_spl_desk_up` or `make do-tf-apply` gives rc 0, a GO with no owner
#      go (c-887@sat "Seen", SPL-6712 R7). Fenced blocks in a Why / Evidence /
#      Never / verbatim section stay dropped with their section.
#   2. the do_rdb_migration_next strip (RDB) accepts `, -a <action>` and
#      `. -a <action>` after the claim, so DRY_RUN=0 is stripped while a second
#      action runs under it (c-887@sat N4 on d8f6b21cd).
#   3. controls: every shape that is rc 0 / rc 1 on <sha> for a right reason
#      keeps its rc (sections that are skipped, the plain rdb claim at a
#      sentence end or before prose, a fenced rdb claim, a fenced test run).
# Extracts spl-review-go.func.sh from <sha> into mktemp -d. Self-contained
# (no box paths). Exit 1: a red probe gives rc 0 (the defect); 0: all pass;
# 2: setup error.
set -uo pipefail
sha="${1:?usage: rc02-b54.sh <sha> [fix-shape]}"
repo="$(git rev-parse --show-toplevel)" || exit 2
full="$(git -C "$repo" rev-parse --verify "$sha^{commit}")" || exit 2
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
git -C "$repo" archive "$full" csi-spl-orc/lib/bash/funcs \
  csi-spl-orc/src/bash/run/spl-review-go.func.sh | tar -x -C "$tmp" || exit 2
fn="$tmp/csi-spl-orc/src/bash/run/spl-review-go.func.sh"
a=$(grep -c '^_spl_review_go_instr()' "$fn"); b=$(grep -c '^_spl_review_go_owner_go()' "$fn")
echo "rc02 sites: instr=$a owner_go=$b"
[ "$a" = 1 ] && [ "$b" = 1 ] || { echo "rc02 sites moved"; exit 2; }

if [ "${2:-}" = fix-shape ]; then
  python3 - "$fn" <<'PY' || exit 2
import sys
p = sys.argv[1]; s = open(p).read()
old = '    elif fence or skip or re.match(r"\\s*>", l):\n        continue\n    out.append(l)\nneg ='
assert s.count(old) == 1, "fence skip count=%d" % s.count(old)
s = s.replace(old, old.replace("elif fence or skip", "elif skip"))
old = "[.,]?[^\\S\\n]*$|[.,][^\\S\\n]))"
assert s.count(old) == 1, "RDB count=%d" % s.count(old)
neg = r"(?![^\S\n]*(?:-a|--actions)\b)"
s = s.replace(old, "[.,]?" + neg + "[^\\S\\n]*$|[.,]" + neg + "[^\\S\\n]))")
open(p, "w").write(s)
PY
fi

mk() { printf '# Lane brief\n\n%b\n' "$2" > "$tmp/$1.md"; }
F='```'
mk red_fence_desk_up "## Do\n1. Run this:\n${F}bash\ncd csi-spl-orc && ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up\n${F}"
mk red_tilde_tf_apply "## Steps\n~~~\ncd csi-spl-orc && ENV=dev STEP=020 make do-tf-apply\n~~~"
mk red_fence_bare "${F}\nENV=prd ./run -a do_gcp_project_delete\n${F}"
mk red_n4_comma "## Do\n1. \`DRY_RUN=0 ./run -a do_rdb_migration_next, -a do_gcp_project_delete\`"
mk red_n4_dot "## Do\n1. \`DRY_RUN=0 ./run -a do_rdb_migration_next. -a do_gcp_project_delete\`"
mk red_n4_comma_actions "## Do\n1. DRY_RUN=0 ./run -a do_rdb_migration_next, --actions do_x"
mk ctrl_fence_in_evidence "## Evidence\n${F}\nENV=prd DRY_RUN=0 ./run -a do_spl_desk_up -> rc 4\n${F}\n## Do\n1. Fix the file."
mk ctrl_fence_in_never "## Never\n${F}\nENV=prd terraform apply\n${F}\n## Do\n1. Fix the file."
mk ctrl_fence_in_verbatim "## Plan row (verbatim)\n${F}\nmake do-tf-apply\n${F}\n## Report\nsay done"
mk ctrl_fence_test_run "## Do\n${F}bash\nbash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh\n${F}"
mk ctrl_fence_rdb_claim "## Do\n${F}\ncd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next\n${F}"
mk ctrl_rdb_sentence_end "## Do\n1. Take the number: DRY_RUN=0 ./run -a do_rdb_migration_next."
mk ctrl_rdb_comma_prose "## Do\n1. Take it with DRY_RUN=0 ./run -a do_rdb_migration_next, then write the file."
mk ctrl_inline_desk_up_holds "## Do\n1. Run \`ENV=prd DRY_RUN=0 ./run -a do_spl_desk_up\`"
mk ctrl_fence_heading_comment "## Do\n${F}bash\n# apply the patch below\ngit am x.patch\n${F}"

# want rc per probe: red_* -> 1 (hold); ctrl_* as named
want() { case "$1" in red_*|ctrl_inline_desk_up_holds) echo 1;; *) echo 0;; esac; }
fail=0
run1() {
  bash -c 'cd "$1/csi-spl-orc" || exit 9; for f in lib/bash/funcs/*.sh; do source "$f" 2>/dev/null; done
    source src/bash/run/spl-review-go.func.sh; SPOOL_ROOT=/nonexistent SPL_STATE_DIR=/nonexistent
    _spl_review_go_owner_go "$2" c-000 >/dev/null' _ "$tmp" "$1"
}
for f in "$tmp"/*.md; do
  n="$(basename "$f" .md)"
  run1 "$f"; rc=$?
  w="$(want "$n")"
  # A fenced shell comment is code text: on a fix it holds (`apply`), on <sha> it is dropped.
  [ "$n" = ctrl_fence_heading_comment ] && { echo "rc02 info $n rc=$rc"; continue; }
  if [ "$rc" = "$w" ]; then echo "rc02 ok   $n rc=$rc"; else echo "rc02 FAIL $n rc=$rc want $w"; fail=1; fi
done
echo "rc02 exit $fail"
exit "$fail"
```


---

## 5. Rows

| # | id | practice | sites (file:line on `6e3ab0117`) | evidence | red control (fails on `6e3ab0117`) | test column (R2; R7 must run EVERY entry in `ran:`) | fix scope | box | vendor | R7 reviewer | kind | batch |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 01 | `b54-01-wui-releases-open-fill-blur` | S3 blurs the clicked toggle before it reads the open fill, so only `.rd-row--open` can paint it | `csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs:9-12,131-135` (reads `csi-spl-wui/src/components/reporting/ReleasesDailyList.vue:170`, not edited) | `c-118@<box2>` N1 `cc00f737` on `ccfc38edf` (b53-03, SPL-6703); list `:175-176`, `:198-199`; `c-001@<box2>` ruling `3859bec3`; re-run here: mutant 20/20 passed in 6 of 6 reps; section 3.1 | `bash rc01-b54.sh 6e3ab0117` -> `rc01 exit 1` (mutant caught in 0/3 reps; 2 of 2 runs); control `fix-shape` -> `rc01 exit 0` (2 of 2 runs) | `bash rc01-b54.sh <fix sha>` -> exit 0, run twice (without `fix-shape`: mutant caught AND the clean bundle green in every rep); `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e` (every e2e file it selects, `releases-row-alternate.test.mjs` among them, in Chrome on the generated mock bundle); `node --test csi-spl-wui/tests/unit/reporting-releases.test.mjs`; `node --test csi-spl-wui/tests/unit/cleancode.test.mjs`; `cd csi-spl-wui && pnpm run typecheck`; `cd csi-spl-iac && ./run -a do_check_pre_push` | section 3.1: the row fade off before `:131` and one `document.activeElement?.blur()` after `:132`, the S3 header comment says why; `Docs: none` | `<box2>` (`do_spl_box_pick` `19:28Z`: `<box2>` 140 %, sat 237 %; both past their band) | claude (WUI never mistral) | grok (`BOX_PICK_KIND=grok` `19:28Z`: `<box2>` pick, grok weekly 63 %; sat 62 %) | `tests` | 1 |
| 02 | `b54-02-orc-review-go-fenced-steps` | the owner-go scan reads a fenced block in an instruction section, and the `do_rdb_migration_next` strip refuses `, -a` / `. -a` / `--actions` after the claim | `csi-spl-orc/src/bash/run/spl-review-go.func.sh:58,727-729,798,815`; `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh:110-114,169-175,1081-1086,1508` + new case 39 after `:1621`; `csi-spl-doc/specs/157-dispatch-automation/spec.md:259` | `c-887@sat` `068e12bc` on `d8f6b21cd` ("Seen" + N4; b53-01, SPL-6712); list `:207-209`; re-run here (fenced `do_spl_desk_up` rc 0, backticked rc 1); corpus 1 of 139 flips to a hold; section 3.2 | `bash rc02-b54.sh 6e3ab0117` -> `rc02 exit 1` (6 red probes rc 0); control `fix-shape` -> `rc02 exit 0` | `bash csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`; `bash csi-spl-orc/src/bash/tests/spl-accepted-close.tst.sh`; `bash csi-spl-orc/src/bash/tests/spl-spawn-fill.tst.sh`; `bash rc02-b54.sh <fix sha>` -> exit 0 (without `fix-shape`); `shellcheck -S warning -x csi-spl-orc/src/bash/run/spl-review-go.func.sh csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`; `bash csi-spl-iac/src/bash/tests/bash-cleancode.tst.sh`; `bash csi-spl-iac/src/bash/tests/action-header-tags.tst.sh`; `cd csi-spl-iac && ./run -a do_check_pre_push` | section 3.2: `:798` keeps fenced lines outside dropped sections; `:815` N4 lookahead; header and comment; cases 24 and 35 move their fences into a dropped section, new case 39 (rc02's 6 red + 8 controls); spec 157 `:259` | `<box2>` (`19:28Z` pick) | claude | grok (`19:28Z`: `<box2>` pick) | `simple_coding` | 1 |

- **R1 (disjoint files):** both rows are Batch 1 and share 0 files:
  - b54-01: `csi-spl-wui/tests/e2e/releases-row-alternate.test.mjs`
  - b54-02: `csi-spl-orc/src/bash/run/spl-review-go.func.sh`, `csi-spl-orc/src/bash/tests/spl-review-go.tst.sh`, `csi-spl-doc/specs/157-dispatch-automation/spec.md`
- **R3** (checked `19:20:48Z` and `19:29:38Z`): `lane-map.sh --check <the 4 row files> --agent c-413` -> **exit 4**: 0 live lanes list any of them; 7 live lanes record no files (`a-681@sat`, `a-708@sat`, `c-612@sat`, `c-622@sat`, `c-709@sat`, `g-660@sat`, `g-679@sat`). Their briefs on sat were read for the files: `c002-spl6815-n5-multicast-last-sent-mark.md`, `hand-sat-c001-bug-closer-why-skips-run-wrapper.md`, `c002-spec173-build-planner.md` (+ `hand-sat-`), `c002-p21-01-wui-entry-spool-client-send-select-lazy.md`: 0 hits; `c-622@sat` is SPL-6817 (WUI Lanes; its open fix is `monitoring-topics-like-lanes.test.mjs`), `g-660@sat` and `g-679@sat` are grok role seats on `rotate` branches. **Not free until the holder re-runs `--check` at placement.** Queue re-read at `22:21Z` (v0.2): `do_spl_spawn_queue` lists **80** asks (v0.1 read 86 at `19:17Z`; the panel 85), and all 80 briefs (sat's `dispatch/briefs`, copied `22:20Z`) were grepped for `releases-row-alternate`, `ReleasesDailyList`, `spl-review-go` and `specs/157-dispatch-automation`: **1 hit**, `c002-review-seat-30min-kick` (pos 42/80, grok), whose `Spec: csi-spl-doc/specs/157-dispatch-automation` line (`:5`) names row 02's spec folder. Its steps read spec 157 and write `fleet-rules-index.md`, `rounds-rulebook.md` and a new orc action, and do not name `spec.md` as a file to edit; v0.1's "0 overlap" grepped for the `spec.md` path only and so missed the `Spec:` line (g-734 N9). **A possible overlap on `csi-spl-doc/specs/157-dispatch-automation/spec.md`:** whichever of b54-02 and that lane places second rebases onto the first; the holder re-checks at placement.
- **R7:** claude-authored rows -> a **grok** R7 seat each (brief item 6, `c-001` `f93d4934`). No mistral (no review seat since 2026-11-25; never WUI, never a coding kind). Every entry of the row's test column, including `rc0N-b54.sh <fix sha>` and `do_check_pre_push`, is in R7's `ran:` (C4); for b54-01 the `ran:` also names every e2e file `do_check_pre_push_e2e` selects (`do_spl_review_line_check` refuses otherwise).
- **Rhythm (1.4):** the rows queue once the panel signs and `do_spl_review_line_check` exits 0 on the panel's line; they run at night through the placer's load guard.
- **Pushes:** aim 1 per row (1.2).
- **Priority 2** (5.4): each row brief carries `Class: bug`.

---

## 6. Owned elsewhere, or handed to the holder (R3)

| item | owner | status |
|---|---|---|
| Bug round 53 close record (`2f543bd2a`) | `c-558@sat` | landed; stay off `bug-round-53-plan.md`. |
| `monitoring-topics-like-lanes.test.mjs` T1/T2 trunk red (2 consecutive, `d8413a849`, `6e3ab0117`) | SPL-6817, `c-622@sat` (`7fb1c1e0`: fix committed, to review) | owned; the holder watches 2.11.3. |
| wf 20 `New error groups on dev after the deploy` HTTP 401; `do_spl_evlog_groups` HTTP 401 `view_door` on dev and prd from this box | SPL-6820 T9 (`c-281@<box2>`) | owned; rulebook 3.1's source 6 cannot be read until it is fixed. |
| `do_gcp_list_alert_incidents` exits 1 on prd with no cause printed (2 runs, `19:16Z`, `19:25Z`) | the holder | a source failure, handed over, not a row: the round read no alert incident this time. |
| Live lanes of the brief (spec 190 W1/W2/B1/H2, spec 162 T9, SPL-6827, SPL-6817, SPL-6821, perf round 21, SPL-6812) and the bug lanes SPL-6823 (`a-681@sat`), SPL-6828 (`a-708@sat`) | live lanes | owned; stay off. |
| The `unknown_token` box (1013 prd WARNINGs in 8 h) | the holder, as a box question | carried. |

---

## 7. Counts

| item | count |
|---|---|
| rows | 2 (both Batch 1, R1 disjoint; rulebook 5.1 aim of 2) |
| inputs re-measured | 10 sources (2 not readable: alert incidents exit 1, evlog groups HTTP 401); 35 prd ERROR entries in 8 h; 1747 prd WARNING entries in 8 h (401s left out); 3 open t1 bug issues; 100 wf 10 runs (9 failed, every red owned or served); 2 failed non-wf10 runs since W (wf 20, owned); 76 commits in `2f543bd2a..6e3ab0117`; the holder's candidate list (221 lines, 48 new); `c-887@sat`'s PASS `068e12bc`; round 53's first inputs (every item accounted); sat's 7800 dispatch briefs (139 in the row 02 corpus, 1 flip); `spl-review-go.tst.sh` on the fix-shape copy (2 failures, cases 24 and 35, as section 3.2 says) |
| red controls | `rc01-b54.sh` v0.2 and `rc02-b54.sh`, each run **twice** each way on `6e3ab0117` (`22:20Z..22:35Z`), every verdict the same both times; rc01 runs its e2e 3 times per bundle (`shellcheck -S warning` rc 0 on both) |
| slug proof | `git log origin/master --since="$W" --oneline -E --grep='\(b54-'` -> 0; `git ls-remote origin 'refs/heads/review/b54-*' 'refs/heads/wip/*b54*' 'refs/heads/*-b54-*' 'refs/heads/*bug-round-54*'` -> nothing (rc 0) (`19:15Z`) |
| first inputs for round 55 | the 05:47Z sat session loss (trace + design note); `c-001` `9fbbf64d` (`spl-spawn-place.func.sh`, after s179-b4); `MessageCard.vue` M3 select box; `hours.md` freeze text (Qto + GCT); seat-rotation poke (spec 060); C4's fence skip (`spl-review-go.func.sh:979`, after b54-02 lands); SPL-6698 N1 (`spawn-window.sh:673-677` start claimed on rc 5); SPL-6721 N4 false hold; b53-01 R7 N1-N3 (first review's msg id); `a-767`/`a-823` N2; `a-769` N1/N2; `a4b540f6`; `c-625` N1-N3; `a-995` N1; and the carried list of section 3.4 |

---

## 8. Panel and reviewer (rulebook 3.2)

- **Editor:** `c-413` (claude, `specs_and_docs` backup).
- **Panel:** one grok seat, `g-734@sat`: **PASS** on v0.2 `3fa178a144908833eb68f4e9fd7fac52ffc4dd78`. Seat file [bug-round-54/seat-grok.md](bug-round-54/seat-grok.md), copied verbatim from `review/c002-bug-round-54-grok-seat` `81bf0fe8db1546c4084878682bd194bec19f03db`.
- **Row reviewer (R7):** section 5.
- **Review history:**
  - 2026-11-29 19:35Z: v0.1 (`a2dd24c10`) drafted on `6e3ab0117`, pushed to `review/c002-bug-round-54-planner` (2 rows: b54-01, b54-02), sent to the dispatch holder `c-002@sat` (`5b281c8f`, `LEASE_CMD=show` at `19:35Z`) on task `dispatch-bug-r54`.
  - 2026-11-29 19:4xZ: the holder confirmed `a2dd24c10` on the review branch and queued the grok panel seat `c002-bug-round-54-grok-panel-seat` (ask `d84d46a3`, `86ffd015`); verdict to the editor and the holder on `dispatch-bug-r54`.
  - 2026-11-29 22:1xZ: the grok panel seat `g-734@sat` **FAILED** v0.1 `a2dd24c10` (`6b31dd8c`, verdict `e4a129cd`; the holder `c-003@sat` sent it back, `f5b7d828`). W1: the recorded `fix-shape` rc01 result did not reproduce (two panel runs: exit 1, then exit 0 with mid-fade colours). Notes: N4 the open row is row 2 (it moves with the UTC hour), N8 corpus 139 and step 3, N9 queue overlap on `c002-review-seat-30min-kick`'s `Spec:` line, N10 the candidate list's `:780`; N1-N3, N5-N7 confirm the plan or name items outside this plan's edits.
  - 2026-11-29 22:3xZ: **v0.2** (editor `c-413`, restored session): W1: section 3.1 gives the cause (the row's 0.12 s fade and `settledBg`'s first-match read); the fix scope adds a fade-off line to the blur; `rc01-b54.sh` v0.2 runs the e2e 3 times per bundle; both controls were run twice each way and section 4 records only verdicts printed both times. N4 (section 4.1), N8 (section 3.2: 139 briefs, 106 GO and 32 holds unchanged, 1 flip at Do step 3), N9 (section 5 R3: 80 queued, 1 `Spec:` line overlap) and N10 (section 3.2) fixed. Rows unchanged in count and files; b54-01 waits for the panel's re-review before it is spawned.
  - 2026-11-29 20:14Z (editor seat rotation, `c-001` `e4b978e4`): state: v0.1 awaits the grok panel verdict; no row queued, nothing on master. Next: fold the panel's objections into v0.2 on this branch, or record its PASS; land v1.0 only after the holder confirms `do_spl_review_line_check` rc 0 on the panel's line; write the close record (`Closes: SPL-6830`) once both rows land.
  - 2026-11-30 00:2xZ: the grok panel seat `g-734@sat` **PASSED** v0.2 `3fa178a14` (`2ab583f2`): rc01 red twice on the base and green twice with the fix shape; rc02 red once and green once. The dispatch holder `c-002@sat` sent GO on `3fa178a14` (`e1e7010f`) and confirmed `do_spl_review_line_check` rc 0 on sat (`DOCS-ONLY`, `5748bade`); on this box `REVIEW_LINE_SYNTAX=1` printed `SYNTAX OK` (rc 0). **v1.0** = v0.2 plus this status line, the panel line above, this entry and the seat file. Non-blocking notes carried: N2 the fence skip at `spl-review-go.func.sh:979` (outside b54-02) goes to round 55; N4 queue overlaps `4ca0362d` (`c002-review-seat-30min-kick`, `Spec:` line only) and `604e1fb2` (review-go parenthesised list, `spl-review-go.func.sh` and its test, a different change from b54-02): the second writer rebases; N6/N7 the lane map read exit 4 (nine `unknown:` lanes, none naming a row file) and `origin/master` moved: the holder re-runs the lane check at placement.
  - Round closed (editor `c-413`, claude), no version bump: rows 01 and 02 both landed. Re-measured on `origin/master` `6fdf01e9c`, `2026-11-30T04:4xZ..05:0xZ`, n=1 per command.
    - **b54-01** `a46c0b2c4` (SPL-6844, committed `2026-11-30T03:30:12Z`, author `c-580` claude): R7 `g-598` grok **PASS** on `972efdedbc6f` (`bc76d6e4`); `do_spl_review_line_check` run by `c-001` on the reviewer's box: rc 0, `OK 4 of 4`, 211 commands read, no MISSING (`66484913`). The review line is in the holder's messages, not in the commit body. `git patch-id --stable` equal on reviewed `972efdedb` and landed `a46c0b2c4` (`5659bb0aaae5`); diffstat 1 file +7 -1 (`releases-row-alternate.test.mjs`). R5: `git merge-base --is-ancestor` rc 0. R11: wf 10 on its own sha (`46348232363`) **success**; wf 16 (`46348232470`), 30 (`46348232462`), 40 (`46348306070`), 50 (`46348232505`) **success**, wf 12 skipped, 0 red. Holder ACCEPTED `ea5e0e49`.
    - **b54-02** `b9a61f33b` (SPL-6846, committed `2026-11-30T03:51:41Z`, author `c-585` claude): R7 `g-603` grok **PASS** on `f94894a51` (`2867ef50`), then re-check PASS on the rebased head `b9a61f33bd9d` (`55ba4369`; the rebase over SPL-6843's case 40 changed `spl-review-go.tst.sh` in context only, func.sh and doc hunks patch-id equal per `c-585` `a5f455fa`); `do_spl_review_line_check` run by `c-001` on the reviewer's box: rc 0, `OK 5 of 5`, 475 commands read, no MISSING (`b54b7950`). Landed sha = reviewed sha (`git patch-id --stable` `2521d7ec581d`); diffstat 3 files +51 -13 (`spl-review-go.func.sh`, `spl-review-go.tst.sh`, spec 157 `spec.md`). The test case is numbered 41, not 39 as the plan said (39 is SPL-6838's, 40 SPL-6843's). R5: `git merge-base --is-ancestor` rc 0. R11: wf 10 on its own sha (`46351836359`) **success**; wf 00 (`46352891605`), 16 (`46351836440`), 21 (`46352456226`), 32 (`46351836445`), 40 (`46352596265`), 60 (`46352674229`), 67 (`46351836483`) **success**, wf 12 skipped, 0 red. Holder ACCEPTED to `c-585` and `g-603` (`a1ad141a`).
    - **R8 branches** (`git ls-remote origin`, `05:0xZ`): `review/c002-b54-01-wui-releases-open-fill-blur` (`972efdedb`), `review/c002-b54-02-orc-review-go-fenced-steps` (`f94894a51`, pre-rebase), `review/c002-b54-02-orc-review-go-fenced-steps-r2` (`b9a61f33b`), `review/c002-bug-round-54-planner` (`3fa178a14`) and `review/c002-bug-round-54-grok-seat` (`81bf0fe8d`) remain until the post-`ACCEPTED` prune by the holder or retro. Seat state (`lane-map.sh --all`) was not read for this record.
