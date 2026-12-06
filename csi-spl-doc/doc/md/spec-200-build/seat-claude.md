# Spec 200 build plan - panel seat claude (c-226)

Seat: `c-226`, vendor `claude`. **Same-vendor panel, waiver `1a7c70da`**
(c-001 ruling `401c14aa`): the planner `c-203` is `claude` too.
Plan read: `csi-spl-doc/doc/md/spec-200-build-plan.md` v0.1 on branch
`review/c-203-spec200-build-plan` at
**`194b3be4cccdee1a5bc316cad09ef1f0e000bf73`** (`git ls-remote origin
'refs/heads/review/c-203*'` -> that sha, 2026-12-06T00:0xZ). Base
`ec2f3050e`; `origin/master` at review time
`715ae933131ae917f731a703f36b5ceb19259f88`.
Issue: SPL-7341. A doc review of the plan only; no row code is read beyond
the cited sites.

The commands below ran from the repo root of this seat's worktree (git
calls as the repo's owning user; that prefix is left out here). "plan:N" is
line N of the plan at `194b3be4c`, read with
`git show 194b3be4c:csi-spl-doc/doc/md/spec-200-build-plan.md | sed -n Np`;
"spec line N" is line N of `csi-spl-doc/specs/200-prompt-docs/spec.md` on
`ec2f3050e`.

## Verdict on 194b3be4c: FAIL

Five defects (W1-W5) to fold into v1.0. W1 and W2 change a dependency and
the collision list; W3 is live state that the plan's own rule already
covers. Everything else holds on the tree: every file:line the plan cites
is the same on `ec2f3050e` and on `origin/master` (check 4), R1 holds
(check 3), and the form parses (check 7). This seat signs v1.0 once W1-W5
are folded in or answered.

## 1. Coverage (check 1)

- Spec 200 section 7 rows: spec lines 340-347 -> 8 rows PD-1..PD-8. Plan
  action table plan:150-157 -> 8 rows PD-1..PD-8, none merged, none
  deferred; PD-6 stays conditional on OQ3 (plan:155; spec line 345
  "conditional on OQ3 A"). Row count 8 <= 10 (rulebook 1.1).
- Out of scope: spec lines 238-245 put the task save check in spec 187 S7
  and the run-time read in S5; the plan adds no row for them (plan:284-288,
  its N2). Spec 6.2 items 10-12 stay as they are; PD-8 seeds items 2-9
  only (plan:206-207). Nothing out of scope is planned.
- D1-D5, each checked:
  - **D1** (cap test and `:306` reader to PD-2):
    `git show ec2f3050e:csi-spl-api/src/go/spool-hub-api/internal/hub/topic_loop_prompt_cap_test.go | sed -n 21,22p`
    -> `if store.TopicLoopPromptMax != 8000 {` /
    `t.Fatalf("TopicLoopPromptMax = %d, want 8000", ...)`. Raising the store
    constant in PD-2 turns this hub test red, so the test moves with the
    constant. Justified. The reader `hub/topic_loop.go:306` ->
    `dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10))` is
    spec 5.1's "hub HTTP body reader" row (spec line 274); landing it with
    the cap is consistent.
  - **D2** (e2e cap lines and `-doctree-mock.ts` to PD-5):
    `git show ec2f3050e:csi-spl-wui/tests/e2e/topic-loops-dialog.test.mjs | sed -n 217p`
    -> `ok('3 the prompt box takes up to 8000 characters ...', maxLen === 8000, maxLen)`:
    pinned by the constant PD-5 raises. Justified.
  - **D3** (PD-6 to batch 4):
    `git show ec2f3050e:csi-spl-wui/src/utils/ai-prompt-doc.ts | sed -n 26p`
    -> `const r = (await import('~/components/workspace-docs/-doctree-mock')).mockDocTree('GET', path)`:
    PD-6's read on the mock tenant goes through `-doctree-mock.ts`, which D2
    gives PD-5. Justified.
  - **D4** (test file name):
    `git cat-file -t ec2f3050e:csi-spl-orc/src/bash/tests/spl-desk-doctree.tst.sh`
    -> missing;
    `git grep -c do_spl_desk_doctree ec2f3050e -- csi-spl-orc/src/bash/tests/desk-doctree.tst.sh`
    -> `4`. `orch-prompt-tick.md` section 1:
    `git show ec2f3050e:csi-spl-doc/specs/187-scheduled-tasks-activities/orch-prompt-tick.md | sed -n 24,28p`
    -> "It exports the Qto doc ... with `do_spl_desk_doctree export` ... and
    sends it". Justified.
  - **D5** (kind detection, channel reset): `store/scheduled_task.go:346` ->
    `"notify": ..., "agent": a.Prompt != "" || a.Agent != ""}`;
    `store/channel_loop.go:266` -> `resetCounts = e.Prompt != nil || e.Triggers != nil`.
    Both must learn `PromptDocID`. Justified.

## 2. Order (check 2)

- Store and hub before WUI: PD-2 (batch 1) -> PD-3 (2) -> PD-5 (3) ->
  PD-6 and PD-7 (4) (plan:166-203). Matches spec 7's "depends on".
- Migration before the reader deploys: PD-2 carries the migration and the
  store code that reads it in one row, and the hub deploy applies the
  migrations per env before it rolls:
  `grep -n 'Apply DB migrations before rolling' .github/workflows/20_hub-build-deploy.yml`
  -> `727:      - name: Apply DB migrations before rolling (do_spl_db_bootstrap)`.
  PD-3 reads the new columns one batch later. Holds.
- i18n after the WUI keys: the keys and the 19 locales are one row (PD-5)
  with `do_spl_lang_review_gct` (plan:154, plan:190-191). Holds.
- PD-4 after PD-3 is served on prd (plan:153, plan:384-385, its N3). Holds.
- The live proof last: none is planned, see **W5**.
- PD-8's prerequisite is the wrong row, see **W1**; PD-8 also reads through
  a reader it is not ordered after, see **W4**.

## 3. R1, disjoint files per batch (check 3)

The files of plan:166-210, one `<row> <path>` line each, one file per
batch, then `cut -d' ' -f2 bN.txt | sort | uniq -d`, and across all batches:

```text
b1 rows=PD-1 PD-2  files=16 dup: (none)
b2 rows=PD-3       files=8  dup: (none)
b3 rows=PD-4 PD-5  files=24 dup: (none)
b4 rows=PD-6 PD-7  files=6  dup: (none)
cross-batch shared: api/hub/topic_loop.go (PD-2 b1, PD-3 b2)
                    wui/tests/e2e/topic-loops-dialog.test.mjs (PD-5 b3, PD-7 b4)
```

Batch 5 is PD-8 alone. Both shared files are serialised across batches, as
plan:177 and plan:117 say. R1 holds.

## 4. Every cited file:line, on ec2f3050e and origin/master (check 4)

One `git show <sha>:<file> | sed -n <N>p` per site, for `ec2f3050e` and for
`origin/master` (`715ae9331`). The line read was the same on both shas for
every site:

| site | line read |
|---|---|
| `store/topic_loop.go:56, 86, 135-136, 137, 458, 460` | `TopicLoopPromptMax     = 8000 ...`; `type TopicLoop struct {`; `// TopicLoopEdit: ... A changed Prompt or Triggers` / `// resets HourStart and FiresInHour. ...`; `type TopicLoopEdit struct {`; `func normTopicLoop(l TopicLoop) (TopicLoop, error) {`; `if l.Prompt == "" \|\| len([]rune(l.Prompt)) > TopicLoopPromptMax ...` |
| `store/channel_loop.go:51, 188, 231, 266` | `type ChannelLoop struct {`; `func channelLoopAsTopic(l ChannelLoop) TopicLoop {`; `row, err := newTopicLoop(tenant, t)`; `resetCounts = e.Prompt != nil \|\| e.Triggers != nil` |
| `store/scheduled_task.go:35, 58, 107, 344, 346, 365` | `TaskPromptMax = 4000 // characters`; `var TaskRunErrors = []string{...}`; `type TaskActionSpec struct {`; `func checkTaskAction(kind string, a TaskActionSpec) bool {`; `... "agent": a.Prompt != "" \|\| a.Agent != ""}`; `return runeLen(strings.TrimSpace(a.Prompt), TaskPromptMax) && ...` |
| `hub/topic_loop.go:168, 169, 288, 306, 471` | `func (s *Server) loopJSON(...`; `out := map[string]any{"loop_id": ...`; `type loopBody struct {`; `MaxBytesReader(w, r.Body, 64<<10)`; `MaxBytesReader(w, r.Body, 64<<10)` (`:463-470` show the loop-order route: `TopicLoopOrderStore`, `LoopIDs`) |
| `hub/topic_loop_fire.go:56, 71, 398, 403, 424, 516, 570` | `const topicLoopQuoteMax = 600`; `const topicLoopPromptMark = "Loop prompt (background; "`; `func (s *Server) loopSkip(`; `func (s *Server) loopSend(`; `counted, fired, err := ls.CountTopicLoopFire(...)`; `func (s *Server) loopMessage(`; `func (s *Server) loopStorePrompt(` |
| `hub/wsdoc_tree.go:78, 122, 318, 437, 455` | `const DocTreeMaxItems = 20000`; `func (s *Server) routeDocTree(mux *http.ServeMux) {`; `c, ok := s.docTreeCaller(w, r, rbac.DocsRead)` (3 times) |
| `hub/openapi.json:1181, 21773, 22068` | `"maxLength": 8000,` (3 times) |
| `msg/msg.go:42, 212, 213` | `MaxBodyBytes = 64 * 1024 // 64 KiB`; `if len(m.Body) > MaxBodyBytes {`; `return fmt.Errorf("body %d bytes exceeds limit %d", ...)` |
| tests: `hub/topic_loop_prompt_cap_test.go:20, 22`; `hub/topic_loop_fire_test.go:116`; `store/topic_loop_test.go:61`; `store/channel_loop_test.go:182`; `store/scheduled_task_test.go:111, 126`; `hub/openapi_routes_test.go:314, 399` | `prompt := strings.Repeat("😀", store.TopicLoopPromptMax)`; `... want 8000`; `if l.Prompt == "" \|\| len([]rune(l.Prompt)) > store.TopicLoopPromptMax ...`; `"prompt over 8000": ...` (2 files); `"cron until S12b": ...`; `TaskActionSpec{Prompt: strings.Repeat("ä", TaskPromptMax+1)}`; `func TestOpenAPIRoutes(`; `func TestOpenAPIRoutesRouteWithoutOperation(` |
| orc: `spl-orch-prompt-tick.func.sh:19, 34, 95`; `spl-desk-doctree.func.sh:73, 225` | the doc id `be6e6b23-...` (2 lines); `DOCTREE_ARGS="export $doc"`; the read verb list; `# _spl_desk_doctree_full_ids <array name>: ...` |
| wui: `topic-loops.mjs:54, 169`; `TopicLoopsDialog.vue:36, 247`; `i18n/locales/en.json:1129`; `ai-prompt-doc.ts:43, 58`; `-doctree-mock.ts:469`; `msg-ai-actions.mjs:48`; `tests/unit/topic-loops.test.mjs:88, 93`; `tests/e2e/topic-loops-dialog.test.mjs:14, 217` | `export const LOOP_PROMPT_MAX = 8000`; `if (prompt.length > LOOP_PROMPT_MAX) return KEY + 'err_prompt_long'`; `:maxlength="LOOP_PROMPT_MAX"`; the import line; `"err_prompt_long": "The prompt is longer than 8000 characters.",`; `export async function readStatusPromptDoc(api: Api) ...`; `}`; `export function mockDocTree(...`; `export const STATUS_PROMPT_DOC_TITLE = ...`; the 1..8000 test and `'x'.repeat(8001)`; the two e2e cap lines |
| `csi-spl-cnf/csi-spl/all.env.yaml:1603, 1610, 1619, 1677, 1684` | `mistral_ui_allowed: false`; `mistral_coding_allowed: false`; `mistral_review_allowed: false`; `agent_split_by_kind:`; `orchestration:  { claude: 100, backup: grok }` |

The other baseline claims:

- `git grep -n err_prompt_long ec2f3050e -- 'csi-spl-wui/i18n/locales/*.json' | awk -F: '{print $3}' | uniq -c`
  -> `19 1129` (plan:93 holds).
- `git ls-tree ec2f3050e csi-spl-api/src/go/spool-hub-api/internal/promptdoc | wc -l`
  -> `0`; the same for `internal/hub/prompt_doc.go` -> `0`;
  `git grep -l 'prompt_doc' ec2f3050e -- csi-spl-api csi-spl-rdb csi-spl-wui/src csi-spl-orc/src | wc -l`
  -> `0` (plan:59-63 hold).
- The rdb head on both shas is `0355_join_token_channels.sql`;
  `git ls-remote origin 'refs/rdb-claims/*'` highest -> `0356`
  (plan:64-66 hold).
- `git merge-base --is-ancestor 9852bd972 ec2f3050e` -> rc 0.
- `git diff --numstat 9852bd972 ec2f3050e -- <the row files>` -> the four
  files of plan:74-76 with the same counts, **plus**
  `12 1 csi-spl-wui/src/components/workspace-docs/-doctree-mock.ts` (N2).
- `git diff --numstat ec2f3050e origin/master -- <the same files>` -> empty:
  nothing drifted since the base.
- `git grep -n '^func Test' ec2f3050e -- csi-spl-api/src/go/spool-hub-api/internal/store/loop_prompt_cap_test.go`
  -> `TestLoopPromptCap8000` at `:18`, `TestLoopPromptCapRDB` at `:52`
  (PD-2's red control names a test that exists).
- `TaskActionSpec` `:1004-1012`:
  `git show ec2f3050e:csi-spl-doc/specs/187-scheduled-tasks-activities/spec.md | sed -n 1005p`
  -> `type TaskActionSpec struct {`: spec 187 lines, as plan:82 says.

No cited site drifted.

## 5. Per row: red control, tests, vendor, kind, batch, R7 (check 5)

| row | kind | vendor | R7 | red control | test column | batch |
|---|---|---|---|---|---|---|
| PD-1 | simple_coding | claude | agy, else the claude waiver seat | drop the 2-block refusal -> the 1 fence + 1 `attrs.src` case fails | `go test ./internal/promptdoc/...`, api run-all-tests | 1 |
| PD-2 | complex_coding | claude | same | `0340` CHECK at 8000 -> `TestLoopPromptCapRDB` fails at 20,000; XOR CHECK dropped -> the both-set insert fails the test | store and hub packages, `PRE_PUSH_TIER=full` | 1 |
| PD-3 | complex_coding | claude | same | `store.WithHuman` in `readPromptDoc`; the read after `CountTopicLoopFire` | hub package, `PRE_PUSH_TIER=full` | 2 |
| PD-4 | simple_coding | claude | same | the tick back on `export` | `go test ./cmd/spool/...`, two `.tst.sh`, pre-push | 3 |
| PD-5 | simple_coding + GCT | claude | same | cap at 8000; a raw string -> `i18n-no-raw-text` | typecheck, unit suite, selected e2e, gzip budgets, `do_spl_lang_review_gct` | 3 |
| PD-6 | simple_coding | claude | same | the whole doc returned -> the notes-absent assertion fails | typecheck, `msg-ai-actions` unit and e2e | 4 |
| PD-7 | tests | claude | same | drop the error render (scratch copy) | two e2e files | 4 |
| PD-8 | simple_coding + docs | claude | same | a seeded doc with 2 fences -> the self-check fails | seed `.tst.sh`, `help-sync.test.mjs`, hygiene, drift | 5 |

- Every row has a red control (a mutation that fails the new test, passes
  without it), a test column, a kind, a vendor and a batch (plan:150-157,
  plan:311-477). No `mistral` row; no `mistral` R7 seat.
- Kinds against `all.env.yaml:1677-1684` and the kind table: consistent.
- The only i18n row, PD-5, is checked with `do_spl_lang_review_gct`
  (plan:154, plan:413-414);
  `git grep -n '^do_spl_lang_review_gct()' ec2f3050e` ->
  `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh:76`. PD-8's help
  is English only:
  `git ls-tree -r --name-only origin/master csi-spl-doc/doc/help | grep -E '/[a-z]{2}/'`
  -> empty, so no GCT check is owed there.
- Every existing file the rows and test columns name is on `ec2f3050e`
  (`git cat-file -t ec2f3050e:<path>` per path, 64 paths): only
  `wui/src/utils/prompt-doc.mjs` (a new file of PD-5) and the old PD-4
  test name (D4) are missing; `wui/src/public/help-md` is a tree.
- The Go test columns run whole packages (`go test ./internal/store/...`,
  `./internal/hub/...`), which covers the other tests that use the changed
  types: `git grep -l TaskActionSpec ec2f3050e -- 'csi-spl-api/*_test.go'`
  -> also `store/channel_move_tasks_postgres_test.go` and
  `store/crosstenant_test.go`; `TopicLoopEdit` -> also
  `store/topic_loop_window_test.go`. R2 holds (N4).
- R7: rulebook 2.7.2 (`csi-spl-doc/doc/md/rounds-rulebook.md:112`) says "a
  claude seat on a claude author's row is still refused" outside the agy
  model fallback; the plan relies on waiver `1a7c70da` for every row
  (plan:140-144). See N5.

## 6. R3, live and queued lanes (check 6)

`lane-map.sh --check <57 row paths> --agent c-226`, 2026-12-06T00:01:22Z
(the paths of plan:166-210, `rdb/0357_prompt_docs_and_20k_cap.sql` for
PD-2, two of the 19 locale files) -> **rc 3**:

```text
.../internal/store/scheduled_task.go owned by c-213 c-213-c002-s187-s12b-cron-store-runner
.../internal/store/scheduled_task_test.go owned by c-152 c-152-c002-s187-s1b-purge-deleted-tasks
.../internal/store/scheduled_task_test.go owned by c-213 c-213-c002-s187-s12b-cron-store-runner
csi-spl-wui/src/utils/spool-client-lazy.mjs owned by c-136 c-136-c002-ci-spl7332-initial-js-winback
csi-spl-wui/src/utils/spool-client.mjs owned by c-136 c-136-c002-ci-spl7332-initial-js-winback
WARN 5 path(s) overlap another live lane
```

- **PD-2 After SPL-6787 (c-152): right, still needed.**
  `git log --oneline -2 c-152-c002-s187-s1b-purge-deleted-tasks` ->
  `27b6d6b14 fix(api, SPL-6787): ...`, `a408883b6 feat(api, SPL-6787): ...`
  (rebased; plan:223 names the older head `2f96ad880`). Not landed: no
  `SPL-6787` subject in `git log origin/master --oneline --grep=SPL-6787`.
- **PD-5 After SPL-7333 (c-136): right, still needed.** Its head is
  `d75143cd4 fix(wui, SPL-7333): ...`;
  `git diff --name-only origin/master...c-136-c002-ci-spl7332-initial-js-winback`
  holds `spool-client-lazy.mjs` and `spool-client.mjs`;
  `git log origin/master --grep=SPL-7333` -> empty.
- **PD-2 vs S12b: S12b is no longer queued, it is placed**: see **W3**.
- **PD-3 vs S7 (`5d1e2ceb`): right, still needed.** `do_spl_spawn_queue`
  (2026-12-06T00:0xZ, 34 rows) -> row
  `19/34 ... 5d1e2ceb ... claude:c002-s187-s7-workspace-task-routes`; its
  brief names `internal/hub/tasks_routes.go`, and a new route needs an
  `openapi.json` operation (`hub/openapi_routes_test.go:399`). Serialised.
- **S4 (`8bd50226`)**: still queued (row `20/34`); disjoint, as
  plan:249-250 says.
- **Spec 137 namespaces**: the plan names the wrong NS row and misses three
  file collisions, see **W1** and **W2**.
- No exit-4 (`unknown:`) line in this run; the 16 exit-4 lanes of
  plan:229-233 were not listed again, so the placer's per-row re-check
  (plan:234-235) stays as planned.

## 7. The owner form (check 7)

The plan's section 6 (plan:492-527) run through the WUI's own parser,
`csi-spl-wui/src/utils/poll.mjs` (`pollProblems`, `parsePoll`), with node:

```text
pollProblems: []
parsePoll:  questions=7
 - "OQ1 Upper bound for typed and extracted prompts?" A,B,C
 - "OQ2 Seed the /prompts namespace where?" A,B
 - "OQ3 Move Check report status to the Prompt block reader now (row PD-6 A,B
 - "OQ4 May loops and tasks link repo docs (fs=repo)?" A,B
 - "OQ5 A linked prompt doc goes bad after save: what then?" A,B
 - "Q6 Check report status meets a doc with no Prompt heading (one doc pe A,B
 - "Q7 Who wraps the orchestrator prompt doc be6e6b23 in one Prompt headi A,B
```

One form, all radios, option keys `A`/`B`/`C` (1 character; the question
tags `OQ1`..`Q7` are 2-3 characters), no key twice. The first options
against spec 200 section 8 (spec lines 358, 362, 365, 368, 371): OQ1-OQ5
`A` are the spec's "Recommended"; Q6 `A` and Q7 `A` are the planner's
(plan:495). It parses. OQ2 A's text (plan:510) says "once spec 137 NS-2
lands": with W1 it should say NS-3.

## 8. Distribution hygiene (check 8)

- `cd csi-spl-iac && ./run -a do_check_dist_hygiene` on this seat's tree
  (`origin/master` `715ae9331` plus this file): the result is in section 10.
- The plan itself, which is not on this tree:
  `git show 194b3be4c:csi-spl-doc/doc/md/spec-200-build-plan.md | grep -ciE '<the user, box and name patterns of the hygiene checklist>'`
  -> `0`.

## 9. Defects (W) and notes (N)

**W1. PD-8 waits on the wrong spec 137 row** (plan:203, plan:253-256,
plan:464-465, and OQ2 A at plan:510). The plan says NS-2 part 2 is the
namespace CRUD with "routes under `/v1/workspace/doctree/namespaces`". On
`ec2f3050e`, `csi-spl-doc/specs/137-qto-only-doc-editor/namespaces.md:559`
(NS-2) is "Postgres store: namespace CRUD, ...", and `namespaces.md:562`
(NS-3) is "Hub API routes (workspace + `fs=repo`), `?ns=` wiring, ...
OpenAPI", which depends on NS-1b, which waits on NS-2 live on dev and prd
and on NS-orc (`:561`). The endpoints are that file's section 6.1
(`:404`; `POST /v1/workspace/doctree/namespaces` at `:416`). A seed
action in `orc:` cannot create `/prompts` without those routes, or without
NS-4's `spool doctree` `ns` subcommands (`:563`). Fix: PD-8 After NS-3 (and
NS-4 if the seed goes through `spool doctree`); OQ2 A "once spec 137 NS-3
lands". Spec line 312 has the same slip; that is for N1's docs fold, not a
plan edit.

**W2. Three spec 137 rows touch this round's files and the plan names
none.** `namespaces.md:562` NS-3 files: `wsdoc_tree.go`, `openapi.json`
(PD-3's); `:563` NS-4 files: `cmd/spool/doctree.go`, `doctree_help.go`
(PD-4's); `:564` NS-5 files: `-doctree-mock.ts` (PD-5's, by D2). None is
queued (`do_spl_spawn_queue` lists no NS row). Add them to section 2.3 with
the "whichever places first, the other carries `After:`" rule used for S7
and S12b, and replace "NS-2 part 2 would register in `routeDocTree`"
(plan:253-256) with NS-3. Also: NS-2 part 2 IS live now, as `c-992`
(`review/c-992-c001-spl7207-ns2b-resume` at `386f49592`, `wip/...` at
`3487c1315`, subject "Qto namespaces NS-2 part 2: the store's namespace
CRUD and the search scope (SPL-7207 NS-2b)"). Its 13 files
(`git diff --name-only origin/master...origin/wip/c-992-c001-spl7207-ns2b-resume`)
are `internal/store/` namespace, doc and search files, two channel-move
tests and `namespaces.md`: disjoint from every row. plan:229-233 lists
`c-992` among exit-4 lanes "naming no file of spec 200"; true for files,
but it is the first link of PD-8's prerequisite chain.

**W3. S12b is placed: PD-2 now carries `After: SPL-7343`**
(plan:239-243, plan:333-334). The lane map above -> `c-213-c002-s187-s12b-cron-store-runner`
owns `scheduled_task.go` and `scheduled_task_test.go`;
`git log --oneline origin/master..c-213-c002-s187-s12b-cron-store-runner`
-> `c004f9746 feat(api, SPL-7343): a scheduled task takes a cron trigger
...`, which changes `store/scheduled_task.go`, `store/scheduled_task_test.go`,
`hub/scheduled_tasks.go` and adds two cron tests. The plan's conditional
rule resolves to PD-2 After SPL-6787 and SPL-7343; v1.0 should write both.

**W4. PD-8's self-check has no reader in its file list**
(plan:469-472, plan:473-477). "Every seeded doc passes `promptdoc.Extract`
with one block" names a Go function, but PD-8's files are `orc:` bash, md
assets and help, and its "Not touched" is `api:`. A `.tst.sh` reaches
`Extract` only through PD-4's `spool doctree prompt` or PD-3's route. Name
which one, and add that row to PD-8's After (batch 5 follows batch 3
anyway, so only the brief changes).

**W5. No live proof step** (plan:298-477). Every row's done is a unit test
or an offline e2e on the mock tenant (PD-7, plan:452); nothing proves on
dev or prd that a doc-linked loop fires with only the `Prompt` block, or
that the orchestrator tick (PD-4, its N3) sends only the block. Add a last
step after batch 4, and after PD-4 is live: a holder check on dev, e.g. one
loop linked to a test doc fires and the post holds the block and
`doc:<id>@rev<N>`, and one tick's sent body is read back. Or say why none
is needed.

**N1.** The rows place on `claude` while `agy` is out (plan:134-138); the
plan says it did not measure the quota. This seat did not either.

**N2.** `-doctree-mock.ts` (a D2 file, not a spec 200 path) also moved
between `9852bd972` and `ec2f3050e` (+12/-1); its cited line `:469` holds.
plan:74-76 counts only the spec's own paths.

**N3.** plan:108 says `loop_prompt_cap_test.go` has "20 lines between `:11`
and `:75`";
`git grep -nE '\b800[01]\b' ec2f3050e -- <that file>` -> 18 lines
(`:11 12 13 17 19 20 22 28 32 41 45 50 51 62 72 73 74 75`).

**N4.** The Go test columns name a few files and run whole packages; the
named lists miss `store/topic_loop_window_test.go`,
`store/crosstenant_test.go` and `store/channel_move_tasks_postgres_test.go`,
which use the changed types. The package runs cover them; naming them helps
the R7 seat's C4 check.

**N5.** R7 on every row is a claude waiver seat while `agy` is out.
Rulebook 2.7.2 refuses a claude seat on a claude author's row except the
agy model fallback; waiver `1a7c70da` is a c-001 ruling outside the
rulebook, so the holder should expect those rows' GO to be given by hand.

**N6.** `hub/topic_loop.go:471` is the loop-order route (`:463-470` ->
`TopicLoopOrderStore`, `LoopIDs`), as plan:83 says: PD-2 changes `:306`
only.

## 10. Hygiene result

`cd csi-spl-iac && ./run -a do_check_dist_hygiene`, with this file staged
on `origin/master` `715ae9331`, 2026-12-06T00:1xZ -> rc 0, 8 `ok` lines,
3 `allowed` lines (the owner-approved cnf keys), last line
`INFO distribution-hygiene: clean over the tracked tree of <this worktree>`.

## 11. Delta re-review of v1.0 `ca8e7e130`: PASS, signed

Plan read: `csi-spl-doc/doc/md/spec-200-build-plan.md` v1.0 on branch
`review/c-203-spec200-build-plan-v1` at
**`ca8e7e13092b0fc4fdf5f6e5af902b595d0d61bf`** (`git fetch origin
review/c-203-spec200-build-plan-v1` -> that sha, 2026-12-06T01:0xZ), three
commits on `origin/master` `27b6d6b14`; `origin/master` was still
`27b6d6b14` at review time. Delta read:
`git diff 024ef976b ca8e7e130 -- csi-spl-doc/doc/md/spec-200-build-plan.md`.
The cherry-picked seat file is the same as this seat's own:
`git diff --stat 7e6189415 024ef976b -- csi-spl-doc/doc/md/spec-200-build/`
-> empty.

| finding | v1.0 | check |
|---|---|---|
| W1 | PD-8 After PD-3, PD-4, NS-3, NS-4; OQ2 A says NS-3 and NS-4 | `git show ca8e7e130:<namespaces.md> \| sed -n 562,563p` -> NS-3 "Hub API routes ... OpenAPI", NS-4 "CLI (`spool doctree --ns` ...)". Folded |
| W2 | 2.3 lists NS-3 x PD-3, NS-4 x PD-4, NS-5 x PD-5, NS-6 x PD-5, "whichever places first"; `After:` lines in 3.3-3.5 | NS-5 row (`:564`) names `-doctree-mock.ts`; NS-6 row (`:565`) names `csi-spl-wui/i18n/locales/*.json`. Folded |
| W3 | PD-2 After SPL-7343 (c-213); SPL-6787 met | `git merge-base --is-ancestor 27b6d6b14 origin/master` -> rc 0; `git log --oneline origin/master --grep=SPL-7343 \| wc -l` -> `0` (still open, so the `After:` is needed). Folded |
| W4 | PD-8 self-check through `spool doctree prompt` (PD-4 -> PD-3 -> `promptdoc.Extract`), `.tst.sh` stubs `spool`, no Go file; PD-4 in PD-8's After | consistent with NS-4 adding `--ns` and PD-4 adding `prompt`. Folded |
| W5 | one live dev proof in PD-4 (3.4): a doc-linked loop fires with the block only and `doc:<id>@rev<N>`, read back; a broken doc skips the fire with no cap used; dev only | folded for the loop; the tick half is N7 |

Notes on v1.0 (none blocks the signature):

- **N3 answered.** Both counts are right for their pattern:
  `git show ca8e7e130:<loop_prompt_cap_test.go> | grep -c '8000\|8001'` ->
  `20`; `grep -cE '\b800[01]\b'` -> `18`. The two extra lines are `:16` and
  `:18`, the name `TestLoopPromptCap8000`, which PD-2 renames anyway.
- **N4 answered.** The added test files exist on `ca8e7e130`
  (`git cat-file -t` -> `blob` for `hub/topic_loop_window_test.go`,
  `hub/crosstenant_test.go`, `store/topic_loop_window_test.go`,
  `store/crosstenant_test.go`, `store/channel_move_tasks_postgres_test.go`).
- **N6 answered** in 3.2.
- **N1** still not measured, by the planner or by this seat.
- **N7 (new).** W5 asked for one orchestrator tick's sent body to be read
  back too. v1.0's live proof covers the loop fire only; PD-4's tick change
  is proven offline (`spl-orch-prompt-tick.tst.sh`). The holder can add one
  line to the PD-4 brief: after the tick runs on dev, read its sent message
  back and show it holds the `Prompt` block only.
- **N8 (new).** Plan section 4 cites NS-6 at `namespaces.md:566`; the row
  is `:565` (`:566` is blank). The rows range `:557-566` in 2.3 is fine.
- The form: `pollProblems` -> `[]`, `parsePoll` -> 7 questions (node with
  `csi-spl-wui/src/utils/poll.mjs` on the v1.0 section 6).

**Signature:** seat `c-226`, vendor `claude` (same-vendor, waiver
`1a7c70da`), **PASS** on spec 200 build plan v1.0
`ca8e7e13092b0fc4fdf5f6e5af902b595d0d61bf`.

<!-- version: 1.0.0 · updated: 2026-12-06 · last-edit: 2026-12-06T01:05:00Z -->
