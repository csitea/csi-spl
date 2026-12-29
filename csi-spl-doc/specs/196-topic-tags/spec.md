# Spec 196: Topic Tags

Status: **Draft v0.4.1** (2026-12-03; v0.4.1 folds R7 `a-130` FAIL W1-W3, N1-N6, history 7.7). Lane `a-810` (`agy`, doc only) wrote v0.1-v0.3;
v0.4.0 (lane `c002-s196-owner-tag-answers-fold`, SPL-7113) folds the owner's
answers to polls `bdbd5ee3` and `e659ae15` and the earlier D10 poll `df5386bf`
(section 0.4, history 7.6).
v0.1 `9920e6d74`; v0.2 `6374a6992` (folded cross-vendor review findings W1-W4
and N1-N8 from `c-750`, claude FAIL on v0.1, msg `2e7461d8`); v0.3 folds the
owner's answers to form `115fd5b2` (HUM-10, msg
`0644beae-1d7d-429a-a721-29afa2230e30`, 2026-11-25T21:15:32Z — all six
questions Q1-Q6 decided): see sections 0.2, 7.2, and 7.3.
Epic: **SPL-23**. Issue: **SPL-6524**. Class: `feature`. Kind: `specs_and_docs`.
Discussion: `topic:ec5e6237-a8fc-422e-8b30-2b72f61df302` (`t1` `#spool-hub-ui`).
Builds on: [005 spool WUI](../005-spool-wui/spec.md) (the 3-pane shell and
Channels left panel), [003 spool message bus](../003-spool-message-bus/spec.md)
(viewer API and browser WS frames), [025 tenant RBAC](../025-spool-tenant-rbac/spec.md)
(multi-role workspace access), [043 mobile WUI](../043-spool-wui-mobile/spec.md)
(3-level stack, 44 px tap targets, 16 px inputs), [099 topic head](../099-topic-head/spec.md)
(fast topic listing), and [150 topic list priority](../150-topic-list-priority/spec.md)
(per-topic side metadata, `change_stamp`, fused `ViewTopicDoor`, live topic frames).
Used by: [209 Views section](../209-wui-views-section/spec.md): its Tags tab mounts this spec's tag list (no second tag store) and a tag there lists every kind through `tag:`.

Line references were measured on `origin/master` `bfdbd57d5` (none of the
referenced files changed since `d5a2422f4`).
Number **196**: `origin/master` ends at `195-message-revoke`
(`git ls-tree --name-only origin/master csi-spl-doc/specs/ | tail -n 5`);
none of the remote `refs/heads/review/*` branches naming specs or 196+
(`c-210-message-revoke-spec` ends at 195, `c002-channel-workspace-move-spec`
at 169, `c003-csitea-netvisor-monthly-personnel-cost-spec-r3` touches 125)
and no sibling worktree holds a `196-*` folder, so **196** is the next free number.

Paths below: `api/` = `csi-spl-api/src/go/spool-hub-api/`,
`rdb/` = `csi-spl-rdb/src/sql/postgres/spool-hub/`,
`wui/` = `csi-spl-wui/src/`, `tests/` = `csi-spl-wui/tests/`.

---

## 0. The owner's words (HUM-10, t1 `ec5e6237`, 2026-11-25, verbatim)

- 16:48:53Z: "split the current channels left most section in the topics and card msgs lising into 2 tabs - channels and topic-tags , where it will work so that clicking on the topic-tasgs will present listing of topic tags - which will be lited - most used to least used top to bottom or bottom to top according to pre-pend or post-pend settings of a user"
- 16:49:10Z: "a user should be able to set tags on the topics level"
- 16:50:24Z: "thus one should be able to list topics having the same tag from the topic-tags listing , which are not in the same channel"

### 0.1 Owner decisions (form `dece6b4a`, answered 2026-11-25T17:56:15Z, msg `bfaf397e-ddb7-4298-bd22-a76597a44f1f`)

| # | Question | Owner's answer (verbatim) | What it decides here |
|---|---|---|---|
| 1 | Who may set or remove a topic's tags | ~~**B** - only the topic's author and the workspace admins~~ **Superseded** 2026-12-02 by poll `e659ae15` (msg `508bf438`): **A** - any member who can see the topic | Section 2.5: the hub's read door (`canReadTopic`, `404` otherwise) is the only who-check of a tag write; `mayTagTopic` is gone (row T3b) |
| 2 | Where a tag lives | **A** - in one workspace, its channels share one tag list | Section 2.1: `topic_tags` is tenant-scoped (`tenant_id`), unique per workspace; clicking a tag lists matching topics across all visible channels |
| 3 | How a new tag is made | **A** - typed freely on a topic; it appears in the list once used | Section 2.2, 3.2: no separate tag-admin CRUD required; typing a new tag on a topic upserts it and links it; only tags with visible `count > 0` appear in the list |

### 0.2 Owner decisions (form `115fd5b2`, answered 2026-11-25T21:15:32Z, msg `0644beae-1d7d-429a-a721-29afa2230e30`)

| # | Question | Owner's answer (verbatim) | What it decides here |
|---|---|---|---|
| 1 | Tags on direct-message topics too? | **A** — Channel topics only; DMs stay under Direct messages | Sections 2.4, 2.5, 3.2, rows T2/T3: DMs and the shared lobby container task return `409 not_a_topic`; `ViewTopicTags` and tag-filtered `ViewTopics` cover channel topics only |
| 2 | Tag capitalization? | **A** — Always lowercase (`billing`, `release-notes`) | Sections 2.1, 2.3, rows T1/T4: `topic_tags` stores canonical NFC lowercase `slug` only (no separate display-case `name` column); URL matches display |
| 3 | Where are tags edited? | **A** — In the open topic's header, plus "Edit tags" in the topic card menu; cards show tag chips | Section 3.2, rows T5b/T6: `TopicTagsBar.vue` in `TopicPane`/`LiveTopicPane` header, "Edit tags" in the topic card menu (`msg-menu.mjs` + `topic-menu.mjs` `locks.tags`; desktop-only `!touch` is spec decision **D10**, not #3A), read-only clickable tag chips on feed cards (no inline `+` button on cards) (v0.4.0: phone menu too, `df5386bf` B / `bdbd5ee3` #3B, 0.4) |
| 4 | Filter by tags in v1? | **B** — Several tags combined (AND) | Sections 2.4, 2.5, 2.6, 3.1, 3.3, 3.4, 3.5, rows T2-T5b/T7: `GET /v1/view/topics?tag=a,b` (or repeated `&tag=`), max 10 distinct tags with SQL AND check; WUI route `/tag/<slug1>,<slug2>`, sidebar `+`/`✓` toggle (and `Ctrl`/`Cmd`+click), header active-tag filter bar + `+ Filter tag` combobox |
| 5 | Agents (spool CLI and MCP) in v1? | **A** — Web UI only in v1; CLI and MCP in phase 2 | Section 4, rows T1-T7: v1 is WUI-only (no `T8` in v1); schema keeps `text` actor columns ready for Phase 2 CLI/MCP (v0.4.0: CLI/MCP still has no row; the names `T8` and `T9` are now the `tag:` search and member tag management rows, both WUI + hub, section 5) |
| 6 | A topic a human typed in an agent's terminal: who is its author for tagging? | **A** — The human who typed it (`typed_by`) | Sections 1.5, 2.4, 2.5, 3.2, rows T2/T3/T4/T6: `GetEditable` populates `EditableMessage.TypedBy` on Memory and Postgres; hub `tagTopicAuthor(card)` uses `card.TypedBy` when set; WUI `mayEditTopicTags` uses `typedByAuthor(opener).id` (v0.4.0: no who-check reads the author any more, `e659ae15` A, 0.4; `GetEditable.TypedBy` stays) |

### 0.3 Design decisions by this spec

| D | Decision | Why |
|---|---|---|
| D1 | Store tags in two normalized tenant tables (`topic_tags`, `topic_tag_links`) plus `topic_tag_stamps` for exact reconnect deltas, NOT on `topic_heads` or `messages`. | `topic_heads` is written solely by message triggers (`0144_topic_heads.sql`); `topic_priorities` (`0214`) and `topic_pauses` (`0297`) set the precedent for side tables keyed by `(tenant_id, task_id)`. Under `FORCE RLS`, GIN on `text[]` cannot serve `@>` (`0296_calendar_tags.sql:16-18`), whereas B-tree join indexes on `(tenant_id, tag_id, task_id)` work cleanly. |
| D2 | Tag counts and tag listings are computed **through the caller's read door**. A tag used only in private channels the caller cannot see has visible count 0 and is omitted. | Matches `visibleChannels` (`api/internal/hub/view.go:502-505`) and `topicReader` (`view.go:1328-1330`): a non-member must never learn that a private channel or its topics exist. |
| D3 | Canonical Unicode-NFC lowercase `slug` only (`1..40` runes, spaces collapsed to `-`, leading `#` stripped, no separate display `name` column) with atomic add (`POST`) and remove (`DELETE`) endpoints, max 10 tags per topic. | Locked by form `115fd5b2` #2A and `dece6b4a` #3A: eliminates duplicate casing/spacing drift under free-form entry, avoids lost updates when two members edit concurrently, and forbids `,` inside slugs so multi-tag URLs (`/tag/<slug1>,<slug2>`) parse unambiguously. |
| D4 | Split `#sidebar-panel-channels` internally into two tabs (`Channels` and `Topic tags`), keeping the left icon rail unchanged. Clicking a tag opens `/tag/<slug>`; combining tags navigates to `/tag/<slug1>,<slug2>` in the middle pane. | Matches the owner's exact words ("split the current channels left most section ... into 2 tabs - channels and topic-tags") and form `115fd5b2` #4B, while preserving desktop 3-pane widths and spec 043's 3-level mobile stack. |
| D5 | Order the Topic tags list with `displayOrder` (`wui/utils/view-prefs.mjs:94-97`): most-used at top for `newest-first`, most-used at bottom for `newest-last` — DOM order equals reading order. | Matches spec 013 §2 and `unreadFirst` (`wui/utils/unread-first.mjs:26-41`): never CSS `flex-direction: column-reverse`, so keyboard focus and screen readers follow visual order. |
| D6 | Channel topics only (not DM topics, not the shared lobby container task, not archived topics, not issue discussions). | Locked by form `115fd5b2` #1A: DMs stay under Direct messages. |
| D7 | WUI-only in v1; CLI and MCP follow in Phase 2 (section 4). | Locked by form `115fd5b2` #5A: keeps v1 focused without widening the box WS wire or requiring mixed-fleet sidecar capability gating; `created_by`/`added_by text` remain ready for Phase 2. |
| D8 | Multi-tag AND filter in v1: API accepts `?tag=a,b` and/or repeated `?tag=a&tag=b` (max 10 distinct tags, canonical sorted dedupe, SQL `count(*) = $n` with `late = false` in `headWalkSQL` so `topic_tag_links_by_tag` can drive the walk); WUI encodes active tags in `/tag/<slug1>,<slug2>`, keeps the full workspace tag list in the sidebar (row click opens `/tag/<slug>`, `+`/`✓` toggle or `Ctrl`/`Cmd`+click adds/removes in the AND filter), and renders an active-tag bar + `+ Filter tag` combobox in `/tag/[slug]`. On reconnect (`?since=`), `readDelta` returns a full page (`delta: false`) when `len(sq.Tags) > 0` so topics that lost a filtered tag offline drop cleanly. | Locked by form `115fd5b2` #4B. Comma-separated path preserves single route `pages/tag/[slug].vue`, works verbatim with `mobileStaleTopicUrl` (`mobile-stack.mjs:98-106`), costs zero extra API calls on sidebar toggles, and avoids stale cards on tag-filtered reconnect. |
| D9 | Terminal-typed author (`typed_by`): populate `EditableMessage.TypedBy` in both `Postgres.GetEditable` and `Memory.GetEditable` (declared at `store/message_edit.go:63` but unread on `bfdbd57d5`), resolve the tagging author via dedicated `tagTopicAuthor(card)` (`card.TypedBy` when non-empty, else `card.FromID`) in `hub/topic_tags.go` without altering shared `mayChangeTopic` callers, and match via `typedByAuthor(opener).id` (`wui/utils/typed-by.mjs:19-28`) in WUI. | Locked by form `115fd5b2` #6A. Prevents silent authorization failure where `openingCard()` would otherwise read an empty `card.TypedBy`. (v0.4.0: `mayTagTopic` / `tagTopicAuthor` removed by row T3b, `e659ae15` A.) |
| D10 | **Superseded** by the owner (poll `df5386bf` B, msg `d88df9f7`, and `bdbd5ee3` #3 B, msg `1ca8f2d4`): "Edit tags" is in the phone card menu too, its fit checked against `tests/e2e/phone-card-menu.test.mjs`. The v0.3 text: keep the topic card menu's `"Edit tags"` entry desktop-only (`!touch` in `wui/utils/msg-menu.mjs`), while phones edit tags in `TopicTagsBar` inside level 3's open topic header (no separate phone bottom sheet). | Spec design decision (not decided by form `115fd5b2` #3A, which named no platform). Follows spec 182 L3 (`loops`, `msg-menu.mjs:90,155`): the phone card menu bottom sheet is measured to fit whole without scrolling at 360×640 (`tests/e2e/phone-card-menu.test.mjs`), whereas tapping a topic card on a phone opens level 3 with `TopicTagsBar` directly in the topic header. |


### 0.4 Owner decisions (polls `bdbd5ee3`, `e659ae15` and `df5386bf`)

Poll `bdbd5ee3` asked the five questions of the tag UX panel
([tag-ux-panel-2026-12-01.md](tag-ux-panel-2026-12-01.md) v1.1, section 5);
poll `e659ae15` asked again who may tag a topic; poll `df5386bf` asked D10
(section 6 of v0.3). All in t1 `ec5e6237`, by HUM-10; the text is the hub
message, verbatim.

| # | Poll / question | Owner's answer (verbatim) | Msg (UTC) | What it decides here |
|---|---|---|---|---|
| P1 | `bdbd5ee3` #1 Manage tags for admins? | "Everyone should be able to manage tax, not only the admins." (read: tags) | `529cafff-3162-4b9e-a6b0-6d8937d911cf` (2026-12-02T07:23:12Z) | Replaces the panel's recommended admin-only list: **every member** may rename, merge and delete a tag, within what they can read (D11). Row **T9** |
| P2 | `bdbd5ee3` #2 Near-duplicates | **A** — Suggest the existing tag first; "Create" is explicit | `1ca8f2d4-fce9-4e2a-90ad-15f77569be55` (2026-12-02T07:24:20Z) | Section 3.2: the editor's fold + prefix matcher puts an existing tag (and a near-duplicate's existing tag) first, and a new tag is made only by its explicit "Create tag x" row; the hub refuses nothing new. Row T6 |
| P3 | `bdbd5ee3` #3 "Edit tags" on the phone card menu (D10) | **B** — Phone menu too | `1ca8f2d4` (same message) | Confirms poll `df5386bf` B: "Edit tags" is in the phone card menu too; D10 is superseded. Sections 3.2, 3.4, row T6 |
| P4 | `bdbd5ee3` #4 How a tag is written | **B** — #name, as the tag page shows now | `1ca8f2d4` (same message) | A tag reads `#name` as text wherever it is shown (section 3.2 "How a tag is written"); the `/tag/` title keeps `#billing + #q4-plan` (3.3). Row T6 |
| P5 | `bdbd5ee3` #5 Tag search in the universal search | **A** — A tag: operator in /search | `1ca8f2d4` (same message) | Section 3.6: a `tag:` operator in the universal search grammar, with AND / OR / `-`, folded, prefix while typing. Row **T8** |
| P6 | `e659ae15` Who may add or remove a tag on a topic? | **A** — Any member who can see the topic | `508bf438-9683-421e-8247-8c86bd4e0b3c` (2026-12-02T07:24:35Z) | **Supersedes form `dece6b4a` #1B** (0.1 row 1): the hub's read door is the only who-check of a tag write (2.5); the WUI shows the editor to every member who can read the topic. Rows **T3b**, T6, T7 |
| D10 | `df5386bf` "Edit tags" on the phone card menu | **B** — Also in the phone card menu (its fit is checked against phone-card-menu.test.mjs) | `d88df9f7-e6dd-4899-bdb6-48f2a974182c` (2026-11-26T05:11:19Z) | Was not folded into v0.3.x; P3 repeats it. Section 6 has no open question left |

Form `dece6b4a` #1B ("only the topic's author and the workspace admins") is
**superseded by `e659ae15` A**. What stays from #1B and `115fd5b2` #6A: none
of the who-checks; `GetEditable.TypedBy` (row T2, built) stays, it is still
the author shown on the card.

D11 (spec decision, for P1): a member manages a tag **within the topics they
can read**. Rename and merge move the tag's links on every channel topic the
caller can read to the new slug; delete removes the tag from those topics
only. Links on topics the caller cannot read stay as they are, so a private
channel's topics are never changed or revealed by a non-member (D2).
Renaming onto a slug that already exists **is** the merge, and the answer is
the same whether that slug existed or not, so a tag used only in hidden
topics never shows.

Archived topics (pinned for row T9): the change **also applies to the
caller's readable archived topics**, so a renamed or deleted tag does not
come back when a topic is unarchived and the orphan prune (2.2) can drop the
old tag. That is a store-level link change, not a per-topic tag write, so the
`409 topic_archived` of 2.5 (one topic's `POST` / `DELETE`) does not apply.
What is counted and shown follows 2.4, **live only**: the answer's `topics`
and the confirm text's `{n}` are the readable live topics changed, the same
number the Tags list shows; `archived` in the answer counts the readable
archived ones also changed. `404 not_found` when the slug has no link on any
readable topic, live or archived (an archived-only tag is not in the Tags
list, so the WUI never offers it; the API still manages it). `topic_tags`
frames go only for live topics (`fanoutTopic`); archived topics get their
`topic_tag_stamps` row upserted and no frame.

---

## 1. What exists today (measured on `origin/master` `bfdbd57d5`)

### 1.1 Re-check: no topic tags exist today

Running `git grep -iE 'topic_tags?|topicTags?|hashtag' origin/master -- csi-spl-wui/src csi-spl-rdb csi-spl-api csi-spl-doc/specs` returns only:

- Marketing caption hashtags (`api/internal/marketing/meta_publish.go`, `wui/utils/marketing-handover.mjs`, `csi-spl-doc/specs/090-marketing-automation/spec.md`).
- One hub test struct field named `topicTag` (`api/internal/hub/thread_channel_test.go`, which tests channel routing, not tags).

Nothing stores, serves, or renders tags on topics. Separate domain tag/label features exist for calendar events (`rdb/0296_calendar_tags.sql`, `calendar_tags` + `calendar_events.tag_ids`) and issues (`api/internal/hub/issues.go:1200-1232`, `issue_labels` + `issue_label` WS frame), which provide tested conventions for validation and broadcast.

### 1.2 The left section (`ChannelSidebar.vue` and its parents)

- **Shell parent**: `wui/layouts/default.vue:29-103` renders `.spool-shell` containing `<ChannelSidebar>` (`:49`), `<PaneDivider pane="sidebar">` (`:54-62`), `<main class="spool-main"><slot />...</main>` (`:64-83`), `<PaneDivider pane="topic">` (`:85-93`), and the single right topic pane (`<LiveTopicPane>` / `<TopicPane>` / `<OperatorPane>`, `:99-102`).
- **Sidebar structure**: `wui/components/ChannelSidebar.vue` (1645 lines) splits `<nav class="sidebar">` into:
  - `.sidebar-rail` (`:11-162`): the vertical icon strip (`dm`, `channels`, `issues`, `flow`, etc., defined in `wui/utils/rail-order.ts` and `wui/utils/sidebar-tabs.mjs:7-50`).
  - `.sidebar-body` (`:166-635`): the open rail tab's list panel (mounted lazily per tab via `tabsBuilt`, `:755-756,781`; unmounted on `railOnly` pages, `:166`).
- **The Channels panel**: `#sidebar-panel-channels` (`ChannelSidebar.vue:277-468`, `role="tabpanel"`):
  - Activated when `panelTab === 'channels'`; `tabForPath` (`wui/utils/sidebar-tabs.mjs:70-76`) maps `/`, `/channel`, `/channel/*`, `/t`, and `/t/*` to `'channels'` (and has no `/tag/` rule today).
  - Header `.sidebar-head` (`ChannelSidebar.vue:292-311`): `<MobileBack top />`, `<h2 class="sidebar-help">` (`sidebar.channels`), and the `+` create-channel button (`v-if="canCreate"`, `:300-310`).
  - List `.sidebar-scroll` (`:312-377`): renders `channelRows` (`:993-997`: `unreadOrder.order(pinRows(shownChannels, channelOrder))`), each row linking to `/channel/<channel_id>` (`:339`) with unread badges, drag reorder (`useSidebarRowDrag`, `:1000`), topic-move drop targets (`:319-323`), keyboard nav (`useSidebarRowKeys.ts:59-87`), and `<SidebarRowMenu>`.
  - There are **no** inner sub-tabs in `#sidebar-panel-channels` today. An existing precedent for an in-panel 2-button switcher sits in `#sidebar-panel-people` (`.people-tools` / `.people-filter`, `ChannelSidebar.vue:525-529`).

### 1.3 How a topic is stored and listed

- **Database (`csi-spl-rdb`)**:
  - Messages live in `messages` (`rdb/0001_hub_core.sql:57`), with `is_parent` (`0034`), `edited_at`/`edited_by` (`0026`), `archived_at`/`archived_by` (`0065`).
  - Fast topic list indexes live in `topic_heads` and `topic_head_parts` (`rdb/0144_topic_heads.sql`), maintained strictly by triggers on `messages`.
  - Per-topic metadata lives in side tables keyed by `(tenant_id, task_id)` with fail-closed RLS (`tenant_scope` + `operator_scope`) and `change_stamp` constraint triggers (`rdb/0103_tenant_change_stamps.sql`): `topic_priorities` (`rdb/0214_topic_priorities.sql:27-52`), `topic_pauses` (`rdb/0297_topic_pauses.sql`), and `topic_loops` (`rdb/0301_topic_loops.sql`).
  - Highest migration on `origin/master` `bfdbd57d5` is `rdb/0325_vendor_logins_manage.sql`; `refs/rdb-claims/0326` is claimed on origin.
- **Hub store (`api/internal/store/`)**:
  - `TopicQuery` and `TopicRow` live in `store/view.go:35-84` (`TopicRow` carries `Priority` and `Pause`, read inline with no extra round trip).
  - `Postgres.ViewTopics` (`store/view_postgres.go:132-143`) serves from `topic_heads` when enabled (`viewTopicsHeads`, `store/view_topics_head.go:162-168`), else walks `messages` (`viewTopicsSQL`, `view_postgres.go:225-235`). Both end in `summary()` (`view_postgres.go:388-408`), which reads `topic_priorities` via a PK scalar subquery and `topic_pauses` via `LEFT JOIN`.
  - Visibility is enforced in SQL by `readerDoor` (`view_postgres.go:315-326`) / `headDoor` (`view_topics_head.go:338-355`): public channels (`PublicChannels`), channels the reader belongs to (`ReaderChannels`), or DMs the reader is an end of. Archived topics are excluded (`archivedTopicHideSQL` / `headArchived`, `view_topics_head.go:325-333`), as are issue discussions (`NoIssues`, `view_postgres.go:335-337`).
  - Single-topic reads fuse the read door, priority, and pause into one batch via `ViewTopicDoor` / `topicAccessRead` (`store/channels_postgres.go:717-786`), keeping `TestRoundTripsPerRequest` (`api/internal/hub/roundtrips_perf_test.go:30`) green.
  - Reconnect delta reads `ViewChanges` (`store/view_changes_postgres.go:28-50`: kinds `new`, `edit`, `kind`, `move`, `archive`, `react`, `priority`).
  - Every tenant table is enforced by `TestRLSCoversEveryTenantTable` (`store/rls_test.go:103-133`), `change_stamp_test.go:25`, and `api/internal/channelmove/catalogue.go:64` (`catalogue_test.go`).
- **Hub API (`api/internal/hub/`)**:
  - `GET /v1/view/topics` (`view.go:54`, `handleViewTopics` `:631-679`, `listTopics` `:739-800`) and `GET /v1/view/topics/{task_id}` (`:55`, `topicPage` `:1249-1284`) run behind `stampedView` (`view.go:134-136`, `stampGate` in `view_stamp.go:64-108`).
  - Topic metadata mutations follow `topic_priority.go` (`routeTopicPriority` `:37-40`, `handleTopicPriority` `:52-88`), using `fanoutTopic` (`topic_archive.go:379-400`) to broadcast to open browser sockets whose `wuiConn.wants` (`wui.go:522-564`) permits reading that channel/topic.
- **WUI store and views (`csi-spl-wui/src/`)**:
  - `wui/stores/channel.ts` holds channels (`channels`, `ordered`, `:84,114`), active channel feed messages (`messages`, `newestFirst`, `:89,127`), pagination cursor (`olderCursor`, `:122`), per-topic totals/priorities (`totals`, `priorityFor`, `:124,771`), and live socket subscriptions (`followSteps`, `:142-185`).
  - `wui/utils/spool-client.mjs` wraps REST reads and keeps an in-memory cache + listener pattern for topic metadata (`topicPriorities`, `:735-777`).
  - `wui/pages/channel/[name].vue` renders `<FeedHeader>` + `<MessageFeed>` (`:3-4`). `MessageFeed.vue` feeds `<LiveFeed>` (`:23-57`), which renders `<MessageCard>` rows (`MessageCard.vue:107-186` displays `KindBadge`, `topic-priority-badge`, `topic-pinned-new`, `msg-responsible`).
  - Open topics render in `wui/components/TopicPane.vue` (`:30-33`) and `wui/components/LiveTopicPane.vue` (`:30-33`), whose `.topic-head__row2` hosts `<LazyTopicPriorityChooser>` and `<LazyCardClipControl>`.
  - Browser WS frames arrive in `wui/utils/live-ws.mjs:513-587` (`FRAMES.topicPriority` -> `onTopic`, `:557-566`) and fan out through `wui/composables/useLive.ts` (`onTopic`, `:53,125-127,236`).

### 1.4 The newest-first / newest-last setting

- Stored on the account as `humans.message_order` (rdb `0070`), served as session claim `message_order` with values `'newest-first'` (prepend / top, default) and `'newest-last'` (postpend / bottom): `wui/utils/view-prefs.mjs:34,47,56-58`.
- Read in components via `useViewPrefs()` (`wui/composables/useViewPrefs.ts:15-20`), which exposes `messageOrder` and `newestLast = computed(() => messageOrder.value === 'newest-last')`.
- Feeds and lists order rows through:
  - `displayOrder(rows, order)` (`wui/utils/view-prefs.mjs:94-97`), which reverses a newest-first array when `order === 'newest-last'` so DOM order matches reading order;
  - `useUnreadOrder()` (`wui/composables/useUnreadOrder.ts:11-18`) -> `unreadFirst(rows, unreadOf, { atEnd: newestLast })` (`wui/utils/unread-first.mjs:26-41`), which places highest-unread items at the edge where new messages land.

### 1.5 The workspace admin and topic author role check

- **Hub (authoritative)**:
  - `mayChangeTopic` (`api/internal/hub/topic_archive.go:188-194`) returns `true` iff:
    1. `from != "" && from == author` (caller's `editorID` v:1 id equals the opening card's author, loaded via `openingCard` in `api/internal/hub/topic_priority.go:161-172`), **OR**
    2. `a.TenantOwner || a.Has(rbac.Admin)`, where `a` comes from `s.access(ctx, hum, tenant)` (`api/internal/hub/rbac.go:45-59`). In `api/internal/rbac/rbac.go:280`, `BizOwner` sets `TenantOwner: true`, and `a.Has(rbac.Admin)` (`rbac.go:360-367`) checks the member's full multi-role set `a.Roles` (rdb `0201`).
  - **Gap for terminal-typed topics (`typed_by`, form `115fd5b2` #6A)**: `store.EditableMessage` already declares `TypedBy string` (`api/internal/store/message_edit.go:63`), **but** on `bfdbd57d5` neither `Postgres.GetEditable` (`store/message_edit_postgres.go:30-44`) nor `Memory.GetEditable` (`store/message_edit.go:127-133`) populates it. `T2` must select/copy `TypedBy` in both implementations so `openingCard()` returns the verified `typed_by` human author for `mayTagTopic`. (v0.4.0: `mayTagTopic` is removed by row T3b, `e659ae15` A; `TypedBy` stays as the card's shown author.)
- **WUI (UI convenience only)**:
  - `mayChangeTopic` (`wui/utils/topic-archive.mjs:20,58-64`) checks `msg.from === viewerId` or `me.tenantOwner === true || TOPIC_ADMIN_ROLES.includes(String(me.role || ''))` (`['biz_owner', 'admin']`).
  - `typedByAuthor(msg)` (`wui/utils/typed-by.mjs:19-28`) already resolves a terminal-typed line (`from=<agent>, typed_by=HUM-<n>`) to `{ id: 'HUM-<n>', ... }`, and `isViewersOwn(msg, selfId)` (`:60-66`) already compares both `from` and `typed_by`.
  - **Subtle gap**: `topic-archive.mjs:63` checks only primary `me.role`, omitting secondary roles in `me.roles` (`wui/utils/access.mjs:41`, populated by `GET /v1/view/me` at `api/internal/hub/rbac.go:207`). A member whose primary role is `developer` with secondary role `admin` passes the hub's `a.Has(rbac.Admin)` but would be hidden by `topic-archive.mjs:63`. Topic tags MUST check both `me.role` and `me.roles` AND resolve the author via `typedByAuthor`. **Superseded in v0.4.0** (`e659ae15` A): the tag editor asks neither the role nor the author (section 3.2); the gap stays relevant to `mayChangeTopic`'s other callers only.

### 1.6 The gap

| G | Missing |
|---|---|
| G1 | Persistence: workspace-scoped `topic_tags` table (canonical NFC lowercase `slug` only, per #2A), `topic_tag_links` join table, `topic_tag_stamps` delta table, fail-closed RLS policies, `change_stamp` triggers, `DeleteTopic` / `MergeTopic` cleanup, and spec 169 `channelmove` catalogue + slug-remap handling. |
| G2 | Hub store & API: NFC lowercase tag validation, concurrency locking on cap & orphan prune, `GetEditable` populating `EditableMessage.TypedBy` (#6A), `GET /v1/view/topic-tags` (visibility-filtered channel-topic counts, #1A), `GET /v1/view/topics?tag=<slug>[,<slug2>...]` (multi-tag AND across visible channels, max 10 tags, #4B), `Tags` on `viewTopic` and `topicBody` with 0 extra round trips, `POST /v1/topics/{task_id}/tags` and `DELETE /v1/topics/{task_id}/tags/{slug}` gated by the read door only (any member who can see the topic, `e659ae15` A; row T3b removes the built `mayTagTopic`), member tag management (rename, merge, delete; P1, row T9), a `tag:` search operator (P5, row T8), dedicated CORS preflight, `topic_tags` WS frame, `ViewChanges` delta branch, and `readDelta` full-page fallback when `len(sq.Tags) > 0`. |
| G3 | WUI left section: 2-tab switcher (`Channels` \| `Topic tags`) inside `#sidebar-panel-channels`, `SidebarTopicTags.vue` ordered by use following `useViewPrefs().newestLast` with row click (`/tag/<slug>`) plus `+`/`✓` AND-filter toggle (#4B), keyboard nav, live count updates, and its 19-locale translations (`do_spl_lang_review_gct`). |
| G4 | WUI cross-channel multi-tag AND view: `/tag/[slug]` route (`pages/tag/[slug].vue`) supporting single (`/tag/<slug>`) and comma-separated AND combinations (`/tag/<slug1>,<slug2>`, #4B), active-tag filter bar with removable chips + `+ Filter tag` combobox, cross-channel topic cards showing each topic's source channel pill, and mobile 3-level stack wiring in `sidebar-tabs.mjs` and `section-strip.mjs`. |
| G5 | WUI topic tag editor & chips: read-only clickable tag chips on level-1 `MessageCard.vue` (no inline `+` button on feed cards, #3A), lazy `TopicTagsBar.vue` in `TopicPane.vue` and `LiveTopicPane.vue` with free-text + autocomplete editor open to every member who can read the topic (`e659ae15` A), existing tag first and an explicit "Create" (P2), tags written `#name` (P4), "Edit tags" in the topic card menu on desktop and phone (#3A; P3 / `df5386bf` B, `msg-menu.mjs` + `topic-menu.mjs` `locks.tags`, keeping `phone-card-menu.test.mjs` green), and its 19-locale translations (`do_spl_lang_review_gct`). |
| G6 | User help & keyboard-shortcuts docs: `wui/public/help-md/message-levels-and-topics.md`, `wui/public/help-md/user-settings.md`, `wui/public/help-md/keyboard-shortcuts.md`, `wui/public/help-md/global-search.md` (v0.4.0, the `tag:` operator), and `csi-spl-doc/doc/help/keyboard-shortcuts.md`. |

---

## 2. Store and API

### 2.1 Forward-only migration (`csi-spl-rdb`)

Build lane T1 claims the next free migration number before creating the file:

```bash
cd csi-spl-orc && DRY_RUN=0 ./run -a do_rdb_migration_next
```

(Head on `origin/master` `bfdbd57d5` is `0325_vendor_logins_manage.sql`; `refs/rdb-claims/0326` is claimed.)

The migration `rdb/<NNNN>_topic_tags.sql` is forward-only, additive, and idempotent (`IF NOT EXISTS`, `DROP POLICY IF EXISTS`, `DROP TRIGGER IF EXISTS`, `SET LOCAL lock_timeout = '5s'`). Runtime DML grants for `spool_hub_rt` come from `spool-hub-roles/runtime-grants.sql` default privileges (same as `0214_topic_priorities.sql:24` and `0296_calendar_tags.sql:22-23`). Because form `115fd5b2` #2A locked tags to always-lowercase canonical slugs, `topic_tags` stores `slug` only (no redundant `name` column).

```sql
SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS topic_tags (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    tag_id     uuid        NOT NULL,
    slug       text        NOT NULL CHECK (char_length(slug) BETWEEN 1 AND 40),
    created_by text        NOT NULL CHECK (char_length(created_by) BETWEEN 1 AND 64),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, tag_id),
    UNIQUE (tenant_id, slug)
);

CREATE TABLE IF NOT EXISTS topic_tag_links (
    tenant_id text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    task_id   uuid        NOT NULL,
    tag_id    uuid        NOT NULL,
    added_by  text        NOT NULL CHECK (char_length(added_by) BETWEEN 1 AND 64),
    added_at  timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, task_id, tag_id),
    FOREIGN KEY (tenant_id, tag_id) REFERENCES topic_tags (tenant_id, tag_id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS topic_tag_links_by_tag
    ON topic_tag_links (tenant_id, tag_id, task_id);

CREATE TABLE IF NOT EXISTS topic_tag_stamps (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    task_id    uuid        NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, task_id)
);
```

- **Why `topic_tag_stamps`**: `topic_tag_links` hard-deletes rows on tag removal; keeping one tiny `(tenant_id, task_id, updated_at)` row upserted on every add and remove lets `ViewChanges` (`store/view_changes_postgres.go:28-50`) catch both tag additions and tag removals in `?since=` deltas without extra query parameters (identical shape to `topic_priorities` at `view_changes_postgres.go:43-46`), and also serves as the per-topic lock row for concurrent writes (section 2.3).
- **UUID minting**: `tag_id` is minted by `api/internal/uid` (developer guide 2.2.4), never `gen_random_uuid()`, so Memory and Postgres stores behave identically.

### 2.2 Row-Level Security, `change_stamp`, `channelmove`, and topic lifecycle

- **Fail-closed RLS** on all three tables (`topic_tags`, `topic_tag_links`, `topic_tag_stamps`), matching `0214_topic_priorities.sql:39-48`:
  - `ALTER TABLE <t> ENABLE ROW LEVEL SECURITY;`
  - `ALTER TABLE <t> FORCE ROW LEVEL SECURITY;`
  - `CREATE POLICY tenant_scope ON <t> USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), '')) WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));`
  - `CREATE POLICY operator_scope ON <t> USING (current_setting('app.rls_scope', true) = 'operator') WITH CHECK (current_setting('app.rls_scope', true) = 'operator');`
  - `TestRLSCoversEveryTenantTable` (`api/internal/store/rls_test.go:103-133`) discovers every `tenant_id` table automatically via `pg_class`/`pg_attribute` and enforces `ENABLE + FORCE`; adding the three tables to `rlsTables` (`rls_test.go:68-99`) is optional for that check and also covers them under `TestRLSControl` (`:169-178`).
- **`change_stamp` triggers** on `topic_tags` and `topic_tag_links` (`AFTER INSERT OR UPDATE OR DELETE ... DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION tenant_change_bump()`), registered in `api/internal/store/change_stamp_test.go:25`, so `stampGate` (`hub/view_stamp.go:64-108`) invalidates conditional `304` ETags on every tag mutation.
- **Cross-workspace channel move / copy (`api/internal/channelmove/catalogue.go`)**:
  - `Moved` (`catalogue.go:15-16`) inserts `<SRC>` rows verbatim under `<DST>` and therefore **cannot** carry `topic_tag_links`: its FK `(tenant_id, tag_id) -> topic_tags` would fail when `<DST>` lacks that `tag_id`, or collide on `UNIQUE (tenant_id, slug)` when `<DST>` holds the same slug under a different `tag_id`.
  - Following the `calendar_tags` (`catalogue.go:196`, spec 097 11.9) and `issue_labels` (`:195`) precedent:
    - `topic_tags` is class **`NotChannel`**: workspace-scoped tag vocabulary; not copied wholesale.
    - `topic_tag_links` is class **`Rewritten`** (with `Refs: task_id = ANY(@tasks)`), carried by a dedicated slug-remap step during channel move/copy: for every `(task_id, slug, created_by, added_by, added_at)` of `@tasks` in `<SRC>`, upsert `(dst_tenant, slug)` into `<DST>.topic_tags` (reusing `<DST>`'s existing `tag_id` on slug match, minting a new `tag_id` via `internal/uid` otherwise), insert `(dst_tenant, task_id, dst_tag_id, added_by, added_at)` into `<DST>.topic_tag_links` (`ON CONFLICT DO NOTHING`), delete `<SRC>.topic_tag_links` for `task_id = ANY(@tasks)` (on move, not copy), and prune any now-orphaned `<SRC>.topic_tags`.
    - `topic_tag_stamps` is class **`Moved`** (`Set: task_id = ANY(@tasks)`, no FK to `topic_tags`, matching `topic_priorities` at `catalogue.go:92`).
- **Topic lifecycle**:
  - **Move topic between channels within the same workspace**: `task_id` does not change; links stay intact automatically.
  - **Delete topic** (`api/internal/store/topic_archive_postgres.go:160-182`, `DeleteTopic`): inside `DeleteTopic`'s transaction, delete `topic_tag_links` and `topic_tag_stamps` for `set.TaskIDs`, then prune orphan `topic_tags` rows with no remaining links (using the lock rule in 2.3).
  - **Merge topics** (`api/internal/store/topic_merge_postgres.go:29`, `MergeTopic`): inside `MergeTopic`'s transaction, after `topicTx` locks the source card, lock target B's `topic_tag_stamps` row `FOR UPDATE`. **Deterministic cap rule when `len(tags(B) ∪ tags(A)) > 10`**:
    1. Target topic **B keeps all of its existing tags** (never dropped).
    2. Remaining slots (`max(0, 10 - len(tags(B)))`) are filled from source topic **A's** tags not already on B, ordered by `(added_at ASC, slug ASC)` (earliest-added first, deterministic tie-break by slug). Any overflow tags from A are dropped.
    3. Delete A's rows from `topic_tag_links` and `topic_tag_stamps`, upsert B's `topic_tag_stamps`, and prune any orphaned `topic_tags`.
  - **Promote message** (`api/internal/store/topic_promote_postgres.go:25`, `PromoteMessage`): promoting a reply mints a new `task_id`; **the new topic starts untagged**, and the source topic keeps its tags.
  - **Move single message** (`MoveMessage` of a reply or opener between topics): tags belong to each topic's `task_id`; moving an individual message into another topic does not transfer tags.
  - **Archive / unarchive**: links remain stored while archived (so unarchiving restores the topic's tags), while archived topics are excluded from tag counts and `/v1/view/topics?tag=` (same rule as `archivedTopicHideSQL`).
  - **Orphan pruning**: on `DELETE /v1/topics/{task_id}/tags/{slug}`, if no `topic_tag_links` row remains for `(tenant_id, tag_id)` across the workspace, delete the unused `topic_tags` row under the lock in 2.3 so typos never accumulate.

### 2.3 Normalisation, limits, and concurrency locks

One shared pure function `store.NormalizeTopicTag(raw string) (slug string, err error)` used by every store write and query parameter:

| Rule | Specification |
|---|---|
| Unicode normalization (NFC) | Apply Unicode **NFC** (`golang.org/x/text/unicode/norm.NFC.String`; `String.prototype.normalize('NFC')` in WUI preview) before lowercasing, then lowercase (`strings.ToLower`), then apply NFC again so decomposed forms (e.g. `e` + U+0301) match composed `é`. |
| Leading/trailing whitespace & `#` | Trim (`strings.TrimSpace`), strip all leading `#` (`strings.TrimLeft(s, "#")`), re-trim so `#billing` and `billing` normalize to `billing`. |
| Case | Always folded to lowercase (`strings.ToLower`, Unicode-aware; locked by form `115fd5b2` #2A, no separate display-case column). Unit tests MUST explicitly cover decomposed `e\u0301` == `é`, Hebrew, Cyrillic, and Turkish `İ` / `ı`. Go's `strings.ToLower` applies no Turkish special casing: `strings.ToLower("İ")` == `"i"` (plain U+0069, no U+0307) and `strings.ToLower("ı")` == `"ı"` (printed with `%q`, go1.26.10). The hub test is the reference: `api/internal/store/topic_tags_test.go` (`"\u0130stanbul"` -> `"istanbul"`). |
| Internal spaces | Any run of Unicode whitespace (`unicode.IsSpace`) collapsed to a single `-`; consecutive `-` collapsed to one `-`; leading/trailing `-` trimmed. |
| Allowed characters | Unicode letters (`\p{L}`), non-spacing combining marks (`\p{Mn}`, only immediately following `\p{L}` or `\p{Mn}` — supports Turkish `i\u0307`, Hebrew niqqud, stacked diacritics across our 19 locales), Unicode digits (`\p{N}`), `-`, `_`, `.`; must contain at least one `\p{L}` or `\p{N}` (rejects bare `-`, `.`, `..`, control chars, slashes, **commas**, quotes, HTML brackets — forbidding `,` guarantees unambiguous multi-tag URLs `/tag/<slug1>,<slug2>`). |
| Length | `1..40` Unicode runes (`utf8.RuneCountInString`), at most 128 UTF-8 bytes (`ErrBadTopicTag` -> `400 bad_tag`). |
| Per-topic cap | At most **10** distinct tags per topic (`ErrTooManyTopicTags` -> `400 too_many_tags`; matches `0296_calendar_tags.sql:55`). Adding a tag already present on the topic is an idempotent `200 OK` no-op. |

**Concurrency serialization inside `inTenant` write transactions**:

1. **Per-topic 10-tag cap race** (two concurrent `POST`s on the same topic): before checking count and inserting into `topic_tag_links`, upsert `topic_tag_stamps` (`INSERT INTO topic_tag_stamps (tenant_id, task_id, updated_at) VALUES ($1, $2, $3) ON CONFLICT (tenant_id, task_id) DO UPDATE SET updated_at = EXCLUDED.updated_at`) — the `INSERT ... ON CONFLICT DO UPDATE` acquires an exclusive row lock (`FOR UPDATE`) on `(tenant_id, task_id)` in `topic_tag_stamps` for the duration of the transaction, serializing concurrent `POST` and `DELETE` on the same topic without blocking message inserts.
2. **Orphan prune vs concurrent `POST` race** (`DELETE` pruning `topic_tags` while another topic's `POST` links the same `slug`):
   - On `POST`: upsert `(tenant_id, slug)` in `topic_tags` and hold `FOR KEY SHARE` on the `topic_tags` row (`SELECT tag_id FROM topic_tags WHERE tenant_id = $1 AND slug = $2 FOR KEY SHARE`) before inserting into `topic_tag_links`.
   - On `DELETE` / `DeleteTopic` / `MergeTopic` orphan prune: lock the candidate `topic_tags` row with `SELECT tag_id FROM topic_tags WHERE tenant_id = $1 AND tag_id = $2 FOR UPDATE`, then delete it only if `NOT EXISTS (SELECT 1 FROM topic_tag_links WHERE tenant_id = $1 AND tag_id = $2)`. Because Postgres `FOR UPDATE` conflicts with `FOR KEY SHARE`, a prune never races an in-flight `POST` of the same slug.

### 2.4 Visibility-scoped tag counts, multi-tag AND listing (form `115fd5b2` #4B), and `GetEditable.TypedBy` (#6A)

- **`ViewTopicTags(ctx, tenant, q TopicTagListQuery)`** (`GET /v1/view/topic-tags`):
  - Joins `topic_tags tt` -> `topic_tag_links ttl` -> live, non-archived, non-expired, non-issue **channel topics** passing the caller's read door (`PublicChannels` union `ReaderChannels`, channel topics only per form `115fd5b2` #1A), using `topic_heads` when enabled (else `messages`):
    - Topic must have at least one non-expired, non-loop channel message in a channel the caller can read (`channel IS NOT NULL`, `channel = ANY($pub) OR channel = ANY($mine)`).
    - Topic must not be archived (`NOT card_archived AND archived_rows = 0`), must not be an issue discussion (`NOT EXISTS (SELECT 1 FROM issues ...)`), and must not be hidden by demo moderation or box-owner lock.
  - Counts each listed topic's readable channel lines once, whatever its number of tags (SPL-8193), then groups the topics by `tt.slug` in Go; a topic with no such line is not listed.
  - Orders by `count DESC, tt.slug ASC` (canonical API order; WUI reverses for `newest-last`).
  - Result: tags used only in private channels the caller cannot see have visible count 0 and are **never returned** (D2).
- **`ViewTopics` with `TopicQuery.Tags []string`** (`GET /v1/view/topics?tag=<slug>[,<slug2>...]` or repeated `&tag=` — multi-tag AND, form `115fd5b2` #4B):
  - Hub parses `r.URL.Query()["tag"]`: splits each value on `,` (rejecting empty tokens such as `?tag=a,,b` or `?tag=,` with `400 bad_tag`), normalizes every token via `store.NormalizeTopicTag` (`400 bad_tag` on invalid), deduplicates in canonical sorted order, and caps at **10** distinct tags (`> 10` -> `400 too_many_tags`; matches the 10-tag-per-topic cap so no topic can ever match >10 tags).
  - Unknown tag or 0 matching visible topics returns `200 OK` `{"topics":[],"next":null}`.
  - Enforces channel topics only when `len(q.Tags) > 0` (`l.channel IS NOT NULL`, per form `115fd5b2` #1A; combining `?dm=true&tag=...` naturally returns empty `{"topics":[],"next":null}`).
  - Adds an exact **AND** predicate to `viewTopicsSQL` (`store/view_postgres.go:225`), `headWalkSQL` (`store/view_topics_head.go:396`), and `viewTopicsDueSQL` (`:434`):
    ```sql
    AND l.channel IS NOT NULL
    AND (
      SELECT count(*)
      FROM topic_tag_links ttl
      JOIN topic_tags tt ON tt.tenant_id = ttl.tenant_id AND tt.tag_id = ttl.tag_id
      WHERE ttl.tenant_id = $tn AND ttl.task_id = l.task_id AND tt.slug = ANY($tags)
    ) = $tag_count
    ```
    Because `topic_tags` enforces `UNIQUE (tenant_id, slug)` and `topic_tag_links` enforces `PRIMARY KEY (tenant_id, task_id, tag_id)`, each requested slug in the deduplicated `$tags` array can match at most one link row for `l.task_id`, so `count(*) = $tag_count` guarantees **every** requested tag is present on the topic (1..10 tags, fixed parameter count).
  - In `viewTopicsHeadSQL` (`store/view_topics_head.go:390-392`), pass `late = q.Parent == "" && len(q.Tags) == 0` so tag-filtered reads keep the single statement and let the planner drive from `topic_tag_links_by_tag` rather than scanning untagged heads.
  - Runs under the existing `readerDoor` / `headDoor`, `archivedTopicHideSQL`, `NoIssues`, `per_topic=N`, `before=` cursor, `lockView`, and `moderation` filters. Thus a caller lists topics carrying **all** selected tags **across all channels they can see**, and never sees topics from private channels they are not in.
- **Zero extra round trips on existing topic reads (`TestRoundTripsPerRequest`)**:
  - `store/view_postgres.go:388-408` (`summary()`): adds one correlated array expression `COALESCE(ARRAY(SELECT tt.slug FROM topic_tag_links ttl JOIN topic_tags tt ON tt.tenant_id = ttl.tenant_id AND tt.tag_id = ttl.tag_id WHERE ttl.tenant_id = $tn AND ttl.task_id = w.task_id ORDER BY tt.slug), '{}')` into `TopicRow.Tags`, serialized as `viewTopic.Tags []string \`json:"tags,omitempty"\`` (`api/internal/hub/view.go:567-587`).
  - `store/channels_postgres.go:717-727` (`topicAccessRead` inside `ViewTopicDoor`): adds the same correlated array into `TopicAccess.Tags`, serialized as `topicBody.Tags []string \`json:"tags,omitempty"\`` (`view.go:613-625`) on non-`after=` reads (matching `topicPriorityStamp`, `view.go:1205-1207`).
- **`GetEditable` populates `EditableMessage.TypedBy`** (needed for form `115fd5b2` #6A):
  - `Postgres.GetEditable` (`api/internal/store/message_edit_postgres.go:30-44`) adds `typed_by` to its `SELECT` column list and scans it into `m.TypedBy = deref(typedBy)`.
  - `Memory.GetEditable` (`api/internal/store/message_edit.go:127-133`) copies `TypedBy: m.TypedBy`.
  - Update the doc comment on `EditableMessage.TypedBy` (`api/internal/store/message_edit.go:60-62`, which currently states `"the edit read leaves it """`) to reflect that `GetEditable` now fills it.

### 2.5 Endpoints, authorisation (Owner `dece6b4a` #1B + `115fd5b2` #1A, #4B, #6A), and refusals (v0.4.0: #1B superseded by `e659ae15` A, 0.4)

Registered via `s.routeTopicTags(mux)` in `routeView` (`api/internal/hub/view.go:66`, beside `routeTopicPriority`). Uses its own dedicated `topicTagsPreflight` handler in `api/internal/hub/topic_tags.go` (`Access-Control-Allow-Methods: POST, DELETE`) so the shared `topicPreflight` (`topic_archive.go:404-412`, which allows `PUT, DELETE` for archive/delete/priority) is not widened.

| Method & Path | Door / Authz | Request | Response (`200 OK`) |
|---|---|---|---|
| `GET /v1/view/topic-tags` | `stampedView` (`humanTenant`, `rbac.TopicsRead`, `readerChannels`) | none | `{ "tags": [ { "slug": "billing", "count": 7 } ] }` |
| `GET /v1/view/topics?tag=<slug>[,<slug2>...]&...` | existing `stampedView` (`handleViewTopics`) | query `tag=<slug>[,<slug2>...]` and/or repeated `&tag=` (AND, 1..10 distinct tags; + existing `per_topic`, `limit`, `before`, `since`) | existing `topicsBody`; each `viewTopic` includes `"tags": [...]` when non-empty |
| `POST /v1/topics/{task_id}/tags` | member session + billing + not demo + `notes.send` + read door + `topicOpenDoor` (any member who can read the topic, poll `e659ae15` A) | `{ "tag": "billing" }` (max body 1 KiB) | `{ "task_id": "<uuid>", "tags": ["billing"], "added": "billing", "set_by": "<id>", "set_at": "<rfc3339>" }` |
| `DELETE /v1/topics/{task_id}/tags/{slug}` | same as `POST` | path `{slug}` | `{ "task_id": "<uuid>", "tags": [], "removed": "billing", "set_by": "<id>", "set_at": "<rfc3339>" }` |
| `OPTIONS /v1/topics/{task_id}/tags` and `OPTIONS /v1/topics/{task_id}/tags/{slug}` | dedicated `topicTagsPreflight` (`allowOrigin`) | CORS preflight | `204 No Content`, `Access-Control-Allow-Methods: POST, DELETE`, `Access-Control-Allow-Headers: Authorization, Content-Type, X-Locale`, `Max-Age: 7200` |

**Authorisation order on `POST` and `DELETE`** (mirrors `topic_priority.go:55-56` and `topic_archive.go:188-194`):

| Step | Check | HTTP | Error token |
|---|---|---|---|
| 1 | `humanTenant(w, r)` | `401` | `unauthorized` |
| 2 | `editorID(r, t.ID)` and `hum != ""` | `403` | `forbidden` (`permission: "notes.send"`) |
| 3 | `billing.AllowsWrite(t.BillingStatus)` | `402` | `unpaid` |
| 4 | `isDemoVisitor(ctx, t.ID, hum)` | `403` | `demo_read_only` |
| 5 | `permit(w, r, t.ID, hum, rbac.NotesSend)` | `403` | `forbidden` (`permission: "notes.send"`) |
| 6 | `task_id` UUID + `canReadTopic` + `openingCard` | `404` | `not_found` (never `403` for unreadable private topics) |
| 7 | `task == LobbyTaskID` or `card.Channel == ""` (DM — channel topics only, form `115fd5b2` #1A) | `409` | `not_a_topic` |
| 8 | `topicOpenDoor` (archived topic check, `topic_priority.go:56`) | `409` | `topic_archived` |
| 9 | `NormalizeTopicTag` | `400` | `bad_tag` |
| 10 | Per-topic cap (10 distinct tags, `POST` only) | `400` | `too_many_tags` |

Who may tag (poll `e659ae15` A, msg `508bf438`, replacing form `dece6b4a` #1B; row T3b): any member who passes steps 1-8, i.e. who can read the topic. A member who cannot see it (a private channel they are not in) gets step 6's `404 not_found`, the read path's answer. The former step 9, `mayTagTopic` (author, `typed_by` author, `biz_owner` or admin, else `403 not_allowed`), is removed.

### 2.6 Live event frame and reconnect catch-up

- **Frame type**: `topic_tags` (`const topicTagsFrame = "topic_tags"`).
- **Broadcast**: sent via `s.fanoutTopic(ctx, q.t.ID, q.card, withType(topicTagsFrame, q.card, out))` (`api/internal/hub/topic_archive.go:379-400`). Because `fanoutTopic` gates every socket through `wuiConn.wants(taskID, channel, parties, members)` (`api/internal/hub/wui.go:522-564`), only sockets entitled to read `q.card`'s channel receive the frame. Private-channel tag edits never reach non-members.
- **Payload**:
  ```json
  {
    "type": "topic_tags",
    "task_id": "<uuid>",
    "channel": "<channel_id>",
    "tags": ["billing", "q4-plan"],
    "added": "q4-plan",
    "set_by": "HUM-10",
    "set_at": "2026-11-25T19:40:00.123456Z"
  }
  ```
  (`removed` replaces `added` on `DELETE`.)
- **Reconnect catch-up**:
  - **Channel feeds (`len(sq.Tags) == 0`)**: `store/view_changes_postgres.go:28-50` gains branch 8 (`'tags'`) reading `topic_tag_stamps WHERE tenant_id = $1 AND updated_at > $2` mapped to the topic's oldest live row, so `?since=` deltas refresh any channel topic whose tags were added or removed offline.
  - **Tag-filtered feeds (`len(sq.Tags) > 0`)**: `readDelta` (`api/internal/hub/view_delta.go:98-102`) returns `nil, nil` (falls back to full page `delta: false`), because a topic that lost one of the filtered tags while offline would not appear in `gone_tasks` and could otherwise remain stale in `/tag/<slug1>,<slug2>`.
  - On `live.onReconnected`, the WUI refreshes `GET /v1/view/topic-tags` (stamped view: answers `304` with zero body when unchanged).

---

## 3. WUI

### 3.1 Two tabs in the left Channels section

- Inside `#sidebar-panel-channels` (`wui/components/ChannelSidebar.vue:277-468`), the left icon rail (`sidebar-tab-channels`) does **not** change.
- Replace the static `<h2>` (`sidebar.channels`, `:296-299`) in `.sidebar-head` with a WAI-ARIA 2-tab switcher (`role="tablist"`, `aria-label` = `t('sidebar.channels_tabs_label')`):
  - Tab 1: **Channels** (`id="channels-subtab-channels"`, `data-testid="channels-subtab-channels"`, `aria-controls="channels-subpanel-channels"`).
  - Tab 2: **Tags** (`id="channels-subtab-tags"`, `data-testid="channels-subtab-tags"`, `aria-controls="channels-subpanel-tags"`).
  - `<MobileBack top />` stays at the start of `.sidebar-head`; the `+` create-channel button (`:300-310`) renders only while the Channels sub-tab is active and `canCreate` is true (tags are created on topics per owner `dece6b4a` #3A, never from the sidebar).
- **Sub-tab state**: defaults to `'channels'`; **row T4 adds** `/tag` / `/tag/*` -> `'channels'` to `tabForPath` (`wui/utils/sidebar-tabs.mjs:70-76`, which has no `/tag/` rule on `bfdbd57d5`), and **row T5a adds** `tag` to `setLinkOpenHook` (`ChannelSidebar.vue:804-805`) and switches the inner sub-tab to `'tags'` whenever the route matches `/tag/*`. Navigating to `/channel/<name>` keeps or selects `'channels'`.
- **Channels sub-panel**: completely unchanged in markup, CSS, drag-reorder, topic-move drop targets, unread order, and menus.
- **Topic tags sub-panel** (`wui/components/SidebarTopicTags.vue`, lazy-loaded on first open of the sub-tab or on `/tag/*` so first-load DOM/JS budgets on `/` and `/lobby` do not grow):
  - Backed by a dedicated Pinia store `wui/stores/topic-tags.ts` (loads `GET /v1/view/topic-tags`, caches per-topic tag arrays, subscribes to `live.onTopic` for `topic_tags`, `topic_archived`, `topic_deleted`, `topic_moved`, and reloads on `live.onReconnected`).
  - Always renders the workspace's full visible tag list (zero extra API calls when combining tags in an AND filter).
  - **Order follows `useViewPrefs().newestLast`** (`wui/composables/useViewPrefs.ts:20`):
    - API returns tags sorted `count DESC, slug ASC`.
    - `SidebarTopicTags.vue` passes the list through `displayOrder(tags, messageOrder)` (`wui/utils/view-prefs.mjs:94-97`):
      - **Newest first** (prepend): most-used tag at the **top**, least-used at the bottom.
      - **Newest last** (postpend): most-used tag at the **bottom**, least-used at the top (matching where new messages appear).
    - DOM order equals visual reading order (never CSS `column-reverse`).
  - **Row interaction & multi-tag AND toggle (form `115fd5b2` #4B)**:
    - Primary `<NuxtLink :to="localePath('/tag/' + encodeURIComponent(tag.slug))">` with a tag icon (`UiIcon`), `tag.slug` (as built in T5a; v0.4.0 changes the text to `#name` with no icon, row T6, section 3.2 "How a tag is written"), and a muted count pill (`data-testid="topic-tag-count"`), matching `.nav-item` height and typography. Plain click opens `/tag/<slug>`; `Ctrl`/`Cmd`+click on desktop toggles `tag.slug` into/out of the active AND filter.
    - Explicit **`+` / `✓` filter-toggle button** (`data-testid="topic-tag-toggle"`, `:aria-pressed="isActive"`, `aria-label` = `t('topic_tags.toggle_add_aria')` / `t('topic_tags.toggle_remove_aria')`, `>= 44 px` touch target on mobile, always visible — never hover-only per spec 043 FR-006): adds or removes `tag.slug` in the active AND filter (`/tag/<slug1>,<slug2>`, capped at 10 active tags); removing the last active tag returns to the previous channel (or `/lobby`, or level 1 on mobile).
    - Every tag present in the active filter set carries `.active` and `aria-current="page"` on its row.
  - Empty state: muted translated message (`topic_tags.empty`) when no visible used tags exist.
  - **New / total per tag (SPL-8193, owner HUM-10, t1 `76886cfb`)**: each tag row reads `<new>/<total>` messages summed over THAT tag's topics (a topic with two tags counts under both, a read topic adds 0 new), from the `topics [{task_id, count}]` the hub returns on every `GET /v1/view/topic-tags` row (not with `?kinds=all`: a row of the Views section's Tags tab counts objects of every kind and keeps that count), and the topic cards on `/tag/<slug>` show `<new>/<total>` by the same rule as a channel's cards.

### 3.2 Tag display and editor on a topic (form `115fd5b2` #3A & #6A; v0.4.0: `e659ae15` A, `bdbd5ee3` #2A / #3B / #4B)

- **Read-only chips on topic cards** (`wui/components/MessageCard.vue`, inside `.msg-main` for level-1 openers `msg.is_parent !== 0` when `tags.length > 0`):
  - Renders compact tag chips (`data-testid="topic-tag-chip"`, `data-tag="<slug>"`).
  - Clicking a chip calls `@click.stop` and navigates to `/tag/<slug>` without opening the topic pane.
  - **No inline `+` tag button on feed cards** (decided by form `115fd5b2` #3A).
- **Topic tag bar and editor** (`wui/components/TopicTagsBar.vue`, lazy-mounted in `.topic-head__row2`, under the title, right of the priority, in `TopicPane.vue` and `LiveTopicPane.vue`; SPL-9331, owner HUM-10, t1 `96cccb6b` msg `6ba395e8`: "the T+ icon should be bellow the title line and the prio should be 0.5 cmd after it to the right", then the order, msg `f7279fac`: "prio, then +T"; it replaces SPL-9150's place on the title's line, spec 150 section 3.3):
  - **One-row topic bar & toggle (SPL-7386, owner HUM-10, 2026-12-06, t1 `4192be46`)**:
    - The topic-level bar is ONE row, left to right: the `prio:` label and priority dropdown, 3 mm right of it (SPL-9683, SPL-9685) the `+T` button (`data-testid="topic-tag-add-btn"`), and at the far right the rows-per-view control (`CardClipControl`).
    - Tags are **hidden by default** (`aria-expanded="false"`). Clicking `+T` shows the topic's `#name` tag chips (and, when editable and below 10 tags, focuses the new-tag combobox input); clicking `+T` again with an empty input hides them.
    - When the new-tag input holds text, clicking `+T` saves that tag (same commit rule as `Enter`) and keeps the tags shown.
  - **Visibility**:
    - Every member who can read the topic sees its tag chips once opened via `+T` (clickable -> `/tag/<slug>`).
    - Every member who can read the topic (`e659ae15` A, replacing `dece6b4a` #1B) can add tags and sees per-chip **`×`** remove buttons (`data-testid="topic-tag-remove"`), except on an archived, DM or lobby topic and for a demo visitor (a read-only viewer on a tagged topic still uses `+T` to show/hide the chips).
    - Helper `mayEditTopicTags(opener, viewerId, me, lobbyTaskId?)` in `wui/utils/topic-tags.ts` (new `.ts` module, **not** `.mjs`, respecting `SHIMS_CAP = 102` in `tests/unit/mjs-shims-exist.test.mjs:23`):
      - Returns `false` if `!opener`, archived (`archivedAt`), DM (`!opener.channel`, form `115fd5b2` #1A), lobby (`lobbyTaskId && opener.task_id === lobbyTaskId`), or demo visitor.
      - Otherwise returns `true` (v0.4.0, `e659ae15` A): no author and no role check; the opener reached the viewer through the read door, which is the hub's only who-check (2.5). The built helper (`wui/utils/topic-tags.ts:194`, row T4) still checks the author (`typedByAuthor`) and the roles; row T6 drops that part and its tests.
  - **Editor UX (`dece6b4a` #3A, `bdbd5ee3` #2A)**:
    - Clicking `+ Add tag` opens a compact combobox input (`role="combobox"`, `aria-autocomplete="list"`, `maxlength="40"`).
    - Suggestions filter the workspace's existing tags from `useTopicTagsStore` (excluding tags already on this topic), ordered by use.
    - **Existing tag first, "Create" explicit (P2, msg `1ca8f2d4`)**: the input is matched like the universal search (folded: lower case, accents off as `search.Fold`, `api/internal/search/fold.go`; prefix while typing), at most 8 existing tags, then one last row **"Create tag x"** (`data-testid="topic-tag-create"`). When the typed slug's near key (folded, `-` `_` `.` removed, a final `s` / `es` dropped) equals an existing tag's, that tag is the top row and `Enter` picks it; a new tag is made only through the "Create" row. Client-only: the hub refuses no near-duplicate. The panel's 2.3 rules hold (a Go-to-JS fold parity test; the tag page's `+ Filter tag` uses the same matcher).
    - Pressing `Enter` (or `,`) or picking a suggestion calls `POST /v1/topics/{task_id}/tags` optimistically; on failure, rolls back and displays the translated error inline (`role="status"`, matching `TopicPriorityChooser.vue:39,121-126`).
    - Clicking `×` calls `DELETE /v1/topics/{task_id}/tags/{slug}` optimistically with rollback on failure.
    - At 10 tags, `+T` stays enabled as the show/hide toggle (with tooltip `topic_tags.limit_reached`); opening it shows the 10 chips (for viewing/removal) without the add input and displays `topic_tags.limit_reached`.
- **"Edit tags" in the topic card menu (form `115fd5b2` #3A; on desktop and phone per `df5386bf` B and `bdbd5ee3` #3B)**:
  - Added to `wui/utils/msg-menu.mjs` (`id: 'edit-tags'`, `icon: 'tag'`, `labelKey: 'feed.msg_menu.edit_tags'`) and `wui/utils/topic-menu.mjs` (`editTags` flag + `locks.tags` following `CLE-77891` one-shape menu: enabled when `mayEditTopicTags` is true; shown disabled with `feed.msg_menu.why.tags_place` on DM / lobby / issues cards and on archived topics). There is no "not the author" reason any more (`e659ae15` A): `feed.msg_menu.why.tags` is not added.
  - Rendered on desktop **and** in the phone card menu (the owner's answer, superseding D10's desktop-only `!touch`). On the phone it must still fit the bottom sheet at 360x640 without scrolling: `tests/e2e/phone-card-menu.test.mjs` stays green with the entry in it; if it no longer fits, row T6 reports to the dispatch holder before it moves or drops another entry.
  - Choosing "Edit tags" opens the topic pane (if not already open) and focuses the `TopicTagsBar` add-tag input.
  - Wired through `wui/composables/useCardMove.ts` and `wui/components/MessageCard.vue`; `tests/unit/topic-menu.test.mjs` updated (`SHAPE` + `locks.tags`).

- **How a tag is written (P4, `bdbd5ee3` #4B, msg `1ca8f2d4`)**: as `#name` (`#billing`), the form the `/tag/` page shows (3.3). The header chips of `TopicTagsBar` and the card chips (`MessageCard.vue`, today icon + bare slug, `MessageCard.vue:324` per the panel) read `#billing`, and the `#` replaces the tag icon (`UiIcon name="tag"` is dropped from chips and sidebar rows, one sign per tag; the sidebar's Tags sub-tab keeps its icon). The accessible name is "Tag billing" (the `#` is not read out), from the new key `topic_tags.chip_aria` (T6). Row T6 changes the card chips with its own `MessageCard.vue` edit. The sidebar row (`SidebarTopicTags.vue`, icon + bare slug, row T5a) is listed in T6's files for the same change. In the Omnibox a one-word `#name` line stays a channel lookup (`wui/utils/search.mjs`); a tag is searched with `tag:` (3.6).

### 3.3 Cross-channel multi-tag AND listing (`/tag/[slug]`, form `115fd5b2` #4B)

- New route `wui/pages/tag/[slug].vue` rendered in `.spool-main` (middle pane):
  - **Multi-tag URL parsing**: `parseTagSlugsParam(param)` in `wui/utils/topic-tags.ts` splits `route.params.slug` on `,`, applies NFC + lowercase normalization, deduplicates, and caps at 10 tags. Single tag = `/tag/billing`; combined AND filter = `/tag/billing,q4-plan` (`formatTagSlugsParam` encodes each slug with `encodeURIComponent` joined by literal `,`).
  - **Header & active-tag filter bar**:
    - Reuses `<FeedHeader :title="headerTitle" />` (e.g. `#billing` for 1 tag, `#billing + #q4-plan` for 2+ tags).
    - Below `<FeedHeader>` (or in its filter bar slot), renders `data-testid="tag-filter-bar"` (`role="region"`, `aria-label` = `t('topic_tags.filter_bar_label')`):
      - Removable active-tag chips (`data-testid="active-tag-chip"`, each with `×` button `data-testid="active-tag-remove"`, `>= 44 px` target on mobile). Removing one chip navigates to `/tag/<remaining>`; removing the last chip navigates to the previous channel (or `/lobby`; on mobile, pops to level 1 Topic tags list).
      - Compact **`+ Filter tag`** combobox (`data-testid="tag-filter-add"`, `role="combobox"`, `aria-autocomplete="list"`, `font-size: 1rem` on `<= 820 px`, disabled at 10 active tags) listing workspace tags not yet in the active filter; selecting one navigates to `/tag/<current>,<added>`.
      - **Clear all** button (`data-testid="tag-filter-clear"`) when 2+ tags are active.
  - **Body**: reuses `<LiveFeed>` with `always-topic`, `clickable`, `open-button`, `clip`, `virtual`, `has-older`, `@older`, `@open-topic` (same props and `useTopicRoute` pattern as `wui/components/MessageFeed.vue:23-47,144-148`).
  - **Data**: loads `GET /v1/view/topics?tag=<slug1>,<slug2>&per_topic=1&limit=30` (and `before=` cursor for Load more) into `useTopicTagsStore`, ordering cards by the user's `newestLast` setting via `LiveFeed`'s existing `displayOrder`.
  - **Empty state**: `topic_tags.page_empty` for 1 tag; `topic_tags.page_empty_multi` when 2+ tags have no common visible topics.
  - **Cross-channel source pill**: each card rendered on `/tag/[slug]` displays a clickable channel pill (`#channel-name`, `data-testid="topic-channel-pill"`) linking to `/channel/<channel_id>?topic=<task_id>`, so topics from different channels are immediately distinguishable.
  - Clicking any topic card opens that topic in the right-hand `<TopicPane>` (loading its full thread and allowing replies into its real channel/task).
  - **Omnibox on `/tag/[slug]`**: when a topic pane is open and selected last (`paneTakesLine`), the Omnibox sends replies into that topic; when no topic pane is open, the Omnibox operates in search mode (a new topic requires a channel, so sending a plain message without an open topic is not offered on `/tag/[slug]`).
  - **Select and bulk actions** (SPL-8048, owner HUM-10, t1 `86e4ef5b`, msg `58f18889`): the select phase and the selection bar of spec 186 4.1 and 7.1.6-7.1.9 work here as on a channel's topic list: same boxes, header tick, bar, actions, dialogs and refusals (`<FeedHeader>` mounts the bar on `/tag/*` too). The selection may span channels; every action runs per topic. A topic the bar archives, closes, discards or deletes leaves `useTopicTagsStore` at once (`dropTopic`), with no wait for the hub's frame. Test: `tests/e2e/topic-tag-bulk.test.mjs`.
  - **One card's own Archive and Delete** (SPL-8105, SPL-8100): the card menu's Archive, its Delete (after the confirm) and that dialog's Archive link drop the card from `useTopicTagsStore` at once (the page's `@deleted` on `<LiveFeed>` calls `dropTopic`), as the bulk bar does, with no wait for the hub's frame. The card emits only after the hub said yes, so a refused action keeps it. Test: `tests/e2e/topic-tag-card-drop.test.mjs`.
  - **Live updates**:
    - On a `topic_tags` frame for `task_id`: if `activeTags.every((t) => frame.tags.includes(t))`, refresh or insert that topic card; if **any** active tag is missing from `frame.tags`, remove the card from the `/tag/[slug]` view at once.
    - `topic_archived` / `topic_deleted` drops the card and decrements counts.

### 3.4 Keyboard and mobile (spec 043 + spec 103)

- **Desktop keyboard**:
  - Sub-tab list inside `#sidebar-panel-channels`: `ArrowLeft` / `ArrowRight` / `Home` / `End` switch between `Channels` and `Topic tags` (`roving tabindex`).
  - Tag list rows: extend `wui/composables/useSidebarRowKeys.ts` with `onTagRowKey` mirroring `onChannelRowKey` (`:59-87`): `ArrowDown` / `ArrowUp` (and `j` / `k` when `session.claims?.keyboard_shortcuts !== false`), `Home` / `End` navigate tag rows; `Enter` opens `/tag/<slug>` and focuses Panel 2 (`.spool-main`); `Space` (or Tab to the row's `+`/`✓` toggle button) toggles the tag in the active AND filter.
  - Tag editor & `+ Filter tag` combobox: `ArrowDown` / `ArrowUp` move through autocomplete suggestions; `Enter` selects/submits; `Escape` closes the combobox and restores focus to its trigger button.
  - Focus rings use `--focus-ring` / `--focus-ring-w` (`tests/unit/focus-tokens.test.mjs`), font sizes use `rem` (`tests/unit/font-size.test.mjs`).
  - Documented in `csi-spl-doc/doc/help/keyboard-shortcuts.md` and `wui/public/help-md/keyboard-shortcuts.md` (T7).
- **Mobile (`<= 820 px`, spec 043)**:
  - **3-level stack**:
    - Level 1: `#sidebar-panel-channels` full width with the 2-tab switcher (`Channels` \| `Topic tags`, each `>= 44 px` tall) and tag list rows (`>= 44 px` tall, FR-002 / FR-005), each with an always-visible `>= 44 px` `+`/`✓` AND-toggle button.
    - Level 2: tapping a tag navigates to `/tag/<slug>` (or `/tag/<slug1>,<slug2>` via toggle or header `+ Filter tag`). On `bfdbd57d5`, `isSectionPage('/tag/...')` already returns `false` (`wui/utils/section-strip.mjs:24-28`), while `chatKind('/tag/...')` returns `''` (`:96-101`); **row T4 adds** `p.startsWith('/tag/') -> 'channel'` to `chatKind`, so `/tag/<slug1>,<slug2>` renders `FeedHeader` with `<MobileBack />` (`>= 44 px`) and enters `mobileDiscussionStack`. `mobileStaleTopicUrl` (`wui/utils/mobile-stack.mjs:98-106`) drops only `?topic=` / `?in=`, preserving the full `/tag/<slug1>,<slug2>` pathname across Back.
    - Level 3: tapping a topic card opens `TopicPane` full width; Back (header chevron, left-edge swipe, or browser Back) walks `3 -> 2 (/tag/<slug1>,<slug2>) -> 1 (Topic tags list)` via `mobileDiscussionStack` (`wui/utils/mobile-stack.mjs:245-258`).
  - **No hover-only controls (FR-006)**: `+ Add tag` and chip remove buttons in `TopicTagsBar` inside level 3's open topic header (each `>= 44 px` touch target on phones), plus "Edit tags" in the phone card menu (`df5386bf` B, section 3.2), sidebar `+`/`✓` toggles, and active-tag filter chips are always visible.
  - **iOS zoom prevention (spec 043 D8)**: both the topic tag input and the `+ Filter tag` combobox use `font-size: 1rem` (16 px) at `@media (max-width: 820px)`.
  - **Desktop unchanged (`> 820 px`, spec 043 S2)**: 3-pane widths and the Channels sub-tab remain unchanged.

### 3.5 i18n keys and the language rule

- Every user-visible string (including `aria-label`, `title`, `placeholder`, empty states, and error messages) is a translation key in `csi-spl-wui/i18n/locales/en.json` and all 18 other locale files (`bg, el, es, et, fi, he, lt, lv, mk, nl, pl, ro, ru, sk, sr, sv, tr, uk` — 19 locales total).
- **Per-lane shipping rule (no unreviewed text ever reaches dev/prd)**: each WUI lane (T5a, T5b, T6, T8 and T9) lands its own keys across all 19 locale files AND runs `i18n-no-raw-text.test.mjs`, `i18n-parity.test.mjs`, `i18n-untranslated.test.mjs`, and Google Cloud Translation (`cd csi-spl-orc && ./run -a do_spl_lang_review_gct`, `csi-spl-orc/src/bash/run/spl-lang-review-gct.func.sh`) in that same lane before landing.
- Key split by lane:
  - **T5a keys (7)**: `sidebar.channels_tabs_label`, `sidebar.topic_tags`, `sidebar.help.topic_tags`, `topic_tags.empty`, `topic_tags.count_aria`, `topic_tags.toggle_add_aria`, `topic_tags.toggle_remove_aria`.
  - **T5b keys (8)**: `topic_tags.page_title`, `topic_tags.page_empty`, `topic_tags.page_empty_multi`, `topic_tags.filter_bar_label`, `topic_tags.filter_add`, `topic_tags.filter_remove_aria`, `topic_tags.filter_clear`, `topic_tags.channel_link_aria`.
  - **T6 keys (14)**: `topic_tags.chip_aria` ("Tag {tag}", v0.4.0 #4B), `topic_tags.add`, `topic_tags.edit`, `topic_tags.placeholder`, `topic_tags.remove_aria`, `topic_tags.suggestions_label`, `topic_tags.create` ("Create tag {tag}", P2), `topic_tags.limit_reached`, `topic_tags.error_bad_tag`, `topic_tags.error_forbidden` (demo or `notes.send` refusal only), `topic_tags.error_archived`, `topic_tags.error_generic`, `feed.msg_menu.edit_tags`, `feed.msg_menu.why.tags_place`. v0.4.0 drops `feed.msg_menu.why.tags` (no author gate, `e659ae15` A) and adds `topic_tags.create` and `topic_tags.chip_aria`.
  - **T8 keys**: the Omnibox's `tag:` operator hint (`search.op.tag` or the key form `wui/utils/search.mjs` already uses for `label:`), 1 key.
  - **T9 keys (10)**: `topic_tags.manage`, `topic_tags.rename`, `topic_tags.rename_label`, `topic_tags.merge_hint` ("x exists: renaming merges into it"), `topic_tags.delete`, `topic_tags.delete_confirm` ("Remove #x from {n} topics you can see?"), `topic_tags.manage_done_rename`, `topic_tags.manage_done_delete`, `topic_tags.manage_error`, `topic_tags.manage_scope_note` ("Topics you cannot see keep their tags").

### 3.6 `tag:` in the universal search (P5, `bdbd5ee3` #5A, msg `1ca8f2d4`)

The owner (msg `e56e8fa1`): "the search by tags should behave the same way as
the universal search works now". Measured in the panel (section 3), unchanged
since: the hub parses the line (`api/internal/search/grammar.go`), the WUI
does not.

- A new operator `tag:` (`OpTag`) in the grammar's catalogue, `Applies:
  []Type{TypeTopic}` today (issues, lanes, projects later: `Applies` grows,
  the operator stays). The value goes through `store.NormalizeTopicTag`
  (`tag:#Billing` is `billing`); a value that does not normalise is a parse
  error with the grammar's usual answer. `internal/store` imports
  `internal/search` (`store/search.go:13`), so the grammar cannot call
  `store` directly (`search/grammar.go:158-161`): like
  `search.IssueStatusNormalize`, a hook `search.TopicTagNormalize
  func(string) (string, error)` is declared in the search package and set
  in `store/search.go`'s `init()` to `NormalizeTopicTag`; unset, `tag:`
  refuses every value.
- `search.Topic` (`search/match.go`) gains `Tags []string`, filled by
  `Memory.SearchTopics` (`store/search.go`) so the memory matcher and the
  Postgres predicate answer the same.
- A topic matches when it carries the tag (`topic_tag_links` joined to
  `topic_tags` by slug), under the search's own read door: a topic the caller
  cannot read is never a hit, and channel topics only (#1A).
- AND, OR and `-` work as for every operator: `tag:billing tag:q4` is the
  `/tag/billing,q4` set; `tag:billing OR tag:ops` and `-tag:wip` are new.
  Text and other operators combine (`tag:billing from:HUM-10 after:7d`).
- Folded like the rest (lower case, accents off, `search.Fold`) and a prefix
  while typing when `tag:` is the last term (`asYouType`, which today makes
  only a bare text word a prefix: `last.Op == OpText`).
- The Omnibox offers the workspace's tags as `tag:` values, from the tag store
  already loaded (no request per keystroke), like the values of the closed
  operators in `wui/utils/search.mjs`. `completeOperators` there is pure;
  the caller that passes it the stores is `wui/composables/useComposerPickers.ts`
  (and its type in `wui/types/mjs-shims.d.ts`), which passes the tag list.
- The grammar's version moves one step (1.8 today, pinned in
  `api/internal/hub/search_test.go`) and the search contract
  (`csi-spl-doc/specs/003-spool-message-bus/contracts/search-v1.md`) lists
  `tag:`.
- The `/tag/<a>,<b>` page stays the browse view.

---

## 4. Agents / spool CLI and MCP

**Decision (owner form `115fd5b2` #5A, msg `0644beae`): WUI-only for v1; CLI and MCP deferred to Phase 2.**

### Why WUI-only for v1

1. **Confirmed by the owner**: every line of the owner's request (section 0), form `dece6b4a`, and form `115fd5b2` #5A scopes v1 to WUI browsing and human tagging, with CLI and MCP in Phase 2.
2. **Matches existing topic-metadata precedent**: `topic_priority` (`api/internal/hub/topic_priority.go`, spec 150) is browser-only — there is no `spool topic-priority` CLI verb or MCP tool.
3. **Owner answer `dece6b4a` #1B limited agent writes** (superseded for humans by `e659ae15` A in v0.4.0; who may tag as an agent is decided again in Phase 2): under 1B (author and workspace admins only), a box agent is never a workspace admin (`api/internal/hub/box_archive.go:29`: "a box is not a tenant admin"). An agent could only tag topics it opened itself (`card.FromID == f.As`), which is a small fraction of workspace topics.
4. **Avoids box-wire and mixed-fleet risk in v1**: box reads/writes travel over `/v1/ws` (`api/internal/wire/wire.go:96-102`, `api/internal/hub/topics_agent.go:46-73`, `box_archive.go:34-51`). Adding new box frames requires capability gating in `hello` + sidecar upgrades across every box (older sidecars route unknown frames into `s.replies`, as documented in spec 195 D4).

### Clean Phase 2 path (preserved by v1)

- `topic_tags.created_by` and `topic_tag_links.added_by` are `text` columns accepting both `HUM-*` and agent ids.
- **Phase 2a (read)**: add additive `tags?: string[]` to `agentTopic` (`api/internal/hub/topics_agent.go:33-37`) and multi-tag AND `Tags []string` (`tag=<slug>[,<slug2>...]`) query filter to `agentTopicQuery` (`:78-100`), exposed via `spool topic-list --tag <slug>` (repeatable) and MCP `spool_read_link` / `spool_tail` metadata.
- **Phase 2b (write)**: add a capability-gated `TTopicTags` box WS frame + `spool topic-tag add|rm` CLI verb and MCP `spool_topic_tag` tool, allowing an announced agent to tag topics it authored (`card.FromID == f.As && card.FromBox == x.box && card.TypedBy == ""`; v0.3 rule, to be decided again in Phase 2 after `e659ae15` A, see point 3 above) using the exact same `store` write path and `fanoutTopic` broadcast.

---

## 5. Build rows (T1..T9, with T3b, T5a / T5b; one lane per row)

**Owner decisions locked**: forms `dece6b4a` (1B, 2A, 3A) and `115fd5b2` (1A, 2A, 3A, 4B, 5A, 6A), poll `df5386bf` (D10: B) and, in v0.4.0, polls `bdbd5ee3` (#1 everyone manages tags, #2A, #3B, #4B, #5A) and `e659ae15` (A, superseding `dece6b4a` #1B) are decided and folded above (0.4). v0.4.0 adds rows **T3b** (any member who can see a topic may tag it), **T8** (`tag:` in the universal search) and **T9** (member tag management). CLI/MCP stays Phase 2 per #5A; it has no row.

Built on `origin/master` (per the dispatch holder's status of 2026-12-02T22:37:59Z, msg `7b58ec3d`, and `git grep mayTagTopic origin/master -- csi-spl-api` -> `hub/topic_tags.go:202,211`): T1-T5b. Not built: T3b, T6, T7, T8, T9 (`ls csi-spl-wui/src/components/TopicTagsBar.vue` -> no such file). Rows already built keep their v0.3 text as their record; where v0.4.0 changes what they built, the change is a later row's work and is named in that row.

Clean-code limits apply to every row: max 75 lines/function, depth 4, 7 params in Go (`api/internal/cleancode/cleancode_test.go`), 5 params in TS/Vue (`tests/unit/cleancode.test.mjs`), no `SELECT *` in Go, and new WUI utils written as `.ts` (never `.mjs`, `SHIMS_CAP = 102` in `tests/unit/mjs-shims-exist.test.mjs:23`).

| Row | Layer / Scope | Files | Depends on | Done test | Red control |
|---|---|---|---|---|---|
| **T1** | **RDB + store schema, CRUD, locking & `channelmove` remap**: claim next migration (`do_rdb_migration_next`), create `topic_tags` (canonical lowercase `slug` only per #2A, no `name` column), `topic_tag_links`, `topic_tag_stamps` with fail-closed RLS and `change_stamp` triggers; add NFC lowercase `NormalizeTopicTag` (rejecting `,`), `TopicTagStore` (Memory + Postgres) with `topic_tag_stamps` + `FOR KEY SHARE`/`FOR UPDATE` locks, `DeleteTopic` cleanup, `MergeTopic` deterministic cap-10 union (B kept + A filled by `added_at ASC, slug ASC`), `rlsTables`, `change_stamp_test.go`, `channelmove/catalogue.go` (`topic_tags` `NotChannel`, `topic_tag_links` `Rewritten` with `<DST>` slug-remap helper, `topic_tag_stamps` `Moved`) | `rdb/<NNNN>_topic_tags.sql`, `api/internal/store/topic_tags.go`, `topic_tags_postgres.go`, `topic_tags_test.go`, `topic_archive_postgres.go`, `topic_merge_postgres.go`, `rls_test.go`, `change_stamp_test.go`, `crosstenant_test.go`, `channel_copy_apply_postgres.go`, `api/internal/channelmove/catalogue.go`, `catalogue_test.go` | — | `PRE_PUSH_TIER=full ./run -a do_check_pre_push`; Postgres tests for NFC lowercase + `e\u0301`/Turkish `İ`/`ı` + comma rejection, 10-tag cap under concurrent `POST`s, concurrent `DELETE` prune vs `POST`, `MergeTopic` when `A+B > 10` (B kept, A filled by `added_at, slug`), `DeleteTopic` orphan prune, `channelmove` slug remap (`<DST>` existing slug with different `tag_id` + new slug), RLS, cross-tenant isolation, change stamp | Drop `FORCE ROW LEVEL SECURITY` on `topic_tag_links` -> `TestRLSCoversEveryTenantTable` fails RED; omit `change_stamp` trigger -> `change_stamp_test.go` fails RED; classify `topic_tag_links` as plain `Moved` -> `<DST>` FK/slug remap test fails RED |
| **T2** | **Store topic reads, multi-tag AND (#4B), `GetEditable.TypedBy` (#6A) & delta**: add `ViewTopicTags` (visibility-filtered channel-topic counts only per #1A, `count > 0`), `TopicQuery.Tags []string` multi-tag AND predicate (`l.channel IS NOT NULL` + `count(*) = $tag_count`, max 10) in `viewTopicsSQL` / `headWalkSQL` (`late = q.Parent == "" && len(q.Tags) == 0`) / `viewTopicsDueSQL`, inline `TopicRow.Tags` in `summary()`, `TopicAccess.Tags` in `topicAccessRead` (`ViewTopicDoor`), `ViewChanges` `'tags'` branch, **and populate `EditableMessage.TypedBy` in both `Postgres.GetEditable` (`typed_by` column) and `Memory.GetEditable` (updating the stale comment at `store/message_edit.go:60-62`)** | `api/internal/store/view.go`, `view_postgres.go`, `view_topics_head.go`, `channels_postgres.go`, `view_changes_postgres.go`, `message_edit.go`, `message_edit_postgres.go`, `testdata/view_topics_sql.golden`, `view_topics_test.go`, `pipelined_reads_test.go`, `topic_tags_test.go` | T1 | `PRE_PUSH_TIER=full ./run -a do_check_pre_push`; Postgres tests proving 1-, 2-, and 3-tag cross-channel AND filtering (subset excluded, superset included), private-channel & DM omission from `ViewTopicTags` & `ViewTopics(Tags:)`, archived/expired/issue exclusion, `ViewTopicDoor` tags, `ViewChanges` on add + remove, and `GetEditable` returning `TypedBy` on both Memory and Postgres | Remove `readerDoor` filter from `ViewTopicTags` -> private-channel tag leaks to non-member and fails RED; change AND (`= $tag_count`) to OR (`>= 1`) -> multi-tag AND test fails RED; omit `typed_by` from `GetEditable` -> `GetEditable` `TypedBy` test fails RED; drop `topic_tag_stamps` branch from `viewChangesSQL` -> removal delta test fails RED |
| **T3** | *(Built. Its author-or-admin gate, `mayTagTopic`, is form `dece6b4a` #1B, superseded by `e659ae15` A: row T3b removes it.)* **Hub API, authz (`dece6b4a` #1B + #1A/#4B/#6A), live frame & OpenAPI**: `GET /v1/view/topic-tags` (`{slug, count}`), multi-tag AND query parsing on `handleViewTopics` (`?tag=a,b` and repeated `&tag=`, empty/bad token `400 bad_tag`, >10 distinct `400 too_many_tags`), `readDelta` returning `nil, nil` (`delta: false`) when `len(sq.Tags) > 0`, `Tags` on `viewTopic` & `topicBody`, `POST /v1/topics/{task_id}/tags`, `DELETE /v1/topics/{task_id}/tags/{slug}`, `409 not_a_topic` on DMs & lobby (#1A), dedicated `topicTagsPreflight` (`POST, DELETE`), `mayTagTopic` using `tagTopicAuthor(card)` (`card.TypedBy` when set, else `card.FromID`, #6A) + `mayChangeTopic`, `topic_tags` WS fanout via `fanoutTopic`, OpenAPI schema | `api/internal/hub/topic_tags.go`, `topic_tags_test.go`, `view.go`, `view_delta.go`, `openapi.json`, `roundtrips_perf_test.go` | T2 | `bash csi-spl-api/src/bash/tests/run-all-tests.sh` + `PRE_PUSH_TIER=full`: every status code (401/402/403/404/409/400), multi-tag AND (`?tag=a,b`, `?tag=a&tag=b`, empty token `400 bad_tag`, >10 `400 too_many_tags`), `readDelta` returning `delta: false` when `tag=` is set, DM & lobby `409 not_a_topic`, author (`from` and terminal `typed_by`) + `biz_owner` + multi-role `admin` allow vs non-author developer `403 not_allowed`, private topic `404` + no WS frame leak, `topicTagsPreflight` returns `POST, DELETE` without changing `topicPreflight`, `TestRoundTripsPerRequest` unchanged | Bypass `mayTagTopic` -> non-author member write returns 200 instead of 403 and fails RED; ignore `card.TypedBy` in `tagTopicAuthor` -> terminal-typed topic owner write returns 403 instead of 200 and fails RED; broadcast `topic_tags` without `wuiConn.wants` -> non-member socket receives private frame and fails RED |
| **T3b** | **Hub: any member who can see the topic may tag it (`e659ae15` A, msg `508bf438`; lane `c002-s196-t3b-hub-any-member-tags`)**: remove `mayTagTopic` (and `tagTopicAuthor` when nothing else calls it) from the `POST` / `DELETE` path of `hub/topic_tags.go`, so steps 1-8 of 2.5 (session, `notes.send`, billing, demo, read door with `404 not_found`, `409 not_a_topic`, `409 topic_archived`) are the whole who-check; the refusal text and the `403 not_allowed` case go; OpenAPI loses the `403 not_allowed` answer on these two routes; `mayChangeTopic` and its other callers (archive, delete, move, merge, loops) unchanged | `api/internal/hub/topic_tags.go`, `topic_tags_test.go`, `openapi.json`; its 2.5 text (0.1 row 1, the `POST` row, the steps table) | T3 | `bash csi-spl-api/src/bash/tests/run-all-tests.sh` + `PRE_PUSH_TIER=full ./run -a do_check_pre_push`: a non-author `developer` member of a public channel adds and removes a tag (`200`, the `topic_tags` frame sent); a member of a private channel who is not the author does the same; a member who is not in the private channel gets `404 not_found` and no frame; a demo visitor `403 demo_read_only`; a member without `notes.send` `403 forbidden`; DM / lobby `409 not_a_topic`; archived `409 topic_archived`; the archive / delete / move tests of `mayChangeTopic` unchanged | Put the read-door check after the write (or skip `canReadTopic`) -> the non-member of the private channel gets `200` instead of `404` and fails RED; keep `mayTagTopic` -> the non-author member's `POST` gets `403` instead of `200` and fails RED |
| **T4** | *(Built. Its `mayEditTopicTags` author and role check is superseded by `e659ae15` A: row T6 drops it.)* **WUI client, store, pure utils & WS wiring**: pure `topic-tags.ts` (NFC lowercase normalization preview, `parseTagSlugsParam` / `formatTagSlugsParam` / `toggleTagSlug` for comma-separated multi-tag AND URLs capped at 10, `mayEditTopicTags` using `typedByAuthor` + `me.roles` + channel-only check, `orderTopicTags`), `live-ws.mjs` `FRAMES.topicTags`, `spool-client.mjs` (`listTopics({ tags })` sending comma-separated `tag=`) + mock AND filter, Pinia `stores/topic-tags.ts` (multi-tag list + live `activeTags.every(...)` sync), `sidebar-tabs.mjs` (`tabForPath` `/tag/` -> `'channels'`) + `section-strip.mjs` (`chatKind` `/tag/` -> `'channel'`) | `wui/utils/topic-tags.ts`, `wui/utils/live-ws.mjs`, `wui/utils/spool-client.mjs`, `wui/utils/spool-client-mock.mjs`, `wui/stores/topic-tags.ts`, `wui/types/spool.ts`, `wui/utils/sidebar-tabs.mjs`, `wui/utils/section-strip.mjs`, `tests/unit/topic-tags.test.mjs` | T3 (parallelizable on frozen contract) | `pnpm run typecheck` + `tests/unit/topic-tags.test.mjs` (covering `parseTagSlugsParam`/`toggleTagSlug` dedupe + cap 10, mock multi-tag AND filtering, `mayEditTopicTags` with `typed_by` + multi-role `admin` + DM refusal), `cleancode.test.mjs`, `mjs-shims-exist.test.mjs` green | Invert `newestLast` reversal in `orderTopicTags` -> unit test fails RED; check only `me.role` without `me.roles` -> multi-role admin test fails RED; ignore `typed_by` in `mayEditTopicTags` -> terminal-typed author test fails RED |
| **T5a** | **WUI left panel tabs + `SidebarTopicTags.vue` + T5a i18n**: add `Channels` \| `Topic tags` tab switcher + `setLinkOpenHook` `tag` handling (`ChannelSidebar.vue:804-805`) to `ChannelSidebar.vue`, new lazy `SidebarTopicTags.vue` ordered by use + `newestLast` with row click (`/tag/<slug>`) plus `+`/`✓` AND-filter toggle (and `Ctrl`/`Cmd`+click), `useSidebarRowKeys.ts` tag-row keys (`Space` toggles AND), and T5a's 7 i18n keys across all 19 locales verified with Cloud Translation | `wui/components/ChannelSidebar.vue`, `wui/components/SidebarTopicTags.vue`, `wui/composables/useSidebarRowKeys.ts`, `csi-spl-wui/i18n/locales/*.json`, `tests/e2e/topic-tags-sidebar.test.mjs` | T4 | `pnpm run typecheck` + `cleancode.test.mjs` + `font-size.test.mjs` + `focus-tokens.test.mjs` + `i18n-parity` / `i18n-no-raw-text` / `i18n-untranslated` + `do_spl_lang_review_gct` + `BASE_URL=<bundle> pnpm run test:e2e` (1440 px & 390 px: tab switch, `newest-first` vs `newest-last` order, `+`/`✓` AND toggle & `Ctrl`/`Cmd`+click, keyboard nav, Channels tab unchanged, 44 px phone targets) | Drop `displayOrder` in `SidebarTopicTags.vue` -> `newest-last` e2e check fails RED; drop a key from `fi.json` -> `i18n-parity.test.mjs` fails RED |
| **T5b** | **WUI `/tag/[slug]` multi-tag AND page + card chips + T5b i18n**: new `pages/tag/[slug].vue` supporting `/tag/<slug1>,<slug2>` with active-tag filter bar (removable chips, `+ Filter tag` combobox, `Clear all`) + cross-channel pill, read-only clickable tag chips on `MessageCard.vue` (no inline `+` button per #3A), and T5b's 8 i18n keys across all 19 locales verified with Cloud Translation | `wui/pages/tag/[slug].vue`, `wui/components/MessageCard.vue`, `csi-spl-wui/i18n/locales/*.json`, `tests/e2e/topic-tags-page.test.mjs` | T5a | `pnpm run typecheck` + `cleancode.test.mjs` + `font-size.test.mjs` + `focus-tokens.test.mjs` + `i18n-parity` / `i18n-no-raw-text` / `i18n-untranslated` + `do_spl_lang_review_gct` + `BASE_URL=<bundle> pnpm run test:e2e` (1440 px & 390 px: single-tag and multi-tag AND listing, header `+ Filter tag` combobox, chip removal, `Clear all`, empty multi-tag state, live drop when one filtered tag is removed, cross-channel pill, mobile 3-level Back `3->2->1` preserving `/tag/a,b`, 16 px filter input) | Use `some()` instead of `every()` on live `topic_tags` frame -> multi-tag live drop test fails RED; drop a key from `fi.json` -> `i18n-parity.test.mjs` fails RED |
| **T6** | **WUI topic tag editor, card menu "Edit tags" (#3A, phone too per `df5386bf` B / `bdbd5ee3` #3B), any member (`e659ae15` A), existing tag first (#2A), `#name` (#4B), live sync + T6 i18n**: new lazy `TopicTagsBar.vue` (fold + prefix matcher with existing tag first and an explicit "Create tag x" row, near-key rule, free-text add, remove, optimistic rollback, 44 px mobile targets / 16 px input), wire into `TopicPane.vue` and `LiveTopicPane.vue`; `mayEditTopicTags` in `topic-tags.ts` drops the author and role check (place, archive and demo checks stay); add "Edit tags" to `msg-menu.mjs` + `topic-menu.mjs` on desktop **and** phone (`locks.tags` from `mayEditTopicTags`, reason `why.tags_place` only, `CLE-77891` one-shape menu) via `useCardMove.ts` & `MessageCard.vue`; tag text `#name` on header chips, card chips and sidebar rows; the tag page's `+ Filter tag` uses the same matcher; update `tests/unit/topic-menu.test.mjs` and `tests/unit/topic-tags.test.mjs`, and T6's 14 i18n keys across all 19 locales verified with Cloud Translation | `wui/components/TopicTagsBar.vue`, `wui/components/TopicPane.vue`, `wui/components/LiveTopicPane.vue`, `wui/utils/topic-tags.ts`, `wui/utils/msg-menu.mjs`, `wui/utils/topic-menu.mjs`, `wui/composables/useCardMove.ts`, `wui/components/MessageCard.vue`, `wui/components/SidebarTopicTags.vue`, `wui/pages/tag/[slug].vue`, `tests/unit/topic-menu.test.mjs`, `tests/unit/topic-tags.test.mjs`, `csi-spl-wui/i18n/locales/*.json`, `tests/e2e/topic-tags-editor.test.mjs`, `tests/e2e/phone-card-menu.test.mjs` | T3b, T4, T5b | `pnpm run typecheck` + `tests/unit/topic-menu.test.mjs` + `tests/unit/topic-tags.test.mjs` + the fold parity test (Go `search.Fold` cases through the JS port) + `i18n-parity` / `i18n-no-raw-text` / `i18n-untranslated` + `do_spl_lang_review_gct` + `BASE_URL=<bundle> pnpm run test:e2e` (1440 px & 390 px: a non-author `developer` member adds and removes a tag; typing `bugs` with `bug` in use puts `bug` first and `Enter` picks it, "Create tag bugs" makes the new one; `cafe` finds `café`; chips read `#billing`; card menu "Edit tags" on desktop and in the phone sheet opens the pane and focuses the input; disabled `locks.tags` on DM / lobby / archived; live update in sidebar & `/tag/<slug1>,<slug2>`; keyboard `Enter`/`Escape`; 44 px / 16 px phone checks; `tests/e2e/phone-card-menu.test.mjs` green at 360x640 with the entry in the sheet) | Gate the add button on the author again -> the non-author member e2e check fails RED; make `Enter` create the typed slug when a near-duplicate exists -> the `bug` / `bugs` check fails RED; leave "Edit tags" `!touch` -> the phone sheet check fails RED; hide `edit-tags` instead of disabling via `locks.tags` -> `topic-menu.test.mjs` one-shape test fails RED; leave an English string in `bg.json` -> `i18n-untranslated.test.mjs` fails RED |
| **T7** | **User help & keyboard-shortcuts docs**: document topic tags, multi-tag AND filtering (`/tag/<slug1>,<slug2>`, sidebar toggle, header picker), Message-order tie-in, **who may tag: any member who can see the topic** (`e659ae15` A; no author or admin rule), tags written `#name` (#4B), the editor's existing-tag-first and "Create tag x" (#2A), "Edit tags" in the card menu on desktop and phone (`df5386bf` B), tag/tab keyboard shortcuts, and, once their rows land, `tag:` in the search help (T8) and Manage tags (T9) | `wui/public/help-md/message-levels-and-topics.md`, `wui/public/help-md/user-settings.md`, `wui/public/help-md/keyboard-shortcuts.md`, `wui/public/help-md/global-search.md`, `csi-spl-doc/doc/help/keyboard-shortcuts.md` | T5a, T5b, T6 (T8, T9 for their sections) | `do_check_dist_hygiene` + `lint-mdlinks` green; `grep -n "author" wui/public/help-md/message-levels-and-topics.md` names no author-only tag rule; help pages cover tab order, permissions (`e659ae15` A), `#name`, cross-channel multi-tag AND `/tag/<slug1>,<slug2>`, "Edit tags" menu on both, and keyboard shortcuts | Break a relative link in `keyboard-shortcuts.md` -> `lint-mdlinks` fails RED |
| **T8** | **`tag:` operator in the universal search (`bdbd5ee3` #5A, msg `1ca8f2d4`; section 3.6)**: `OpTag` in the grammar catalogue (`Applies: TypeTopic`, value normalised by `NormalizeTopicTag`, folded), the topic search predicate joining `topic_tag_links` / `topic_tags` under the search's read door (channel topics only), the memory matcher, `asYouType` prefix for a last `tag:` term, and the Omnibox offering the workspace's tags as `tag:` values plus its 1 hint key in 19 locales | `api/internal/search/grammar.go` (`OpTag`, the `TopicTagNormalize` hook, version step), `values.go`, `match.go` (`Topic.Tags`), `grammar_test.go`, `api/internal/search/testdata/parse.golden` (only if a parsed AST in it changes), `api/internal/store/search.go` (`init()` sets the hook; `Memory.SearchTopics` fills `Tags`), `api/internal/store/search_postgres.go`, `api/internal/store/search_test.go`, `api/internal/hub/search_test.go` (the version pin), `csi-spl-doc/specs/003-spool-message-bus/contracts/search-v1.md`, `wui/utils/search.mjs`, `wui/composables/useComposerPickers.ts`, `wui/types/mjs-shims.d.ts`, `tests/unit/search.test.mjs`, `tests/e2e/omnibox-tag-values.test.mjs`, `csi-spl-wui/i18n/locales/*.json` | T3b (tags writable by members), T2 | `bash csi-spl-api/src/bash/tests/run-all-tests.sh` + `PRE_PUSH_TIER=full ./run -a do_check_pre_push` (Postgres): `tag:billing` finds the tagged channel topics and no other; `tag:billing tag:q4` equals the `/v1/view/topics?tag=billing,q4` set; `tag:billing OR tag:ops`; `-tag:wip`; `tag:#Billing` == `tag:billing`; `tag:cafe` finds `café`; `tag:bil` as the last term finds `billing`; a topic in a private channel the caller is not in is never a hit; `pnpm run typecheck` + `tests/unit/search.test.mjs` (the Omnibox offers `tag:` and the store's tags) + `BASE_URL=<bundle> node tests/e2e/omnibox-tag-values.test.mjs` (1440 px & 390 px: `/search tag:` lists the seeded tags, `tag:q4` narrows, Tab inserts; an empty tag seed fails RED) + `i18n-parity` + `do_spl_lang_review_gct` | Drop the read door from the `tag:` predicate -> the private-channel topic shows for a non-member and fails RED; leave `search.TopicTagNormalize` unset in `store/search.go`'s `init()` -> `tag:billing` is refused and the grammar test fails RED; leave `Topic.Tags` empty in `Memory.SearchTopics` -> the Memory store finds nothing and the store test fails RED |
| **T9** | **Member tag management: rename, merge, delete (`bdbd5ee3` #1, msg `529cafff`: "Everyone should be able to manage tax [tags], not only the admins"; D11 in 0.4)**: hub `PATCH /v1/topic-tags/{slug}` `{ "slug": "<new>" }` (max body 1 KiB; rename; when `<new>` exists in the workspace it is the merge, same answer either way) and `DELETE /v1/topic-tags/{slug}`, registered by a `routeTopicTagsManage(mux)` beside `routeTopicTags` (`hub/topic_tags.go`) with its own **`OPTIONS /v1/topic-tags/{slug}`** preflight (`topicTagsManagePreflight`, `allowOrigin`, `Access-Control-Allow-Methods: PATCH, DELETE`, the same allowed headers and `Max-Age: 7200` as `topicTagsPreflight`, 2.5), behind steps 1-5 of 2.5 (session, `notes.send`, billing, demo; no admin check); each acts only on the links of channel topics the caller can read, live and archived (D11 "Archived topics"): rename / merge moves them to `<new>` (dropping the old link where the topic already has `<new>`, so the 10-tag cap never grows), delete removes them; links on topics the caller cannot read are untouched; then orphan prune (2.2); one transaction, `topic_tag_stamps` upserted per changed topic in `task_id` order (2.3 lock rule) and the `topic_tags` row of the old slug locked `FOR UPDATE`; one `topic_tags` frame per changed topic via `fanoutTopic`; refusals: `{slug}` or `<new>` that does not normalise `400 bad_tag`, a body that is not that JSON `400 bad_json`, an unknown slug or one on no readable topic (live or archived) `404 not_found`; `<new>` equal to the old slug is a `200` no-op; answers (`200`): `PATCH` `{ "from": "bug", "to": "bugs", "topics": <readable live topics changed>, "archived": <readable archived topics changed>, "set_by": "<id>", "set_at": "<rfc3339>" }`, `DELETE` `{ "removed": "bug", "topics": <n>, "archived": <n>, "set_by": "<id>", "set_at": "<rfc3339>" }`, no "merged" flag; `topic_tags` frames for live topics only. WUI: "Manage tags" as a new row menu on the sidebar Tags tab's rows (`SidebarTopicTags.vue` has none today: a `⋯` button beside the `+`/`✓` toggle, `>= 44 px` on phones) and in the `/tag/<slug>` header; the client methods `renameTopicTag` / `deleteTopicTagEverywhere` live in `spool-client-lazy.mjs`, are listed in `LAZY_METHODS` of `spool-client.mjs`, typed in `wui/types/mjs-shims.d.ts` and mocked in `spool-client-mock.mjs` (for the e2e); Rename (typing an existing tag shows `topic_tags.merge_hint`), Delete with a confirm naming the count; the store reloads on the frames; T9's 10 i18n keys in 19 locales | `api/internal/store/topic_tags_manage.go`, `topic_tags_manage_postgres.go`, `topic_tags_manage_test.go`, `api/internal/hub/topic_tags_manage.go` (handlers, `routeTopicTagsManage`, preflight), `topic_tags_manage_test.go`, `api/internal/hub/view.go` (calls `routeTopicTagsManage` beside `routeTopicTags`), `openapi.json`, `wui/components/SidebarTopicTags.vue`, `wui/components/TagManageDialog.vue` (lazy), `wui/pages/tag/[slug].vue`, `wui/utils/spool-client-lazy.mjs`, `wui/utils/spool-client.mjs`, `wui/utils/spool-client-mock.mjs`, `wui/types/mjs-shims.d.ts`, `wui/stores/topic-tags.ts`, `csi-spl-wui/i18n/locales/*.json`, `tests/e2e/topic-tags-manage.test.mjs` | T3b, T6 (shares `SidebarTopicTags.vue` and `[slug].vue`) | `bash csi-spl-api/src/bash/tests/run-all-tests.sh` + `PRE_PUSH_TIER=full ./run -a do_check_pre_push`: a `developer` member renames `bug` to `bugs` (both in use: every readable topic ends with `bugs` once, cap kept); renames to a new slug; deletes; a tag on a private-channel topic the caller cannot read keeps that link after rename and delete, and the answer and `topics` count are the same as when that hidden topic does not exist; a readable archived topic's link moves too (`archived` = 1, `topics` excludes it, no frame for it); an archived-only slug is renamed (`200`, `topics` 0) and a slug on no readable topic is `404`; `OPTIONS /v1/topic-tags/x` answers `204` with `PATCH, DELETE`; `400 bad_tag` and `400 bad_json`; demo `403 demo_read_only`; two concurrent renames of the same slug serialise; frames reach only sockets that may read each topic; `pnpm run typecheck` + `i18n-parity` / `i18n-untranslated` + `do_spl_lang_review_gct` + `BASE_URL=<bundle> pnpm run test:e2e` (1440 px & 390 px: rename, merge hint, delete confirm, 44 px targets) | Run the rename without the read door -> the hidden private-channel link moves and the test fails RED; answer `409` when `<new>` exists -> the hidden-tag test sees a different answer and fails RED; add an admin check -> the `developer` member's rename gets `403` and fails RED; leave the preflight unregistered -> the `OPTIONS` test gets `405` and fails RED; count archived topics in `topics` -> the live-count test fails RED |

Dependency order: `T1 -> T2 -> T3 -> T4 -> T5a -> T5b` (built), then `T3b -> T6 -> T7`, with `T8` after T3b and `T9` after T6; T7 adds the T8 and T9 help sections when they land (T4 may proceed in parallel with T2/T3 in mock mode once T3's wire contract is locked).

---

## 6. Open questions for the owner

None. The one v0.3 question (D10, "Edit tags" on the phone card menu) was
answered B by poll `df5386bf` (msg `d88df9f7`, 2026-11-26T05:11:19Z) and again
by `bdbd5ee3` #3 (msg `1ca8f2d4`); v0.4.0 folds it (0.3 D10, 0.4, 3.2, 3.4,
row T6). D11 (member tag management acts within the topics the caller can
read) is a spec decision taken to keep D2's private-channel rule under the
owner's answer P1; a reviewer who reads P1 otherwise raises it with the
dispatch holder, not the owner directly.

---

## 7. Review log

### 7.1 v0.2 (folding `c-750` claude R7 review of `9920e6d74`, msg `2e7461d8`)

| Finding | Resolution | Section |
|---|---|---|
| **W1** `channelmove` `Moved` breaks `topic_tag_links` FK / slug uniqueness; `topic_tags` class unnamed | Classified `topic_tags` as `NotChannel`, `topic_tag_links` as `Rewritten` with `<DST>` slug-remap upsert + orphan prune, `topic_tag_stamps` as `Moved`; added remap test & red control in T1 | 2.2, 5 (T1) |
| **W2** Build rows omitted dependencies on open owner questions Q1-Q6 | Stated Option A baseline in section 5 header and listed Q1/Q2/Q3/Q4/Q6 per row (plus Q5 for whole plan) in `Depends on` | 5 |
| **W3** T5/T6 shipped WUI strings before T7 added locales & ran Cloud Translation | Split locale keys into T5 (8 keys) and T6 (10 keys), each running i18n unit gates + `do_spl_lang_review_gct` before landing; T7 holds help & shortcuts docs | 3.5, 5 (T5-T7) |
| **W4** T1 omitted `store/topic_merge_postgres.go` (`MergeTopic :29`) and had no deterministic cap-10 rule | Cited `topic_merge_postgres.go:29`, added it to T1 files, and specified deterministic merge rule (B keeps all existing tags; remaining slots filled from A by `added_at ASC, slug ASC`) + test | 2.2, 5 (T1) |
| **N1** Measured sha `3582fc44b` vs parent `d5a2422f4` | Updated measured sha to `d5a2422f4` | Header, 1, 2.1 |
| **N2** `tabForPath` and `chatKind` `/tag/` rules read as already present | Explicitly marked both as absent on `d5a2422f4` and added by T4 (`setLinkOpenHook` by T5) | 1.2, 3.1, 3.4, 5 (T4, T5) |
| **N3** Wrong path `csi-spl-doc/doc/md/keyboard-shortcuts.md` | Replaced with verified `csi-spl-doc/doc/help/keyboard-shortcuts.md` and `wui/public/help-md/keyboard-shortcuts.md` | 1.6, 3.4, 5 (T7) |
| **N4** No NFC normalization or `\p{Mn}` / Turkish `İ`/`ı` handling | Added NFC before & after `strings.ToLower`, allowed `\p{Mn}` after `\p{L}`/`\p{Mn}`, added `e\u0301`/Turkish `İ`/`ı` test in T1 | 2.3, 5 (T1) |
| **N5** Unspecified locks for 10-tag cap race and orphan-prune vs `POST` race | Specified `topic_tag_stamps` `INSERT ... ON CONFLICT DO UPDATE` row lock per topic and `topic_tags` `FOR KEY SHARE` (`POST`) vs `FOR UPDATE` (`DELETE` prune) + concurrency tests in T1 | 2.3, 5 (T1) |
| **N6** Ambiguous CORS preflight vs shared `topicPreflight` | Specified dedicated `topicTagsPreflight` (`POST, DELETE`) leaving `topicPreflight` untouched | 2.5, 5 (T3) |
| **N7** Missing lifecycle rules for `PromoteMessage` and `MoveMessage` | Added explicit rules citing `topic_promote_postgres.go:25` (new promoted topic starts untagged; moving a single message does not transfer tags) | 2.2 |
| **N8** `rls_test.go` `TestRLSCoversEveryTenantTable` auto-discovers tables | Clarified auto-discovery (`:103-133`) vs optional `rlsTables` (`:68-99`, `TestRLSControl` `:169-178`) | 2.2 |

### 7.2 v0.3 (folding owner answers to form `115fd5b2`, msg `0644beae-1d7d-429a-a721-29afa2230e30`, 2026-11-25T21:15:32Z)

| Answer / Check | Resolution | Section |
|---|---|---|
| **#1A** Channel topics only | Locked `409 not_a_topic` on DMs & lobby; `ViewTopicTags` and tag-filtered `ViewTopics` enforce `channel IS NOT NULL`; cleared Q1 from T2/T3 | 0.2, 0.3 (D6), 2.4, 2.5, 5 (T2, T3) |
| **#2A** Always lowercase | Dropped redundant `name` column from `topic_tags` (`slug` is the single canonical NFC lowercase identifier); cleared Q2 from T1/T4 | 0.2, 0.3 (D3), 2.1, 2.3, 2.5, 5 (T1, T4) |
| **#3A** Header + "Edit tags" in card menu; read-only chips on cards | Explicitly forbade inline `+` button on feed cards; wired `edit-tags` into `msg-menu.mjs` + `topic-menu.mjs` (`locks.tags`, `CLE-77891` one-shape menu; desktop-only `!touch` recorded as spec decision **D10** to keep `phone-card-menu.test.mjs` green at 360x640), `useCardMove.ts`, `MessageCard.vue`, `topic-menu.test.mjs`, and T6 i18n (13 keys) | 0.2, 0.3 (D10), 3.2, 3.5, 5 (T5b, T6) |
| **#4B** Multi-tag AND filter in v1 | Replaced single `TopicQuery.Tag` with `TopicQuery.Tags []string` (1..10 tags, `?tag=a,b` and repeated `&tag=`, SQL `count(*) = $tag_count`, `late = false` in `headWalkSQL`); added `readDelta` full-page fallback when `len(sq.Tags) > 0`; specified `/tag/<slug1>,<slug2>`, sidebar `+`/`✓` toggle (`Ctrl`/`Cmd`+click), header active-tag filter bar + `+ Filter tag` combobox, live `every()` check, and T5 i18n (15 keys) | 0.2, 0.3 (D8), 2.4, 2.5, 2.6, 3.1, 3.3, 3.4, 3.5, 5 (T2-T5, T7) |
| **#5A** WUI-only in v1; CLI + MCP in Phase 2 | Locked v1 scope to T1..T7 (no T8); updated Phase 2a to match multi-tag AND `Tags []string` and Phase 2b to respect `card.TypedBy == ""` | 0.2, 0.3 (D7), 4, 5 |
| **#6A** Terminal-typed author (`typed_by`) | Verified `EditableMessage.TypedBy` (`store/message_edit.go:63`) is unread in `Postgres.GetEditable` (`:30-44`) and `Memory.GetEditable` (`:127-133`) on `bfdbd57d5`: added `GetEditable` population + test in T2, dedicated `mayTagTopic`/`tagTopicAuthor` in T3 (leaving shared `mayChangeTopic` callers untouched), and `typedByAuthor(opener).id` in WUI T4/T6 | 0.2, 0.3 (D9), 1.5, 2.4, 2.5, 3.2, 5 (T2-T4, T6) |
| Section 6 cleared | Removed all 6 answered questions; zero remaining owner blockers | 6 |

### 7.3 v0.3 R7 review fold (`c-821` claude review of `f0167d212`, msg `469aa4ea`)

| Finding | Resolution | Section |
|---|---|---|
| **W1** Desktop-only `"Edit tags"` attributed to owner #3A; 3.4 contradicted 3.2 with a phone bottom-sheet alternative | Recorded desktop-only (`!touch`) card-menu `"Edit tags"` as spec design decision **D10** (citing spec 182 L3 `msg-menu.mjs:90,155` and `phone-card-menu.test.mjs`); left #3A wording verbatim; removed the contradictory phone bottom-sheet alternative from 3.4 so phones have one design (`TopicTagsBar` in level 3's open topic header); added 1 poll-ready open question for D10 in section 6 (for T6) | 0.2, 0.3 (D10), 1.6, 3.2, 3.4, 5 (T6), 6, 7.2 |
| **N1** `store/message_edit.go:60-62` comment states `"the edit read leaves it """` | Added comment update to section 2.4 and row T2 scope | 2.4, 5 (T2) |
| **N2** T5 was the largest WUI row (sidebar + `/tag` page + chips + 15 keys) | Split T5 into sequential **T5a** (sidebar tabs, `SidebarTopicTags.vue`, `useSidebarRowKeys.ts`, 7 keys) and **T5b** (`/tag/[slug]` page, filter bar, `MessageCard.vue` chips, 8 keys) | 3.1, 3.5, 5 (T5a, T5b, T6, T7), 6 |
| **N3** `setLinkOpenHook` sits at `ChannelSidebar.vue:804` (`:805` is the regex line) | Updated citation to `ChannelSidebar.vue:804-805` | 3.1, 5 (T5a) |

### 7.4 v0.3.2 (R7 `c-137` finding N4, FAIL `4e8a01de` on SPL-6898)

| Finding | Resolution | Section |
|---|---|---|
| **N4** 2.3 "Case" row said `strings.ToLower("İ")` yields `i\u0307`; Go returns `"i"`, as the hub test asserts | Corrected the row to `strings.ToLower("İ")` == `"i"` (no U+0307) and `strings.ToLower("ı")` == `"ı"`, kept the Turkish `İ` / `ı` test requirement, named `api/internal/store/topic_tags_test.go` the reference; 7.1 row N4 does not repeat the claim, left as is | 2.3 |

### 7.5 v0.3.3 (owner msg `96b28f4b`, t1 `ec5e6237`, 2026-12-01: the label is simply "Tags")

| Change | Resolution | Section |
|---|---|---|
| The owner: "rename the topic tags label in the ui , it should be simply tags , because later one we will add them to the issues and the lanes etc." | Tab 2 reads **Tags** and the tab list's `aria-label` reads "Channels or tags", in all 19 locales (`sidebar.topic_tags`, `sidebar.channels_tabs_label`); the i18n keys, the `/tag/` routes and the API fields keep their names; the tab's help text is unchanged. Where this spec still says "Topic tags" it names the feature, not the label. Row SPL-7044; `tests/e2e/topic-tags-sidebar.test.mjs` asserts both strings | 3.1 |

### 7.6 v0.4.0 (owner polls `bdbd5ee3`, `e659ae15`, `df5386bf`; lane `c002-s196-owner-tag-answers-fold`, SPL-7113; Refs SPL-6524)

| Answer | Resolution | Section |
|---|---|---|
| `e659ae15` A, any member who can see the topic (msg `508bf438`) | `dece6b4a` #1B superseded; WUI editor and menu lock without author or role; new row T3b; T3 / T4 marked built with their superseded part; T7 help text; the 2.5 who-check text is lane T3b's (`c002-s196-t3b-hub-any-member-tags`), held to one wording with this fold | 0.4, 1.5, 1.6, 3.2, 4, 5 (T3, T3b, T4, T6, T7) |
| `bdbd5ee3` #1, everyone manages tags (msg `529cafff`) | Spec decision D11 (within the topics the caller can read); new row T9 (rename, merge, delete; hub + WUI) and its 10 keys | 0.4, 3.5, 5 (T9), 6 |
| `bdbd5ee3` #2A, existing tag first, "Create" explicit (msg `1ca8f2d4`) | Editor matcher, near key, "Create tag x" row, `topic_tags.create` key | 0.4, 3.2, 3.5, 5 (T6) |
| `bdbd5ee3` #3B and `df5386bf` B, phone card menu too | D10 superseded; "Edit tags" on desktop and phone, fit kept by `phone-card-menu.test.mjs`; section 6 emptied | 0.3, 0.4, 3.2, 3.4, 5 (T6), 6 |
| `bdbd5ee3` #4B, `#name` | Tag text `#name` on header chips, card chips, sidebar rows; `/tag/` title unchanged | 0.4, 3.2, 5 (T6, T7) |
| `bdbd5ee3` #5A, `tag:` in `/search` | New section 3.6 and row T8 | 0.4, 3.5, 3.6, 5 (T8) |

The panel page ([tag-ux-panel-2026-12-01.md](tag-ux-panel-2026-12-01.md))
goes to v1.2 with an "Owner answers" section at its top.

### 7.7 v0.4.1 (R7 `a-130` agy FAIL on `4a1bed92c`, msg `87b80067`)

| Finding | Resolution | Section |
|---|---|---|
| **W1** T8: `store` imports `search`, so the grammar cannot call `NormalizeTopicTag`; missing files | `search.TopicTagNormalize` hook set in `store/search.go` `init()` (the `IssueStatusNormalize` pattern); `search.Topic.Tags` filled by `Memory.SearchTopics`; files add `store/search.go`, `useComposerPickers.ts`, `mjs-shims.d.ts`, `hub/search_test.go` (version pin), `search-v1.md`; two red controls | 3.6, 5 (T8) |
| **W2** T9: no preflight, route file, `DELETE` body, `PATCH` refusals, WUI client entries | `OPTIONS /v1/topic-tags/{slug}` (`PATCH, DELETE`), `routeTopicTagsManage` called from `hub/view.go`; both `200` bodies; `400 bad_tag` / `400 bad_json`; `LAZY_METHODS`, shims and mock; tests + red controls | 5 (T9) |
| **W3** D11 / T9: archived topics vs counts and `404` | Pinned: the change also moves readable archived links; `topics` and the confirm `{n}` count live topics only (2.4), `archived` counts the rest; `404` only when no readable live or archived topic has the slug; frames for live topics only; not a 2.5 per-topic write, so no `409 topic_archived` | 0.4 (D11), 5 (T9) |
| **N1** 0.2 #5 "no T8 in v1" | Note: CLI/MCP still has no row; T8 / T9 are other rows | 0.2 |
| **N2** sidebar row text; icon beside `#name` | 3.1 notes the `#name` change; the `#` replaces the tag icon on chips and sidebar rows | 3.1, 3.2 |
| **N3** per-lane rule and the chip's accessible name | T8 and T9 in the per-lane rule; `topic_tags.chip_aria` added (T6: 14 keys) | 3.2, 3.5, 5 (T6) |
| **N4** G6, 3.2 heading, Phase 2b | `global-search.md` in G6; heading names the v0.4.0 answers; Phase 2b rule marked to decide again | 1.6, 3.2, 4 |
| **N5** grammar version pin, golden | Folded with W1 (`hub/search_test.go`, `search-v1.md`; `parse.golden` only if an AST changes) | 3.6, 5 (T8) |
| **N6** T9 row menu; split | The row menu is named as new; T9 stays one row (the reviewer called the split optional) | 5 (T9) |

## 8. DELTA v0.5: global tags (SPL-7387)

Owner HUM-10, t1 `da6aac64` (2026-12-06, 07:39..07:40Z): "Tags should be
global." ... "we have tags also on the issues. Those should be combined into
one structure, one table structure." ... "the search should be able to find
any of the documents by using the tag:tag -name function in the search
omnibox." Qto doc tags: "for now, do not add this UI and functionality"
(a separate discussion, opened by c-002).

### 8.1 One table

- The one structure is rdb 0328's: `topic_tags` is the workspace's tag list,
  `topic_tag_links` one row per (object, tag). An object is named by its
  `task_id`: a topic and a discussion are topics, and an issue is named by
  its discussion's `task_id` (`issues.task_id`, unique per workspace), so an
  issue's tags and its discussion's tags are one set.
- rdb `0371_global_tags.sql` (forward-only, idempotent):
  `issue_label_tag_slug(label)` maps a label id to the tag slug (a run of `-`
  folded, a trailing `-` trimmed); the backfill links every label of every
  issue row (live, archived, deleted) and refuses the file when any
  (issue, label) pair is left without a link; the `issue_tags_sync` trigger
  (`AFTER INSERT OR DELETE OR UPDATE OF labels, tenant_id, task_id ON
  issues`) keeps the links equal to `issues.labels` on every later write,
  whatever writes it. A dropped label unlinks, and its tag is pruned under
  the 2.3 lock order when nothing links it. The Memory store's twin is
  `syncIssueTagsLocked` (`store/topic_tags.go`), called by `CreateIssue` and
  `UpdateIssue`.
- Kept as they are: `issues.labels` and `issue_labels` (name, colour). The
  issue pages, `label:` and the label catalogue read them unchanged; the
  links are the cross-kind index `tag:` reads. Retiring `issues.labels` as a
  store of its own is a later row, not this one.
- Also kept: `topic_labels` / `message_labels` (rdb 0361, spec 187 D19,
  grammar 1.9 `label:`), which put a label of the issue label catalogue on a
  topic or a message. `label:` reads those rows; `tag:` reads the tag links.
  Folding the two is not this row.
- A Qto document joins later (`object` = the document id, then a `kind`
  column). Nothing for it now.

### 8.2 `tag:` in the search (grammar 1.11)

- `tag:` (`search.OpTag`), `Applies: topic, issue`; the value goes through
  `store.NormalizeTopicTag` by the hook `search.TopicTagNormalize` (3.6).
  With no `type:`, a `tag:` term searches topics AND issues (an
  operator-only query otherwise keeps issues out, SPL-7188).
- Topics: `topicLeaf` matches `t.task_id` in the tag's links; a top-level
  `tag:` also narrows the live rows to the tagged tasks before the
  aggregate. Memory: `search.Topic.Tags`.
- Issues: the hub's issue section reads the issues' links with one
  `TopicTagLinks` call, only when the query has a `tag:` term
  (`Query.HasTag`); `search.Entity.Tags`.
- WUI: `tag:` is in the fallback catalogue and `ensureSearchOperators`;
  after `tag:` the omnibox offers the workspace's tags from the tag store
  (read once, on the first `tag:` token). Not done: a prefix match while
  typing (3.6), and tags carried only by issues are not offered (the
  `/v1/view/topic-tags` counts skip issue discussions, 2.4).
- Tests: `store/global_tags_test.go` (memory + Postgres: the trigger, the
  backfill run twice, `tag:` on topics), `search/tag_test.go`,
  `hub/search_tag_test.go` (one `tag:billing` finds the topic and the issue;
  red on `origin/master`: `tag:` there is an unknown operator searched as
  text), `wui tests/unit/search.test.mjs`.

## 9. DELTA v0.6: Qto documents and calendar entries (SPL-7830)

Owner HUM-10, t1 `da6aac64` (2026-12-13, msgs 711c4a61, 57934383): "Issues,
discussions, QTO docs, everything, calendar entries, even notes, albeit the
notes do not have tags yet." ... "Calendar entries, everything". It replaces
the section 8 "for now, do not add this UI and functionality" on Qto docs.

### 9.1 The kinds

The objects the hub stores that a person opens as a page, measured on
`origin/master` `6a177af43`:

| kind | store | tags |
|---|---|---|
| topic, discussion | `topic_tag_links` (rdb 0328) | sections 2, 3 |
| issue | `issues.labels`, synced into the links (rdb 0371) | section 8 |
| Qto document | `workspace_doc` | **9.2** |
| calendar entry | `calendar_events.tag_ids`, its own catalogue (rdb 0296, spec 097 section 11) | **9.3** |
| note | `personal.notes`, the person's realm, no workspace (rdb 0225) | **9.5**: waits on the owner |

Left out: messages (part of a topic; `label:` covers them, rdb 0361),
channels (a container), people, members, agents and boxes (entities, not
documents), files, expenses and releases (machine records), goals (not
named by the owner).

### 9.2 One table, a kind column (rdb 0383)

- `topic_tag_links.kind`: `topic` (the default: a topic, a discussion, an
  issue), `doc` (`workspace_doc.id`) or `event` (`calendar_events.event_id`).
  `task_id` keeps its name; it holds the object's id. No second table.
- Every topic read joins a topic's own `task_id` (messages, issues), which
  no doc or entry id is, so the topic counts (2.4) and lists are unchanged.
  Each topic read and cap count also names `kind = 'topic'` (R7 of SPL-7830:
  cheap safety should an id ever be shared); the doc and entry reads name
  theirs (`TestTopicReadsNameKindTopic`). The topic writes do too: a merge
  (2.2) caps, copies (each row keeping its kind), locks and deletes only the
  source's and target's topic links, and a topic tag remove, a topic delete
  and a channel move's topic delete take only kind `topic`; the doc and
  entry cap counts their own kind (`TestTopicMergeNamesKindTopic`). The
  prune check stays kindless: a tag any object still links stays.
- A document's tags: `store.ObjectTagStore` (`AddObjectTag`,
  `RemoveObjectTag`, `ObjectTagLinks`; Memory and Postgres), the topic
  writes' lock order (2.3) and cap of 10. Postgres checks the document in
  the workspace's scope with the caller's human (rdb 0256), so a document
  locked to another person is `ErrNotFound`.
- `doc_tags_drop` (AFTER DELETE ON `workspace_doc`): the document's links and
  lock row go, and the tags nothing links any more are pruned
  (`tag_prune_unlinked`, the 2.3 order).
- A channel move (spec 169) carries a moved document's links to `<DST>` by
  slug before the source delete (`mvCopyDocs` -> `remapTopicTagsTx`, which
  keeps each link's kind); the catalogue's `topic_tag_links` refs name
  `@docs` and `@events`.

### 9.3 Calendar entries: their calendar tags, joined

- An entry's tags stay its calendar tags (catalogue, colours, order, spec
  097 section 11). Each one whose name is a tag slug
  (`calendar_tag_slug`, the 2.3 rule without combining marks; Memory:
  `store.CalendarTagSlug`) is a link of kind `event`.
- `calendar_event_tags_sync` (AFTER INSERT, DELETE, UPDATE OF `tag_ids`,
  `tenant_id`, `event_id`) makes the entry's `event` links equal to its
  `tag_ids`' slugs, whichever writer (the hub, the Google import, a channel
  move); `calendar_tag_rename_sync` re-links the entries of a renamed tag; a
  tag delete strips its id from the entries, which syncs them. A trashed
  entry keeps its links (an issue keeps its, too); the search never shows
  it. The backfill links every tagged entry and refuses the file when a pair
  is left without a link.
- Memory reads an entry's links from its calendar tags at the read
  (`calendarEventLinksLocked`), the same answer.
- **The editor is not here**: the hub has no tag route or field on an entry
  yet (spec 097 rows T4, T5) and the WUI no picker or chips (T9..T11).
  Calendar entries become taggable in the UI only with spec 097 T4/T5; that
  row is filed on its own (dispatch holder, 2026-12-13). Once it lands, its
  tags reach `tag:` with no change here.

### 9.4 Hub, search and WUI

- `GET /v1/workspace/doctree/{doc}/tags` (`docs.read`), `POST .../tags`
  `{"tag"}` and `DELETE .../tags/{slug}` (`docs.write`), behind the doc
  tree's door (`docTreeCaller`: a member with the grant or an agent token);
  404 for a locked document of another person and for another workspace's;
  a repo doc (`fs=repo`) carries none (403 `repo_docs_untaggable` on a read,
  the doc tree's `repo_docs_read_only` on a write). `hub/wsdoc_tags.go`.
- An agent uses the same routes (SPL-9483): `spool doctree tags <doc>` reads,
  `tag-add <doc> <tag>` and `tag-remove <doc> <slug>` write, each printing the
  hub's JSON. A tag the document already has (or, on a remove, has not) is no
  error and changes nothing; a refusal exits non-zero with the hub's status
  and code (`400: too_many_tags`). `do_spl_desk_doctree` runs `tags` as a
  read and the two writes as a dry run unless `DRY_RUN=0`.
- Grammar 1.12: `tag:` applies to `doc` and `calendar` too; with no `type:`,
  a `tag:` query also searches the calendar (an opt-in section otherwise).
  Docs: `docLeaf` matches the root section of a document linked to the tag
  (one hit per document), through the docs section's own door (`docs.read`,
  the reader's human). Calendar: a top-level `tag:` narrows the store read
  (`CalendarQuery.Tags`); any `tag:` reads the page's tags once for the
  filter (OR, `-`), through the calendar search's own audience filter.
- WUI, Qto documents (SPL-8073, owner HUM-10, t1 `3f348d54`, msgs 1f8f916a,
  d7b80cc2, 44842c70, 2eefa6bc, 58425d50): the document page's bar, the one
  with the contents toggle (the book), holds from the left the new-document
  plus, then `+T`; the contents toggle and the file menu stay at the right.
  The plus is the channel header's new-topic plus and `+T` the topics' own
  (3.2), one component each (`HeaderPlusButton.vue`, `TagAddButton.vue`).
  - The tags are hidden until `+T`. It shows the document's tags as chips with
    an add field and a remove button on each chip (the topic chips' look and
    rules: lower case, at most 10, `#` stripped); with text in the field it
    saves that tag and keeps them open, with none it hides them, and so does
    Escape. +T and Enter empty the field whatever the outcome (saved, a word
    the rule refuses, a tag the document has, a refusal of the hub), so the
    next +T always hides the tags, as on a topic (SPL-9047). A chip opens the search `tag:<slug>`. Loaded lazily, off the home
    chunk. The field has no suggestion list, unlike a topic's.
  - Their slot is one fixed row (2rem; 48 px on a phone, for 44 px taps; more
    chips scroll sideways) hung under the bar, over the document, outside its
    flow. So neither opening them, nor the late chunk, nor the tags arriving
    move a deep link's landed heading (R7 of SPL-7830: it ended 39.6 px under
    the header), and they show wherever the document is scrolled.
  - The bar is 0.8x its former height: 69 to 55 px on a desktop, 45 to 36 px
    on a phone. 36 px is lower than a 44 px tap, so on a phone each button
    keeps its 44 px box, which hangs under the bar. A phone's list of
    documents keeps its floating + (SPL-992) and its own header height.
  - Tests: `tests/e2e/docs-head-bar.test.mjs` (order, look, height, taps,
    `+T`), `tests/e2e/doc-tags.test.mjs` (the tags, the landing).

### 9.5 Notes (waits on the owner)

A note is its writer's own, outside every workspace (rdb 0225: no tenant
column, RLS refuses any workspace scope), and the one table is per
workspace, its tag list shown to every member. The dispatch holder asked
the owner (t1 `da6aac64`, post `8cc19198`): A, the recommendation, tags in
the person's realm with the same rule, chips and `tag:`, seen only by the
writer; B, the workspace table of the workspace a note is tagged from.
Nothing is built until the answer.

### 9.6 Tests

| test | proves | red control |
|---|---|---|
| `store/object_tags_test.go` `TestDocTagsAddRemove` (Memory + Postgres) | add, cap, remove, kind kept apart, no cross-workspace read or write | no build on master; no kind written: no doc read |
| `TestDocTagsFollowTheDoc` (Postgres) | a locked doc is another person's 404; a deleted doc's links, stamp and lone tag go | `doc_tags_drop` dropped: 2 links, 1 stamp, the tag stays |
| `TestEventTagsJoin` (Memory + Postgres) | create, patch, rename, tag delete keep the links equal | `calendar_event_tags_sync` dropped: `created: []` |
| `TestGlobalTagsDocsEventsBackfill` (Postgres) | the backfill, applied twice | its INSERTs removed: the file's own check raises |
| `TestCalendarTagSlugTwins` | Memory's slug rule is the SQL one | |
| `hub/object_tags_test.go` `TestDocTagsDoor` (Postgres) | the routes, the lock, the agent, another workspace, `tag:` in the docs section per reader | no routes on master |
| `TestSearchTagFindsDocsAndEntries` (Memory + Postgres) | `tag:` reaches the calendar with no `type:`, private entries only for their people, rename | master: no calendars section |
| `search/tag_test.go` | the 1.12 types | |
| `cmd/spool/doctree_tags_test.go` `TestDocTreeTags`, `TestDocTreeTagsRefused` | the CLI verbs: add, add twice, remove, read back; a refusal's code and exit | master: unknown doctree verb |
| `csi-spl-orc/src/bash/tests/doctree-tag-verbs.tst.sh` | the desk action: the read, a dry run writes nothing, another agent's seat refused | master: not a doctree verb |
| WUI e2e `doc-tags.test.mjs` | add and remove a doc tag, the chip's `tag:` search hit, 1440 and 390 | |

<!-- version: 0.6.1 · updated: 2026-12-18 · last-edit: 2026-12-18T17:00:00Z -->
