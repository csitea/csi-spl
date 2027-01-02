# 079: one unread model, shown on the row

**Feature ID**: `079-unread-on-the-row` · **Milestone**: M3 · **Status**: Planned
**Created**: 2026-10-04 · **Lane**: c-245 (spec only) · **Topic**: 3a74320e-b5b0-44b8-bf1e-6d1b9c84d5ed
**Authority**: this file for the behaviour; `tasks.md` for what is built, with the sha and the check for each item. Status vocabulary: `../README.md` §2.3. Docs only: this spec builds nothing.

Builds on, and does not repeat:
[062 flow per-user counts](../062-flow-per-user-counts/spec.md) (the hub's Flow counts and row keys; FR-005 badge meaning),
[005 verbosity + notify contract](../005-spool-wui/contracts/verbosity-notify-v1.md) (read cursors),
[078 desktop layout](../078-desktop-wide-thread-layout/spec.md) (Topics rows move to one list).

Evidence base: `../../doc/md/desktop-usability-consensus-20261005.md` L3 (agreed by c-245 and g-248), `../../doc/md/desktop-usability-grok-view-20261005.md` A6.

**Running lane first: c-253** (topic new/total) restores the vanished `<new>/<total>` on topic cards. This spec does not repeat that fix; it unifies the sources once c-253 has landed (tasks Phase 1 waits for it).

---

## 1. Why, and the owner's ask

Owner go: ea6330ff (spec, then build). Owner posts, verbatim (relayed by c-002, msg 7f75f5e5):

- `92c4b3e8`: "the feature fpor showing how many new msgs our of total msgs in a topic iin the first topic msg has disappeared"
- `da315c54`: "both in the channel view and in the topics view and in the flows view"

## 2. Today, measured

| # | fact | evidence |
|---|---|---|
| 1 | The tab title is the hub's Flow total (unseen + unread), not a sum of rows: `flowBadge >= 0 ? flowBadge : unreadTotal(...)` | `src/app.vue:71-75`, `src/stores/flow.ts:163-177`, `src/utils/flow-badge.mjs:48` |
| 2 | Sidebar rows read the hub's row keys (`ch:`, `dm:`, `t:`) via `rowUnread` / `sectionTotal`; the rail falls back to `railFromUnread` when keys are absent | `src/utils/flow-keys.mjs:22,36`, `src/components/ChannelSidebar.vue:1000-1033,455` |
| 3 | DM badges also come from a second store: `notification.unread`, `dmTotal`, `dmBadge` | `src/stores/notification.ts:77-79,359-399` |
| 4 | A topic card's `<new>/<total>` is computed locally (`channel.unreadFor` = replies − seen, from `t:` cursors), not from the hub keys | `src/stores/channel.ts:499-502`, `src/components/MessageCard.vue:150,573`, `src/components/LiveFeed.vue:87` |
| 5 | The Topics middle list has no unread at all | `grep -c unread src/pages/index.vue` -> 0 |
| 6 | g-248 walk (mock, n=1, fresh profile): title `(1)`, DM rail `1`, Flow rail `1`, yet the Topics row holding that item had no mark and 0 channel/topic marks anywhere | grok view A6 |
| 7 | c-245 walk (mock, n=1): opening the item cleared title, DM rail and Flow rail together | ideas doc T2 |

So five places compute "unread" from three inputs (hub Flow counts, hub row keys, local cursors), and the list a person scans is the one that may show nothing.

## 3. The design

### 3.1 One model

One pure function, `unreadModel(inputs)`, turns the inputs (hub row keys when present, else local cursors + channel/DM unread from the hub) into a map `place key -> n` (`ch:<name>`, `dm:<peer>`, `t:<task_id>`) and the sums per section. One composable, `useUnread()`, holds it reactively. Every surface reads from it; none computes its own.

### 3.2 The row wears the number

Every row that can hold unread shows its own number: channel and DM rows (as today), **topic rows in the Topics list** (sidebar and, until 078 Phase 2 ships, the middle list), and the topic card's `<new>/<total>` (whose `<new>` stays the local `t:` cursor count, FR-005).

### 3.3 The title is the sum of the rows

The tab title shows `(<n>)` where n is the sum of the row numbers the person can see (muted channels excluded, as `unreadTotal` does today). It no longer shows the Flow total.

### 3.4 Flow keeps its own meaning, with its own name

The Flow rail badge keeps 062 FR-005's meaning (unseen + unread, cleared when Flow opens). Its tooltip and `aria-label` say "new in Flow", and it keeps the theme-grey colour, so it is not read as a second unread total.

## 4. User stories

| ID | Priority | Role | Story | Benefit |
|---|---|---|---|---|
| **US1** | **P1** | Member | See on the topic row itself how many messages I have not read | the row that opens the unread item is marked (A6) |
| **US2** | **P1** | Member | Trust that the title, the rail and the rows give the same total | owner 92c4b3e8, da315c54 |
| **US3** | **P2** | Member | Tell Flow's "new" from the unread total at a glance | no second, competing number |

## 5. Functional requirements

| ID | Description | Status |
|---|---|---|
| **FR-001** | A pure `unreadModel` returns `place -> n` and section sums from hub row keys when present, else from local cursors and the hub channel/DM unread | Planned |
| **FR-002** | A composable `useUnread()` is the only reader of those inputs in components and pages | Planned |
| **FR-003** | Channel, DM and topic rows in the sidebar show the model's number for their key | Planned |
| **FR-004** | Topic rows in the Topics middle list show it too (until 078 Phase 2 removes that list) | Planned |
| **FR-005** | A topic card's `<new>` keeps the local `t:` cursor count (`channel.unreadFor`), not the model's `t:` row: the hub `keys` let a `ch:` mark cover a topic's replies (062 FR-006), so opening the channel would zero the card and undo CLE-77930 (owner, t1 bf737f3f). Since SPL-2124 a `ch:` mark no longer covers a topic with a `t:` mark, so the `ch:` row equals the cards' sum. Since SPL-2286 a `t:` mark with no `count` (count 0 is left off the wire; a Flow line open writes `{ts, id}`) is read as the hub reads it, the others' replies after its ts (`countMarks`, run with the channel open's seed), and a pane opened by a cold `?topic=` link reads the reply total again once the feed has loaded. Since SPL-2506 (owner, t1 d8fa6f9c: "the channel has new msg, but no new msgs in the topics") the card's `<new>` is never below the topic's hub `t:` key (`topicCounts`, `flowTopicUnread`): a local count can say "read" while the hub still counts a line (a reply after the mark's time, a count taken on another device or before a move), so the `ch:` badge counted it and no card showed it. The larger of the two wins, so a `ch:` mark still never zeroes a card; opening the card writes the `t:` mark and clears both (e2e `channel-badge-on-card`). A line whose topic lost its card (its head expired and was purged while replies live on; owner t1 bd5edeb3) is no longer counted by the hub at all (062 contract section 3). Since SPL-8581 (owner, t1 3f078f98: "it shows all of the time one, but it does not show where") a topic whose card is not its opening line still gets its card: the channel list reads a topic's newest lines and its oldest one, and when neither can be a card (both `is_parent 0`; prd t1 #refactoring topic 7738ebdd, 45 lines, its 2 oldest of 12-07 before its only `is_parent 1` line of 12-14) it reads the next 50 lines once (one hub page) and the first card among them replaces the opening line, so the page cut keeps it (`listMessages`, `topic-card-read.mjs` `withCard`, a lazy chunk: 027 `ci_initial_gzip_kb` had 35 bytes of headroom; the initial bundle grew 6 bytes). Without it the `ch:` row counted the topic's unread reply and no card showed it (unit `topic-card-mid-topic`) | Done (T006, SPL-2506; SPL-8581) |
| **FR-006** | The tab title's `(n)` is the sum of visible row numbers, muted excluded. Since SPL-3587 (owner HUM-10, csitea 739eb4f1: the tab read `(3)` over a rail of 1) "visible" is the channel rows the sidebar lists (`channel.ordered`) plus every DM row, as the rail sums them (`tabUnread`, `useUnread().tabTitle`): a `ch:` key with no row, such as `ch:issues` for issue lines whose topic has no live head, no longer counts. A card opened drops its `t:` key and its channel's `ch:` key by the same number until the hub's next counts (`dropTopicKey`), so the open channel's row never keeps a count no card shows. Unit `unread-title-listed` | Done (SPL-3587) |
| **FR-007** | The rail section badges are the section sums from the same model | Planned |
| **FR-008** | The Flow badge keeps 062 FR-005's number; its label says "new in Flow" in all 19 locales | Planned |
| **FR-009** | Reading a message lowers every surface in the same reactive tick | Planned |
| **FR-010** | Help `channels-and-direct-messages.md` and `interface-overview.md` §3.1 describe one number per row and the title as their sum | Planned |
| **FR-011** | A topic card's `<new>/<total>` (owner HUM-10, t1 89010926, SPL-2422): total = the first message + its replies; the first message is 1 new for a reader who has not seen it (not their own, after their `t:` mark or, with none, after the channel boundary: `openerUnseen`), so a fresh topic reads `1/1`; it wears the channel row badge (`badge-unread`), a step smaller (0.625rem) and a shade lighter | Done (SPL-2422) |
| **FR-012** | A feed with unseen messages opens where they start, in the reader's `message_order` (owner HUM-10, t1 89010926, SPL-2430): a channel, a DM and the topic pane draw the "new" divider (a topic's boundary is its `t:` mark as the open found it, `topicBoundary`); newest-last lands the divider at the top, newest-first the newest unseen (the top of the unseen block), held while the cards settle (`unread-landing.mjs`); the "N new" jump pill hides while that landing row is on screen. e2e `unread-open-at-first-unseen` (channel + topic, both orders, 1440 + 390 px) | Done (SPL-2430) |
| **FR-013** | Every listing puts its items with unread at the edge new posts go to (owner HUM-10, t1 43a1030f, SPL-2506: "in any listing whenever there are new msgs, they should be at the top or at the bottom", "the more unread msgs the upper or lower ... the msg card / object should get"): the top for `message_order` newest first, the bottom for newest last. The item with the most unread sits at the very edge, then the next most; a tie goes to the newest unread; items with 0 unread keep today's order (`unreadFirst`, `useUnreadOrder`). Listings: sidebar channels (`ch:`), DMs (`dm:`), a channel's topic cards (the card's `<new>`), a thread's replies (1 each while new), Issues (1 while never opened, or the topic's hub `t:` key). Unit `unread-first`, e2e `unread-first-order` (topic cards newest last, Issues newest first) | Done (SPL-2506) |
| **FR-014** | In #issues a message is unread for a reader only when its text tags them, `@<their id>`, and they have not read it (owner HUM-10, t1 9ae1bc6e, SPL-9453). The hub's keys `ch:issues` and `t:<task_id>` hold that rule (`flowKeyedSQL`), so the row, the rail, the title and the card agree after a reload and on every device; it costs no extra read: the text of the unread #issues lines the count already fetched is matched once. A card there shows the hub's `t:` key alone, not the local `t:` cursor count or the unseen opener (`useTopicCardNew`), so with nothing for the reader it reads its plain total. The open discussion's "new" line, its jump pill, where it opens (FR-012) and the unread-first order (FR-013) use the same test (`issue-unread.mjs`); the Issues list's unread-first order reads the same `t:` key. Opening the discussion clears it. Every other channel, the DMs, the Flow's counts and the Issues page's Unread filter are unchanged. Go `TestFlowKeysIssuesCountOnlyDirectTags`, unit `issue-unread`, e2e `issues-unread-tags` | Done (SPL-9453) |
| **FR-015** | The browser tab shows the name of the open page after the `(n)` of FR-006 and before the workspace (owner HUM-10, t1 6a249c48, msg e5a70a0a, SPL-10214: "the browser tab shows the name of the open channel, discussion or issue"): `#<channel>`, the person's name, the issue's `<KEY> <title>`, a section's own name (Monitoring and Reporting: `<tab> · <section>`), e.g. `(2) #general · spool-hub`. A discussion open beside a page names the tab with its title while it is open; until its title is read, or when the reader may not read it, the page's own name stays. A name is one line, cut at 100 characters, without control or text-direction characters. A page calls `usePageName`, the two topic panes `useOpenTopicName` (`composables/usePageName.ts`); the sign-in and checkout screens keep the workspace's name. Unit `page-name` (fails for a page with no name), e2e `tab-page-name` | Done (SPL-10214) |
| **FR-016** | A filter field stands above the sidebar's Channels and Direct messages lists when the list has more than 10 rows (owner HUM-10, t1 6a249c48, msg 7c8d3706, SPL-10439). It hides the rows whose name does not hold the typed text (`sidebar-filter.ts`, case and accents folded); the row numbers, the rail sums, the order and the open page do not change. Escape empties it, Enter opens the first row left. Unit `sidebar-filter`, e2e `sidebar-filter` | Done (SPL-10439) |

## 6. Acceptance scenarios

| # | Check / test | Proves |
|---|---|---|
| **AC1** | unit (`unread-model`): for a fixed input with 2 unread in `t:A`, 1 in `dm:B`, 3 in muted `ch:C` -> rows A=2, B=1, C=3; title sum 3; channels section 3 (muted shown on its row, left out of the title) | FR-001, FR-006, FR-007 |
| **AC2** | unit: the same input given as hub keys and as local cursors yields the same map | FR-001 |
| **AC3** | unit (grep gate in the test): no file under `src/components` or `src/pages` imports `flow-keys.mjs`, `tab-title.mjs` `unreadTotal`, or `channel.unreadFor` directly; only `useUnread` does | FR-002 |
| **AC4** | e2e, mock, 1440: with one unread reply in a topic, the sidebar Topics row and the middle Topics row show `1`, the card shows `1/<total>`, and the title is `(1)` | FR-003..006 |
| **AC5** | e2e: open that topic -> row, card, rail and title all drop to 0 before the next frame is checked (one `requestAnimationFrame`) | FR-009 |
| **AC6** | e2e: the Flow rail badge's `aria-label` reads "new in Flow" (en) | FR-008 |
| **AC7** | existing e2e `unread-sum`, `topic-unread-count`, `channel-thread-unread`, `dm-badge-total`, `unread-drops-on-read` stay green (updated only where the title rule changes) | no regression |

## 7. Overlaps

| with | how |
|---|---|
| **c-253** (topic new/total, running) | restores `<new>/<total>` on cards. Phase 1 here starts after c-253 lands and rebases on it; its `<new>` stays on the local `t:` cursor (FR-005, CLE-77930) |
| 062 | the hub's counts and keys are inputs; the one hub change is FR-014's rule in the `issues` keys |
| 078 Phase 2 | removes the Topics middle list; FR-004 then has nothing to mark. Whichever lands second drops or keeps FR-004 accordingly |
| next-unread spec (consensus L8) | reads `useUnread()` for its target; build after this |

## 8. Not in scope

New hub counters or endpoints. Changing what Flow counts (062). Mobile-only presentation (the phone uses the same model and gets the same numbers; also mobile).

## 9. Open questions, each with a recommended answer

| # | Question | Recommended answer |
|---|---|---|
| **Q1** | Title = sum of rows, or keep the Flow total? | **Sum of rows** (consensus L3): the number in the title should match the rows a person can click |
| **Q2** | Do muted channels count in the title? | **No**, as `unreadTotal` does today; they still show their own row number |
| **Q3** | When hub keys and local cursors disagree, which wins? | **Hub keys**, then advance the local cursor to match; local cursors are only the offline / no-keys fallback |
| **Q4** | Should the Flow badge simply become the same sum? | **No**: 062 FR-005 gave it a meaning (unseen + unread, cleared on open) the owner accepted; rename it rather than redefine it |

## 10. Version log

| Version | Change | Author |
|---|---|---|
| v0.1 | First spec from the consensus (L3): one model, row numbers, title = row sum, Flow labelled | c-245 |
| v0.1.2 | FR-005: a card's `<new>` is at least its topic's hub `t:` key (SPL-2506) | c-455 |
| v0.1.3 | FR-013: items with unread at the edge new posts go to, most unread at the very edge (SPL-2506) | c-455 |
| v0.1.4 | FR-005: a line whose topic has no live card is not counted (hub, SPL-2506 send-back) | c-455 |
| v0.1.5 | FR-005: a topic whose card is not its opening line still shows its card on the channel list (SPL-8581) | c-285 |
| v0.1.6 | FR-014: in #issues only a message that tags the reader is unread (SPL-9453) | c-656 |
| v0.1.7 | FR-015: the browser tab shows the name of the open channel, discussion, issue, person or section (SPL-10214) | c-793 |
| v0.1.8 | FR-016: a filter field above the channels and the direct messages (SPL-10439) | c-737 |

<!-- version: 0.1.8 · updated: 2027-01-02 · last-edit: 2027-01-02T12:02:49Z -->
