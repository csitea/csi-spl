# Spec 120: Qto document tree (workspace file explorer)

Version **v1.0** (2026-10-10), signed (section 10). The panel fold by the editor (seat
s120-claude, c-748) of a-796's draft v0.1 (77ffc9f8c, 54 lines). The four
seat files are under [reviews/](reviews/); section 10 records what each one
changed. The owner answered all three questions (section 11). The tree is a
**nested set** by his decision (msg d44d08f8), against the panel's
recommendation. The rc e6b1652a4 was written for adjacency; rc2 rewrites
sections 4-9 for the nested set; rc3 (4a171b107) makes every shift one
`UPDATE`.

**Amendment v1.1 (draft, 2026-12-03, issue SPL-7158):** adds section 12
(folder as document — a wiki page with children; owner decisions Q1-Q7
folded in section 12.6). Signed sections 0-11 above are unchanged.

## 0. Owner asks (verbatim, HUM-10, t1 topic 91289b0a)

- msg ad20e44a: "Also, this file system becomes kind of a replication of a
  file system, which could be a hierarchical nested set table on its own in
  the database."
- msg a14e799f: "We could design everything to cap it at no more than
  10,000 documents."
- msgs 635c2125 + 500ca8f5: a right-click menu on each document (Delete,
  Edit, more). Lane c-744 builds the menu; this spec gives it the routes
  (section 7).
- msg f5bc3948: remove the existing documents. c-001 does that on t1 prd,
  before the migration (section 6).

## 1. Goals

- The Qto file explorer (the folders and documents of a workspace) gets its
  own tree table in the database (msg ad20e44a), a **nested set** (owner,
  msg d44d08f8), guarded so that it cannot break the way his earlier build
  did (sections 4.3, 5, 9).
- At most **10,000 documents per workspace** (msg a14e799f), enforced by the
  database and answered by the hub with a clear error that the WUI shows.
- The context menu (lane c-744) gets delete, rename and move for documents
  and folders.
- Spec 113's document content (`workspace_doc`, `workspace_doc_item`, rdb
  0157) is unchanged. This spec adds the explorer around it.

## 2. Facts from the code (origin/master, 2026-10-10)

Each comes with the command that checks it.

- F1. **The workspace is the tenant; there is no `workspace_id` column.**
  `grep -n "so there is no separate workspace_id" csi-spl-rdb/src/sql/postgres/spool-hub/0157_workspace_docs.sql`
  -> 1 line. Every column below is `tenant_id` (text, `tenants (tenant_id)`).
- F2. **The explorer today lists at most 200 documents, all at once.**
  `grep -n "docTreeListMax  = 200" csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go`
  -> line 62. `QtoFileTree.vue` draws the whole list as depth-0 rows. At
  10,000 the explorer must load one folder's children at a time.
- F3. **No route deletes a document.**
  `grep -n '"DELETE ' csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go`
  -> 1 line, the item-subtree route. The context menu's Delete and the purge
  both need one (section 7).
- F4. **The hub already answers 413 `doc_too_large`**, for the
  whole-document read limit:
  `grep -n doc_too_large csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_tree.go`
  -> 1. The cap must not reuse 413.
- F5. **Spec 114 (v0.2, not built)** keeps documents private per workspace
  and shares across workspaces by a grant. A shared-in document is another
  tenant's row.
- F6. Prd runs POSTGRES_16:
  `grep -n database_version csi-spl-cnf/csi-spl/all.env.yaml`.

## 3. Tree model: the measurement (input to owner question 1)

The draft quoted spec 113's bench. That bench is for one document's item
tree (fanout 10). The explorer has a different shape: after the migration,
every document sits flat under the root. Both benches are below.

**Spec 113** ([bench/result-2026-10-08.md](../113-workspace-docs-qto/bench/result-2026-10-08.md),
landed 9257ed1e3): PostgreSQL 16.15, n = 5, median, load ~12 on 16 cores,
11,111 items, fanout 10:

| model | insert early | move subtree | read subtree |
|---|---:|---:|---:|
| nested set | 234.4 ms | 215.5 ms | 2.2 ms |
| adjacency + ord | 0.77 ms | 0.98 ms | 5.2 ms |

**Explorer shape** (seat s120-claude-2, [reviews/s120-claude-2.md](reviews/s120-claude-2.md)
section 1.1, SQL in its section 4): throwaway `postgres:16-alpine`, tree
77ffc9f8c, n = 5 after one warm-up, median, load ~27, no RLS and no
triggers, so these are lower bounds. The two shapes:

- **N**: root -> 10 folders -> 10 subfolders -> 100 documents each
  (10,000 documents).
- **F**: 10,000 documents flat under the root.

| op | shape | nested set | adjacency + ord | adjacency, by name |
|---|---|---:|---:|---:|
| create document | N | 366.5 ms | 1.51 ms | 0.15 ms |
| move folder (100 docs) | N | 364.4 ms | 0.66 ms | 0.19 ms |
| move document | N | 486.6 ms | 1.34 ms | 0.15 ms |
| create, first of 10,000 siblings | F | 437.1 ms | 158.7 ms | 0.14 ms |
| read one folder's children (10,000) | F | - | - | 5.43 ms |

How to read it:

- Differences under 2 ms are noise at this load; only the 100-3,000x gaps
  carry a conclusion.
- Speed alone does not rule the nested set out at this cap. About 0.4 s per
  human-driven write is tolerable (seat s120-claude section 2).
- What weighs against the nested set is integrity:
  - Every write renumbers `lft`/`rgt` across up to the whole workspace
    (~20,000 bounds at the cap).
  - Locking is NOT a difference: both models serialise structural writes
    per workspace on the root row (section 5). The nested set holds that
    lock ~0.4 s per write, adjacency ~0.2 ms (seat s120-claude-2's
    objection on the rc, folded in rc2).
  - Its "no gap, no overlap" rule is a full-table scan, never a constraint.
  - That class of failure broke the owner's own build (spec 113 section 3.6,
    defects D1-D9; owner msgs 7370f63e, baad764f).
- **Adjacency ordered by name** (folders first, then alphabetical, as a file
  system shows them) stores no position at all. A write is one row, nothing
  can drift, and the wide-root cost of `ord` (158.7 ms) does not exist.
  A manual order (`ord`) can be added later, forward-only, if the owner asks
  for drag-to-reorder.

**Decision: A, the nested set (owner, msg d44d08f8, verbatim: "1. A stil l ,
because we will add more completely new features , such as the file system
becomes it sown doc for eexample ... in the future").** All four seats
recommended B; the owner chose A for future features, for example the file
system becoming its own document. That use needs document order over the
whole tree, which `lft` gives. Sections 4-9 are written for the nested set.
They carry every integrity guard the panel can add against defects D1-D9 of
spec 113 section 3.6, because those are the failures the owner met in his
own build. The cost the owner accepted: ~0.4 s per structural write at
10,000 documents, with the workspace lock held for that time (section 3
table).

## 4. The table

### 4.1 `workspace_doc_node`

One row per folder and per document, plus one hidden root per workspace
(owner, msg 90b4dc96: "2. A"). A document keeps its header in
`workspace_doc` (0157, unchanged); its node points at it 1:1. Rdb file
`01NN_workspace_doc_node.sql`, the next free number at build time (0164 is
the last today).

```sql
CREATE TABLE workspace_doc_node (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    lft         integer     NOT NULL,
    rgt         integer     NOT NULL,
    parent_id   uuid        NULL,
    kind        text        NOT NULL CHECK (kind IN ('root', 'folder', 'doc')),
    parent_kind text        NULL,
    name        text        NOT NULL DEFAULT '',
    title       text        NOT NULL DEFAULT '' CHECK (length(title) <= 500),
    description text        NOT NULL DEFAULT '' CHECK (length(description) <= 1000),
    doc_id      uuid        NULL,
    doc_count    integer    NOT NULL DEFAULT 0,
    folder_count integer    NOT NULL DEFAULT 0,
    created_by  text        NOT NULL DEFAULT '' CHECK (length(created_by) <= 200),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_node_tenant_id UNIQUE (tenant_id, id, kind),
    CONSTRAINT workspace_doc_node_bounds CHECK (lft >= 1 AND lft < rgt AND (rgt - lft) % 2 = 1),
    CONSTRAINT workspace_doc_node_leaf   CHECK (kind <> 'doc' OR rgt = lft + 1),
    CONSTRAINT workspace_doc_node_root_lft CHECK (kind <> 'root' OR lft = 1),
    CONSTRAINT workspace_doc_node_lft_once UNIQUE (tenant_id, lft) DEFERRABLE INITIALLY DEFERRED,
    CONSTRAINT workspace_doc_node_rgt_once UNIQUE (tenant_id, rgt) DEFERRABLE INITIALLY DEFERRED,
    CONSTRAINT workspace_doc_node_shape CHECK (
        (kind = 'root'   AND parent_id IS NULL     AND doc_id IS NULL     AND name = '')
     OR (kind = 'folder' AND parent_id IS NOT NULL AND doc_id IS NULL     AND length(name) BETWEEN 1 AND 255)
     OR (kind = 'doc'    AND parent_id IS NOT NULL AND doc_id IS NOT NULL
         AND name = '' AND title = '' AND description = '')),
    CONSTRAINT workspace_doc_node_parent_kind CHECK (
        (parent_id IS NULL) = (parent_kind IS NULL) AND parent_kind IN ('root', 'folder')),
    CONSTRAINT workspace_doc_node_cap        CHECK (doc_count BETWEEN 0 AND 10000),
    CONSTRAINT workspace_doc_node_folder_cap CHECK (folder_count BETWEEN 0 AND 1000),
    CONSTRAINT workspace_doc_node_parent_fk FOREIGN KEY (tenant_id, parent_id, parent_kind)
        REFERENCES workspace_doc_node (tenant_id, id, kind),
    CONSTRAINT workspace_doc_node_doc_fk FOREIGN KEY (tenant_id, doc_id)
        REFERENCES workspace_doc (tenant_id, id) ON DELETE CASCADE
);
CREATE UNIQUE INDEX workspace_doc_node_one_root ON workspace_doc_node (tenant_id) WHERE kind = 'root';
CREATE UNIQUE INDEX workspace_doc_node_one_place ON workspace_doc_node (doc_id) WHERE doc_id IS NOT NULL;
CREATE UNIQUE INDEX workspace_doc_node_folder_name
    ON workspace_doc_node (tenant_id, parent_id, lower(name)) WHERE kind = 'folder';
CREATE INDEX workspace_doc_node_children ON workspace_doc_node (tenant_id, parent_id, lft);
```

Why each piece:

- **`lft`, `rgt`: the nested set the owner chose.** A node's subtree is
  every row with `lft` between its `lft` and `rgt`. Its ancestors are the
  rows whose interval encloses it. Document order over the whole tree is
  `ORDER BY lft`.
- **`parent_id` is kept beside the bounds.** The sibling project guessed the
  parent from `level` and `min(rgt)` (defect D1). Here the parent is a
  column with an FK, and the commit check (4.3) proves it agrees with the
  bounds.
- **The bound CHECKs are what a row can hold alone.** They cover
  `lft < rgt`, an odd width, a document of width 1 (a leaf: the sibling's
  width-4 leaf, D2, is refused), and the root at 1. NOT NULL everywhere is
  D9.
- **`lft` and `rgt` are each unique per workspace, deferred.** A shift
  rewrites many rows in several statements, so uniqueness is checked at
  commit.
- **The parent FK carries the tenant and the parent's kind.** A node hangs
  only under a root or folder of its own workspace (FK checks bypass RLS,
  spec 113 seat 5, measured). Its action is NO ACTION, checked at statement
  end, so a subtree deleted in one statement passes (section 5).
- **Name, Title and Description** (owner, msg 2b5a1ad4: "when using the
  nested set it could contain anything , but let's use for now Name , Title
  and Descrption").
  - A folder carries all three. `name` is the explorer label, unique per
    parent and case-insensitive. `title` is an optional longer heading (''
    = show the name). `description` is plain text up to 1,000 characters,
    the same limit as 0164's document description.
  - A document node keeps all three empty, because they already live on
    `workspace_doc` (`title`; `description` from 0164). One place, no drift:
    the explorer shows the document's own title.
  - "It could contain anything" later: a further column is a forward-only
    migration, and the nested set is unaffected.
- **The root row** holds the counters (4.2) and is the workspace lock
  (section 5).

### 4.2 The caps

| what | cap | where |
|---|---|---|
| documents per workspace | **10,000** (owner, msg a14e799f) | `doc_count` on the root, `workspace_doc_node_cap` |
| folders per workspace | 1,000 (panel proposal, section 11 item 4) | `folder_count` on the root, `workspace_doc_node_folder_cap` |
| folder depth | 32 (panel proposal) | the commit check (4.3) |

At the caps a workspace holds at most 11,001 nodes, so `rgt` is at most
22,002.

- **DB, the authority.** A row trigger `AFTER INSERT OR DELETE ON
  workspace_doc_node` keeps the root's counters with
  `UPDATE .. SET doc_count = doc_count ± 1` (folders: `folder_count`).
  - Every op already holds the root row (section 5), so two creates queue on
    it, and the second's CHECK fails at 10,001.
  - A `count(*)` trigger (the draft) races: two transactions at 9,999 both
    pass it.
  - A move never changes a counter. A subtree delete decrements once by k.
- **Hub, the fast path.** A create reads the counter first and at the cap
  answers **409 `doc_cap_reached`** `{limit: 10000, count}`. It also maps
  the DB's `check_violation` on `workspace_doc_node_cap` to the same 409, so
  a race that slips past the read gets the right answer, not a 500.
  Folders get 409 `folder_cap_reached`. The cap is never 413 (F4).
- **WUI.**
  - The new-document dialog and the context menu's New document show the
    409 inline and keep the dialog open: "This workspace has reached its
    10,000-document limit. Delete documents to add new ones."
  - The text is one i18n key in every locale, reviewed last by agy (language
    rule).
  - From 9,000 documents on, the explorer footer shows `n / 10,000`.

### 4.3 Invariants and how the DB holds them

A nested set's main invariant cannot be a constraint: the bounds of a
workspace must be exactly 1..2n, properly nested, and agree with
`parent_id`. So the DB checks it at commit, once per workspace per
transaction, by a full ordered pass. That is D3 of spec 113 section 3.6: the
sibling's own seeded tree broke the invariant and nothing noticed.

| invariant | held by |
|---|---|
| one root per workspace, at `lft = 1` | `workspace_doc_node_one_root` + `root_lft` CHECK + the commit check (root `rgt = 2n`) |
| bounds well formed per row | `workspace_doc_node_bounds`, `_leaf` CHECKs |
| no bound used twice | `_lft_once`, `_rgt_once` (deferred UNIQUE) |
| bounds are exactly 1..2n, properly nested, no crossing; the enclosing interval of each node is its `parent_id`; depth <= 32 | deferred constraint trigger `workspace_doc_node_ns` (below) |
| a parent is a root or folder of the same workspace | parent FK (tenant, id, kind) |
| every `workspace_doc` has exactly one node | `workspace_doc_node_one_place` + deferred trigger `workspace_doc_node_required` (AFTER INSERT ON workspace_doc, the 0157 `root_required` pattern) |
| counters = real counts | the counter trigger; also `do_spl_doc_tree_check` (section 6) |

**`workspace_doc_node_ns`**, a deferred constraint trigger AFTER INSERT OR
UPDATE OF lft, rgt, parent_id OR DELETE:

1. Lock the workspace's root row `FOR UPDATE`. A writer that skipped the
   lock waits here (D4).
2. Run once per workspace per firing statement. It uses the
   statement-stamped transaction-local key of 0157's
   `workspace_doc_item_tree`, so a 10,000-row shift checks once, not 10,000
   times.
3. Walk every bound of the workspace in order: the `lft` and `rgt` of each
   node, `ORDER BY bound`, with a stack:
   - **On an `lft`:** the bound must be the previous bound + 1. The stack's
     top must be the node's `parent_id` (an empty stack only for the root).
     Push the node; the stack depth must stay <= 33 (the root plus 32
     levels).
   - **On an `rgt`:** the bound must be the previous bound + 1, and the
     stack's top must be this node. Pop it.
   - **At the end:** the stack is empty, and the last bound is 2 x
     `count(*)`.
4. Any break raises `check_violation` with `CONSTRAINT =
   'workspace_doc_node_ns'`, naming the node and the bound. The whole
   transaction rolls back, so a broken shift is never committed.

The pass reads at most 22,002 bounds from the `(tenant_id, lft)` index. Its
cost is measured in T11 and added to the ~0.4 s write.

## 5. Operations

Every structural op is ONE transaction in the store. It locks the
workspace's root row `FOR UPDATE` first, then does the arithmetic below
with pgx bind parameters (never SQL text built from ids, D7). Every op ends
in one of four outcomes: done, a 4xx refusal, 412 stale, or a 500 with the
check's constraint name logged. Nothing is swallowed (D6).

**Every shift is ONE `UPDATE` that sets `lft` and `rgt` together with
`CASE`. There is no negation and no two-step shift.** The 4.1 CHECKs are
immediate, so a row must be valid after every statement. Seat
s120-claude-2 measured the textbook forms in `postgres:16-alpine` against
the 4.1 DDL (objection on rc2, n = 1 each):
- `rgt + 2` then `lft + 2` fails `_leaf` on a document to the right;
- the move's negate step fails `_bounds`.

Spec 113 seat 5 #13 found the same trap for `ord`. Only the deferred
UNIQUEs and the `_ns` commit check may see an intermediate state. In the
table, `r` = P.rgt and `w` = X's width = `X.rgt - X.lft + 1`. Every `WHERE`
also carries `tenant_id = $tenant`.

| op | the nested-set write (`w` = subtree width = `rgt - lft + 1`) | refusals |
|---|---|---|
| create document / folder under P (a folder: `{name, title, description}`) | append as P's last child: `UPDATE .. SET lft = lft + CASE WHEN lft > r THEN 2 ELSE 0 END, rgt = rgt + 2 WHERE rgt >= r`; then insert `(r, r + 1)` (P is now `(.., r + 2)`). Seat s120-claude-2 measured this form passing the CHECKs. A document create also inserts `workspace_doc` and its 0157 root item, same transaction | 409 `doc_cap_reached`, `folder_cap_reached`, `name_taken`, depth |
| edit folder | `UPDATE name, title, description`; no bounds change | 409 `name_taken`; 400 over a length limit |
| rename document | the existing `PATCH /v1/workspace/doctree/{doc}` (title, rev-checked); no bounds change | 412 stale rev |
| move X under P (as last child) | refuse if `X.lft <= P.lft <= X.rgt` (into its own subtree) and a no-op if P is already X's parent. Then ONE statement for both columns (shown for `lft`; `rgt` is the same with `rgt`), which also sets `parent_id` and `parent_kind` when `id = X`. **Right** (`r > X.rgt`): `lft = CASE WHEN lft BETWEEN X.lft AND X.rgt THEN lft + (r - X.rgt - 1) WHEN lft > X.rgt AND lft < r THEN lft - w ELSE lft END`, over rows with a bound in `[X.lft, r - 1]`. **Left** (`r < X.lft`): `lft = CASE WHEN lft BETWEEN X.lft AND X.rgt THEN lft - (X.lft - r) WHEN lft >= r AND lft < X.lft THEN lft + w ELSE lft END`, over rows with a bound in `[r, X.rgt]`. Worked by the editor on two 4-node trees (right: A(2,3) under B(4,7) gives B(2,7), C(3,4), A(5,6); left: A(6,7) under B(2,5) gives B(2,7), C(3,4), A(5,6)), to be proven by T2b. Counters unchanged | 409 `move_into_own_subtree`; 400 parent is a document; 409 depth |
| delete document X | `DELETE FROM workspace_doc` (0157 cascades items and rev log, the node cascades by `doc_id`), then close the gap in one statement: `lft = lft - CASE WHEN lft > X.rgt THEN 2 ELSE 0 END, rgt = rgt - 2 WHERE rgt > X.rgt` | 404 |
| delete folder, empty | delete the node, close the gap as for a document | - |
| delete folder, not empty | **409 `folder_not_empty` `{folders, documents}`** unless `?recursive=1` | - |
| delete folder, `?recursive=1` | (1) the subtree is `lft BETWEEN X.lft AND X.rgt`, no recursion; (2) delete those documents' `workspace_doc` rows (cascade); (3) delete the subtree's folders in ONE statement (NO ACTION FK passes at statement end); (4) close the gap in one statement: `lft = lft - CASE WHEN lft > X.rgt THEN w ELSE 0 END, rgt = rgt - w WHERE rgt > X.rgt`; one hub log line with actor and counts | - |
| delete root | never: refused by the store; the one-root index and the commit check hold it | 400 |

**Order shown in the explorer.** The tree's own order is `lft`: a new node
is appended as its parent's last child, and a move appends too. The
explorer shows a folder's children folders first, then by name (the file
system view, sorted at read). `?order=tree` returns `lft` order, which is
what the future "file system as its own doc" view will read (owner, msg
d44d08f8). A rename never moves bounds.

**Re-order (2026-10-14, SPL-1873).** The owner asked for the drag-to-reorder
that section 3 left for later (t1 1a9a14b6, msg 32d5ea87: "enable drag and
drop aka re-order of files within folders in the qto file explorer"). No
`ord` column was needed: the order is `lft` itself. The move takes an
optional place, `{parent, before}` or `{parent, after}` naming a child of
`parent`; the node's `lft` goes to that sibling's `lft` (before) or one past
its `rgt` (after), by the same one-`UPDATE` shift. A place under the node's
own parent only re-orders it; a place it already holds is a no-op. `/nodes`
now lists folders first, then documents, each in `lft` order (a document of
an older hub, without a node, last, by title; since SPL-7489, 2026-12-08,
folders and documents are mixed in `lft` order, spec 137 Q3 = A), so a new node shows last and a
re-order survives a reload. The explorer drags a row onto the gap between two
siblings, or onto a folder to move it in; Alt+Up / Alt+Down move the focused
row within its folder.

**Concurrency.** All structural writes of one workspace queue on its root
row, each holding it ~0.4 s at 10,000 documents (section 3). Two people
creating at once wait at most about one write each. Reads never take the
lock.

There is no trash in v1.0. The WUI confirms every delete, and for a
non-empty folder it shows the counts.

**Spec 114 sharing.** A document shared into workspace B stays a node of
its own workspace A only; the composite FKs make a cross-tenant node
impossible. B's explorer may show shared documents in a virtual "Shared
with this workspace" group, read through spec 114's own call, never as a
row of B's tree. From B, moving, renaming or deleting a shared document is
refused. The node table gets no 114 share policy.

## 6. Migration from today's `workspace_doc`

Order, each step deployed on dev and prd before the next:

1. **The t1 purge** on prd (msg f5bc3948, c-001). t1 then has 0 documents.
   Every other workspace keeps its rows, so the migration still handles them.
2. **rdb, forward-only, one transaction:**
   1. Create the table, indexes, the counter trigger, the `_ns` commit check
      and RLS.
   2. Refuse, naming the tenants, if any workspace holds more than 10,000
      documents: `SELECT tenant_id, count(*) FROM workspace_doc GROUP BY 1 HAVING count(*) > 10000`
      must return 0 rows. The build lane reads the prd count first, operator
      scope, read-only.
   3. Per tenant with documents, number them `i = row_number() OVER
      (PARTITION BY tenant_id ORDER BY created_at, id)`. Insert the root
      `(lft 1, rgt 2n + 2)` and each document under it at
      `(lft 2i, rgt 2i + 1)`, all in one `INSERT .. SELECT`. This is
      deterministic, and the commit check verifies it.
   4. Set the root's `doc_count` and assert it equals the count.
3. **The hub** that writes nodes. The store's `DocCreate` inserts the node
   in the same transaction as the document. New workspaces get their root
   `(1, 2)` lazily, on the first create, under `ON CONFLICT DO NOTHING` on
   the one-root index.
4. **rdb, the second migration:** the deferred `workspace_doc_node_required`
   trigger, only once step 3 is live on dev and prd. An older hub still
   creates a document without a node and would fail at commit.
5. **The WUI** switches the explorer to the per-folder route (section 7).

`do_spl_doc_tree_check` (spec 113 section 3.4) gains the node checks: the
same ordered pass as `_ns`, plus every document has one node and the
counters equal the counts. It runs under operator scope and exits 2 on 0
tenants. `do_spl_doc_tree_repair` gains a node rebuild: renumber `lft`/`rgt`
from `parent_id` by a depth-first walk in the current `lft` order. It is
the recovery for a broken nested set, because `parent_id` is the source
of truth.

## 7. Hub API (the explorer and the context menu)

Under the existing `/v1/workspace/doctree` prefix, with the same caller rule
(`docTreeCaller`): `docs.read` for GET, `docs.write` for the rest. The
412/404/422 mapping is today's.

| route | body / query | answers |
|---|---|---|
| `GET /v1/workspace/doctree/nodes` | `?parent=` (none = root), `?order=name` (default) or `tree`, keyset `?after=`, limit 200 | one folder's children: `{id, kind, name, title, description, doc, child_count, restricted}` (`restricted`: the document is locked to the caller, SPL-9823) (for a document, its `workspace_doc` title and description) (`child_count` from the parent_id index); the explorer's only list call (F2) |
| `GET /v1/workspace/doctree/nodes/{node}/path` | | the ancestors (`lft < n.lft AND rgt > n.rgt ORDER BY lft`): the breadcrumb, and opening a document deep in the tree |
| `GET /v1/workspace/doctree/nodes/{node}/subtree` | `?limit=` | the whole subtree in `lft` order, one range scan |
| `POST /v1/workspace/doctree` | gains optional `parent` | 201; 409 `doc_cap_reached` |
| `POST /v1/workspace/doctree/folders` | `{parent, name, title?, description?}` | 201; 409 `name_taken`, `folder_cap_reached`, depth |
| `PATCH /v1/workspace/doctree/folders/{folder}` | any of `{name, title, description}` | 200; 409 `name_taken`; 400 over a length limit |
| `POST /v1/workspace/doctree/nodes/{node}/move` | `{parent}`, optional `before` or `after` (a child of `parent`, section 5 "Re-order") | 200; 409 `move_into_own_subtree` / `not_a_sibling`; 400 parent is a document, or both `before` and `after` |
| `DELETE /v1/workspace/doctree/{doc}` | | 204; the context menu's Delete for a document (closes F3) |
| `DELETE /v1/workspace/doctree/folders/{folder}` | `?recursive=1` | 204; 409 `folder_not_empty {folders, documents}` |

The existing `GET /v1/workspace/doctree` (max 200) stays for the CLI, the
omnibox and search; the explorer stops using it. Lane c-744's menu calls the
`DELETE` routes above once they exist and does not grow a second delete path.

## 8. RLS

On `workspace_doc_node`, the 0157 shape:

- ENABLE **and FORCE** row level security;
- `tenant_scope` with `tenant_id = NULLIF(current_setting('app.tenant_id', true), '')`
  in USING and WITH CHECK;
- `operator_scope`.

The store reaches the table only through `inTenant` / `asOperator`. Runtime
grants go in `spool-hub-roles/runtime-grants.sql`.
`TestRLSCoversEveryTenantTable` and `TestCrossTenantEveryTable` pick the
table up by its `tenant_id` column. The shifts touch only the session's
tenant, and `WHERE tenant_id = $tenant` is written on every shift as well,
so a missed RLS session setting cannot shift another workspace.

## 9. Tests

Store and migration tests run on Postgres (`PRE_PUSH_TIER=full`).

| id | what | fails when |
|---|---|---|
| T1 store | create, rename, move and delete for folders and documents; after each, the bounds are 1..2n and agree with `parent_id`; a recursive delete removes the documents, their items and rev logs (counts before and after) | a row survives, a count is off, or a bound is wrong |
| T2 nested-set controls | each planted break must make the commit check raise `workspace_doc_node_ns`: a gap (one `rgt - 1`), an overlap (two siblings crossing), a `lft/rgt` off by one, a node whose `parent_id` disagrees with its enclosing interval, depth 33 (the spec 113 bench's control pattern) | any planted break commits |
| T2b every op against the real DDL | each section 5 op (create, edit, move left, move right, move a folder with children, delete a document, delete an empty folder, recursive delete), with nodes on both sides of the target, run against the full 4.1 DDL (immediate CHECKs, deferred UNIQUEs, `_ns`), never against the bench tables. Expected bounds are asserted after each op. **Control:** the two-statement create and the negate-step move must fail on `_leaf` / `_bounds` | any op returns an error on a valid tree, or the controls pass |
| T3 leaf / width | raw SQL inserting a document with `rgt = lft + 3` (the sibling's D2) is refused by `_leaf`; a node under a `doc` is refused by the parent FK | it commits |
| T4 cap | bulk-insert 10,000 documents in one workspace, then the 10,001st: the DB raises `workspace_doc_node_cap` and the hub answers 409 `doc_cap_reached`; delete one and the next create succeeds; the same for 1,000 folders | 201 or 500 |
| T5 cap race | at 9,999, two concurrent creates: exactly one 201 and one 409, and counter = `count(*)` = 10,000 | both commit |
| T6 lock | two concurrent moves in one workspace, one of them through raw SQL that skips the store's lock: the second waits at the commit check's root lock, and the result passes T1's bound check | a broken tree commits |
| T7 RLS negative | as the runtime login (non-owner, so FORCE binds): tenant a sees 0 of b's nodes; a node with `tenant_id = a` and b's parent or doc id is refused by the FK; a move into b's folder is 404; a shift in a never changes b's bounds (md5 of b's bounds before and after); an unscoped session sees 0 rows. **Control:** an FK without the tenant column lets the cross-tenant insert through | any cross-tenant read or write, or the control passes |
| T8 property | 1,000 random ops (spec 113 section 3.5 pattern), after each: the ordered pass is clean, every document has one node, counters = counts; then `do_spl_doc_tree_repair` on a planted break restores a clean tree from `parent_id` | any invariant breaks, or repair fails |
| T9 migration | in the `workspace-docs-migration.tst.sh` style: bounds 1..2n, each document one node, `doc_count` = count; a workspace at 10,001 makes the migration refuse with its id | a silent pass |
| T10 hub + WUI | the section 7 routes with their 4xx codes; `docs.read` refused on writes. WUI e2e (mock bundle): expanding a folder loads only its children; the context menu's Delete; the non-empty-folder confirm with counts; the cap message | a wrong status, or a message is missing |
| T11 timing | the real ops (RLS + triggers + commit check) at 10,000 documents in shapes N and F, n = 5, printed with the load. Budget: **1 s** per structural write, the owner-accepted cost (section 3: 0.37-0.49 s without the check). Reads (children, path, subtree) stay under 50 ms | a write over 1 s or a read over 50 ms |

## 10. Panel and consensus

Seats, all signed against 77ffc9f8c, each commit touching only its own file
(`git show --stat <sha>`, checked by the editor):

| seat | agent | commit | file |
|---|---|---|---|
| s120-claude (editor) | c-748 | 8b8defb98 | [reviews/s120-claude.md](reviews/s120-claude.md) |
| s120-claude-2 | c-749 | c699d0dee | [reviews/s120-claude-2.md](reviews/s120-claude-2.md) |
| s120-mistral | m-750 | 23a3b4691 | [reviews/s120-mistral.md](reviews/s120-mistral.md) |
| s120-agy | a-797 | f1e285629 | [reviews/s120-agy.md](reviews/s120-agy.md) |

**The tree model was the owner's, not the panel's.** All four seats
recommended adjacency (B). The owner chose the nested set (A, msg d44d08f8),
for future features: the file system becoming its own document. The rc
(e6b1652a4) was written for B; v1.0-rc2 rewrites sections 3-9 to A and
keeps every guard the seats asked for.

**Agreed by all four** (in the spec as drafted, or extended):

- its own tree table; a single hidden root per workspace (owner confirmed,
  msg 90b4dc96);
- RLS in the 0157 shape with tenant-carrying composite FKs;
- the migration runs after the t1 purge and puts today's documents under
  the root;
- the cap is enforced in both the hub and the DB, with a WUI message.

**Changed from the draft, and settled by the panel** (who raised it; why it
holds):

| point | draft / some seats | settled | raised by | why |
|---|---|---|---|---|
| tenant column | `workspace_id` (draft, mistral) | `tenant_id` text | claude, claude-2 | F1: the column does not exist |
| cap status | 413 (draft, mistral, agy) | 409 `doc_cap_reached` | claude, claude-2 | 413 is a body-size status and is already `doc_too_large` (F4) |
| cap check | deferred `count(*)` trigger (draft, mistral, agy) | counter on the root row under a CHECK | claude, claude-2 | `count(*)` races under READ COMMITTED; T5 |
| non-empty folder delete | cascade (mistral, agy) | 409 unless `?recursive=1`, the WUI confirms with counts | claude, claude-2 | an unconfirmed cascade loses up to 10,000 documents on one click |
| parent FK action | CASCADE (mistral) | NO ACTION, subtree delete in one statement | claude-2 | a cascade bypasses the confirm |
| document is a leaf | not held (all) | parent FK on `(tenant, id, kind)` + `_leaf` CHECK | claude-2, editor (A) | no trigger needed |
| nested-set guards (A) | none (the draft rejected A) | `parent_id` kept, root lock, deferred unique bounds, the ordered commit check, repair from `parent_id` | editor, from seat s120-claude section 2 and spec 113 D1-D9 | the owner's own build broke without them |
| nested-set shifts | two statements and a negate step (rc2, textbook) | one `UPDATE` per shift with `CASE`, no negation; T2b runs every op on the real DDL | claude-2 (objection on rc2, measured) | the immediate CHECKs refuse the intermediate rows: every op with nodes to its right was a 500 |
| lock as an argument | "every write locks the whole workspace" was put as a cost of A only (rc) | both models lock per workspace; A holds the lock ~0.4 s, B ~0.2 ms | claude-2 (objection on the rc) | section 5 locks the root under B too; corrected in the owner post as well |
| folder cap, depth | none | 1,000 folders, depth 32 | claude, claude-2 | bounds `rgt`, the lazy reads and the walk; stated to the owner (11.4) |
| list route | the flat list | per-folder `GET .../nodes` | claude, claude-2 | F2: a 200-row list vs a 10,000 cap |
| document delete route | none | `DELETE /v1/workspace/doctree/{doc}` | claude, claude-2 | F3 |
| shared documents | not covered | a virtual group, never a node | claude, claude-2 | F5 |
| node-required trigger | n/a | second migration, after the hub | claude | an older hub would fail at commit |
| route shape | `/api/workspace/:id/...` (mistral, agy) | under `/v1/workspace/doctree` | claude, claude-2 | the hub's existing prefix; the tenant comes from the caller, never the URL |
| folder fields | name only (draft, all seats) | name, title, description | the owner (Q3) | msg 2b5a1ad4 |
| sibling order | `ord` (draft, mistral, agy) | `lft` order in the tree; the explorer sorts by name at read | claude, claude-2; A by the owner | under A the order is `lft` itself, no `ord` column |

Editor's note on the seats: the mistral file's signature is on line 3, not
line 1 (`git show 23a3b4691:csi-spl-doc/specs/120-qto-doc-tree/reviews/s120-mistral.md | head -3`).
Its content is signed against 77ffc9f8c, so it is accepted as is.

**Signatures.** Each rc went to every seat, and an objection was folded
before the next rc:

| seat | rc e6b1652a4 | rc2 d991d633a | rc3 4a171b107 (= v1.0 content) |
|---|---|---|---|
| s120-claude (editor) | signed | signed | signed |
| s120-claude-2 | object: 11.1 lock (folded in rc2) | object: 5 shifts (folded in rc3) | **signed**: its own run of the section 5 move forms on the 4.1 DDL, 10 nodes, 8 moves, 8/8 clean |
| s120-mistral | signed | signed | **signed** |
| s120-agy | - | - | **signed by file, retired**: a-797 retired at 09:38:34Z, before the first request; its review f1e285629 is folded (c-001, `registry.retired.tsv`) |

v1.0 differs from rc3 only in this table and the version line.

## 11. Owner questions

1. **The tree model: nested set or adjacency?** **Answered: A, the nested
   set** (msg d44d08f8, verbatim: "1. A stil l , because we will add more
   completely new features , such as the file system becomes it sown doc
   for eexample ... in the future").
   - What was asked: A, nested set: create 366-437 ms, move 364-487 ms at
     10,000 (n = 5), one missed shift breaks the hierarchy. B, adjacency:
     0.14-0.19 ms per write, the database enforces the tree. Both lock per
     workspace; A holds the lock ~0.4 s, B ~0.2 ms.
   - Every seat recommended B, and the owner chose A. Sections 4-9 build A
     with the guards in 4.3, 5 and 9.
2. **Root: one hidden root per workspace, or several top-level nodes?**
   **Answered: A, one hidden root** (msg 90b4dc96, verbatim: "2. A").
3. **What does a folder carry?** **Answered: Name, Title and Description**
   (msg 2b5a1ad4, verbatim: "3. when using the nested set it could contain
   anything , but let's use for now Name , Title and Descrption").
   - The seats had recommended a name only (A). The owner chose three
     fields now, and more later. Section 4.1 adds `title` and `description`
     to the folder.
4. **For the record, not a question:** beside your 10,000 documents, the
   panel caps a workspace at 1,000 folders and 32 levels of depth. Say
   otherwise if you want different limits.

---

## 12. Amendment v1.1 (draft): Folder as document (a wiki page with children)

Status: **v1.1 draft — owner decisions Q1-Q7 folded** (2026-12-03, issue SPL-7158).
Owner ask (HUM-10, topic `283e1d2c`, msgs `863bfa25`, `caeff238`, `4dd34344`,
polls `53466831` and `d47609e6`, answers `d846e392`, `9e7ab705`, `65ffdbb6`):
a Qto folder must be viewable and editable as a document, like a wiki page
with children, so a wiki tree mirrors 1:1 into Qto (blocking the docs-move
epic; interim convention until this ships: a folder's first child document
stands for the folder).

Scope boundary (owner order `4dd34344`): this amendment covers **folder as
document** only. Qto namespaces, namespace nesting, and per-namespace table
of contents are specified separately — see the namespaces spec (separate
lane).

### 12.1 Today, measured (`origin/master`)

Every symbol, constraint, trigger, and function cited below was verified on
`origin/master` by function/symbol name.

#### 12.1.1 Database schema (`csi-spl-rdb/src/sql/postgres/spool-hub/`)

- **`0165_workspace_doc_node.sql` and `0349_workspace_doc_namespace.sql`**:
  - `0349` made `workspace_doc_node` per `(tenant_id, namespace_id)`.
  - `kind IN ('root', 'folder', 'doc')` and nullable `doc_id uuid NULL`.
  - `workspace_doc_node_leaf`: `CHECK (kind <> 'doc' OR rgt = lft + 1)` — a `doc` node is strictly a leaf (no children).
  - `workspace_doc_node_shape`: `kind = 'folder'` requires `doc_id IS NULL`; `kind = 'doc'` requires `doc_id IS NOT NULL AND name = '' AND title = '' AND description = ''`; `kind = 'root'` requires `doc_id IS NULL`.
  - `workspace_doc_node_parent_kind` and `workspace_doc_node_parent_fk`: `parent_kind IN ('root', 'folder')` — a `doc` node can never have children.
  - `workspace_doc_node_doc_fk`: `FOREIGN KEY (tenant_id, namespace_id, doc_id) REFERENCES workspace_doc (tenant_id, namespace_id, id) ON DELETE CASCADE` — deleting a `workspace_doc` cascades to deleting its `workspace_doc_node` row.
  - `workspace_doc_node_one_place`: `UNIQUE (doc_id) WHERE doc_id IS NOT NULL` — each `workspace_doc` belongs to at most one node.
  - `workspace_doc_node_folder_name`: `UNIQUE (tenant_id, namespace_id, parent_id, lower(name)) WHERE kind = 'folder'`.
  - `workspace_doc_node_fixed` trigger: forbids changing `kind`, `tenant_id`, or `namespace_id`.
  - `workspace_doc_node_count` trigger: fires `AFTER INSERT` and `AFTER DELETE` only, grouped by `(tenant_id, namespace_id)`; counts `kind = 'doc'` into `doc_count` (cap 10,000, `workspace_doc_node_cap`) and `kind = 'folder'` into `folder_count` (cap 1,000, `workspace_doc_node_folder_cap`). It does not fire on `UPDATE OF doc_id` and does not count a `doc_id` on a folder row.
  - `workspace_doc_node_ns` deferred constraint trigger: validates 1..2n bounds, `parent_id` enclosure, and depth <= 32 per `(tenant_id, namespace_id)`.
- **`0192_workspace_doc_acl.sql`**: `workspace_doc_acl` binds grants to `(tenant_id, node_id)` and `workspace_doc_acl_effect` walks `up.lft <= n.lft AND up.rgt >= n.rgt`.
- **`0256_workspace_doc_restricted_to_human.sql`**: `human_lock` RESTRICTIVE policy sits on `workspace_doc`, `workspace_doc_item`, and `workspace_doc_rev_log`, intentionally NOT on `workspace_doc_node` so nested-set renumbering still sees every row.
- Migration number: **the next free number, claimed when built** via `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next` (never a fixed number).

#### 12.1.2 Hub store and API (`csi-spl-api/src/go/spool-hub-api/`)

- **Store (`internal/store/`)**:
  - `workspace_doc_nodes.go`: `DocFolderCreate` creates a `kind = 'folder'` row with `doc_id = NULL`. `docNodeParentOf` and `docNodeIsFolder` refuse `kind == "doc"` as parent (`ErrDocNodeParentDoc`). `docNodeSelect` already sorts by pure `lft` mixed order (`ORDER BY 10 NULLS LAST, 2 DESC, 7, 6, 1`, SPL-7489), returns an 11th column `d.restricted_to_human IS NOT NULL` (`Restricted`, SPL-9823), filters `AND (n.doc_id IS NULL OR d.id IS NOT NULL)` (which still needs `n.kind = 'folder' OR ...`), and its `child_count` subquery `(c.doc_id IS NULL OR c.doc_id IN (SELECT v.id FROM workspace_doc v))` needs `c.kind = 'folder' OR ...` so a folder with a restricted page is still counted. `DocNodes` delegates to `DocNodesIn` (SPL-7207), which copies `d.title`/`d.description` only when `n.Kind == "doc"`.
  - `workspace_doc_node_edit.go`: `DocFolderEdit` updates `name`, `title`, `description`. `DocFolderDelete` counts `kind = 'folder'` and `kind = 'doc'` in `lft BETWEEN $2 AND $3` and refuses `!recursive && (out.Folders > 1 || out.Documents > 0)`. `docNodeSubtreeDelete` deletes `workspace_doc` rows only for `kind = 'doc'`, then deletes the subtree nodes and closes gap `rgt - lft + 1`.
  - `workspace_doc_node_move.go`: `DocNodeMoveAt` (`docNodeMoveTx` / `docNodeMoveSQL`) shifts `lft`/`rgt` and updates `parent_id`/`parent_kind` in one `UPDATE`. `docNodeMoveSlot` already accepts any child of `parent` as `before`/`after` regardless of `kind`.
  - `workspace_docs.go`: `docCreate` inserts `workspace_doc`, its hidden root item, and a `kind = 'doc'` node.
  - `workspace_docs_kinds.go`: `DocDelete` + `docNodeGapOpen` (looks up `rgt` by `doc_id`) + `docNodeGap.close` rely on `ON DELETE CASCADE` from `workspace_doc` and always close a gap of `2`. `DocRename` updates `workspace_doc.title`.
  - `wsdoc_hub.go` (`DocHead` struct, `DocList`, `DocHeadOf`, `DocSearch`) and `search_docs_postgres.go` (`SearchDocs`) query `workspace_doc` and `workspace_doc_item` directly without filtering on `workspace_doc_node.kind`. `DocHead` has no `FolderID` field yet.
  - All `DELETE FROM workspace_doc` writers in `csi-spl-api`, `csi-spl-orc`, and `csi-spl-rdb`: `DocDelete` (`workspace_docs_kinds.go`), `docNodeSubtreeDelete` (`workspace_doc_node_edit.go`), `dropSrcDocs` (`channel_move_docs_postgres.go`, with `srcDocNodes`), `DocNamespaceDelete` (`workspace_doc_namespace.go`, deleting `workspace_doc` before `workspace_doc_node`), and `do_spl_workspace_docs_purge` (`csi-spl-orc/src/bash/run/spl-workspace-docs-purge.func.sh`). All five currently delete `workspace_doc` before `workspace_doc_node` and assume every matched node is a width-2 leaf deleted by `ON DELETE CASCADE`. A sixth `DELETE FROM workspace_doc` exists in SQL trigger `workspace_doc_translation_drop_doc` (`0410_workspace_doc_translation.sql`); `docTranslationCopy` (`workspace_doc_translation.go`) creates translation documents without a `workspace_doc_node` row, so B6's `NO ACTION` FK does not break it.
- **Hub API (`internal/hub/`)**:
  - `wsdoc_tree.go` (`routeDocTree`) and `wsdoc_tags.go` (`routeDocTags`): mount `GET/POST /v1/workspace/doctree`, `GET /nodes`, `POST /folders`, `POST /nodes/{node}/move`, `PATCH /folders/{folder}`, `DELETE /folders/{folder}`, `GET/PATCH/DELETE /{doc}`, `GET /{doc}/subtree`, `PUT /{doc}/lock` (`handleDocTreeLock` in `wsdoc_lock.go`), `GET/POST /{doc}/tags`, `DELETE /{doc}/tags/{slug}`, and `GET/PUT /{doc}/assets/{path...}` / `GET /{doc}/images/{name}` / `DELETE /{doc}/items/{item}`. Note: `GET /v1/workspace/doctree/nodes/subtree/{node}` and `?order=` on `GET /nodes` are not mounted yet in `routeDocTree`, and `403 folder_doc_unlockable` is not yet enforced in `handleDocTreeLock`.
  - `wsdoc_nodes.go`: `docTreeNode` ALREADY carries `Doc string ` + "`json:\"doc\"`" + ` (currently `""` for every folder). Handlers: `handleDocTreeNodes`, `handleDocTreeFolderCreate`, `handleDocTreeNodeMove`, `handleDocTreeFolderEdit`, `handleDocTreeFolderDelete`.

#### 12.1.3 WUI tree and click handling (`csi-spl-wui/src/`)

- **`components/UiFileTree.vue`**: chevron click (`@click.stop`) emits `toggle`; row click (`@click="onRowClick(i)"`) emits `select`. Chevron expand/collapse and row selection are already distinct events. `FileTreeRow` and row attributes have no `hasDoc` field or `data-has-doc` attribute yet.
- **`utils/uiIcons.ts`**: has `folder` and `book-open`, with no dedicated page-folder icon yet.
- **`components/workspace-docs/QtoFileTree.vue`**:
  - `select(key)`: on `f:` calls `pickFolder(key)`, which only sets `folder.value`, marks `folderPicked = true`, and expands the folder; it never emits `open`.
  - `toggle(key)` expands/collapses `f:` and loads children via `loadNodes`.
  - `drillSelect(key)`: on a phone, `f:` always drills into children; `WorkspaceDocsPage.vue` (SPL-7384 removed `ws-docs-drill-open`) sets `drillEditable = Boolean(phoneList.value && drillAt.value && !drillAt.value.startsWith('f:'))` and opens drilled docs/sections via double-tap/double-click (`onHeadingClick`) on `ws-docs-heading`.
  - `MENUS.folder` has `New document`, `New folder`, `Rename`, `Copy path`, `Delete`.
- **`composables/useQtoTreeFolders.ts`**: `folderRow` uses `icon: 'folder'`, `expandable: n.child_count > 0`; `folderOfDoc` / `nodeOfDoc` match `n.doc === doc` without checking `n.kind`.
- **`composables/useQtoTreeDrop.ts`**: `canDrop` enforces `key.slice(0, 2) !== target.slice(0, 2)`, preventing before/after drops across folders and docs.
- **`components/workspace-docs/WorkspaceDocNewDialog.vue`**: in `folder` mode asks only for folder name, with no option to create a page.

### 12.2 Model options and decision

Two candidate data models were evaluated against the existing nested-set schema and code:

| Dimension | Option A: `folder.doc_id` nullable FK on `kind = 'folder'` | Option B: allow `kind = 'doc'` nodes to have children |
|---|---|---|
| **Schema constraints** | Relax `workspace_doc_node_shape` for `kind = 'folder'` so `doc_id` is nullable. Keep `workspace_doc_node_leaf` (D2 guard), `parent_kind IN ('root', 'folder')`, `workspace_doc_node_one_place`, and `workspace_doc_node_folder_name` intact. Guard `workspace_doc_node_doc_fk` against cascading folder deletion (section 12.3). | Must drop `workspace_doc_node_leaf` (losing the D2 width-4 leaf guard), widen `parent_kind` to include `'doc'`, and either maintain two competing container kinds (`folder` and `doc`) or retire `folder` (breaking empty folders, `folder_name` uniqueness, and `/folders/*` routes). |
| **Nested-set (`lft`/`rgt`)** | **Zero changes** to bounds, shifts, depth check (32), or `workspace_doc_node_ns`. Attaching or detaching a page on an existing folder is a single-row `UPDATE` with **no nested-set shift** (avoiding the 364-487 ms range-renumbering write measured in section 3 at 10,000 docs). | Every doc can now have width > 2. Breaks leaf gap-close assumptions (`rgt - 2`) across `DocDelete`, `channel_move_docs_postgres.go`, `spl-workspace-docs-purge.func.sh`, and T3. |
| **Caps (`doc_count`, `folder_count`)** | A folder-with-page counts as 1 folder (`folder_count <= 1,000`) AND 1 document (`doc_count <= 10,000`). Updating `workspace_doc_node_count` (INSERT/DELETE) plus a row-level `AFTER UPDATE OF doc_id` trigger keeps the owner's 10,000-doc cap exact. | `doc_count` counts every doc naturally, but `folder_count` no longer bounds container fanout unless replaced with a child-bearing trigger. |
| **Move & drag-drop** | Existing `docNodeMoveSQL` (`DocNodeMoveAt`) moves a folder, its attached `doc_id`, and all children in one `UPDATE` unchanged. `canDrop` stays unambiguous: dropping onto a folder puts a node inside it; dropping onto a leaf doc stays a section drop (SPL-1892). Sibling before/after drops work across folders and docs in pure `lft` order (Q7 = A). | Every doc becomes a valid drop parent (`into`), colliding directly with SPL-1892 section drops onto a doc row (`useQtoTreeDrop.ts`) and mixing internal H2/H3 sections with child documents under one expand chevron in `QtoFileTree.vue`. |
| **Delete (non-empty confirm)** | Clear separation: `DELETE /folders/{folder}` checks `child_folders > 0 OR subtree_docs > 0` (including the folder's own `doc_id`) and returns `409 folder_not_empty` unless `?recursive=1`; `DELETE /folder-docs/{folder}` detaches and deletes only the page, keeping the folder and its children. `DELETE /{doc}` refuses a folder's doc with `409 folder_doc_use_folder_route`. | `DELETE /{doc}` must grow its own non-empty confirmation + `?recursive=1` path, duplicating `DELETE /folders/{folder}`, and cannot easily distinguish "delete only the page body while keeping children" from "delete the whole subtree". |
| **Search** | `DocSearch` (`wsdoc_hub.go`) and universal `SearchDocs` (`search_docs_postgres.go`) query `workspace_doc` / `workspace_doc_item` directly — folder pages are indexed and searchable with zero SQL changes. | Same for `workspace_doc` / `workspace_doc_item`. |
| **Permissions & RLS** | `workspace_doc_acl` (`0192`) attaches to the folder `node_id` and inherits down `up.lft <= n.lft AND up.rgt >= n.rgt`, covering both the folder's own page and its descendants with one grant. `docNodeSelect` guards against `0256` `human_lock` hiding a folder; `PUT /{doc}/lock` refuses locking a folder's page (`403 folder_doc_unlockable`, Q6 = A). | Same `workspace_doc_acl` inheritance, but `0256` `human_lock` on a parent `doc` hides the parent node in `docNodeSelect` (`n.doc_id IS NULL OR d.id IS NOT NULL`), stranding every unrestricted child document under it. |
| **Export (`qto -> md -> wiki`)** | Folder `name` provides a guaranteed unique, case-insensitive path segment per parent (`<path>/index.md`), while `doc.title` holds the page heading. `ORDER BY lft` visits every folder-page before all its children. | `doc` nodes carry `name = ''`, so sibling container docs have no unique path segment for deterministic directory export. |

**Decision: Option A (`folder.doc_id` nullable FK on `kind = 'folder'`).**

Option A keeps every v1.0 invariant on `kind = 'doc'` intact, requires zero
backfill, makes page attach/detach a shift-free single-row write, keeps the
WUI tree free of section-vs-child-doc chevron collisions, gives deterministic
unique folder path segments for export, and preserves `workspace_doc_acl`
subtree inheritance.

**Critical invariants under Option A:**

1. **No cascade-deletion of a folder from `workspace_doc`.** Under `0165`
   (`workspace_doc_node_doc_fk ... ON DELETE CASCADE`), deleting a
   `workspace_doc` attached to a folder would attempt to delete the folder
   row itself (failing on `workspace_doc_node_parent_fk` if it has children,
   or silently deleting an empty folder and corrupting bounds). Section 12.3
   guards against this without breaking rolling deploys.
2. **Exact 10,000-document cap.** A folder's own document IS a
   `workspace_doc` row and counts toward `doc_count` (cap 10,000) as well as
   `folder_count` (cap 1,000). Without this, a workspace could hold 11,000
   documents (10,000 leaf docs + 1,000 folder docs).
3. **Folder visibility under `0256` `human_lock`.** `docNodeSelect`
   (`workspace_doc_nodes.go`) changes from
   `AND (n.doc_id IS NULL OR d.id IS NOT NULL)` to
   `AND (n.kind = 'folder' OR n.doc_id IS NULL OR d.id IS NOT NULL)` and
   returns `coalesce(d.id::text, '')` as `doc` (so even if a folder's doc
   were restricted in SQL, the folder and its children remain visible). Per
   owner decision Q6 = A (`9e7ab705`), `PUT /v1/workspace/doctree/{doc}/lock`
   refuses `restricted: true` on a folder's page (`403 folder_doc_unlockable`).
4. **Channel move of a folder's page (`channel_move_plan_postgres.go` and
   `channel_move_docs_postgres.go`).** A folder belongs to its source
   workspace's directory tree and may hold children from other channels, so
   a channel move MUST NOT strip the folder's page or close a width-2 gap on
   a folder row. **Rule:** if any topic-linked document in a channel move
   batch is attached to a `kind = 'folder'` node, both the plan check
   (`channel_move_plan_postgres.go`) and the apply step
   (`channel_move_docs_postgres.go`, defence-in-depth before deleting
   anything) **refuse the move with named error `folder_doc_in_channel_move`**
   (naming the folder id and doc id); the operator unlinks the topic or
   detaches the page before retrying.

### 12.3 Migration (`csi-spl-rdb/src/sql/postgres/spool-hub/`)

Claim **the next free number, claimed when built** via
`cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next` (never a
fixed number).

#### 12.3.1 Primary migration: `0NNN_workspace_doc_node_folder_doc.sql`

Forward-only, one transaction, `SET LOCAL lock_timeout = '5s'`, **deploy-safe
before the new hub takes traffic** (during `20_hub-build-deploy.yml`, old hub
revisions continue deleting `kind = 'doc'` rows via `ON DELETE CASCADE`
without error). Note: PostgreSQL 16 forbids transition tables
(`REFERENCING OLD/NEW TABLE`) on triggers with column lists (`OF doc_id`),
and dropping `OF doc_id` would recurse on the root `doc_count` update; so
`doc_id` attach/detach updates use a separate row-level `AFTER UPDATE OF
doc_id ... FOR EACH ROW WHEN (OLD.doc_id IS DISTINCT FROM NEW.doc_id)`
trigger. Verified verbatim on `postgres:16-alpine` (16.15) on top of
`0165_workspace_doc_node.sql`: attach -> `doc_count/folder_count` 1/1,
non-`doc_id` UPDATE -> 1/1, detach -> 0/1, promote -> 1/1, raw `DELETE FROM
workspace_doc` on a folder page -> refused (`workspace_doc_node_folder_doc_fk`),
`DELETE FROM tenants` -> 0 nodes, 0 docs.

```sql
SET LOCAL lock_timeout = '5s';

-- 1. Allow kind = 'folder' to carry a nullable doc_id.
ALTER TABLE workspace_doc_node DROP CONSTRAINT workspace_doc_node_shape;
ALTER TABLE workspace_doc_node ADD CONSTRAINT workspace_doc_node_shape CHECK (
    (kind = 'root'   AND parent_id IS NULL     AND doc_id IS NULL     AND name = '')
 OR (kind = 'folder' AND parent_id IS NOT NULL AND length(name) BETWEEN 1 AND 255)
 OR (kind = 'doc'    AND parent_id IS NOT NULL AND doc_id IS NOT NULL
     AND name = '' AND title = '' AND description = '')
);

-- 2. Count every node with doc_id IS NOT NULL toward doc_count on INSERT
--    and DELETE so the 10,000 cap includes folder pages.
CREATE OR REPLACE FUNCTION workspace_doc_node_count() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        UPDATE workspace_doc_node r
           SET doc_count    = r.doc_count    + c.docs,
               folder_count = r.folder_count + c.folders
          FROM (SELECT tenant_id, namespace_id,
                       count(*) FILTER (WHERE doc_id IS NOT NULL) AS docs,
                       count(*) FILTER (WHERE kind = 'folder')    AS folders
                  FROM workspace_doc_node_new GROUP BY tenant_id, namespace_id) c
         WHERE r.tenant_id = c.tenant_id AND r.namespace_id = c.namespace_id AND r.kind = 'root'
           AND (c.docs > 0 OR c.folders > 0);
    ELSE
        UPDATE workspace_doc_node r
           SET doc_count    = r.doc_count    - c.docs,
               folder_count = r.folder_count - c.folders
          FROM (SELECT tenant_id, namespace_id,
                       count(*) FILTER (WHERE doc_id IS NOT NULL) AS docs,
                       count(*) FILTER (WHERE kind = 'folder')    AS folders
                  FROM workspace_doc_node_old GROUP BY tenant_id, namespace_id) c
         WHERE r.tenant_id = c.tenant_id AND r.namespace_id = c.namespace_id AND r.kind = 'root'
           AND (c.docs > 0 OR c.folders > 0);
    END IF;
    RETURN NULL;
END $$;

-- 3. Track attach (NULL -> uuid) and detach (uuid -> NULL) on doc_id via a
--    separate row-level trigger (PostgreSQL forbids transition tables on
--    triggers with column lists; OF doc_id + WHEN prevents recursion on
--    root doc_count updates and skips unrelated column updates).
CREATE FUNCTION workspace_doc_node_count_doc_upd() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    v_delta integer := CASE
        WHEN NEW.doc_id IS NOT NULL AND OLD.doc_id IS NULL THEN 1
        WHEN OLD.doc_id IS NOT NULL AND NEW.doc_id IS NULL THEN -1
        ELSE 0
    END;
BEGIN
    IF v_delta <> 0 THEN
        UPDATE workspace_doc_node
           SET doc_count = doc_count + v_delta
         WHERE tenant_id = NEW.tenant_id AND namespace_id = NEW.namespace_id AND kind = 'root';
    END IF;
    RETURN NULL;
END $$;

CREATE TRIGGER workspace_doc_node_count_doc_upd
    AFTER UPDATE OF doc_id ON workspace_doc_node
    FOR EACH ROW
    WHEN (OLD.doc_id IS DISTINCT FROM NEW.doc_id)
    EXECUTE FUNCTION workspace_doc_node_count_doc_upd();

-- 4. Prevent deleting a workspace_doc while a folder node still points to it
--    (stops ON DELETE CASCADE from destroying a folder row or corrupting
--    bounds). Deleting the tenant itself (cascade from tenants) still passes
--    because the tenants row is already deleted before child cascades run.
CREATE FUNCTION workspace_doc_guard_folder_delete() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM workspace_doc_node n
         WHERE n.tenant_id = OLD.tenant_id AND n.doc_id = OLD.id AND n.kind = 'folder'
    ) AND EXISTS (
        SELECT 1 FROM tenants t WHERE t.tenant_id = OLD.tenant_id
    ) THEN
        RAISE EXCEPTION 'workspace_doc_node_folder_doc_fk: cannot delete doc % while attached to a folder', OLD.id
            USING ERRCODE = 'foreign_key_violation', CONSTRAINT = 'workspace_doc_node_folder_doc_fk';
    END IF;
    RETURN OLD;
END $$;

CREATE TRIGGER workspace_doc_guard_folder_delete
    BEFORE DELETE ON workspace_doc
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_guard_folder_delete();

-- 5. Parity assertion: root doc_count matches doc_id IS NOT NULL per tenant.
DO $$
DECLARE
    v_bad text;
BEGIN
    SELECT string_agg(coalesce(r.tenant_id, c.tenant_id) || '/' || coalesce(r.namespace_id::text, c.namespace_id::text), ', ') INTO v_bad
      FROM (SELECT tenant_id, namespace_id, doc_count FROM workspace_doc_node WHERE kind = 'root') r
      FULL JOIN (SELECT tenant_id, namespace_id, count(*) FILTER (WHERE doc_id IS NOT NULL) AS n
                   FROM workspace_doc_node GROUP BY tenant_id, namespace_id) c USING (tenant_id, namespace_id)
     WHERE r.doc_count IS DISTINCT FROM c.n;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION 'workspace_doc_node: doc_count mismatch after folder-doc migration for: %', v_bad
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_cap';
    END IF;
END $$;
```

#### 12.3.2 Optional follow-up hardening migration (after B2a-B2d and B5a are live on dev and prd)

Once every writer (`DocDelete`, `docNodeSubtreeDelete`, `dropSrcDocs`,
`DocNamespaceDelete`, and `do_spl_workspace_docs_purge`) deletes or detaches
`workspace_doc_node` before deleting `workspace_doc` (for ordinary leaf
documents too, not only folder pages), a second additive migration
`0NNM_workspace_doc_node_doc_fk_no_action.sql` (the next free number, claimed
when built) replaces `workspace_doc_node_doc_fk`
(`FOREIGN KEY (tenant_id, namespace_id, doc_id) REFERENCES workspace_doc (tenant_id, namespace_id, id) ON DELETE CASCADE`
-> `ON DELETE NO ACTION`) and drops `workspace_doc_guard_folder_delete`,
making the FK itself the sole guard for both `folder` and `doc` nodes.
Every existing test in `internal/store/` that issues a raw `DELETE FROM
workspace_doc` while a node still exists (`TestWorkspaceDocNamespaceTrees` in
`workspace_doc_namespace_test.go`, `TestDocTranslationSourceDeleteCascade` in
`workspace_doc_translation_test.go`, `TestWorkspaceDocVersionDeleteRace` /
`wsVerDeleteDoc` in `workspace_doc_versions_test.go`, and
`TestCrossTenantEveryTable` in `crosstenant_test.go`) must be updated in B6
to delete the node first (or handle the `NO ACTION` FK refusal). B6's test
(T13b) and T12 must assert a leaf channel move, a leaf delete, a namespace
delete, and `DELETE FROM tenants` against the `NO ACTION` key.

#### 12.3.3 Backfill and existing folder behaviour

- **Backfill: none needed.** Every existing `kind = 'folder'` row already has
  `doc_id = NULL`, and every existing `doc_count` already equals
  `count(*) FILTER (WHERE doc_id IS NOT NULL)`.
- **Existing folders:** behave identically to today (plain directory: click
  selects and expands, no document shown) until a user attaches a page via
  **Add page** (`POST /v1/workspace/doctree/folders/{folder}/doc`) or promotes
  an existing first child document via **Promote first doc to page**
  (`POST /v1/workspace/doctree/folders/{folder}/promote-doc`, Q3 = A).
- **RLS:** no new table is added; `workspace_doc_node`, `workspace_doc`,
  `workspace_doc_item`, `workspace_doc_rev_log`, and `workspace_doc_acl`
  keep their existing RLS policies (`0157`, `0165`, `0191`, `0192`, `0256`).

### 12.4 API, WUI, and export (`qto -> md -> wiki`)

#### 12.4.1 Hub API (`/v1/workspace/doctree`, same `docTreeCaller` and `?fs=` rules)

All read routes require `docs.read`; all write routes require `docs.write`
(and `repoDocsWriter` when `?fs=repo`). Existing doc content routes
(`GET/PATCH /{doc}`, `items`, `children`, `subtree`, `grid`, `images`,
`media`, `assets`, `topic`) work unchanged on a folder's `doc_id`. Items
marked **(new in B3a/B3b/B3c)** are new routes or new parameters/fields not
present on `origin/master`. All four new route patterns (`GET /nodes/subtree/{node}`,
`POST /folders/{folder}/doc`, `POST /folders/{folder}/promote-doc`, and
`DELETE /folder-docs/{folder}`) were registered together with all existing
`routeDocTree` and `routeDocTags` routes on `origin/master` and verified with
`go test ./internal/hub/ -run 'TestDocTree|TestOpenAPI'` (zero ServeMux panics).

| Route | Request / Query | Success | Refusals (4xx) |
|---|---|---|---|
| `GET /v1/workspace/doctree/nodes` | `?parent=` (none = root); pure `lft` order (`tree`) is already the default since SPL-7489; only `?order=tree\|folders-first\|name` **(new in B3a)** is new (`folders-first` and v1.0 §7's `name` alias return legacy folders-first order) | `200 {parent, nodes: [{id, kind, name, title, description, doc, child_count, restricted}]}` — for a folder with a page, `doc` is its `<doc_uuid>`, `title` is `COALESCE(NULLIF(d.title, ''), n.title)`, `description` is `COALESCE(NULLIF(d.description, ''), n.description)`. Plain folder keeps `doc: ""`. | `400 parent_is_document`, `400 bad_query`, `404 not_found` |
| `GET /v1/workspace/doctree/nodes/subtree/{node}` **(new in B3a)** | `?limit=` (optional, max 11,001; mounts without conflicting with `GET /{doc}/images/{name}` or `GET /{doc}/assets/{path...}`; required by §12.4.3 exporter) | `200 {nodes: [{id, parent_id, kind, name, title, description, doc, lft, rgt, depth, restricted}]}` in strict `ORDER BY lft` (parent-before-child order for export). Applies the `docNodeSelect` `LEFT JOIN workspace_doc d ON d.id = n.doc_id` filter (`AND (n.kind = 'folder' OR n.doc_id IS NULL OR d.id IS NOT NULL)`): a hidden leaf (`0256` `human_lock` owned by another human) is dropped, while a `kind = 'folder'` stays with `doc: ""`, and `restricted` (`d.restricted_to_human IS NOT NULL`) marks the caller's own solo-locked docs. | `404 not_found` |
| `POST /v1/workspace/doctree/folders` | `{parent?, name, title?, description?, with_doc?: bool, doc_title?, doc_description?}` (`with_doc`, `doc_title`, `doc_description` **new in B3b**) | `with_doc` false/absent: `201 {id, kind: "folder", name, parent, doc: ""}`. `with_doc: true`: creates folder + `workspace_doc` (`title = doc_title \|\| title \|\| name`, synced by default per Q1 = A) + root item in ONE transaction -> `201 {id, kind: "folder", name, parent, doc, root, rev: 1}`. | `400 bad_request` (lengths, or `doc_title`/`doc_description` when `with_doc` is false), `400 parent_is_document`, `404 not_found`, `409 name_taken`, `409 folder_cap_reached`, `409 doc_cap_reached`, `409 depth` |
| `POST /v1/workspace/doctree/folders/{folder}/doc` **(new in B3b)** | `{title?, description?}` (`title` defaults to `folder.title \|\| folder.name`; `description` defaults to `folder.description`) | Attaches a new `workspace_doc` to an existing plain folder (no nested-set shift) -> `201 {folder, doc, root, rev: 1, title}`. | `400 bad_request`, `404 not_found`, `409 folder_already_has_doc`, `409 doc_cap_reached`, `422 refused` (node is root or doc) |
| `POST /v1/workspace/doctree/folders/{folder}/promote-doc` **(new in B3c, Q3 = A)** | `{doc_id?}` (optional; defaults to the folder's first direct `kind = 'doc'` child in `lft` order) | In ONE transaction under the root lock: verifies the target leaf node has **no** `workspace_doc_acl` rows (`0192`, because deleting the leaf node cascades `workspace_doc_acl_node_fk` and copying grants onto the folder would silently widen them to all children) and `workspace_doc.restricted_to_human IS NULL` (`0256`, enforcing Q6 = A); then deletes that child leaf node, closes its width-2 gap, and sets `folder.doc_id = child.doc_id` (net `doc_count` delta = 0; preserves the exact `doc_id`, items, rev log, media, and topic links) -> `200 {folder, doc, removed_node}`. | `404 not_found` (folder missing or no direct child doc), `409 folder_already_has_doc`, `409 promote_doc_has_grants` (leaf node has `workspace_doc_acl` allow/deny rows: clear or re-apply grants intentionally first), `409 promote_doc_restricted` (leaf doc has `restricted_to_human` set: lift solo lock first per Q6 = A), `422 refused` (target is not a direct `kind = 'doc'` child, or node is not a folder) |
| `DELETE /v1/workspace/doctree/folder-docs/{folder}` **(new in B3b)** | `?rev=` (optional doc rev precondition, `0` = none; mounts without conflicting with `DELETE /{doc}/items/{item}` or `DELETE /{doc}/tags/{slug}`) | Detaches `doc_id = NULL` and deletes `workspace_doc` (items, rev log, media cascade); folder, children, and bounds stay untouched -> `200 {folder, doc, rev, deleted: true}`. | `400 bad_query`, `404 not_found` (missing folder or folder has no page), `412 stale_rev`, `422 refused` (not a folder) |
| `PATCH /v1/workspace/doctree/folders/{folder}` | `{name?, title?, description?}` (updated in B3c for Q1 = A) | Updates folder fields. Per **Q1 = A (`d846e392`)**: when `name` changes on a folder with an attached `doc_id` and `old doc.title == old folder.name`, also updates `workspace_doc.title` to the new `name` (in the same tx, bumping `doc.rev`); when `doc.title` was deliberately changed away from `folder.name`, leaves `doc.title` untouched -> `200 {id, name?, doc_title_synced?: bool}`. | `400 bad_request`, `404 not_found`, `409 name_taken`, `422 refused` |
| `PATCH /v1/workspace/doctree/{doc}` | `{title, rev}` (updated in B3c for Q1 = A) | Renames `workspace_doc.title`. Per **Q1 = A (`d846e392`)**: when `doc` is attached to a folder and `old doc.title == folder.name`, calls `promptDocsGuardRename` (as `handleDocTreeFolderEdit` does in `wsdoc_nodes.go`) and also updates `folder.name` if `length(new title) <= 255` and no sibling folder holds `lower(new title)`; otherwise updates `doc.title` only (unlinking them) -> `200 {rev, title, folder_name_synced?: bool}`. | `400 bad_request`, `403` (prompt-docs guard), `404 not_found`, `412 stale_rev` |
| `DELETE /v1/workspace/doctree/folders/{folder}` | `?recursive=1` | Counts `folders` (descendant folders, excluding self), `documents` (all subtree nodes with `doc_id IS NOT NULL`, including the folder's own page), and `has_own_doc`. Deletes all subtree nodes, closes gap `rgt - lft + 1`, then deletes all collected `workspace_doc` rows -> `200 {id, deleted: true, folders, documents}`. | `404 not_found`, `409 folder_not_empty {folders, documents, has_own_doc}` when `!recursive && (folders > 0 \|\| documents > 0)` (including an otherwise-empty folder that has its own page!), `422 refused` |
| `DELETE /v1/workspace/doctree/{doc}` | `?rev=` | Deletes a `kind = 'doc'` node, closes gap of 2, deletes `workspace_doc` -> `200 {rev, doc, deleted: true}`. | `404 not_found`, `409 folder_doc_use_folder_route` (when `doc` is attached to a folder), `412 stale_rev` |
| `GET /v1/workspace/doctree/{doc}` | — | Existing `docTreeHead` gains `folder_id` **(new in B3a)** (`""` for a leaf doc, `<folder_node_id>` when attached to a folder). | `404 not_found` |
| `PUT /v1/workspace/doctree/{doc}/lock` | `{restricted, rev}` | Unchanged for leaf docs. The web app's control (SPL-9823): **Lock to me** / **Unlock** in a document row's right-click menu and in the document's file menu (`WorkspaceDocLock.vue`, `-doc-lock.ts`), a lock sign on the tree row and the title line (the tree reads `restricted` on `/nodes`, the head `restricted_to_human`). Not offered for a folder's page (its node kind is `folder`), without `docs.write`, or in an act-as session. | `403 folder_doc_unlockable` when `restricted: true` and `doc` belongs to a folder (Q6 = A): enforced in `handleDocTreeLock` (`wsdoc_lock.go`, B3b); the web app also hides the entry by kind |

**CLI (`csi-spl-api/src/go/spool-hub-api/cmd/spool/doctree.go`):**
- `spool doctree folder --name n [--parent id] [--with-doc] [--title t] [--description d]`
- `spool doctree folder-doc-add <folder-id> [--title t] [--description d]`
- `spool doctree folder-doc-delete <folder-id> [--rev n]`
- `spool doctree folder-promote <folder-id> [--doc id]` (Q3 = A; also run over the existing interim-convention wiki import once B3a-B3d ship)

#### 12.4.2 WUI (`csi-spl-wui/src/components/workspace-docs/`, `UiFileTree.vue`, `uiIcons.ts`, and `composables/`)

1. **Clicking vs expanding (`QtoFileTree.vue`, `UiFileTree.vue`, `uiIcons.ts`, `useQtoTreeFolders.ts`)**:
   - `UiFileTree.vue` adds optional `hasDoc?: boolean` to `FileTreeRow` and renders `:data-has-doc="row.hasDoc ? 'true' : undefined"` beside `data-key` / `data-kind`.
   - `uiIcons.ts` adds a `folder-doc` glyph (alongside `folder`) so a folder carrying its own page is visually distinct from a plain folder.
   - A folder with `n.doc !== ''` keeps `key: f:<id>`, `kind: 'folder'`, `hasDoc: true`, `icon: 'folder-doc'`, `expandable: n.child_count > 0`, and shows `active: true` whenever `props.active === n.doc && !activeItem.value`.
   - Clicking the **chevron** (`@toggle`) expands or collapses its child folders and child documents without changing the open document. Right/Left arrow keys expand/collapse per WAI-ARIA.
   - Clicking the **folder row** (`@select` on `f:<id>`):
     - If `n.doc` is empty (`""`): keeps today's `pickFolder` behaviour (selects current folder for `+ New document` and expands children).
     - If `n.doc` is set: sets `folder.value = n.id`, clears `folderPicked`, and emits `open(n.doc, '')` so the folder's document opens in the right pane; its children remain expandable via the chevron.
   - **Wiki order & drag-drop (Q7 = A)**: the tree renders each folder's children in the exact pure-`lft` order `/nodes` returns (folder-pages and leaf docs interleaved). `canDrop` (`useQtoTreeDrop.ts`) drops the same-kind check so any folder or document can drag `before`/`after` any sibling node in the same parent (still refusing drops of a folder into its own subtree and keeping SPL-1892 section drops scoped to their own document).
   - **Phone drill-down (`<= 820 px`)**: tapping a folder-with-page that has children drills into `?in=f:<id>`; `WorkspaceDocsPage.vue` includes `f:` nodes with `n.doc` in `drillEditable` so double-tapping or double-clicking `ws-docs-heading` opens `n.doc` (no `ws-docs-drill-open` button, per SPL-7384). Tapping an empty folder-with-page (`child_count === 0`) opens `n.doc` directly.
   - **Reveal (`useQtoTreeFolders.ts`)**: `revealDoc(doc)` distinguishes `n.kind === 'folder' && n.doc === doc` (expands ancestors up to `/`, leaving the folder itself in its current open/closed state) from `n.kind === 'doc' && n.doc === doc`. `folderOfDoc` and `nodeOfDoc` check `n.kind` so drag-and-drop (`useQtoTreeDrop.ts`) treats folder-pages as folders, never leaf docs.
2. **Create "folder with page", promote, & context menu (`WorkspaceDocNewDialog.vue`, `QtoFileTree.vue`, `useQtoTreeEdits.ts`)**:
   - The New Folder dialog (`WorkspaceDocNewDialog.vue` with `folder` prop) adds a checkbox **"Create with a page"** (`withDoc`, **unchecked by default per Q2 = A**, i18n key across all locales). When checked, it calls `POST /folders` with `with_doc: true`, seeds the starter outline (`seedStarterDoc`), refreshes `nodes` and `docs`, and opens the new folder's page.
   - A folder's context menu (`MENUS.folder`):
     - Plain folder (`n.doc === ''`): adds **Add page** (`POST /folders/{folder}/doc`, seeds starter outline, opens the page) and, when the folder has at least one direct child document (or `child_count > 0`), **Promote first doc to page** (`POST /folders/{folder}/promote-doc`, refreshes `nodes` and opens the promoted page, Q3 = A).
     - Folder with page (`n.doc !== ''`): adds **Open page**, **Copy link**, **Copy as text**, **Copy as Markdown**, **Open in new tab**, and **Remove page** (confirmed -> `DELETE /folder-docs/{folder}?rev=`, keeps folder and children, updates `nodes` and `docs`).
   - Deleting a folder (`removeFolder`): reads `has_own_doc` from `409 folder_not_empty` so the confirmation dialog states when the folder's own page will also be deleted before sending `?recursive=1`.
   - Renaming a folder or its page refreshes both `nodesAt` and `docs` so Q1 = A name/title sync reflects immediately without reload.
3. **Namespaces and TOC interaction**: see the namespaces spec (separate lane) for how a namespace root and its table-of-contents doc interact with folder-pages in the explorer (Q5 settled by owner `65ffdbb6`: a namespace opens on its outline; folder-as-document is for `kind = 'folder'` nodes).

#### 12.4.3 Export (`qto -> md -> wiki`, docs-move epic)

1. **Qto -> Markdown (`do_spl_doctree_export_md` and tree export)**:
   - Every leaf doc `D` under folder path `a/b/` exports to `<root>/a/b/<slug>.md` (unchanged).
   - Every folder with a page (`kind = 'folder', doc_id = D`) at path `a/b/` exports its page to **`<root>/a/b/index.md`** (or `README.md` when targeting a GitHub repository directory, per spec 137 §10.5), with its children beside it in `<root>/a/b/<child>.md` and `<root>/a/b/<sub-folder>/index.md`.
   - The exported file uses the existing `spool doctree export` + `spl-doctree-md.py compose` pipeline and carries the standard generated-from stamp naming `doc_id`.
   - A plain folder (`doc_id IS NULL`) creates directory `<root>/a/b/` with no `index.md`.
2. **Markdown / Qto -> Wiki (parent page mapping)**:
   - The exporter reads `GET /v1/workspace/doctree/nodes/subtree/{root}` in strict `ORDER BY lft` (pre-order depth-first walk: every parent is guaranteed to appear before all of its descendants, and siblings appear in exact wiki order per Q7 = A). Any node with `restricted: true` (the caller's own `0256` solo-locked document; another human's is already omitted by `/nodes/subtree/{node}`) is skipped in both `qto -> md` and `qto -> wiki` so solo-locked documents are never published.
   - **Folder with page (`kind = 'folder', doc_id IS NOT NULL`)**: creates/updates a **wiki parent page** (title = `doc.title`, body = exported Markdown converted to wiki format) and records its `wiki_page_id`. Every direct child (both child folders and child leaf docs) is published with `parent_id = wiki_page_id`.
   - **Leaf doc (`kind = 'doc'`)**: creates/updates a **wiki leaf page** under its parent folder's `wiki_page_id`.
   - **Plain folder (`kind = 'folder', doc_id IS NULL`)**: per **Q4 = A (`9e7ab705`)**, creates/updates a lightweight container wiki page titled with `folder.title || folder.name` containing a children list so child pages preserve their hierarchy.
   - **Retiring the interim convention (Q3 = A)**: once B3a-B3d ship, run `spool doctree folder-promote` over the existing interim-convention wiki import to convert each folder's first child document into the folder's own page, retiring the interim convention.
   - **Publish targets and namespace rules**: see the namespaces spec (separate lane).

### 12.5 Tests and build rows

#### 12.5.1 Tests (extending section 9 T1-T11)

Store and migration tests run on real PostgreSQL (`PRE_PUSH_TIER=full`); WUI
tests run on Chrome against the generated mock bundle (`pnpm run test:e2e`).

| id | layer / file | what it proves (including red controls) |
|---|---|---|
| **T12 store** | Postgres (`internal/store/workspace_doc_folder_doc_test.go`, `workspace_doc_node_edit_test.go`, `workspace_docs_kinds_test.go`, `channel_move_docs_postgres_test.go`, `workspace_doc_namespace_test.go`, `workspace_doc_nodes_test.go`) | (a) `DocFolderCreate(with_doc=true)` creates folder + doc + root item, increments `doc_count` and `folder_count` by 1, `_ns` clean. (b) `DocFolderDocAttach` sets `doc_id`, increments `doc_count` by 1, leaves `folder_count` and every `lft`/`rgt` identical; second attach returns `ErrDocFolderAlreadyHasDoc`. (c) `DocFolderDocPromote` (Q3 = A) promotes the first direct `kind = 'doc'` child (or specified `doc_id`) onto a plain folder in one tx: removes leaf node, closes width-2 gap, preserves `doc_id` and items, net `doc_count` delta = 0, `_ns` clean; refuses already-has-doc and non-child targets; **security guards**: refuses a leaf with any `workspace_doc_acl` allow or deny row (`ErrDocPromoteHasGrants` -> `409 promote_doc_has_grants`, leaving the leaf node and grants intact) and refuses a leaf with `restricted_to_human IS NOT NULL` (`ErrDocPromoteRestricted` -> `409 promote_doc_restricted`, leaving the leaf node and lock intact). (d) `DocFolderDocDelete` sets `doc_id = NULL`, deletes doc + items + rev log, decrements `doc_count` by 1, leaves folder + children + bounds identical; stale rev -> `ErrDocStale`. (e) `DocDelete` deletes `kind = 'doc'` node before `DELETE FROM workspace_doc`, returns `ErrDocFolderDocUseFolderRoute` on a folder's doc, and leaves folder intact. (f) Q1 = A name/title sync: renaming folder updates `doc.title` while matching; renaming doc updates `folder.name` while matching; deliberately setting a different `doc.title` unlinks them. (g) Cap at 10,000 + concurrency race at 9,999 (leaf create vs folder attach -> 1 commit, 1 `ErrDocCapReached`). (h) `DocFolderDelete` without `recursive` on an empty folder WITH a page returns `DocFolderNotEmptyError{Folders: 0, Documents: 1, HasOwnDoc: true}`; recursive delete removes nodes before `workspace_doc` (folder's own doc + descendant folder docs + leaf docs), closes gap, updates both counters. (i) Move folder-with-page left & right preserves `doc_id` and children; `DocNodesOrdered` returns pure `lft` (`tree`) or legacy `folders-first`/`name` order (Q7 = A); `DocNodeSubtree` returns `lft` order, obeys `limit`, drops another human's `0256` restricted leaf (**red control**), keeps folders with `DocID: ""`, and sets `Restricted: true` on the caller's own locked doc. (j) **Red control (cascade guard)**: raw `DELETE FROM workspace_doc` on a folder's doc is refused (`workspace_doc_node_folder_doc_fk`); `DELETE FROM tenants` still succeeds cleanly. (k) `0256` `human_lock` resilience (`DocNodes` still lists folder with `doc: ""`), `0192` `workspace_doc_acl` grant on folder covers folder's own doc and descendants, `DocSearch` and `SearchDocs` hit folder pages. (l) **Channel move & namespace delete**: a channel move whose topic links a folder's own page is refused in both plan and apply with `folder_doc_in_channel_move`, leaving `<SRC>` unchanged; `dropSrcDocs` (leaf docs) and `DocNamespaceDelete` delete `workspace_doc_node` before `workspace_doc` so both pass under B6's `NO ACTION` FK. |
| **T13 migration** | Postgres (`csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh`) | Applies the real `0NNN_workspace_doc_node_folder_doc.sql` file on PostgreSQL 16 onto a tree with existing plain folders and docs; asserts `doc_count` parity check passes, existing folders keep `doc_id = NULL`, attach -> `doc_count/folder_count` 1/1, UPDATE of non-`doc_id` columns -> 1/1, detach -> 0/1, promote -> 1/1, raw `DELETE FROM workspace_doc` of a folder's page fails with `workspace_doc_node_folder_doc_fk` and leaves folder intact (**red control**), and `DELETE FROM tenants` cascades to 0 nodes and 0 docs. **T13b (B6)** applies `0NNM_workspace_doc_node_doc_fk_no_action.sql` on PostgreSQL 16 and proves raw `DELETE FROM workspace_doc` fails (`23503`) while a leaf delete, a leaf channel move, a namespace delete, and `DELETE FROM tenants` pass cleanly. |
| **T14 hub + CLI** | Go (`internal/hub/wsdoc_folder_doc_test.go`, `cmd/spool/doctree_test.go`, `cmd/spool/doctree_help_test.go`) | Every section 12.4.1 route and 4xx code (`400`, `403 folder_doc_unlockable`, `403` `promptDocsGuardRename` on `PATCH /{doc}` renaming a folder's page under `/prompts` to `"sys"`, `404`, `409 folder_already_has_doc`, `409 folder_not_empty` with `has_own_doc`, `409 folder_doc_use_folder_route`, `409 doc_cap_reached`, `412 stale_rev`, `422`); `docs.read` refused on writes; `GET /{doc}` returns `folder_id`; `GET /nodes` defaults to pure `lft` order (`?order=tree\|folders-first\|name`, `400 bad_query` on others) and returns `doc` on folder; `GET /nodes/subtree/{node}` returns `lft` order and drops a second human's `0256` restricted document (**red control**) while marking the caller's own locked doc `restricted: true`; `POST /folders/{folder}/promote-doc` (including `409 promote_doc_has_grants` and `409 promote_doc_restricted`); `DELETE /folder-docs/{folder}`; Q1 = A sync on `PATCH /folders/{folder}` and `PATCH /{doc}`; CLI `--check`, `TestDocTreeHelpListsTheDispatchTable`, and hub round-trip for `folder --with-doc`, `folder-doc-add`, `folder-doc-delete`, `folder-promote`. |
| **T15 WUI e2e** | Chrome mock bundle (`csi-spl-wui/tests/e2e/qto-folder-as-doc.test.mjs`) | (a) Clicking a plain folder expands it and does not change the open doc. (b) Clicking a folder-with-page (`[data-has-doc="true"]`, `folder-doc` icon) opens its page in the right pane; clicking its chevron expands/collapses children independently. (c) New Folder dialog defaults "Create with a page" unchecked (Q2 = A); checking it creates both and opens the page. (d) Folder context menu "Add page" attaches and opens a page; "Promote first doc to page" promotes a plain folder's first child doc (Q3 = A); "Remove page" confirms, detaches it, and preserves children. (e) Deleting an empty folder with a page shows the confirmation naming its own page before `?recursive=1`. (f) Mixed folder/doc order (`lft`) and drag-reorder across a folder and a leaf doc sibling (Q7 = A). (g) Phone viewport (`<= 820 px`): drilling into a folder-with-page makes `ws-docs-heading` `drillEditable` and double-tapping/double-clicking it opens the page. (h) `i18n-parity`, `i18n-no-raw-text`, and `i18n-untranslated` stay green. |
| **T16 export** | Bash (`csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh`, `spl-workspace-docs-purge.tst.sh`) | Exporting a folder-with-page writes `<dir>/index.md` with children under `<dir>/` in `lft` parent-before-child order (and container stub for plain folders per Q4 = A); **red control**: neither a second human's `0256` restricted document nor the caller's own `restricted: true` document appears in the exported Markdown tree or wiki export; `do_spl_workspace_docs_purge` deletes/detaches nodes before `workspace_doc` and purges a workspace containing folder-with-page rows cleanly without tripping the cascade guard. |

#### 12.5.2 Build rows (~200 lines each, with line estimates and acyclic dependencies)

Each build row is scoped to ~200 lines with its own red test, file set, and
explicit dependency list. Sequential rows that touch the same file
(`B3a`/`B3b`/`B3c` on `wsdoc_tree.go`, `wsdoc_nodes.go`, `openapi.json`, and
`wsdoc_folder_doc_test.go`; `B4a`/`B4b` on `QtoFileTree.vue` and
`qto-folder-as-doc.test.mjs`) execute in dependency order (`B3c` after `B3b`
after `B3a`; `B4b` after `B4a`). `B4a` may be developed against the mock
bundle in parallel with `B3b`, while its landing waits on `B3a` and `B3b`.

**Acyclic dependency order (topological):** `B1` -> `B2a`, `B2d`, `B5a`; `B2a` -> `B2b`, `B2e`; `B2b` -> `B2c`; `B2b, B2e` -> `B3a`; `B2c, B2d, B3a, B5a` -> `B3b`; `B3b` -> `B3c`; `B3c` -> `B3d`; `B3a, B3b` -> `B4a`; `B3c, B4a` -> `B4b`; `B3a, B3b` -> `B5b`; `B1, B2a, B2b, B2c, B2d, B5a (dev & prd)` -> `B6`. (Zero cycles.)

| Row | Area & est. | File set | Depends on | Tests & red control |
|---|---|---|---|---|
| **B1** | `rdb` (~110 lines) | `csi-spl-rdb/src/sql/postgres/spool-hub/0NNN_workspace_doc_node_folder_doc.sql` (new; next free number claimed via `do_rdb_migration_next`), `csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh` | — | T13 (`PRE_PUSH_TIER=full`; red: raw `DELETE FROM workspace_doc` refused by `workspace_doc_node_folder_doc_fk`) |
| **B2a** | `store` (~180 lines: create, attach, detach, `docNodeSelect`) | `csi-spl-api/src/go/spool-hub-api/internal/store/{workspace_docs.go,workspace_doc_nodes.go,workspace_doc_folder_doc_test.go}` (`workspace_doc_folder_doc_test.go` new; `DocFolderCreate(with_doc)`, `DocFolderDocAttach`, `DocFolderDocDelete`, `docNodeSelect` `n.kind = 'folder'` + `c.kind = 'folder'` in `child_count`) | B1 | T12a,b,d,g,j,k (`PRE_PUSH_TIER=full`; red: raw `DELETE FROM workspace_doc` hits `workspace_doc_node_folder_doc_fk`) |
| **B2b** | `store` (~170 lines: `DocDelete`, `DocRename`, `DocHeadOf`) | `csi-spl-api/src/go/spool-hub-api/internal/store/{workspace_docs_kinds.go,wsdoc_hub.go,workspace_docs_kinds_test.go}` (`DocDelete` nodes-first + folder guard, `DocRename` Q1=A sync, `DocHead.FolderID` in `DocHeadOf`) | B2a | T12e,f(doc) (`PRE_PUSH_TIER=full`; red: `DocDelete` on folder's doc returns `ErrDocFolderDocUseFolderRoute`) |
| **B2c** | `store` (~190 lines: edit, delete subtree, promote) | `csi-spl-api/src/go/spool-hub-api/internal/store/{workspace_doc_node_edit.go,workspace_doc_node_edit_test.go}` (`DocFolderDocPromote`, `DocFolderDelete` `HasOwnDoc`, `docNodeSubtreeDelete` nodes-first, `DocFolderEdit` Q1=A sync) | B2b | T12c,f(folder),h (`PRE_PUSH_TIER=full`; red: `DocFolderDocPromote` refuses `ErrDocPromoteHasGrants` and `ErrDocPromoteRestricted`, non-recursive `DocFolderDelete` refuses `HasOwnDoc: true`) |
| **B2d** | `store` (~140 lines: channel move & namespace delete) | `csi-spl-api/src/go/spool-hub-api/internal/store/{channel_move_plan_postgres.go,channel_move_docs_postgres.go,channel_move_docs_postgres_test.go,workspace_doc_namespace.go,workspace_doc_namespace_test.go}` (`folder_doc_in_channel_move` guard + `dropSrcDocs` nodes-first for leaf docs + `DocNamespaceDelete` nodes-first) | B1 | T12l (`PRE_PUSH_TIER=full`; red: channel move linking a folder's page is refused in plan and apply) |
| **B2e** | `store` (~160 lines: `?order=` & node subtree) | `csi-spl-api/src/go/spool-hub-api/internal/store/{workspace_doc_nodes.go,workspace_doc_nodes_test.go}` (`DocNodesOrdered`, `DocNodeSubtree` with `0256` `human_lock` filter and `Restricted`) | B2a | T12i (`PRE_PUSH_TIER=full`; red: second human's restricted doc omitted from `DocNodeSubtree`) |
| **B3a** | `hub` (~195 lines: listing, `?order=`, subtree, head, `openapi.json`) | `csi-spl-api/src/go/spool-hub-api/internal/hub/{wsdoc_nodes.go,wsdoc_tree.go,openapi.json,wsdoc_folder_doc_test.go}` (`wsdoc_folder_doc_test.go` new; `docTreeStore` `DocNodesOrdered` + `DocNodeSubtree`, `handleDocTreeNodes` `?order=`, `GET /nodes/subtree/{node}` mounted in `routeDocTree` with `restricted`, `docTreeHead` `folder_id`, OpenAPI operations) | B2b, B2e | T14 listing/subtree (`go test ./internal/hub/...`; red: second human's `0256` restricted doc omitted from subtree, `400 bad_query` on invalid `?order=`, `TestOpenAPIRoutes`) |
| **B3b** | `hub` (~200 lines: folder-page lifecycle, lock guard, `openapi.json`) | `csi-spl-api/src/go/spool-hub-api/internal/hub/{wsdoc_nodes.go,wsdoc_tree.go,wsdoc_lock.go,openapi.json,wsdoc_folder_doc_test.go}` (`POST /folders` `with_doc`, `POST /folders/{folder}/doc` & `DELETE /folder-docs/{folder}` mounted in `routeDocTree`, `DELETE /folders/{folder}` `has_own_doc`, `DELETE /{doc}` guard, `handleDocTreeLock` `403 folder_doc_unlockable`, OpenAPI operations) | B2c, B2d, B3a, B5a | T14 lifecycle (`go test ./internal/hub/...`; red: `403 folder_doc_unlockable`, `409 folder_not_empty`, `409 folder_doc_use_folder_route`, `TestOpenAPIRoutes`) |
| **B3c** | `hub` (~195 lines: promote, Q1=A sync, `openapi.json`) | `csi-spl-api/src/go/spool-hub-api/internal/hub/{wsdoc_nodes.go,wsdoc_tree.go,openapi.json,wsdoc_folder_doc_test.go}` (`POST /folders/{folder}/promote-doc` mounted in `routeDocTree`, `PATCH /folders/{folder}` `doc_title_synced`, `PATCH /{doc}` `folder_name_synced` + `promptDocsGuardRename`, OpenAPI operation) | B3b | T14 promote/sync (`go test ./internal/hub/...`; red: `409 promote_doc_has_grants`, `403` `promptDocsGuardRename` on `/prompts` rename, `TestOpenAPIRoutes`) |
| **B3d** | `cli` (~160 lines) | `csi-spl-api/src/go/spool-hub-api/cmd/spool/{doctree.go,doctree_test.go,doctree_help.go,doctree_help_test.go}` (`folder --with-doc`, `folder-doc-add`, `folder-doc-delete`, `folder-promote`, `dtHelpVerbs`) | B3c | T14 CLI (`go test ./cmd/spool/...`; red: `--check` / missing folder-doc arg refused, `TestDocTreeHelpListsTheDispatchTable`) |
| **B4a** | `wui` (~190 lines: tree, click, drill, drop) | `csi-spl-wui/src/components/UiFileTree.vue`, `csi-spl-wui/src/utils/uiIcons.ts`, `csi-spl-wui/src/components/workspace-docs/{-doctree-api.ts,-doctree-mock.ts,QtoFileTree.vue,WorkspaceDocsPage.vue,WorkspaceDocsLayout.vue}`, `csi-spl-wui/src/composables/{useQtoTreeFolders.ts,useQtoTreeDrop.ts}`, `csi-spl-wui/src/node/test/e2e-shard-weights.txt`, `csi-spl-wui/tests/e2e/qto-folder-as-doc.test.mjs` (new) | B3a, B3b (may develop in parallel with B3b against mock; lands after B3a, B3b) | T15a,b,f,g (`typecheck` + `test:e2e`; red: plain folder click does not open doc, folder-with-page click opens doc, `ws-docs-heading` double-tap opens drilled folder page) |
| **B4b** | `wui` (~190 lines: dialogs, menus, i18n) | `csi-spl-wui/src/components/workspace-docs/WorkspaceDocNewDialog.vue`, `csi-spl-wui/src/composables/useQtoTreeEdits.ts`, `csi-spl-wui/src/components/workspace-docs/QtoFileTree.vue` (context menu), `csi-spl-wui/i18n/locales/*.json` (plus `cd csi-spl-orc && ./run -a do_spl_lang_review_gct` for new texts), `csi-spl-wui/tests/e2e/qto-folder-as-doc.test.mjs` | B3c, B4a | T15c,d,e,h (`typecheck` + `test:e2e` + `i18n-parity` / `i18n-no-raw-text` / `do_spl_lang_review_gct`; red: missing confirm on `Remove page` / non-empty `Delete`) |
| **B5a** | `orc` (~80 lines: purge) | `csi-spl-orc/src/bash/run/spl-workspace-docs-purge.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-docs-purge.tst.sh` | B1 | T16 purge (`spl-workspace-docs-purge.tst.sh`: deletes/detaches nodes before `workspace_doc`) |
| **B5b** | `orc` (~160 lines: export) | `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh`, `csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh` | B3a, B3b | T16 export (`doctree-export-md.tst.sh`; red: restricted doc omitted from export) |
| **B6** | `rdb` (~140 lines: follow-up `NO ACTION` FK + raw-delete test updates) | `csi-spl-rdb/src/sql/postgres/spool-hub/0NNM_workspace_doc_node_doc_fk_no_action.sql` (new; next free number claimed via `do_rdb_migration_next`; switches 3-col `workspace_doc_node_doc_fk (tenant_id, namespace_id, doc_id)` from `CASCADE` to `NO ACTION` and drops `workspace_doc_guard_folder_delete`), `csi-spl-api/src/go/spool-hub-api/internal/store/{workspace_doc_namespace_test.go,workspace_doc_translation_test.go,workspace_doc_versions_test.go,crosstenant_test.go}` (update raw `DELETE FROM workspace_doc` in `TestWorkspaceDocNamespaceTrees`, `TestDocTranslationSourceDeleteCascade`, `wsVerDeleteDoc` / `TestWorkspaceDocVersionDeleteRace`, and `TestCrossTenantEveryTable` to remove the node first or assert the `NO ACTION` refusal), `csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh` | B1, B2a, B2b, B2c, B2d, B5a live on dev & prd | T13b (`PRE_PUSH_TIER=full`; red: raw `DELETE FROM workspace_doc` fails with `23503`) |

### 12.6 Owner decisions (v1.1 — all 7 settled)

All seven questions were answered by the owner (HUM-10, topic `283e1d2c`,
polls `53466831` and `d47609e6`, answers `d846e392`, `9e7ab705`, and
`65ffdbb6`):

1. **Folder name vs attached page title sync:** **DECIDED: A** (`d846e392`; recommended). Folder `name` and attached `doc.title` stay in step by default; renaming either updates the other while they match; setting a deliberately different `doc.title` unlinks them.
2. **Default for "Create with a page" in the New Folder dialog:** **DECIDED: A** (`9e7ab705`; recommended). Unchecked (OFF) by default: a new folder is plain unless ticked.
3. **Migrating trees built under the interim convention:** **DECIDED: A** (`9e7ab705`; recommended). Ship the one-click **Promote first document to folder page** action (`POST /folders/{folder}/promote-doc`, WUI menu entry, and CLI `spool doctree folder-promote`) and run it over the existing interim-convention wiki import once B3 ships (obeying the fail-closed `promote_doc_has_grants` and `promote_doc_restricted` guards so no ACL grant is silently dropped and no solo-locked doc bypasses Q6).
4. **Plain folders (no page) on wiki export:** **DECIDED: A** (`9e7ab705`; recommended). A plain folder (`doc_id IS NULL`) with children exports as a simple container wiki page (folder name as title + children list).
5. **Interaction with namespaces and per-namespace table of contents** *(see the namespaces spec, separate lane)*: **DECIDED** (owner `65ffdbb6`; recommended). A namespace opens on its outline/TOC document; folder-as-document applies strictly to `kind = 'folder'` nodes under the root.
6. **Solo-human lock (`restricted_to_human`) on a folder's page:** **DECIDED: A** (`9e7ab705`; recommended). Refuse `PUT /v1/workspace/doctree/{doc}/lock {restricted: true}` on a folder's page (`403 folder_doc_unlockable`) because a folder is a shared structural container.
7. **Explorer ordering of folder-pages vs leaf documents:** **DECIDED: wiki order — pure `lft`, mixed** (owner poll `53466831` Q6 = A, answer `9e7ab705`; note: poll `53466831` lettered wiki order as option A, whereas the earlier draft had lettered folders-first as A). Folder pages and leaf documents sit interleaved in pure `lft` order (matching the wiki tree 1:1). Pure `lft` order already landed as the default in `docNodeSelect` (`workspace_doc_nodes.go:278`) via SPL-7489; B3a adds only the `?order=` query parameter and B4a updates WUI drag-drop (`useQtoTreeDrop.ts`) — no data migration or re-import required.
