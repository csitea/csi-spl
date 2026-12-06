# Spec 195 build plan - panel seat claude (c-519)

Seat: `c-519`, vendor `claude`. **Same-vendor panel, waiver `1a7c70da`**:
the planner `c-499` is `claude` too (agy out of quota, grok off on prd).
This seat replaces `c-897`, which left the fleet before it reviewed.
Plan read: `csi-spl-doc/doc/md/spec-195-build-plan.md` v0.1 on branch
`review/c-499-spec195-build-plan` at
**`905a1f5fa0a1014de154ccf506dac8939dbc9dc3`** (`git ls-remote origin
refs/heads/review/c-499-spec195-build-plan` -> that sha, 2026-12-06T04:3xZ;
one commit on `3b9ece70e`, `git diff --stat 905a1f5f~1 905a1f5f` -> 1 file,
+610). Base `3b9ece70e188b40126784ad634336d66f93d84b6`; `origin/master` at
review time `a04fe497b2c541b5773bd4f619e2116a23726ab7` (2 commits past the
base). Issue: SPL-6608. A doc review of the plan only; row code is read only
at the cited sites.

The commands ran from the repo root of this seat's worktree (git calls as
the repo's owning user; that prefix is left out). "plan:N" is line N of the
plan at `905a1f5f`, read with
`git show 905a1f5f:csi-spl-doc/doc/md/spec-195-build-plan.md | sed -n Np`;
"spec:N" is line N of `csi-spl-doc/specs/195-message-revoke/spec.md` on
`3b9ece70e`.

## Verdict on 905a1f5f: FAIL

Five defects (W1-W5) to fold into v1.0. W2 (the WUI goes live before its
hub route and before the box-facing readers skip revoked rows) and W3 (a
hidden shared file in batch 3) change the order; W1 is a coverage gap; W4
is R3 drift; W5 a wrong path. Everything else holds: all 110 cited
file:lines read the same on `3b9ece70e` and `origin/master` (check 4), the
baseline commands reproduce (section 0), R1 holds on the listed paths
(check 3), the form parses (check 7), and the hygiene sweep is clean
(check 8). This seat signs v1.0 once W1-W5 are folded in or answered.

## 0. Baseline (plan section 1.1), re-run

- `git grep -c -E 'message_revocations|box_revokes|message_revoke_policy|message_revoked|topic_revoked|REVOKED-TOPIC' <ref> -- csi-spl-api csi-spl-rdb csi-spl-wui/src csi-spl-orc | wc -l`
  -> `0` on `3b9ece70e` and on `origin/master`.
- `git grep -n -E 'source_msg|Source-Msg' <ref> -- csi-spl-orc | wc -l` -> `0`
  on both.
- `git ls-tree --name-only <ref> csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1`
  -> `0355_join_token_channels.sql` on both;
  `git ls-remote origin 'refs/rdb-claims/*' | sort | tail -1` -> `refs/rdb-claims/0356`.
- `ls csi-spl-wui/i18n/locales | wc -l` -> `19`.
- `git merge-base --is-ancestor de1db7f52 3b9ece70e` -> rc 0;
  `git log --oneline de1db7f52..origin/master -- csi-spl-doc/specs/195-message-revoke | wc -l` -> `0`.

## 1. Coverage (check 1)

- Spec section 7: spec:519-530 -> 12 rows T1-T12. Plan action table
  plan:151-163 -> 12 rows: T1-T7, T9, T10, T11 as change rows (T11 in two
  pushes), T8 merged into T6 with its reason (P5, plan:321-325, the
  `wui-lang-review` gate), T12 a run (plan:163). None dropped.
- Out of scope (spec:539-545: reverts, rollbacks, terraform destroys,
  transcript rewrites, agent revokes, unrevoke): `grep -niE 'unrevoke|revert|rollback|transcript' plan.md`
  -> only plan:19 (the owner's answers, recalled), plan:378 ("No `op`
  column (Q3: no unrevoke)"), plan:528 ("never
  reverts") and plan:562-563 (section 6, "Not in this round"). Nothing out of
  scope is planned.
- **Gap: W1** (forwards, copies, mirrors, poll answers).

## 2. Order (check 2)

- Migrations before the store and hub rows: the plan orders by "landed"
  (T2 after "T1, T9 landed", plan:155; T3 after T1, T2, plan:157). The
  deploy itself holds the order: `sed -n 718,727p .github/workflows/20_hub-build-deploy.yml`
  -> "apply the schema BEFORE rolling the new revision ... The matrix runs
  dev and prd as separate jobs; each migrates its own env before its roll",
  and `grep -n "csi-spl-rdb/src/sql/postgres/spool-hub/\*\*" .github/workflows/20_hub-build-deploy.yml`
  -> `59:` (a migration alone triggers the hub deploy). So a migration is
  applied on dev and on prd before any revision that reads it rolls. Holds;
  N2 asks the plan to say so.
- T4 after T2 and T5 (plan:158); T10 after T2, T9 (plan:160); T7 after T6
  (plan:159); T11 push 2 after T6 served (plan:161); T12 last, after T2-T7
  served and the owner's GO (plan:163). Each matches spec:522-530 or is
  stricter (P2-P4, plan:308-320).
- i18n after the WUI keys: T8 is a step inside T6 after the keys are written
  (plan:471-474). Holds.
- **WUI after its hub route: fails. W2.**

## 3. R1 per batch (check 3)

Each batch's paths from plan:175-258, one per line as `<row> <path>`, then
`awk '{print $2}' bN.txt | sort | uniq -d`:

```text
b1: 28 paths, dup: []
b2: 35 paths, dup: []
b3: 32 paths, dup: []
b4: 2 paths, dup: []
```

R1 holds on the paths the plan lists. It does not hold on a path the plan
leaves out: **W3** (`memory.go` in batch 3). Also checked, no overlap: T9's
`spool ask` reaches the hub through `hubclient/ask.go`
(`git show 3b9ece70e:csi-spl-api/src/go/spool-hub-api/internal/action/ask.go | grep -n 'hc\.'`
-> `104:	return hc.Ask(ctx, in.Op, in.Fleet, body)`;
`git grep -n 'func (c \*Client) Ask(' 3b9ece70e` -> `hubclient/ask.go:15`),
not through T5's `hubclient.go`; `FleetAsk` is declared in
`store/fleet_ask.go:39`, not in `memory.go`.

## 4. Cited file:lines (check 4)

110 citations from plan:76-116 and plan:175-258 (file, line, expected token)
checked on both refs with `git show <ref>:<file> | sed -n <N>p | grep -E <token>`:
0 misses on `3b9ece70e`, 0 on `origin/master` (3 pattern-escape misses of
the checker were read by eye: `store/flow_fold.go:347`
`coalesce((SELECT left(r.body, 400) FROM messages r ...`,
`spl-unanswered-sweep.func.sh:627` `THEN regexp_replace(left(l.body, 400), ...`,
`topic-archive.mjs:20` `const TOPIC_ADMIN_ROLES = Object.freeze(['biz_owner', 'admin'])`).

Drift since the base: `git diff --stat 3b9ece70e origin/master` -> 6 files,
among them `hub/server.go` (+1, at `:676`, `s.routeTasks(mux)`, outside the
cited `:593-609`; `sed -n 592,610p` is byte-equal on both refs),
`hub/openapi.json` (+776) and `specs/003-spool-message-bus/contracts/http-v1.md`
(+7), both row files of T2 / T11, by SPL-7344 (`a04fe497b`, `d7e8decb7`). No
cited line drifted.

Paths named but not on the tree:
`git cat-file -e 3b9ece70e:<path>` fails for
`csi-spl-doc/lang-review` (**W5**). Every other existing path the rows name
is on `origin/master` (`git cat-file -e origin/master:<path>` over the
expanded row lists -> no failure).

## 5. Rows (check 5)

- Kinds and vendors against cnf
  (`git show origin/master:csi-spl-cnf/csi-spl/all.env.yaml | sed -n 1677,1684p`):
  `complex_coding: { claude: 90, agy: 10, backup: agy }`,
  `simple_coding: { claude: 44, agy: 41, codex: 15, backup: agy }`,
  `tests: { claude: 70, agy: 15, codex: 15, backup: agy }`,
  `specs_and_docs: { agy: 80, mistral: 15, claude: 5, backup: claude }`,
  `i18n: { agy: 100, backup: claude }`. Every row's vendor is `claude`
  (plan:151-163); no `mistral` on any row: `grep -n mistral plan.md` ->
  plan:127, 129, 130, 156 (T6 "never"), 429, 462, 583, all exclusions.
- R7: every change row names `agy (fallback / claude waiver)`
  (plan:151-160), docs-only T11 after the land (plan:154, 161). cnf
  `agent_split_review.code_review: { agy: 100, backup: claude }`,
  `same_vendor_fallback: false` (all.env.yaml:1704-1707). Rulebook 2.7.2
  accepts a same-vendor review only from an agy seat that fell back to a
  claude model; the plan's "fresh claude waiver seat" (plan:140-142) is the
  holder's call at placement, as the brief allows. No mistral R7 seat.
- Red controls: every row has one (plan:151-163); T1's works as written:
  `git show 3b9ece70e:.../store/rls_test.go | sed -n 131p` ->
  `if !on || !force {` (the test reads `relforcerowsecurity`, so dropping
  `FORCE` turns it red). The i18n check is `do_spl_lang_review_gct`
  (plan:131, 471-474): `git grep -l 'do_spl_lang_review_gct()' 3b9ece70e -- csi-spl-orc`
  -> `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh`.
- Named tools exist on `3b9ece70e`: `TestHelloMsgVersionsOptional`
  (`wire/v2_test.go:73`), `do_rdb_migration_next`
  (`rdb-migration-next.func.sh`), `do_check_pre_push_e2e` with
  `WUI_E2E_RANGE` (`check-pre-push-e2e.func.sh:51`), `lint-mdlinks`
  (`check-pre-push-lint.func.sh:41`, `:74`), `sync-help.mjs --check`
  (`sync-help.mjs:15`, `:105`).
- Test columns: present for T1, T2, T3, T4, T5, T6, T9, T10; T7 (plan:510-516)
  and T11 (plan:426-438) name their done check and red control but no
  "Test column" line (N4).

## 6. R3: lanes and queue (check 6)

`bash <desk>/csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh --check <row paths, comma-separated> --agent c-519`,
one run per row, 2026-12-06T04:3xZ (new migrations as `0357_...` /
`0358_...`, the locales as `en.json`):

| row | rc | owning lane(s) |
|---|---|---|
| T1 | 4 | none; 11 lanes record no files |
| T5 | 4 | none; the same 11 |
| T9 | 4 | none; the same 11 |
| T11 (both pushes) | 3 | `c-073` (`c-073-c001-spl7064-land-c837-branch`): `doc/help/message-actions-and-formatting.md`, `src/public/help-md/message-actions-and-formatting.md`; **`c-502` (`c-502-c002-s185-f7-docs-help`): `specs/003-spool-message-bus/contracts/wui-live-ws.md`** |
| T2 | 3 | `c-073`: `hub/openapi.json` |
| T6 | 3 | `c-073`: `i18n/locales/en.json`, `components/MessageCard.vue`, `utils/spool-client.mjs`, `spool-client-mock.mjs`, `spool-client-lazy.mjs` |
| T3 | 4 | none; the same 11 |
| T4 | 4 | none; the same 11 |
| T7 | 4 | none; the same 11 |
| T10 | 4 | none; the same 11 |

The 11 rc-4 lanes: `c-107`, `c-136`, `c-150`, `c-213`, `c-244`, `c-265`,
`c-267`, `c-292`, `c-333`, `c-458`, `c-884` (the plan's 9, plan:277-278,
plus `c-292` and `c-333`). SPL-7064 and SPL-7333 have not landed:
`git log origin/master --since=2026-12-01 --grep=SPL-7064 --format='%h %s'`
-> one hit, `ebb1a8c18 docs(help, SPL-7295): ...` (a mention, not the
land); `--grep=SPL-7333` -> one hit, `14a183e5d docs(spec-200-plan, SPL-7341): ...`
(a mention).

Spawn queue: `cd <desk>/csi-spl-orc && ./run -a do_spl_spawn_queue` at
2026-12-06T04:38:38Z -> rc 0, 33 lines; `grep -ciE '195|revoke'` -> `0`. No
queued row names a spec 195 row file.

So: no row file is touched by a queued lane; T2, T6, T11 files are held by
live lanes (T2 / T6 already wait for SPL-7064 in the plan; T11 push 1 does
not: **W4**).

## 7. The form (check 7)

The plan's `poll` block (plan:594-602) parsed with the WUI's own grammar,
`parsePoll` and `pollProblems` from `csi-spl-wui/src/utils/poll.mjs`
(`origin/master`), node v20.20.2:

```text
poll segments: 1
questions: 2, both radio
Q1 keys: A, B, C   Q2 keys: A, B
problems: []
```

Keys are 1 character (limit 3). plan:592 says the first option of each is
the recommendation, and plan:604-610 gives the why of each option. Holds.

## 8. Hygiene (check 8)

`git clone -q --shared --no-checkout <worktree> <scratch>/clone-905a && git -C <scratch>/clone-905a checkout -q 905a1f5f`,
then `cd csi-spl-iac && HYGIENE_TREE=<scratch>/clone-905a HYGIENE_MSG_RANGES=3b9ece70e..905a1f5f ./run -a do_check_dist_hygiene`
-> rc 0, `INFO commit-message hygiene: clean over 1 commit message(s)`,
`INFO distribution-hygiene: clean over the tracked tree`.

## 9. Defects

- **W1. Forwards, copies, mirrors and poll answers are not in any row.**
  Spec:407-409 revoke `copied_from` copies, `mirror_of` DM mirrors and the
  answers to a revoked poll "with the source in the same act", and forwards
  once spec 185 F1 has landed its `fwd_of` column; spec:461 makes the hub
  walker trace them. F1 has landed: `git log -1 --format='%h %s' 3b9ece70e -- 'csi-spl-rdb/src/sql/postgres/spool-hub/*fwd*'`
  -> `6d2523f2d feat(s185-f1-rdb-fwd-of, SPL-6780): messages.fwd_of nullable uuid ...`,
  `git merge-base --is-ancestor 6d2523f2d 3b9ece70e` -> rc 0. Yet plan:563
  says "Forwards follow only after spec 185 F1 lands", and
  `grep -nE 'mirror|copied_from|fwd_of|poll answer' plan.md` -> no line. T2's
  work (plan:446-452) revokes only "the D6 set". Fix: T2's work, done test
  and red control name the same-act set (`mirror_of`, `copied_from`,
  `fwd_of`, the poll's answers) per spec 5.2 and 6.1 (a); drop the stale
  plan:563 sentence. (No Go code writes `fwd_of` yet:
  `git grep -n fwd_of 3b9ece70e -- csi-spl-api/src/go | grep -v _test` -> none;
  the hop is still due because the column exists.)
- **W2. The WUI goes live before its hub route and before the box-facing
  readers skip revoked rows.** T6 depends on "T11 push 1 landed; SPL-7064
  and SPL-7333 landed" (plan:156), not on T2 or T3, and sits in batch 2 with
  T2 (plan:203-204); T3 is batch 3 (plan:226). A T6 land deploys the WUI on
  dev and prd and shows "Revoke…" to admins while (a) `PUT …/revoke` may not
  be served yet (the brief's "WUI after its hub route"), and (b) after T2,
  every reader of spec 5.1 still hands the revoked text to agents until T3
  is served, against the owner's Q6 (spec:59, "Revoke the text now").
  Fix: T6 lands only after T2 **and** T3 are served on dev and prd
  (`do_check_deploy_lag` on each sha), e.g. T6 to batch 3 after T3 and T7 to
  batch 4, or T6 codes in batch 2 on the mock client and its push waits for
  that check. Say in 2.2 which, and what keeps `PUT …/revoke` unreachable
  in the window between T2 and T3 (no UI calls it; name that as the guard).
- **W3. Batch 3 shares `store/memory.go` between T3 and T4.** plan:248-249
  says "`memory.go` is T3's only (T4's store is new files)". A memory store
  keeps its state as a field of `type Memory struct` in `memory.go`
  (`git show 3b9ece70e:.../store/memory.go | sed -n '19p;37p;96,97p;115p'`
  -> `type Memory struct {`, `asks map[[3]string]FleetAsk // rdb 0097 fleet_asks`,
  `// marketing_metrics_memory.go (rdb 0244, ...), guarded by mu` /
  `mktMetrics *memMarketingMetrics`, `// topic_priority_memory.go (rdb 0215): ...`;
  the struct is 117 lines). T4's new `box_revokes_memory.go` needs its map
  there. Fix: list `memory.go` in T4 and serialise it with T3 (T4 after T3,
  or T3 and T4 in different batches), or have T2 (batch 2, already on
  `memory.go`) declare the `box_revokes` field.
- **W4. R3 drift: T11 push 1 is not clear.** plan:275 says "T11 push 1 is
  clear (contracts only)". At 04:3xZ `lane-map.sh --check` on T11's paths
  -> rc 3, `specs/003-spool-message-bus/contracts/wui-live-ws.md owned by c-502 c-502-c002-s185-f7-docs-help`.
  The exit-4 list also grew from 9 to 11 (`c-292`, `c-333`). Fix: re-read
  section 2.3 on the v1.0 sha; T11 push 1 waits for `c-502` or splits
  `wui-live-ws.md` out of push 1, and T6 (which codes against those frames,
  plan:156) waits with it.
- **W5. T8's report path is wrong.** plan:221 and plan:225 name
  `csi-spl-doc/lang-review/<run>.json`. The action writes
  `csi-spl-wui/i18n/lang-review/<run id>.json`:
  `git show 3b9ece70e:csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh | sed -n 42p`
  -> `# @param LANG_GCT_OUT_DIR (optional) - default <tree>/<locales dir's parent>/lang-review (csi-spl: csi-spl-wui/i18n/lang-review)`;
  `git ls-tree -d -r --name-only 3b9ece70e | grep lang-review` ->
  `csi-spl-wui/i18n/lang-review`. Fix the path in 2.2 and the disjoint line
  (T6 is then `csi-spl-wui/` only).

## 10. Notes

- **N1.** The seat id is stale: plan:37, plan:582 and plan:587 name `c-897`;
  this seat is `c-519`.
- **N2.** Say in 2.2 that the hub deploy migrates each env before its roll
  (`20_hub-build-deploy.yml:718-727`), so "T1 landed" is enough for T2 / T3 /
  T4 and nobody waits on a separate migration check.
- **N3.** T1 leaves `rlsTables` in `rls_test.go` unedited (plan:178-180,
  c-073 holds the file). The ENABLE + FORCE check still covers the new
  tables (it reads `pg_class`), but the reverse check ("expected a
  tenant_id table") will not; every recent tenant migration added its
  tables there (e.g. rdb 0341 `workspace_kind_pauses`,
  `rls_test.go:107-108`). A one-line follow-up once SPL-7064 lands.
- **N4.** T7 (plan:510-516) and T11 (plan:426-438) carry no "Test column"
  line; name it (T7: the e2e file and `do_check_pre_push_e2e`; T11:
  `lint-mdlinks`, `help-sync.test.mjs`, `sync-help.mjs --check`).
- **N5.** Batch 3 names its test files only as "their tests" (T3, plan:233)
  and "the `ws` hello tests" (T4, plan:507). Name them, so the R1 check
  covers test files too (a `QueuedFor` test of T3 and T4's hello drain test
  may share a file).
- **N6.** The kind table (plan:125-131) omits `codex` (15 in
  `simple_coding` and `tests`) and `mistral` (15 in `specs_and_docs`) from
  the cnf mix; the placer may draw them. Harmless here (every row names
  `claude`), but say the plan's vendor column binds.
- **N7.** Rulebook 3.1 asks for a target box per row; the plan's table, like
  the spec 192 plan's (`spec-192-build-plan.md:199`), has none. Not a defect
  against the form.

## 11. Signatures

| plan sha | verdict | seat |
|---|---|---|
| `905a1f5fa0a1014de154ccf506dac8939dbc9dc3` (v0.1) | FAIL (W1-W5) | `c-519`, `claude` (same-vendor panel, waiver 1a7c70da) |
