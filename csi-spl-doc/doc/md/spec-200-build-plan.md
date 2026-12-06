# Spec 200 build round - plan v1.0 (8 rows, 5 batches)

Epic: SPL-2398  
Spec: csi-spl-doc/specs/200-prompt-docs (Draft v0.1, `f00023bef`)  
Class: feature  
Kind: specs_and_docs  
Issue: SPL-7341  
Topic: e42442ee-1240-4adc-b729-8bc05c068bbb  
Discussion: e42442ee-1240-4adc-b729-8bc05c068bbb (t1 #spool-hub-biz; the dispatch holder owns it and posts there; the planner reports on task `dispatch-e42442ee`)

Owner HUM-10, by pointer:

- t1 `e42442ee`, poll `bb10e44c` (msg `379053a5`, 2026-12-05 20:21Z):
  "Build the prompt-docs spec (SPL-7227) now?" Answer: "GO - Go: queue its
  build round".
- Earlier answers built into spec 200 v0.1: poll `1314ae37` answer **A**
  ("Yes, as proposed") and msg `d330bd57` ("Make also the loop bigger than
  8000 chars at least 20 000"). Not asked again here.
- Rules: [rounds-rulebook.md](rounds-rulebook.md) R1-R16, sections 1-3. The
  rulebook wins over this plan. Form: [spec-192-build-plan.md](spec-192-build-plan.md).

**What this round is.** Spec 200 section 7 names eight build rows, PD-1 to
PD-8, within rulebook 1.1's hard cap of 10. This plan re-measures every row's
sites on one sha, orders the rows into five batches of disjoint files (R1, at
most two rows live in any batch), names each row's kind, author vendor,
cross-vendor R7 reviewer, red control and test column (R2), orders the rows
after the live and queued lanes that share their files (R3), and proposes one
brief per row. It writes no code and edits no spec file. Spec 200 is still
Draft v0.1 with five open questions; they are in section 6, one form, with
two new ones.

**Status: v1.0, the claude seat's W1-W5 folded (section 4); for the
seat's signature and the holder's GO.** Planner: `c-203`
(`claude`, the backup for `specs_and_docs`: per the brief, `agy` is out of
weekly quota to about 2026-12-10; this planner did not measure that). Panel:
same-vendor under waiver `1a7c70da` (c-001 msg `401c14aa`) unless `agy` is
back at placement. No row starts before the owner has this plan (brief).

**One sha.** Every file:line below is read on **`ec2f3050e`**
(`ec2f3050e8e80da905a8a45d1bd3c2f0fd9ab156`, `origin/master` after a forced
fetch at 2026-12-05T22:41Z), with `git show` / `git grep`, n=1 per command.
`git merge-base --is-ancestor 9852bd972 ec2f3050e` -> rc 0 (the spec's own
measuring sha is on this trunk) and `git log --oneline 9852bd972..ec2f3050e --
csi-spl-doc/specs/200-prompt-docs` -> one commit, `f00023bef` (the spec
itself). Lane map, queue and vendor mix are live state and carry their own
time.

No credential path, key, host, box name, OS user, customer or personal name
appears in this plan or in any proposed row brief.

## 1. Baseline

`api:` = `csi-spl-api/src/go/spool-hub-api/internal/`, `cmd:` =
`csi-spl-api/src/go/spool-hub-api/cmd/spool/`, `rdb:` =
`csi-spl-rdb/src/sql/postgres/spool-hub/`, `orc:` = `csi-spl-orc/`, `wui:` =
`csi-spl-wui/`.

### 1.1 Nothing of spec 200 is built

- `git ls-tree ec2f3050e csi-spl-api/src/go/spool-hub-api/internal/promptdoc`
  -> empty; `git ls-tree ec2f3050e csi-spl-api/src/go/spool-hub-api/internal/hub/prompt_doc.go`
  -> empty.
- `git grep -l 'prompt_doc' ec2f3050e -- csi-spl-api csi-spl-rdb csi-spl-wui/src csi-spl-orc/src | wc -l`
  -> 0.
- **rdb head.** `git ls-tree --name-only ec2f3050e csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1`
  -> `0355_join_token_channels.sql`; `git ls-remote origin 'refs/rdb-claims/*'`
  -> highest claim `0356`. PD-2 claims its own number at work time with
  `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next` (developer
  guide 2.8.3); today that is `0357` or later.

### 1.2 The spec's sites, re-read

`git diff --stat 9852bd972 ec2f3050e -- <every api, cmd, orc and rdb path of
rows PD-1 to PD-4, and the WUI paths of PD-5 to PD-7>` -> only four files
moved, all of PD-5 (`git diff --numstat`): `wui:i18n/locales/en.json` +123/-6,
`wui:src/utils/spool-client-lazy.mjs` +34/-5, `wui:src/utils/spool-client.mjs`
+28/-5, `wui:src/utils/spool-client-mock.mjs` +3/-0. Re-read on `ec2f3050e`:

| site | spec 200 says | on `ec2f3050e` | used by |
|---|---|---|---|
| `api:store/topic_loop.go` | `TopicLoopPromptMax = 8000` `:56`, check `:460`, `TopicLoop` `:86`, `TopicLoopEdit` `:137`, `normTopicLoop` `:458` | same lines | PD-2 |
| `api:store/channel_loop.go` | `ChannelLoop` `:51`, `channelLoopAsTopic` `:188, 231` | same; also `resetCounts = e.Prompt != nil \|\| e.Triggers != nil` at `:266`, which the spec does not name | PD-2 |
| `api:store/scheduled_task.go` | `TaskPromptMax = 4000` `:35`, `checkTaskAction` `:344-368`, `TaskActionSpec` "`:1004-1012`" | `:35`, `:344`, `:365` hold; **`TaskActionSpec` is at `:107`** (`:1004-1012` are lines of spec 187's `spec.md`); the kind detection `"agent": a.Prompt != "" \|\|` at `:346` must also see `PromptDocID`; `TaskRunErrors` `:58` | PD-2 |
| `api:hub/topic_loop.go` | `loopBody` `:288`, `readLoopBody` 64 KiB `:306`, `loopJSON` `:168` | `:288`, `:306`, `:169` (`out := map...`); the second `64<<10` reader at `:471` is the loop-order route, not a prompt body | PD-2 (`:306`), PD-3 |
| `api:hub/topic_loop_fire.go` | `topicLoopQuoteMax` `:56`, `topicLoopPromptMark` `:71`, `loopSend` `:403`, `CountTopicLoopFire` `:424`, `loopMessage` `:516` | same; also `loopSkip` `:398`, `loopStorePrompt` `:570` | PD-3 |
| `api:hub/wsdoc_tree.go` | `DocTreeMaxItems` `:78`, `routeDocTree` `:122` | same; `docTreeCaller(w, r, rbac.DocsRead)` at `:318, 437, 455` | PD-3 |
| `api:hub/openapi.json` | `"maxLength": 8000` `:1181, 21773, 22068` | same | PD-3 |
| `api:msg/msg.go` | `MaxBodyBytes = 64 * 1024` `:42`, check `:212-213` | same | PD-2, PD-3 (byte budget) |
| `orc:src/bash/run/spl-orch-prompt-tick.func.sh` | doc `be6e6b23-...` `:19, 34`, `DOCTREE_ARGS="export $doc"` `:95` | same | PD-4 |
| `orc:src/bash/run/spl-desk-doctree.func.sh` | read verb list `:73`, short-id refusal `:225-257` | same (`:73`; the short-id helper's comment starts at `:225`) | PD-4 |
| `orc:src/bash/tests/spl-desk-doctree.tst.sh` | PD-4 test file | **does not exist**; the test of `do_spl_desk_doctree` is `orc:src/bash/tests/desk-doctree.tst.sh` (`git grep -c do_spl_desk_doctree` -> 4) | PD-4 |
| `wui:src/utils/topic-loops.mjs` | `LOOP_PROMPT_MAX = 8000` `:54`, check `:169` | same | PD-5 |
| `wui:src/components/TopicLoopsDialog.vue` | `:maxlength` `:36`, import `:247` | same | PD-5 |
| `wui:i18n/locales/*.json` | `err_prompt_long` `:1113` | **`:1129`** in all 19 files (`git grep -n err_prompt_long ... \| awk -F: '{print $2}' \| uniq -c` -> `19 1129`) | PD-5 |
| `wui:src/utils/ai-prompt-doc.ts` | title lookup + `/subtree` + `branchToMarkdown` `:43-58` | same; its mock path is `mockDocTree` in `wui:src/components/workspace-docs/-doctree-mock.ts:469` | PD-6 |
| `wui:src/utils/msg-ai-actions.mjs` | `STATUS_PROMPT_DOC_TITLE` `:48` | same | PD-6 |
| `csi-spl-cnf/csi-spl/all.env.yaml` | kind table `:1672-1675` | **`:1677-1684`** (`agent_split_by_kind`) | section 2 |

### 1.3 Tests that pin today's caps (the R2 reason for two file moves)

`git grep -n '8000\|8001' ec2f3050e -- <test files>`:

- `api:hub/topic_loop_prompt_cap_test.go:20-22` builds
  `strings.Repeat("😀", store.TopicLoopPromptMax)` and fails unless
  `TopicLoopPromptMax == 8000`. Raising the constant in PD-2 (a store file)
  turns this hub test red, and at 20,000 four-byte runes the POST body
  (80,000 B) is over the hub's 64 KiB reader (`api:hub/topic_loop.go:306`).
  So PD-2 owns that test and that one reader line (section 2.4, D1).
- `api:store/loop_prompt_cap_test.go` (`git show origin/master:<file> | grep -c '8000\|8001'` -> 20,
  lines `:11` to `:75`),
  `api:store/topic_loop_test.go:61`, `api:store/channel_loop_test.go:182`,
  `api:store/scheduled_task_test.go:126` (`TaskPromptMax`): PD-2.
- `api:hub/topic_loop_fire_test.go:116` has no literal 8000: its helper
  `loopValid` refuses `l.Prompt == ""`, which a doc-linked loop is. PD-3
  updates it.
- `wui:tests/unit/topic-loops.test.mjs:88-93` and
  `wui:tests/e2e/topic-loops-dialog.test.mjs:14, 217` (`maxLen === 8000`):
  raising `LOOP_PROMPT_MAX` in PD-5 turns both red, so PD-5 owns the cap
  lines of both (D2); PD-7 edits the e2e file again one batch later.

## 2. Rows

Kinds follow the fleet kind table
(`csi-spl-orc/src/bash/features/spool-install/assets/claude/claude-md/20-spawn-an-agent.md`)
and `csi-spl-cnf/csi-spl/all.env.yaml:1677-1684`. Live, 2026-12-05T22:43Z,
`LANE_MIX_KIND=<kind> ./run -a do_spl_lane_mix` (csi-spl-orc) and
`ENV=prd ./run -a do_spl_hub_agent_kinds` (`off [grok,qwen], paused []`):

| kind | pick at 22:43Z | main / backup | notes |
|---|---|---|---|
| `complex_coding` | `claude` | `claude` / `agy` | no `mistral` (`mistral_coding_allowed: false`, `all.env.yaml:1610`) |
| `simple_coding` | `agy` (weight) | `claude` / `agy` | no `mistral`; never `mistral` on `csi-spl-wui/` (`mistral_ui_allowed: false`, `:1603`) |
| `tests` | `claude` | `claude` / `agy` | no `mistral` |
| `specs_and_docs` | `agy` | `agy` / `claude` | a row that writes `wui:src/public/help-md/` is never `mistral` |

**`agy` quota.** The hub does not list `agy` as paused, but the brief says
`agy` is out of weekly quota to about 2026-12-10 (not measured here). While
that holds, every row places on `claude` (the main of every coding kind), and
the `simple_coding` weight pick of `agy` does not apply. No row is `secret`
or touches a credential.

**R7 (rulebook 2.7.2).** Every row is `claude`-authored, so its R7 seat is
`agy`; until `agy` is back the holder places a fresh `claude` waiver seat
under `1a7c70da` (c-001 msg `401c14aa`), decided at placement. `mistral` sits
on no review seat (`mistral_review_allowed: false`, `:1619`); `grok` is off
on prd.

### 2.1 Action table

| row | what | kind | vendor | R7 reviewer | red control | depends on | batch |
|---|---|---|---|---|---|---|---|
| PD-1 | `api:promptdoc`: `ParseLink` (7 link forms, refusals) and `Extract` (one `Prompt` heading, one block, caps as arguments) | `simple_coding` | `claude` (backup `agy`) | `agy` (`claude` waiver while `agy` is out) | drop the 2-block refusal -> the 1 fence + 1 `attrs.src` case returns a prompt instead of `prompt_multiple_blocks` and fails | none | 1 |
| PD-2 | rdb + store: 20,000 chars / 60 KiB, `prompt_doc_id` + `prompt_doc_fs` on topic and channel loops (XOR CHECK), `TaskActionSpec.PromptDocID/FS`, `TaskPromptMax` 20,000; hub body reader 256 KiB and the hub cap test (D1) | `complex_coding` | `claude` (backup `agy`) | `agy` (`claude` waiver while `agy` is out) | `0340` CHECK left at 8000 -> 20,000-rune insert fails; XOR CHECK dropped -> a row with both `prompt` and `prompt_doc_id` inserts and the test fails | OQ1, OQ4, OQ5; SPL-6787 landed (`27b6d6b14`); After SPL-7343 (S12b, c-213) | 1 |
| PD-3 | hub: `readPromptDoc`, `GET /v1/workspace/doctree/{doc}/prompt`, `prompt_doc` on loop routes, fire-time read, OpenAPI | `complex_coding` | `claude` (backup `agy`) | `agy` (`claude` waiver while `agy` is out) | `store.WithHuman` inside `readPromptDoc` -> locked-doc test leaks the prompt and fails; read after `CountTopicLoopFire` -> broken-doc test burns the hourly cap and fails | PD-1, PD-2; serialised with queued S7 and spec 137 NS-3 (`openapi.json`, `wsdoc_tree.go`) | 2 |
| PD-4 | `spool doctree prompt <doc>`, `do_spl_desk_doctree prompt`, `do_spl_orch_prompt_tick` reads the block only | `simple_coding` | `claude` (backup `agy`) | `agy` (`claude` waiver while `agy` is out) | tick reverted to `DOCTREE_ARGS="export $doc"` -> the test that wants the `prompt` verb fails | PD-3 served on dev and prd; serialised with spec 137 NS-4 (`doctree.go`, `doctree_help.go`); Q7 | 3 |
| PD-5 | WUI `PromptSourceField.vue` + `prompt-doc.mjs`, loop dialog doc mode, 20,000 cap, mock `/prompt`, 19 locales + GCT | `simple_coding` (+ `do_spl_lang_review_gct`) | `claude` (never `mistral`) | `agy` (`claude` waiver while `agy` is out) | cap back at 8000 -> `topic-loops.test.mjs` 20,000 case fails; a raw string in `PromptSourceField.vue` -> `i18n-no-raw-text.test.mjs` fails | PD-3; c-136's SPL-7333 landed; serialised with spec 137 NS-5 (`-doctree-mock.ts`) and NS-6 (locales) | 3 |
| PD-6 | WUI Check report status reads `GET .../prompt` | `simple_coding` | `claude` (never `mistral`) | `agy` (`claude` waiver while `agy` is out) | return the whole doc markdown -> the assertion that the human notes are absent fails | PD-3, PD-5 (`-doctree-mock.ts`); OQ3, Q6 | 4 |
| PD-7 | WUI e2e: loop dialog with a doc link, refusals inline, switch modes | `tests` | `claude` (backup `agy`) | `agy` (`claude` waiver while `agy` is out) | drop the error render in `PromptSourceField.vue` -> the invalid-doc e2e fails | PD-5 | 4 |
| PD-8 | `/prompts` namespace seed action + starter library + help page | `simple_coding` (+ docs) | `claude` (never `mistral`: `sync-help.mjs` writes `wui:`) | `agy` (`claude` waiver while `agy` is out) | break one seeded doc to 2 fences -> the seed self-check fails | PD-3, PD-4; spec 137 NS-3 and NS-4 on master; OQ2 | 5 |

Row count: **8** (rulebook 1.1 cap 10). Rows live in any batch: at most **2**.

### 2.2 Batches and disjoint files (R1, R16)

No file path appears in two rows of one batch. A dependent batch places within
30 minutes of its prerequisite landing (R16).

- **Batch 1: PD-1, PD-2.**
  - **PD-1**: new `api:promptdoc/promptdoc.go`, `api:promptdoc/promptdoc_test.go`.
  - **PD-2**: new `rdb:<NNNN>_prompt_docs_and_20k_cap.sql`;
    `api:store/{topic_loop.go,topic_loop_postgres.go,topic_loop_memory.go,topic_loop_test.go,channel_loop.go,channel_loop_postgres.go,channel_loop_memory.go,channel_loop_test.go,loop_prompt_cap_test.go,scheduled_task.go,scheduled_task_test.go}`;
    `api:hub/topic_loop.go` (`:306` only, `64<<10` -> `256<<10`);
    `api:hub/topic_loop_prompt_cap_test.go`.
  - **Disjoint check:** PD-1 is a new package; PD-2 touches `rdb:`,
    `api:store/` and two `api:hub/` files. Zero overlap.
- **Batch 2: PD-3** (after PD-1 and PD-2 land).
  - new `api:hub/prompt_doc.go`, `api:hub/prompt_doc_test.go`;
    `api:hub/{wsdoc_tree.go,topic_loop.go,topic_loop_fire.go,topic_loop_test.go,topic_loop_fire_test.go,openapi.json}`.
  - `api:hub/topic_loop.go` is in PD-2 and PD-3: serialised across batches (R1).
- **Batch 3: PD-4, PD-5** (after PD-3 lands; PD-4 also after PD-3 is served
  on prd).
  - **PD-4**: `cmd:{doctree.go,doctree_help.go,doctree_test.go,doctree_help_test.go}`;
    `orc:src/bash/run/{spl-desk-doctree.func.sh,spl-orch-prompt-tick.func.sh}`;
    `orc:src/bash/tests/{desk-doctree.tst.sh,spl-orch-prompt-tick.tst.sh}`;
    `csi-spl-doc/specs/187-scheduled-tasks-activities/orch-prompt-tick.md`
    (its section 1 says the action sends the whole export).
  - **PD-5**: new `wui:src/utils/{prompt-doc.mjs,prompt-doc.d.ts}`, new
    `wui:src/components/PromptSourceField.vue`;
    `wui:src/utils/{topic-loops.mjs,topic-loops.d.ts,spool-client.mjs,spool-client-lazy.mjs,spool-client-mock.mjs}`;
    `wui:src/components/TopicLoopsDialog.vue`;
    `wui:src/components/workspace-docs/-doctree-mock.ts` (the mock answer of
    `GET .../prompt`, D2); `wui:i18n/locales/*.json` (19 files); new
    `csi-spl-doc/lang-review/<run>.json` (`do_spl_lang_review_gct`); new
    `wui:tests/unit/prompt-doc.test.mjs`; `wui:tests/unit/topic-loops.test.mjs`;
    `wui:tests/e2e/topic-loops-dialog.test.mjs` (cap lines `:14, 217` only, D2).
  - **Disjoint check:** PD-4 is `cmd:`, `orc:` and one spec 187 doc; PD-5 is
    `wui:` and one lang-review file. Zero overlap.
- **Batch 4: PD-6, PD-7** (after PD-5 lands).
  - **PD-6**: `wui:src/utils/{ai-prompt-doc.ts,msg-ai-run.ts}`;
    `wui:tests/unit/msg-ai-actions.test.mjs`; `wui:tests/e2e/msg-ai-actions.test.mjs`.
  - **PD-7**: `wui:tests/e2e/topic-loops-dialog.test.mjs`; new
    `wui:tests/e2e/prompt-docs.test.mjs`.
  - **Disjoint check:** PD-6 and PD-7 share no path. PD-6 reads
    `-doctree-mock.ts` as PD-5 left it and does not edit it.
- **Batch 5: PD-8** (after PD-3, PD-4, spec 137 NS-3 and NS-4, and OQ2).
  - new `orc:src/bash/run/spl-prompts-seed.func.sh`, new
    `orc:src/bash/tests/spl-prompts-seed.tst.sh`, new
    `orc:src/bash/run/assets/spl-prompts-seed/*.md` (the starter docs of spec
    section 6.2 items 2-9); `csi-spl-doc/doc/help/docs.md` (or a new
    `csi-spl-doc/doc/help/prompt-docs.md` plus its `index.md` line);
    `wui:src/public/help-md/*` (ONLY via `node src/node/help/sync-help.mjs`);
    `csi-spl-doc/specs/200-prompt-docs/spec.md` (row status and landed shas).

### 2.3 R3: live and queued lanes, read 2026-12-05T22:42-22:50Z (v1.0 updates 2026-12-06T00:4xZ)

`lane-map.sh --check <row paths> --agent c-203`, run per row PD-1 to PD-8
(the paths of section 2.2, with `rdb:0357_...` for PD-2), and once more for
the paths D2-D4 added:

- **Exit 3, PD-2:** `api:store/scheduled_task_test.go` is owned by **c-152**
  (`c-152-c002-s187-s1b-purge-deleted-tasks`, spec 187 row S1b, SPL-6787).
  Its branch (`git diff --stat origin/master...HEAD` in its worktree) changes
  `api:store/scheduled_task_memory.go`, `scheduled_task_postgres.go`,
  `scheduled_task_test.go`, `operator_scope_test.go` and spec 187; its head
  `2f96ad880` is an R7 W1 fix. **v1.0: SPL-6787 landed** (`27b6d6b14`,
  `git merge-base --is-ancestor 27b6d6b14 origin/master` -> rc 0), so that
  `After:` is met.
- **Exit 3, PD-5:** `wui:src/utils/spool-client.mjs` and
  `spool-client-lazy.mjs` are owned by **c-136**
  (`c-136-c002-ci-spl7332-initial-js-winback`; its commits cite SPL-7333),
  22 files, a WUI initial-JS perf change. **PD-5 carries `After: SPL-7333`**,
  and measures `ci_initial_gzip_kb` after it.
- **Exit 4, every row and the extra paths:** 16 live lanes on another fleet
  box record no files (`c-033`, `c-073`, `c-078`, `c-088`, `c-157`, `c-243`,
  `c-245`, `c-264`, `c-281`, `c-348`, `c-373`, `c-377`, `c-505`, `c-517`,
  `c-992`, `c-996`). Their branch names name no file of spec 200 (rotations,
  a restart, a Qto tree bug, a pause follow-up, an install, a phone header).
  Exit 4 is not free: the placer re-runs the check per row at placement (R3)
  and asks any lane still at exit 4.
- **Spawn queue (`do_spl_spawn_queue`, 22:43Z, 37 rows).** Three queued spec
  187 rows share or neighbour files of this round, by their briefs in
  `<spool root>/dispatch/briefs/`:
  - **S12b** (`ask 9825da02`, `c002-s187-s12b-cron-store-runner`): its brief
    `:12` names `api:store/scheduled_task.go` and `api:hub/scheduled_tasks.go`;
    the test that pins "cron until S12b" is `api:store/scheduled_task_test.go:111`.
    Shares two files with PD-2: **serialised**. **v1.0: placed** as
    **c-213** (`c-213-c002-s187-s12b-cron-store-runner`, SPL-7343); its
    `c004f9746` changes `scheduled_task.go` and `scheduled_task_test.go`.
    **PD-2 carries `After: SPL-7343`.**
  - **S7** (`ask 5d1e2ceb`, `c002-s187-s7-workspace-task-routes`): new
    `/v1/tasks` routes. `TestOpenAPIRoutes` (`api:hub/openapi_routes_test.go:314`)
    fails on a route with no operation (`TestOpenAPIRoutesRouteWithoutOperation`,
    `:399`), so S7 must edit `api:hub/openapi.json`, as PD-3 does:
    **serialised**, same rule.
  - **S4** (`ask 8bd50226`): `api:hub/wui.go`, `ws.go`, `issues.go`.
    Disjoint from every row.
  - No other queued row names a file of this round (spec 182 channel-loop
    routes C2a/C2b are not queued).
- **Spec 137 namespace rows (v1.0, seat W1/W2).** The rows table is
  `specs/137-qto-only-doc-editor/namespaces.md:557-566`. NS-2 part 2 (store,
  `:559`) is live as **c-992** (SPL-7207); its files are all `api:store/`
  and `api:channelmove/` namespace files, disjoint from every row here. The
  namespace routes `POST /v1/workspace/doctree/namespaces` are **NS-3**
  (`:562`, after NS-1b), not NS-2. NS-3 to NS-6 are not placed and share
  files with this round:
  - **NS-3** (`hub/wsdoc_tree.go`, `hub/openapi.json`) with **PD-3**;
  - **NS-4** (`cmd/spool/doctree.go`, `doctree_help.go`) with **PD-4**;
  - **NS-5** (`workspace-docs/-doctree-mock.ts`) with **PD-5**;
  - **NS-6** (`wui:i18n/locales/*.json`) with **PD-5**.
  Each pair is **serialised: whichever places first, the other carries
  `After:` it** (the S12b / S7 rule above). PD-8 needs NS-3 (the routes) and
  NS-4 (`spool doctree --ns`) on master to seed `/prompts`.

### 2.4 Plan changes to spec 200 section 7 (planner, no spec edit)

- **D1.** PD-2 takes `api:hub/topic_loop.go:306` (body reader to `256<<10`)
  and `api:hub/topic_loop_prompt_cap_test.go` from PD-3 (section 1.3): the
  constant and the test that pins it land in one commit, so trunk never holds
  a 20,000 cap with a test that wants 8000.
- **D2.** PD-5 takes the cap lines of `wui:tests/e2e/topic-loops-dialog.test.mjs`
  (`:14, 217`) and `wui:src/components/workspace-docs/-doctree-mock.ts` (the
  mock answer of `GET .../prompt`, needed by PD-5's preview, PD-6 and the
  offline e2e of PD-7).
- **D3.** PD-6 moves from batch 3 to batch 4: it reads the doc through
  `ai-prompt-doc.ts`'s own `docGet`, whose mock is `mockDocTree` in
  `-doctree-mock.ts` (D2).
- **D4.** PD-4's test file is `orc:src/bash/tests/desk-doctree.tst.sh`
  (section 1.2); PD-4 also updates `orch-prompt-tick.md` section 1.
- **D5.** PD-2 also changes `checkTaskAction`'s kind detection
  (`api:store/scheduled_task.go:346`, `"agent": a.Prompt != "" ||`) and the
  channel-loop edit reset (`api:store/channel_loop.go:266`), which the spec
  does not name.

### 2.5 For the holder (no owner question)

- **N1. Spec 200 stays Draft v0.1** until the answers of section 6 are in it.
  A small docs lane (or PD-8, which already edits the spec) folds them; the
  PD-2 and PD-3 briefs cite the answer msg ids so they do not wait on that
  edit.
- **N2. Spec 187 S5, S7 and S8 do not know prompt docs.** The queued S7 brief
  (`5d1e2ceb`) names no `prompt_doc`. Spec 200 section 4.2 puts the save
  check in S7 and the run-time read in S5. If S7 lands before PD-3, the
  `action_spec.prompt_doc` save check is a later spec 187 row, not part of
  this round; the holder tells the spec 187 lane, and this plan adds no row.
- **N3. PD-4 needs the box `spool` binary rebuilt.** The tick runs the desk
  checkout's `spool`; on 2026-12-05T22:42Z the lane map already warned that
  binary was older than its sources. PD-4's switch is live only once the desk
  `spool` holds `doctree prompt` and PD-3 is served on prd
  (`ENV=prd ./run -a do_check_deploy_lag`).
- **N4. PD-8 writes prd.** Seeding `/prompts` in every workspace (OQ2 A) runs
  with `DRY_RUN=0` on prd only on the owner's go for that run; the lane lands
  the action with a dry-run default.

## 3. Proposed row briefs

Every row brief carries: `Epic: SPL-2398`,
`Spec: csi-spl-doc/specs/200-prompt-docs`, `Class: feature`, its `Kind:`, its
action-table row verbatim (R4), its R7 seat, "re-measure every cited file:line
on `origin/master` at work time", its red control and test column (R2), the
release-note trailers (`csi-spl-doc/doc/help/release-notes.md`), and the
standing Never list (no file outside `Files: ONLY`, no prd writes, installs,
keys or owner-topic posts; no host, box, OS user, customer or personal name;
the repo identity, no AI trailers, explicit pathspecs, no force-push). Each
row files its own issue under epic SPL-2398 at placement and cites it in its
commit subject scope, e.g. `feat(api, SPL-<n>): ... (spec 200 PD-1)`.

### 3.1 PD-1 - pure extractor and link parser

- **Kind:** `simple_coding`. **Vendor:** `claude`. **R7:** `agy` (`claude`
  waiver while `agy` is out). **Batch:** 1, no prerequisite and no open
  question (the caps are arguments; `FS` is returned and the caller decides
  OQ4).
- **Files:** new `api:promptdoc/promptdoc.go`, `api:promptdoc/promptdoc_test.go`.
- **Work:** `ParseLink(raw) (Ref, error)` for the seven forms of spec 3.1 and
  its refusals; `Extract(items, maxChars, maxBytes)` for spec 2.1-2.2 (title
  match `strings.EqualFold(strings.TrimSpace(title), "Prompt")` on non-root
  items; fenced blocks in the body plus `attrs.src`; children of the `Prompt`
  item ignored). The error codes are the spec 2.2 tokens.
- **Done and red control:** every case of spec 7 PD-1's test list; red: drop
  the 2-block refusal and see the 1 fence + 1 `attrs.src` case fail.
- **Test column (R2):** `go test ./internal/promptdoc/...`;
  `bash csi-spl-api/src/bash/tests/run-all-tests.sh` (clean code, coverage
  floor for the new package).
- **Not touched:** everything outside `api:promptdoc/`.

### 3.2 PD-2 - rdb + store: 20,000 cap and `prompt_doc_id`

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy` (`claude`
  waiver while `agy` is out). **Batch:** 1. **After:** SPL-7343 (S12b,
  c-213; SPL-6787 already landed, `27b6d6b14`). **Waits on:** OQ1 (the caps), OQ4
  (whether `prompt_doc_fs` exists), OQ5 (B adds a failure counter).
  `PRE_PUSH_TIER=full` (rdb migration).
- **Files:** section 2.2 batch 1 PD-2.
- **Work:** the migration of spec 4.1.1 and 5.1 (both CHECKs `NOT VALID`,
  `lock_timeout = '5s'`); store fields, `normTopicLoop` XOR, reset on a
  `PromptDocID` edit (topic `:135-136`, channel `:266`); `TaskActionSpec`
  (`:107`) fields, `checkTaskAction` XOR and kind detection (`:346`),
  `TaskPromptMax` 20,000 + `TaskPromptMaxBytes`; the hub reader `:306` to
  `256<<10` (`:306` only; `:471`, the loop-order route, keeps `64<<10`);
  `TestTopicLoopPrompt8000PostsWhole` becomes the 20,000 test of
  spec 5.2's note (20,000 `"ä"` + a 600-rune emoji quote under
  `msg.MaxBodyBytes`; 16,000 emoji refused at save).
- **Done and red controls:** spec 7 PD-2; red: `0340` CHECK at 8000 ->
  `TestLoopPromptCapRDB` fails at 20,000; XOR CHECK dropped -> the both-set
  row inserts and the test fails.
- **Test column (R2):** `go test ./internal/store/...` (Memory and Postgres:
  `loop_prompt_cap_test.go`, `topic_loop_test.go`, `channel_loop_test.go`,
  `scheduled_task_test.go`, `rls_test.go`, `topic_loop_window_test.go`,
  `crosstenant_test.go`, `channel_move_tasks_postgres_test.go`);
  `go test ./internal/hub/...` (`topic_loop_prompt_cap_test.go`,
  `topic_loop_test.go`, `topic_loop_fire_test.go`, `topic_loop_window_test.go`,
  `crosstenant_test.go`, `scheduled_tasks_test.go`, which build on these store
  types); `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- **Not touched:** `api:hub/` beyond its two files, `cmd:`, `orc:`, `wui:`.

### 3.3 PD-3 - hub reader, route, loop save and fire, OpenAPI

- **Kind:** `complex_coding`. **Vendor:** `claude`. **R7:** `agy` (`claude`
  waiver while `agy` is out). **Batch:** 2. **After:** PD-1, PD-2 and, if
  placed first, S7 (`ask 5d1e2ceb`) and spec 137 NS-3.
- **Files:** section 2.2 batch 2.
- **Work:** spec 3.2-3.3 (`readPromptDoc`, never `store.WithHuman` except the
  one 403-vs-404 check on a human route; the route behind
  `docTreeCaller(w, r, rbac.DocsRead)`); spec 4.1.3-4.1.4 (`prompt_doc` in
  `loopBody`, save check, pause never validates, `loopJSON` fields, fire-time
  read before `CountTopicLoopFire`, `topicLoopPromptMark` kept, provenance
  `doc:<id>@rev<N>`); `loopValid` in `topic_loop_fire_test.go:116` learns doc
  mode; `openapi.json` maxLength 20,000 at `:1181, 21773, 22068`, the new
  fields and the new route, `jq -S` canonical.
- **Done and red controls:** spec 7 PD-3; red: `store.WithHuman` inside
  `readPromptDoc` -> the locked-doc test leaks and fails; read after
  `CountTopicLoopFire` -> the broken-doc test burns the cap and fails.
- **Test column (R2):** `go test ./internal/hub/...` (`prompt_doc_test.go`,
  `topic_loop_test.go`, `topic_loop_fire_test.go`, `openapi_routes_test.go`,
  `openapi_serve_test.go`, `wsdoc_tree_test.go`, `wsdoc_tree_numbered_test.go`);
  `PRE_PUSH_TIER=full ./run -a do_check_pre_push` (hub and auth on Postgres,
  developer guide 2.12.4).
- **Not touched:** `api:store/`, `rdb:`, `cmd:`, `orc:`, `wui:`.

### 3.4 PD-4 - `spool doctree prompt` and the orchestrator tick

- **Kind:** `simple_coding`. **Vendor:** `claude`. **R7:** `agy` (`claude`
  waiver while `agy` is out). **Batch:** 3. **After:** PD-3 landed and served
  on prd and, if placed first, spec 137 NS-4. **Waits on:** Q7.
- **Files:** section 2.2 batch 3 PD-4.
- **Work:** `spool doctree prompt <doc>` prints `.prompt` only and the 422
  reason on stderr; `prompt` joins the read verbs at
  `spl-desk-doctree.func.sh:73` (short ids still refused);
  `do_spl_orch_prompt_tick` `:95` uses `DOCTREE_ARGS="prompt $doc"` and sends
  nothing on a refusal; `orch-prompt-tick.md` section 1 says so. Before the
  switch lands, doc `be6e6b23-420f-4866-b83a-8f3b9d6743c5` holds one
  `## Prompt` heading with one fenced block (Q7).
- **Done and red control:** spec 7 PD-4; red: tick back on `export` -> the
  test that wants the `prompt` verb fails.
- **Live proof on dev (seat W5; the round's one live check, every other done
  is a unit or offline e2e test):** after the push is deployed to dev, on a
  dev test topic: link a topic loop to a dev doc that holds one `Prompt`
  heading with one block plus human notes outside it; wait for one fire;
  read the fired message back (`spool tail --task <topic>` or
  `GET /v1/topics/<topic>/messages`) and show its body is the block only,
  with provenance `doc:<id>@rev<N>`; then break the doc to two fences and
  show the next fire is skipped with the error on the loop row and no hourly
  cap used (OQ5 A). The lane deletes the test loop after. dev only, never prd.
- **Test column (R2):** `go test ./cmd/spool/...` (`doctree_test.go`,
  `doctree_help_test.go`); `bash csi-spl-orc/src/bash/tests/desk-doctree.tst.sh`;
  `bash csi-spl-orc/src/bash/tests/spl-orch-prompt-tick.tst.sh`;
  `cd csi-spl-iac && ./run -a do_check_pre_push`; the live proof above,
  its read-back pasted in the result.
- **Not touched:** `api:hub/`, `api:store/`, `wui:`.

### 3.5 PD-5 - WUI prompt source control, 20,000 cap, 19 locales

- **Kind:** `simple_coding` + `do_spl_lang_review_gct`. **Vendor:** `claude`
  (never `mistral`). **R7:** `agy` (`claude` waiver while `agy` is out).
  **Batch:** 3. **After:** PD-3 and SPL-7333 (c-136) and, if placed first,
  spec 137 NS-5 and NS-6.
- **Files:** section 2.2 batch 3 PD-5.
- **Work:** spec 4.3: `PromptSourceField.vue` (Write prompt / Qto doc link,
  debounced preview through `GET .../prompt`, refusal inline with
  `role="alert"`), `LOOP_PROMPT_MAX` 20,000 + `LOOP_PROMPT_MAX_BYTES` 61,440,
  list rows show the doc title and an error badge, mock answers in
  `spool-client-mock.mjs` and `-doctree-mock.ts`; `err_prompt_long` with
  `{max}` in all 19 locales; the GCT report committed with its
  `Lang-review:` line.
- **Done and red controls:** spec 7 PD-5; red: cap at 8000 -> the
  `topic-loops.test.mjs` 20,000 case fails; a raw string in
  `PromptSourceField.vue` -> `i18n-no-raw-text.test.mjs` fails.
- **Test column (R2):** `pnpm run typecheck`; `pnpm run test:unit`
  (`prompt-doc`, `topic-loops`, `i18n-parity`, `i18n-untranslated`,
  `i18n-no-raw-text`, `cleancode`, `unused-exports`, `font-size`,
  `focus-tokens`); every e2e file that
  `cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`
  selects (at least `tests/e2e/topic-loops-dialog.test.mjs`), run with
  `BASE_URL=<generated bundle> pnpm run test:e2e`; `ci_initial_gzip_kb` and
  `ci_home_gzip_kb` measured with the CI node; `do_spl_lang_review_gct`.
- **Not touched:** `api:`, `rdb:`, `cmd:`, `orc:`, `ai-prompt-doc.ts`.

### 3.6 PD-6 - Check report status reads the prompt block

- **Kind:** `simple_coding`. **Vendor:** `claude` (never `mistral`). **R7:**
  `agy` (`claude` waiver while `agy` is out). **Batch:** 4. **After:** PD-5.
  **Waits on:** OQ3 (B drops this row) and Q6.
- **Files:** section 2.2 batch 4 PD-6.
- **Work:** `readStatusPromptDoc` (`ai-prompt-doc.ts:43-58`) keeps the title
  pick and replaces `/subtree` + `branchToMarkdown` with `GET .../prompt`; a
  refusal throws the existing `prompt_missing` token (no new locale key); Q6
  decides what a doc with no `Prompt` heading does.
- **Done and red control:** spec 7 PD-6; red: return the whole doc markdown
  -> the assertion that the human notes are absent from the posted prompt
  fails.
- **Test column (R2):** `pnpm run typecheck`;
  `node --test tests/unit/msg-ai-actions.test.mjs`;
  `tests/e2e/msg-ai-actions.test.mjs` and every other e2e file that
  `do_check_pre_push_e2e` selects; `cleancode`.
- **Not touched:** `-doctree-mock.ts`, locales, `api:`.

### 3.7 PD-7 - WUI e2e

- **Kind:** `tests`. **Vendor:** `claude`. **R7:** `agy` (`claude` waiver
  while `agy` is out). **Batch:** 4. **After:** PD-5.
- **Files:** section 2.2 batch 4 PD-7.
- **Work and done:** spec 7 PD-7 on the mock tenant (offline e2e); the
  textarea `maxLength === 20000` line stays as PD-5 left it.
- **Red control:** drop the error render in `PromptSourceField.vue` (on a
  scratch copy, never committed) -> the invalid-doc case fails.
- **Test column (R2):** `BASE_URL=<generated bundle> pnpm run test:e2e` for
  `tests/e2e/topic-loops-dialog.test.mjs` and `tests/e2e/prompt-docs.test.mjs`.
- **Not touched:** any `src/` file.

### 3.8 PD-8 - `/prompts` namespace seed, starter library, help

- **Kind:** `simple_coding` with its docs. **Vendor:** `claude` (never
  `mistral`). **R7:** `agy` (`claude` waiver while `agy` is out).
  **Batch:** 5. **After:** PD-3, PD-4 and spec 137 NS-3 (the namespace
  routes, `namespaces.md:562`) and NS-4 (`spool doctree --ns`, `:563`); on
  `ec2f3050e` only NS-2 part 1, `8a442b5c3`, is on master. **Waits on:** OQ2.
- **Files:** section 2.2 batch 5.
- **Work:** `do_spl_prompts_seed` (a dry run unless `DRY_RUN=0`; prd only on
  the owner's go, N4) creates `/prompts` with the spec 6.1 rules and the
  starter docs through `spool doctree --ns prompts` (NS-4), idempotent; its
  self-check reads every seeded doc back with `spool doctree prompt <doc>`
  (PD-4, which calls PD-3's `GET .../prompt` and so `promptdoc.Extract`) and
  fails on any refusal; the `.tst.sh` stubs `spool` (offline). PD-8 adds no
  Go file. User help for prompt docs; spec 200 row statuses.
- **Done and red control:** spec 7 PD-8; red: one seeded doc with 2 fences ->
  the seed self-check fails.
- **Test column (R2):** `bash csi-spl-orc/src/bash/tests/spl-prompts-seed.tst.sh`;
  `node csi-spl-wui/tests/unit/help-sync.test.mjs`;
  `cd csi-spl-iac && ./run -a do_check_dist_hygiene`;
  `cd csi-spl-orc && ./run -a do_check_fleet_rules_drift`.
- **Not touched:** `api:`, `rdb:`, `wui:src/` other than `public/help-md/`.

## 4. Consensus

| seat | vendor | sha | verdict |
|---|---|---|---|
| panel | `claude` seat c-226 (same-vendor, waiver `1a7c70da`) | v0.1 `194b3be4c` | FAIL, W1-W5 + N1-N6 (`csi-spl-doc/doc/md/spec-200-build/seat-claude.md`, seat `7e6189415`) |
| panel | `claude` seat c-226 | v1.0 (this commit) | pending signature |
| holder | dispatch holder | v1.0 | pending GO |

Seat findings on v0.1 and what v1.0 does:

- **W1** PD-8 waits on NS-3 (routes, `namespaces.md:562`) and NS-4 (`:563`),
  not NS-2 part 2: fixed in 2.1, 2.2, 2.3, 3.8.
- **W2** NS-3/NS-4/NS-5 share files with PD-3/PD-4/PD-5: added to 2.3 with
  the "whichever places first" rule, and `After:` lines in 3.3-3.5. Beyond
  the seat: NS-6 owns `wui:i18n/locales/*.json`, which PD-5 also edits
  (`namespaces.md:566`); added too.
- **W3** S12b placed as c-213, SPL-7343: PD-2 `After: SPL-7343` (2.1, 2.3,
  3.2). SPL-6787 landed (`27b6d6b14`): that `After:` is met.
- **W4** PD-8's self-check reads through `spool doctree prompt` (PD-4); PD-4
  added to PD-8's `After:`; PD-8 still adds no `api:` file (3.8).
- **W5** one live dev proof in PD-4 (3.4): a doc-linked loop fires with only
  the block and `doc:<id>@rev<N>`, read back; a broken doc skips the fire.
- **N1** agy quota: still not measured by this planner. **N2** noted; `:469`
  holds. **N3** `git show origin/master:csi-spl-api/src/go/spool-hub-api/internal/store/loop_prompt_cap_test.go | grep -c '8000\|8001'` -> 20, so
  the plan keeps 20 (the seat's 18 likely counted another pattern). **N4**
  the three test files added to PD-2's column. **N5** noted: R7 GO by hand
  under the waiver. **N6** PD-2 changes `:306` only, said in 3.2.

## 5. Versions

| version | what |
|---|---|
| v0.1 | first plan on `ec2f3050e`: 8 rows in 5 batches; D1-D5 file moves and site corrections; PD-2 after SPL-6787 (c-152), PD-5 after SPL-7333 (c-136); PD-2 / S12b and PD-3 / S7 serialised; OQ1-OQ5 plus Q6-Q7 in one form |
| v1.0 | seat c-226 W1-W5 folded: PD-8 after NS-3, NS-4 and PD-4; NS-3..NS-6 serialised with PD-3..PD-5; PD-2 after SPL-7343 (SPL-6787 landed); PD-8 self-check via `spool doctree prompt`; one live dev proof in PD-4; N3/N4/N6 answered. Re-read on `origin/master` `27b6d6b14` |

## 6. Owner questions (one form)

OQ1-OQ5 are spec 200 section 8, unchanged; Q6 and Q7 are new from this plan.
The first option of each is the recommended one. PD-1 waits on none of them;
PD-2 waits on OQ1, OQ4 and OQ5; PD-6 on OQ3 and Q6; PD-8 on OQ2; PD-4 on Q7.

Q6 is new because `pickPromptDoc` finds the status prompt doc by its title
(`msg-ai-actions.mjs:48`) in each reader's own workspace, so there is one
such doc per workspace, not one doc to wrap. How many workspaces hold one is
not measured here. Q7 is new because the tick's doc `be6e6b23` must hold a
`Prompt` heading before PD-4's switch lands, or the tick sends nothing.

```poll
OQ1 Upper bound for typed and extracted prompts?
(A) 20,000 characters and a 60 KiB UTF-8 ceiling, for topic loops, channel loops and scheduled tasks
(B) 32,000 characters, still 60 KiB
(C) Also raise the message body limit from 64 KiB to 128 KiB, after a box spool rollout
OQ2 Seed the /prompts namespace where?
(A) Every new and existing workspace, once spec 137 NS-3 and NS-4 land, with the generic starter docs
(B) t1 first; other workspaces create /prompts on demand
OQ3 Move Check report status to the Prompt block reader now (row PD-6)?
(A) Yes, row PD-6
(B) No, keep the whole-doc read for now
OQ4 May loops and tasks link repo docs (fs=repo)?
(A) Yes, workspace and repo docs
(B) Workspace docs only
OQ5 A linked prompt doc goes bad after save: what then?
(A) Skip the fire without using the hourly cap and show the error on the loop row
(B) Also pause the loop after 5 failures in a row and notify its author
Q6 Check report status meets a doc with no Prompt heading (one doc per workspace)?
(A) Read the whole doc as today, only when it has no Prompt heading; every other refusal stays
(B) Refuse it and post nothing until the doc is wrapped
Q7 Who wraps the orchestrator prompt doc be6e6b23 in one Prompt heading and one code block before PD-4?
(A) The PD-4 lane, every word kept, before its switch lands
(B) The owner, by hand
```

<!-- version: 1.0.0 · updated: 2026-12-06 · last-edit: 2026-12-06T00:50:00Z -->
