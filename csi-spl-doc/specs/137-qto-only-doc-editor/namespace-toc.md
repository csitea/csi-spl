# Spec 137 addendum: the per-namespace outline doc

Status: **Draft v0.1** (issue `SPL-7162`; epic `SPL-2398`; author `a-375`).
Authority: this file for the per-namespace **outline** document (the special Qto doc that drives a namespace's tree); `namespaces.md` (written in parallel) for the namespace entity itself (separate, nested tree with a title, description, URL slug, and rules); [spec.md](spec.md) for the Qto-only doc editor and unified file system.
Related (out of scope here): Spec 120 folder-as-document (`SPL-7158`, [120-qto-doc-tree/spec.md](../120-qto-doc-tree/spec.md)); Publish to GitHub ([publish.md](publish.md)).
Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing (`../README.md` §2.4).
Source: owner `HUM-10`, topic `283e1d2c-c693-4a95-bdcf-4c0fee79efff` (msgs `36b806f4`, `421148b3`, `65ffdbb6`, `e3ec4f48`; naming poll `5b2dc31d` = A, msgs `821448df`, `4d8a7cf5`).

`<BASE_DOMAIN>`, `<workspace>`, `<namespace_slug>`, `<namespace_id>`, `<doc_id>`, `<node_id>`, `<item_id>`, `<wiki_space>`, and `<designated_team_branch>` are placeholders. No estate value, box name, personal name, or wiki space key appears here. Per [spec.md](spec.md), this document uses **workspace** in prose and requirements, and `tenant` / `tenant_id` strictly when citing existing code identifiers, database columns, or RLS GUCs.

---

## 0. Owner rules (binding)

| Ref | Rule |
|---|---|
| **R1** (`36b806f4`) | Every namespace MUST have its own **outline** doc: a special Qto doc listing the namespace's folders and docs in tree order. |
| **R2** (`421148b3`) | When a doc's title changes, its entry in the outline doc changes with it (kept in sync on every title update). |
| **R3** (`65ffdbb6`) | The outline doc is **ALWAYS** the first doc shown when a user clicks or opens the namespace. |
| **R4** (`e3ec4f48`) | Every heading and subheading of the outline doc points to an actual doc (or folder node until `SPL-7158` attaches a doc to every folder), and **editing the outline structure reshapes the namespace's whole doc and folder tree**: the outline **drives** the tree, it does not merely mirror it. |
| **R5** (`5b2dc31d` = A, `821448df`, `4d8a7cf5`) | Name decided by the owner: **outline** ("outline", "outline doc", or "namespace outline doc") throughout this spec and the WUI. File name stays `namespace-toc.md` per dispatch-holder confirmation. |

---

## 1. Today, measured on `origin/master` (`042ede152`)

All file and line references below were verified directly against `origin/master` commit `042ede1521bf1ba35a1deab7ba0302e9915ba844`.

### 1.1 Database storage: nested set tree + per-doc item tree

| Layer | File and lines | What exists today |
|---|---|---|
| Workspace doc tree (nested set) | `csi-spl-rdb/src/sql/postgres/spool-hub/0165_workspace_doc_node.sql:39-80` | `workspace_doc_node` stores **one nested set per workspace** (`tenant_id`), with one hidden root (`kind = 'root'`, `lft = 1`, unique index `workspace_doc_node_one_root` `:76`), folders (`kind = 'folder'`, `doc_id IS NULL`, `name` 1..255, `title` <= 500, `description` <= 1000, unique case-insensitive sibling folder name index `workspace_doc_node_folder_name` `:78-79`), and doc leaves (`kind = 'doc'`, `doc_id NOT NULL`, `rgt = lft + 1` via `workspace_doc_node_leaf` `:58`, `name/title/description` forced empty by `workspace_doc_node_shape` `:62-66`). |
| Tree integrity & caps | `0165_workspace_doc_node.sql:57-75,114-141,156-234` | Immediate `CHECK`s enforce `lft >= 1`, `lft < rgt`, odd width, leaf width = 1, `parent_kind IN ('root', 'folder')` (`:67-68`), and caps (`doc_count <= 10000`, `folder_count <= 1000`, `:69-70`) updated by statement triggers `workspace_doc_node_count_ins`/`_del` (`:134-141`). Deferred unique constraints `workspace_doc_node_lft_once`/`_rgt_once` (`:60-61`) and deferred constraint trigger `workspace_doc_node_ns` (`:156-234`) take the root row `FOR UPDATE` (`:177`) and verify contiguous `1..2n` bounds, `parent_id` agreement, no crossing intervals, and max depth <= 32 levels under root (`v_depth > 33`, `:208`). RLS enforces `tenant_scope` and `operator_scope` (`:83-90`). |
| Per-document items & rev log | `csi-spl-rdb/src/sql/postgres/spool-hub/0157_workspace_docs.sql:33-81,151-224` | `workspace_doc` (`id`, `tenant_id`, `title` 1..500, `rev`, `created_by`, timestamps); `workspace_doc_item` (adjacency list `parent_id` + sibling `ord >= 1`, one hidden root `parent_id IS NULL`, `title` <= 1000, `body` <= 1M, `attrs` JSONB, item `rev`); `workspace_doc_rev_log` (append-only `(doc_id, rev, op jsonb, actor)`). Deferred trigger `workspace_doc_item_tree` (`:151-224`) verifies cycle-free adjacency and gapless `1..n` `ord`. |
| Description, system repo & ACLs | `0164_workspace_doc_description.sql:8-10`, `0191_system_doc_tenant.sql`, `0192_workspace_doc_acl.sql` | `workspace_doc.description` (<= 1000 chars); reserved `system` tenant with permissive `FOR SELECT` RLS; `workspace_doc_acl` table + `workspace_doc_acl_effect(...)` function (not yet enforced by routes). |
| Human-locked private docs | `0256_workspace_doc_restricted_to_human.sql` | `workspace_doc.restricted_to_human` + restrictive RLS policy `human_lock` on `workspace_doc`, `workspace_doc_item`, and `workspace_doc_rev_log`. `workspace_doc_node` keeps only `tenant_scope`/`operator_scope` so nested-set renumbering never skips hidden rows; listings join `workspace_doc` to hide restricted docs. |

**Key structural facts for this spec:**
1. `0165_workspace_doc_node.sql:78-79` defines `workspace_doc_node_folder_name` as a **non-deferrable** `CREATE UNIQUE INDEX`, whereas `lft`/`rgt` uniqueness and `workspace_doc_node_ns` are `DEFERRABLE INITIALLY DEFERRED`. Two sibling folders swapping names inside one multi-row `UPDATE` therefore need a two-pass rename inside the transaction (§3.3).
2. `0165_workspace_doc_node.sql:58,68` enforces that a `kind = 'doc'` node is a leaf (`rgt = lft + 1`) and cannot be a parent (`parent_kind IN ('root', 'folder')`). Nesting under a document node is impossible until `SPL-7158` (folder-as-document) relaxes or unifies folder/doc nodes.
3. No `namespace` table or `doc_kind` column exists yet on `origin/master` (namespaces are specified in parallel in `namespaces.md`).

### 1.2 Hub store and API: tree mutations, rename, and lock order

Paths below are under `csi-spl-api/src/go/spool-hub-api/`.

| Operation | Store (`internal/store/`) | Hub API (`internal/hub/`) | Lock & transaction behavior |
|---|---|---|---|
| List folder children | `workspace_doc_nodes.go:250-301` (`docNodeSelect`, `DocNodes`) | `wsdoc_nodes.go:33-49` (`GET /v1/workspace/doctree/nodes?parent=`) | Joins `workspace_doc` to drop `0256`-restricted docs. **Orders by `kind DESC, lft NULLS LAST, title`** (`:262`), forcing folders before documents regardless of `lft`. |
| Create folder | `workspace_doc_nodes.go:220-240` (`DocFolderCreate`) | `wsdoc_nodes.go:53-79` (`POST /v1/workspace/doctree/folders`) | `docNodeLockRoot` (`:102-111`, root `FOR UPDATE`), `docNodeParentOf` (`:122-147`), `docNodeAppend` (`:158-176`, single-statement `CASE` shift + `INSERT`). |
| Edit / rename folder | `workspace_doc_node_edit.go:98-116` (`DocFolderEdit`) | `wsdoc_nodes.go:133-161` (`PATCH /v1/workspace/doctree/folders/{folder}`) | Locks root `FOR UPDATE`, updates `name`/`title`/`description`; no `lft`/`rgt` shift. |
| Delete folder | `workspace_doc_node_edit.go:121-168` (`DocFolderDelete`, `docNodeSubtreeDelete`) | `wsdoc_nodes.go:167-188` (`DELETE /v1/workspace/doctree/folders/{folder}?recursive=1`) | Locks root `FOR UPDATE`; refuses non-empty without `recursive=1` (`409 folder_not_empty`); deletes `workspace_doc` rows in subtree, deletes folder nodes in one statement, closes gap in one `UPDATE`. |
| Move / reorder node | `workspace_doc_node_move.go:68-83,90-146` (`docNodeMoveSQL`, `DocNodeMove`, `DocNodeMoveAt`) | `wsdoc_nodes.go:93-128` (`POST /v1/workspace/doctree/nodes/{node}/move`) | Locks root `FOR UPDATE`; takes `parent` + optional `before` or `after` sibling; refuses root, `move_into_own_subtree`, depth > 32, `not_a_sibling`, `name_taken`. Executes one `UPDATE` shifting `lft`/`rgt` and updating `parent_id`/`parent_kind`. |
| Create doc | `workspace_docs.go:308-355` (`DocCreateIn`, `docCreate`) | `wsdoc_tree.go:339-372` (`POST /v1/workspace/doctree`) | Locks root `FOR UPDATE` via `docCreatePlace` (`:359-376`), inserts `workspace_doc` + hidden root `workspace_doc_item` + `workspace_doc_node`, bumps doc `rev` to 1. |
| Rename doc | `workspace_docs_kinds.go:111-118,204-229` (`DocRename`, `wsDocTx.rename`) | `wsdoc_tree.go:376-399` (`PATCH /v1/workspace/doctree/{doc}`) | Locks doc via `wsDocTx.lock` (`workspace_docs.go:157-189`: advisory lock seed 113 + `workspace_doc FOR UPDATE`), updates `title`, bumps `rev` + `workspace_doc_rev_log` `{"kind":"rename","from":...,"to":...}`. **Does NOT lock the tree root today.** |
| Delete doc | `workspace_docs_kinds.go:130-200` (`DocDelete`, `docNodeGapOpen`, `docNodeGap.close`) | `wsdoc_tree.go:403-419` (`DELETE /v1/workspace/doctree/{doc}?rev=`) | Establishes the existing lock order: **root row `FOR UPDATE` first (`:178`), then doc lock (`:143`)**, deletes `workspace_doc` (cascades node), closes gap in one `UPDATE` (`:196-198`). |
| Doc item ops & reads | `workspace_docs_ops.go:16-43,241-250`, `workspace_docs_read.go:82-94`, `wsdoc_hub.go:49-93` | `wsdoc_tree.go:122-152,317-337,436-526,668-777` | `DocItemAdd`, `DocItemMove`, `DocItemDeleteSubtree` run under exclusive doc lock and bump `workspace_doc.rev` + rev log; `DocItemUpdateField` runs under shared advisory lock and bumps item `rev` only. `DocList` (`wsdoc_hub.go:54`) orders by `d.updated_at DESC, d.id`. |

### 1.3 WUI: routes, tree rendering, and document view

Paths below are under `csi-spl-wui/src/`.

| Concern | File and lines | Current behavior |
|---|---|---|
| Entry & redirect | `pages/docs.vue:182,269-280`, `utils/docs-home.mjs:8-11`, `pages/workspace/docs.vue:1-15` | Signed-in `/docs` redirects to `/workspace/docs`, which lazy-loads `WorkspaceDocsLayout.vue`. |
| Layout & first-doc selection | `components/workspace-docs/WorkspaceDocsLayout.vue:17-48,99-114`, `WorkspaceDocsPage.vue:127-139,197-209,272-282` | Desktop renders two panes (`QtoFileTree` left, `WorkspaceDocsPage` right). With no `?doc=` query, `WorkspaceDocsPage.vue:127` picks `docs.value[0]?.id` — the most recently updated document from `GET /v1/workspace/doctree` (`wsdoc_hub.go:54`). On phone (`<= 820 px`), no `?doc=` shows the drill-down `QtoFileTree` (`WorkspaceDocsPage.vue:130`). |
| Explorer tree & drag/drop | `components/workspace-docs/QtoFileTree.vue:275-308,339-399`, `composables/useQtoTreeFolders.ts:53-90,182-194`, `composables/useQtoTreeDrop.ts:95-126`, `composables/useQtoTreeEdits.ts:35-97` | Lazy-loads `/nodes?parent=`, draws `/` root -> folders -> docs -> expanded doc sections. `useQtoTreeDrop.ts:104` only permits dropping a row next to a sibling of the **same kind** (enforcing folders-first). Right-click menus invoke `PATCH`/`DELETE` on folders and docs. |
| Doc view & in-doc TOC | `components/workspace-docs/WorkspaceDocView.vue:31-315,506-562`, `components/workspace-docs/-doctree-export.ts:33-55` | Renders editable doc title (`ws-doc-doctitle`, `:74-86`, `renameDoc` `:540-554`), preamble + sections (`docRows`, `:88-286`), inline title/body edits (`commit` `:506-513`), right-side in-doc contents `<nav id="ws-doc-toc">` (`:289-314`), and Markdown export (`branchToMarkdown`, aligned with `cmd/spool/doctree_export.go:148-156`). |
| Client & mock | `components/workspace-docs/-doctree-api.ts:173-249`, `-doctree-mock.ts:1-120` | Typed REST client + in-memory `sessionStorage`-persisted mock powering CI e2e tests. |

---

## 2. The namespace outline doc

### 2.1 Storage and lifecycle

Per `namespaces.md`, a namespace is a separate, nested tree inside a workspace with a title, description, URL slug, and rules. This spec attaches **one outline document** 1:1 to every namespace:

1. **Schema additions** (one forward-only migration, number claimed at build via `do_rdb_migration_next`; aligns FK naming with `namespaces.md`):
   - On `workspace_doc`:
     - `doc_kind text NOT NULL DEFAULT 'standard' CHECK (doc_kind IN ('standard', 'namespace_outline'))`
     - `namespace_id uuid NULL` — references the namespace table's `(tenant_id, id)` (carrying `tenant_id` per RLS FK rule).
     - `CONSTRAINT workspace_doc_outline_requires_ns CHECK (doc_kind <> 'namespace_outline' OR namespace_id IS NOT NULL)`
     - `CONSTRAINT workspace_doc_outline_not_restricted CHECK (doc_kind <> 'namespace_outline' OR restricted_to_human IS NULL)` — an outline doc can **never** be human-locked (`0256`), because it is the shared entry page for every member with `docs.read` in the namespace.
     - Partial unique index: `CREATE UNIQUE INDEX workspace_doc_one_outline_per_ns ON workspace_doc (tenant_id, namespace_id) WHERE doc_kind = 'namespace_outline';` (at most one outline doc per namespace).
   - On the namespace header table (coordinated with `namespaces.md`):
     - `outline_doc_id uuid NOT NULL` with a deferrable FK `(tenant_id, outline_doc_id) REFERENCES workspace_doc (tenant_id, id)` (and `UNIQUE (tenant_id, outline_doc_id)`), guaranteeing **at least one** outline doc per namespace at commit.
   - **Not a movable child in `workspace_doc_node`**: the outline doc has **no** `kind = 'doc'` leaf row inside its namespace's `workspace_doc_node` subtree. Why:
     - It never lists itself recursively inside its own outline.
     - It cannot be dragged into a subfolder or detached from its namespace.
     - It does not consume 1 of the namespace/workspace document cap.
     - It still uses `workspace_doc`, `workspace_doc_item`, and `workspace_doc_rev_log` unchanged, so Qto's editor, grid view, revision log, search, and export work natively.
   - **Immutability trigger**: `BEFORE UPDATE OF doc_kind, namespace_id ON workspace_doc` refuses changing `doc_kind` after creation or moving an outline doc to another namespace (`check_violation`).

2. **Lifecycle invariants**:
   - **Create**: `NamespaceCreate` inserts the namespace header, its tree root in `workspace_doc_node`, and its outline `workspace_doc` (plus hidden root `workspace_doc_item` at `rev = 1`, whose `body` is seeded from the namespace's `description`) in **one transaction**.
   - **Delete protection**: `DELETE /v1/workspace/doctree/{doc}` refuses a `doc_kind = 'namespace_outline'` document with **`409 outline_doc_protected`** ("cannot delete a namespace outline while its namespace exists"). Only deleting the namespace itself removes its outline doc, in the same transaction as the namespace subtree delete.
   - **Lock protection**: `PUT /v1/workspace/doctree/{doc}/lock` refuses `restricted = true` on an outline doc with **`422 outline_doc_cannot_be_locked`**.
   - **Human-locked regular docs (`0256`)**: a regular doc with `restricted_to_human IS NOT NULL` is **never** written into the shared outline doc (which would leak its existence and title to other workspace members). Tree -> outline skips it, and outline -> tree preserves its `workspace_doc_node` position untouched (§3.3).

### 2.2 Qto item model and Markdown shape

Because Qto documents are already ordered trees of `workspace_doc_item` rows (`0157`), the outline doc maps **1:1** between its Qto items and the namespace's visible `workspace_doc_node` tree:

| Outline element | Qto DB storage (`workspace_doc_item`) | Exported / editable Markdown shape |
|---|---|---|
| Document title | `workspace_doc.title` (defaults to `<Namespace Title> — Outline`; see Q7) | `# <Outline Title>` |
| Preamble (optional intro) | Hidden root item (`parent_id IS NULL`), `body` | Free-form Markdown prose before the first `##` heading. Ignored by tree sync. |
| Top-level folder or doc (tree depth 1) | Child of hidden root (`depth = 1`), `ord` = sibling rank | `## [Title](<target-link>)` |
| Nested folder or doc (tree depth `d`, `2 <= d <= 5`) | Child of parent's outline item (`depth = d`), `ord` = sibling rank | `${'#'.repeat(d + 1)} [Title](<target-link>)` (`###` .. `######`) |
| Deep node (`d >= 6`, up to `0165`'s cap of 32) | Child of parent's outline item (`depth = d`); Qto item tree has no 6-level cap | In Markdown view/export: indented bullet list items under the enclosing `######` heading (`  ` per level past depth 5: `- [Title](<target-link>)`), parsed back at exact depth `5 + indent_level`. |
| Target pointer (authoritative identity) | `attrs`: `{"target_node_id": "<uuid>", "target_kind": "folder"\|"doc", "target_doc_id": "<uuid or empty>"}` (validated by `docAttrsCheck` extension in `workspace_docs_kinds.go:70`) | Canonical link target in Markdown: `qto:doc/<doc_id>` for a document (or folder-with-doc once `SPL-7158` lands) and `qto:node/<node_id>` for a plain folder (pre-`SPL-7158`). WUI renderer resolves both to clickable `/workspace/docs?ns=<namespace_slug>&doc=<doc_id>` (or `&node=<node_id>`). |
| Heading title | `workspace_doc_item.title` = live `workspace_doc.title` (for docs) or `workspace_doc_node.title` if non-empty else `workspace_doc_node.name` (for folders) | Link label inside `[Title](...)`, with Markdown link brackets escaped (`\[`, `\]`) on serialize and unescaped on parse. |
| Heading body (optional summary) | `workspace_doc_item.body` | Paragraph lines under the heading before the next heading (Q4 decides independent outline notes vs synced `description`). |

**Interaction with `SPL-7158` (folder-as-document):**
- Before `SPL-7158` lands, folders have `doc_id IS NULL`, so folder headings carry `target_kind = "folder"`, `target_node_id = <node_id>`, `target_doc_id = ""`, and link as `qto:node/<node_id>`.
- Once `SPL-7158` lands and every folder has an attached `doc_id`, folder headings carry BOTH `target_node_id` and `target_doc_id` and link as `qto:doc/<doc_id>`. Every heading and subheading then points directly to an actual `workspace_doc` (**R4**), with zero schema migration required in the outline engine.

**Example outline Markdown** (for a namespace with slug `<namespace_slug>`):

```markdown
# Engineering Handbook — Outline

Welcome to the engineering handbook. Reorder or nest headings below to reorganize the namespace.

## [Getting Started](qto:doc/11111111-1111-4111-8111-111111111111)

Onboarding checklist and local setup.

## [Architecture](qto:node/22222222-2222-4222-8222-222222222222)

### [Service Map](qto:doc/33333333-3333-4333-8333-333333333333)

### [Data Model](qto:doc/44444444-4444-4444-8444-444444444444)

## [Runbooks](qto:node/55555555-5555-4555-8555-555555555555)

### [Incident Response](qto:doc/66666666-6666-4666-8666-666666666666)
```

**Why `qto:doc/<uuid>` / `qto:node/<uuid>` instead of title-based paths?**
- Titles and folder paths change constantly; UUIDs never change on rename or move (matching Spec 138's stable-ID rule in `-doc-anchor.ts:1-8`).
- When a user renames `[Service Map](qto:doc/3333...)` to `[System Topology](qto:doc/3333...)` and moves it under `Runbooks`, the diff engine recognizes `3333...` unambiguously as a **move + rename**, never a delete + recreate.
- On WUI display, `WorkspaceDocView.vue` renders each outline heading cleanly as its title text with a clickable target link/open action (never exposing raw `qto:doc/...` syntax in the visual outline editor); raw Markdown edit mode and export expose the full Markdown with `qto:` links (rewritten to relative `.md` links or wiki links during export, §5).

---

## 3. Two-way sync: tree <-> outline

### 3.1 Canonical lock order (deadlock freedom)

Two-way sync touches both `workspace_doc_node` and one or more `workspace_doc` rows. To prevent AB-BA deadlocks across concurrent tree mutations, doc renames, and outline reshapes, **every** write transaction that touches a namespace's tree or outline MUST acquire locks in this strict global order (extending `DocDelete`'s existing order in `workspace_docs_kinds.go:139-145`):

1. **Namespace tree root lock**: `SELECT id FROM workspace_doc_node WHERE tenant_id = $1 AND namespace_id = $2 AND kind = 'root' FOR UPDATE`.
2. **Outline doc lock**: `wsDocTx.lock` on `outline_doc_id` (exclusive `pg_advisory_xact_lock(hashtextextended(outline_doc_id, 113))` + `SELECT rev FROM workspace_doc WHERE id = $1 FOR UPDATE`).
3. **Target doc locks (only when mutating target `workspace_doc` rows)**: `wsDocTx.lock` on each affected `doc_id` in ascending lexicographic UUID order (`ORDER BY id ASC`).

**Special case — `DocRename` (`workspace_docs_kinds.go:111-118`):**
Today `DocRename` only locks the target doc. When a doc belongs to a namespace with an outline:
1. Read `(namespace_id, outline_doc_id)` without locking.
2. Acquire locks in canonical order: `(1) namespace root -> (2) outline doc -> (3) target doc`.
3. Re-verify `doc.namespace_id` under the lock (if the doc was concurrently moved to another namespace between step 1 and step 2, roll back to a savepoint / retry once with the new namespace).
4. Update `workspace_doc.title`, bump target doc `rev`, update the matching outline `workspace_doc_item.title`, and bump outline doc `rev` — all in one transaction.

Because **every** structural tree write and **every** doc/folder rename bumps `outline_doc.rev` inside the same transaction, `outline_doc.rev` serves as the **single monotonic version of the namespace tree**.

### 3.2 Direction A: Tree -> Outline (automatic, same transaction)

Every existing tree/doc mutation keeps the outline doc in lockstep inside the same PostgreSQL transaction (helper `syncOutlineFromTree` in `internal/store/namespace_outline_sync.go`):

| Tree / Doc operation | Sync action on the outline doc (same tx) | Rev-log op on outline doc |
|---|---|---|
| `DocCreateIn` (non-restricted doc) | Insert outline `workspace_doc_item` under parent's outline item (or outline root if parent is namespace root) at matching sibling `ord`; `title = doc.title`, `attrs = {target_node_id, target_doc_id, target_kind: "doc"}`. | `{"kind": "tree_sync", "trigger": "doc_create", "node_id": ..., "doc_id": ...}` |
| `DocFolderCreate` | Insert outline item under parent's outline item at matching `ord`; `title = folder.title \|\| folder.name`, `attrs = {target_node_id, target_kind: "folder", folder_name: folder.name}`. | `{"kind": "tree_sync", "trigger": "folder_create", "node_id": ...}` |
| `DocRename` (**R2**, `421148b3`) | Update matching outline item's `title` (and bump its item `rev`) + bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "doc_rename", "doc_id": ..., "from": old, "to": new}` |
| `DocFolderEdit` | Update matching outline item's `title` (to new `title` if non-empty, else `name`) and `attrs.folder_name`; bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "folder_edit", "node_id": ..., "from": old, "to": new}` |
| `DocNodeMove` / `DocNodeMoveAt` | Move matching outline item (with its entire subtree) via `wsDocTx.move` to the new parent outline item and `ord` corresponding to its `lft` rank among visible siblings; bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "node_move", "node_id": ..., "to_parent": ..., "to_ord": ...}` |
| `DocDelete` / `DocFolderDelete` | Delete matching outline item (and its subtree for recursive folder delete) via `wsDocTx.deleteSubtree`; bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "node_delete", "node_id": ..., "removed": k}` |
| `DocCreateRestricted` / `DocLock(on=true)` (`0256`) | Restricted docs are excluded from the shared outline: `DocCreateRestricted` skips outline insertion; locking an existing doc removes its outline item (preserving the node in `workspace_doc_node`); unlocking re-inserts its outline item at its current tree slot. | `{"kind": "tree_sync", "trigger": "doc_lock_change", "doc_id": ...}` |

**Sibling ordering rule (folders-first vs unified order):**
Today `docNodeSelect` (`workspace_doc_nodes.go:262`) sorts `ORDER BY kind DESC, lft` (folders first, then docs). To make `tree -> outline -> tree = identity` hold cleanly for every user-authored outline, **recommended behavior (Q3 Option A)** is that inside an outline-backed namespace, `DocNodes` sorts siblings purely by **`ORDER BY lft`** (unified order: folders and docs appear in the exact order written in the outline, and `useQtoTreeDrop.ts` permits dropping docs and folders in arbitrary sibling order). If Q3 picks Option B (folders always first), `outline -> tree` must refuse any outline that places a doc above a sibling folder (`422 outline_folder_order`).

### 3.3 Direction B: Outline -> Tree (the outline drives the tree, **R4**)

Two editing surfaces feed **one** server-side reshape engine (`ApplyNamespaceOutline` in `internal/store/namespace_outline_sync.go`):

1. **Interactive Qto outline ops** (existing routes on `outline_doc_id` when `doc_kind = 'namespace_outline'`):
   - **Move / reorder / indent / outdent an outline item** (`POST /v1/workspace/doctree/{outline}/items/{item}/move` — triggered by drag-and-drop in `QtoFileTree.vue` or the section menu in `WorkspaceDocView.vue`): executes the matching `workspace_doc_node` move in the same transaction (refusing moves under a plain leaf doc pre-`SPL-7158` with `422 outline_parent_is_doc`, or depth > 32 with `409 depth`, or sibling folder name clash with `409 name_taken`).
   - **Edit an outline item's title** (`PATCH /v1/workspace/doctree/{outline}/items/{item}` with `field = "title"`): atomically renames the target `workspace_doc.title` (or `workspace_doc_node.name`/`title` for a folder) in the same transaction.
   - **Add a heading via outline editor** (`POST /v1/workspace/doctree/{outline}/items` with `attrs.create_kind = "doc" | "folder"`): atomically creates the new doc (or folder) in `workspace_doc_node` at the chosen parent/position AND inserts the bound outline item in one transaction. Adding a bare unlinked heading without `target_node_id` or `create_kind` is refused (`422 outline_heading_unlinked`).
   - **Delete an outline item** (`DELETE /v1/workspace/doctree/{outline}/items/{item}`): governed by the removal safety rule below (§3.3.2 & Q1).
   - **Edit preamble or item body** (`PATCH .../items/{item}` with `field = "body"`): updates outline prose (and syncs `description` if Q4 picks B); no tree restructure.

2. **Whole-outline Markdown apply** (`PUT /v1/workspace/doctree/{outline}/outline-markdown`, body `{rev, markdown, removed_policy?, confirm_removed_ids?, dry_run?}`):
   - Used by the WUI's "Edit outline as Markdown" mode, `spool doctree`, and batch restructuring.
   - Supports `dry_run: true` so the WUI can preview the exact diff (`moves`, `renames`, `removed`, `violations`) before committing.

#### 3.3.1 Parse pipeline (Markdown -> candidate tree)

1. **Fence-aware CommonMark scan**: reuse the stateful code-fence tracker from Spec 137 T015 (`Fences`, tracking backtick/tilde run length >= 3) so `# ` lines inside fenced code blocks are never treated as headings.
2. **Header & preamble**: optional leading `# <Outline Title>` line (if present, updates outline doc title); everything between line 1 (or `#` line) and the first `##`..`######` heading becomes the outline preamble (`root.body`).
3. **Heading extraction**: every ATX heading `^(#{2,6})\s+(.+?)\s*#*$` outside a fence yields `(line_no, depth = len(hashes) - 1, label, target_kind, target_id)`. Indented bullet items `- [Title](qto:...)` immediately under a `######` heading parse as `depth = 5 + indent_level` (for deep trees > 5 levels).
4. **Link parse**: heading text MUST match `^\[((?:\\.|[^\]])+)\]\((qto:(doc|node)/([0-9a-fA-F-]{36}))\)$` (also accepting canonical WUI URLs `/workspace/docs?ns=<slug>&doc=<uuid>` or `&node=<uuid>` normalized to the same `(target_kind, target_id)`). Trailing text outside the link is refused (`422 outline_heading_malformed`).
5. **Body association**: non-heading lines after a heading until the next heading become that outline item's `body`.

#### 3.3.2 Validation and conflict rules (what is refused)

Validation runs **after acquiring the namespace root lock and verifying `rev`**, before writing any row. Every structural refusal returns HTTP `422` (or `409` / `412`) with a machine-readable violations array `{error, detail, violations: [{line, item_id, node_id, code, message}]}` so the editor highlights the exact offending line(s):

| Condition | HTTP & code | Behavior |
|---|---|---|
| Concurrent edit (tree or outline changed since caller read `rev`) | `412 stale_rev` (+ `current_rev`, `changes_since`) | Nothing written. WUI preserves the user's unsaved draft and shows the reload / compare banner. |
| Heading with no link, broken link syntax, or unlinked Qto item | `422 outline_heading_unlinked` | Refused; names `line` and heading text (unless Q2 chooses auto-create on explicit opt-in). |
| Link points to a non-existent UUID, another workspace, or another namespace | `422 outline_target_not_found` | Refused; cross-workspace/cross-namespace pointers never leak existence (same error for absent and foreign). |
| Link points to the outline doc itself | `422 outline_self_reference` | Refused. |
| Same `target_node_id` / `target_doc_id` appears more than once | `422 outline_duplicate_target` | Refused; reports every duplicate `line`. |
| Heading level jumps by > 1 (e.g. `##` directly to `####`, or first heading is `###`) | `422 outline_level_skip` | Refused; reports offending `line` and expected max level. |
| Child heading nested under a plain leaf document (pre-`SPL-7158`) | `422 outline_parent_is_doc` | Refused because `0165` enforces `workspace_doc_node_leaf` (`rgt = lft + 1`) and `parent_kind IN ('root', 'folder')`. Automatically lifted when `SPL-7158` attaches docs to folders. |
| Visible doc or folder in the namespace is omitted from the submitted outline | `422 outline_missing_nodes` (+ `missing: [{node_id, doc_id, kind, title}]`) | **Refused by default** so an accidental cut/delete in Markdown can never silently destroy documents. Only proceeds when resubmitted with an explicit `removed_policy` (`"unfiled"` or `"delete"`, per Q1) and `confirm_removed_ids` matching the exact omitted set. |
| Two sibling folders under the same new parent have the same case-insensitive `name` | `409 name_taken` | Refused; names both conflicting `line`s and the duplicate folder name. |
| Resulting depth > 32 levels under namespace root | `409 depth` | Refused; matches `0165_workspace_doc_node.sql:208`. |
| Title length > 500 (doc) or folder name > 255 / empty | `422 outline_title_invalid` | Refused; names `line` and limit. |
| Caller lacks `docs.write` | `403 forbidden` | Refused before parsing. |

#### 3.3.3 Diff to atomic tree operations (single transaction)

Once validation passes inside the locked transaction (`namespace root -> outline doc -> affected target docs in id ASC order`):

1. **Handle confirmed removals** (only if `confirm_removed_ids` matched):
   - Under `removed_policy = "unfiled"` (recommended Q1 Option A): attach omitted nodes under the namespace's reserved `Unfiled` folder (created lazily if absent, appended at the end of the outline) so zero doc content is lost and undo is 100% lossless.
   - Under `removed_policy = "delete"`: delete omitted docs/subtrees (`workspace_doc` + `workspace_doc_node`).
2. **Preserve hidden `0256`-restricted docs**: any `workspace_doc_node` row whose `doc_id` is `restricted_to_human IS NOT NULL` is invisible to the outline. Retain each such node under its existing surviving parent (or namespace root if its parent folder was deleted/unfiled) at the end of that parent's children during DFS numbering so `workspace_doc_node_ns` sees a complete, gap-free `1..2n` tree and no private doc is ever lost or exposed.
3. **Two-pass folder name-swap guard**: because `workspace_doc_node_folder_name` (`0165:78-79`) is a **non-deferrable** unique index, if any folder moves into a parent or renames to a name currently occupied by another folder that is simultaneously moving/renaming away in the same batch, execute a preliminary `UPDATE` setting temporary unique sentinel names (`'__tmp_' || id::text`) on those colliding folders first, then apply the final names in step 4.
4. **Single-statement DFS nested-set rebuild**:
   - Perform a preorder DFS over the target tree in Go (`O(|T|)`), assigning exact final `(lft, rgt, parent_id, parent_kind)` to every node (including the namespace root `(1, 2n)`). Every leaf has `rgt = lft + 1`; every folder has `lft < rgt` and odd width.
   - Execute **ONE** bulk `UPDATE workspace_doc_node` joining `unnest($id[], $lft[], $rgt[], $parent_id[], $parent_kind[], $name[], $title[])` for all changed rows.
   - Immediate `CHECK` constraints (`workspace_doc_node_bounds`, `_leaf`, `_root_lft`) pass on every row; deferred `workspace_doc_node_lft_once`, `_rgt_once`, and `workspace_doc_node_ns` verify the entire nested set at `COMMIT`.
   - Complexity: `O(|T|)` in one SQL statement instead of `O(M * |T|)` for `M` sequential moves.
5. **Apply target doc title renames**: for each doc whose heading title changed, update `workspace_doc.title`, bump its `workspace_doc.rev`, and insert `workspace_doc_rev_log` `{"kind": "rename", "from": old, "to": new, "via": "namespace_outline", "outline_doc": outline_id, "outline_rev": next_rev}` (locks already held in `id ASC` order).
6. **Rewrite outline `workspace_doc_item` rows**:
   - Reuse existing `workspace_doc_item.id` matched by `attrs->>'target_node_id'` so `#ws-doc-<item_id>` permalinks inside the outline doc remain stable across reshapes.
   - Under `SET CONSTRAINTS workspace_doc_item_sibling_ord DEFERRED`, update `(parent_id, ord, title, body, attrs)` for moved/edited items, insert items for any newly created/unfiled entries, and delete items for confirmed removed entries.
7. **Record invertible revision & commit**:
   - Bump `outline_doc.rev` and append one `workspace_doc_rev_log` row:
     ```json
     {
       "kind": "outline_reshape",
       "moves": [{"node_id": "...", "from_parent": "...", "from_ord": 2, "to_parent": "...", "to_ord": 1}],
       "renames": [{"node_id": "...", "doc_id": "...", "from": "Old", "to": "New"}],
       "removed_policy": "none",
       "removed": [],
       "before_tree": [{"node_id": "...", "parent_id": "...", "ord": 1, "kind": "doc", "doc_id": "...", "title": "..."}],
       "after_tree":  [{"node_id": "...", "parent_id": "...", "ord": 1, "kind": "doc", "doc_id": "...", "title": "..."}]
     }
     ```
   - `COMMIT` runs `workspace_doc_node_ns` and `workspace_doc_item_tree`. Any failure rolls back the entire reshape atomically.

#### 3.3.4 Undo (revision-based)

- Endpoint: `POST /v1/workspace/doctree/{outline}/undo` with `{rev, target_rev?}` (defaults to undoing the latest `outline_reshape` rev).
- Reads `before_tree` and `renames` from `workspace_doc_rev_log` for the target rev under the same canonical lock order (`namespace root -> outline doc -> affected target docs`).
- Verifies `rev == outline_doc.rev` (returns `412 stale_rev` if another change intervened, unless `target_rev` is explicitly supplied for a point-in-time restore of surviving nodes).
- Applies `before_tree` through the exact same atomic single-`UPDATE` DFS engine, restores prior titles, bumps `outline_doc.rev` to `rev + 1`, and appends a new `{"kind": "outline_undo", "undone_rev": r, ...}` row to `workspace_doc_rev_log` (preserving the append-only rev log invariant of `0157:15`).
- **Boundary on hard deletes**: if `removed_policy = "delete"` permanently deleted a `workspace_doc` row (which cascades its items and rev log per `0157:65,80`), undo cannot resurrect deleted document content and answers `409 undo_contains_hard_delete` unless Q1 adopts soft-removal (`Unfiled` / `Trash`), under which undo is 100% lossless.

#### 3.3.5 How the WUI editor displays refusals and reshapes

- **Visual outline mode** (`WorkspaceDocView.vue` when `doc.doc_kind === 'namespace_outline'`):
  - Displays a subtle header badge (`t('ws_doctree.outline.badge')`) and an **Undo last restructure** button whenever the latest rev-log entry is `outline_reshape`.
  - Each heading shows its live title, a clickable "Open document" link (`data-test="ws-outline-open-target"`), and standard Qto grip-menu / drag-and-drop controls (`up`, `down`, `indent`, `outdent`, `rename`).
  - A structural refusal (e.g., indenting under a plain leaf doc pre-`SPL-7158`, or folder name clash) reverts the local optimistic row and shows an inline error message anchored to that heading (`role="alert"`, `data-test="ws-outline-item-error"`).
- **Edit as Markdown mode** (toggle in the outline doc bar, `data-test="ws-outline-md-edit"`):
  - Opens a full-outline Markdown editor with a **Preview changes** (`dry_run: true`) summary strip ("2 moves, 1 rename, 0 missing") before **Apply structure**.
  - Any `422` violation highlights the exact line numbers in the gutter and lists each violation with a jump-to-line click (`data-test="ws-outline-violation"`).
  - A `422 outline_missing_nodes` refusal opens a confirmation dialog listing every omitted doc/folder by title, offering **Keep them (cancel)** or the confirmed policy from Q1.
  - A `412 stale_rev` refusal keeps the user's edited Markdown intact in memory and offers **Reload latest** or **Copy my draft**.

---

## 4. Opening a namespace shows the outline doc first (WUI routes, **R3**)

Today `WorkspaceDocsPage.vue:127` defaults an unspecified `?doc=` to `docs.value[0]?.id` (the most recently updated doc from `wsdoc_hub.go:54`), and on phone (`<= 820 px`, `:130`) shows the folder list instead of a doc.

Under **R3** (`65ffdbb6`), opening or clicking a namespace **ALWAYS** opens its outline doc first:

1. **Canonical WUI routes** (coordinating slug format with `namespaces.md`):
   - `/workspace/docs/ns/<namespace_slug>` (and query equivalent `/workspace/docs?ns=<namespace_slug>`): resolves the namespace metadata (`GET /v1/workspace/doctree/namespaces/<slug>` returning `{id, slug, title, root_node_id, outline_doc_id}`) and opens **`outline_doc_id`** immediately in `WorkspaceDocView.vue`, regardless of which doc in the namespace was edited most recently.
   - `/workspace/docs/ns/<namespace_slug>?doc=<doc_id>[#ws-doc-<item_id>]` (and legacy `/workspace/docs?doc=<doc_id>`): deep link to a specific document (or section anchor); opens that doc directly and reveals its namespace + parent folders in `QtoFileTree.vue`.
   - `/workspace/docs` (no namespace specified): opens the workspace's default/first namespace's outline doc (or falls back to existing flat/root behavior for workspaces not yet migrated to namespaces).
2. **Explorer tree (`QtoFileTree.vue`)**:
   - Clicking a namespace header row expands the namespace AND opens `namespace.outline_doc_id` in the right pane (`openFromTree`).
   - Inside an expanded namespace, the outline doc is **pinned as the first child row** directly under the namespace header (`data-test="qto-outline-row"`, `book-open` icon, non-draggable, context menu limited to **Open**, **Edit Markdown**, **Copy link**, **Open in new tab**, **Export Markdown** — never **Delete** or **Move**).
   - Folders and regular documents appear below the outline row in the exact `lft` order driven by the outline.
3. **Mobile (`<= 820 px`)**:
   - Tapping a namespace in the namespace list opens its **outline doc directly** (honoring **R3** on phone too, not dropping the user into an unguided folder list).
   - From the outline doc on a phone, tapping any heading's target link opens that doc, and a header **Tree / Folders** button opens the namespace's drill-down explorer.
4. **Initial-chunk budget**:
   - All new outline UI components (Markdown reshape editor, diff preview, undo dialog) are lazy-loaded via `defineAsyncComponent` inside `WorkspaceDocsLayout.vue` / `WorkspaceDocView.vue`, keeping `pages/workspace/docs.vue`'s entry chunk delta <= 0 B (Spec 113 §9g).

---

## 5. Export and publish

### 5.1 Wiki (Confluence) export / publish

> **Fleet standing rule (`28-wiki-designated-team-branch.md`)**: every wiki publish MUST create, update, and move pages **exclusively** under the owner's configured `<designated_team_branch>` inside `<wiki_space>` (read from box-local configuration; never hard-coded in this public repo, never at the space root, never moved outside `<designated_team_branch>`).

How a namespace and its outline doc map to the wiki:

1. **Namespace -> Parent wiki page**: the namespace maps to one parent page under `<designated_team_branch>`, titled `<Namespace Title>`.
2. **Outline doc -> Parent page body & child-tree driver** (Q6 confirms parent body vs first child page):
   - Recommended (Q6 Option A): the outline doc's preamble + rendered outline list becomes the body of the namespace's parent wiki page, with every `qto:doc/<id>` / `qto:node/<id>` link rewritten to the corresponding Confluence page link (`<ac:link>` / page ID).
   - **Hierarchy and sibling order**: every heading in the outline creates/updates a wiki page whose Confluence `ancestors` point to its parent heading's wiki page (depth 1 -> namespace parent page; depth `k` -> depth `k-1` page) and whose Confluence sibling `position` matches the heading's `ord` in the outline.
   - **Title sync**: renaming a doc in Qto (or in the outline) updates the wiki page's title on the next publish, preserving its wiki page ID and incoming links.
   - **Reshape sync**: reordering or re-nesting headings in the outline updates `ancestors` and sibling `position` on the wiki pages (strictly guarded: any target ancestor outside `<designated_team_branch>` is refused before calling the wiki API).
   - **ID pinning**: the mapping `(tenant_id, namespace_id, node_id, doc_id) <-> wiki_page_id` lives in per-workspace / box-local publish metadata (never committed to public git), so re-publishing updates pages in place instead of duplicating them.
   - **Restricted docs (`0256`)**: never exported or published to any wiki.

### 5.2 Git / Markdown export (`publish.md` and `do_spl_doctree_export_md`)

- Exporting a namespace to a repository directory writes the outline doc as `<namespace-dir>/README.md` (preserving GitHub folder-page rendering per [spec.md](spec.md) §10.5), rewriting `qto:doc/<id>` links to repo-relative `.md` paths (e.g. `## [Service Map](architecture/service-map.md)`).
- Every public-repo publish passes through `repodocs.Gate` (`publish.md` §2.4) over the whole rendered text before touching git.

---

## 6. Verification, build-row plan, and open questions

### 6.1 Required tests (every gate carries a red control)

| Layer | Test file | Mandatory coverage |
|---|---|---|
| **Store (real PostgreSQL, `PRE_PUSH_TIER=full`)** | `csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_test.go` | (1) **Round-trip property test**: `tree -> outline -> tree = identity` across randomized trees (folders, docs, depth 1..8, mixed sibling order), verifying identical `(parent_id, lft, rgt, title)` and `workspace_doc_node_ns` pass. (2) **Tree -> outline sync**: create doc/folder, `DocRename` (**R2**), `DocFolderEdit`, `DocNodeMoveAt`, `DocDelete`, `DocFolderDelete` all update the outline doc in the same tx. (3) **Outline -> tree reshape**: reorder, cross-folder move, subtree re-nest, multi-doc rename, simultaneous sibling folder name-swap (non-deferrable `workspace_doc_node_folder_name` index), single-tx rollback on mid-batch failure. (4) **Refusals & races**: unlinked heading (`422`), dangling/foreign-tenant target (`422`), duplicate target (`422`), level skip (`422`), nest under leaf doc (`422`), missing docs without confirmation (`422`), delete outline doc (`409`), lock outline doc (`422`), concurrent outline vs tree-move goroutines (`412 stale_rev`, 0 deadlocks). (5) **Privacy / RLS**: `0256` restricted doc omitted from outline and untouched by another user's reshape; cross-tenant blindness. (6) **Undo**: `outline_reshape` -> `outline_undo` restores prior structure and titles with `rev + 1`. (7) **Red controls**: planted bugs (skipping outline update on `DocRename`; skipping folder name-swap two-pass) fail the suite. |
| **Hub API** | `csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline_test.go` | `PUT /v1/workspace/doctree/{outline}/outline-markdown` (`dry_run` + commit), `POST .../undo`, `DELETE /{outline}` -> `409 outline_doc_protected`, `PUT /{outline}/lock` -> `422`, RBAC (`docs.read` cannot reshape `403`; `docs.write` can), structured `422` violations payload (`line`, `code`, `item_id`), `412 stale_rev`, namespace open response carrying `outline_doc_id`. |
| **WUI unit** | `csi-spl-wui/tests/unit/namespace-outline.test.mjs` | Outline link formatting/parsing (`qto:doc/` and `qto:node/`), diff preview counter, line-error mapping, i18n parity + no-raw-text + font/focus gates for new `ws_doctree.outline.*` keys. |
| **WUI E2E (Chrome on generated mock bundle)** | `csi-spl-wui/tests/e2e/namespace-outline.test.mjs` | Desktop (1280 px) and phone (390 px): (1) Opening/clicking a namespace shows its outline doc FIRST (**R3**), even when another doc has a newer `updated_at`. (2) Renaming a doc updates the outline heading immediately (**R2**). (3) Dragging/reordering/indenting/renaming in the outline reshapes `QtoFileTree` and persists across reload (**R4**). (4) Markdown edit mode shows preview summary, highlights inline `422` line errors without mutating the tree, and prompts on omitted docs. (5) Undo restores the prior tree. (6) Outline row is pinned first with no Delete menu item. |

### 6.2 Build-row table (disjoint file sets)

Each row owns a disjoint set of files so independent lanes can build in parallel once dependencies land.

| Row | Status | Area | Depends on | Target file set (disjoint) | Gate |
|---|---|---|---|---|---|
| **NO-01** | Planned | `rdb` | `namespaces.md` schema row | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_doc_namespace_outline.sql` | Migration parses on PG 16; RLS + `one_outline_per_ns` + `not_restricted` + immutability trigger tests green (`PRE_PUSH_TIER=full`). |
| **NO-02** | Planned | `api/store` | NO-01 | `csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_sync.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_parse.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_test.go` | All Postgres store tests incl. `tree -> outline -> tree = identity`, name-swap, concurrency, `0256` privacy, undo, and red controls green. |
| **NO-03** | Planned | `api/store` (hooks) | NO-02 | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_docs.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_docs_kinds.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_nodes.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_node_edit.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_node_move.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/wsdoc_hub.go` | Wire canonical lock order + `syncOutlineFromTree` hooks into existing doc/folder ops; existing `workspace_doc*` tests + NO-02 tests green on Postgres. |
| **NO-04** | Planned | `api/hub` | NO-03 | `csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go` (route registration + outline-delete/lock guards) | Hub API tests for `outline-markdown`, `undo`, `409`/`422`/`412`, and RBAC green; OpenAPI schema updated if exposed. |
| **NO-05** | Planned | `wui/data` | NO-04 | `csi-spl-wui/src/components/workspace-docs/-namespace-outline.ts`<br>`csi-spl-wui/src/components/workspace-docs/-doctree-api.ts`<br>`csi-spl-wui/src/components/workspace-docs/-doctree-mock.ts`<br>`csi-spl-wui/tests/unit/namespace-outline.test.mjs` | Client + mock parity for outline routes + unit tests green; `pnpm run typecheck` green. |
| **NO-06** | Planned | `wui/ui` | NO-05 | `csi-spl-wui/src/components/workspace-docs/NamespaceOutlineEditor.vue`<br>`csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue`<br>`csi-spl-wui/src/components/workspace-docs/WorkspaceDocView.vue`<br>`csi-spl-wui/src/components/workspace-docs/QtoFileTree.vue`<br>`csi-spl-wui/i18n/locales/*.json`<br>`csi-spl-wui/tests/e2e/namespace-outline.test.mjs` | Chrome e2e on mock bundle (1280 px + 390 px) green; i18n parity/untranslated/raw-text gates + `do_spl_lang_review_gct` green; initial-chunk budget held. |
| **NO-07** | Planned | `orc/export` | NO-04 | `csi-spl-orc/src/bash/run/spl-namespace-wiki-publish.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-namespace-wiki-publish.tst.sh`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/doctree_export.go` | Dry-run + fake wiki API test proves parent body, child hierarchy/position order, and `<designated_team_branch>` refusal guard (red control). |

### 6.3 Open questions for the owner

*(Resolved prior to draft — **Q0 Name**: decided by owner `HUM-10` in poll `5b2dc31d` = A, msgs `821448df` & `4d8a7cf5`: **outline** / **outline doc** / **namespace outline doc**.)*

1. **Q1 — Removing a heading from the outline doc**: When an author deletes a heading from the outline (in Qto view or Markdown edit) and confirms the prompt, what should happen to the underlying doc or folder?
   - **A (Recommended)**: Move the removed doc/folder to a namespace **Unfiled** (or **Archive**) folder — zero data loss and 100% lossless undo.
   - **B**: Permanently delete the underlying doc/folder (after explicit confirmation listing every affected doc; not recoverable by outline undo).
   - **C**: Always refuse removal from the outline (docs/folders may only be deleted from the tree context menu).

2. **Q2 — Typing a brand-new unlinked heading in the outline**: When an author writes a new heading with no `qto:` target link (e.g., `## New Topic`):
   - **A (Recommended for raw Markdown; explicit "+ New doc / + New folder" button in visual editor)**: Refuse bare unlinked headings on raw Markdown save (`422 outline_heading_unlinked`) so typos never spawn stray empty docs; create new docs/folders via explicit add actions (or an explicit "Create missing docs" confirmation).
   - **B**: Automatically create a new empty doc (or folder if it has subheadings) for every unlinked heading on save and bind the heading to it.

3. **Q3 — Sibling order: unified outline order vs folders-first**: Today `QtoFileTree` and `docNodeSelect` (`workspace_doc_nodes.go:262`) list folders above documents. Inside an outline-backed namespace:
   - **A (Recommended)**: Pure `ORDER BY lft` — docs and folders interleave in the exact order written in the outline, so `tree -> outline -> tree = identity` holds for every tree.
   - **B**: Keep folders always above docs; refuse (or auto-sort) any outline that places a doc before a sibling folder.

4. **Q4 — Paragraph text under an outline heading (`body`)**: Each outline item has a `body` below its heading. Should it:
   - **A**: Hold author-written outline notes/summaries independent of the target doc's `description`?
   - **B (Recommended)**: Two-way sync with the target doc's / folder's `description` (`0164` / `0165`) so there is one summary and no drift?

5. **Q5 — Nesting a heading under a document (before `SPL-7158` folder-as-document lands)**: Today `0165` forbids child nodes under a `kind = 'doc'` leaf (`workspace_doc_node_leaf`). Until `SPL-7158` lands:
   - **A (Recommended)**: Refuse nesting a heading under a plain doc heading (`422 outline_parent_is_doc`, telling the user to nest under a folder), and lift this restriction automatically once `SPL-7158` makes folders documents.
   - **B**: Wait to ship outline-driven re-nesting until `SPL-7158` lands so every node can take children from day one.

6. **Q6 — Wiki export placement of the outline doc**: When publishing a namespace to the wiki (exclusively under `<designated_team_branch>`):
   - **A (Recommended)**: The outline doc becomes the body of the namespace's parent wiki page, with all depth-1 headings as ordered child pages directly beneath it (matching **R3**: opening the namespace shows the outline first).
   - **B**: The outline doc becomes the first child page named "Outline" under the namespace's parent page.

7. **Q7 — Outline doc title vs namespace title**: When a namespace is renamed (or its outline doc is renamed):
   - **A (Recommended)**: Keep the outline doc title synced to `<Namespace Title>` (or `<Namespace Title> — Outline`) automatically; renaming either updates the other.
   - **B**: Seed the outline doc title on namespace creation, then let authors edit the outline doc title independently.

---

## 7. Version log

| Version | Date | Author | Description |
|---|---|---|---|
| v0.1.0 | 2026-12-03 | `a-375` | Initial draft (`SPL-7162`): verified current `0165`/`0157` tree storage, store/API ops, and WUI rendering on `origin/master` (`042ede152`); specified namespace outline storage/lifecycle, Qto item & Markdown shape, two-way sync with canonical lock order, single-`UPDATE` DFS reshape, non-deferrable folder-name swap guard, `0256` privacy preservation, undo, WUI first-doc routes, wiki/git export, test plan, disjoint build-row table, and open questions Q1..Q7 (with Q0 name resolved as **outline**). |

<!-- version: 0.1.0 · updated: 2026-12-03 · last-edit: 2026-12-03T12:45:00Z -->
