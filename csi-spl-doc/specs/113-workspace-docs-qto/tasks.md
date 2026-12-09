# 113 Workspace documents: tasks

Authority for what is built. `spec.md` holds the behaviour; this file
follows its sections 2-7. Each task names its layer, its dependency, the
files it owns, the sibling-project routine it ports (where it ports one), a
Done line (what runs, what it prints, and a control that must fail), a
vendor hint (spec 110 D5: doc and low-level = mistral, hardest coding and
secrets = claude, multilingual text = agy review last) and a box hint (new
lanes are placed by the orchestrator; Postgres tests need the box's docker
Postgres, browser e2e needs Chrome or runs in CI on the mock bundle).
Status vocabulary: `../README.md` item 3 (`[x]` Implemented, `[~]` Partial /
in progress, `[ ]` Planned).

Version **v1.0** (2026-10-09), matching spec v1.0.

"The sibling's" below = the sibling project's Perl API, read-only on this
box under its `src/perl/.../lib` tree. Port the behaviour, never its names,
paths or hosts, and never its nested-set arithmetic (spec section 3.6).

Order: T001 (DDL, applied to dev and prd first) -> T002 (store ops,
property, concurrent and timing tests) -> T003 (check / repair) and T004
(hub API) -> T005 (xls), T006 (WUI) and T007 (agents) -> T008 (export,
phase 2). T002's tests gate everything after it. T000b is independent.

## 1. Documentation and evidence

- [x] **T000**: `spec.md` + this file, v1.0 (the 24 seat changes folded,
  spec section 11), and the benchmark under `bench/`.
  - Depends: none.
  - Owns: `csi-spl-doc/specs/113-workspace-docs-qto/spec.md`, `tasks.md`, `bench/`.
  - Done: `grep -cE '^## 1[01]\.' spec.md` -> 2 (one each); `bash bench/tree-bench.sh` prints the spec 2.1 table with n = 5 and exits 0. Control: each model's planted broken row is reported as `CONTROL <model> caught` in the raw output (6 of 6).
- [x] **T000b**: the bench gains a 1 x 10,000 wide-parent case (spec 2.1, seat 4 change 1).
  - Depends: none.
  - Owns: `bench/common.sql` (a wide seed), `bench/tree-bench.sh` (the case), a new `bench/result-<date>.md` + `raw-<date>.txt`.
  - Done: `BENCH_REPS=5 bash bench/tree-bench.sh` prints a row per model at 1 x 10,000 (insert first, append, move, read); adj insert-first lands in the 200-ms range seat 4 measured (218-233 ms, n = 3). Control: a planted gap in the wide seed is reported `CONTROL adj caught`.
  - Result: `bench/result-2026-10-09.md` from `bench/raw-2026-10-09.txt` (n = 5, load ~11): adj insert-first 97.822 ms median, not 218-233 ms; the same 10,000 siblings and 10,000 shifted rows (raw L114), so the gap is most likely box load (seat 4 ran at ~26; not isolated). `CONTROL adj caught` at raw L113.
  - Vendor: mistral (low-level sql/bash). Box: one with docker.

## 2. Data model

- [x] **T001**: migration `<next>_workspace_docs.sql` (spec 2.2, 2.3, 3.2). Landed as rdb `0157_workspace_docs.sql` (86b5e3a46), test `csi-spl-orc/src/bash/tests/workspace-docs-migration.tst.sh` (40 PASS, race 3 of 3 refused, both controls); `/version` `schema_head` = `0157_workspace_docs.sql` on dev and prd (v4.0.8). tenant_id is the workspace (rdb 0126), so no separate `workspace_id` column.
  - Depends: none. Applied to dev and prd before T002 ships (DDL first).
  - Owns: `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_docs.sql` (*new*; claim the number at build time), its SQL test.
  - Ports: the sibling's SQL test hierarchy table and its `*_doc` tables, as the column list only (they carry no constraint to port).
  - Content: `workspace_doc` with UNIQUE (tenant_id, id); `workspace_doc_item` with UNIQUE (tenant_id, doc_id, id), the composite FKs (tenant_id, doc_id) -> doc and (tenant_id, doc_id, parent_id) -> item ON DELETE RESTRICT, the partial unique root index, CHECK (ord >= 1), CHECK (parent_id IS NOT NULL OR ord = 1), UNIQUE (doc_id, parent_id, ord) DEFERRABLE INITIALLY IMMEDIATE; `workspace_doc_rev_log` UNIQUE (doc_id, rev), no UPDATE/DELETE grant; ENABLE and FORCE RLS + the `NULLIF` tenant and `operator_scope` policies (0107 shape) on all three; the deferred item trigger (AFTER INSERT, UPDATE OF (parent_id, ord, doc_id), DELETE; doc row `FOR UPDATE` first; OLD and NEW parent; count = 0 valid; `doc_id` change refused; cycle walk; once per (doc, parent) per tx) and the deferred root-required trigger on `workspace_doc` INSERT.
  - Done: the SQL test refuses a gap (incl. one left under OLD.parent_id by a delete), an overlap, a cycle, a second root, a doc without a root, a `doc_id` change and a cross-tenant `doc_id` insert, each printing the constraint or trigger name; deleting a last child passes (9c, 9e). Controls: the same writes with the trigger dropped commit; a raw-SQL writer that skips the doc lock (seat 5's tx1/tx2 repro) is refused at commit, 3 of 3 runs.
  - Vendor: claude. Box: one with docker Postgres.

## 3. Store

- [x] **T002**: the structural ops of spec 3.3 in Go (pgx, under RLS), each one transaction, plus the subtree reader and the three tests of spec 3.5.
  - Depends: T001.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_docs*.go` (*new*) and their `_test.go`.
  - Ports: the sibling's DB writer hierarchical insert (~l.291-422) -> `DocItemAdd(sibling|parent|child)`; its hierarchical delete (~l.203-290) -> `DocItemDeleteSubtree` (refuses the root); its single-column update (~l.557) -> `DocItemUpdateField` (allow-listed column, `WHERE id AND rev`, 0 rows -> 404 if gone else 412); its DB reader branch select -> `DocSubtree` (recursive CTE, outline number derived) and `DocChildren` (one node's children + ancestors' ord path); new: `DocItemMove`, which refuses a target inside the moved item's own subtree (I3).
  - Rules: doc row `FOR UPDATE` requiring exactly 1 row (0 -> 404, rollback); positions read after the lock; append at `max(ord) + 1`; shifts in one statement or under `SET CONSTRAINTS .. DEFERRED`, never `ord = -1` parking (the bench's `adj_move` is not the code to copy); the rev bump and its rev-log entry in the same tx; each op returns its outcome (committed + rev, 412, 404, refused); the doc lock is taken before any item row and reused by nested calls.
  - Done: `go test ./internal/store -run 'WorkspaceDoc'` on testkit Postgres runs (a) the property test, >= 5,000 random ops x 5 seeds, invariants + model tree after every step; (b) the concurrent test, 8 writers x 500 mixed ops, printing committed / 412 / 404 / refused, lock waits and `deadlock_detected`, replaying the rev log into the model; (i) the timing test at 11,111 items, 1 x 1,000 and 1 x 10,000 siblings, n = 5, median and max per op. Green means: invariants hold, model matches, lock waits > 0, deadlocks = 0, every op <= 50 ms at 11,111 items; 1 x 1,000 and 1 x 10,000 printed, not gated (owner, t1 d85e7d3c msg 12dafe5a, option 3). Controls, each behind a test-only switch and each turning the run red with the replay seed printed: a delete that skips the gap close; a move that reads positions before the lock; a store that ignores the lock's row count.
  - Vendor: claude. Box: one with docker Postgres.
  - Evidence (3c196e0f2, 37df12cdf, ae024ce69, f38cf7b90): `go test ./internal/store -run 'WorkspaceDoc'` on testkit Postgres (pg16). TestWorkspaceDocProperty 5 seeds x 5,000 ops: committed 19,262, 412 1,038, 404 1,958, refused 2,715, invariants + model match after every step. TestWorkspaceDocConcurrent 8 writers x 500 ops: committed 3,019, 412 2,225, 404 289, refused 692, lock_waits 3,797, deadlock_detected 0, rev-log replay = DB. TestWorkspaceDocTiming via `./run -a do_spl_doc_tree_timing` (desk box, 16 CPUs, load 21.45, n = 5, exit 0), median ms at 11,111 items: add-first 4.13, add-last 2.76, move 7.10, delete 10.70, read 8.64 (ceiling 50); 1 x 1,000 printed: 39.85 / 5.03 / 52.86 / 51.82 / 6.06; 1 x 10,000 printed: 502.70 / 11.32 / 577.99 / 549.40 / 54.82. Controls (SPOOL_TEST_WSDOC_PLANT gap / prelock / lockrows) each red with the replay seed; WSDOC_TIMING_CEILINGS=11111-fanout10=1 exits 1. wf 10 run 37940120620 green (-race, Postgres).

## 4. Operations

- [x] **T003**: `do_spl_doc_tree_check`, `do_spl_doc_tree_repair` (spec 3.4), per-env SA, each with its `.tst.sh`.
  - Depends: T001 (T002 for the repair's lock helper, if shared).
  - Owns: `csi-spl-orc/src/bash/run/spl-doc-tree-check.func.sh`, `csi-spl-orc/src/bash/run/spl-doc-tree-repair.func.sh` (*new*), `csi-spl-orc/src/bash/tests/spl-doc-tree-check.tst.sh`, `csi-spl-orc/src/bash/tests/spl-doc-tree-repair.tst.sh` (*new*).
  - Done: `ENV=dev ./run -a do_spl_doc_tree_check` sets the operator scope and prints `violations=0 docs=<n> items=<n>`, exit 0. On a test DB with one planted gap and one unreachable cycle it prints both violations and exits 1; `DRY_RUN=0 do_spl_doc_tree_repair` (one tx under the doc lock) prints `renumbered=1 reattached=1` with the cut item's id and the check returns to `violations=0` (9d). Controls: a run without the operator scope sees `docs=0` and exits 2; `EXPECT_EMPTY=1` makes it exit 0. Repair `DRY_RUN=0` on prd is an owner go. The dev live check waits for a first doc on dev (the check half above is not ticked on dev yet).
  - Vendor: mistral (low-level bash), claude reviews the SQL. Box: one with docker Postgres.
  - Evidence (bfb1ca83e): spl-doc-tree-check.tst.sh 8/8 PASS (gap + cycle: violations=2, exit 1; no operator scope: docs=0, exit 2; EXPECT_EMPTY=1: exit 0; I3/I4 controls fail as planted), spl-doc-tree-repair.tst.sh 10/10 PASS (DRY_RUN=0: renumbered=1 reattached=1 ids=<cut>, then violations=0; doc-lock wait; renumber control fails), n=3; wf 10 run 37940120620 and wf 67 run 37940120546 green; ENV=dev check: violations=0 docs=0 items=0 (no docs on dev yet; EXPECT_EMPTY=1 exits 0).

## 5. Hub API, xls, WUI, agents

- [x] **T004**: hub Go API: doc tree CRUD (doc view), list/grid CRUD (grid view), the four outcomes, spec 100 search indexing, topic link.
  - Result: landed afc4e980c (c-691) as `/v1/workspace/doctree` in `internal/hub/wsdoc_tree.go` (the file name `workspace_docs.go` was taken by spec 075 phase 2), + `wsdoc_tree_test.go`, 12 openapi operations, and a read-only `internal/store/wsdoc_hub.go` (doc list, head with rev + item count + root, search); T002's `workspace_docs*.go` unchanged. Outcomes: 200 + rev, 412 `stale_rev`, 404 `not_found`, 422 `refused`. Search = spec 100's `spool_search` words, matched at query time under FORCE RLS (no GIN on `workspace_doc_item` yet: that needs its own rdb migration). Topic link = the hidden root's `attrs.topic_id` (no 075 T015 column yet), read both ways (`GET /v1/workspace/doctree?topic=`).
  - Evidence: `go test ./internal/hub -run WorkspaceDoc -v` on testkit Postgres (postgres:16-alpine, non-superuser, n = 2 runs, 6 new tests PASS; full pre-push tier PASS): lazy `top="1 A, 2 B, 3 C"`, children of 2.1 = `2.1.1 B.1.1` path `[2 1]`; outcomes committed=3 412=2 404=3 refused=3; grid 20,000 items served in document order (last 3.19995), 20,001 -> 413 `doc_too_large`, a section still reads; 9e: own tenant 19 rows (control), other tenant 0 rows, its structural ops 404.
  - Depends: T002.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_docs.go` (*new*) + test.
  - Ports: the sibling's doc-view controller, grid (list) controller and the hierarchy create / delete / select controllers, onto the T002 store ops.
  - Done: `go test ./internal/hub -run WorkspaceDoc` green: the lazy route returns one node's children plus the ancestors' ord path; a whole-doc grid sort/filter returns the outline in document order up to 20,000 items and 413 above; a stale-rev write gets 412, a write to a deleted item 404. Control: a cross-tenant request returns 0 items and its structural op a 404 (9e).
  - Vendor: claude. Box: one with docker Postgres.
- [ ] **T005**: xls import/export: grid <-> xlsx.
  - Depends: T002.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_docs_xls.go` (*new*) + test.
  - Ports: the sibling's xls import (xls -> table/DB) and export (DB -> xls).
  - Done: an import builds the tree through T002's ops only, in ONE transaction that takes the doc lock once at the top (nested op calls reuse it); export then import of a 3-level doc round-trips to the same outline md5. Control: an xlsx row whose parent number does not exist is refused with its row number and nothing is written.
  - Vendor: claude. Box: any with docker Postgres.
- [x] **T006**: WUI `WorkspaceDocView` and `WorkspaceGridView`, lazy (one node's children per load); doc view context menu (add sibling / parent / child, move, indent / outdent, delete branch, print branch via standard print CSS, D-Q2); grid inline edit, filter, sort; i18n. Landed: commit `240b9e875`.
  - Depends: T004.
  - Owns: `csi-spl-wui/src/pages/workspace/docs.vue` (*new*), components under `csi-spl-wui/src/components/workspace-docs/` (*new*), their locale keys.
  - Done: `pnpm run typecheck` and the e2e drive add/move/delete in both views and read the same outline back; a 412 shows a reload prompt. Control: the initial-chunk budget test fails on an initial JS delta > 100 B (9g).
  - Vendor: claude; agy reviews the locale text last. Box: Chrome, or CI on the mock bundle.
- [ ] **T006a**: grid column filters (SPL-7509; owner HUM-10, csitea #laskut a221b6c4 msgs b0ebc9e9, ca837bad; t1 05778bc9 msgs e511963a, 2eb1ee05). The grid read takes `f.<col>=<text>` for `outline`, `level`, `title`, `body` and `meta`: a case-insensitive contains, every filter and `q` must hold. Meta is the item's attrs as `key: value` lines; a space around the colon does not count, so `status:open` finds `status: open`. An unknown column, a repeated one or a text over 200 characters is a 400.
  - Value pickers (owner poll answer C, csitea #laskut bad383ac msg ac776216): `level=<n>` and `a.<key>=<value>` keep the rows whose value equals the pick (any case); `level` is a depth written `^[1-9][0-9]*$` (`01`, `+1`, `1.0` are a 400, not an empty grid). `facets=<key>,...` (`level` or attrs keys, at most 10) lists the distinct values the whole document holds (the first 200 in document order, one per value told apart only by case), so a picker offers only values present. Their order is total (R7 a-718 W1): digits-only numbers first by value, equal numbers by their text (`01` before `1`), then text without case, then as is. A blank attrs value is empty everywhere: no Meta line, no facet value, no match.
  - Hub: `docTreeColFilters` / `docTreeColFilter`, `docTreePicks` / `docTreePick`, `docTreeFacets` in `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go`; test `wsdoc_grid_filter_test.go` (Postgres).
  - WUI (`WorkspaceGridView.vue`): a filter row under the column names, one `SheetFilterField` per column (contains boxes for No., Title, Text and Meta, a Level select fed by the `level` facet); beside the free-text filter a select per Meta key `status`, `category` and `tag`, shown only while the document holds a value for it; Clear filters. On a phone `SheetPhoneBar` holds the same fields in its Filters sheet (its Sort sheet lists only the sortable columns, `sortCols`). The rows keep their alternate shading by visible position (SPL-7507). The e2e mock (`-doctree-mock.ts`) answers the same query, statuses and facet order as the hub; e2e `qto-grid-column-filters.test.mjs`.
- [ ] **T006b**: grid sort by a Meta key (SPL-7584; owner HUM-10, csitea #laskut a221b6c4 msg 47b589aa: "the sum:<<number>> would have allowed the sorting by sums"). The Meta column header holds a sort button and a select of the keys the rows hold; picking a key sorts by it ascending, the button turns the direction, the empty choice goes back to document order. A value that reads as a number sorts as that number: an optional sign, digits plain or in groups of three split by spaces (also no-break and narrow no-break), one decimal comma or point (`1 441,41` = 1441.41); anything else (`1.441,41`, `12abc`, `EUR 10`) sorts as text by locale compare, after the numbers. Rows without the key sort last in either direction; ties keep document order.
  - Where: the grid read returns the whole document in one answer (no paging, 413 above `DocTreeMaxItems`), so the WUI sorts: it asks the hub for document order with the same filters and sorts the rows (`-grid-meta-sort.ts`). No hub or OpenAPI change; the filters still narrow on the hub, the shades follow the sorted rows (SPL-7507). The phone's Sort sheet still lists only the plain columns (the Meta column is hidden there).
  - Tests: unit `qto-grid-meta-sort.test.mjs` (the number parse: comma, point, spaces, sign, junk; the order); e2e `qto-grid-meta-sort.test.mjs` (mixed sums on a generated mock bundle; RED on master: no Meta sort control).
- [ ] **T007**: spool `doc-read`, `doc-write`, `doc-list` verbs and their MCP tools, `doc-write` through T002's ops.
  - Depends: T004.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/agent/doc_verbs.go` (*new*) + test.
  - Done: the verb test prints the outline it wrote and read back, and an op's outcome (committed rev / 412 / 404 / refused). Control: an unauthenticated request fails (9h).
  - Vendor: claude. Box: any.

## 6. Export (phase 2)

- [ ] **T008**: one-way DB -> markdown (spec 5), layout mirroring 1 / 1.1 / 1.1.1, to the per-workspace bucket and/or a zip / repo commit.
  - Depends: T002, T004.
  - Owns: `csi-spl-api/src/go/spool-hub-api/internal/hub/workspace_docs_export.go` (*new*) + test.
  - Done: regenerated (debounced) after any committed write, structural or text; reads the doc, its rev and the highest item rev in ONE REPEATABLE READ snapshot; the test exports a 3-level doc and lists the expected paths with `doc rev <n>, item rev <m>` in each header; after a text-only edit the export carries the new item rev. Control: an edited exported file changes nothing in the DB (9f).
  - Vendor: claude. Box: any with docker Postgres.
