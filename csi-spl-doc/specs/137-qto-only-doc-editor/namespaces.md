# Spec 137 addendum: Qto namespaces (separate, nested document trees)

Status: **Decided v0.5** (owner answered Q1..Q7 in §8; R7 W1–W3, N1–N4, R7-2 W1, N1–N2, and R7-3 W1 from `c-288` folded; issue SPL-7161, epic SPL-2398; agy `a-394`; awaiting R7 re-review pass).
Authority: this file is the authority for the Qto **namespace** entity (separate, nested document trees with title, description, URL slug, rules, and permanent slug redirects); `namespace-toc.md` (`SPL-7162`) owns the per-namespace **outline** document; [spec.md](spec.md) owns the unified file system architecture; [unified-fs.md](unified-fs.md) covers the `system` tenant and `?fs=`; [publish.md](publish.md) covers the Publish button. Docs only: this spec builds nothing (`../README.md` §2.4).
Source: owner HUM-10, topic `283e1d2c-c693-4a95-bdcf-4c0fee79efff` (msgs `d7a574b8`, `14698681`, `905d7ce0`, `b2e02d5c`, `67c91286`; poll `ed89b7e6` answer C `af44de62`; poll `2133daf3` answer A `13349dc8`; poll `919d4128` answers `c39e75be` + `b3871b3c`).

Placeholders used throughout: `<customer>`, `<team>`, `<customer>/<team>`, `<customer>/<team>-int`, `<workspace>`, `<ns_id>`, `<doc_id>`, `<slug>`, `<env>`. No customer, team, organisation, box, personal name, or wiki space key appears here.

---

## 0. Owner rules and scope boundaries

### 0.1 Binding owner decisions (topic `283e1d2c`)

| ref | decision |
|---|---|
| `d7a574b8`, poll `ed89b7e6` = C (`af44de62`) | Introduce **namespaces** in Qto. Each namespace is a **separate document tree** (its own hidden root and nested set), analogous to today's split between `fs=workspace` and `fs=repo`. |
| `14698681`, `905d7ce0` | Every namespace carries a **title**, a **description**, and a **URL slug**. |
| `b2e02d5c` | Every namespace carries its own **rules**: **publish target** (e.g. a wiki target, a repo target, or never published), **readers**, and **naming**. |
| `67c91286`, poll `2133daf3` = A (`13349dc8`) | **Namespaces nest.** Worked example: a `<customer>` namespace holds two child namespaces — `<customer>/<team>` (mirrors and publishes to a wiki) and `<customer>/<team>-int` (internal docs, never published). |
| poll `919d4128` (`c39e75be` + `b3871b3c`) | Q1=A (only `admin`, `product_owner`, `biz_owner` manage namespaces); Q2=A (children only narrow `readers`); Q3=B (no publish lock — any child may always override `publish`); Q4=A (no cross-namespace doc/folder move in v1); Q5=B (permanent old-slug redirect table); Q6=max depth **7**, max **100** namespaces per workspace (each keeps today's folder/doc caps); Q7=B (nested namespaces under `fs=repo` in v1 too). Full record in §8. |
| `namespace-toc.md` R1 (`36b806f4`), R3 (`65ffdbb6`), Q7=A (`e7fc8468`) | Every namespace has an **outline** doc (no `workspace_doc_node` row, title kept in sync with namespace title) that opens first when a user selects the namespace. Coordination & lifecycle split: §2.5, §5, §6.1, §6.4. |

### 0.2 Out of scope (sibling lanes, not owned here)

- **Folder-as-document**: specified in `csi-spl-doc/specs/120-qto-doc-tree/` (SPL-7158). Namespaces do not change how folders or documents render inside a tree.
- **Per-namespace outline doc internals**: specified in `namespace-toc.md` (`SPL-7162`). This spec establishes the authoritative per-namespace tree storage model and lifecycle hooks (§2.5) and does not duplicate the outline sync/reshape engine.
- **Wiki import/export worker implementation**: how a wiki connector authenticates, transforms pages, or syncs diffs lives in its own connector spec/lanes. This spec defines the namespace-level `publish` rule shape, inheritance, and enforcement boundary.
- **Cross-namespace move of documents or folders**: deferred past v1 (Q4=A).

---

## 1. Today, measured on `origin/master` (`a3f777a20`)

Every file and line reference below was verified on `origin/master` commit `a3f777a201777e0f6b84f7fe5587648c598d3349` (and `namespace-toc.md` on `origin/master` `5e3122b4d`).

### 1.1 Relational database (`csi-spl-rdb/src/sql/postgres/spool-hub/`)

Today a workspace has **exactly one** document tree, keyed directly by `tenant_id`. The `fs=repo` tree is achieved only by placing repository documents in a separate reserved tenant `'system'` rather than giving a workspace multiple trees:

| file:lines | what it enforces today | impact for namespaces |
|---|---|---|
| `0157_workspace_docs.sql:33-42, 84-91` | `workspace_doc (id, tenant_id, title, rev, ...)` with `UNIQUE (tenant_id, id)`, `ENABLE + FORCE ROW LEVEL SECURITY`, `tenant_scope` and `operator_scope`. No namespace column. | Gains `namespace_id NOT NULL` + composite FK `(tenant_id, namespace_id)`. |
| `0164_workspace_doc_description.sql:8-10` | `workspace_doc.description` (`<= 1000` chars). | Model for `workspace_doc_namespace.description` limit. |
| `0165_workspace_doc_node.sql:39-80` | `workspace_doc_node`: one nested set per `tenant_id`. `UNIQUE (tenant_id, id, kind)` (:56), `UNIQUE (tenant_id, lft)` (:60), `UNIQUE (tenant_id, rgt)` (:61), `workspace_doc_node_parent_fk (tenant_id, parent_id, parent_kind)` (:71-72), `workspace_doc_node_doc_fk (tenant_id, doc_id)` (:73-74), `workspace_doc_node_one_root ON (tenant_id) WHERE kind = 'root'` (:76), `workspace_doc_node_one_place ON (doc_id)` (:77), `workspace_doc_node_folder_name ON (tenant_id, parent_id, lower(name))` (:78-79), `workspace_doc_node_children ON (tenant_id, parent_id, lft)` (:80). Caps: `doc_count <= 10000`, `folder_count <= 1000` (:69-70). | Every tenant-scoped uniqueness constraint, index, and FK is scoped to `(tenant_id, namespace_id)` so each namespace holds its own `1..2n` nested set and hidden root. `workspace_doc_node_one_root` is dropped ONLY in Migration 2 (`NS-1b`) after `NS-2` replaces `ON CONFLICT (tenant_id) WHERE kind = 'root'` (§5). |
| `0165_workspace_doc_node.sql:94-106` | `workspace_doc_node_fixed()` forbids updating `kind` or `tenant_id`. | Also forbids updating `namespace_id`. |
| `0165_workspace_doc_node.sql:114-141` | `workspace_doc_node_count()` aggregates inserted/deleted rows `GROUP BY tenant_id` and updates `WHERE r.tenant_id = c.tenant_id AND r.kind = 'root'`. | Must aggregate `GROUP BY tenant_id, namespace_id` and match `r.namespace_id = c.namespace_id`. |
| `0165_workspace_doc_node.sql:156-234` | `workspace_doc_node_ns()` keys its statement-stamp guard by `md5(v_tenant)` (:172), locks `WHERE tenant_id = v_tenant AND kind = 'root' FOR UPDATE` (:177), and validates bounds across all rows of `v_tenant` (:190-192) with depth `<= 33` (:208). | Must key by `(v_tenant, v_ns)`, lock that namespace's root, and scan only `WHERE tenant_id = v_tenant AND namespace_id = v_ns`. |
| `0191_system_doc_tenant.sql:50-66` | Inserts reserved tenant `'system'` (suspended, no host, no channels) and adds permissive `FOR SELECT USING (tenant_id = 'system')` policies on `workspace_doc_node`, `workspace_doc`, `workspace_doc_item`, `workspace_doc_rev_log`. | `workspace_doc_namespace` and `workspace_doc_namespace_alias` get the same `tenant_scope`, `operator_scope`, and permissive `FOR SELECT` for `'system'`. |
| `0192_workspace_doc_acl.sql:58-70` | `workspace_doc_acl_effect()` joins ancestors by `up.tenant_id = n.tenant_id AND up.lft <= n.lft AND up.rgt >= n.rgt` (:65). | **Critical**: without `AND up.namespace_id = n.namespace_id`, overlapping `lft`/`rgt` ranges across namespaces in the same tenant would leak ACL grants between trees. |
| `0256_workspace_doc_restricted_to_human.sql:48-67` | Adds `workspace_doc.restricted_to_human` and `AS RESTRICTIVE` policy `human_lock` on `workspace_doc`, `workspace_doc_item`, `workspace_doc_rev_log` (not on `workspace_doc_node`, whose bounds stay visible to nested-set maintenance). | Preserved unchanged; stays stricter than namespace `readers`. |
| `0279_hours_norm.sql:21-27` | Seeds a system-grant RBAC permission (`hours.norm`) to `biz_owner`, `product_owner`, `admin` in `rbac_permissions` and `rbac_role_permissions`. | Exact model for `docs.namespaces` (Q1=A). |
| `0344_agent_split_kind_reporting.sql` + remote claims | Highest landed migration at draft base `a3f777a20` is `0344`; `git ls-remote origin 'refs/rdb-claims/*'` showed claims through `0346`. | Build lanes `NS-1a` and `NS-1b` each claim their next free number via `do_rdb_migration_next` (§5). |

### 1.2 Hub store, API routes, and CLI (`csi-spl-api/src/go/spool-hub-api/`)

- **How `fs=workspace` vs `fs=repo` works today**:
  - `internal/hub/wsdoc_tree.go:92-95, 178-205`: `docTreeCaller()` parses `?fs=` (`""` or `"workspace"` -> caller's verified tenant; `"repo"` -> swaps `tenant = store.SystemTenant` at :202, enforcing `repoDocsWriter` at :196-201 for non-read calls, rejecting any other `fs` with `400 bad_query` at :181-184).
  - `internal/store/system_tenant.go:10`: `const SystemTenant = "system"`.
  - `internal/rbac/rbac.go:3, 40-41, 64-69, 145`: the hub asks for a permission id at every entry point, never a role name (`TestRBACSeedMatchesDefaults` in `internal/store/humans_rbac_test.go` verifies `rbac.Defaults` matches `rbac_role_permissions`).
  - `cmd/spool/doctree.go:108-116, 153-159`: CLI reads `$SPOOL_DOCTREE_FS` (`""`, `workspace`, `repo`) and appends `?fs=` to every `/v1/workspace/doctree` request.
- **API routes (`internal/hub/wsdoc_tree.go:122-152`, `internal/hub/wsdoc_nodes.go:33-188`)**:
  - `GET / POST /v1/workspace/doctree` (list/create docs)
  - `GET /v1/workspace/doctree/nodes` (`?parent=`, none = tenant's single root)
  - `POST /v1/workspace/doctree/folders`, `PATCH / DELETE /v1/workspace/doctree/folders/{folder}` (non-empty delete returns `409 folder_not_empty {folders, documents}` at `wsdoc_nodes.go:175-180` unless `?recursive=1`)
  - `POST /v1/workspace/doctree/nodes/{node}/move`
  - `GET / PATCH / DELETE /v1/workspace/doctree/{doc}` and `/children`, `/subtree`, `/grid`, `/items`, `/topic`, `/lock`, `/images`, `/media`, `/assets`, `/search`.
- **Store queries that assume one root / one nested set per `tenant_id`**:
  - `internal/store/workspace_doc_nodes.go`: `docNodeLockRoot` (:102-111 — specifically :103-104 runs `INSERT INTO workspace_doc_node (tenant_id, lft, rgt, kind) VALUES ($1, 1, 2, 'root') ON CONFLICT (tenant_id) WHERE kind = 'root' DO NOTHING`), `docNodeParentOf` (:122-147), `docNodeAppend` (:158-176), `docNodeSelect` (:250-263), `DocNodes` (:268-301), `docNodeIsFolder` (:304-317).
  - `internal/store/workspace_doc_node_edit.go`: `docNodeFolderOf` (:80-94), `DocFolderEdit` (:98-116), `DocFolderDelete` (:121-146), `docNodeSubtreeDelete` (:151-168).
  - `internal/store/workspace_doc_node_move.go`: `docNodeMovingOf` (:42-62), `docNodeMoveSQL` (:68-83), `DocNodeMoveAt` (:109-146), `docNodeMoveSlot` (:151-172).
  - `internal/store/workspace_docs.go:308-370` (`DocCreateIn`, `DocCreateRestricted`, `docCreate`, `docCreatePlace`).
  - `internal/store/workspace_docs_kinds.go:130-200` (`DocDelete`, `docNodeGapOpen`, `docNodeGap.close`).
  - `internal/store/wsdoc_hub.go:49-125` (`wsDocHeadSQL`, `DocList`, `DocHeadOf`, `DocSearch`).
  - `internal/store/search_docs_postgres.go:95-125` (`searchDocsSQL`, `SearchDocs` for global Omnibox search).
  - `internal/store/channel_move_docs_postgres.go:87-161` (`srcDocNodes`, `dropSrcDocs`, `placeDocNodes` — locks root and shifts `workspace_doc_node` by `tenant_id` alone) and `internal/channelmove/catalogue.go:120-124, 211-212` (gate C2 `catalogue_test.go` requires every table with `tenant_id` to be classified).
  - Six Go test files raw-insert into `workspace_doc` / `workspace_doc_node` omitting `namespace_id`: `internal/channelmove/proof_test.go:595`, `internal/store/channel_move_plan_test.go:575`, `crosstenant_test.go:526, 540-541`, `search_docs_test.go:261`, `spec_sync_schema_test.go:43`, and `system_tenant_test.go:88` (plus `workspace_doc_nodes_test.go`). All must pass `namespace_id` before `NS-1b` drops the compat trigger.
- **Orchestration actions and SQL tests outside `csi-spl-api` (`csi-spl-orc/src/bash/`, R7-3 W1)**:
  - `csi-spl-orc/src/bash/run/spl-workspace-docs-purge.func.sh:190, 206, 213-214`: locks roots via `WHERE tenant_id = :'tenant' AND kind = 'root' FOR UPDATE` (:190), reads only `rgt` (:206), and closes the gap via `UPDATE workspace_doc_node ... WHERE tenant_id = :'tenant' AND rgt > :rgt0` (:213-214) with no `namespace_id` filter — on any multi-namespace workspace this shifts sibling namespaces' bounds and causes `workspace_doc_node_ns` to roll back the purge.
  - `csi-spl-orc/src/bash/run/spl-wsdoc-backup.func.sh:135-170`: dumps `workspace_doc_node` `ORDER BY x.lft` (:142) and backs up only `docs.jsonl`, `items.jsonl`, `nodes.jsonl` (missing `workspace_doc_namespace` and `workspace_doc_namespace_alias`).
  - `csi-spl-orc/src/bash/run/spl-issue-ref-scan.func.sh:95-98`: verified read-only scan of `workspace_doc_node` (`title`, `description`) by `tenant_id` alone — no single-root or nested-set bounds assumption (safe under multi-namespace).
  - Five orc Postgres test suites raw-insert into `workspace_doc` / `workspace_doc_node` without `namespace_id` (and would go red when `NS-1b` drops `workspace_doc_ns_compat`): `csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh:92-112` (18+ inserts, `SQL_ROOT` using `ON CONFLICT (tenant_id) WHERE kind = 'root'`, and `:311` asserting `workspace_doc_node_one_root`), `spl-doc-tree-repair.tst.sh:84`, `spl-doc-tree-check.tst.sh:76`, `spl-workspace-docs-purge.tst.sh:181, 194-197`, and `workspace-docs-migration.tst.sh:77, 129-130`.

### 1.3 Web UI (`csi-spl-wui/`)

- **Route**: `src/pages/workspace/docs.vue:1-15` is a thin async shell loading `WorkspaceDocsLayout.vue` (kept thin for the 100 B initial-chunk budget, :4-5). There are no sub-routes under `src/pages/workspace/` today.
- **Layout & page**:
  - `src/components/workspace-docs/WorkspaceDocsLayout.vue:17-48, 69`: renders `QtoFileTree` on the left (`?repo=<path>` switches right pane to `WorkspaceRepoDoc`, else `WorkspaceDocsPage`).
  - `src/components/workspace-docs/WorkspaceDocsPage.vue:127-134`: reads `?doc=<uuid>`, `?view=doc|grid`, `?q=<filter>`, `?in=<key>` (mobile drill-down).
- **File tree & repo branch**:
  - `src/components/workspace-docs/QtoFileTree.vue:205-207, 273, 275-308`: mounts one workspace root `/` (`useQtoTreeFolders.ts:15, 30, 189-191`) plus one `Repository` row (`r:`, `useQtoTreeRepo.ts:27, 70-80`).
  - **Measured gap**: `src/components/workspace-docs/-repo-docs.ts:4-6, 26` still reads the Spec 075 bucket (`GET /v1/docs/tree.json` and `GET /v1/docs/<path>`), not `/v1/workspace/doctree?fs=repo`. Only the hub API and `spool doctree` CLI use `?fs=repo` today.
  - `src/components/workspace-docs/-doctree-api.ts:144-191`: `useDocTree()` calls `/v1/workspace/doctree...` with no namespace selector.
- **URL helpers & route matchers**:
  - `src/components/workspace-docs/-doc-anchor.ts:39-41`: `docLink()` hardcodes `path: '/workspace/docs'`.
  - `src/utils/section-strip.mjs:35`: `railLinkSection()` checks `p === '/workspace/docs'` (exact match — does NOT match `/workspace/docs/...` yet; `src/utils/topic-pane.mjs:111` delegates to `railLinkSection`).
  - `src/utils/signed-out-redirect.mjs:64, 73` and `src/utils/signed-out-redirect-script.mjs:70`: already match `p === root || p.startsWith(root + '/')` for `'/workspace/docs'`.
  - `src/utils/search-results.mjs:302`: builds `/workspace/docs?doc=${doc}&view=doc${at}`.
  - `firebase.json:108-110`: SPA catch-all `"source": "**", "destination": "/200.html"` already serves client-side sub-paths under `/workspace/docs/...`.

---

## 2. Data model and nested-set consequences

### 2.1 `workspace_doc_namespace` and `workspace_doc_namespace_alias` tables

```sql
CREATE TABLE workspace_doc_namespace (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    parent_id   uuid        NULL,
    slug        text        NOT NULL,
    title       text        NOT NULL CHECK (length(title) BETWEEN 1 AND 500),
    description text        NOT NULL DEFAULT '' CHECK (length(description) <= 1000),
    is_default  boolean     NOT NULL DEFAULT false,
    rules       jsonb       NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(rules) = 'object'),
    created_by  text        NOT NULL DEFAULT '' CHECK (length(created_by) <= 200),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_namespace_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT workspace_doc_namespace_slug_fmt CHECK (
        slug ~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$'
    ),
    CONSTRAINT workspace_doc_namespace_default_shape CHECK (
        NOT is_default OR (parent_id IS NULL AND slug = 'default')
    ),
    CONSTRAINT workspace_doc_namespace_top_reserved CHECK (
        parent_id IS NOT NULL OR is_default
        OR slug NOT IN ('default', 'repo', 'new', 'settings', 'search')
    ),
    CONSTRAINT workspace_doc_namespace_no_self CHECK (parent_id IS DISTINCT FROM id),
    CONSTRAINT workspace_doc_namespace_parent_fk FOREIGN KEY (tenant_id, parent_id)
        REFERENCES workspace_doc_namespace (tenant_id, id) ON DELETE RESTRICT
);

-- Slug unique among siblings (top-level and child levels)
CREATE UNIQUE INDEX workspace_doc_namespace_top_slug
    ON workspace_doc_namespace (tenant_id, slug) WHERE parent_id IS NULL;
CREATE UNIQUE INDEX workspace_doc_namespace_child_slug
    ON workspace_doc_namespace (tenant_id, parent_id, slug) WHERE parent_id IS NOT NULL;

-- At most one default namespace per workspace
CREATE UNIQUE INDEX workspace_doc_namespace_one_default
    ON workspace_doc_namespace (tenant_id) WHERE is_default;

CREATE INDEX workspace_doc_namespace_parent
    ON workspace_doc_namespace (tenant_id, parent_id, slug);

-- Permanent old-slug redirect table (owner decision Q5 = B):
-- maps every retired full slug path (1..7 segments) directly to its target namespace UUID.
CREATE TABLE workspace_doc_namespace_alias (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    old_path     text        NOT NULL CHECK (
        old_path ~ '^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:/[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?){0,6}$'
    ),
    namespace_id uuid        NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_namespace_alias_uniq UNIQUE (tenant_id, old_path),
    CONSTRAINT workspace_doc_namespace_alias_ns_fk FOREIGN KEY (tenant_id, namespace_id)
        REFERENCES workspace_doc_namespace (tenant_id, id) ON DELETE CASCADE
);

CREATE INDEX workspace_doc_namespace_alias_ns
    ON workspace_doc_namespace_alias (tenant_id, namespace_id);
```

Note on columns added by sibling `namespace-toc.md` (`SPL-7162` migration `NO-01`, see §2.5):
- `outline_doc_id uuid NOT NULL` (deferrable composite FK `(tenant_id, namespace_id, outline_doc_id) -> workspace_doc (tenant_id, namespace_id, id)`, `UNIQUE (tenant_id, outline_doc_id)`).
- `unfiled_folder_id uuid NULL` (composite FK `(tenant_id, namespace_id, unfiled_folder_id) -> workspace_doc_node (tenant_id, namespace_id, id)`, backed by `workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)` in §2.4 / §5.1 step 7).
- There is **no** `root_node_id` column: each namespace's hidden root is uniquely identified by `(tenant_id, namespace_id) WHERE kind = 'root'` (`workspace_doc_node_ns_one_root`).

Key design points:
- **Slug format**: lowercase ASCII letters, digits, and interior hyphens, 1..63 characters (`^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$`). Reserved top-level slugs (`default`, `repo`, `new`, `settings`, `search`) are blocked for non-default namespaces so URLs never collide with app routes or `fs=repo` (`/workspace/docs/repo/...`). Sibling uniqueness is enforced per `(tenant_id, parent_id)` — so `<customer-a>/docs` and `<customer-b>/docs` can both exist.
- **Default namespace**: every workspace (and `system` for `fs=repo`) has one `is_default = true`, `parent_id IS NULL`, `slug = 'default'` namespace. It cannot be deleted, renamed in slug, or reparented (enforced by trigger + API). Its `title`, `description`, and `rules` may be edited.
- **Race-safe 100-namespace cap (Q6, R7 N4)**: max **100 namespaces per workspace**. Every structural write on `workspace_doc_namespace` (create, rename slug, move, delete) acquires the tenant's **default namespace row `FOR UPDATE`** (`SELECT id FROM workspace_doc_namespace WHERE tenant_id = $1 AND is_default FOR UPDATE`) FIRST in the transaction — the exact serialization pattern of `0165`'s root lock. Inside the deferred constraint trigger `workspace_doc_namespace_tree`, the trigger ALSO takes `SELECT 1 FROM workspace_doc_namespace WHERE tenant_id = v_tenant AND is_default FOR UPDATE` before counting `<= 100` and walking `parent_id`, so even two concurrent direct-SQL inserts at 99 serialize under READ COMMITTED and the second fails at 101.
- **Permanent old-slug redirects (Q5 = B, R7 N2)**:
  - Whenever a namespace's `slug` changes (`PATCH`) or its `parent_id` changes (`POST /move`), under the tenant's default-namespace `FOR UPDATE` lock, the store computes the **new full path of the target namespace AND every descendant namespace** in its subtree.
  - **Subtree alias collision check (R7 N2)**: every one of those new full paths (target + every descendant) is checked against `workspace_doc_namespace_alias`. If ANY new path matches an alias belonging to a **different** namespace (`alias.namespace_id <> affected.id`), the whole transaction is refused with `409 slug_reserved_by_redirect` naming the colliding path. If a namespace reclaims one of its **own** previous paths (`alias.namespace_id = affected.id`), that self-alias row is deleted.
  - **Atomic alias recording**: in the same transaction, the store inserts `(tenant_id, old_full_path, id)` into `workspace_doc_namespace_alias` for the changed namespace **and for every descendant namespace** whose full slug path changed (e.g. renaming `<customer>` to `<customer-v2>` records aliases for `<customer>`, `<customer>/<team>`, and `<customer>/<team>-int`).
  - **No redirect chains**: every alias points to `namespace_id` (UUID), never to another path string. Resolving an alias joins `workspace_doc_namespace` and computes the target's current canonical `path` in one hop, even after repeated renames or moves.
  - **Delete cleanup**: deleting a namespace cascades (`ON DELETE CASCADE`) to its alias rows so retired paths of a deleted namespace are freed.
- **RLS**: both `workspace_doc_namespace` and `workspace_doc_namespace_alias` carry `ENABLE ROW LEVEL SECURITY` + `FORCE ROW LEVEL SECURITY` with `0157`'s fail-closed `tenant_scope`, `operator_scope`, and `0191`'s permissive `FOR SELECT USING (tenant_id = 'system')` policy (`doc_ns_select_repo` / `doc_ns_alias_select_repo`).

### 2.2 Depth limits and cycle prevention

- **Namespace nesting depth (Q6)**: max **7 levels** (`depth = 1` for a top-level namespace such as `<customer>`, `depth = 2` for `<customer>/<team>`, ..., up to `depth = 7`). Enforced by the deferred constraint trigger `workspace_doc_namespace_tree` (`AFTER INSERT OR UPDATE OF parent_id`) under the tenant's default-namespace `FOR UPDATE` lock:
  - Walks `parent_id` up to `NULL`; hitting `NEW.id` or exceeding `v_max = 7` steps raises `check_violation` (`workspace_doc_namespace_tree`), preventing both cycles and depth > 7 even under concurrent reparenting.
  - Checks `count(*) <= 100` for `v_tenant` under the same `FOR UPDATE` lock (race-safe cap, R7 N4).
- **Document/folder tree depth inside a namespace (Q6)**: unchanged at **32 levels under the namespace's hidden root** (`v_depth <= 33` in `workspace_doc_node_ns`, `0165:208`). Namespace nesting depth and intra-namespace folder depth are independent: `<customer>/<team>` still gets the full 32 folder levels and full `1,000` folders / `10,000` documents caps inside its own tree.

### 2.3 Ownership invariant: every node and document belongs to exactly one namespace

1. **`workspace_doc` carries `namespace_id uuid NOT NULL`**:
   - Composite unique key: `CONSTRAINT workspace_doc_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)`.
   - Foreign key: `FOREIGN KEY (tenant_id, namespace_id) REFERENCES workspace_doc_namespace (tenant_id, id) ON DELETE RESTRICT`.
2. **`workspace_doc_node` carries `namespace_id uuid NOT NULL`**:
   - Foreign key to namespace: `FOREIGN KEY (tenant_id, namespace_id) REFERENCES workspace_doc_namespace (tenant_id, id) ON DELETE RESTRICT`.
   - Foreign key to document: `FOREIGN KEY (tenant_id, namespace_id, doc_id) REFERENCES workspace_doc (tenant_id, namespace_id, id) ON DELETE CASCADE`.
   - Together with `workspace_doc_node_one_place UNIQUE (doc_id) WHERE doc_id IS NOT NULL` (`0165:77`), PostgreSQL itself guarantees:
     - every folder node belongs to exactly one namespace,
     - every document (standard or outline) belongs to exactly one namespace,
     - a document's node can NEVER live in a different namespace from its `workspace_doc` row, and
     - a parent node and child node can NEVER live in different namespaces.

### 2.4 Nested-set (`lft`/`rgt`) consequences

Authoritative storage model (per owner poll `ed89b7e6` = C `af44de62`: *"a namespace is a SEPARATE TREE per namespace"*): **one independent nested set per `(tenant_id, namespace_id)`**, each with its own hidden `kind = 'root'` row at `lft = 1`. Moving from one nested set per `tenant_id` to one per `(tenant_id, namespace_id)` updates every constraint, index, trigger, and query on `workspace_doc_node`:

| object | before (`0165` / `0192`) | after (namespaced) | why |
|---|---|---|---|
| Root uniqueness | `workspace_doc_node_one_root` `UNIQUE (tenant_id) WHERE kind = 'root'` | Add `workspace_doc_node_ns_one_root` `UNIQUE (tenant_id, namespace_id) WHERE kind = 'root'` in Migration 1 (`NS-1a`); drop legacy `workspace_doc_node_one_root` ONLY in Migration 2 (`NS-1b`) after `NS-2` is deployed on dev & prd (§5, R7 W1). | Each namespace gets its own hidden root at `lft = 1` without breaking draining old pods (`42P10`). |
| `workspace_doc_node_lft_once`, `_rgt_once` | `UNIQUE (tenant_id, lft)` / `(tenant_id, rgt)` | `UNIQUE (tenant_id, namespace_id, lft)` / `(tenant_id, namespace_id, rgt)` | Each namespace starts its own `1..2n` interval independently. |
| `workspace_doc_node_tenant_id` + `parent_fk` | `(tenant_id, id, kind)` | `(tenant_id, namespace_id, id, kind)` | Prevents cross-namespace parent links at the FK layer. |
| `workspace_doc_node_tenant_ns_id` *(new, R7-2 N1)* | *(none — `id` PK only)* | `UNIQUE (tenant_id, namespace_id, id)` | Exact 3-column unique key required by PostgreSQL for `NO-01`'s `unfiled_folder_id` composite FK `(tenant_id, namespace_id, unfiled_folder_id) -> workspace_doc_node (tenant_id, namespace_id, id)` (§2.1, §2.5). |
| `workspace_doc_node_folder_name` | `(tenant_id, parent_id, lower(name))` | `(tenant_id, namespace_id, parent_id, lower(name))` | Consistent leading prefix for per-namespace lookups. |
| `workspace_doc_node_children` | `(tenant_id, parent_id, lft)` | `(tenant_id, namespace_id, parent_id, lft)` | Listing a namespace's folder scans only that namespace. |
| `workspace_doc_node_fixed()` | Refuses changing `kind` or `tenant_id` | Also refuses changing `namespace_id` | A node stays in its namespace in v1 (Q4=A); its bounds are tied to its namespace's root counters and interval. |
| `workspace_doc_node_count()` | `GROUP BY tenant_id`, updates `r.tenant_id = c.tenant_id` | `GROUP BY tenant_id, namespace_id`, updates `r.tenant_id = c.tenant_id AND r.namespace_id = c.namespace_id` | Each namespace root tracks its own `doc_count` (cap `10,000`) and `folder_count` (cap `1,000`) per Q6. |
| `workspace_doc_node_ns()` | Guard key `md5(v_tenant)`, locks & scans `WHERE tenant_id = v_tenant` | Guard key `md5(v_tenant \|\| '/' \|\| v_ns::text)`, locks & scans `WHERE tenant_id = v_tenant AND namespace_id = v_ns` | Validation and root lock stay O(nodes in one namespace); concurrent edits in `<customer>/<team>` and `<customer>/<team>-int` do not contend on one lock. |
| `workspace_doc_acl_effect()` (`0192:64-65`) | `up.tenant_id = n.tenant_id AND up.lft <= n.lft AND up.rgt >= n.rgt` | `up.tenant_id = n.tenant_id AND up.namespace_id = n.namespace_id AND up.lft <= n.lft AND up.rgt >= n.rgt` | Prevents ACL leakage between overlapping `(lft, rgt)` intervals in sibling namespaces. |
| Go store & orc shifts, locks, backups, and fixtures (R7-3 W1) | `WHERE tenant_id = $1 AND ...` in `workspace_doc_nodes.go`, `_node_edit.go`, `_node_move.go`, `workspace_docs_kinds.go`, `channel_move_docs_postgres.go`; orc `spl-workspace-docs-purge.func.sh:190, 206, 213-214` and `spl-wsdoc-backup.func.sh:142`; raw-insert fixtures in 5 orc Postgres tests (`workspace-doc-node.tst.sh`, `spl-doc-tree-repair.tst.sh`, `spl-doc-tree-check.tst.sh`, `spl-workspace-docs-purge.tst.sh`, `workspace-docs-migration.tst.sh`) and 6 Go tests (`proof_test.go`, `channel_move_plan_test.go`, `crosstenant_test.go`, `search_docs_test.go`, `spec_sync_schema_test.go`, `system_tenant_test.go`) | Go store (`NS-2`): `WHERE tenant_id = $1 AND namespace_id = $2 AND ...`, `ON CONFLICT (tenant_id, namespace_id) WHERE kind = 'root' DO NOTHING`, plus `namespace_id` on all 6 Go test raw inserts. Orc (`NS-orc`, before `NS-1b`): `spl-workspace-docs-purge.func.sh` locks roots `ORDER BY namespace_id FOR UPDATE`, reads `(rgt0, ns0)` per doc, and closes gaps with `AND namespace_id = NULLIF(:'ns0', '')::uuid`; `spl-wsdoc-backup.func.sh` orders `nodes.jsonl` by `(namespace_id, lft)` and exports `namespaces.jsonl` + `namespace_aliases.jsonl` (tenant ownership + counts + sha256); all 5 orc Postgres tests supply explicit `namespace_id` (and `workspace-doc-node.tst.sh:92, 311` uses `(tenant_id, namespace_id)` conflict target + `workspace_doc_node_(ns_)?one_root`). (`spl-issue-ref-scan.func.sh:95-98` verified read-only by `tenant_id`, no change required.) | Every Go and orc shift, gap-close, root lock, backup, and test fixture stays isolated per namespace and green once `NS-1b` drops `workspace_doc_node_one_root` and `workspace_doc_ns_compat`. |
| `channel_move_docs_postgres.go` | Locks single `<SRC>` root, shifts all moved docs in one loop | Groups moved docs by `namespace_id`, locks each affected `<SRC>` namespace root in deterministic `namespace_id` order, closes gaps per namespace, places into `<DST>`'s default namespace | Prevents cross-namespace bound corruption when a channel links docs from multiple namespaces. |

### 2.5 Coordination with `namespace-toc.md` (`SPL-7162`, R7 W2 + W3)

Per `namespace-toc.md:4`, `namespaces.md` is authoritative for the namespace entity and tree storage model; `namespace-toc.md` owns the per-namespace outline document (`doc_kind = 'namespace_outline'`, `outline_doc_id`, `unfiled_folder_id`, sync/reshape engine).

1. **Authoritative model**: partitioned nested set per `(tenant_id, namespace_id)` (§2.4), `workspace_doc.namespace_id NOT NULL` (§2.3), no `root_node_id` column, and canonical lookup route `GET /v1/workspace/doctree/namespaces/by-path/{path...}` (§6.1).
2. **Outline lifecycle split (`NS-1a` vs `NO-01`)**:
   - `NS-1a` creates `workspace_doc_namespace`, seeds the default namespace per existing tenant (including `system`), and backfills `workspace_doc.namespace_id` / `workspace_doc_node.namespace_id` WITHOUT creating outline docs yet (the `doc_kind` column and outline schema live in `SPL-7162` `NO-01`).
   - `NO-01` (`SPL-7162`'s migration, sequenced AFTER `NS-1b` so `NS-1a`'s temporary compat trigger is retired before `outline_doc_id` becomes `NOT NULL`) adds `workspace_doc.doc_kind` (`'standard' | 'namespace_outline'`), adds `workspace_doc_namespace.outline_doc_id` and `unfiled_folder_id`, backfills one outline `workspace_doc` + hidden root item (`title = namespace.title`, `doc_kind = 'namespace_outline'`, NO `workspace_doc_node` row) for **every existing namespace** (all seeded defaults, `system`, and any user-created namespaces), and then sets `outline_doc_id NOT NULL` with its deferrable composite FK.
   - Once `NO-01` is applied, `NamespaceCreate` (`POST /v1/workspace/doctree/namespaces`) creates the namespace header, its hidden `workspace_doc_node` root `(1, 2)`, AND its outline `workspace_doc` (`doc_kind = 'namespace_outline'`, `title = namespace.title`) in one transaction (R1 `36b806f4`), and `PATCH /namespaces/{ns}` keeps `namespace.title` and `outline_doc.title` in sync in the same transaction (Q7=A).
3. **Amendments required in landed `namespace-toc.md` (`SPL-7162`, master `5e3122b4d`)** (routed by the dispatch holder; NOT edited by this lane):
   - Replace the shared per-tenant set / `root_node_id` / `[ns_lft, ns_rgt]` / "shifts namespace B by delta" wording and test (`namespace-toc.md:35-45, 82, 180, 370`) with the partitioned `(tenant_id, namespace_id)` set (`[1, 2m]`, no `root_node_id` column, lock `(tenant_id, namespace_id) WHERE kind = 'root'`, isolation test asserting namespace B bounds are untouched).
   - Change `workspace_doc.namespace_id` from `NULL` (`namespace-toc.md:87`) to `NOT NULL` (created and backfilled by `NS-1a`; `NO-01` adds only `doc_kind`, `outline_doc_id`, `unfiled_folder_id`).
   - Scope `outline_doc_id` and `unfiled_folder_id` composite FKs (`namespace-toc.md:94-95`) to include `namespace_id`: `(tenant_id, namespace_id, outline_doc_id) -> workspace_doc (tenant_id, namespace_id, id)` (backed by `workspace_doc_tenant_ns_id`) and `(tenant_id, namespace_id, unfiled_folder_id) -> workspace_doc_node (tenant_id, namespace_id, id)` (backed by `NS-1a`'s `workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)`, R7-2 N1).
   - Update the lookup route citation (`namespace-toc.md:322`) from `GET /v1/workspace/doctree/namespaces/<slug>` to `GET /v1/workspace/doctree/namespaces/by-path/{path...}` (with optional `?fs=workspace|repo`), reading `outline_doc_id` from `NamespaceView` (no `root_node_id`).

---

## 3. URL shape and fit with `/workspace/docs`

### 3.1 Canonical URLs

| target | URL (locale prefix `/<lang>` optional via `localePath`) | notes |
|---|---|---|
| Workspace default namespace | `/workspace/docs` | 100% backwards-compatible with every existing bookmark, sidebar link, and `/docs` redirect (`docs-home.mjs:8-10`). |
| Document in default namespace | `/workspace/docs?doc=<doc_id>&view=doc#ws-doc-<item_id>` | Unchanged from today. |
| Top-level workspace namespace | `/workspace/docs/<customer>` | Resolves `slug = '<customer>'` where `parent_id IS NULL`. |
| Nested workspace namespace | `/workspace/docs/<customer>/<team>` | Walks `parent_id` chain `<customer>` -> `<team>` (up to 7 segments, Q6). |
| Sibling internal namespace | `/workspace/docs/<customer>/<team>-int` | Separate tree; same query params `?doc=`, `?view=doc\|grid`, `?q=`, `?in=`, `#ws-doc-<item_id>`. |
| Document in nested namespace | `/workspace/docs/<customer>/<team>?doc=<doc_id>&view=doc#ws-doc-<item_id>` | Preserves Spec 138 stable `#ws-doc-<item_id>` and `~<8hex>` anchors (`-doc-anchor.ts:10-35`). |
| Retired / renamed namespace URL (Q5 = B) | `/workspace/docs/<old-customer>/<team>?doc=<doc_id>#ws-doc-<item_id>` | `GET /namespaces/by-path/<old-customer>/<team>` hits `workspace_doc_namespace_alias`, returns current `NamespaceView` with `redirect_from`, and WUI performs `router.replace` to `/workspace/docs/<new-customer>/<team>?doc=<doc_id>#ws-doc-<item_id>` (preserving query + hash). |
| Legacy doc link (no slug path) | `/workspace/docs?doc=<doc_id>` where `<doc_id>` is in `<customer>/<team>` | `GET /v1/workspace/doctree/{doc}` returns `namespace_id` and `namespace_path` (`"<customer>/<team>"`); WUI calls `router.replace` to `/workspace/docs/<customer>/<team>?doc=<doc_id>...` without losing `#ws-doc-<item_id>`. |
| Repository default namespace (`fs=repo`, Q7 = B) | `/workspace/docs/repo` | Resolves `system` tenant's default namespace (`?fs=repo`). Legacy `/workspace/docs?repo=<path>` stays supported for Spec 075 bucket reads until T023 switches off `tree.json`. |
| Nested repository namespace (`fs=repo`, Q7 = B) | `/workspace/docs/repo/<slug-1>/<slug-2>` | Walks `system` tenant's nested namespaces (up to 7 segments); old-slug aliases under `system` redirect to `/workspace/docs/repo/<current-path>`. |

### 3.2 WUI routing and helper changes

1. **Nuxt page route & entry-chunk budget (R7 N1)**:
   - Replace `csi-spl-wui/src/pages/workspace/docs.vue` with a single optional catch-all async shell `csi-spl-wui/src/pages/workspace/docs/[[...ns]].vue` (or, if Nuxt route generation requires a split, `docs/index.vue` + `docs/[...ns].vue`), loading `WorkspaceDocsLayout.vue` via `defineAsyncComponent`.
   - **Entry-chunk measurement**: adding a route record touches the entry chunk, where `pages/workspace/docs.vue:4-5` notes a 100 B initial-JS budget (Spec 113 §9g). The exact byte delta is **unmeasured here and MUST be measured by `NS-5`** (`pnpm run generate` + entry-chunk budget gate); prefer the single-record `[[...ns]].vue` form if a two-file split exceeds 100 B.
   - `firebase.json:108-110` already rewrites `**` -> `/200.html`; no Firebase Hosting change is required.
   - When the first segment of `ns` is `repo`, `WorkspaceDocsLayout.vue` sets `fs = 'repo'` and resolves the remaining segments (`[]` -> `system` default namespace; `['a', 'b']` -> `by-path/a/b?fs=repo`) per Q7=B.
2. **Route matchers**:
   - `csi-spl-wui/src/utils/section-strip.mjs:35`: change `p === '/workspace/docs'` to `p === '/workspace/docs' || p.startsWith('/workspace/docs/')`. Because `topic-pane.mjs:111` calls `railLinkSection(nav.toPath) === 'docs'`, closing the topic pane and highlighting the Docs rail icon both work automatically on nested workspace and repo namespace URLs.
   - `csi-spl-wui/src/utils/signed-out-redirect.mjs:64, 73` and `signed-out-redirect-script.mjs:70`: already match `/workspace/docs` and `/workspace/docs/*` (no change needed).
3. **Link builders**:
   - `csi-spl-wui/src/components/workspace-docs/-doc-anchor.ts:39-41`: `docLink(resolve, origin, doc, item = '', nsPath = '', fs = 'workspace')` emits `/workspace/docs/repo` or `/workspace/docs/repo/${nsPath}` when `fs === 'repo'`, `/workspace/docs/${nsPath}` for non-default workspace namespaces, and `/workspace/docs` for the workspace default.
   - `csi-spl-wui/src/utils/search-results.mjs:302`: uses `namespace_path` from search hits when present (with `/workspace/docs?doc=...` redirect as fallback).
4. **Unknown / forbidden namespace path**:
   - If the slug path in `/workspace/docs/<a/b>` answers `404 not_found` or `403 namespace_forbidden` (and `?doc=` is absent), `WorkspaceDocsPage` renders a clear state card with a button back to `/workspace/docs`.

---

## 4. Namespace rules: `publish`, `readers`, `naming`

### 4.1 Rule storage and effective-rule resolution

Each `workspace_doc_namespace.rules` column holds a sparse JSONB object containing any subset of three keys: `publish`, `readers`, `naming`.
- **Omitted key** (not present in the JSONB object) = **inherit from parent namespace**.
- **Present key** = **override at this namespace** (and inherited by its children unless they override).
- Effective rules for namespace `N` are resolved by walking the ancestor chain `[root, ..., parent, N]` and applying the rule semantics below, falling back to system defaults if unset at the top level.

```json
{
  "publish": {
    "mode": "none" | "wiki" | "github",
    "target_ref": "<opaque-workspace-or-box-local-target-id>",
    "branch_ref": "<opaque-designated-branch-ref>",
    "path_prefix": "<optional-repo-path-prefix>",
    "sync": "push" | "mirror"
  },
  "readers": {
    "mode": "workspace" | "allowlist",
    "subjects": ["role:admin", "role:developer", "user:HUM-10", "agent:c-001"]
  },
  "naming": {
    "doc_title_pattern": "^[A-Za-z0-9][A-Za-z0-9 _.-]{0,199}$",
    "folder_name_pattern": "^[a-z0-9][a-z0-9-]{0,63}$",
    "unique_doc_titles": false,
    "max_title_len": 200,
    "hint": "Use plain alphanumeric titles; unique per namespace for wiki sync."
  }
}
```

### 4.2 Rule semantics, inheritance, and enforcement

| rule | system default | inheritance / override | who enforces & failure mode |
|---|---|---|---|
| **`publish`** | `{"mode": "none"}` (never published) | **Unrestricted child override (Q3 = B)**: child inherits parent's `publish` if omitted; setting `publish` on a child always replaces parent's `publish` (no publish lock). Clear via `publish: null` to inherit again. Actual wiki credentials, hostnames, space keys, and designated team branch names live ONLY in box-local config or encrypted workspace integration secrets, referenced by `target_ref` / `branch_ref` — never in the public repo. | 1. **Hub publish endpoints** (`publish.md` GitHub Publish, future wiki publish/sync): checks effective `publish`; refuses `mode == "none"` or mismatched target with `403 publish_forbidden`.<br>2. **Box export / sync actions** (`do_spl_doctree_export_md`, wiki-sync workers): queries doc's effective `publish` rule before writing/pushing; exits non-zero (`FATAL`) if `mode == "none"`.<br>3. **WUI**: hides Publish button and displays a "Never published" badge when effective `publish.mode === "none"`. |
| **`readers`** | `{"mode": "workspace"}` (all members/agents with `docs.read`, Layer 1 RBAC) | **Monotonic narrowing only (Q2 = A)**: if a child omits `readers`, it inherits its parent's effective `readers`. If a child sets `readers`, a caller must satisfy **every** ancestor namespace's `readers` rule **and** the child's own `readers` rule (intersection — a child can never widen access beyond its parent). Subject syntax reuses `0192_workspace_doc_acl.sql:32-33` (`workspace:*`, `user:<id>`, `agent:<id>`, `role:<name>`).<br>**`fs=repo` (`system`) subject evaluation (R7 N3)**: `system` has no workspace memberships (`0191:7-12`), so `readers` on an `fs=repo` namespace is evaluated against the **caller's own verified workspace** identity and roles from `docTreeWho` (`wsdoc_tree.go:224-248`): `user:<hum>`, `agent:<box>`, `role:<caller-workspace-role>`, `workspace:*` (with `mode: "workspace"` admitting every caller holding `docs.read` in their own workspace, matching `0191`). Stricter doc-level controls (`workspace_doc.restricted_to_human` `0256` and explicit `workspace_doc_acl` `deny` `0192`) always remain in force. | 1. **Hub store & SQL helper** `workspace_doc_namespace_readable(tenant, ns_id, subjects)`: evaluated on every doctree read (`DocNodes`, `DocList`, `DocHeadOf`, `DocChildren`, `DocSubtree`, `DocGrid`, `DocSearch`, media/asset reads, and Omnibox `SearchDocs`).<br>2. **API response**: direct namespace/doc calls return `403 namespace_forbidden` (or `404 not_found` when probing an unreadable doc id); `GET /namespaces` and `SearchDocs` omit unreadable namespaces/docs; alias resolution checks `readers` on the target namespace before returning `redirect_from`.<br>3. **Write implication**: a caller who cannot read a namespace cannot write to it either (`403 namespace_forbidden`). |
| **`naming`** | No regex, `unique_doc_titles: false`, `max_title_len: 500` (existing `0157`/`0165` limits) | Child inherits parent's `naming` if omitted; setting `naming` on a child replaces the parent's `naming` object (clear via `naming: null` to inherit again). Regex patterns are validated with Go's RE2 `regexp.Compile` on save (max 200 chars, linear-time, no ReDoS). Setting `unique_doc_titles: true` enforces case-insensitive unique document titles across the namespace (matching wikis that require unique page titles per space). Existing docs/folders are NOT broken retroactively when a rule tightens; the rule applies on create and rename. | 1. **Hub write routes**: `POST /v1/workspace/doctree`, `PATCH /v1/workspace/doctree/{doc}`, `POST /v1/workspace/doctree/folders`, `PATCH /v1/workspace/doctree/folders/{folder}` validate against effective `naming`; violations return `422 naming_rule_violation` with `{error, message, hint, rule_source_namespace_id}`.<br>2. **WUI create/rename dialogs**: display effective `naming.hint` proactively and surface `422 naming_rule_violation` inline. |

### 4.3 Worked example (`<customer>` -> `<customer>/<team>` & `<customer>/<team>-int`)

| namespace | URL path | own `rules` | effective `publish` | effective `readers` | effective `naming` |
|---|---|---|---|---|---|
| `<customer>` (parent, depth 1) | `/workspace/docs/<customer>` | `publish: {mode: "none"}`, `readers: {mode: "allowlist", subjects: ["role:admin", "role:developer"]}` | `none` (own) | `role:admin, role:developer` (own) | system default |
| `<customer>/<team>` (child, depth 2, wiki-docs) | `/workspace/docs/<customer>/<team>` | `publish: {mode: "wiki", target_ref: "<wiki-target>", branch_ref: "<team-branch>", sync: "mirror"}`, `naming: {unique_doc_titles: true, folder_name_pattern: "^[a-z0-9-]+$", hint: "Unique page titles required by wiki"}` | `wiki` mirror (overridden, Q3=B) | `role:admin, role:developer` (inherited) | `unique_doc_titles: true`, kebab folders (overridden) |
| `<customer>/<team>-int` (child, depth 2, internal-docs) | `/workspace/docs/<customer>/<team>-int` | `publish: {mode: "none"}`, `readers: {mode: "allowlist", subjects: ["role:admin"]}` | `none` (own) | `role:admin` (narrowed intersection with parent, Q2=A) | system default (inherited) |

---

## 5. Migration (two-step, forward-only, zero data loss, rolling-deploy safe)

- **Migration numbers**: measured on `origin/master` (`a3f777a20`), highest landed file was `0344_agent_split_kind_reporting.sql` with remote claims through `0346`. Each migration lane (`NS-1a` and `NS-1b`) MUST claim its own next free number with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next` (`developer-guide.md` §2.8.3).
- **Why TWO migrations (R7 W1)**: wf 20 applies migrations BEFORE rolling the new hub Cloud Run revision. Today's deployed hub runs `INSERT INTO workspace_doc_node (tenant_id, lft, rgt, kind) VALUES ($1, 1, 2, 'root') ON CONFLICT (tenant_id) WHERE kind = 'root' DO NOTHING` (`internal/store/workspace_doc_nodes.go:103-104`). Dropping the legacy unique index `workspace_doc_node_one_root ON (tenant_id) WHERE kind = 'root'` (`0165:76`) while old pods are still serving causes PostgreSQL to refuse every tree write with `42P10` (`no unique or exclusion constraint matching the ON CONFLICT specification`). Therefore the rollout follows Spec 120 §6's two-migration pattern (step 4: deploy the second migration only after the hub change is live on dev and prd):

### 5.1 Migration 1 (`NS-1a`: `<NNNN>_workspace_doc_namespace.sql`) — additive & old-pod safe

Properties: forward-only, additive, idempotent, `SET LOCAL lock_timeout = '5s'`, executed under `app.rls_scope = 'operator'` (`0014`).

1. **Seed RBAC permission `docs.namespaces` (Q1 = A)**: following `0279_hours_norm.sql:21-27`, insert `'docs.namespaces'` into `rbac_permissions` and grant it to `('biz_owner', 'product_owner', 'admin')` in `rbac_role_permissions` (`ON CONFLICT DO NOTHING`), matching `rbac.DocsNamespaces` in `internal/rbac/rbac.go` so `TestRBACSeedMatchesDefaults` passes.
2. **Create `workspace_doc_namespace` and `workspace_doc_namespace_alias`** (§2.1), their indexes, RLS (`ENABLE` + `FORCE`, `tenant_scope`, `operator_scope`, `doc_ns_select_repo` and `doc_ns_alias_select_repo` for `tenant_id = 'system'`), the `workspace_doc_namespace_tree` trigger (taking the tenant's `is_default` row `FOR UPDATE` before checking cycle, `depth <= 7`, and `count(*) <= 100`, R7 N4), and the default-namespace immutability trigger (refuses DELETE or changing `parent_id`/`slug`/`is_default` on `is_default = true`, except during a cascading tenant delete).
3. **Seed default namespaces**: `INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default) SELECT tenant_id, 'default', CASE WHEN tenant_id = 'system' THEN 'Repository docs' ELSE 'Default' END, '', true FROM tenants ON CONFLICT DO NOTHING;` — covers every existing workspace and `'system'`. (New workspaces signed up at runtime via `INSERT INTO tenants` in `internal/store/postgres.go:165` and `payments_postgres.go:235` during the `NS-1a`..`NS-2` old-code window get their default namespace lazily from step 6's compat trigger; once `NS-2` deploys, `docNamespaceEnsureDefault` inside `docNodeLockRoot` ensures it directly. Outline docs for all namespaces are backfilled by `SPL-7162` `NO-01`, §2.5.)
4. **Add nullable `namespace_id`**: `ALTER TABLE workspace_doc ADD COLUMN IF NOT EXISTS namespace_id uuid NULL;` and `ALTER TABLE workspace_doc_node ADD COLUMN IF NOT EXISTS namespace_id uuid NULL;`.
5. **Backfill all existing rows**: update `workspace_doc` and `workspace_doc_node` setting `namespace_id` to their tenant's `is_default = true` namespace id (`WHERE namespace_id IS NULL`). Existing `lft`, `rgt`, `parent_id`, `doc_count`, `folder_count`, and every document/item/rev-log row stay **byte-for-byte intact**.
6. **Rolling-deploy compatibility trigger (R7-2 W1)**: attach a `BEFORE INSERT` trigger (`workspace_doc_ns_compat`, calling `workspace_doc_ns_compat_fill()`) on `workspace_doc` and `workspace_doc_node` that runs whenever `NEW.namespace_id IS NULL`:
   - First looks up `SELECT id INTO NEW.namespace_id FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND is_default`.
   - **New-workspace lazy seed (old-code window)**: if `NEW.namespace_id IS NULL` (a workspace signed up at runtime via `INSERT INTO tenants` in `internal/store/postgres.go:165` or `payments_postgres.go:235` after Migration 1 ran and before `NS-2` is live on dev and prd), lazily creates the tenant's default namespace and re-selects it:
     ```sql
     INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default)
     VALUES (
         NEW.tenant_id,
         'default',
         CASE WHEN NEW.tenant_id = 'system' THEN 'Repository docs' ELSE 'Default' END,
         '',
         true
     )
     ON CONFLICT (tenant_id) WHERE is_default DO NOTHING;
     SELECT id INTO NEW.namespace_id
     FROM workspace_doc_namespace
     WHERE tenant_id = NEW.tenant_id AND is_default;
     ```
     Because the trigger runs before `NOT NULL` enforcement in the caller's existing RLS context (`tenant_scope` or `operator_scope`), concurrent old-pod inserts for a newly created workspace serialize on `workspace_doc_namespace_one_default`, create the default namespace once, and populate `NEW.namespace_id` cleanly.
7. **Enforce `NOT NULL`, add `(tenant_id, namespace_id)` constraints, and KEEP legacy `workspace_doc_node_one_root` (R7 W1, R7-2 N1)**:
   - `ALTER TABLE workspace_doc ALTER COLUMN namespace_id SET NOT NULL;` + add `UNIQUE (tenant_id, namespace_id, id)` + add FK `(tenant_id, namespace_id) -> workspace_doc_namespace (tenant_id, id) ON DELETE RESTRICT`.
   - `ALTER TABLE workspace_doc_node ALTER COLUMN namespace_id SET NOT NULL;` + add `CONSTRAINT workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)` (FK target for `NO-01`'s `unfiled_folder_id`, R7-2 N1) + add `CREATE UNIQUE INDEX workspace_doc_node_ns_one_root ON workspace_doc_node (tenant_id, namespace_id) WHERE kind = 'root';` + swap `lft_once`, `rgt_once`, `parent_fk`, `doc_fk`, `tenant_id`, `folder_name`, `children` to `(tenant_id, namespace_id, ...)` (§2.4).
   - **KEEP `workspace_doc_node_one_root` (`UNIQUE (tenant_id) WHERE kind = 'root'`, `0165:76`) in place during Migration 1!** Because `NS-3` (`POST /namespaces`) has not shipped yet, every tenant still has at most one `kind = 'root'` row, so both indexes agree and old hub pods executing `workspace_doc_nodes.go:103-104` succeed with zero `42P10` errors.
8. **Replace functions & add helper**: `CREATE OR REPLACE FUNCTION` for `workspace_doc_node_fixed()`, `workspace_doc_node_count()`, `workspace_doc_node_ns()`, and `workspace_doc_acl_effect()` (`0192`), plus `workspace_doc_namespace_readable(p_tenant text, p_ns uuid, p_subjects text[]) RETURNS boolean`.
9. **Post-migration invariant check (`DO $$`, R7 W3)**: fail and roll back the migration if any `workspace_doc` or `workspace_doc_node` has `namespace_id IS NULL`, if any node's `namespace_id` differs from its document's `namespace_id`, or if any tenant's default root `doc_count` disagrees with its count of standard tree-backed documents (`SELECT count(*) FROM workspace_doc_node WHERE tenant_id = r.tenant_id AND namespace_id = r.namespace_id AND kind = 'doc'` — excluding any node-less outline docs once `NO-01` adds `doc_kind = 'namespace_outline'`).
10. **Channel-move catalogue (`internal/channelmove/catalogue.go`)**: register both `workspace_doc_namespace` and `workspace_doc_namespace_alias` as `NotChannel` (matching `issue_labels` and `calendar_tags` at `catalogue.go:211-212`) ordered before `workspace_doc_node` so gate C2 (`catalogue_test.go`) stays green.

### 5.2 Migration 2 (`NS-1b`: `<NNNN+k>_workspace_doc_node_drop_legacy_root_idx.sql`) — deploy-gated cutover

- **Deploy gate (hard rule)**: `NS-1b` MUST land ONLY AFTER (a) `NS-2` (switching `docNodeLockRoot` to `ON CONFLICT (tenant_id, namespace_id) WHERE kind = 'root' DO NOTHING` and updating Go test raw inserts) is deployed and verified live on **both dev and prd** (`ENV=dev ./run -a do_check_deploy_lag` and `ENV=prd ./run -a do_check_deploy_lag`), AND (b) `NS-orc` (scoping `spl-workspace-docs-purge`, updating `spl-wsdoc-backup`, and adding explicit `namespace_id` to all 5 orc Postgres tests, R7-3 W1) has landed on `origin/master`.
- **DDL**:
  ```sql
  SET LOCAL lock_timeout = '5s';
  DROP INDEX IF EXISTS workspace_doc_node_one_root;
  DROP TRIGGER IF EXISTS workspace_doc_ns_compat ON workspace_doc;
  DROP TRIGGER IF EXISTS workspace_doc_ns_compat ON workspace_doc_node;
  DROP FUNCTION IF EXISTS workspace_doc_ns_compat_fill();
  ```
- Once `NS-1b` is applied, `workspace_doc_node_ns_one_root` (`UNIQUE (tenant_id, namespace_id) WHERE kind = 'root'`) is the sole root uniqueness index, the temporary old-pod compat trigger is retired (so `NO-01` can safely add `outline_doc_id NOT NULL` afterwards), and multiple namespaces per workspace (`NS-3`) are unlocked.

### 5.3 Build notes (`NS-1a`, SPL-7207, migration `0349_workspace_doc_namespace.sql`)

Three points where the build is narrower or stricter than 5.1, each proven by `TestWorkspaceDocNamespaceRollingDeployCompat` (`internal/store/workspace_doc_namespace_mig_test.go`):

- **Channel move in the old-code window**: today's channel move (`channel_move_docs_postgres.go`) copies every column of a moved `workspace_doc` but `tenant_id` into `<DST>`, so it carries `<SRC>`'s `namespace_id`. `workspace_doc_ns_compat_fill()` therefore also replaces a `namespace_id` that is not one of the row's own workspace with that workspace's default (red control: a fill that only fills `NULL` fails `23503`). `NS-2` places moved docs into `<DST>`'s default namespace itself, and `NS-1b` drops the fill.
- **`NO ACTION`, not `RESTRICT`**: the FKs to `workspace_doc_namespace` (from `workspace_doc`, `workspace_doc_node` and the namespace parent) are `NO ACTION`, checked at statement end, so a tenant delete that cascades to namespaces, docs and nodes in one statement is not refused by the order the cascades run in. A direct delete of a namespace that still holds a doc, a node or a child is refused all the same.
- **One constraint name per refusal**: the deferred trigger `workspace_doc_namespace_tree` raises `check_violation` with constraint `workspace_doc_namespace_cycle`, `workspace_doc_namespace_depth` or `workspace_doc_namespace_cap`, and the default-namespace guard `workspace_doc_namespace_default`, so `NS-2` / `NS-3` map them to `409 move_into_own_subtree`, `409 namespace_depth`, `409 namespace_cap_reached` and `422 default_namespace_protected` (6.3) without parsing messages. The swapped `workspace_doc_node` constraints keep their `0165` names.


### 5.4 Build notes (`NS-2` part 1, SPL-7207: the store's trees per namespace)

`NS-2` lands in two commits. Part 1 makes every nested-set op of the store work in ONE namespace's tree, and names `namespace_id` on every write, so nothing leans on `workspace_doc_ns_compat` any more. Part 2 is the namespace CRUD, the old-slug aliases, the effective rules, search scoping and the 6 Go raw-insert test files.

- **The lock is the namespace's root**: `docNodeLockRoot(tenant, ns)` creates the root `ON CONFLICT (tenant_id, namespace_id) WHERE kind = 'root'` (`workspace_doc_node_ns_one_root`) and takes it `FOR UPDATE`. A request with no namespace works in the workspace's default one, made on first use (`docNamespaceDefault`, the same insert as the compat fill). A node- or document-addressed op (folder edit or delete, move, document delete) reads the namespace from its row and locks only that root.
- **Every shift and every subtree read carries `namespace_id`**: append, move, folder subtree delete, document delete gap close, and the level and height counts.
- **Move across namespaces**: a parent in another namespace of the workspace is refused with `ErrDocNodeCrossNamespace` (`cross_namespace_move_unsupported`, Q4 = A) before anything is written. The hub's `422` mapping comes with `NS-3`.
- **Channel move**: the moved documents land in `<DST>`'s default namespace, set explicitly in the stash before the insert. `<SRC>`'s roots are locked in namespace id order before the moved nodes' bounds are read (R7 W1: a write between the read and the lock would make the gap stale); each gap then closes in its own namespace's tree.
- **Channel copy** (`channel_copy_apply_postgres.go`, added to this row by the orchestrator, c-001 msg `2ba8a918`): the copied documents get `<DST>`'s default namespace in the insert. Before, they carried `<SRC>`'s `namespace_id` and only the compat fill corrected it.
- **Proof**: `TestWorkspaceDocNamespaceTrees` (`internal/store/workspace_doc_namespace_test.go`) runs on the schema `NS-1b` leaves (legacy index, compat triggers and function dropped, in a rolled-back transaction). Folder create, document create in a folder, move, recursive folder delete and document delete in namespace A leave namespace B's bounds and counters unchanged, both roots sit at `lft = 1`, and `SET CONSTRAINTS ALL IMMEDIATE` passes. Control: the old unfiltered append shift is refused by `workspace_doc_node_ns`. Namespace B's root reaches `rgt = 10`, past every bound A shifts, so a gap close without its namespace filter would move B (R7 W2). `internal/store/channel_move_docs_ns_test.go` (R7 W3), also on the `NS-1b` schema: a channel move of a doc in `<SRC>`'s namespace B leaves A unchanged and closes B's gap; the moved and the copied doc and node sit in `<DST>`'s default namespace; after the move reads the bounds, another transaction's `FOR UPDATE NOWAIT` on `<SRC>`'s root gets `55P03`.


### 5.5 Build notes (`NS-2` part 2, SPL-7207: the namespace store API)

Part 2 is the store API that `NS-3`'s routes call. It enforces no `readers` or `naming` rule itself: `NS-3` does that with the effective rules this part computes.

- **Namespace ops**: `DocNamespaces`, `DocNamespaceByPath`, `DocNamespaceCreate`, `DocNamespaceEdit`, `DocNamespaceMove` and `DocNamespaceDelete` in `workspace_doc_namespace.go`. Each structural write takes the workspace's default namespace `FOR UPDATE` first (2.1, R7 N4). Each runs the deferred `workspace_doc_namespace_tree` check inside the transaction (`SET CONSTRAINTS ... IMMEDIATE`), so depth, cycle and cap come back as their own errors (6.3).
- **Paths**: a namespace's path is its slugs from the top joined by `/`. The default namespace's path is `default`, which no other top-level namespace can take (reserved slug).
- **No root at create**: a new namespace gets its hidden root on first use, as a workspace does. Until `NS-1b` drops `workspace_doc_node_one_root`, only the default namespace can hold a root, so folders and documents in a second namespace wait for `NS-1b`.
- **Redirects (Q5 = B, R7 N2)**: a slug change or move checks the new path of the namespace AND of every descendant against `workspace_doc_namespace_alias`. A path retired by another namespace is refused (`slug_reserved_by_redirect`). A namespace taking back its own old path drops that alias. Then every old path of the subtree is kept, pointing at its namespace id, so resolution is one hop after any number of renames.
- **Rules**: `DocNamespaceRulesCheck` validates `publish`, `readers` (0192's subject syntax) and `naming` (RE2, at most 200 characters). A PATCH key set to JSON `null` clears that override. `DocNamespaceEffective` takes `publish` and `naming` from the nearest namespace that sets them, and lists every `readers` rule on the chain: `Readable` must pass each one (Q2 = A).
- **Delete**: without `recursive`, any child namespace, folder or document is refused with the counts. With it, the subtree's documents (their items, nodes, ACLs and rev logs by cascade), its nodes, its namespaces and their aliases go in one transaction.
- **Placing by namespace**: `DocFolder.Namespace`, `DocCreateInNamespace` and `DocNodesIn`. A parent of another namespace is `ErrDocNodeCrossNamespace`; an unknown namespace is `ErrDocNamespaceNotFound`.
- **Scoping**: `DocListIn` and `SearchDocsIn` take the namespace ids the caller may read (nil = all). `DocHead` carries `NamespaceID`.
- **Fixtures**: the 6 Go raw-insert test files, and the `TestWorkspaceDocNodesCreateAndList` fixture, now name `namespace_id`. Proven on a database with the `NS-1b` drops applied.
- **Proof**: `TestWorkspaceDocNamespaceOps` (`internal/store/workspace_doc_namespace_test.go`). Mutation: checking only the renamed namespace's own path, not its descendants', turns the test red.
- **Search scope proof**: `TestSearchDocsInNamespaces` (same file) runs `SearchDocsIn` on Postgres: one word in a document of the default namespace and of `ops` is found in both with no scope, only in `ops` with its id, in none with an empty list. Control: the namespace filter replaced by a no-op hands the default namespace's document to the `ops` scope (red).

---

## 6. API and WUI contracts

### 6.1 Namespace management endpoints

All routes live under `/v1/workspace/doctree/namespaces`, pass through `docTreeCaller` (CORS, auth, verified tenant, `?fs=` handling), and reject unknown JSON fields (`readJSONStrict`).

- **Workspace writes (`fs=workspace`, default)**: require `rbac.DocsNamespaces` (`admin`, `product_owner`, `biz_owner`, Q1=A); agents are refused (`403 forbidden`, not in `pure_agent`).
- **Repository writes (`fs=repo`, Q7=B)**: require `repoDocsWriter` (`wsdoc_tree.go:210-220`: agent or `admin` of the operator workspace); every other caller gets `403 repo_docs_read_only`. All workspaces with `docs.read` may read `fs=repo` namespaces and resolve `fs=repo` aliases.

| method & path | permission | request body / query | success response |
|---|---|---|---|
| `GET /v1/workspace/doctree/namespaces` | `docs.read` | optional `?fs=workspace\|repo` | `200`: `{"namespaces": [NamespaceView...]}` — all readable namespaces ordered by `path` (default first). |
| `GET /v1/workspace/doctree/namespaces/by-path/{path...}` | `docs.read` | `{path}` = `<slug>` or `<slug1>/<slug2>` (1..7 segments), optional `?fs=workspace\|repo` | `200`: `NamespaceView` for the matched namespace. When matched via `workspace_doc_namespace_alias` (Q5=B), includes `"redirect_from": "<old_path>"` and the target's current `path` (only after verifying caller passes target's effective `readers`). |
| `GET /v1/workspace/doctree/namespaces/{ns}` | `docs.read` | `{ns}` = UUID, optional `?fs=workspace\|repo` | `200`: `NamespaceView`. |
| `POST /v1/workspace/doctree/namespaces` | `docs.namespaces` (`repoDocsWriter` for `fs=repo`) | `{"parent_id": "" \| "<uuid>", "slug": "<slug>", "title": "<title>", "description": "<desc>", "rules": {...}}` | `201`: `NamespaceView` (creates hidden root `(1, 2)`, plus outline doc once `NO-01` is applied per §2.5 / R1). |
| `PATCH /v1/workspace/doctree/namespaces/{ns}` | `docs.namespaces` (`repoDocsWriter` for `fs=repo`) | any of `{"slug", "title", "description", "rules"}` (in `rules`, explicit `null` for `publish`/`readers`/`naming` clears the override to inherit). Changing `slug` checks self + all descendant new paths against aliases (R7 N2) and atomically records permanent aliases for self + all descendants (Q5=B). Changing `title` updates `outline_doc.title` in the same tx once `NO-01` is applied (`namespace-toc.md` Q7=A). | `200`: updated `NamespaceView`. |
| `POST /v1/workspace/doctree/namespaces/{ns}/move` | `docs.namespaces` (`repoDocsWriter` for `fs=repo`) | `{"parent_id": "" \| "<uuid>"}` (`""` = top-level). Checks self + all descendant new paths against aliases (R7 N2) and atomically records permanent aliases for self + all descendants (Q5=B). | `200`: updated `NamespaceView` with new `path` and `effective_rules`. |
| `DELETE /v1/workspace/doctree/namespaces/{ns}` | `docs.namespaces` (`repoDocsWriter` for `fs=repo`) | optional `?recursive=1` | `200`: `{"id": "<uuid>", "deleted": true, "child_namespaces": N, "folders": F, "documents": D}`. Without `?recursive=1`, any non-empty namespace (child namespaces, folders, or standard documents) is refused with `409 namespace_not_empty`. (The namespace's own auto-created outline doc is deleted with the namespace and does not block empty-namespace deletion.) |

`NamespaceView` wire shape:

```json
{
  "id": "<uuid>",
  "parent_id": "<uuid or empty>",
  "slug": "<team>",
  "path": "<customer>/<team>",
  "redirect_from": "",
  "depth": 2,
  "is_default": false,
  "title": "Team Wiki Docs",
  "description": "Mirrors and publishes to the team wiki.",
  "outline_doc_id": "<uuid or empty before NO-01>",
  "rules": { "publish": { "...": "..." }, "naming": { "...": "..." } },
  "effective_rules": {
    "publish": { "value": { "...": "..." }, "source_namespace_id": "<self-uuid>" },
    "readers": { "value": { "...": "..." }, "source_namespace_id": "<parent-uuid>" },
    "naming":  { "value": { "...": "..." }, "source_namespace_id": "<self-uuid>" }
  },
  "child_namespace_count": 0,
  "folder_count": 4,
  "doc_count": 19,
  "created_at": "2026-12-03T12:00:00.000Z",
  "updated_at": "2026-12-03T12:00:00.000Z"
}
```

### 6.2 Existing `/v1/workspace/doctree/...` routes, CLI, and `do_spl_doctree_import_md` / `export_md`

Every existing doctree route remains backwards-compatible when `?ns=` is omitted (resolves to the workspace's — or for `?fs=repo`, `system`'s — default namespace):

- **`?ns=<uuid-or-slug-path>`** (works with both `fs=workspace` and `fs=repo`, Q7=B; slug paths resolve through live paths first, then `workspace_doc_namespace_alias`) on:
  - `GET /v1/workspace/doctree?ns=<ns>` — lists documents in that namespace (`?topic=` keeps working; `?ns=*` lists across all readable namespaces when needed for topic-linked docs).
  - `POST /v1/workspace/doctree` — accepts optional `"namespace_id"` in body (or `?ns=`); validates caller read/write access and effective `naming` rule; creates doc and node in that namespace.
  - `GET /v1/workspace/doctree/nodes?ns=<ns>&parent=<node>` — lists children in that namespace's tree (refuses a `parent` node belonging to another namespace with `404 not_found`).
  - `POST /v1/workspace/doctree/folders` — accepts optional `"namespace_id"` (or `?ns=`); validates effective `naming` rule; creates folder in that namespace.
  - `GET /v1/workspace/doctree/search?ns=<ns>&q=<q>` — scoped to `<ns>` when set, else across all namespaces readable by the caller.
- **Document-addressed routes** (`GET/PATCH/DELETE /v1/workspace/doctree/{doc}`, `/children`, `/subtree`, `/grid`, `/items`, `/topic`, `/lock`, `/images`, `/media`, `/assets`):
  - Resolve the doc's `namespace_id` from `workspace_doc`, enforce the namespace's effective `readers` rule (and `naming` on `PATCH /{doc}` rename), and return `namespace_id` + `namespace_path` on `docTreeHead` (`wsdoc_tree.go:296-308`).
- **Node/folder-addressed routes** (`POST /nodes/{node}/move`, `PATCH/DELETE /folders/{folder}`):
  - Resolve the node's `namespace_id`, enforce `readers` (and `naming` on `PATCH /folders/{folder}` rename).
  - **No cross-namespace move in v1 (Q4 = A)**: `POST /nodes/{node}/move` refuses a target `parent` that sits in a different namespace (`422 cross_namespace_move_unsupported` if target is readable in another namespace of the same tenant, else `404 not_found`).
- **CLI (`cmd/spool/doctree.go`) & box import/export actions (`csi-spl-orc`, R7 N3)**:
  - CLI adds `$SPOOL_DOCTREE_NS` / `--ns <slug-path|uuid>` flag (attaching `?ns=` alongside `?fs=` in `dtClient.do` at `doctree.go:153-159`), plus `spool doctree ns list|create|edit|move|delete` (supporting `SPOOL_DOCTREE_FS=repo` per Q7=B).
  - `do_spl_doctree_import_md` (`csi-spl-orc/src/bash/run/spl-doctree-import-md.func.sh`) adds optional `QTO_NS=<slug-path|uuid>` (default `""` -> default namespace of `QTO_FS`), forwarding `SPOOL_DOCTREE_NS="$QTO_NS"` to `spool doctree`.
  - `csi-spl-doc/doc/md/qto-docs.tsv` remains 3-column backwards-compatible (`<doc_id>\t<repo-path>\t<fs-or-tenant>`) with an optional 4th column `<namespace_path>` (omitted = `default`). `do_spl_doctree_export_md` (`spl-doctree-export-md.func.sh`) reads column 4 when present and passes `SPOOL_DOCTREE_NS` so repo docs placed in nested `fs=repo` namespaces export cleanly.

### 6.3 Error catalogue (4xx)

| HTTP | `error` code | when |
|---|---|---|
| `400` | `bad_request` / `bad_query` | Malformed JSON, unknown field, invalid UUID, bad `?fs=` or `?ns=`, invalid regex in `rules.naming`, invalid `rules.readers` subject, title > 500 or description > 1000. |
| `400` | `invalid_slug` | Slug fails `^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$` or uses a reserved top-level slug (`default`, `repo`, `new`, `settings`, `search`). |
| `401` | `unauthorized` | Missing or invalid session/token. |
| `403` | `forbidden` / `namespace_forbidden` | Caller lacks `docs.namespaces` (Q1=A), lacks `docs.read`/`docs.write`, fails namespace effective `readers`, or writes to `fs=repo` without `repoDocsWriter` (`repo_docs_read_only`). |
| `403` | `publish_forbidden` | Publish attempted on a doc whose namespace has effective `publish.mode == "none"` or mismatched target. |
| `404` | `not_found` | Namespace ID/path (and no alias), doc, or node does not exist (or belongs to another tenant). |
| `409` | `slug_taken` | Sibling namespace under the same parent already uses that slug. |
| `409` | `slug_reserved_by_redirect` | Any new full path (the created/renamed/moved namespace OR any of its descendants, R7 N2) is already held by another namespace's permanent old-slug redirect in `workspace_doc_namespace_alias` (Q5=B). |
| `409` | `namespace_not_empty` | `DELETE /namespaces/{ns}` without `?recursive=1` when `child_namespaces > 0 || folders > 0 || documents > 0`; body includes exact counts `{child_namespaces, folders, documents}`. |
| `409` | `move_into_own_subtree` | `POST /namespaces/{ns}/move` targets self or a descendant namespace. |
| `409` | `namespace_depth` | Create or move would put any namespace deeper than level **7** (Q6). |
| `409` | `namespace_cap_reached` | Workspace already holds **100** namespaces (Q6). |
| `422` | `default_namespace_protected` | Attempt to delete, reparent, or change slug of the workspace's (or `system`'s) default namespace. |
| `422` | `cross_namespace_move_unsupported` | `POST /nodes/{node}/move` targets a `parent` in a different namespace (Q4=A). |
| `422` | `naming_rule_violation` | Doc title or folder name fails effective `naming` regex, length, or `unique_doc_titles`; body includes `{hint, rule_source_namespace_id}`. |

### 6.4 Web UI behaviour (`csi-spl-wui/`)

1. **List & switch namespaces (workspace and `fs=repo`, Q7 = B; outline-first per R3, R7 W3)**:
   - At the top of `QtoFileTree.vue` (and at the top level of the phone drill-down in `WorkspaceDocsPage.vue`), a compact **Namespace switcher** displays the active namespace's title, slug path breadcrumb (e.g. `<customer> / <team>`), and rule badges (Publish: Wiki / GitHub / Internal; Restricted readers lock icon).
   - Opening the switcher shows the workspace's nested namespace tree (indented by `depth`), each row showing its title, description on hover/subline, doc count, and — **only for callers holding `docs.namespaces` (`admin`, `product_owner`, `biz_owner`, Q1=A)** — an overflow menu (`New child namespace`, `Edit`, `Move`, `Delete`; `Delete` and `Move` omitted on `Default`).
   - **Selecting or navigating to a namespace (R3 `65ffdbb6`)**: navigates to `/workspace/docs/<path>` (or `/workspace/docs` for `default`), clears cached `nodesAt`/`folderOf`/`folder`, loads that namespace's tree (`GET /v1/workspace/doctree/nodes?ns=<id>` and `GET /v1/workspace/doctree?ns=<id>`), **and when no `?doc=` query param is present and `namespace.outline_doc_id` is non-empty, opens `namespace.outline_doc_id` immediately in `WorkspaceDocView.vue`** (honoring `namespace-toc.md` §4 R3 on both desktop and phone; before `NO-01` populates `outline_doc_id`, falls back to the namespace's first doc / tree).
   - If the route hits a retired path (`redirect_from` in `by-path` response, Q5=B), the page replaces the URL with the target namespace's current path (`router.replace`) preserving query params and `#ws-doc-<item>`.
   - **Repository (`fs=repo`, Q7 = B)**: the switcher also exposes the `Repository` nested namespace tree (`GET /v1/workspace/doctree/namespaces?fs=repo`), navigating to `/workspace/docs/repo` or `/workspace/docs/repo/<path>` (management menu shown only to operator-workspace admins; read-only for everyone else).
2. **Create & edit namespace (`NamespaceDialog.vue`, lazy-loaded)**:
   - Fields: Parent namespace (dropdown of namespaces with `depth < 7`, or top-level), Title, Description, URL slug (auto-derived from Title on create until manually edited; inline client-side validation matching the slug regex).
   - **Rules section** (three collapsible blocks: Publish target, Readers, Naming): each block clearly indicates **"Inherited from `<parent title>`"** vs **"Overridden here"** with a one-click **"Override"** / **"Reset to inherit"** toggle, so a user creating `<customer>/<team>-int` immediately sees it inherits readers from `<customer>` (and can only narrow them, Q2=A) and overrides publish to `Never published` (no lock toggle, Q3=B).
   - All visible strings use `t('ws_doctree.ns.*')` added across every locale file (`developer-guide.md` §2.7).
3. **Move namespace**:
   - Opens a dialog picking the new parent (self, current parent, and descendants disabled; parents where `parent.depth + subtree_height > 7` disabled with explanation) and previewing the resulting URL path plus a note that the old URL (and every child namespace's old URL) will permanently redirect (Q5=B) before submitting `POST /namespaces/{ns}/move`.
4. **Delete namespace (refuse non-empty without confirm)**:
   - Clicking **Delete** first calls `DELETE /v1/workspace/doctree/namespaces/{ns}` without `?recursive=1` (matching `useQtoTreeEdits.ts` folder delete flow).
   - If empty (`200`), removes it and switches to its parent (or `Default`).
   - If the hub returns `409 namespace_not_empty {child_namespaces, folders, documents}`, `UiConfirm` stays open and displays the exact counts (e.g. *"Contains 2 child namespaces, 5 folders, and 14 documents"*). When `child_namespaces > 0 || documents > 0`, the confirm button requires typing the namespace's slug to unlock, then sends `DELETE /v1/workspace/doctree/namespaces/{ns}?recursive=1`.
5. **Naming & publish feedback in existing views**:
   - `WorkspaceDocNewDialog.vue` and `QtoFileTree.vue` rename dialog display the active namespace's `effective_rules.naming.hint` and render `422 naming_rule_violation` inline.
   - `WorkspaceDocView.vue` hides Publish (once built per `publish.md`) and displays the namespace's publish badge when `effective_rules.publish.mode === 'none'`.

---

## 7. Tests and disjoint build-row table

### 7.1 Mandatory test gates

Every build lane runs the cheap gate for its tree before pushing, and every rdb/store/hub lane runs on **real PostgreSQL** (`PRE_PUSH_TIER=full ./run -a do_check_pre_push`, `developer-guide.md` §2.12.4) with red controls (§2.12.1):

1. **Store & Migration on PostgreSQL (`internal/store/workspace_doc_namespace_test.go`, `rls_test.go`, `channelmove/catalogue_test.go`)**:
   - **Rolling-deploy compatibility test (`NS-1a`, R7 W1 + R7-2 W1 + R7-2 N1)**:
     - *(Existing tenant)* Run the exact legacy `docNodeLockRoot` query (`INSERT INTO workspace_doc_node (tenant_id, lft, rgt, kind) VALUES ($1, 1, 2, 'root') ON CONFLICT (tenant_id) WHERE kind = 'root' DO NOTHING`, `workspace_doc_nodes.go:103-104`) plus legacy `INSERT INTO workspace_doc` / `workspace_doc_node` omitting `namespace_id` against the post-Migration-1 schema and assert 0 errors (red control: dropping `workspace_doc_node_one_root` immediately fails with SQLSTATE `42P10`).
     - *(New workspace signed up during the `NS-1a`..`NS-2` window, R7-2 W1)* Insert a brand-new tenant into `tenants` AFTER Migration 1 has already run (no pre-seeded default namespace), then run the exact legacy `docNodeLockRoot` root insert + legacy `workspace_doc` / `workspace_doc_node` insert omitting `namespace_id` under `tenant_scope`; assert 0 errors and that `workspace_doc_ns_compat_fill()` auto-created the tenant's `is_default = true` namespace and populated `namespace_id` (red control: removing the lazy-insert branch from `workspace_doc_ns_compat_fill()` fails with SQLSTATE `23502` `not_null_violation`).
     - *(Composite FK target, R7-2 N1)* Verify `workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)` accepts a `FOREIGN KEY (tenant_id, namespace_id, unfiled_folder_id) REFERENCES workspace_doc_node (tenant_id, namespace_id, id)` constraint.
   - `TestRLSCoversEveryTenantTable` passes on both `workspace_doc_namespace` and `workspace_doc_namespace_alias`; tenantless and cross-tenant reads return 0 rows (red control: dropping policy exposes rows).
   - `TestRBACSeedMatchesDefaults` passes for `rbac.DocsNamespaces` (`admin`, `product_owner`, `biz_owner`, Q1=A).
   - Two namespaces in the same tenant (after `NS-1b`) both hold `lft = 1` hidden roots; inserting, moving, and deleting nodes in namespace A never alters bounds or counters in namespace B (red control: removing `namespace_id` filter in shift fails `workspace_doc_node_ns`).
   - `workspace_doc_acl_effect` isolation: a `deny` grant on namespace A root `(1, 10)` returns `NULL` for namespace B node `(2, 3)` (red control: removing `up.namespace_id = n.namespace_id` leaks `deny`).
   - Cycle refusal, depth > **7** refusal, concurrent cap > **100** refusal (two goroutines racing at 99 serialize on the default-namespace `FOR UPDATE` lock and the second fails at 101, R7 N4), sibling slug collision (`409 slug_taken`), reserved top-level slug refusal, default namespace delete/reparent refusal, cross-namespace node move refusal (Q4=A).
   - Permanent old-slug redirect table (Q5=B, R7 N2): rename parent `<customer>` -> `<customer-v2>` writes aliases for `<customer>`, `<customer>/<team>`, and `<customer>/<team>-int`; subsequent second rename `<customer-v2>` -> `<customer-v3>` resolves `<customer>/<team>` directly to `<customer-v3>/<team>` in one hop; another namespace trying to claim `<customer>` OR moving a subtree whose **descendant** lands on `<customer>/<team>` gets `409 slug_reserved_by_redirect`; renaming `<customer-v3>` back to `<customer>` succeeds and drops self-alias; deleting namespace cascades its aliases.
   - `system` (`fs=repo`, Q7=B): nested namespaces created under `system` are readable across workspaces and writable only by operator scope.
   - Migration fidelity: pre-seed 2 tenants with nested folders and documents, run Migration 1, assert 0 NULL `namespace_id`, identical document/item content, matching `doc_count` (counted against `workspace_doc_node` `kind = 'doc'` rows so outline docs without nodes stay excluded, R7 W3).
   - `channelmove/catalogue_test.go` passes C2 for both new tables; `channel_move_docs_postgres_test.go` moves a channel linked to docs in two namespaces and passes `workspace_doc_node_ns` on every affected tree; all 6 Go raw-insert test files (`proof_test.go`, `channel_move_plan_test.go`, `crosstenant_test.go`, `search_docs_test.go`, `spec_sync_schema_test.go`, `system_tenant_test.go`) pass with explicit `namespace_id` and `workspace_doc_ns_compat` dropped.
2. **Hub API (`internal/hub/wsdoc_namespaces_test.go`, `system_docs_test.go`)**:
   - RBAC enforcement (Q1=A): `developer` / `tester` / `agent` receives `403 forbidden` on namespace create/edit/move/delete; `admin`, `product_owner`, `biz_owner` succeed.
   - CRUD, `by-path` resolution + permanent `redirect_from` (Q5=B, checking `readers` before redirecting), move (cycle/depth>7/slug-collision/descendant-alias-collision refusals), delete (`409 namespace_not_empty` with exact `{child_namespaces, folders, documents}`, then `?recursive=1` `200`).
   - Effective rule inheritance & override across 3 levels (`<customer>` -> `<customer>/<team>` & `<customer>/<team>-int`): monotonic narrowing on `readers` (Q2=A), unrestricted child override on `publish` (Q3=B — child overrides parent's `mode: "none"` to `mode: "wiki"` cleanly).
   - Rule enforcement: `403 namespace_forbidden` on unreadable namespace (and omission from `GET /namespaces`, `DocSearch`, and Omnibox `SearchDocs`), `403 publish_forbidden` on `mode: "none"`, `422 naming_rule_violation` on doc/folder create and rename (including `unique_doc_titles`), `422 cross_namespace_move_unsupported` on cross-namespace node move (Q4=A).
   - Nested `fs=repo` namespaces (Q7=B, R7 N3): operator-workspace admin/agent creates nested `fs=repo` namespace with `readers: {mode: "allowlist", subjects: ["role:admin"]}`; another workspace's `admin` reads it, another workspace's `developer` gets `403 namespace_forbidden`, non-operator writes receive `403 repo_docs_read_only`.
   - Backwards compatibility: existing `?fs=workspace` (no `?ns=`) and `?fs=repo` suites stay green unchanged.
3. **Orc purge, backup, and Postgres fixtures (`NS-orc`, before `NS-1b`, R7-3 W1)**:
   - `csi-spl-orc/src/bash/tests/spl-workspace-docs-purge.tst.sh`: multi-namespace workspace purge locks roots in deterministic `namespace_id` order, closes gaps per `(tenant_id, namespace_id)`, and commits cleanly under `workspace_doc_node_ns` (red control: removing `AND namespace_id = ...` from the gap close shifts the sibling namespace's bounds and is refused by `workspace_doc_node_ns`).
   - `csi-spl-orc/src/bash/tests/spl-wsdoc-backup.tst.sh`: verifies `nodes.jsonl` is ordered by `(namespace_id, lft)`, `namespaces.jsonl` and `namespace_aliases.jsonl` are exported, foreign-row check covers both new files (red control), and `manifest.json` records counts + sha256 for every file.
   - `workspace-doc-node.tst.sh`, `spl-doc-tree-check.tst.sh`, `spl-doc-tree-repair.tst.sh`, `workspace-docs-migration.tst.sh`: every fixture insert supplies explicit `namespace_id` (and `workspace-doc-node.tst.sh` uses `(tenant_id, namespace_id)` root conflict target + `workspace_doc_node_(ns_)?one_root`), all green on Postgres with `workspace_doc_ns_compat` dropped.
4. **CLI & orc import/export (`cmd/spool/doctree_ns_test.go`, `csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh`)**:
   - `spool doctree --ns` / `$SPOOL_DOCTREE_NS` and `spool doctree ns list|create|edit|move|delete` for both `workspace` and `repo`.
   - `do_spl_doctree_import_md QTO_FS=repo QTO_NS=<ns>` and `do_spl_doctree_export_md` with 4-column `qto-docs.tsv` round-trip cleanly (3-column rows stay unchanged).
5. **WUI unit + E2E mock bundle (`csi-spl-wui/`)**:
   - Unit tests (`tests/unit/doc-namespaces.test.mjs`): slug validation/suggestion, effective-rule display helper, `docLink` with `nsPath` and `fs='repo'`, `railLinkSection` and `routeLeavesTopic` on `/workspace/docs/<customer>/<team>` and `/workspace/docs/repo/<slug>`.
   - Initial-chunk budget gate (`NS-5`, R7 N1): measure generated entry-chunk delta (`<= 100 B`).
   - E2E in headless Chrome against generated bundle + `-doctree-mock.ts` (`BASE_URL=<generated bundle> node tests/e2e/qto-namespaces.test.mjs`): list nested namespaces (workspace + `fs=repo`), switch to `<customer>/<team>` and verify URL + isolated tree + outline-first landing when `outline_doc_id` is set (R3), create child namespace (depth<=7 enforced), edit title/description/rules, rename slug and visit old URL -> verify redirect to new URL preserving `?doc=` and `#ws-doc-`, move namespace, attempt delete of non-empty namespace -> see counts -> type slug -> confirm recursive delete, verify non-admin member sees no manage actions (Q1=A), verify naming-rule inline error, verify mobile drill-down (`390x844`), desktop pane divider, and all three i18n gates (`i18n-parity`, `i18n-no-raw-text`, `i18n-untranslated`).

### 7.2 Build-row table (disjoint file sets)

Each row owns a strictly disjoint file set so parallel build lanes never collide:

| row | scope | depends on | owned files (disjoint) | proof command |
|---|---|---|---|---|
| **NS-1a** | Migration 1 (additive, keeps legacy `workspace_doc_node_one_root` for rolling deploy, R7 W1) + `docs.namespaces` RBAC seed & `rbac.go` + `channelmove/catalogue.go` | — | `csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN>_workspace_doc_namespace.sql`, `csi-spl-api/src/go/spool-hub-api/internal/rbac/rbac.go`, `csi-spl-api/src/go/spool-hub-api/internal/channelmove/catalogue.go`, `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_namespace_mig_test.go` | `PRE_PUSH_TIER=full ./run -a do_check_pre_push` + `go test ./internal/store -run 'RLSCoversEveryTenantTable\|RBACSeedMatchesDefaults\|WorkspaceDocNamespaceRollingDeployCompat'` + `go test ./internal/channelmove/...` |
| **NS-2** | Postgres store: namespace CRUD, `docNodeLockRoot` switched to `(tenant_id, namespace_id)`, permanent old-slug aliases (subtree check + cascade), effective rules, namespaced nested-set ops, channel-move per-ns gap close, explicit `namespace_id` on 6 Go raw-insert test files | NS-1a | `csi-spl-api/src/go/spool-hub-api/internal/store/workspace_doc_namespace.go`, `workspace_doc_namespace_test.go`, `workspace_doc_nodes.go`, `workspace_doc_nodes_test.go`, `workspace_doc_node_edit.go`, `workspace_doc_node_move.go`, `workspace_docs.go`, `workspace_docs_kinds.go`, `wsdoc_hub.go`, `search_docs_postgres.go`, `channel_move_docs_postgres.go`, `channel_move_plan_test.go`, `crosstenant_test.go`, `search_docs_test.go`, `spec_sync_schema_test.go`, `system_tenant_test.go`, `csi-spl-api/src/go/spool-hub-api/internal/channelmove/proof_test.go` | `go test ./internal/store ./internal/channelmove` (on Postgres) |
| **NS-orc** | Orc nested-set purge (`namespace_id` lock order & gap close), wsdoc backup (`ORDER BY namespace_id, lft` + `namespaces.jsonl` / `namespace_aliases.jsonl`), and explicit `namespace_id` in 5 orc Postgres test suites (R7-3 W1) | NS-1a | `csi-spl-orc/src/bash/run/spl-workspace-docs-purge.func.sh`, `csi-spl-orc/src/bash/run/spl-wsdoc-backup.func.sh`, `csi-spl-orc/src/bash/tests/spl-workspace-docs-purge.tst.sh`, `csi-spl-orc/src/bash/tests/spl-wsdoc-backup.tst.sh`, `csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh`, `csi-spl-orc/src/bash/tests/spl-doc-tree-check.tst.sh`, `csi-spl-orc/src/bash/tests/spl-doc-tree-repair.tst.sh`, `csi-spl-orc/src/bash/tests/workspace-docs-migration.tst.sh` | `bash csi-spl-orc/src/bash/tests/spl-workspace-docs-purge.tst.sh && bash csi-spl-orc/src/bash/tests/spl-wsdoc-backup.tst.sh && bash csi-spl-orc/src/bash/tests/workspace-doc-node.tst.sh && bash csi-spl-orc/src/bash/tests/spl-doc-tree-check.tst.sh && bash csi-spl-orc/src/bash/tests/spl-doc-tree-repair.tst.sh && bash csi-spl-orc/src/bash/tests/workspace-docs-migration.tst.sh` |
| **NS-1b** | Migration 2: drop legacy `workspace_doc_node_one_root` and temporary `workspace_doc_ns_compat` trigger (lands ONLY after `NS-2` is deployed on dev & prd AND `NS-orc` has landed on `origin/master`) | NS-2 live on dev & prd, NS-orc landed | `csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN+k>_workspace_doc_node_drop_legacy_root_idx.sql` | `PRE_PUSH_TIER=full ./run -a do_check_pre_push` + `go test ./internal/store -run 'WorkspaceDocNamespace'` (two roots per tenant) |
| **NS-3** | Hub API routes (workspace + `fs=repo`), `?ns=` wiring, `docs.namespaces` RBAC, rule enforcement (`publish`, `readers`, `naming`), OpenAPI | NS-1b | `csi-spl-api/src/go/spool-hub-api/internal/hub/wsdoc_namespaces.go`, `wsdoc_namespaces_test.go`, `wsdoc_tree.go`, `wsdoc_nodes.go`, `search.go`, `openapi.json` | `go test ./internal/hub -run 'DocNamespace\|DocTree\|RepoFS\|SearchDocs'` (on Postgres) |
| **NS-4** | CLI (`spool doctree --ns` / `$SPOOL_DOCTREE_NS` + `ns` subcommands) + orc `QTO_NS` & 4-col `qto-docs.tsv` import/export | NS-3 | `csi-spl-api/src/go/spool-hub-api/cmd/spool/doctree.go`, `doctree_ns.go`, `doctree_ns_test.go`, `doctree_help.go`, `csi-spl-orc/src/bash/run/spl-doctree-import-md.func.sh`, `csi-spl-orc/src/bash/run/spl-doctree-export-md.func.sh`, `csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh` | `go test ./cmd/spool -run 'DocTree'` + `bash csi-spl-orc/src/bash/tests/doctree-export-md.tst.sh` |
| **NS-5** | WUI routing (`/workspace/docs/[[...ns]].vue`, `/workspace/docs/repo/...`, entry-chunk budget measurement), URL matchers, redirect handling, doctree API client & mock support | NS-3 | `csi-spl-wui/src/pages/workspace/docs/[[...ns]].vue` (replacing `pages/workspace/docs.vue`), `csi-spl-wui/src/utils/section-strip.mjs`, `csi-spl-wui/src/utils/search-results.mjs`, `csi-spl-wui/src/components/workspace-docs/-doc-anchor.ts`, `-doctree-api.ts`, `-doctree-mock.ts`, `-doc-namespaces.ts`, `csi-spl-wui/tests/unit/doc-namespaces.test.mjs` | `pnpm run typecheck && pnpm run test:unit && pnpm run generate` (entry-chunk <= 100 B verified) |
| **NS-6** | WUI namespace switcher (workspace + `fs=repo`), outline-first R3 wiring, create/edit/move/delete dialogs, naming/publish badges, i18n, Chrome E2E | NS-5 | `csi-spl-wui/src/components/workspace-docs/NamespaceSwitcher.vue`, `NamespaceDialog.vue`, `NamespaceMoveDialog.vue`, `WorkspaceDocsLayout.vue`, `WorkspaceDocsPage.vue`, `QtoFileTree.vue`, `WorkspaceDocNewDialog.vue`, `csi-spl-wui/src/composables/useQtoTreeFolders.ts`, `csi-spl-wui/i18n/locales/*.json`, `csi-spl-wui/tests/e2e/qto-namespaces.test.mjs` | `pnpm run typecheck && pnpm run test:unit && BASE_URL=<bundle> node tests/e2e/qto-namespaces.test.mjs` |

---

## 8. Owner decisions (DECIDED — poll `919d4128`, msgs `c39e75be` + `b3871b3c`)

All seven questions were answered by owner HUM-10 in topic `283e1d2c-c693-4a95-bdcf-4c0fee79efff` (poll `919d4128`, msgs `c39e75be` + `b3871b3c`):

| # | question | decision | folded where |
|---|---|---|---|
| **Q1** | Who may create, edit, move, or delete namespaces? | **A — DECIDED**: Only workspace `admin`, `product_owner`, and `biz_owner` (via RBAC permission `docs.namespaces`, matching `0279_hours_norm.sql`). | §1.1, §5, §6.1, §6.3, §6.4, §7.1, §7.2 |
| **Q2** | Can a child namespace widen `readers` beyond its parent? | **A — DECIDED**: No — monotonic narrowing only (caller must pass every ancestor's `readers` rule as well as the child's). | §4.2, §4.3, §6.4, §7.1 |
| **Q3** | Can a parent namespace lock `publish: none` on all of its descendants? | **B — DECIDED**: No publish lock — any child may always override `publish` freely. (`locked` field and `publish_locked_by_ancestor` removed.) | §4.1, §4.2, §4.3, §6.3, §6.4, §7.1 |
| **Q4** | Moving an existing document or folder across namespaces in v1? | **A — DECIDED**: Not in v1 — documents and folders stay in their namespace (`422 cross_namespace_move_unsupported`); cross-namespace move is a follow-up. | §0.2, §2.4, §6.2, §6.3, §7.1 |
| **Q5** | Redirects when a namespace slug is renamed or reparented? | **B — DECIDED**: Keep a permanent old-slug redirect table (`workspace_doc_namespace_alias`) mapping every retired full path directly to `namespace_id` (self + descendants on rename/move, one-hop resolution, `409 slug_reserved_by_redirect` protects retired paths for target + all descendants). | §2.1, §3.1, §5, §6.1, §6.3, §6.4, §7.1, §7.2 |
| **Q6** | Maximum namespace nesting depth and per-workspace namespace cap? | **Owner limits — DECIDED**: Max depth **7** levels and max **100** namespaces per workspace; each namespace keeps today's 32 folder levels and 1,000-folder / 10,000-doc caps. | §2.1, §2.2, §2.4, §3.1, §5, §6.1, §6.3, §6.4, §7.1 |
| **Q7** | Multiple namespaces under `fs=repo` (`system` tenant) in v1? | **B — DECIDED**: Yes — nested namespaces under `fs=repo` ship in v1 too (`/workspace/docs/repo/<slug-path>`, read by all workspaces with caller-workspace `readers` evaluation, managed by `repoDocsWriter`, supported in `do_spl_doctree_import_md` / `export_md`). | §2.1, §3.1, §3.2, §4.2, §6.1, §6.2, §6.4, §7.1, §7.2 |

---

## 9. Version log

| Version | Date | Author | Description |
|---|---|---|---|
| v0.1 | 2026-12-03 | `a-394` | Initial draft (SPL-7161, epic SPL-2398): ground truth on `a3f777a20`, `workspace_doc_namespace` data model and per-namespace nested-set invariants, `/workspace/docs/<slug-path>` URL design, `publish`/`readers`/`naming` rule inheritance and enforcement with worked `<customer>/<team>` and `<customer>/<team>-int` example, forward-only zero-data-loss migration plan, API & WUI contracts, tests, disjoint build-row table, and owner open questions Q1..Q7. |
| v0.2 | 2026-12-03 | `a-394` | Owner decisions on Q1..Q7 folded (poll `919d4128`, msgs `c39e75be` + `b3871b3c`): `docs.namespaces` RBAC permission (`admin`, `product_owner`, `biz_owner`, Q1=A); monotonic `readers` narrowing locked in (Q2=A); removed publish lock (Q3=B); no cross-namespace node move in v1 (Q4=A); added permanent `workspace_doc_namespace_alias` old-slug redirect table with subtree cascade and one-hop resolution (Q5=B); caps set to max depth 7 and max 100 namespaces per workspace (Q6); enabled nested namespaces under `fs=repo` in v1 (Q7=B). Status updated to Decided v0.2. |
| v0.3 | 2026-12-03 | `a-394` | Folded R7 review `c-288` W1–W3 and N1–N4: split migration into rolling-deploy-safe `NS-1a` (keeps legacy `workspace_doc_node_one_root` so old pods' `ON CONFLICT (tenant_id) WHERE kind = 'root'` avoids `42P10`, with dedicated Postgres compat test + red control) and deploy-gated `NS-1b` (W1); added §2.5 locking partitioned `(tenant_id, namespace_id)` tree model, `outline_doc_id`/`unfiled_folder_id` schema hooks, and required `SPL-7162` amendments (W2); wired outline doc lifecycle across `NS-1a`/`NO-01`/`POST /namespaces`, R3 outline-first opening in §6.4, and node-backed `doc_count` invariant in §5.1 step 9 (W3); marked WUI entry-chunk delta to be measured by `NS-5` with `[[...ns]].vue` option (N1); extended `slug_reserved_by_redirect` check to all descendant paths (N2); specified caller-workspace `readers` evaluation on `fs=repo` and `QTO_NS`/4-column `qto-docs.tsv` for import/export (N3); serialized 100-namespace cap under the default-namespace `FOR UPDATE` lock in store and trigger (N4). |
| v0.4 | 2026-12-03 | `a-394` | Folded delta R7 review `c-288` W1, N1, N2: updated `NS-1a` step 6 compat trigger (`workspace_doc_ns_compat_fill`) to lazily create a tenant's default namespace (`INSERT ... ON CONFLICT (tenant_id) WHERE is_default DO NOTHING`, then `SELECT`) so workspaces signed up via `INSERT INTO tenants` (`postgres.go:165`, `payments_postgres.go:235`) during the `NS-1a`..`NS-2` window never fail `NOT NULL`, retired the compat trigger in `NS-1b` ahead of `NO-01`, and added the post-Migration-1 new-tenant compat test + `23502` red control (W1); added `workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id)` in §2.4, §5.1 step 7, §2.1, §2.5 (`SPL-7162` amendment), and §7.1 so PostgreSQL accepts `NO-01`'s `unfiled_folder_id` 3-column composite FK (N1); corrected Spec 120 citation in §5 from `§6.4` to `§6` step 4 (N2). |
| v0.5 | 2026-12-03 | `a-394` | Folded delta R7 #2 review `c-288` W1: added verified inventory (§1.2), §2.4 contract, §7.1 tests + red controls, and disjoint build row `NS-orc` (landing before `NS-1b`) covering `spl-workspace-docs-purge.func.sh` (deterministic `ORDER BY namespace_id` root lock and `(rgt0, ns0)` per-namespace gap close), `spl-wsdoc-backup.func.sh` (`ORDER BY x.namespace_id, x.lft` + `namespaces.jsonl` and `namespace_aliases.jsonl` + manifest/ownership checks), empirical check of `spl-issue-ref-scan.func.sh:95-98` (read-only by `tenant_id`, safe as-is), and explicit `namespace_id` across all 5 orc Postgres tests (`workspace-doc-node.tst.sh`, `spl-doc-tree-repair.tst.sh`, `spl-doc-tree-check.tst.sh`, `spl-workspace-docs-purge.tst.sh`, `workspace-docs-migration.tst.sh`) plus the 6 Go raw-insert test files in `NS-2`, gating `NS-1b` on both `NS-2` live and `NS-orc` landed. |
| v0.5.1 | 2026-12-03 | `c-525` | Build notes for `NS-1a` (SPL-7207, rdb `0349`) in 5.3: the compat fill also corrects another workspace's `namespace_id` (old-pod channel move), `NO ACTION` FKs for the tenant-delete cascade, one constraint name per tree refusal. No decision changed. |
| v0.5.2 | 2026-12-03 | `c-525` | Build notes for `NS-2` part 1 (SPL-7207) in 5.4: the store's trees and locks per namespace, the cross-namespace move refusal, channel move and channel copy into `<DST>`'s default; R7 `a-436` W1–W3 and N1 folded (root lock before the bounds read, the B tree past A's bounds, the move and copy tests on the `NS-1b` schema). No decision changed. |
| v0.5.3 | 2026-12-03 | `c-525` | Build notes for `NS-2` part 2 (SPL-7207) in 5.5: the namespace store API, paths, lazy roots, redirects, rules, delete, placing and scoping by namespace. No decision changed. |

<!-- version: 0.5.3 · updated: 2026-12-04 · last-edit: 2026-12-04T00:05:00Z -->
