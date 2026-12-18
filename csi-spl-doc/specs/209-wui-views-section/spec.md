# Spec 209: The Views section (Favorites = saved searches, Tags = global tags)

Status: **Draft v0.3** (2026-12-18; v0.2 folds R7 `c-400` FAIL, v0.3 folds R7 round 2 `c-405` FAIL, section 11). Editor seat `c-852` (claude, doc only;
the owner's go for claude, HUM-10 poll `58e78fe3`, answer `b4396cc1`: agy,
the main vendor for specs, is out until 2026-12-20T03:01Z).
Epic: **SPL-23** (the issue row of SPL-8447: `epic` and `parent` are SPL-23). Issue: **SPL-8447**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:3d9033fa-8bbe-48ec-a816-8910e573ea55` (`t1`, the owner's).
Builds on: [196 topic tags](../196-topic-tags/spec.md) (the global tag
table, its listing, `tag:`), [197 universal search](../197-universal-search-results/spec.md)
(the search panel, its query and its `/search?q=` link),
[022 top bar search](../022-spool-wui-top-bar-search/spec.md),
[search-v1](../003-spool-message-bus/contracts/search-v1.md) (the grammar
and `GET /v1/view/search`), [023 user settings](../023-spool-user-settings-keys/spec.md)
section 3.8 (rail order), [043 mobile](../043-spool-wui-mobile/spec.md),
[021 i18n](../021-spool-wui-i18n/spec.md), [078 wide thread layout](../078-desktop-wide-thread-layout/spec.md)
(FR-007, widths kept per view).

Measured on `origin/master` `173671e764`. Paths below: `api/` =
`csi-spl-api/src/go/spool-hub-api/`, `rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`,
`wui/` = `csi-spl-wui/src/`, `tests/` = `csi-spl-wui/tests/`.

Number **209**: `git ls-tree --name-only origin/master csi-spl-doc/specs/`
ends at `207-fleet-time`; `203-workspace-full-delete` and
`208-agent-error-review-time` / `208-delivery-graph` are held by remote
branches or sibling worktrees (a loop over `refs/remotes/origin/*` and
`/opt/csi/csi-spl-wt/*/csi-spl-doc/specs`), so 209 is the next free number.
Spec numbers have no claim ref (`git ls-remote origin 'refs/*claim*'` lists
only `refs/rdb-claims/*`).

This spec is docs only. Every change it needs is a build row (section 9).

---

## 0. The owner's words (HUM-10, t1 `3d9033fa`, 2026-12-18), verbatim

14:42..14:44Z:

1. "add the views section"
2. "the views section should be an entirely independant section , which has the 3 vertical structure as the channels setion in the wui"
3. "just after the channels button by default"
4. "it should contains the saved searches , called views and the global tags"
5. "aka it would have the same strucure ans the channels section , but instread of channels on the first tabl eit would have the favorites - aka saved searches and on the other tab the global tags"
6. "and from this one one could open any other type of objects , aka jump to the channels , to the qto docs etc."

Follow-ups, relayed by the dispatch holder `c-002@sat` (msg `3c992a07`):

7. msg `919f974d`: "one shuld be able to save any search as a view"
8. msg `d6ba1f6b`: "and than just quicly jump on the old search"
9. msg `4f7e6bad`: "by clicking the view"

Read together (7-9): **any search can be saved as a view; clicking the view
runs that saved search again** and shows its hits.

### 0.1 What this spec decides (the owner's words mapped)

| # | decision | owner line |
|---|---|---|
| D1 | A new rail button **Views**, its own section (not a sub-tab of Channels) | 1, 2 |
| D2 | Default position: directly after Channels; reorderable like every rail button | 3 |
| D3 | Three columns like Channels: column 1 the list, column 2 the hits of the selection, column 3 the open item | 2, 5 |
| D4 | Column 1 has two tabs: **Favorites** (saved searches, each one called a *view*) and **Tags** (the global tags of spec 196) | 4, 5 |
| D5 | A view and a tag list every object kind they match, each with its icon; opening a non-topic object jumps to its own section with that object selected | 6 |
| D6 | Any search (the `/s` panel, a tag filter, the calendar search) can be saved as a view | 7 |
| D7 | Clicking a view runs its saved query live, under the clicker's own rights. **Recommended, waits on Q7**: the hits are listed in column 2, and "Open in search" opens the same query in the search panel (Q7 = B: the click opens the search panel directly; section 9.2 says what changes) | 8, 9 |
| D8 | One tag store: the Tags tab reads spec 196's table; nothing new is stored for tags | 4 |

---

## 1. What exists today (measured on `origin/master` `173671e764`)

### 1.1 The rail and the Channels section

- Rail ids: `wui/utils/rail-order.ts:16` `RailId = 'dm' | 'channels' | 'issues' | 'flow' | 'archive' | 'people' | 'calendar' | 'monitoring' | 'reporting' | 'notes' | 'expenses'`.
  The default order is `RAIL_TABS`, Channels first. A person's order is
  `humans.rail_order` (rdb 0063), sent as the `rail_order` session claim;
  `parseRailOrder` draws a stored order that lacks a newer tab with that tab
  **appended at the end**. Archive is pinned last (`RAIL_PINNED_LAST`).
- The hub checks a stored order twice: the rdb CHECK
  `humans_rail_order_check`, widened once per new tab (latest:
  `rdb/0268_human_rail_order_expenses.sql`; `ls rdb | grep rail` -> 9 files,
  0063..0268), and `api/internal/auth/handler.go:1088` `IsRailOrder`.
- `wui/components/ChannelSidebar.vue:759` `type SideTab = 'dm' | 'channels' | 'flow' | ...`;
  `wui/utils/sidebar-tabs.mjs` `SIDE_TABS = ['dm', 'channels', 'flow']`
  (the tabs whose list is drawn inside the left pane), `tabForPath`.
- Pane widths per view: `wui/utils/pane-widths.mjs:202` `PANE_VIEWS`
  (one key per rail section, SPL-6821), `viewOf(route, tab)`, `SEED_VIEW`.

### 1.2 Tags (spec 196)

- One table for every kind: `topic_tags` (the workspace's tag list) and
  `topic_tag_links` with a `kind` column (`topic`, `doc`, `event`; rdb
  0328 / 0371 / 0383). An issue is linked through its discussion's
  `task_id` (kind `topic`); calendar entries through their calendar tags.
- `GET /v1/view/topic-tags` (`api/internal/hub/topic_tags.go:37`) lists the
  tags with counts; the counts skip issue discussions (spec 196 2.4, 8.2
  "Not done"), and docs and entries are not counted either (9.2: "the topic
  counts ... are unchanged").
- `SidebarTopicTags.vue` is the Tags sub-tab of the **Channels** section
  (spec 196 3.1); `/tag/<a>,<b>` (`wui/pages/tag/[slug].vue`) lists
  **topics only**, with the selection bar (SPL-8048).
- `tag:` in the search (grammar 1.12) finds topics, issues, Qto docs and
  calendar entries (spec 196 8.2, 9.4).

### 1.3 Search

- `GET /v1/view/search?q=&limit=&sort=&cursor=` (search-v1 section 1):
  `q` max 512 UTF-16 units and 32 terms, `sort` `newest | relevance`,
  grouped sections, 30 searches/min per (workspace, reader).
- `GET /v1/view/search/universal` (spec 197 contract) is **not built**:
  `git grep -n 'view/search/universal' origin/master -- csi-spl-api csi-spl-wui/src` -> 0 hits.
- The search panel (`SearchPanel.vue`; `stores/search.ts` `openPanel(q)`,
  `git grep -c openPanel origin/master -- csi-spl-wui/src/stores/search.ts` -> 4)
  and the share link `/search?q=<q>[&sort=][&type=]` (197 FR-US-18): the
  query is evaluated live under the opener's rights (197 Q1 = `LIV`).
- **No saved-search store exists**:
  `git grep -n -i 'saved.\?search' origin/master -- csi-spl-wui/src csi-spl-api csi-spl-rdb`
  -> 0 hits, and `'saved_view\|savedview'` -> 0 hits (re-run by R7 round 2
  `c-405` on `173671e764`). Spec 197 section 4 lists saved searches as out of
  scope; this spec adds them.

### 1.4 Icons

`wui/utils/uiIcons.ts` has no `bookmark` or `star` icon (its key list, read
with `grep -oE "^\s+'?[a-z-]+'?:" wui/utils/uiIcons.ts`). Row W1 adds
`bookmark` (lucide, the file's source).

---

## 2. The rail button (D1, D2)

- New rail id **`views`**: icon `bookmark`, label key `sidebar.views`
  ("Views"). `RAIL_TABS` gets it **second, directly after `channels`**, so
  every never-reordered person sees Channels, Views, Direct messages, ...
- Reorderable and collapsible like every rail button (drag in the rail, or
  Settings -> Behaviour -> Left panel order with drag and up/down). Archive
  stays pinned last.
- A stored order from before (no `views`): `parseRailOrder` inserts `views`
  **directly after `channels`** (not at the end) and writes nothing back
  until the person reorders. This changes the append rule for this one tab,
  so the owner's "just after the channels button by default" holds for
  everyone (open question **Q1**).
- The hub: rdb widens `humans_rail_order_check` with `views` (the 0268
  pattern, forward-only, applied before the hub that writes it) and
  `IsRailOrder` admits `views`: `RailTabs` gains `views`, and the fifteen
  ids of today become a new legacy set `legacyRailTabs15`
  (`api/internal/auth/handler.go:1045..1084` declares `legacyRailTabs6` ..
  `legacyRailTabs14`, and `IsRailOrder` at :1088-1089 admits them), so every stored order stays valid.
- Until A1 is deployed, the WUI never saves an order holding `views`: W1
  puts `views` in `RAIL_HUB_PENDING` (`wui/utils/rail-order.ts:148`, the ids
  `wireRailOrder` drops from a save, `:156`) and the row that follows A1's
  deploy takes it out again.
- Routes: `/views` (the section, nothing selected), `/views/v/<view_id>` (a
  saved view), `/views/t/<slug>[,<slug>...]` (one tag, or an AND of up to
  10, spec 196's cap). `tabForPath` maps `/views` and `/views/*` to `views`.

---

## 3. The layout: three columns (D3)

The same shell as Channels: the left pane (column 1), the middle pane
(column 2), the right pane (column 3), with the same dividers.

| column | holds | as in Channels |
|---|---|---|
| 1 | the Views panel: tabs Favorites and Tags, the list of the active tab | the channel list (and its Tags sub-tab) |
| 2 | the hits of the selected view or tag, mixed kinds, each with its icon | the topics of the selected channel |
| 3 | the open topic (a topic, thread, message or file hit) | the open topic |

- `pane-widths.mjs`: `PANE_VIEWS` gets `views`; a Views pane never resized
  starts from Channels' widths (`SEED_VIEW.views = 'channel'`), then keeps
  its own.
- `sidebar-tabs.mjs`: `SIDE_TABS` gets `views` (its list is drawn inside the
  left pane, like Channels); `ChannelSidebar.vue` `SideTab` gets `views` and
  a panel `#sidebar-panel-views` that mounts `LazySidebarViews`.
- Column 1 is lazy (`LazySidebarViews`, its own chunk), so the home and
  `/lobby` first-load budgets do not grow.

---

## 4. Column 1, tab Favorites: saved searches (D4, D6, D7)

### 4.1 What a view is

A **view** is a named saved search: the search line, its sort and its kind
filter, exactly the parts of the share link `/search?q=<q>&sort=<s>&type=<t>`
(197 FR-US-18). No hit, snapshot or count is stored; clicking a view runs
the query again, live, under the clicker's own rights (197 Q1 = `LIV`).

| field | type | rule |
|---|---|---|
| `view_id` | uuid | minted by `api/internal/uid` (never `gen_random_uuid()`, developer guide 2.2.4) |
| `name` | text | 1..80 characters after trim, unique per person per workspace (folded) |
| `q` | text | the raw search line, 1..512 UTF-16 units, at most 32 terms (search-v1 limits); must parse with the grammar the hub runs |
| `sort` | text | `newest` (default) or `relevance` |
| `types` | text, null | the share link's `type=` (a comma list of search kinds); null = the query's own `type:` or the default kinds. search-v1 admits at most one `type:` term (search-v1.md:151), so a `q` that holds a `type:` term and a non-null `types` together is refused at save time with `400 bad_query`; the Save dialog sends `types` only when `q` has no `type:` term |
| `position` | int | the person's order in the Favorites list |
| `created_at`, `updated_at` | timestamptz | |

### 4.2 Who owns it

Per person, per workspace: a view belongs to the human who saved it, in the
workspace it was saved in. Nobody else sees it, an admin included (another
person's view is `404`). A view does not follow the person to another
workspace. Shared (workspace-wide) views are not in v1 (**Q3**).

### 4.3 Saving any search as a view (D6, owner lines 7-9)

Every search surface that holds a search line gets **Save as view**:

| surface | button | what is saved |
|---|---|---|
| the search panel (`SearchPanel.vue`, opened by `/s`, `/search`, `/search:` or a `/search?q=` link) | in the panel header, next to Copy link (`data-testid="search-save-view"`) | the panel's `q`, `sort`, `type` |
| the tag filter bar (`/tag/<a>,<b>` and `/views/t/<a>,<b>`) | in the filter bar (`data-testid="tag-save-view"`) | `q` = `tag:a tag:b` |
| the calendar search (`CalendarPhoneSearch.vue`) | in its header (`data-testid="calendar-search-save-view"`) | `q` = `type:calendar <its line>` |

- The button opens a small dialog: a name field (prefilled with the search
  line, cut to 80 characters), Save and Cancel. Enter saves.
- A name already taken: the dialog shows `views.name_taken` and stays open.
- At the cap (100 views per person per workspace, **Q6**): the button is
  disabled with the tooltip `views.cap_reached`.
- Keyboard: `Ctrl`/`Cmd`+`S` while focus is in the search panel opens the
  same dialog (the browser's save-page default is prevented only there).
- A saved view appears in Favorites at once (the store's optimistic add,
  then the hub's answer; a refusal rolls back and shows the error).

### 4.4 Clicking a view (D7, owner lines 8-9)

This section is the recommended answer to **Q7** (A). On Q7 = B the click
opens the search panel with the view's query, column 2 is not used for a
view, and only the Tags tab fills column 2 (section 9.2).

- A click on a view row opens `/views/v/<view_id>`: column 2 runs the view's
  query (`GET /v1/view/search?q=<q>&sort=<sort>`, with `type:` from `types`)
  and lists the hits (section 6).
- Column 2's header shows the view's name, its search line (read-only), and
  three buttons:
  - **Open in search** (`data-testid="view-open-search"`): opens the search
    panel with that query, the same as following the view's share link:
    the "jump on the old search" in the panel the person knows.
  - **Refresh** (`data-testid="view-refresh"`): runs it again.
  - **Edit** (`data-testid="view-edit"`): rename, change the search line,
    change the sort (the 4.3 dialog with the line editable).
- Clicking the view again, or coming back to it from another section, runs
  the query again (one search call, counted in the 30/min bucket). A
  reconnect re-runs the open view. Hits are not pushed one by one in v1 (the
  search is a query, not a stream); a topic frame for a listed topic
  updates its row as the feed does.

### 4.5 Rename, delete, reorder

- Each row has a `⋯` menu button, always visible (no hover-only control,
  spec 043 FR-006): Rename, Edit search, Move up, Move down, Delete.
- Delete asks once (`views.delete_confirm`), then removes the view; the
  route `/views/v/<id>` of a deleted view shows `views.not_found` with a
  link back to `/views`.
- Reorder: drag a row (desktop), Move up / Move down (keyboard and phone),
  or `Alt`+`ArrowUp` / `Alt`+`ArrowDown` on a focused row. One `PUT` with
  the full new order.
- Order: the person's own (`position`), not the newest-first setting; a new
  view goes to the end.

### 4.6 Store and API (rows R2, A2)

Forward-only migration `rdb/<NNNN>_saved_views.sql`, its number claimed
first with `cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next`
(on `origin/master` `173671e764` the head file is
`0400_fleet_lanes_phase_landed.sql`; `refs/rdb-claims/0402` is the highest
claim):

```sql
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS saved_views (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    human_id   text        NOT NULL CHECK (char_length(human_id) BETWEEN 1 AND 64),
    view_id    uuid        NOT NULL,
    name       text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    name_key   text        NOT NULL CHECK (char_length(name_key) BETWEEN 1 AND 80),
    q          text        NOT NULL CHECK (char_length(q) BETWEEN 1 AND 1024),
    sort       text        NOT NULL DEFAULT 'newest' CHECK (sort IN ('newest', 'relevance')),
    types      text        NULL CHECK (types IS NULL OR char_length(types) BETWEEN 1 AND 200),
    position   integer     NOT NULL CHECK (position >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, view_id),
    UNIQUE (tenant_id, human_id, name_key)
);

CREATE INDEX IF NOT EXISTS saved_views_by_owner
    ON saved_views (tenant_id, human_id, position);

ALTER TABLE saved_views ENABLE ROW LEVEL SECURITY;
ALTER TABLE saved_views FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_scope ON saved_views;
CREATE POLICY tenant_scope ON saved_views
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));

-- RESTRICTIVE: ANDed with tenant_scope, never ORed (a PERMISSIVE human
-- policy would be ORed with tenant_scope and let every member read every
-- member's views). The 0255 owner_scope shape.
DROP POLICY IF EXISTS owner_scope ON saved_views;
CREATE POLICY owner_scope ON saved_views AS RESTRICTIVE
    USING (human_id = NULLIF(current_setting('app.human_id', true), '')
           OR current_setting('app.rls_scope', true) = 'saved_views_member_gone')
    WITH CHECK (human_id = NULLIF(current_setting('app.human_id', true), ''));
```

- `name_key` = the name folded (lower case, accents off, `search.Fold`),
  set by the hub, so "Q4 plan" and "q4 plan" are one name. The hub checks
  `q` at 512 UTF-16 units (the column's 1024 leaves room for the count).
- RLS, the shape of `rdb/0255_netvisor_finance.sql` (its header, lines
  22-32, and its policies, lines 135-146): `tenant_scope` (PERMISSIVE) AND a
  **RESTRICTIVE** `owner_scope` on `app.human_id`, which the store sets
  transaction-locally from the authenticated human session only (the
  0255 `inNetvisorOwner` pattern; A2 adds `inViewOwner`). **No
  `operator_scope`** (the 0255 / 0174 shape): the operator scope and the ops
  psql read 0 rows. Another member, an admin, an agent and a statement with
  the tenant alone read and write 0 rows, so every read and write of
  another person's view is `404`. (Developer guide 2.6.4 covers the tenant
  part only.)
- Runtime grants from `spool-hub-roles/runtime-grants.sql` default
  privileges (DML only).
- A human removed from the workspace: their views go with the membership.
  The removal transaction is `removeMemberTx`
  (`api/internal/store/humans_rbac_postgres.go:239`), which `RemoveMember`
  and `BanMember` share. As its **last statement**, after the
  `tenant_memberships` DELETE, it sets
  `app.rls_scope = 'saved_views_member_gone'` transaction-locally and runs
  `DELETE FROM saved_views WHERE tenant_id = $1 AND human_id = $2`; it then
  restores the scope it found (`current_setting('app.rls_scope', true)`,
  read before the set), so a scope the caller set earlier in that shared
  tenant transaction is never changed for what runs after it. That
  scope opens `USING` only (it can delete or read, never write a row for
  another human: `WITH CHECK` keeps the human rule), and the store sets it
  in that one call alone (the 0255 `netvisor_ingest` pattern). A workspace
  delete cascades through the `tenants` foreign key (referential actions are
  not filtered by RLS).
- **Concurrency (the cap and the position)**: a create, a reorder and a
  delete run in one transaction that first takes
  `pg_advisory_xact_lock(hashtextextended('saved_views:' || tenant_id || ':' || human_id, 0))`,
  then counts (the cap) and reads `max(position)` (the end of the list).
  Two writers of one person in one workspace are serialised; two people
  never wait on each other. The Memory store does the same under its
  mutex. A rename or an edit takes the same lock (the name key).

Hub endpoints (session door, a workspace member; a demo visitor reads an
empty list and every write gets the demo door's refusal; agent tokens are
refused `403` in v1, **Q5**):

```
GET    /v1/views                -> {"views":[{view_id,name,q,sort,types,position,updated_at}]}  (own, by position)
POST   /v1/views                {name,q,sort?,types?} -> 201 {view}
PATCH  /v1/views/{view_id}      {name?,q?,sort?,types?} -> 200 {view}
PUT    /v1/views/order          {"view_ids":[...]} (every own id, once) -> 200 {"views":[...]}
DELETE /v1/views/{view_id}      -> 204
```

| refusal | when |
|---|---|
| `400 bad_view_name` | name empty after trim, or over 80 |
| `400 bad_query` | `q` empty, over 512 UTF-16 units or 32 terms, or a parse error of the grammar (the search's own answer and `detail`) |
| `400 bad_sort` | `sort` not `newest` or `relevance` |
| `400 bad_order` | the order is not exactly the caller's ids |
| `404 not_found` | no such view of the caller in this workspace |
| `409 view_name_taken` | `name_key` taken by another of the caller's views |
| `409 views_cap` | the caller already has 100 views in this workspace |

- Store: `store.SavedViewStore` (Memory and Postgres, the same answers; the
  Memory twin enforces the cap, the name key and the order).
- Contract file: `csi-spl-doc/specs/209-wui-views-section/contracts/views-v1.md`,
  written by row A2 with the endpoints above.
- A view's `q` is checked when it is saved; a later grammar change can make
  an old line warn (the search's `warnings`: unknown operators are searched
  as text). Column 2 shows those warnings above the hits, and Edit fixes the
  line.

### 4.7 Live update

- A write sends one frame `views_changed` `{}` (no fields: the store
  re-reads the whole list, at most 100 rows) to **the same person's** other
  sessions in that workspace (another tab, the phone, on any hub process),
  never to anyone else. The store re-reads `GET /v1/views` on the frame and
  on `live.onReconnected`.
- **Across hub processes.** The hub runs up to 2 instances
  (`max_instances = 2` in `csi-spl-cnf/csi-spl/{dev,prd}/tf/030-cloud-run-hub.vars.tfvars`),
  and `flowSockets` (`api/internal/hub/flow.go:216-229`) holds only this
  process's sockets. So the frame goes the way the per-member flow counts
  already go (spec 062): the store **announces** the write on the listen
  channel, and every process pushes to the sockets it holds.
  - Postgres: the statement that stores a create, rename, edit, reorder or
    delete ends with
    `SELECT pg_notify('spool_wui', $1 || '|v:' || $2)` (tenant, human) when
    it changed a row, the `read_marks.go:211` shape on `WUIWakeChannel`
    (`api/internal/store/wui_wake.go:18`); Postgres delivers it on commit.
    The member-removal DELETE of 4.6 sends none (the human has no session
    left in that workspace).
  - Memory: `s.wake.notifyWUI(tenant, "v:"+humanID)`, as
    `read_marks.go:91` does for `f:`.
  - The hub: `wuiWakeWorker` (`api/internal/hub/wui_wake.go:51-62`) gains a
    `v:` case next to `flowMarkWake`'s `f:` case: `viewsWake(key)` cuts the
    prefix and sends `views_changed` to `s.flowSockets(tenant)[human]`. A
    `v:` key is never read as a msg id (a msg id is a uuid, no colon).
  - No waker (a store without `ListenWakes`): the handler pushes on its own
    process, as `read_marks.go:131-136` does when `!s.wuiWaking.Load()`.

### 4.8 The WUI store

`wui/stores/views.ts` (Pinia): `list`, `load()`, `save()`, `rename()`,
`edit()`, `remove()`, `reorder()`, optimistic with rollback, the live frame
and reconnect of 4.7. Loaded on the first open of the Views section or the
first Save as view, never on the home page.

---

## 5. Column 1, tab Tags: the global tags (D4, D8)

- **No second tag store.** The Tags tab mounts spec 196's tag list
  (`SidebarTopicTags.vue` over `stores/topic-tags.ts`, `GET /v1/view/topic-tags`),
  with its order (most used, `newestLast`), its `#name` rows, its `+` / `✓`
  AND toggle and its empty state. The component gets a prop for the link
  base: in Views a row links to `/views/t/<slug>`, in Channels it keeps
  `/tag/<slug>`.
- The counts: today they count topics only (1.2). For the Tags tab to list a
  tag that only an issue, a doc or a calendar entry carries, the listing
  counts every kind the reader may read: `GET /v1/view/topic-tags?kinds=all`
  (row A3; the default answer stays byte-identical for the Channels
  sub-tab). Until A3 lands, the Tags tab lists the topic tags.
- Column 2 for a tag (or an AND of tags) runs the search `tag:a tag:b`
  (section 6): topics, issues, Qto docs and calendar entries, each with its
  icon (owner line 6, **Q4**). The `/tag/<a>,<b>` page in Channels stays as
  it is (topics only, with its selection bar).
- The Tags sub-tab of the Channels section stays until the owner says
  otherwise (**Q2**); both read the one store.

---

## 6. Column 2: mixed objects, and how each one opens (D5)

Column 2 is one list, `ViewHitList.vue`, for a view and for a tag. It reads
the search answer's groups and shows one block per kind, in search-v1's
section order, each row with its kind icon and word (the badges
`SideHitList.vue` already draws), its title, its snippet and its time. Load
more per block uses the section's `next` cursor (search-v1). When spec
197's `GET /v1/view/search/universal` lands, column 2 switches to its flat
list with no change to the stored views.

How each kind opens (owner line 6: "jump to the channels, to the qto docs etc."):

| kind (search section) | icon | click in column 2 | link (197 3.3) |
|---|---|---|---|
| topic, thread | `hash` | opens the topic in **column 3** (`TopicPane`); Views stays | `/channel/<ch>?topic=<task_id>` |
| message (card or reply) | `messages` | opens its topic in column 3 at that message | `/m/<msg_id>` |
| file | `paperclip` | opens the carrying topic in column 3 | `/m/<msg_id>` |
| issue | `issues` | **jumps** to Issues with the issue open | `/issues?issue=<KEY>` |
| Qto doc | `notes` | **jumps** to Qto docs with the doc open | `/workspace/docs?doc=<id>&view=doc` |
| calendar entry | `calendar` | **jumps** to Calendar at that day with the entry open | `/calendar?d=<YYYY-MM-DD>&event=<id>` |
| channel | `hash` | **jumps** to Channels with the channel selected | `/channel/<slug>` |
| person | `user` | **jumps** to People with the person | `/people/<HUM-n>` |
| agent | `bot` | **jumps** to Monitoring, Agents | `/monitoring/agents/<id>@<box>` |
| box | `server` | **jumps** to Monitoring, Boxes | `/monitoring/boxes/<box_id>` |
| contact | `user` | **jumps** to People, the contact | `/people/contact/<id>` |
| note | `notes` | **jumps** to Notes with the note | `/notes?note=<id>` |
| event | `activity` | **jumps** to Monitoring, Events | `/monitoring/events#<id>` |

- A jump is a normal navigation: Back returns to the view with the same row
  selected (the route keeps `/views/v/<id>?hit=<kind>:<id>`).
- A topic in column 3 has the topic pane's **Open in channels view**
  (`openParentSection`, 197 0.2), the jump to Channels.
- Every row has a `⋯` menu with Open (the jump), Copy link and Open in new
  tab, the search panel's row actions (`SearchRowMenu.vue`).
- Rights: the search's own doors decide what is listed (197 3.3, access
  column); a view adds no door and, private in v1, leaks nothing.
- This spec adds no kind to the search; a kind appears in column 2 when the
  search returns it.

---

## 7. Phone, i18n, a11y, empty states

### 7.1 Phone (spec 043, <= 820 px)

- Level 1: the Views section, its tabs Favorites and Tags and the active
  list, full width. Level 2: the hits of the chosen view or tag. Level 3: an
  open topic. A non-topic hit jumps to its own section (its own levels);
  Back returns to level 2 of the view.
- 44 px targets, the `⋯` buttons always shown, the dialog's name field at
  16 px (no zoom on focus), Move up / Move down instead of drag.

### 7.2 i18n (spec 021)

- Every new string is a key in `csi-spl-wui/i18n/locales/en.json` and in
  every other locale file (developer guide 2.7.1, 2.7.2): `sidebar.views`,
  `views.tabs_label`, `views.tab_favorites` ("Favorites"), `views.tab_tags`
  ("Tags"), `views.save_as_view`, `views.name_label`, `views.name_taken`,
  `views.cap_reached`, `views.empty`, `views.empty_action`,
  `views.not_found`, `views.open_in_search`, `views.refresh`, `views.edit`,
  `views.rename`, `views.delete`, `views.delete_confirm`, `views.move_up`,
  `views.move_down`, `views.zero_hits`, `views.saved_status`, and one key per
  refusal of 4.6.
- The language check is Google Cloud Translation:
  `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` on the new and
  changed keys, run again on the final text; its report and its
  `Lang-review: gct <run id>` line land with the row.

### 7.3 a11y

- The tabs: a WAI-ARIA tablist (`role="tablist"`, `aria-label` =
  `views.tabs_label`), spec 196 3.1's pattern, arrow keys between tabs.
- Rows are links with `aria-current="page"` on the selected one; each `⋯`
  button's accessible name names its view.
- The Save dialog: `role="dialog"`, labelled, focus kept inside and returned
  to the button; the result is announced in a `role="status"` region
  (`views.saved_status`).
- Reorder has a keyboard path (4.5); focus ring and typography per developer
  guide 2.7.4.

### 7.4 Empty and error states

| state | shows |
|---|---|
| Favorites, no view yet | `views.empty` ("No views yet. Run a search and choose Save as view.") and a button that opens the search panel (`views.empty_action`) |
| Tags, no tag | spec 196's `topic_tags.empty` |
| a view or tag with no hit | `views.zero_hits`, plus Open in search |
| a deleted or foreign view id | `views.not_found`, a link to `/views` |
| the search refuses (`429`, `400`) | the search panel's notices (`SearchErrorNotice.vue`) |

---

## 8. Agents (CLI and MCP)

Not in v1: a view is a person's UI shortcut; an agent runs the search
itself. The hub refuses agent tokens on `/v1/views` (`403`). **Q5** asks.

---

## 9. Build rows (one small lane each)

| row | lane | what | depends on | files (the lane's own) |
|---|---|---|---|---|
| **R1** | rdb | widen `humans_rail_order_check` with `views` (0268 pattern) | none | `rdb/<NNNN>_human_rail_order_views.sql` |
| **R2** | rdb | `saved_views`, RLS (tenant + human), grants (4.6) | none | `rdb/<NNNN>_saved_views.sql` |
| **A1** | api | `IsRailOrder` admits `views`: `RailTabs` + `views`, the new `legacyRailTabs15` | R1 | `api/internal/auth/handler.go`, its test |
| **A2** | api | `SavedViewStore` (Memory + Postgres), `/v1/views`, refusals, `views_changed` (the `v:<human>` announcement and the `wuiWakeWorker` case of 4.7), member-removal cleanup, `contracts/views-v1.md` | R2 | `api/internal/store/saved_views*.go`, `api/internal/hub/views*.go`, the contract |
| **A3** | api | `GET /v1/view/topic-tags?kinds=all` counts every readable kind; the default answer unchanged | none | `api/internal/hub/topic_tags.go`, `api/internal/store/topic_tags*.go` (spec 196's files, this one change) |
| **W1** | wui | the rail button and the empty section: `RailId`, `RAIL_TABS` (second), `parseRailOrder` insert after Channels, `views` in `RAIL_HUB_PENDING` until A1 is deployed, `SideTab`, `SIDE_TABS`, `tabForPath`, `PANE_VIEWS` + seed, the `bookmark` icon, routes `/views`, `/views/v/[id]`, `/views/t/[slug]`, the tabs shell, i18n keys + GCT | A1 before an order with `views` is saved | `rail-order.ts`, `sidebar-tabs.mjs`, `pane-widths.mjs`, `uiIcons.ts`, `ChannelSidebar.vue`, `pages/views/**`, `SidebarViews.vue`, locales |
| **W2** | wui | Favorites: `stores/views.ts`, the list, rename / edit / delete / reorder, the live frame; Save as view in the search panel, the tag filter bar and the calendar search | A2, W1 | `stores/views.ts`, `SidebarViewsFavorites.vue`, `ViewSaveDialog.vue`, `SearchPanel.vue` (button), `pages/tag/[slug].vue` (button), `CalendarPhoneSearch.vue` (button) |
| **W3** | wui | column 2 `ViewHitList.vue` for a view and a tag, the kinds of section 6 (column 3 or jump), Open in search, Refresh, the `?hit=` back state; the Tags tab with the link-base prop | W1 (W2 for views, A3 for all-kind tags) | `ViewHitList.vue`, `pages/views/**`, `SidebarTopicTags.vue` (the prop) |
| **W4** | wui | phone (7.1): the stack levels, 44 px, Move up / down | W2, W3 | the Views components' phone CSS and stack calls |
| **E1** | e2e | browser tests at 1440 and 390 | W1..W4 | `tests/e2e/views-*.test.mjs` |

Order: R1, R2 and A3 in parallel; then A1, A2; then W1; then W2 and W3;
then W4; E1 last. Each W row lands its own unit tests.

### 9.1 Acceptance tests per row

| row | test | proves | red control |
|---|---|---|---|
| R1 | migration test: an order with `views` is stored; every older order stays valid | the widened CHECK | before R1 the insert fails the CHECK |
| R2 | `store/saved_views_test.go` (Postgres): another human's row and another workspace's row are invisible; a tenant-only statement and the operator scope read 0 rows; the `saved_views_member_gone` scope deletes a member's rows but cannot insert one for another human | RLS on tenant and human (restrictive) | make `owner_scope` PERMISSIVE: the test reads another member's row |
| A1 | `auth` test: `IsRailOrder` with `views` true, an unknown id false | the hub admits the id | revert: false |
| A2 | `hub/views_test.go` (Memory + Postgres): create, rename, edit, reorder, delete; every refusal of 4.6; another person's id `404`; cap `409`; a `q` with `type:` plus `types` is `400 bad_query`; agent token `403`; the frame reaches the same human's second session and no other human's; **two hub servers on one Postgres**: a save through server 1 reaches the same human's socket on server 2, and no other human's socket on either; **two writers at 99 views**: two concurrent POSTs store exactly 100 (one `409 views_cap`) and two concurrent saves get two different positions | the contract and its lock | each refusal red with its check removed; drop the advisory lock: the two-writer test stores 101 or a duplicate position (Postgres, run in a loop of 50); drop the `pg_notify`: the two-server test gets no frame on server 2 |
| A3 | `hub/topic_tags_test.go`: a tag only an issue carries is listed with `kinds=all` and not without; a doc locked to another person is not counted | all-kind counts under the doors | skip the door: the locked doc is counted |
| W1 | unit: the default order has `views` second; a stored order without `views` draws it after `channels`; `viewOf('/views/v/x')` is `views` | the rail and widths | revert the insert: drawn last |
| W2 | unit: the store's optimistic add and its rollback on `409`; e2e: Save as view from `/s deploy`, the row appears and survives a reload | save any search | no button: the test fails |
| W3 | e2e: a view `tag:billing` lists a topic, an issue and a Qto doc, each with its icon; the topic opens in column 3; the doc jumps to `/workspace/docs?doc=` and Back returns to the view | mixed kinds, jumps | a topics-only list fails the issue and doc rows |
| W4 | e2e at 390x844: level 1 -> 2 -> 3 and Back; no control under 44 px | phone | a hover-only `⋯` fails |
| E1 | `views-section.test.mjs`: Views after Channels on the rail, the three columns with their own widths, clicking a view re-runs it (a hit made after the save appears), Open in search opens the panel with the saved line | owner lines 1-9 end to end | each step's assertion red on `origin/master` (no Views section) |

### 9.2 The rows wait on the owner's answers

The rows and tests above are written for the **recommended** answer (A) to
every question of section 10. **No row that a question touches starts
before that question is answered, except R2** (the rule below the table).
On a B answer:

| question | rows and tests that change on B |
|---|---|
| Q1 (Views after Channels in a stored order) | W1: `parseRailOrder` appends `views` (no special insert); W1's unit test and E1's rail step expect it last before Archive |
| Q2 (keep the Channels Tags sub-tab) | a new wui row removes `SidebarTopicTags` from `ChannelSidebar.vue`'s Channels panel and sends `/tag/*` to `/views/t/*`; W3's link-base prop is then not needed |
| Q3 (private views) | a new forward migration after R2 (R2 itself is unchanged) and A2 grow a `shared` flag and a workspace read; the restrictive `owner_scope` admits shared rows on read; a sharing UI row joins W2 |
| Q4 (a tag lists every kind) | W3 lists a tag through `GET /v1/view/topics?tag=` (topics only, spec 196 3.3); A3 is dropped; W3's and E1's mixed-kind steps apply to views only |
| Q5 (no agents) | A2 admits agent tokens with the agent's human scope; a new row adds the CLI verb and MCP tool |
| Q6 (cap 100) | A2's cap constant and its two-writer test use the owner's number |
| Q7 (column 2 for a view) | W3's view part becomes "open the search panel with the view's query"; 4.4's column-2 header, Refresh and `?hit=` back state apply to tags only; E1's "a hit made after the save appears" step runs in the search panel |

**The one rule**: a row starts on the spec's PASS when no open question
changes it; a row that a question changes waits for that answer. **R2 is
the single exception, by construction**: it starts on PASS with the
private-only policy of 4.6, and a Q3 = B answer never edits R2's migration;
it adds a new forward migration (the `shared` flag and the workspace read
policy). So R1, R2 and A1 may start on PASS; A2 waits for Q3, Q5 and Q6.

**Issues**: SPL-8447 is this spec alone, and closes when it lands. Each build
row gets its own issue (epic SPL-23, spec 209) when the dispatch holder
places it.

---

## 10. Open questions for the owner (the dispatch holder makes them a form)

1. **Q1** A person who already reordered the rail: Views right after
   Channels (**A, recommended**: "just after the channels button" for
   everyone), or at the end like every earlier new button (B)?
2. **Q2** The Tags sub-tab in the Channels section: keep it, both read the
   one tag store (**A, recommended**), or remove it now that Views has Tags
   (B)?
3. **Q3** Views private to each person (**A, recommended for v1**), or also
   views shared with the whole workspace (B, a later row)?
4. **Q4** A tag in Views lists every kind it is on (topics, issues, Qto docs,
   calendar entries) (**A, recommended**, owner line 6), or topics only like
   the Channels tag page (B)?
5. **Q5** Views for people only in v1 (**A, recommended**), or agents may
   read and save views through the CLI and MCP too (B)?
6. **Q6** At most 100 views per person per workspace (**A, recommended**),
   or another number (B, give it)?
7. **Q7** Clicking a view lists its hits in column 2 with an Open in search
   button (**A, recommended**: the 3-column section asked for), or clicking
   a view opens the search panel directly (B)?

---

## 11. Review log

- v0.1 (2026-12-18, `c-852`): first draft from the lane brief and the owner's
  follow-ups 7-9 (msg `3c992a07`), `28394d5b04`.
- v0.2 (2026-12-18, `c-852`): folds R7 `c-400` (claude, same vendor) FAIL on
  `28394d5b04` (msg `aa7b0e8f`), 4 W and 6 N:
  - W1: 4.6 now carries the RLS SQL. `owner_scope` is RESTRICTIVE (0255 shape),
    with no operator scope. Member removal runs under the `saved_views_member_gone`
    scope. R2's red control is a PERMISSIVE policy.
  - W2: a per-(tenant, human) advisory lock covers the cap and the position.
    A2 has a two-writer test at 99 views.
  - W3: D7 and 4.4 are tied to Q7. The new 9.2 lists, per question, the rows
    and tests that change on a B answer, and says no row a question touches
    starts before it is answered.
  - W4: the `RailId` citation is `rail-order.ts:16`.
  - N1: 4.7 now uses the existing per-member push (`pushFlowCounts` /
    `flowSockets`, `flow.go:323-331`).
  - N2: W1 uses `RAIL_HUB_PENDING`, and A1 names `legacyRailTabs15`.
  - N3: a `q` with `type:` plus a non-null `types` is refused with `bad_query`.
  - N4: spec 197 gets a stamp line.
  - N5: not changed. The lane brief says `Epic: SPL-23` (its line 4), which
    is what this header says.
  - N6: 9.2 states that SPL-8447 is the spec alone and each build row gets
    its own issue.

- v0.3 (2026-12-18, `c-852`): folds R7 round 2 `c-405` (claude, same vendor)
  FAIL on `dba4cf22f7` (msg `cad2fd3e`), 1 W and 5 N:
  - W1: 4.7 names the cross-process path. The store announces a views write
    as `v:<human>` on `spool_wui`, and each process's `wuiWakeWorker` pushes
    `views_changed` to the sockets it holds (the spec 062 `f:<member>` path).
    The frame carries no fields. A2 adds a test with two hub servers on one
    Postgres, red without the `pg_notify`.
  - N1: the epic is SPL-23. The issue row of SPL-8447 says `epic` and
    `parent` SPL-23; the header cites it.
  - N2: 1.3 states the saved-search grep as measured, with the command.
  - N3: the `legacyRailTabs` citation is `handler.go:1045..1084`, and
    `IsRailOrder` is :1088-1089.
  - N4: 4.6 names `removeMemberTx` (`humans_rbac_postgres.go:239`). The
    views DELETE is its last statement, and it restores the scope it found.
  - N5: 9.2 has one rule. R2 starts on PASS with the private-only policy,
    and a Q3 = B answer adds a forward migration.

<!-- version: 0.3.0 · updated: 2026-12-18 · last-edit: 2026-12-18T16:40:00Z -->
