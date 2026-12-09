# Left panel list tabs: Channels, Tags, Recent (SPL-7385)

Issue SPL-7385, epic SPL-2403. Owner HUM-10, t1 4aebdaf5 (2026-12-06):

- 11:46Z: "There should be three tabs on the left panel for discussions,
  channels, tags, and recent. Recent should be defined by the most visited
  topics that particular user has visited during today's usage."
- 11:47Z: "Actually, not today's, but the last 24 hours: just the last 24
  hours' most visited topics."
- Poll 325d9800, answer **A** (18:36Z, msg db3bcad1): "Three: Channels |
  Tags | Recent". It replaces an earlier answer B (four tabs with
  Discussions); the newer answer wins.

## 1. What the reader sees

The head of the Channels list shows three tabs, in the owner's order;
Channels is the one selected first:

| tab | shows |
|---|---|
| Channels | the channel list, as before |
| Tags | the topic tags, as before (spec 196 3.1) |
| Recent | the topics this reader opened most in the last 24 hours, most opens first |

- The Direct messages list stays its own rail section, with no tab strip.
- The tab last picked is remembered per user and per workspace, on the hub
  (section 2.1), so it follows the reader to another device. A page that names
  its place (a channel, a tag) still opens its own tab; a tab the reader
  clicks before the preference arrives is kept.
- Recent: each row is a topic title and how often it was opened; a click
  opens the topic. A topic the reader may no longer read is left out.
- WAI-ARIA tabs, roving tabindex: Left / Right move between the tabs, Home /
  End go to the ends. The same strip on a phone and on a desktop.

## 2. The hub

### 2.1 The remembered tab

`list_tab` is a personal preference, per workspace, kept only in the
membership override (rdb 0078 `tenant_memberships.settings`, like
`page_size`): `PUT /api/v1/auth/preferences {"list_tab": "<tab>"}` with one of
`channels`, `tags`, `recent`, or null to clear it. Anything else
is `400 unsupported_list_tab`. `GET /api/v1/auth/session` and the native login
answer it, null when never picked (the WUI then opens Channels). Code:
`csi-spl-api/src/go/spool-hub-api/internal/auth/list_tab.go`.

### 2.2 Topic opens and Recent

rdb 0363 `topic_visits`: one row per open of a topic by a member (tenant,
member, task uuid, time), with the 0098 RLS shape. A write deletes that
member's rows older than 24 hours, so the table keeps one day of opens.

- `POST /v1/me/visits {"task_id": "<topic uuid>"}` records one open; a
  task_id that is not a uuid is `400 bad_task_id`. One member records at
  most 600 opens an hour in a workspace; past that the answer is
  `429 rate_limited` with `Retry-After`, and nothing is stored.
- `GET /v1/me/visits` answers the member's topics of the last 24 hours.
- Both answer `{"topics": [{"task_id", "visits", "last_at"}]}`: at most 20,
  most opens first, then the latest open, then the task id.

The WUI records an open when a topic is opened in a pane (the channel and
direct message pane, the Flow pane, `/t/<topic>`); re-showing the topic
already open is not a new open. Titles come from `POST /v1/view/previews`,
whose door leaves out a topic the reader may not read.

Code: `internal/store/topic_visits.go`, `internal/hub/topic_visits.go`.
Tests: `TestRecentTopicsLast24Hours` (memory and Postgres),
`TestTopicVisitsDoor`, `TestListTabPreferenceDoor`, `TestParseListTab`,
`TestPreferencesListTab`.

## 3. The WUI

- The strip: `csi-spl-wui/src/components/ChannelSidebar.vue` (the Channels
  head), its state and keys `src/composables/useSidebarListTabs.ts`; the tab
  names and the mock's ranking `src/utils/recent-topics.mjs`.
- Recent: `src/components/SidebarRecentTopics.vue`, mounted the first time
  the tab opens (as Tags); its rows `src/composables/useRecentTopics.ts`.
- Recent loads only when its tab is first clicked (owner form 90ead457,
  answer B): its chunk is prefetched at idle, never modulepreloaded; its
  words (`recent_tab.*`) and its hover help (`SidebarRecentTip.vue`) wait
  for the on-demand catalogue (`ON_DEMAND_COMPONENTS` in
  `src/utils/i18n-first-screen.mjs`), with a short "Loading" in the panel
  until they are in. Each of the two gates on a key only it quotes; the
  sidebar names no `recent_tab.*` key, since a key named there would be put
  in the home page's catalogue (`tests/unit/i18n-split.test.mjs`). The help
  is built on the tab's first hover or focus; the stores load the visit hook
  (`src/utils/topic-visit.ts`) with `import()`.
- Tests: `tests/unit/recent-topics.test.mjs`; e2e
  `tests/e2e/left-panel-list-tabs.test.mjs` (1440 px and a 390 px phone: the
  three tabs in order, Recent's ranking and its 24 hour cut, a row opens its
  topic and counts, the picked tab survives a reload, and no first-screen
  chunk of `/` or `/200.html` holds Recent's code or words) and
  `tests/e2e/topic-tags-sidebar.test.mjs` (the strip's keys).
