# Spec 137 addendum: the per-namespace outline doc

Status: **Draft v0.1** (issue `SPL-7162`; epic `SPL-2398`; author `a-375`; R7 W1–W4 + owner decisions Q0, Q3–Q7 folded; Q1–Q2 open).
Authority: this file for the per-namespace **outline** document (the special Qto doc that drives a namespace's tree); `namespaces.md` (written in parallel) for the namespace entity itself (separate, nested tree with a title, description, URL slug, and rules); [spec.md](spec.md) for the Qto-only doc editor and unified file system.
Related (out of scope here): Spec 120 folder-as-document (`SPL-7158`, [120-qto-doc-tree/spec.md](../120-qto-doc-tree/spec.md)); Publish to GitHub ([publish.md](publish.md)).
Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing (`../README.md` §2.4).
Source: owner `HUM-10`, topic `283e1d2c-c693-4a95-bdcf-4c0fee79efff` (msgs `36b806f4`, `421148b3`, `65ffdbb6`, `e3ec4f48`; naming poll `5b2dc31d` = A, msgs `821448df`, `4d8a7cf5`; outline poll `00b2bc48`, msgs `b101db7c`, `e7fc8468`, `aba00224`; sibling-order poll `09e51fe7` Q3 = A, msg `92e0f01f`).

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
| **R6** (`00b2bc48`, `b101db7c`) | **Headings only**: the outline doc holds **ONLY** the titles of the docs (and folders) it points to, as headings — **no paragraphs, no preamble prose, no pictures/media, no code blocks**. It is a special Qto doc type strictly for namespace structure; any non-heading content is refused. |
| **R7** (`00b2bc48`, Q5=A, Q6=A, Q7=A) | (Q5=A) Refuse nesting under a plain leaf doc until `SPL-7158` lands, then allow automatically; (Q6=A) on wiki publish, the outline is the body of the namespace's parent wiki page and its depth-1 headings are child pages directly beneath it; (Q7=A) the outline doc title and namespace title stay always in step. |

---

## 1. Today, measured on `origin/master` (`042ede152`)

All file and line references below were verified directly against `origin/master` commit `042ede1521bf1ba35a1deab7ba0302e9915ba844`.

### 1.1 Database storage: nested set tree + per-doc item tree

| Layer | File and lines | What exists today |
|---|---|---|
| Workspace doc tree (nested set) | `csi-spl-rdb/src/sql/postgres/spool-hub/0165_workspace_doc_node.sql:39-80` | `workspace_doc_node` stores **one nested set per workspace** (`tenant_id`), with one hidden root (`kind = 'root'`, `lft = 1`, unique index `workspace_doc_node_one_root` `:76`), folders (`kind = 'folder'`, `doc_id IS NULL`, `name` 1..255, `title` <= 500, `description` <= 1000, unique case-insensitive sibling folder name index `workspace_doc_node_folder_name` `:78-79`), and doc leaves (`kind = 'doc'`, `doc_id NOT NULL`, `rgt = lft + 1` via `workspace_doc_node_leaf` `:58`, `name/title/description` forced empty by `workspace_doc_node_shape` `:62-66`). |
| Tree integrity & caps | `0165_workspace_doc_node.sql:57-75,114-141,156-234` | Immediate `CHECK`s enforce `lft >= 1`, `lft < rgt`, odd width, leaf width = 1, `parent_kind IN ('root', 'folder')` (`:67-68`), and caps (`doc_count <= 10000`, `folder_count <= 1000`, `:69-70`) updated by statement triggers `workspace_doc_node_count_ins`/`_del` (`:134-141`). Deferred unique constraints `workspace_doc_node_lft_once`/`_rgt_once` (`:60-61`, unique per `tenant_id`) and deferred constraint trigger `workspace_doc_node_ns` (`:156-234`) take the tenant root row `FOR UPDATE` (`:177`) and verify contiguous `1..2n` bounds across the whole tenant, `parent_id` agreement, no crossing intervals, and max depth <= 32 levels under root (`v_depth > 33`, `:208`). RLS enforces `tenant_scope` and `operator_scope` (`:83-90`). |
| Per-document items & rev log | `csi-spl-rdb/src/sql/postgres/spool-hub/0157_workspace_docs.sql:33-81,151-224` | `workspace_doc` (`id`, `tenant_id`, `title` 1..500, `rev`, `created_by`, timestamps); `workspace_doc_item` (adjacency list `parent_id` + sibling `ord >= 1`, one hidden root `parent_id IS NULL`, `title` <= 1000, `body` <= 1M, `attrs` JSONB, item `rev`); `workspace_doc_rev_log` (append-only `(doc_id, rev, op jsonb, actor)`). Deferred trigger `workspace_doc_item_tree` (`:151-224`) verifies cycle-free adjacency and gapless `1..n` `ord`. |
| Description, system repo & ACLs | `0164_workspace_doc_description.sql:8-10`, `0191_system_doc_tenant.sql`, `0192_workspace_doc_acl.sql` | `workspace_doc.description` (<= 1000 chars); reserved `system` tenant with permissive `FOR SELECT` RLS; `workspace_doc_acl` table + `workspace_doc_acl_effect(...)` function (not yet enforced by routes). |
| Human-locked private docs | `0256_workspace_doc_restricted_to_human.sql` | `workspace_doc.restricted_to_human` + restrictive RLS policy `human_lock` on `workspace_doc`, `workspace_doc_item`, and `workspace_doc_rev_log`. `workspace_doc_node` keeps only `tenant_scope`/`operator_scope` so nested-set renumbering never skips hidden rows; listings join `workspace_doc` to hide restricted docs. Note that `human_lock` still makes a human's **own** restricted docs visible to that human on `workspace_doc`. |

**Key structural facts for this spec:**
1. `0165_workspace_doc_node.sql:78-79` defines `workspace_doc_node_folder_name` as a **non-deferrable** `CREATE UNIQUE INDEX`, whereas `lft`/`rgt` uniqueness and `workspace_doc_node_ns` are `DEFERRABLE INITIALLY DEFERRED`. Two sibling folders swapping names inside one multi-row `UPDATE` therefore need a two-pass rename inside the transaction (§3.3).
2. `0165_workspace_doc_node.sql:58,68` enforces that a `kind = 'doc'` node is a leaf (`rgt = lft + 1`) and cannot be a parent (`parent_kind IN ('root', 'folder')`). Nesting under a document node is impossible until `SPL-7158` (folder-as-document) relaxes or unifies folder/doc nodes.
3. `0165_workspace_doc_node.sql` maintains **one nested set per `tenant_id`** (`workspace_doc_node_one_root` `:76`, `lft_once`/`rgt_once` `:60-61`, `workspace_doc_node_ns` `:177`). Every existing tree writer serializes on the **tenant root** row first (§3.1).
4. No `namespace` table or `doc_kind` column exists yet on `origin/master` (namespaces are specified in parallel in `namespaces.md`).

### 1.2 Hub store and API: tree mutations, rename, and lock order

Paths below are under `csi-spl-api/src/go/spool-hub-api/`.

| Operation | Store (`internal/store/`) | Hub API (`internal/hub/`) | Lock & transaction behavior |
|---|---|---|---|
| List folder children | `workspace_doc_nodes.go:250-301` (`docNodeSelect`, `DocNodes`) | `wsdoc_nodes.go:33-49` (`GET /v1/workspace/doctree/nodes?parent=`) | Two-branch `UNION ALL`: (1) `:250-256` joins `workspace_doc` to drop `0256`-restricted docs; (2) `:257-261` when listing the root (`$3 = atRoot`), appends every `workspace_doc` row of the tenant that has **no** `workspace_doc_node` row (`NOT EXISTS (... x.doc_id = d.id)`, legacy pre-`0165` docs) as a loose doc at the root. **Orders by `lft NULLS LAST, kind DESC, title`** (`:276`): folders and documents mixed in the folder's own `lft` order, node-less legacy docs last (SPL-7489; before it `kind DESC` came first and forced folders before documents). |
| List all docs | `wsdoc_hub.go:49-76` (`wsDocHeadSQL`, `docHeads`, `DocList`) | `wsdoc_tree.go:317-337` (`GET /v1/workspace/doctree`) | Returns every `workspace_doc` row of the tenant ordered by `d.updated_at DESC, d.id` (`wsdoc_hub.go:54`), regardless of whether the doc has a `workspace_doc_node` row. |
| Create folder | `workspace_doc_nodes.go:220-240` (`DocFolderCreate`) | `wsdoc_nodes.go:53-79` (`POST /v1/workspace/doctree/folders`) | `docNodeLockRoot` (`:102-111`, tenant root `FOR UPDATE`), `docNodeParentOf` (`:122-147`), `docNodeAppend` (`:158-176`, single-statement `CASE` shift + `INSERT`). |
| Edit / rename folder | `workspace_doc_node_edit.go:98-116` (`DocFolderEdit`) | `wsdoc_nodes.go:133-161` (`PATCH /v1/workspace/doctree/folders/{folder}`) | Locks tenant root `FOR UPDATE`, updates `name`/`title`/`description`; no `lft`/`rgt` shift. |
| Delete folder | `workspace_doc_node_edit.go:121-168` (`DocFolderDelete`, `docNodeSubtreeDelete`) | `wsdoc_nodes.go:167-188` (`DELETE /v1/workspace/doctree/folders/{folder}?recursive=1`) | Locks tenant root `FOR UPDATE`; refuses non-empty without `recursive=1` (`409 folder_not_empty`); deletes `workspace_doc` rows in subtree, deletes folder nodes in one statement, closes gap in one `UPDATE`. |
| Move / reorder node | `workspace_doc_node_move.go:68-83,90-146` (`docNodeMoveSQL`, `DocNodeMove`, `DocNodeMoveAt`) | `wsdoc_nodes.go:93-128` (`POST /v1/workspace/doctree/nodes/{node}/move`) | Locks tenant root `FOR UPDATE`; takes `parent` + optional `before` or `after` sibling; refuses root, `move_into_own_subtree`, depth > 32, `not_a_sibling`, `name_taken`. Executes one `UPDATE` shifting `lft`/`rgt` and updating `parent_id`/`parent_kind`. |
| Create doc | `workspace_docs.go:308-355` (`DocCreateIn`, `docCreate`) | `wsdoc_tree.go:339-372` (`POST /v1/workspace/doctree`) | Locks tenant root `FOR UPDATE` via `docCreatePlace` (`:359-376`), inserts `workspace_doc` + hidden root `workspace_doc_item` + `workspace_doc_node`, bumps doc `rev` to 1. |
| Rename doc | `workspace_docs_kinds.go:111-118,204-229` (`DocRename`, `wsDocTx.rename`) | `wsdoc_tree.go:376-399` (`PATCH /v1/workspace/doctree/{doc}`) | Locks doc via `wsDocTx.lock` (`workspace_docs.go:157-189`: advisory lock seed 113 + `workspace_doc FOR UPDATE`), updates `title`, bumps `rev` + `workspace_doc_rev_log` `{"kind":"rename","from":...,"to":...}`. **Does NOT lock the tree root today.** |
| Delete doc | `workspace_docs_kinds.go:130-200` (`DocDelete`, `docNodeGapOpen`, `docNodeGap.close`) | `wsdoc_tree.go:403-419` (`DELETE /v1/workspace/doctree/{doc}?rev=`) | Establishes the existing lock order: **tenant root row `FOR UPDATE` first (`:178`), then doc lock (`:143`)**, deletes `workspace_doc` (cascades node), closes gap in one `UPDATE` (`:196-198`). |
| Doc item ops & reads | `workspace_docs_ops.go:16-43,241-250`, `workspace_docs_read.go:82-94`, `wsdoc_hub.go:78-93` | `wsdoc_tree.go:122-152,436-526,668-777` | `DocItemAdd`, `DocItemMove`, `DocItemDeleteSubtree` run under exclusive doc lock and bump `workspace_doc.rev` + rev log; `DocItemUpdateField` runs under shared advisory lock and bumps item `rev` only. |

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

### 2.1 Storage, query exclusions, and lifecycle

Per `namespaces.md`, a namespace is a separate, nested tree inside a workspace with a title, description, URL slug, and rules (rooted at a `root_node_id` subtree inside `workspace_doc_node`). This spec attaches **one outline document** 1:1 to every namespace:

1. **Schema additions** (one forward-only migration, number claimed at build via `do_rdb_migration_next`; aligns FK naming with `namespaces.md`):
   - On `workspace_doc`:
     - `doc_kind text NOT NULL DEFAULT 'standard' CHECK (doc_kind IN ('standard', 'namespace_outline'))`
     - `namespace_id uuid NULL` — references the namespace table's `(tenant_id, id)` (carrying `tenant_id` per RLS FK rule).
     - `CONSTRAINT workspace_doc_outline_requires_ns CHECK (doc_kind <> 'namespace_outline' OR namespace_id IS NOT NULL)`
     - `CONSTRAINT workspace_doc_outline_not_restricted CHECK (doc_kind <> 'namespace_outline' OR restricted_to_human IS NULL)` — an outline doc can **never** be human-locked (`0256`), because it is the shared entry page for every member with `docs.read` in the namespace.
     - Partial unique index: `CREATE UNIQUE INDEX workspace_doc_one_outline_per_ns ON workspace_doc (tenant_id, namespace_id) WHERE doc_kind = 'namespace_outline';` (at most one outline doc per namespace).
   - On `workspace_doc_item` (DB backstop for **R6** `b101db7c`, headings only):
     - A `BEFORE INSERT OR UPDATE OF body, attrs ON workspace_doc_item` trigger (`workspace_doc_item_outline_headings_only`) checks whether the parent `workspace_doc.doc_kind = 'namespace_outline'`; if so, it refuses any row with `NEW.body <> ''` or any forbidden media/code key in `NEW.attrs` (`src`, `img_http_path`, `img_name`, `assets`, `media`) with `check_violation`.
   - On the namespace header table (coordinated with `namespaces.md`):
     - `outline_doc_id uuid NOT NULL` with a deferrable FK `(tenant_id, outline_doc_id) REFERENCES workspace_doc (tenant_id, id)` (and `UNIQUE (tenant_id, outline_doc_id)`), guaranteeing **at least one** outline doc per namespace at commit.
     - Optional `unfiled_folder_id uuid NULL` referencing `workspace_doc_node (tenant_id, id)` (used if Q1 picks Option A so the namespace's Unfiled target is pinned by ID rather than by name alone).
   - **Not a movable child in `workspace_doc_node`**: the outline doc has **no** `kind = 'doc'` leaf row inside its namespace's `workspace_doc_node` subtree. Why:
     - It never lists itself recursively inside its own outline.
     - It cannot be dragged into a subfolder or detached from its namespace.
     - It does not consume 1 of the workspace/namespace document cap.
     - It still uses `workspace_doc`, `workspace_doc_item`, and `workspace_doc_rev_log` unchanged, so Qto's outline editor, revision log, and export work natively.
   - **Mandatory query exclusions for node-less outline docs (NO-03)**:
     - **`docNodeSelect` (`workspace_doc_nodes.go:257-261`)**: the `UNION ALL` branch that surfaces legacy node-less docs under the workspace root MUST add `AND d.doc_kind <> 'namespace_outline'`. Without this filter, every namespace's outline doc would leak as a loose doc at the root of `QtoFileTree`.
     - **`wsDocHeadSQL` (`wsdoc_hub.go:49-54`)**: `DocList` (`GET /v1/workspace/doctree`, where `$1::uuid IS NULL`) MUST filter `AND d.doc_kind <> 'namespace_outline'` by default so outline docs never appear as loose documents in generic listings or win the `WorkspaceDocsPage.vue:127` `docs.value[0]` fallback for another namespace. Single-doc reads (`DocHeadOf(outline_doc_id)`, where `$1::uuid IS NOT NULL`) continue to return the outline doc (exposing `doc_kind` and `namespace_id` on `docTreeHead`).
   - **Legacy node-less docs (pre-`0165` docs with no `workspace_doc_node` row)**:
     - A legacy doc with no `workspace_doc_node` row has no place in any namespace subtree. It is **never** emitted into any namespace's outline doc and is **never** counted in `outline_missing_nodes` (§3.3.2). Once migrated into a namespace (given a `workspace_doc_node` row under that namespace's `root_node_id`), it enters that namespace's outline like any normal doc.
   - **Immutability trigger**: `BEFORE UPDATE OF doc_kind, namespace_id ON workspace_doc` refuses changing `doc_kind` after creation or moving an outline doc to another namespace (`check_violation`).

2. **Lifecycle invariants**:
   - **Create**: `NamespaceCreate` inserts the namespace header, its root node in `workspace_doc_node`, and its outline `workspace_doc` (`title = namespace.title`, per Q7=A) plus its empty hidden root `workspace_doc_item` (`body = ''`, `rev = 1`) in **one transaction**.
   - **Title sync (Q7 = A, DECIDED)**: the outline doc's `workspace_doc.title` and the namespace's `title` are **always kept in step** in one transaction: renaming the namespace updates `outline_doc.title` (and bumps `outline_doc.rev`), and renaming the outline doc updates `namespace.title`.
   - **Delete protection**: `DELETE /v1/workspace/doctree/{doc}` refuses a `doc_kind = 'namespace_outline'` document with **`409 outline_doc_protected`** ("cannot delete a namespace outline while its namespace exists"). Only deleting the namespace itself removes its outline doc, in the same transaction as the namespace subtree delete.
   - **Lock protection**: `PUT /v1/workspace/doctree/{doc}/lock` refuses `restricted = true` on an outline doc with **`422 outline_doc_cannot_be_locked`**.
   - **Headings-only protection (R6, `b101db7c`)**: `PATCH /{outline}/items/{item}` with `field = "body"`, `POST /{outline}/images`, `POST /{outline}/media`, and `PUT /{outline}/assets/{path}` are all refused on `doc_kind = 'namespace_outline'` with **`422 outline_headings_only`**.
   - **Human-locked regular docs (`0256`)**: a regular doc with `restricted_to_human IS NOT NULL` is **never** written into the shared outline doc (which would leak its existence and title to other workspace members). Tree -> outline skips it, and outline -> tree preserves its exact sibling position in `workspace_doc_node` (§3.3.3).

### 2.2 Qto item model and Markdown shape (headings only, **R6**)

Because Qto documents are already ordered trees of `workspace_doc_item` rows (`0157`), the outline doc maps **1:1** between its Qto heading items and the namespace's non-restricted `workspace_doc_node` subtree, with **zero paragraph bodies, zero preamble prose, and zero pictures/media**:

| Outline element | Qto DB storage (`workspace_doc_item`) | Exported / editable Markdown shape |
|---|---|---|
| Document title (Q7=A) | `workspace_doc.title` (= `namespace.title`, always synced) | `# <Namespace Title>` |
| Hidden root item | `parent_id IS NULL`, `body = ''` (always empty; no preamble) | Not emitted (no prose before the first heading) |
| Top-level folder or doc (depth 1 under namespace root) | Child of hidden root (`depth = 1`), `ord` = sibling rank, `body = ''` | `## [Title](<target-link>)` |
| Nested folder or doc (depth `d`, `2 <= d <= 5`) | Child of parent's outline item (`depth = d`), `ord` = sibling rank, `body = ''` | `${'#'.repeat(d + 1)} [Title](<target-link>)` (`###` .. `######`) |
| Deep node (`d >= 6`, up to `0165`'s depth cap) | Child of parent's outline item (`depth = d`), `body = ''`; Qto item tree has no 6-level cap | Indented bullet list items under the enclosing `######` heading (`  ` per level past depth 5: `- [Title](<target-link>)`), parsed back at exact depth `5 + indent_level`. Because **R6** forbids bodies at every depth, deep nodes round-trip with zero data loss. |
| Target pointer (authoritative identity) | `attrs`: `{"target_node_id": "<uuid>", "target_kind": "folder"\|"doc", "target_doc_id": "<uuid or empty>"}` (validated by `docAttrsCheck` extension in `workspace_docs_kinds.go:70`; code/image/asset keys refused) | Canonical link target in Markdown: `qto:doc/<doc_id>` for a document (or folder-with-doc once `SPL-7158` lands) and `qto:node/<node_id>` for a plain folder (pre-`SPL-7158`). WUI renderer resolves both to clickable `/workspace/docs` links. |
| Heading title & escaping | `workspace_doc_item.title` = live `workspace_doc.title` (for docs) or `workspace_doc_node.title` if non-empty else `workspace_doc_node.name` (for folders) | Link label inside `[Title](...)`. On serialize, escape `\`, `[`, and `]` (`\` -> `\\`, `[` -> `\[`, `]` -> `\]`); on parse, unescape `\\`, `\[`, `\]` symmetrically so titles containing backslashes or brackets round-trip byte-identically. |

**Folder heading name vs title write rule (bidirectional, unambiguous):**
A `workspace_doc_node` folder row carries both `name` (1..255, case-insensitively unique per parent via `workspace_doc_node_folder_name`) and optional `title` (0..500, `""` by default).
- **Tree -> outline**: the outline heading displays `folder.title` when `folder.title != ""`, else `folder.name`.
- **Outline -> tree**: when an author edits a folder heading's label from `old_label` to `new_label` (trimmed, non-empty):
  - If `new_label == old_label`: **no-op** (write neither `name` nor `title`).
  - If the locked `workspace_doc_node.title != ""`: write **`title = new_label`** (keep `name` unchanged; max 500 chars; does not alter sibling `name` uniqueness).
  - If the locked `workspace_doc_node.title == ""`: write **`name = new_label`** (keep `title = ""`; 1..255 chars; subject to case-insensitive sibling `workspace_doc_node_folder_name` uniqueness -> `409 name_taken`).
- Authors who want to change a folder's `name` separately from a non-empty `title` use `PATCH /v1/workspace/doctree/folders/{folder}` as today.

**Interaction with `SPL-7158` (folder-as-document):**
- Before `SPL-7158` lands, folders have `doc_id IS NULL`, so folder headings carry `target_kind = "folder"`, `target_node_id = <node_id>`, `target_doc_id = ""`, and link as `qto:node/<node_id>`.
- Once `SPL-7158` lands and every folder has an attached `doc_id`, folder headings carry BOTH `target_node_id` and `target_doc_id` and link as `qto:doc/<doc_id>`. Every heading and subheading then points directly to an actual `workspace_doc` (**R4**), with zero schema migration required in the outline engine.

**Example outline Markdown (headings only, per R6):**

```markdown
# Engineering Handbook

## [Getting Started](qto:doc/11111111-1111-4111-8111-000000000001)

## [Architecture](qto:node/22222222-2222-4222-8222-000000000002)

### [Service Map](qto:doc/33333333-3333-4333-8333-000000000003)

### [Data Model](qto:doc/44444444-4444-4444-8444-000000000004)

## [Runbooks](qto:node/55555555-5555-4555-8555-000000000005)

### [Incident Response](qto:doc/66666666-6666-4666-8666-000000000006)
```

**Why `qto:doc/<uuid>` / `qto:node/<uuid>` instead of title-based paths?**
- Titles and folder paths change constantly; UUIDs never change on rename or move (matching Spec 138's stable-ID rule in `-doc-anchor.ts:1-8`).
- When a user renames `[Service Map](qto:doc/3333...)` to `[System Topology](qto:doc/3333...)` and moves it under `Runbooks`, the diff engine recognizes `3333...` unambiguously as a **move + rename**, never a delete + recreate.
- On WUI display, `WorkspaceDocView.vue` renders each outline heading cleanly as its title text with a clickable target link/open action (never exposing raw `qto:doc/...` syntax in the visual outline editor); raw Markdown edit mode and export expose the full Markdown with `qto:` links (rewritten to relative `.md` links or wiki links during export, §5).

---

## 3. Two-way sync: tree <-> outline

### 3.1 Canonical lock order (deadlock freedom, compatible with `0165`)

`0165_workspace_doc_node.sql` maintains **one nested set per `tenant_id`** (`workspace_doc_node_one_root` `:76`, `lft_once`/`rgt_once` `:60-61`, `workspace_doc_node_ns` `:177`), and every existing tree writer (`docNodeLockRoot` `workspace_doc_nodes.go:102`, `docNodeGapOpen` `workspace_docs_kinds.go:178`) locks the **tenant root** first.

To keep **ONE** global lock order across the entire codebase (zero AB-BA deadlock risk with existing tree writes and zero conflict with other namespaces in the same tenant), **every** write transaction that touches a workspace tree or a namespace outline MUST acquire locks in this strict order:

1. **Tenant tree root lock (same lock as `0165`)**: `SELECT id FROM workspace_doc_node WHERE tenant_id = $1 AND kind = 'root' FOR UPDATE` (via `docNodeLockRoot`).
2. **Outline doc lock**: `wsDocTx.lock` on `outline_doc_id` (exclusive `pg_advisory_xact_lock(hashtextextended(outline_doc_id, 113))` + `SELECT rev FROM workspace_doc WHERE id = $1 FOR UPDATE`).
3. **Target doc locks (only when mutating target `workspace_doc` rows)**: `wsDocTx.lock` on each affected `doc_id` in ascending lexicographic UUID order (`ORDER BY id ASC`).

*Note on `namespaces.md` alignment*: Under `0165`'s single per-tenant nested set, a namespace is a subtree rooted at `namespace.root_node_id` with bounds `[ns_lft, ns_rgt]`, and step 1 serializes all `lft`/`rgt` writes in that tenant while §3.3.3 renumbers only `[ns_lft, ns_rgt]` in place (shifting nodes with `lft > ns_rgt` / `rgt > ns_rgt` only when the subtree's node count changes). If `namespaces.md` instead changes `0165` to partition `workspace_doc_node` into separate per-namespace nested sets (replacing `workspace_doc_node_one_root`, `lft_once`, `rgt_once`, and `workspace_doc_node_ns` to key on `(tenant_id, namespace_id)`), step 1 narrows mechanically to that namespace's root row and `[ns_lft, ns_rgt]` specializes to `[1, 2m]` with no change to the outline sync algorithm.

**Special case — `DocRename` (`workspace_docs_kinds.go:111-118`):**
Today `DocRename` only locks the target doc. When a doc belongs to a namespace with an outline:
1. Acquire locks in canonical order: `(1) tenant root (docNodeLockRoot) -> (2) resolve doc's namespace & outline_doc_id under the root lock -> (3) lock outline_doc_id -> (4) lock target doc`.
2. Because the tenant root lock is already held in step 1, the doc cannot concurrently change namespace between lookup and lock (no retry needed).
3. Update `workspace_doc.title`, bump target doc `rev`, update the matching outline `workspace_doc_item.title`, and bump outline doc `rev` — all in one transaction.

Because **every** structural tree write inside the namespace and **every** doc/folder/namespace rename bumps `outline_doc.rev` inside the same transaction, `outline_doc.rev` serves as the **single monotonic version of that namespace's tree**.

### 3.2 Direction A: Tree -> Outline (automatic, same transaction)

Every existing tree/doc mutation keeps the owning namespace's outline doc in lockstep inside the same PostgreSQL transaction (helper `syncOutlineFromTree` in `internal/store/namespace_outline_sync.go`):

| Tree / Doc operation | Sync action on the outline doc (same tx) | Rev-log op on outline doc |
|---|---|---|
| `DocCreateIn` (non-restricted doc) | Insert outline `workspace_doc_item` under parent's outline item (or outline root if parent is namespace `root_node_id`) at matching sibling `ord`; `title = doc.title`, `body = ''`, `attrs = {target_node_id, target_doc_id, target_kind: "doc"}`. | `{"kind": "tree_sync", "trigger": "doc_create", "node_id": ..., "doc_id": ...}` |
| `DocFolderCreate` | Insert outline item under parent's outline item at matching `ord`; `title = folder.title \|\| folder.name`, `body = ''`, `attrs = {target_node_id, target_kind: "folder"}`. | `{"kind": "tree_sync", "trigger": "folder_create", "node_id": ...}` |
| `DocRename` (**R2**, `421148b3`) | Update matching outline item's `title` (and bump its item `rev`) + bump outline doc `rev`. If the renamed doc is itself the outline doc (Q7=A), update `namespace.title` in the same tx. | `{"kind": "tree_sync", "trigger": "doc_rename", "doc_id": ..., "from": old, "to": new}` |
| Namespace rename (Q7=A) | Update `outline_doc.title = new_namespace_title` + bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "namespace_rename", "from": old, "to": new}` |
| `DocFolderEdit` | Update matching outline item's `title` (to new `title` if non-empty, else `name`); bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "folder_edit", "node_id": ..., "from": old, "to": new}` |
| `DocNodeMove` / `DocNodeMoveAt` | Move matching outline item (with its entire subtree) via `wsDocTx.move` to the new parent outline item and `ord` corresponding to its `lft` rank among non-restricted siblings; bump outline doc `rev`. (Cross-namespace move, if permitted by `namespaces.md`, deletes from source outline and inserts into destination outline under both outline locks ordered by `outline_doc_id ASC`.) | `{"kind": "tree_sync", "trigger": "node_move", "node_id": ..., "to_parent": ..., "to_ord": ...}` |
| `DocDelete` / `DocFolderDelete` | Delete matching outline item (and its subtree for recursive folder delete) via `wsDocTx.deleteSubtree`; bump outline doc `rev`. | `{"kind": "tree_sync", "trigger": "node_delete", "node_id": ..., "removed": k}` |
| `DocCreateRestricted` / `DocLock(on=true)` (`0256`) | Restricted docs are excluded from the shared outline: `DocCreateRestricted` skips outline insertion; locking an existing doc removes its outline item (preserving the node in `workspace_doc_node`); unlocking re-inserts its outline item at its current `lft` rank among non-restricted siblings. | `{"kind": "tree_sync", "trigger": "doc_lock_change", "doc_id": ...}` |

**Sibling ordering rule (unified outline order — Q3 = A, DECIDED):**
Until SPL-7489 `docNodeSelect` (`workspace_doc_nodes.go:262`) sorted `ORDER BY kind DESC, lft` (folders first, then docs); SPL-7489 orders every listing by `lft NULLS LAST, kind DESC` (folders and docs mixed, in the folder's own order; node-less legacy docs last), found by the wiki round trip (SPL-7392: 12 sibling positions on 2 parents lost). The owner decided Q3 = **A** (poll `09e51fe7`, answer `92e0f01f`: "folders and docs mixed, exactly in outline order"): inside an outline-backed namespace, `DocNodes` sorts siblings purely by **`ORDER BY lft`** (unified order: folders and docs appear in the exact order written in the outline), and `useQtoTreeDrop.ts` permits dropping docs and folders in any sibling order. `outline -> tree` therefore accepts a doc placed above a sibling folder, and `tree -> outline -> tree = identity` holds for every tree.

### 3.3 Direction B: Outline -> Tree (the outline drives the tree, **R4**)

Two editing surfaces feed **one** server-side reshape engine (`ApplyNamespaceOutline` in `internal/store/namespace_outline_sync.go`):

1. **Interactive Qto outline ops** (existing routes on `outline_doc_id` when `doc_kind = 'namespace_outline'`):
   - **Move / reorder / indent / outdent an outline item** (`POST /v1/workspace/doctree/{outline}/items/{item}/move` — triggered by drag-and-drop in `QtoFileTree.vue` or the section menu in `WorkspaceDocView.vue`): executes the matching `workspace_doc_node` move in the same transaction (refusing moves under a plain leaf doc pre-`SPL-7158` with `422 outline_parent_is_doc` per Q5=A, depth cap breach with `409 depth`, or sibling folder name clash with `409 name_taken`).
   - **Edit an outline item's title** (`PATCH /v1/workspace/doctree/{outline}/items/{item}` with `field = "title"`): atomically renames the target `workspace_doc.title` (if doc) or applies the folder name/title rule of §2.2 (`title` when non-empty, else `name`) in the same transaction.
   - **Edit the outline doc title** (`PATCH /v1/workspace/doctree/{outline}`): atomically renames both `outline_doc.title` and `namespace.title` in the same transaction (Q7=A).
   - **Add a heading via outline editor** (`POST /v1/workspace/doctree/{outline}/items` with `attrs.create_kind = "doc" | "folder"`): atomically creates the new doc (or folder) in `workspace_doc_node` at the chosen parent/position AND inserts the bound outline item (`body = ''`) in one transaction. Adding a bare unlinked heading without `target_node_id` or `create_kind` is refused (`422 outline_heading_unlinked`, subject to Q2). Any non-empty `body` or media/code `attrs` is refused (`422 outline_headings_only`, **R6**).
   - **Delete an outline item** (`DELETE /v1/workspace/doctree/{outline}/items/{item}`): governed by the removal safety rule below (§3.3.2 & Q1).
   - **Body / media writes refused (R6)**: `PATCH .../items/{item}` with `field = "body"`, `POST .../images`, `POST .../media`, and `PUT .../assets/...` are all refused with `422 outline_headings_only`.

2. **Whole-outline Markdown apply** (`PUT /v1/workspace/doctree/{outline}/outline-markdown`, body `{rev, markdown, removed_policy?, confirm_removed_ids?, dry_run?}`):
   - Used by the WUI's "Edit outline as Markdown" mode, `spool doctree`, and batch restructuring.
   - Supports `dry_run: true` so the WUI can preview the exact diff (`moves`, `renames`, `removed`, `violations`) before committing.

#### 3.3.1 Parse pipeline (Markdown -> candidate tree, headings only per **R6**)

1. **Line-by-line strict structural scan**:
   - Blank lines (`^\s*$`) are ignored.
   - An optional first non-blank line matching `^#\s+(.+?)\s*#*$` sets the outline/namespace title (Q7=A); a second `# ` line anywhere later is refused (`422 outline_non_heading_content`).
   - Every other non-blank line MUST be either:
     - an ATX heading `^(#{2,6})\s+(.+?)\s*#*$` yielding `(line_no, depth = len(hashes) - 1, label, target_kind, target_id)`, OR
     - an indented bullet item `^( {2,})- (.+?)\s*$` immediately following a `######` heading or another depth >= 6 bullet item, yielding `depth = 5 + indent_level` (`indent_level = len(spaces) / 2`, odd indent refused).
   - **Any other non-blank line** (paragraph prose, preamble text, picture `![...]`, code fence `` ``` `` / `~~~`, blockquote `> `, pipe table, horizontal rule) is **refused immediately** with **`422 outline_non_heading_content`** naming `line_no` (**R6**, `b101db7c`).
2. **Link parse**: every heading/bullet payload MUST match `^\[((?:\\[\\\[\]]|[^\\\]])+)\]\((qto:(doc|node)/([0-9a-fA-F-]{36}))\)$` (unescaping `\\`, `\[`, `\]` symmetrically with §2.2 serialization; also accepting canonical WUI URLs normalized to `(target_kind, target_id)`). Trailing text outside the link is refused (`422 outline_heading_malformed`).

#### 3.3.2 Validation and conflict rules (what is refused)

Validation runs **after acquiring the tenant root lock + outline doc lock and verifying `rev`**, before writing any row.

**Exact definition of restricted vs required nodes (independent of caller):**
Within the namespace subtree `[ns_lft, ns_rgt]`, the store reads `workspace_doc_node n LEFT JOIN workspace_doc d ON d.id = n.doc_id`:
- Because `workspace_doc_node` exposes all rows of the tenant while `0256`'s restrictive `human_lock` on `workspace_doc` hides other humans' restricted docs (`d.id IS NULL`) and reveals the locking human's own restricted docs with `d.restricted_to_human IS NOT NULL`, one RLS-respecting predicate identifies every `0256`-restricted node for **every** caller (locking human, other member, or agent):
  `is_restricted(n) := (n.kind = 'doc') AND (d.id IS NULL OR d.restricted_to_human IS NOT NULL)`
- The **required outline set** (checked by `outline_missing_nodes`) is strictly all non-root nodes in `[ns_lft, ns_rgt]` where `NOT is_restricted(n)` (i.e., all folders and all non-restricted docs where `d.restricted_to_human IS NULL`), **regardless of who is calling**. A locking human editing the shared outline therefore never gets a false `422 outline_missing_nodes` for their own private doc, and legacy node-less docs outside the namespace are never in the set.

Every structural refusal returns HTTP `422` (or `409` / `412`) with `{error, detail, violations: [{line, item_id, node_id, code, message}]}` so the editor highlights exact offending lines:

| Condition | HTTP & code | Behavior |
|---|---|---|
| Concurrent edit (tree or outline changed since caller read `rev`) | `412 stale_rev` (+ `current_rev`, `changes_since`) | Nothing written. WUI preserves the user's unsaved draft and shows the reload / compare banner. |
| Any paragraph, preamble text, picture, code block, quote, table, or non-heading line (**R6**, `b101db7c`) | `422 outline_non_heading_content` / `422 outline_headings_only` | Refused; names exact `line` (Markdown apply) or refused on body/media routes. |
| Heading with no link, broken link syntax, or unlinked Qto item | `422 outline_heading_unlinked` | Refused; names `line` and heading text (unless Q2 chooses auto-create on explicit opt-in). |
| Link points to a non-existent UUID, another workspace, another namespace, or a restricted doc | `422 outline_target_not_found` | Refused; cross-workspace, cross-namespace, and restricted-doc pointers never leak existence (same error for absent and foreign). |
| Link points to the outline doc itself | `422 outline_self_reference` | Refused. |
| Same `target_node_id` / `target_doc_id` appears more than once | `422 outline_duplicate_target` | Refused; reports every duplicate `line`. |
| Heading level jumps by > 1 (e.g. `##` directly to `####`, or first heading is `###`) | `422 outline_level_skip` | Refused; reports offending `line` and expected max level. |
| Child heading nested under a plain leaf document (pre-`SPL-7158`, Q5=A DECIDED) | `422 outline_parent_is_doc` | Refused because `0165` enforces `workspace_doc_node_leaf` (`rgt = lft + 1`) and `parent_kind IN ('root', 'folder')`. Automatically lifted once `SPL-7158` attaches docs to folders. |
| Any non-restricted node in the namespace subtree is omitted from the submitted outline | `422 outline_missing_nodes` (+ `missing: [{node_id, doc_id, kind, title}]`) | **Refused by default** so an accidental cut/delete in Markdown can never silently destroy documents. Only proceeds when resubmitted with an explicit `removed_policy` (`"unfiled"` or `"delete"`, per Q1) and `confirm_removed_ids` matching the exact omitted set. |
| Two sibling folders under the same new parent have the same case-insensitive `name` | `409 name_taken` | Refused; names both conflicting `line`s and the duplicate folder name. |
| Resulting node depth exceeds `0165`'s `docNodeMaxDepth` (33 total incl. tenant root; i.e. <= 31 levels under a depth-1 namespace root) | `409 depth` | Refused; matches `0165_workspace_doc_node.sql:208`. |
| Title length > 500 (doc, namespace, or folder `title`) or folder `name` > 255 / empty | `422 outline_title_invalid` | Refused; names `line` and limit. |
| Caller lacks `docs.write` | `403 forbidden` | Refused before parsing. |

#### 3.3.3 Diff to atomic tree operations (single transaction)

Once validation passes inside the locked transaction (`tenant root -> outline doc -> affected target docs in id ASC order`):

1. **Snapshot restricted-node sibling anchors (before any mutation)**:
   - For every node `R` in `[ns_lft, ns_rgt]` with `is_restricted(R) == true`, read its parent `P` and ordered siblings (`ORDER BY lft`) in `T_old`, and record its anchor:
     `anchor(R) = (parent = P, after_visible = closest preceding non-restricted sibling in P, or "" if R precedes all non-restricted children of P, rank = 0-based order among consecutive restricted siblings sharing that anchor)`.
   - When assembling `T_new`'s child list for each surviving parent `P`, re-insert every restricted node `R` anchored to `P`:
     - Immediately after `after_visible` if `after_visible` is still a child of `P` (or at index 0 if `after_visible == ""`), preserving `rank` among consecutive restricted siblings;
     - If `after_visible` moved to another parent (or was removed) while `P` survives, walk backward in `T_old`'s siblings of `P` to the nearest surviving non-restricted predecessor still in `P` (or index 0 if none);
     - If `P` itself is deleted under confirmed `removed_policy = "delete"`, re-parent `R` to `P`'s nearest surviving ancestor (ultimately `namespace.root_node_id`), appended after that ancestor's children, so a caller who cannot see `R` never deletes another human's private doc and `workspace_doc_node_ns` stays valid.
   - **Identity property**: when an outline is applied unchanged, every `after_visible` stays in place, so **every restricted node stays at its exact original `(parent_id, lft, rgt)`** and `tree -> outline -> tree = identity` holds even when restricted docs sit before, between, or after visible siblings.
2. **Handle confirmed removals** (only if `confirm_removed_ids` matched):
   - Under `removed_policy = "unfiled"` (recommended Q1 Option A): resolve the namespace's `unfiled_folder_id` (§2.1). If NULL, create a top-level folder under `namespace.root_node_id` — using `name = "Unfiled"` if no case-insensitive sibling collision exists on `workspace_doc_node_folder_name` (`0165:78`), else the first free fallback `"Unfiled (outline)"`, `"Unfiled (outline 2)"`, ... — and store its `node_id` in `namespace.unfiled_folder_id` so subsequent removals reuse the exact same folder without ever colliding with a user-created `"Unfiled"` folder. Attach omitted nodes under that folder so zero doc content is lost and undo is 100% lossless.
   - Under `removed_policy = "delete"`: delete omitted non-restricted docs (`workspace_doc`) and folders (`workspace_doc_node`, after moving any restricted descendant to the nearest surviving ancestor in step 1).
3. **Two-pass folder name-swap guard**: because `workspace_doc_node_folder_name` (`0165:78-79`) is a **non-deferrable** unique index, if any folder moves into a parent or renames `name` (per §2.2's rule) to a value currently occupied by another folder that is simultaneously moving/renaming away in the same batch, execute a preliminary `UPDATE` setting temporary unique sentinel names (`'__tmp_' || id::text`) on those colliding folders first, then apply the final names in step 4.
4. **In-place subtree DFS nested-set rebuild (within `[ns_lft, ns_rgt]`)**:
   - Perform a preorder DFS over the target namespace subtree rooted at `namespace.root_node_id` in Go (`O(|S|)` where `S` is the namespace subtree), assigning bounds starting at `ns_lft` (so root gets `(ns_lft, ns_rgt_new)` where `ns_rgt_new = ns_lft + 2*m - 1`, and `delta = ns_rgt_new - ns_rgt`). Every leaf gets `rgt = lft + 1`; every folder gets `lft < rgt` and odd width.
   - If `delta == 0` (pure reorder / re-nest / rename — the common case): execute **ONE** bulk `UPDATE workspace_doc_node` over changed rows in `S` joining `unnest($id[], $lft[], $rgt[], $parent_id[], $parent_kind[], $name[], $title[])`. **Zero rows outside the namespace are touched.**
   - If `delta != 0` (nodes added or deleted in step 2): because the tenant root lock is held, shift outside rows (`rgt > ns_rgt`) by `delta` using `0165`'s single-statement `CASE` shift (`SET lft = lft + CASE WHEN lft > ns_rgt THEN delta ELSE 0 END, rgt = rgt + delta`) together with the subtree bulk `UPDATE` in the same transaction.
   - Immediate `CHECK` constraints (`workspace_doc_node_bounds`, `_leaf`, `_root_lft`) pass on every row; deferred `workspace_doc_node_lft_once`, `_rgt_once`, and `workspace_doc_node_ns` verify the entire tenant nested set at `COMMIT`.
5. **Apply target doc & namespace title renames**:
   - If `# <Title>` changed, update both `outline_doc.title` and `namespace.title` (Q7=A).
   - For each doc whose heading title changed, update `workspace_doc.title`, bump its `workspace_doc.rev`, and insert `workspace_doc_rev_log` `{"kind": "rename", "from": old, "to": new, "via": "namespace_outline", "outline_doc": outline_id, "outline_rev": next_rev}` (locks already held in `id ASC` order).
6. **Rewrite outline `workspace_doc_item` rows**:
   - Reuse existing `workspace_doc_item.id` matched by `attrs->>'target_node_id'` so `#ws-doc-<item_id>` permalinks inside the outline doc remain stable across reshapes.
   - Every outline item keeps `body = ''` (**R6**).
   - Under `SET CONSTRAINTS workspace_doc_item_sibling_ord DEFERRED`, update `(parent_id, ord, title, attrs)` for moved/edited items, insert items for any newly created/unfiled entries, and delete items for confirmed removed entries.
7. **Record invertible revision & commit**:
   - Bump `outline_doc.rev` and append one `workspace_doc_rev_log` row containing `kind: "outline_reshape"`, `moves`, `renames` (doc `title`, namespace `title`, and folder `name`/`title` fields explicitly recorded), `removed_policy`, `removed`, `before_tree`, and `after_tree` (non-restricted nodes only, so restricted docs never leak into the shared rev log).
   - `COMMIT` runs `workspace_doc_node_ns` and `workspace_doc_item_tree`. Any failure rolls back the entire reshape atomically.

#### 3.3.4 Undo (revision-based)

- Endpoint: `POST /v1/workspace/doctree/{outline}/undo` with `{rev, target_rev?}` (defaults to undoing the latest `outline_reshape` rev).
- Reads `before_tree` and `renames` from `workspace_doc_rev_log` for the target rev under the same canonical lock order (`tenant root -> outline doc -> affected target docs`).
- Verifies `rev == outline_doc.rev` (returns `412 stale_rev` if another change intervened, unless `target_rev` is explicitly supplied for a point-in-time restore of surviving nodes).
- Applies `before_tree` through the exact same atomic in-place DFS engine (preserving restricted-node anchors), restores prior doc/namespace titles and folder `name`/`title` fields, bumps `outline_doc.rev` to `rev + 1`, and appends a new `{"kind": "outline_undo", "undone_rev": r, ...}` row to `workspace_doc_rev_log` (preserving the append-only rev log invariant of `0157:15`).
- **Boundary on hard deletes**: if `removed_policy = "delete"` permanently deleted a `workspace_doc` row (which cascades its items and rev log per `0157:65,80`), undo cannot resurrect deleted document content and answers `409 undo_contains_hard_delete` unless Q1 adopts soft-removal (`Unfiled`), under which undo is 100% lossless.

#### 3.3.5 How the WUI editor displays refusals and reshapes

- **Visual outline mode** (`WorkspaceDocView.vue` when `doc.doc_kind === 'namespace_outline'`):
  - **Headings-only chrome (R6, `b101db7c`)**: renders ONLY the namespace title and nested heading rows; hides the preamble editor, all paragraph textareas (`ws-doc-para` / `ws-doc-text`), and the Insert picture / Insert table / Insert quote / Add code block / Add image controls.
  - Displays a subtle header badge (`t('ws_doctree.outline.badge')`) and an **Undo last restructure** button whenever the latest rev-log entry is `outline_reshape`.
  - Each heading shows its live title, a clickable "Open document" link (`data-test="ws-outline-open-target"`), and standard Qto grip-menu / drag-and-drop controls (`up`, `down`, `indent`, `outdent`, `rename`).
  - A structural refusal (e.g., indenting under a plain leaf doc pre-`SPL-7158`, or folder name clash) reverts the local optimistic row and shows an inline error message anchored to that heading (`role="alert"`, `data-test="ws-outline-item-error"`).
- **Edit as Markdown mode** (toggle in the outline doc bar, `data-test="ws-outline-md-edit"`):
  - Opens a full-outline Markdown editor (headings only) with a **Preview changes** (`dry_run: true`) summary strip ("2 moves, 1 rename, 0 missing") before **Apply structure**.
  - Any `422` violation (including `outline_non_heading_content` if prose or a picture is typed) highlights the exact line numbers in the gutter and lists each violation with a jump-to-line click (`data-test="ws-outline-violation"`).
  - A `422 outline_missing_nodes` refusal opens a confirmation dialog listing every omitted doc/folder by title, offering **Keep them (cancel)** or the confirmed policy from Q1.
  - A `412 stale_rev` refusal keeps the user's edited Markdown intact in memory and offers **Reload latest** or **Copy my draft**.

---

## 4. Opening a namespace shows the outline doc first (WUI behavior, **R3**)

Today `WorkspaceDocsPage.vue:127` defaults an unspecified `?doc=` to `docs.value[0]?.id` (the most recently updated doc from `wsdoc_hub.go:54`), and on phone (`<= 820 px`, `:130`) shows the folder list instead of a doc.

**Dependency on `namespaces.md`**: the namespace URL route pattern (e.g. `/workspace/docs/ns/<namespace_slug>` or `/workspace/docs?ns=<namespace_slug>`) and the namespace metadata read endpoint (`GET /v1/workspace/doctree/namespaces/<slug>`) are defined and owned by `namespaces.md`. This spec requires only that the namespace metadata payload include `outline_doc_id` (and `root_node_id`), and specifies the **first-doc selection and tree-pinning rules** below:

1. **First-doc selection rule (R3, `65ffdbb6`)**:
   - Whenever the user navigates to a namespace URL (with no `?doc=` query) or clicks a namespace in `QtoFileTree.vue`, `WorkspaceDocsPage.vue` MUST resolve `namespace.outline_doc_id` and open it immediately in `WorkspaceDocView.vue`, overriding the legacy `docs.value[0]?.id` fallback regardless of which doc in the namespace was edited most recently.
   - Deep links carrying `?doc=<doc_id>` (and optional `#ws-doc-<item_id>`) continue to open the requested document directly and reveal its namespace + parent folders in `QtoFileTree.vue`.
   - Workspaces not yet migrated to namespaces retain existing `/workspace/docs` fallback behavior.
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

### 5.1 Wiki (Confluence) export / publish (Q6 = A, DECIDED)

> **Fleet standing rule (`28-wiki-designated-team-branch.md`)**: every wiki publish MUST create, update, and move pages **exclusively** under the owner's configured `<designated_team_branch>` inside `<wiki_space>` (read from box-local configuration; never hard-coded in this public repo, never at the space root, never moved outside `<designated_team_branch>`).

How a namespace and its outline doc map to the wiki:

1. **Namespace -> Parent wiki page**: the namespace maps to one parent page under `<designated_team_branch>`, titled `<Namespace Title>` (always matching `outline_doc.title` per Q7=A).
2. **Outline doc -> Parent page body & child-tree driver (Q6 = A, DECIDED)**:
   - The outline doc (rendered headings-only link tree) becomes the **body of the namespace's parent wiki page**, with every `qto:doc/<id>` / `qto:node/<id>` link rewritten to the corresponding Confluence page link (`<ac:link>` / page ID).
   - **Hierarchy and sibling order**: every depth-1 heading in the outline creates/updates a direct child wiki page under the namespace's parent page, and every depth `k` heading creates/updates a child page under its depth `k-1` parent page, with Confluence `ancestors` matching the outline parent chain and Confluence sibling `position` matching the heading's `ord` in the outline.
   - **Title sync**: renaming a doc or namespace in Qto (or in the outline) updates the wiki page's title on the next publish, preserving its wiki page ID and incoming links.
   - **Reshape sync**: reordering or re-nesting headings in the outline updates `ancestors` and sibling `position` on the wiki pages (strictly guarded: any target ancestor outside `<designated_team_branch>` is refused before calling the wiki API).
   - **ID pinning**: the mapping `(tenant_id, namespace_id, node_id, doc_id) <-> wiki_page_id` lives in per-workspace / box-local publish metadata (never committed to public git), so re-publishing updates pages in place instead of duplicating them.
   - **Restricted docs (`0256`)**: never exported or published to any wiki.

### 5.2 Git / Markdown export (`publish.md` and `do_spl_doctree_export_md`)

- Exporting a namespace to a repository directory writes the outline doc as `<namespace-dir>/README.md` (preserving GitHub folder-page rendering per [spec.md](spec.md) §10.5), rewriting `qto:doc/<id>` links to repo-relative `.md` paths (e.g. `## [Service Map](architecture/service-map.md)`).
- Every public-repo publish passes through `repodocs.Gate` (`publish.md` §2.4) over the whole rendered text before touching git.

---

## 6. Verification, build-row plan, and owner decisions / open questions

### 6.1 Required tests (every gate carries a red control)

| Layer | Test file | Mandatory coverage |
|---|---|---|
| **Store (real PostgreSQL, `PRE_PUSH_TIER=full`)** | `csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_test.go` | (1) **Round-trip property test**: `tree -> outline -> tree = identity` across randomized trees (folders with and without `title`, docs, depth 1..8, mixed sibling order, **titles containing `\`, `[`, `]`**, AND **`0256`-restricted docs placed before, between, and after visible siblings**), verifying identical `(parent_id, lft, rgt, name, title)` for **every** node (visible and restricted) and `workspace_doc_node_ns` pass. (2) **Query exclusions & legacy docs**: `DocNodes(root)` does NOT surface any `namespace_outline` doc from its `UNION ALL` branch; `DocList` omits `namespace_outline` docs by default; a legacy node-less doc neither appears in a namespace outline nor triggers `422 outline_missing_nodes`. (3) **Headings-only invariant (R6)**: DB trigger and store refuse any non-empty `body` (on root or child items) and any `src`/`img_http_path`/`assets`/`media` `attrs` on an outline doc; Markdown parser refuses paragraphs, preamble text, pictures, code fences, quotes, and tables (`422 outline_non_heading_content`). (4) **Multi-namespace isolation**: two namespaces in the same tenant; reshaping namespace A modifies only A's `[ns_lft, ns_rgt]` (when `delta == 0`), shifts B cleanly when `delta != 0`, and never collides on `lft`/`rgt`. (5) **Tree -> outline sync & Q7 title sync**: create doc/folder, `DocRename` (**R2**), namespace rename <-> outline doc rename (Q7=A), `DocFolderEdit`, `DocNodeMoveAt`, `DocDelete`, `DocFolderDelete` all update the outline doc in the same tx. (6) **Outline -> tree reshape & folder name/title rule**: reorder, cross-folder move, subtree re-nest, multi-doc rename, folder rename with `title == ""` (updates `name`, enforces `409 name_taken`), folder rename with `title != ""` (updates `title`, preserves `name`), simultaneous sibling folder name-swap (non-deferrable `workspace_doc_node_folder_name` index), `Unfiled` folder collision fallback, single-tx rollback on mid-batch failure. (7) **Refusals & races**: unlinked heading (`422`), dangling/foreign-tenant/restricted target (`422`), duplicate target (`422`), level skip (`422`), nest under leaf doc (`422`, Q5=A), missing non-restricted docs without confirmation (`422`), delete outline doc (`409`), lock outline doc (`422`), concurrent outline vs tree-move/doc-rename goroutines (`412 stale_rev`, 0 deadlocks). (8) **Privacy / RLS**: `0256` restricted doc omitted from outline; **the locking human** applying the shared outline succeeds without `422 outline_missing_nodes` and keeps their restricted doc at its exact sibling position; another user deleting the enclosing folder re-parents the hidden restricted doc to the nearest surviving ancestor without deleting it; cross-tenant blindness. (9) **Undo**: `outline_reshape` -> `outline_undo` restores prior structure, doc/namespace titles, and folder `name`/`title` with `rev + 1`. (10) **Red controls**: planted bugs (skipping outline update on `DocRename`; omitting `doc_kind <> 'namespace_outline'` from `docNodeSelect`; disabling `workspace_doc_item_outline_headings_only`; skipping folder name-swap two-pass; appending restricted nodes at parent end instead of anchor) fail the suite. |
| **Hub API** | `csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline_test.go` | `PUT /v1/workspace/doctree/{outline}/outline-markdown` (`dry_run` + commit), `POST .../undo`, `DELETE /{outline}` -> `409 outline_doc_protected`, `PUT /{outline}/lock` -> `422`, `PATCH /{outline}/items/{item}` `field=body` and image/media/asset upload -> `422 outline_headings_only`, RBAC (`docs.read` cannot reshape `403`; `docs.write` can), structured `422` violations payload (`line`, `code`, `item_id`), `412 stale_rev`, namespace metadata carrying `outline_doc_id`, `GET /v1/workspace/doctree` omitting outline docs. |
| **WUI unit** | `csi-spl-wui/tests/unit/namespace-outline.test.mjs` | Outline link formatting/parsing (`qto:doc/` and `qto:node/`, including `\`, `[`, `]` escaping), non-heading line rejection preview, diff preview counter, line-error mapping, i18n parity + no-raw-text + font/focus gates for new `ws_doctree.outline.*` keys. |
| **WUI E2E (Chrome on generated mock bundle)** | `csi-spl-wui/tests/e2e/namespace-outline.test.mjs` | Desktop (1280 px) and phone (390 px): (1) Opening/clicking a namespace shows its outline doc FIRST (**R3**), even when another doc has a newer `updated_at`. (2) Outline doc view shows headings only — no preamble, no paragraph editor, no Insert picture/table/quote buttons (**R6**). (3) Renaming a doc updates the outline heading immediately (**R2**); renaming the outline updates the namespace title (Q7=A). (4) Dragging/reordering/indenting/renaming in the outline reshapes `QtoFileTree` and persists across reload (**R4**). (5) Markdown edit mode shows preview summary, highlights inline `422` line errors (incl. typed paragraph text) without mutating the tree, and prompts on omitted docs. (6) Undo restores the prior tree. (7) Outline row is pinned first with no Delete menu item and never appears as a loose root doc. |

### 6.2 Build-row table (disjoint file sets)

Each row owns a disjoint set of files so independent lanes can build in parallel once dependencies land.

| Row | Status | Area | Depends on | Target file set (disjoint) | Gate |
|---|---|---|---|---|---|
| **NO-01** | Planned | `rdb` | `namespaces.md` schema row | `csi-spl-rdb/src/sql/postgres/spool-hub/<next>_workspace_doc_namespace_outline.sql` | Migration parses on PG 16; RLS + `one_outline_per_ns` + `not_restricted` + `outline_headings_only` + immutability trigger tests green (`PRE_PUSH_TIER=full`). |
| **NO-02** | Planned | `api/store` | NO-01 | `csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_sync.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_parse.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/namespace_outline_test.go` | All Postgres store tests incl. `tree -> outline -> tree = identity`, headings-only refusal, multi-namespace in-place renumber, folder `name`/`title` rule, Q7 title sync, name-swap, concurrency, `0256` anchor/privacy, undo, and red controls green. |
| **NO-03** | Planned | `api/store` (hooks) | NO-02 | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_docs.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_docs_kinds.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_nodes.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_node_edit.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_node_move.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/store/wsdoc_hub.go` | Wire canonical lock order (`docNodeLockRoot` first), `docNodeSelect` & `wsDocHeadSQL` `doc_kind <> 'namespace_outline'` exclusions, and `syncOutlineFromTree` hooks; existing `workspace_doc*` tests + NO-02 tests green on Postgres. |
| **NO-04** | Planned | `api/hub` | NO-03 | `csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/namespace_outline_test.go`<br>`csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go` (route registration + outline-delete/lock/headings-only guards) | Hub API tests for `outline-markdown`, `undo`, `409`/`422`/`412`, headings-only refusals, and RBAC green; OpenAPI schema updated if exposed. |
| **NO-05** | Planned | `wui/data` | NO-04 | `csi-spl-wui/src/components/workspace-docs/-namespace-outline.ts`<br>`csi-spl-wui/src/components/workspace-docs/-doctree-api.ts`<br>`csi-spl-wui/src/components/workspace-docs/-doctree-mock.ts`<br>`csi-spl-wui/tests/unit/namespace-outline.test.mjs` | Client + mock parity for outline routes + unit tests green; `pnpm run typecheck` green. |
| **NO-06** | Planned | `wui/ui` | NO-05 | `csi-spl-wui/src/components/workspace-docs/NamespaceOutlineEditor.vue`<br>`csi-spl-wui/src/components/workspace-docs/WorkspaceDocsPage.vue`<br>`csi-spl-wui/src/components/workspace-docs/WorkspaceDocView.vue`<br>`csi-spl-wui/src/components/workspace-docs/QtoFileTree.vue`<br>`csi-spl-wui/i18n/locales/*.json`<br>`csi-spl-wui/tests/e2e/namespace-outline.test.mjs` | Chrome e2e on mock bundle (1280 px + 390 px) green; headings-only UI proven; i18n parity/untranslated/raw-text gates + `do_spl_lang_review_gct` green; initial-chunk budget held. |
| **NO-07** | Planned | `orc/export` | NO-04 | `csi-spl-orc/src/bash/run/spl-namespace-wiki-publish.func.sh`<br>`csi-spl-orc/src/bash/tests/spl-namespace-wiki-publish.tst.sh`<br>`csi-spl-api/src/go/spool-hub-api/cmd/spool/doctree_export.go` | Dry-run + fake wiki API test proves parent body (Q6=A), child hierarchy/position order, and `<designated_team_branch>` refusal guard (red control). |

### 6.3 Owner decisions and remaining open questions

#### 6.3.1 Decided by the owner (`HUM-10`)

| Q | Question | Decision | Source |
|---|---|---|---|
| **Q0** | Name of this document | **outline** ("outline", "outline doc", or "namespace outline doc") | Poll `5b2dc31d` = A (`821448df`, `4d8a7cf5`) |
| **Q3** | Sibling order inside an outline-backed namespace | **A**: unified outline order, folders and docs mixed exactly in outline order (`DocNodes` `ORDER BY lft`; drag-and-drop allows any sibling order). | Poll `09e51fe7` (`92e0f01f`) |
| **Q4** | Body / paragraph text under outline headings | **Headings only (overrides A and B)**: holds ONLY the titles of the docs/folders it points to, as headings; NO paragraphs, NO preamble, NO pictures/media, NO code blocks; refuse any non-heading content (**R6**). | Poll `00b2bc48` (`b101db7c`, `e7fc8468`, `aba00224`) |
| **Q5** | Nesting under a document (before `SPL-7158`) | **A**: refuse nesting under a plain leaf doc (`422 outline_parent_is_doc`) until `SPL-7158` lands, then allow automatically. | Poll `00b2bc48` (`e7fc8468`, `aba00224`) |
| **Q6** | Wiki export placement of the outline doc | **A**: outline doc is the body of the namespace's parent wiki page under `<designated_team_branch>`, and its depth-1 headings are child pages directly beneath it. | Poll `00b2bc48` (`e7fc8468`, `aba00224`) |
| **Q7** | Outline doc title vs namespace title | **A**: always in step — renaming either updates the other in the same transaction. | Poll `00b2bc48` (`e7fc8468`, `aba00224`) |

#### 6.3.2 Remaining open questions (Q1–Q2)

1. **Q1 — Removing a heading from the outline doc**: When an author deletes a heading from the outline (in Qto view or Markdown edit) and confirms the prompt, what should happen to the underlying doc or folder?
   - **A (Recommended)**: Move the removed doc/folder to a namespace **Unfiled** (or **Archive**) folder (pinned by `unfiled_folder_id` so it never collides with a user folder) — zero data loss and 100% lossless undo.
   - **B**: Permanently delete the underlying doc/folder (after explicit confirmation listing every affected doc; not recoverable by outline undo).
   - **C**: Always refuse removal from the outline (docs/folders may only be deleted from the tree context menu).

2. **Q2 — Typing a brand-new unlinked heading in the outline**: When an author writes a new heading with no `qto:` target link (e.g., `## New Topic`):
   - **A (Recommended for raw Markdown; explicit "+ New doc / + New folder" button in visual editor)**: Refuse bare unlinked headings on raw Markdown save (`422 outline_heading_unlinked`) so typos never spawn stray empty docs; create new docs/folders via explicit add actions (or an explicit "Create missing docs" confirmation).
   - **B**: Automatically create a new empty doc (or folder if it has subheadings) for every unlinked heading on save and bind the heading to it.

---

## 7. Version log

| Version | Date | Author | Description |
|---|---|---|---|
| v0.1.0 | 2026-12-03 | `a-375` | Initial draft (`SPL-7162`): verified current `0165`/`0157` tree storage, store/API ops, and WUI rendering on `origin/master` (`042ede152`); specified namespace outline storage/lifecycle, Qto item & Markdown shape, two-way sync, WUI first-doc routes, wiki/git export, test plan, disjoint build-row table, and open questions Q1..Q7 (with Q0 name resolved as **outline**). |
| v0.1.1 | 2026-12-03 | `a-375` | Folded R7 review `c-280@sat` findings W1–W4 and notes N2–N5, plus owner poll `00b2bc48` decisions Q4 (`b101db7c`: headings only, no paragraphs/preamble/pictures, refuse non-heading content), Q5=A, Q6=A, and Q7=A (leaving Q1–Q3 open): excluded `doc_kind = 'namespace_outline'` from `docNodeSelect` `UNION ALL` and `wsDocHeadSQL` + defined legacy node-less doc rule (W1); aligned Lock 1 with `0165` tenant root and in-place `[ns_lft, ns_rgt]` subtree renumbering (W2); fixed bidirectional folder `name`/`title` write rule + identity test (W3); anchored `0256`-restricted nodes to their visible predecessor sibling and defined missing-nodes over non-restricted nodes for all callers (W4); added `\` link-label escaping (N2), `unfiled_folder_id` collision guard (N4), and marked namespace URL/API routes as `namespaces.md` dependencies (N5). |
| v0.1.2 | 2026-12-03 | `c-523` | Folded owner decision Q3 = A (poll `09e51fe7`, answer `92e0f01f`: folders and docs mixed, exactly in outline order): §3.2 sibling ordering rule is now decided (`DocNodes` `ORDER BY lft` in an outline-backed namespace; drag-and-drop allows any sibling order); dropped the Option B `422 outline_folder_order` path; Q3 moved from §6.3.2 to §6.3.1 (Q1–Q2 stay open). |

<!-- version: 0.1.2 · updated: 2026-12-03 · last-edit: 2026-12-03T16:52:00Z -->
