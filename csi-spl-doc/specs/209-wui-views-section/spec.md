# Spec 209: The Views section (Favorites = saved searches, Tags = global tags)

Status: **Draft v0.11** (2026-12-28; v0.2 folds R7 `c-400` FAIL, v0.3 folds R7 round 2 `c-405` FAIL, v0.4 folds the owner's answers to Q1..Q6, v0.5 his answer to Q7, v0.6 his answer to the Q5 follow-up, section 11, v0.7 adds the default first Favorites view **Unanswered polls** and its `has:poll is:unanswered` search terms, sections 4.9–4.10, SPL-8654, v0.8 folds the owner's answers Q8 = B and Q9 = A, poll `a66ea28f`, msg `fae0b258`, v0.9 adds WUI build row **W5** for the built-in **Unanswered polls** view and wires **E2** to it, SPL-8674, v0.10 makes R3's `has_poll` a trigger-kept column, SPL-8765, v0.11 adds row **C2**, an agent runs a search, SPL-9573). Editor seat `c-852` (claude, doc only;
the owner's go for claude, HUM-10 poll `58e78fe3`, answer `b4396cc1`: agy,
the main vendor for specs, is out until 2026-12-20T03:01Z); v0.7 amendment seat `a-579` (agy, SPL-8654); v0.8 fold seat `a-619` (agy, SPL-8654); v0.9 amendment seat `a-651` (agy, SPL-8674).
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

The owner's answers to the poll `fbe0c307` (section 10), relayed by the
dispatch holder `c-003@sat`:

10. msg `9c26a3f9` (Q1): "well they shoud be draggable as all ofthose except the help , te archive , the docs , the settings and the workspace settings"
11. msg `865b83e7` (Q7, chat): "A + it should be cycle-able the same as the search panel now"
12. msg `3066ebe2` (the form answers to Q2..Q7): "Answer 2: A — Keep it, same tag store Answer 3: A — Private to each person (v1) Answer 4: A — Every kind it is on Answer 5: B — Agents may read and save views too Answer 6: A — 100 Answer 7: B — Opens the search panel directly"

13. msg `8d82f20b` (poll `379855fe`, Q7 again, relayed by `c-002@sat`, msg `1b08422a`): "Answer: A — Column 2 with an Open in search button, and cycle-able like the search panel"

Line 13 supersedes line 12's Q7 = B: **Q7 = A plus cycling**.

2026-12-20 10:10Z (HUM-10, t1 `3d9033fa`, msg `8564b6b6-6db7-4b5a-9ad2-8d44967a1273`):

14. "The first facvorite saved search should be the list of unanswered polls"
15. msg `fae0b258-3fcc-46dd-817c-5e47d40fd808` (poll `a66ea28f`, Q8 and Q9): "Answer 1: B — Built-in view (not stored): always pinned at position 1, cannot be renamed, moved, or deleted, and does not count toward the 100-view cap" / "Answer 2: A — Any non-archived poll to you (DM, @mention, or channel poll) with no later post or poll answer from you in that topic"

### 0.1 What this spec decides (the owner's words mapped)

| # | decision | owner line |
|---|---|---|
| D1 | A new rail button **Views**, its own section (not a sub-tab of Channels) | 1, 2 |
| D2 | Default position: directly after Channels. **Draggable** like every rail item; the only fixed items are Help, Archive, Docs, Settings and Workspace settings (Q1 answered) | 3, 10 |
| D3 | Three columns like Channels: column 1 the list, column 2 the hits of the selection, column 3 the open item | 2, 5 |
| D4 | Column 1 has two tabs: **Favorites** (saved searches, each one called a *view*) and **Tags** (the global tags of spec 196) | 4, 5 |
| D5 | A view and a tag list every object kind they match, each with its icon; opening a non-topic object jumps to its own section with that object selected | 6 |
| D6 | Any search (the `/s` panel, a tag filter, the calendar search) can be saved as a view | 7 |
| D7 | Clicking a view runs its saved query live, under the clicker's own rights. **Q7 = A plus cycling (answered, line 13)**: the hits are listed in column 2, "Open in search" opens the same query in the search panel, and column 2 cycles like the search panel (section 6.1) | 8, 9, 11, 13 |
| D8 | One tag store: the Tags tab reads spec 196's table; nothing new is stored for tags | 4 |
| D9 | Every person's Favorites list starts with one built-in virtual view (not stored), **Unanswered polls**, always pinned at position 1 (cannot be renamed, moved, or deleted; outside the 100-view cap), running `has:poll is:unanswered` live (sections 4.9–4.10) | 14, 15 |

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
- **Draggable** and collapsible like every rail item (drag in the rail, or
  Settings -> Behaviour -> Left panel order with drag and up/down):
  `isRailMovable('views')` is true (`wui/utils/rail-order.ts:189-191`, which
  refuses only Archive). The owner's answer to Q1 (line 10) names the fixed
  items, and this spec changes none of them:
  - **Archive**: the one fixed `RailId`, pinned last (`RAIL_PINNED_LAST`,
    `pinRailOrder`, `isRailMovable`).
  - **Help**, **Docs** (Qto docs, `/workspace/docs`), **Settings** and
    **Workspace settings** (`/tenant-settings`): not `RailId`s at all but the
    fixed links at the foot of the rail (`wui/components/ChannelSidebar.vue`,
    the `sidebar-rail__help`, `sidebar-rail__qto` and
    `sidebar-rail__settings` links), outside `RAIL_TABS` and the stored order.
  Every other rail item stays draggable, Views included.
- **The last pick on the rail wins** (SPL-8766, every section, not only
  Views): a tab picked while an earlier section's page is still loading ends
  that navigation, so the page does not arrive afterwards. Without it, Views
  then Channels in quick succession ended on Views. Code:
  `wui/composables/useSidebarRailNav.ts` (`useLastPick`).
- A stored order from before (no `views`): `parseRailOrder` inserts `views`
  **directly after `channels`** (not at the end) and writes nothing back
  until the person reorders; the person then drags it anywhere. This
  changes the append rule for this one tab, so the owner's "just after the
  channels button by default" (line 3) holds for everyone. The answer to Q1
  (line 10) settles that Views is draggable; it does not name another first
  place, so the spec keeps line 3's.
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

Per owner, per workspace: a view belongs to the person who saved it (or,
saved through an agent token, to that agent's box, Q5 = B, 4.6), in the
workspace it was saved in. Nobody else sees it, an admin included (another
person's view is `404`). A view does not follow the person to another
workspace. Shared (workspace-wide) views are not in v1 (**Q3 = A**, line 12).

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
- At the cap (100 views per owner per workspace, **Q6 = A**, line 12): the button is
  disabled with the tooltip `views.cap_reached`.
- Keyboard: `Ctrl`/`Cmd`+`S` while focus is in the search panel opens the
  same dialog (the browser's save-page default is prevented only there).
- A saved view appears in Favorites at once (the store's optimistic add,
  then the hub's answer; a refusal rolls back and shows the error).

### 4.4 Clicking a view (D7, owner lines 8-9)

This section is the owner's answer to **Q7**: A, plus column 2 cycles like
the search panel (lines 11 and 13; section 6.1).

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

- Each row of a stored view has a `⋯` menu button, always visible (no hover-only control,
  spec 043 FR-006): Rename, Edit search, Move up, Move down, Delete. The built-in
  **Unanswered polls** view (4.9) is pinned at position 1 and cannot be renamed,
  moved, edited, or deleted (no `⋯` menu actions and not draggable).
- Delete asks once (`views.delete_confirm`), then removes the view; the
  route `/views/v/<id>` of a deleted view shows `views.not_found` with a
  link back to `/views`.
- Reorder: drag a stored row (desktop), Move up / Move down (keyboard and phone),
  or `Alt`+`ArrowUp` / `Alt`+`ArrowDown` on a focused stored row. One `PUT` with
  the full new order of stored `view_id`s (the built-in view stays pinned at position 1).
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
    owner_id   text        NOT NULL CHECK (char_length(owner_id) BETWEEN 1 AND 70),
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
    UNIQUE (tenant_id, owner_id, name_key)
);

CREATE INDEX IF NOT EXISTS saved_views_by_owner
    ON saved_views (tenant_id, owner_id, position);

ALTER TABLE saved_views ENABLE ROW LEVEL SECURITY;
ALTER TABLE saved_views FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_scope ON saved_views;
CREATE POLICY tenant_scope ON saved_views
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));

-- RESTRICTIVE: ANDed with tenant_scope, never ORed (a PERMISSIVE owner
-- policy would be ORed with tenant_scope and let every member read every
-- member's views). The 0255 owner_scope shape, on its own setting.
DROP POLICY IF EXISTS owner_scope ON saved_views;
CREATE POLICY owner_scope ON saved_views AS RESTRICTIVE
    USING (owner_id = NULLIF(current_setting('app.view_owner', true), '')
           OR current_setting('app.rls_scope', true) = 'saved_views_member_gone')
    WITH CHECK (owner_id = NULLIF(current_setting('app.view_owner', true), ''));
```

- `name_key` = the name folded (lower case, accents off, `search.Fold`),
  set by the hub, so "Q4 plan" and "q4 plan" are one name. The hub checks
  `q` at 512 UTF-16 units (the column's 1024 leaves room for the count).
- **The owner** (Q5 = B, line 12: agents may read and save views too).
  `owner_id` is the authenticated caller, resolved the way `docsCaller`
  resolves it today (`api/internal/hub/workspace_docs.go:143-175`): a
  person's session gives the human id (`HUM-n`); an agent token
  (`s.bearerAny(r)` with a box other than `WUIBox`, :153) gives
  `box:<box>`, so every agent of one box shares that box's list. Never a
  field of the request. **The owner's answer** (poll `689a1893`, msg
  `99a3574f`): "A — The box's: every agent on that box shares them". An
  agent's views belong to its box, not to a person and not to each agent
  id. A person never reads a box's views and a box
  never reads a person's.
- RLS, the shape of `rdb/0255_netvisor_finance.sql` (its header, lines
  22-32, and its policies, lines 135-146): `tenant_scope` (PERMISSIVE) AND a
  **RESTRICTIVE** `owner_scope` on its own setting `app.view_owner`, which
  the store sets transaction-locally from that resolved caller only (the
  0255 `inNetvisorOwner` pattern; A2 adds `inViewOwner`). Its own setting,
  not `app.human_id`: that one is held to `netvisor_postgres.go` and
  `tax_postgres.go` by `TestNetvisorHumanScopeCallers`
  (`api/internal/store/netvisor_test.go:335-361`), and a box is not a
  human. **No `operator_scope`** (the 0255 / 0174 shape): the operator
  scope and the ops psql read 0 rows. Another member, an admin, another
  box and a statement with the tenant alone read and write 0 rows, so every
  read and write of another owner's view is `404`. (Developer guide 2.6.4
  covers the tenant part only.)
- Runtime grants from `spool-hub-roles/runtime-grants.sql` default
  privileges (DML only).
- A human removed from the workspace: their views go with the membership.
  The removal transaction is `removeMemberTx`
  (`api/internal/store/humans_rbac_postgres.go:239`), which `RemoveMember`
  and `BanMember` share. As its **last statement**, after the
  `tenant_memberships` DELETE, it sets
  `app.rls_scope = 'saved_views_member_gone'` transaction-locally and runs
  `DELETE FROM saved_views WHERE tenant_id = $1 AND owner_id = $2`; it then
  restores the scope it found (`current_setting('app.rls_scope', true)`,
  read before the set), so a scope the caller set earlier in that shared
  tenant transaction is never changed for what runs after it. That
  scope opens `USING` only (it can delete or read, never write a row for
  another owner: `WITH CHECK` keeps the owner rule), and the store sets it
  in that one call alone (the 0255 `netvisor_ingest` pattern). A workspace
  delete cascades through the `tenants` foreign key (referential actions are
  not filtered by RLS). A box's views (`box:<box>`) stay until the
  workspace is deleted; a box whose token is revoked reads nothing, so
  they are unreachable, not exposed.
- **Concurrency (the cap and the position)**: a create, a reorder and a
  delete run in one transaction that first takes
  `pg_advisory_xact_lock(hashtextextended('saved_views:' || tenant_id || ':' || owner_id, 0))`,
  then counts (the cap) and reads `max(position)` (the end of the list).
  Two writers of one person in one workspace are serialised; two people
  never wait on each other. The Memory store does the same under its
  mutex. A rename or an edit takes the same lock (the name key).

Hub endpoints (a workspace member's session, or an agent token of the
workspace, **Q5 = B**, line 12; a demo visitor reads an empty list and every
write gets the demo door's refusal):

```
GET    /v1/views                -> {"views":[{view_id,name,q,sort,types,position,builtin?,updated_at}]}  (own, by position; built-in first for people)
POST   /v1/views                {name,q,sort?,types?} -> 201 {view}
PATCH  /v1/views/{view_id}      {name?,q?,sort?,types?} -> 200 {view}
PUT    /v1/views/order          {"view_ids":[...]} (every own stored id, once) -> 200 {"views":[...]}
DELETE /v1/views/{view_id}      -> 204
```

| refusal | when |
|---|---|
| `400 bad_view_name` | name empty after trim, or over 80 |
| `400 bad_query` | `q` empty, over 512 UTF-16 units or 32 terms, or a parse error of the grammar (the search's own answer and `detail`) |
| `400 bad_sort` | `sort` not `newest` or `relevance` |
| `400 bad_order` | the order is not exactly the caller's stored ids (including if the built-in `view_id` is passed) |
| `404 not_found` | no such view of the caller in this workspace |
| `409 built_in_view` | `PATCH` or `DELETE` called on the built-in **Unanswered polls** `view_id` |
| `409 view_name_taken` | `name_key` taken by another of the caller's views |
| `409 views_cap` | the caller already has 100 stored views in this workspace (the built-in view does not count) |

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
    `SELECT pg_notify('spool_wui', $1 || '|v:' || $2)` (tenant, owner) when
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

### 4.9 Default first view: "Unanswered polls" (D9, owner lines 14–15, Q8 = B)

**Decided Q8 = B** (owner msg `fae0b258-3fcc-46dd-817c-5e47d40fd808`, poll
`a66ea28f`): *"Built-in view (not stored): always pinned at position 1,
cannot be renamed, moved, or deleted, and does not count toward the
100-view cap"*.

- **Built-in virtual view (not stored)**: **Unanswered polls** is not a
  `saved_views` row and requires no seeding or `saved_views_seeded` flag.
  For every authenticated person (`HUM-n`), `GET /v1/views` synthesizes it
  at the front of the returned list (position 1 in Favorites, `position: 0`
  before stored views) with a well-known constant UUID `view_id`
  (`00000000-0000-4000-8000-000000000001`), `q` = `has:poll is:unanswered`,
  `sort` = `newest`, `types` = `null`, and `builtin: true`.
- **Pinned at position 1, immutable**:
  - In the WUI, it is always first in Favorites, not draggable, has no
    Rename / Edit search / Move up / Move down / Delete actions, and
    column 2's header omits the **Edit** button (keeping **Open in search**
    and **Refresh**).
  - In the API, `PATCH /v1/views/{builtin_id}` and
    `DELETE /v1/views/{builtin_id}` refuse with `409 built_in_view`.
    `PUT /v1/views/order` orders only the caller's stored views (passing
    the built-in `view_id` returns `400 bad_order`), and the built-in view
    remains pinned at position 1.
- **Outside the 100-view cap**: it does not count toward the person's 100
  stored views per workspace (a person with 100 stored views sees 101 items
  in `GET /v1/views`).
- **Boxes (`box:<box>`)**: not included by default (owner lines 14–15 ask
  for each person's Favorites and polls "to you"; an agent box starts with
  an empty list unless it saves a view).

### 4.10 Search terms for unanswered polls (`search-v1` extension)

`search-v1` today (`origin/master`) has no poll operator: `has:` accepts
`file` (`attachment`) and `code` (`internal/search/grammar.go:222`), and
`is:` has no `unanswered` value (`:210-220`). To express the owner's
"list of unanswered polls" in the search language the hub runs (without
editing `search-v1.md` or `197` in this spec; row **A4** adds them there),
this spec proposes two composable `TypeMessage`-only enum values:

- **`has:poll`** (`OpHas`, `Applies: []Type{TypeMessage}`): matches
  non-expired messages whose body carries a ```` ```poll ```` form fence.
- **`is:unanswered`** (`OpIs`, `Applies: []Type{TypeMessage}`): matches
  non-expired messages addressed to the authenticated viewer `V` (`HUM-n`)
  that have neither a recorded answer to that poll nor a later post from
  `V` in the same topic.

Together, `has:poll is:unanswered` searches `message` only (both terms
apply only to `TypeMessage`) and matches a message `m` for viewer `V`
when all of the following hold:

1. **It is a poll**: `m.has_poll = true`.
2. **Addressed to `V` (Q9 = A, decided, owner msg `fae0b258-3fcc-46dd-817c-5e47d40fd808`, poll `a66ea28f`)**:
   *"Any non-archived poll to you (DM, `@mention`, or channel poll) with no
   later post or poll answer from you in that topic"* — `m.from_id <> V`,
   and either `m.to_id = V` (DM or direct), `m.body` mentions `@` + `V`, or
   `m` is in a channel topic with `m.to_id IN (V, '', 'ALL-0')`.
3. **Not archived and in retention**: `m.expires_at > now()` and the
   topic is not archived (`archivedScopeSQL` in
   `internal/store/search_postgres.go:218` already excludes archived
   topics unless `in:archive` is in the query).
4. **No answer recorded for `m.msg_id` by `V`**: no non-expired message
   `r` in `(m.tenant_id, m.task_id)` with `r.from_id = V`,
   `r.received_at > m.received_at`, and `r.body` carrying `Poll: ` +
   `m.msg_id` (the `how-to-post.md` section 7 answer or `Chat: wants to
   discuss` marker).
5. **No later post of `V` in that topic**: no non-expired message `r` in
   `(m.tenant_id, m.task_id)` with `r.from_id = V` and
   `r.received_at > m.received_at` (matching the 30-minute pending-polls
   rule: any later reply by `V` in that topic clears it, subsuming rule 4).

**Index and query cost:**

- Row **R3** adds a trigger-kept boolean column on `messages`,
  `has_poll boolean NOT NULL DEFAULT false`. The BEFORE trigger
  `messages_has_poll` (`INSERT OR UPDATE OF body, has_poll`) sets it to
  `left(body, 7) = '```poll' OR strpos(body, E'\n```poll') > 0`, so a direct
  write cannot make it disagree with the body. A second file fills the poll
  rows that are older than the trigger. The partial B-tree index is
  `CREATE INDEX IF NOT EXISTS messages_with_polls ON messages (tenant_id, received_at DESC) WHERE has_poll;`.
- Why not the stored generated column of `rdb/0075_messages_has_files.sql`:
  adding one rewrites `messages` and rebuilds its 25 indexes while every read
  and write waits. Measured on a scratch PostgreSQL 16 with 220,916 synthetic
  rows (prd 2026-12-23: 220,915), 885 MB, 1 CPU: 37.8 s locked, a concurrent
  insert waited 36.8 s (n=1). The trigger-kept column
  on a like copy: file `0420` ran 220-280 ms and the hub's own insert,
  triggers on, waited at most 292 ms; the backfill `0421` ran 3.3-5.3 s under
  row locks and an insert took at most 112 ms (n=3 each; at most 27 ms with
  no migration running).
- Because polls are a small fraction of messages, `has:poll` scans only
  the partial index `messages_with_polls`, and `is:unanswered` probes the
  existing `(tenant_id, task_id, received_at)` index via `NOT EXISTS` only
  for those candidate poll rows—no full-table `body` scan, bounded well
  within the 7 s `statement_timeout`.

**RLS and read door:**

- `has:poll is:unanswered` runs inside `search_postgres.go` under the
  existing tenant RLS (`app.tenant_id` + `WHERE tenant_id`) and the
  viewer read door (DMs only where `V` is a party; channels only where `V`
  has access). A viewer never sees a poll in a DM or private channel they
  cannot read.
- When there is no authenticated viewer id (e.g. a demo visitor),
  `is:unanswered` returns 0 hits.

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
  icon (owner line 6, **Q4 = A**, line 12). The `/tag/<a>,<b>` page in Channels stays as
  it is (topics only, with its selection bar).
- The Tags sub-tab of the Channels section stays until the owner says
  otherwise (**Q2 = A**, line 12); both read the one store.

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

### 6.1 Cycling through the hits, as the search panel does (owner lines 11 and 13, Q7 = A)

The search panel today (`origin/master` `173671e764`):

- The list is `SideHitList.vue` in `mode="search"`
  (`wui/components/SearchSidePanel.vue:57-73`). Its key handler
  (`SideHitList.vue:197-218`) walks the hits with ArrowDown / ArrowUp
  (wrapping), Home and End through `cycleIndex`
  (`wui/utils/side-hit-list.ts:40-52`), emits `active` and `cycle`, and keeps
  the focus in the list. Enter and Shift+O emit `commit`; a double-click or
  the row's Open emit `commit`; a click emits `open`.
- `SearchSidePanel.vue:182-206`: a click (`onOpen`) previews at once; a key
  step (`onCycle`) previews once the walk rests on a hit for
  `CYCLE_REST_MS = 180` ms; `onCommit` opens for real. `preview(row)`
  (`:294-299`) shows the hit on the right, alone, with the list kept
  (`replace` history after the first preview); `commit(row)` (`:318`) opens
  it for real. A phone has no room: a tap shows the hit over the list and
  Back returns to it (`tapOpen`, `:303`).
- Its e2e: `tests/e2e/search-panel.test.mjs` step 8 ("ArrowDown cycles: the
  next hit previews on the right", :126-130) and
  `tests/e2e/search-left.test.mjs` step 3 (:80-84, wrapping).

Column 2 of a view and of a tag does the same, by reusing it, not by a copy:

- `ViewHitList.vue` draws its rows with `SideHitList.vue` in
  `mode="search"` (the same component, the same keys, `cycleIndex`).
- W3 moves the rest-timer and the preview / commit split out of
  `SearchSidePanel.vue` into one composable, `wui/composables/useHitCycle.ts`
  (`onOpen`, `onCycle`, `onCommit`, `CYCLE_REST_MS`, given a `preview(row)`
  and a `commit(row)`), and both panels call it. The search panel's
  behaviour and its e2e stay as they are.
- **Preview** (a click, or Up / Down resting 180 ms) shows the hit in
  **column 3** with column 2 kept, for every kind: a topic, message or file
  in `TopicPane`, an issue, a Qto doc or a calendar entry in the same
  preview the search panel shows on the right for it. The URL keeps the
  selection (`?hit=<key>`, `replace` history after the first preview), so
  Back leaves the view, not each step.
  **As built in W3** (dispatch holder's ruling, msg `db5c5f8b`): the search
  panel shows an issue or a calendar entry as its own page or a dialog, so
  column 3 has a read-only preview of its own for every kind but a topic, a
  message and a file (`ViewHitPreview.vue`): no dialog, no other page in the
  middle.
- **Open for real** (Enter, Shift+O, a double-click or the row's Open) does
  what section 6's table says: a topic stays in column 3, the other kinds
  **jump** to their own section. So the table's "click" column is the
  *open* action; a single click previews, as in the search panel.
- A phone (390 px) has no column 3 beside the list: a tap opens the hit at
  level 3 and Back returns to column 2 with its scroll and chosen hit
  (`tapOpen`'s rule).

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

**Q5 = B** (line 12): agents may read and save views too. An agent token
calls the same `/v1/views` endpoints and owns the views of its box
(`box:<box>`, 4.6; the owner's answer, poll `689a1893`, msg `99a3574f`: "A — The box's: every agent on that box shares them"); it never sees a person's views, and a person never
sees a box's. No `views_changed` frame for a box (it holds no browser
socket). Row C1 adds:

- CLI: `spool view list`, `spool view save --name <n> --q <line> [--sort]
  [--types]`, `spool view run <name|id>` (runs the saved line through the
  search the CLI already calls), `spool view rm <name|id>`.
- MCP: one tool `spool_view` with `op` = list, save, run, delete, the
  same answers as the CLI (the `spool_issue` shape).

**An agent may run a saved search** (row C2). The owner (HUM-10, t1 `aa40e48e`,
msg `bd7ec640-2216-4de6-b63c-6089cda36a66`, 2026-12-25): "Answer: A - Yes, but
the search shows an agent only what it may already read (recommended)".
`GET /v1/view/search` takes the box's token and answers as that box: messages,
topics and files by the doors of its tail and of the file route, nothing of a
topic that touches a box locked to someone else, every other section empty with
a notice. "You" is a person: `is:unanswered` and `assignee:me` are refused for
an agent. The rules: [search-v1](../003-spool-message-bus/contracts/search-v1.md)
section 1.1.

---

## 9. Build rows (one small lane each)

| row | lane | what | depends on | files (the lane's own) |
|---|---|---|---|---|
| **R1** | rdb | widen `humans_rail_order_check` with `views` (0268 pattern) | none | `rdb/<NNNN>_human_rail_order_views.sql` |
| **R2** | rdb | `saved_views`, RLS (tenant + owner), grants (4.6) | none | `rdb/<NNNN>_saved_views.sql` |
| **A1** | api | `IsRailOrder` admits `views`: `RailTabs` + `views`, the new `legacyRailTabs15` | R1 | `api/internal/auth/handler.go`, its test |
| **A2** | api | `SavedViewStore` (Memory + Postgres), `/v1/views`, refusals, `views_changed` (the `v:<human>` announcement and the `wuiWakeWorker` case of 4.7), member-removal cleanup, `contracts/views-v1.md` | R2 | `api/internal/store/saved_views*.go`, `api/internal/hub/views*.go`, the contract |
| **A3** | api | `GET /v1/view/topic-tags?kinds=all` counts every readable kind; the default answer unchanged | none | `api/internal/hub/topic_tags.go`, `api/internal/store/topic_tags*.go` (spec 196's files, this one change) |
| **W1** | wui | the rail button and the empty section: `RailId`, `RAIL_TABS` (second), `parseRailOrder` insert after Channels, `views` in `RAIL_HUB_PENDING` until A1 is deployed, `SideTab`, `SIDE_TABS`, `tabForPath`, `PANE_VIEWS` + seed, the `bookmark` icon, routes `/views`, `/views/v/[id]`, `/views/t/[slug]`, the tabs shell, i18n keys + GCT | A1 before an order with `views` is saved | `rail-order.ts`, `sidebar-tabs.mjs`, `pane-widths.mjs`, `uiIcons.ts`, `ChannelSidebar.vue`, `pages/views/**`, `SidebarViews.vue`, locales |
| **W2** | wui | Favorites: `stores/views.ts`, the list, rename / edit / delete / reorder, the live frame; Save as view in the search panel, the tag filter bar and the calendar search | A2, W1 | `stores/views.ts`, `SidebarViewsFavorites.vue`, `ViewSaveDialog.vue`, `SearchPanel.vue` (button), `pages/tag/[slug].vue` (button), `CalendarPhoneSearch.vue` (button) |
| **W3** | wui | column 2 `ViewHitList.vue` for a view and a tag, the kinds of section 6 (column 3 or jump), the cycling of 6.1 (`SideHitList` in `mode="search"`, `useHitCycle.ts` shared with `SearchSidePanel.vue`), Open in search, Refresh, the `?hit=` back state; the Tags tab with the link-base prop | W1 (W2 for views, A3 for all-kind tags) | `ViewHitList.vue`, `composables/useHitCycle.ts`, `SearchSidePanel.vue` (calls the composable), `pages/views/**`, `SidebarTopicTags.vue` (the prop) |
| **W4** | wui | phone (7.1): the stack levels, 44 px, Move up / down (the built-in **Unanswered polls** row keeps the 44 px tap target with no Move up / down controls) | W2, W3 | the Views components' phone CSS and stack calls |
| **W5** | wui | the built-in **Unanswered polls** view in `stores/views.ts` and `SidebarViewsFavorites.vue`: the virtual `builtin: true` item from `GET /v1/views` (not stored, not a `saved_views` row, and the client never `POST`s it), pinned first with no rename / edit / move / delete controls or drag; the client omits its `view_id` from `PUT /v1/views/order` (including it is `400 bad_order`), never calls `PATCH` or `DELETE` on it (that is `409 built_in_view`), and column 2 header omits **Edit**; its label (`views.builtin_unanswered_polls`) and no-hit empty state (`views.unanswered_polls_empty` instead of `views.zero_hits`, with **Open in search** kept) in `csi-spl-wui/i18n/locales/en.json` and every other locale file (7.2; running `do_spl_lang_review_gct` on the new keys is the builder's job, landing `Lang-review: gct <run id>` with the row); poll hits in column 2 (`ViewHitList.vue`, `SideHitList.vue`) with the `messages` icon (section 6) opening the topic in column 3 (`TopicPane`), Refresh after a reply, and phone 44 px tap target (W4) | A5, W2, W3 | `stores/views.ts`, `SidebarViewsFavorites.vue`, `ViewHitList.vue`, `pages/views/**`, `csi-spl-wui/i18n/locales/*.json`, unit tests |
| **C1** | api | the CLI verbs `spool view ...` and the MCP tool `spool_view` (section 8) | A2 | the spool CLI and MCP server sources in `api/` |
| **C2** | api | an agent token on `GET /v1/view/search`, so `spool view run` and `spool_view` op `run` work for an agent and show only what its box may read (section 8) | C1 | `api/internal/store/search_box.go`, `api/internal/hub/search_agent.go`, `api/internal/hub/search.go` |
| **R3** | rdb | `messages.has_poll` trigger-kept column + `messages_with_polls` partial index, and the backfill of older poll rows (4.10) | none | `rdb/0420_messages_has_poll.sql`, `rdb/0421_messages_has_poll_backfill.sql` |
| **A4** | api | `has:poll` and `is:unanswered` in `internal/search` (`grammar.go`, `values.go`) and `internal/store/search*.go` (Memory + Postgres), with viewer door & RLS (Q9 = A: DM, `@mention`, or channel poll); update `search-v1.md` | R3 | `api/internal/search/*`, `api/internal/store/search*.go`, `search-v1.md` |
| **A5** | api | Built-in virtual first Favorites view **Unanswered polls** (`q = "has:poll is:unanswered"`, pinned at position 1, not stored, not renamable/movable/deletable, outside 100-view cap) on `GET /v1/views`, plus `409 built_in_view` on `PATCH`/`DELETE` and `400 bad_order` in `PUT /v1/views/order` (4.9, Q8 = B) | A2, A4 | `api/internal/store/saved_views*.go`, `api/internal/hub/views*.go`, `contracts/views-v1.md` |
| **E1** | e2e | browser tests at 1440 and 390 | W1..W4 | `tests/e2e/views-*.test.mjs` |
| **E2** | e2e | browser test: a person's Favorites starts with built-in **Unanswered polls** pinned at position 1 (no rename/move/delete controls), clicking it lists an unanswered poll to them (DM, `@mention`, or channel poll), and replying in that topic removes it on Refresh | A5, W2, W3, W5 | `tests/e2e/views-default-unanswered-polls.test.mjs` |

Order: R1, R2, R3 and A3 in parallel; then A1, A2, A4; then A5; then W1; then W2 and W3;
then W4 and W5 in parallel (W5 after A5, W2, W3); E1 (after W1..W4) and E2 (after W5) last. Each W row lands its own unit tests.

A3 note (SPL-8627, the narrowest reading where the spec is silent): `kinds` takes only `all` (anything else is `400 bad_kinds`); `all` adds the issues as `GET /v1/issues` lists them (live, unarchived, every member) and the Qto documents as the search's doc section opens them (`docs.read`, rdb 0256 lock), calendar entries are not counted, and the box owner lock and moderation recount stays on the topic part only.

### 9.1 Acceptance tests per row

| row | test | proves | red control |
|---|---|---|---|
| R1 | migration test: an order with `views` is stored; every older order stays valid | the widened CHECK | before R1 the insert fails the CHECK |
| R2 | `store/saved_views_test.go` (Postgres): another owner's row (a person's for a box, a box's for a person, another person's) and another workspace's row are invisible; a tenant-only statement and the operator scope read 0 rows; the `saved_views_member_gone` scope deletes a member's rows but cannot insert one for another human | RLS on tenant and human (restrictive) | make `owner_scope` PERMISSIVE: the test reads another member's row |
| A1 | `auth` test: `IsRailOrder` with `views` true, an unknown id false | the hub admits the id | revert: false |
| A2 | `hub/views_test.go` (Memory + Postgres): create, rename, edit, reorder, delete; every refusal of 4.6; another person's id `404`; cap `409`; a `q` with `type:` plus `types` is `400 bad_query`; an agent token saves and reads its box's views (`box:<box>`) and gets `404` on a person's view id, and a person gets `404` on a box's; the frame reaches the same human's second session and no other human's; **two hub servers on one Postgres**: a save through server 1 reaches the same human's socket on server 2, and no other human's socket on either; **two writers at 99 views**: two concurrent POSTs store exactly 100 (one `409 views_cap`) and two concurrent saves get two different positions | the contract and its lock | each refusal red with its check removed; resolve an agent token to its human instead of `box:<box>`: the box test reads the person's view; drop the advisory lock: the two-writer test stores 101 or a duplicate position (Postgres, run in a loop of 50); drop the `pg_notify`: the two-server test gets no frame on server 2 |
| C1 | CLI and MCP tests: save, list, run, delete through an agent token; `run` gives the same hits as the search with that line; a person's view id is `not_found` | Q5 = B | point the verb at a person's list: the not_found step fails |
| C2 | `store/search_box_test.go`, `hub/search_agent_test.go` (Memory + Postgres): an agent finds the message, the topic and the file its box may read, by the route and by a saved view, and nothing of a DM between others, a channel it may not tail, a private scope, a locked topic, a file it may not open or another workspace; what it finds is a subset of its tail and of the file route; a lock set between two pages holds; each box has its own rate and cursors | the owner's answer, section 8 | drop any one door (the seat, the pins, the private scope, the lock, the file seat, the token's workspace): the test of that row fails |
| A3 | `hub/topic_tags_test.go`: a tag only an issue carries is listed with `kinds=all` and not without; a doc locked to another person is not counted | all-kind counts under the doors | skip the door: the locked doc is counted |
| W1 | unit: the default order has `views` second; a stored order without `views` draws it after `channels`; `isRailMovable('views')` is true and `isRailMovable('archive')` false; `RAIL_IDS` holds no `help`, `docs`, `settings` or `tenant-settings`; `viewOf('/views/v/x')` is `views` | the rail and widths; Q1 (line 10) | revert the insert: drawn last; pin `views` in `isRailMovable`: the movable assertion fails |
| W2 | unit: the store's optimistic add and its rollback on `409`; e2e: Save as view from `/s deploy`, the row appears and survives a reload | save any search | no button: the test fails |
| W3 | e2e: a view `tag:billing` lists a topic, an issue and a Qto doc, each with its icon; the topic opens in column 3; the doc jumps to `/workspace/docs?doc=` and Back returns to the view. **Cycling** (6.1): focus column 2, ArrowDown previews the next hit in column 3 with column 2 kept, ArrowUp from the first wraps to the last, Enter on the doc jumps; `search-panel.test.mjs` and `search-left.test.mjs` stay green on the shared composable | mixed kinds, jumps, Q7 (line 11) | a topics-only list fails the issue and doc rows; `ViewHitList` with `mode="list"` (no preview on a key): the ArrowDown step fails |
| W4 | e2e at 390x844: level 1 -> 2 -> 3 and Back; no control under 44 px | phone | a hover-only `⋯` fails |
| W5 | unit: `stores/views.ts` keeps the built-in **Unanswered polls** view pinned at position 1, omits it from `reorder()` payloads, and never calls `PATCH`/`DELETE` on its `view_id`; `SidebarViewsFavorites.vue` renders it first without rename/edit/move/delete controls or drag, shows the localized label and empty state; `ViewHitList.vue` renders poll hits with the `messages` icon, opens the topic in column 3, and updates on Refresh | built-in **Unanswered polls** WUI (4.9, 6, 7.2) without triggering `409 built_in_view` | include the built-in `view_id` in the `reorder()` payload or render the `⋯` menu on a `builtin: true` row: the payload or no-controls assertion fails |
| E1 | `views-section.test.mjs`: Views after Channels on the rail, the three columns with their own widths, clicking a view re-runs it (a hit made after the save appears), Open in search opens the panel with the saved line; Views is dragged below Issues and stays there after a reload; ArrowDown in column 2 previews the second hit | owner lines 1-9 end to end | each step's assertion red on `origin/master` (no Views section) |
| R3 | migration test: `messages.has_poll` is `true` for a ```` ```poll ```` body and `false` otherwise; `EXPLAIN` shows `messages_with_polls` index scan | partial index | drop `messages_with_polls` or insert a non-poll: `has_poll` is false |
| A4 | `search` + `store/search_test.go` (Memory + Postgres): `has:poll is:unanswered` returns an unanswered poll to the viewer (DM, `@mention`, or channel poll), excludes polls answered with `Poll: <id>` or a later reply in that topic, excludes archived topics, and never leaks a poll in a DM or private channel the viewer cannot read | 4.10 predicate, index, and RLS/door (Q9 = A) | remove the `NOT EXISTS` reply check: the answered poll reappears; remove the DM/channel door: the foreign DM poll leaks |
| A5 | `hub/views_test.go` (Memory + Postgres): `GET /v1/views` for a person returns built-in **Unanswered polls** first with `q = "has:poll is:unanswered"` even with 0 stored rows; a person with 100 stored views gets 101 items (built-in excluded from the 100-view cap); `PATCH` and `DELETE` on its well-known `view_id` return `409 built_in_view` and `PUT /v1/views/order` rejects it (`400 bad_order`); a box's `GET /v1/views` starts empty | built-in virtual first view (4.9, Q8 = B) | count the built-in view against the 100-view cap or omit the `PATCH`/`DELETE` refusal: the 100-view test or refusal test fails |
| E2 | `views-default-unanswered-polls.test.mjs`: a fresh member opens Views -> Favorites shows built-in **Unanswered polls** pinned first with no rename/move/delete controls; clicking it lists an unanswered poll to them; replying in that topic and clicking Refresh clears it | end-to-end owner lines 14–15 | skip built-in view or offer rename/delete on it: Favorites is empty or mutating controls appear |

R1 note (SPL-8625, narrowest reading): `rdb/0404_human_rail_order_views.sql` admits `views` only in the full sixteen (the fifteen of 0268 plus `views`), never added to an older set, as 0268 did for `expenses`.

Build note R2 (SPL-8626): rdb `0407_saved_views.sql`; its test is `store/saved_views_rls_test.go` at the SQL level (no A2 store yet), named apart so `saved_views_test.go` stays free for A2's store test.

Build note W1 (SPL-8766): A1 was served on dev and prd before W1, so `views` never entered `RAIL_HUB_PENDING` and a dragged Views is saved at once. Saving a view (W2) and the tag list (W3) are not built yet, so two texts say only what is true today: `views.empty` reads "No views yet." (W2 adds "Run a search and choose Save as view." with its button) and the Tags tab shows `views.tags_elsewhere`, which points to Channels -> Tags (W3 replaces it with the list and drops the key). The three routes show `views.landing` until W3 lists the hits. The other keys of 7.2 land with the rows that show them. The three routes are one page file, `pages/views/[[kind]]/[[ref]].vue`, not one file each: every route record sits in the first-load JS, and three put it inside the 0.3 KB margin the pre-push gate keeps under its ceiling. That record also lists every chunk the page imports, so the page holds only the address check and mounts the middle pane, `ViewsPane.vue`, lazily; W3 puts its list there, not in the page.

### 9.2 The rows wait on the owner's answers

The rows and tests above are written for the **recommended** answer (A) to
every question of section 10. **No row that a question touches starts
before that question is answered** (the rule below the table). What each
answer changes:

| question | rows and tests that change on B |
|---|---|
| Q1 (Views after Channels in a stored order) | **answered** (line 10): Views is draggable, the fixed items are Help, Archive, Docs, Settings and Workspace settings; no B change. W1 and E1 carry the drag assertions |
| Q2 (keep the Channels Tags sub-tab) | **answered A** (line 12); no change |
| Q3 (private views) | **answered A** (line 12); no change |
| Q4 (a tag lists every kind) | **answered A** (line 12); no change |
| Q5 (no agents) | **answered B** (line 12), folded: `owner_id` (a person or `box:<box>`), `app.view_owner`, agent tokens on `/v1/views` (4.6, section 8), row C1, the R2 / A2 / C1 tests |
| Q6 (cap 100) | **answered A** (line 12); no change |
| Q7 (column 2 for a view) | **answered A plus cycling** (line 13, superseding line 12's B); as written: 4.4, 6.1, W3, E1 |
| Q8 (default "Unanswered polls" behaviour) | **answered B** (line 15, owner msg `fae0b258`, poll `a66ea28f`): built-in virtual view, not stored, pinned at position 1, cannot be renamed/moved/deleted, outside the 100-view cap (4.9, A5, E2; no `saved_views_seeded` in R3) |
| Q9 (which polls count as unanswered) | **answered A** (line 15, owner msg `fae0b258`, poll `a66ea28f`): any non-archived poll to you (DM, `@mention`, or channel poll) with no later post or poll answer in that topic (4.10, A4) |

**The one rule**: a row starts on the spec's PASS when no open question
changes it; a row that a question changes waits for that answer. Q1..Q9
are all answered, so every row (R1..R3, A1..A5, C1, W1..W4, E1..E2) waits
only on its dependencies.

**Issues**: SPL-8447 is this spec alone, and closes when it lands. SPL-8654 is
this v0.7–v0.8 amendment. Each build row gets its own issue (epic SPL-23, spec
209) when the dispatch holder places it.

---

## 10. Open questions for the owner (the dispatch holder makes them a form)

1. **Q1** A person who already reordered the rail: Views right after
   Channels (**A, recommended**: "just after the channels button" for
   everyone), or at the end like every earlier new button (B)?
   **Answered** (line 10): draggable, like every item except Help, Archive,
   Docs, Settings and Workspace settings (section 2).
2. **Q2** The Tags sub-tab in the Channels section: keep it, both read the
   one tag store (**A, recommended**), or remove it now that Views has Tags
   (B)? **Answered A** (line 12).
3. **Q3** Views private to each person (**A, recommended for v1**), or also
   views shared with the whole workspace (B, a later row)? **Answered A** (line 12).
4. **Q4** A tag in Views lists every kind it is on (topics, issues, Qto docs,
   calendar entries) (**A, recommended**, owner line 6), or topics only like
   the Channels tag page (B)? **Answered A** (line 12).
5. **Q5** Views for people only in v1 (**A, recommended**), or agents may
   read and save views through the CLI and MCP too (B)? **Answered B**
   (line 12): sections 4.6 and 8, row C1.
6. **Q6** At most 100 views per person per workspace (**A, recommended**),
   or another number (B, give it)? **Answered A**, 100 (line 12).
7. **Q7** Clicking a view lists its hits in column 2 with an Open in search
   button (**A, recommended**: the 3-column section asked for), or clicking
   a view opens the search panel directly (B)?
   **Answered A plus cycling** (line 13, poll `379855fe`, superseding the
   form's B of line 12).
8. **Q8** How should the default **Unanswered polls** view at position 1
   behave?
   - **A (recommended)**: Seeded row on first read: you can rename, move,
     or delete it, and it counts toward the 100-view cap.
   - **B**: Built-in view (not stored): always pinned at position 1,
     cannot be renamed, moved, or deleted, and does not count toward the
     100-view cap.
   - **C**: Seeded row on first read, but locked: cannot be deleted or
     renamed, counts toward the 100-view cap.
   **Answered B** (line 15, owner msg `fae0b258-3fcc-46dd-817c-5e47d40fd808`,
   poll `a66ea28f`): *"Answer 1: B — Built-in view (not stored): always
   pinned at position 1, cannot be renamed, moved, or deleted, and does not
   count toward the 100-view cap"*.
9. **Q9** What counts as an unanswered poll in **Unanswered polls**?
   - **A (recommended)**: Any non-archived poll to you (DM, `@mention`, or
     channel poll) with no later post or poll answer from you in that
     topic.
   - **B**: Only polls with an explicit `@mention` or `to=you` (skip
     general channel polls without `@mention`).
   **Answered A** (line 15, owner msg `fae0b258-3fcc-46dd-817c-5e47d40fd808`,
   poll `a66ea28f`): *"Answer 2: A — Any non-archived poll to you (DM,
   @mention, or channel poll) with no later post or poll answer from you in
   that topic"*.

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

- v0.4 (2026-12-18, `c-852`): folds the owner's answers to the poll
  `fbe0c307`, relayed by `c-003@sat` (msgs `e61be3be`, `fbd054a6`,
  `b0cbfb1a`):
  - Q2, Q3, Q4, Q6 = A and Q5 = B (msg `3066ebe2`, line 12). Q5 = B: the
    owner is a person or a box (`owner_id`, `app.view_owner`, the
    `docsCaller` resolution), agent tokens use `/v1/views`, new row C1 (CLI
    and MCP), and the R2, A2 and C1 tests.
  - Q1 (msg `9c26a3f9`): Views is draggable; the fixed items are Help,
    Archive, Docs, Settings and Workspace settings (section 0 line 10, D2,
    section 2, W1 and E1 tests, 9.2, section 10).
  - Q7: **pending the owner**. The chat (msg `865b83e7`, A plus cycling)
    and the form (msg `3066ebe2`, B) disagree, and the holder's form
    `379855fe` asks again. The spec is written for A plus cycling: the new
    6.1 cites the search-panel cycling on `origin/master` and reuses it
    (`SideHitList` in `mode="search"`, a shared `useHitCycle.ts`). 9.2
    says what changes on B. W3 and E1 wait for Q7.
  - Fixes v0.3's last-edit stamp, which read 16:40:00Z for a commit made at
    about 16:18Z.

- v0.5 (2026-12-18, `c-852`): Q7 = A plus cycling (owner msg `8d82f20b`,
  poll `379855fe`, relayed by `c-002@sat` msg `1b08422a`), superseding the
  form's B. D7, 4.4, 6.1, 9.2 and section 10 say answered; W3 and E1 no
  longer wait. The Q5 box-owner reading is marked an assumption pending the
  owner (4.6, section 8).

- v0.6 (2026-12-18, `c-440`): the owner answered the Q5 follow-up (poll
  `689a1893`, msg `99a3574f`, relayed by `c-003@sat` msg `cc1e509d`):
  "A — The box's: every agent on that box shares them". 4.6, section 8 and
  section 10 quote it in place of the assumption.

- v0.7 (2026-12-20, `a-579`, SPL-8654): amends spec 209 for the owner's
  2026-12-20 line (`msg:8564b6b6`, line 14) so every person's Favorites
  list starts with **Unanswered polls** at position 1. Adds sections 4.9
  (default seeded view, Q8) and 4.10 (`has:poll is:unanswered`, index
  `messages_with_polls`, RLS/door, Q9), build rows R3, A4, A5, E2, and
  open questions Q8–Q9.

- v0.8 (2026-12-20, `a-619`, SPL-8654): folds the owner's answers to Q8 (B)
  and Q9 (A) (poll `a66ea28f`, msg `fae0b258-3fcc-46dd-817c-5e47d40fd808`,
  line 15). Section 4.9 now specifies the built-in virtual **Unanswered
  polls** view (not stored, pinned at position 1, immutable, outside the
  100-view cap; drops `saved_views_seeded` and seed-on-first-read); section
  4.10 locks `is:unanswered` to answer A; sections 4.5, 4.6, 9, 9.1, 9.2,
  and 10 are updated to match, with Q1..Q9 all answered.

- v0.9 (2026-12-20, `a-651`, SPL-8674): adds WUI build row **W5** for the
  built-in **Unanswered polls** view (`stores/views.ts`,
  `SidebarViewsFavorites.vue`, `ViewHitList.vue`, i18n keys + GCT, W4 phone
  note, 9.1 unit acceptance test + red control) and wires **E2** to depend on
  **W5**, per the owner's words (HUM-10, t1 `3d9033fa`, msg
  `be565c44-0daf-4182-91de-073d982ef756`, 2026-12-20 12:37Z): *"also make
  sure the ui implementation is included in this one"*.

- v0.10 (2026-12-23, `c-167`, SPL-8765): section 4.10 and row R3 make
  `messages.has_poll` a trigger-kept column instead of a stored generated
  one, whose table rewrite would lock `messages` for about 38 s at prd's row
  count (decided by the dispatch holder `c-002@sat`, msg `73ce3ce2`).

- v0.11 (2026-12-28, `c-120`, SPL-9573): row **C2** and its test row, and
  section 8 with the owner's answer (msg `bd7ec640`): an agent may run a
  saved search, which shows only what its box may already read.

<!-- version: 0.11.0 · updated: 2026-12-28 · last-edit: 2026-12-28T02:44:04Z -->
