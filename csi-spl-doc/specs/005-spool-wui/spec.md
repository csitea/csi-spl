# Feature Specification: Spool WUI — read-only thread viewer first

**Feature ID**: `005-spool-wui` · **Milestone**: M3 · **Status**: Partial
**Created**: 2026-09-18 · **Redone**: 2026-09-18 (git-spec redo, verified on trunk `bbc41e7`; viewer code `9eafd8c`)
**Restamped**: 2026-09-19 (M3 lane WIRE, C6): OQ-W1 answered and G3 closed by 003
`contracts/channels-v1.md`; FR-005 / FR-011 / FR-012 re-stated against 013 and the M3 channel goal.
**Restamped**: 2026-09-19 (M3 lane WUI-UX, Gaps 6–7 / F5 F6): verbosity inferred from
`kind` (OQ-W3 (a)); in-browser notifications + local read cursors (OQ-W4 (a), OQ-W5 (a));
contract `./contracts/verbosity-notify-v1.md`.

**Ground rules, index, seams**: `../README.md` (status vocabulary §2.3, seams §5).
**Narrative (end-state vision)**: `../../doc/md/SPEC-spool-wui.md` (Slack-like).
**Binding**: `../002-box-agent-messaging/contracts/trust-modes.md`,
`../002-box-agent-messaging/contracts/message-schema.md` (frozen `v:1`),
`../../doc/md/SPEC-spool-milestones.md`, OQ-01..15 in `../003-spool-message-bus/spec.md`.
**Depends on**: 003 (hub; owns the WUI read API — README §5), 004 (ids,
`CLE-07@box-a`), 006 (tenant = Host, human auth), 007 (Hosting steps `016` / `019`,
DNS, ingress). Dependency order: 005 comes after the M1 demo and M2 (README §4).

## 0. Scope (the redo decision)

005 ships **one slice first**: a **read-only thread viewer** in `csi-spl-wui`
(Nuxt 3) over the **read-only hub viewer API that 003 owns**
(`../003-spool-message-bus/contracts/view-v1.md`, Implemented `ec3d593`; routes renamed
`/v1/view/topics` in `57f8a670`). A human opens the tenant,
sees its threads (one per `task_id`), opens one, reads its messages
newest-first on `/lobby` and `/t` (013; `/channel/*` still oldest-first)
and downloads attached blobs. **No send, no signing, no key in the browser.**

The Slack-like end state (`SPEC-spool-wui.md`: channels, DMs, `@mention`
commands, notifications, verbosity) is **not** the first viewer slice. Channels
and DMs wait on phase-3 WUI wiring. **Verbosity and in-browser notifications
are this WUI-UX slice** (US6, US7, FR-013..015): they infer from existing `kind`
and keep read cursors in the browser, so they do not need a v:1 field or a hub
write. Remaining blockers (human session, `box-wui` signer) stay in §5.

Why this cut: a thread **is** a `task_id` already (`SPEC-spool-task-lifecycle.md`;
every message of a thread shares it); the hub already stores every envelope per
`(tenant, task_id)` (`grep -n TaskEnvelopes csi-spl-api/src/go/spool-hub-api/internal/store/store.go -> 2`);
OQ-02 keeps send/recv WebSocket-only for boxes. A viewer is buildable without
reopening 002 or the trust model.

## 1. User scenarios

### US1 — Thread list (P1) 🎯 MVP — Implemented (tasks T005, T012 dev)

A human opens the WUI (tenant from the signed-in session, 026) and
sees the tenant's threads, newest activity first: first message's `from`, `to`,
`kind`, a body preview, message count and last-activity time.

**Acceptance**: with `NUXT_PUBLIC_USE_MOCK=0` against a hub holding 3 threads,
the list shows 3 rows by last activity; an empty tenant shows an empty state; an
unknown Host shows "unknown tenant" (hub 404, error token per 003).

### US2 — Thread view (P1) 🎯 MVP — Implemented

Selecting a thread on `/lobby` and `/t/[task_id]` shows stored messages
**newest-first** (013: `LiveFeed.vue`, `LiveTopicPane.vue`;
`grep -c newestFirst csi-spl-wui/src/pages/t/[task_id].vue` → 2). `/channel` and
`/dm` are newest-first too (`MessageFeed.vue:6` `:rows="channel.newestFirst"`,
`816d229`). view-v1 default remains
oldest-first (`order=asc`). Author as `<id>@<box>` (004 addressing;
`from_box` / `to_box` are hub-envelope fields the viewer shows and never
sets), `kind` badge (`task | result | note | reject`), `ts`, body as text /
sanitised markdown.

**Acceptance**: task → note → result renders 3 cards newest-first on `/t` (result, then note, then task); a body
containing `<script>` renders as text.

### US3 — Attachment download (P1) — Implemented (tasks T006, T023; `view-api.mjs:181`)

Each `files[]` entry with `mode: "blob"` renders name, bytes and sha256 with a
Download link to `GET /v1/files/{file_id}` (003, tenant-scoped capability).
`mode: "path"` renders as an on-box path with **no link** (the bytes never left
the box; `internal/msg/msg.go` `Attachment`).

### US4 — Live follow (P2) — superseded by 013 US7 (CLE-3412)

Owner 2026-09-19: "use websocket to push new msgs to the ui on msg send".
Every view is live over `/v1/wui/ws` (003 `contracts/wui-live-ws.md` v0.5:
task, channel, DM and thread-list subscriptions); nothing polls, newest on
top everywhere — `../013-spool-chat-reverse/spec.md` US7, FR-011..FR-015.
The original design record follows.

An open thread picks up new messages without a reload. Viewer: poll view-v1 §4.4
with `after=` while the tab is visible (runtime config, default 4 s, never under 2 s).
`/v1/ws` is Ed25519-hello only and is **not** a browser transport (OQ-04,
trust-modes); a browser push channel is a later 003 decision.

### US5 — Human sign-in gate (P1 before prd) — Partial

The session door is live on dev and prd (`SPOOL_HUB_VIEW_DOOR: "session"`,
`csi-spl-cnf/csi-spl/dev.env.yaml:239`, `prd.env.yaml:247`); a 401 `view_door`
shows the sign-in prompt (`src/utils/live-follow.mjs:75`). Missing: the view-token
format (003 OQ-16), open, owner decision (asked in topic 582f7895).

The viewer sends a door credential on every read: first the view token
(view-v1 §2, PROPOSED, 003 OQ-16) pasted by the tenant owner, later the social
session (`SPEC-spool-social-auth.md`, 006) as view-v1's successor door. No door, no
data (`401 view_door`).

A settled signed-out visitor on a member-only page goes to `/login` and reads
nothing (SPL-4513, round 2 of the console errors, SPL-4509 rows 1-6). The
product screens are `/`, `/lobby`, `/search` and every path under
`PRODUCT_ROOTS` (`csi-spl-wui/src/utils/signed-out-redirect.mjs`): channel, dm,
t, settings, monitoring (all tabs), reporting (all tabs), notes, issues,
archive, workspace/docs, agents, boxes, events, people, users and
tenant-settings (SPL-4937); the early head script
(`signed-out-redirect-script.mjs`) lists the same roots. Not `/login`, each by
its own code: `/calendar` sends a visitor to `/public-calendar`
(`pages/calendar.vue`), and `/goals/<id>` reads a public roadmap of the page
host (`useRoadmapGoals`). Public, checked:
`/releases` (row 7 waits for the owner), `/docs` (its own door), `/login`,
`/reset-password`, `/verify-email`, `/checkout`, `/embed`, `/blog`, `/help`,
`/roadmap`, `/public-calendar`, `/m/<id>`. While the session is `'out'`,
`access.load()` reads no `/v1/view/me` and `useLive` opens no hub socket;
a socket a member opened before signing out is still handed back by
`ensure()` (never re-dialled), so the sign-out closes it. While `'out'`,
`freshUploadToken` returns `''` before it reaches the client, so an upload
answered 401 'door' after the sign-out ends at "session expired" with no
token redial (SPL-4775).
Tests: `tests/unit/signed-out-member-pages.test.mjs`,
`tests/unit/signed-out-socket-close.test.mjs` (the sign-out close path,
and no upload-token redial while out),
`tests/e2e/signed-out-member-pages.test.mjs` (0 `view/me`, 0
`webSocketCreated` on /monitoring, /issues, /people, /users, /tenant-settings,
and /calendar and /goals/<id> staying off `/login`).

### US6 — Thread verbosity (P5) — Partial

The selector was removed in `d1648dd0` (2026-09-23); `src/utils/verbosity.mjs` is kept
with no caller (`git grep -n applyVerbosity -- csi-spl-wui/src` → the util and the type
shim only). Retire or restore: open, owner decision (asked in topic 582f7895). The design record follows.

An open thread pane exposes a `minimal | normal | verbose` selector. Visibility
is inferred from `kind` only (`./contracts/verbosity-notify-v1.md` §1, OQ-W3 (a)):
`task` / `result` / `reject` at `minimal`; `note` (milestone progress) at
`normal`; any other kind string at `verbose`. Default `normal`. The choice
persists in `localStorage` (`spool.verbosity`, try/catch). No envelope field.

**Acceptance**: a thread of task + note + result shows 2 cards at `minimal`
(task, result) and 3 at `normal` / `verbose`; an unknown kind is hidden until
`verbose`; a `[verbose]` body prefix does not hide a `note` at `normal`.

### US7 — In-browser notifications (P4) — Implemented (`7e3f9af`, `6618f03`)

New messages escalate only on: a mention of the signed-in `HUM-*`, a DM
received, or any message in `#alerts` (`./contracts/verbosity-notify-v1.md` §2,
OQ-W4 (a)). Web Notification fires only after the user grants permission;
chime is opt-in (default off). Unread badges count per channel / DM from
**local** read cursors (OQ-W5 (a)). Nothing else chimes or pops.

**Acceptance**: `@HUM-1` in `#lobby` notifies HUM-1 and not a bystander; a
`#tasks` note without a mention does not; `#alerts` always does; own messages
do not; chime stays silent until opted in; unread on `#alerts` clears after
opening it.

### Planned — M3 later slices

| Story (from `SPEC-spool-wui.md`) | Blocked by |
|---|---|
| Send / reply as `HUM-*` from the browser | Implemented — tasks T021–T024, 014 |
| `@mention` command (`kind=task`) | Implemented — tasks P3, 014 |
| Channels (`#lobby`, `#tasks`, `#alerts`, custom) + channel creation | Implemented — tasks P1, P6 |
| DMs sidebar with online status | Implemented — task P2; roster `view.go:40` |
| Notifications, unread badges | Implemented — US7 / FR-014, task P4 (hub `read=` unread) |
| Thread verbosity (`minimal / normal / verbose`) | Partial — selector removed `d1648dd0`; open, owner decision (asked in topic 582f7895) |
| Per-channel retention (`#alerts` 7 d) | Implemented in the hub (`messages.expires_at` per channel); per-plan tiers = 006 OQ-006-1 |

## 2. Functional requirements

- **FR-001** — Implemented: code in `csi-spl-wui`, Nuxt 3 + TS strict + Pinia +
  pnpm, modelled on the sibling-prj / csi-rel WUI (read-only reference, not imported).
  Check: `grep -c '"nuxt"' csi-spl-wui/package.json -> 1`.
- **FR-002** — Partial: hub **reads** go through 003 `contracts/view-v1.md`
  (`/v1/view/*`), `GET /v1/files/{file_id}` and `GET /v1/health` (003 FR-023; `/healthz` is shadowed on Cloud Run). Live chat uses `/v1/wui/ws` (`../003-spool-message-bus/contracts/wui-live-ws.md`; `command grep -n "WS_PATH" csi-spl-wui/src/utils/live-ws.mjs` → `export const WS_PATH = '/v1/wui/ws'`). Story → section
  map: `./contracts/hub-read-needs.md`. WUI side done (`9eafd8c`); hub side on trunk (`ec3d593`); verified live
  locally (tasks T012). Missing: the token door (003 OQ-16).
- **FR-003** — Implemented: the browser stores no private key or signed URL,
  never puts a token in `localStorage` or a URL (view-v1 §2), and never opens `/v1/ws`.
  `localStorage` keys written (try/catch): `spool-theme`, `spool-font-size`
  (`font-size.mjs:16`), `csi-spl-lang` (`useLocaleSwitch.ts:17`), `spool.chime` (FR-014),
  `spool.read-cursors` (FR-015), `spool.pane-widths`, `spool.muted-channels`,
  `spool.emoji-recent`, `spool.hidden-dm-peers` (`sidebar-row-menu.mjs:71`);
  `spool.verbosity` has no writer since `d1648dd0`. No `token` / `Authorization` /
  signed-URL value is stored. Guard: `tests/unit/verbosity-notify-wire.test.mjs`; its
  `keyRe` (line 65) matches only the keys it already allows, so `spool-font-size`,
  `csi-spl-lang` and `spool.hidden-dm-peers` are not checked (task T045).
- **FR-004** — Implemented (`67f6ff6`), superseded by 026 for dev and prd: deployed
  builds call one api host (`.github/workflows/30_wui-build-deploy.yml:211`
  `NUXT_PUBLIC_API_BASE: https://<api_fqdn>`) and the hub takes the tenant from the
  session (`src/utils/tenant.mjs:1-9`). The design record below holds for lde only
  (a `{tenant}` template). Original text: tenant = request Host (006); the WUI sends no
  tenant id. Tenant reads go to the **tenant host** `<tenant>.<fqdn>` (lde
  `<tenant>.localhost`), never the API host (`api.<fqdn>`, `dev.api.<fqdn>`: reserved
  labels, `404 unknown_tenant` on every tenant route — 003 http-v1, `cfe5a9b`).
  `NUXT_PUBLIC_API_BASE` is a `{tenant}` template; tenant from `?tenant=` (remembered
  for the tab) then `NUXT_PUBLIC_TENANT`; a reserved first label is refused before
  any request (`src/utils/tenant.mjs`, `tests/unit/tenant.test.mjs`). Verified live
  locally, n=1: default `t1` lists the seeded thread; `?tenant=nosuch` shows
  "Unknown tenant".
- **FR-005** — Implemented (`src/stores/live.ts:221`, `:245`): a thread is a `task_id`. `channel` and
  `parent_task_id` are **hub-envelope** fields (003 `contracts/channels-v1.md`,
  OQ-W1), never `v:1` fields; the viewer reads them from `GET /v1/view/topics`
  (`channel`, `parent_task_id`) and sends them on the `/v1/wui/ws` `send` frame.
  Replies share the thread's `task_id`; `parent_task_id` links child tasks. The
  live client sends both on the `/v1/wui/ws` `send` frame (`stores/live.ts`
  `send(..., {parentTaskId?, channel?})`; P3).
- **FR-006** — Implemented: bodies go through `renderBody` (escape first, then a
  small markdown subset) before `v-html`; `tests/unit/view-api.test.mjs` asserts
  `<script>` / `<img onerror>` render as text (`9eafd8c`).
- **FR-007** — Implemented (GRK-3380, 2026-09-21): `nuxt generate` → Firebase
  Hosting via 007 steps `016` / `019`; hub stays on Cloud Run. Live:
  `curl -s https://dev.spool-hub.ai/build.json` and `https://spool-hub.ai/build.json`
  both returned commit `44e94470cb90a1bce16db55d0fa23c0c4b6b1ba2` run `35602385949`
  on 2026-09-21; re-measured 2026-09-25: both return `f0a9ce0a31b16c345f3b52003c9bb6884273ee54`
  run `36171540579`.
- **FR-008** — Implemented: lde `pnpm dev` (port 3000), `NUXT_PUBLIC_API_BASE`,
  `NUXT_PUBLIC_USE_MOCK`; orc `do_wui_dev` / `do_wui_test` / `do_wui_build`
  (`ls csi-spl-orc/src/bash/run/wui-*.func.sh -> 5 files`:
  `wui-{dev,test,build,up,down}.func.sh`).
  The workspace dir is pinned to the WUI dir (`workspaceDir: "."` in
  `nuxt.config.ts`, SPL-5601): unpinned, a lane worktree took the furthest
  lockfile above it as the workspace (`tests/unit/workspace-dir.test.mjs`).
  The dev bind comes from `--host 0.0.0.0` in the `dev` script, not from it.
- **FR-009** — Implemented: no horizontal page scroll at 390×844 and 1280×800
  (`csi-spl-wui/tests/e2e/no-x-scroll.test.mjs`, `tests/unit/no-x-scroll.test.mjs`;
  `cd csi-spl-wui && node --test tests/unit/*.test.mjs` → `# pass 1141 # fail 0` on `28442ef6`).
- **FR-010** — Partial, and the door sentence below was wrong against cnf.
  Tree `324a071`: `lde.env.yaml` runs `SPOOL_HUB_VIEW_DOOR=off`; `dev.env.yaml`
  and `prd.env.yaml` both run `session`. Dev reads are not open. The view-token
  format (003 OQ-16) is still undecided; the session door is what dev and prd
  serve. The WUI sends cookies when `credentialsFor` sees `session`, and the
  bearer header whenever it has a token.
- **FR-011** — Implemented by 013 (`../013-spool-chat-reverse/tasks.md` T001–T008, C6); the
  text below is kept as the design record. 3-Vertical-Pane Workspace Layout (`SPEC-spool-wui-layout.md`). The desktop shell renders three dedicated vertical panes without horizontal page scroll:
  1. Left Pane (`ChannelSidebar.vue`, 260px): workspace brand, global thread navigation, public channels list, direct messages directory with presence awareness, and authenticated user profile.
  2. Middle Pane (`MessageFeed.vue`, flexible width; the Omnibox now lives in `TopBar.vue`): pinned **Top Omnibox** (default main input box where users type and hit Enter; search explicitly triggered via `/search`), top-level message feed flowing in reverse order (**newest messages prepended at the top**, older history scrolling downward), and thread expansion trigger.
  3. Right Pane (`TopicPane.vue`, renamed `57f8a670`; default 380px, `pane-widths.mjs:10`): collapsible side panel rendering the replies feed for the active `parent_task_id` and the reply composer. The verbosity selector was removed in `d1648dd0`.
- **FR-012** — Implemented (tasks P1, P2; `nuxt.config.ts:227`), and the mock sentence is stale for a deployed
  build. `nuxt.config.ts` sets `useMock` to `0` when `NUXT_PUBLIC_USE_MOCK` is
  unset and the build is not `isDev`; `useSpoolApi` then constructs
  `createSpoolClient({ mock: false })`, which calls `/v1/view/*`. `nuxi dev`
  still defaults mock on. The design record below is the layout, not the
  current data source. Left Pane (People & Channels Directory).
  - Channels list displays default pinned channels (`#lobby`, `#tasks`, `#alerts` with 7-day retention) and custom channels, with unread badge counters and high-priority mention indicators. `#lobby` is the universal public common room (Slack's `#general` equivalent) that all tenant humans and bots/agents have access to by default.
  - Direct Messages & People section displays humans (`HUM-*`) with presence indicators, and autonomous AI agents (`CLE-*`, `GRK-*`, `AGY-*`) with deterministic robot avatars (`SPEC-spool-avatars.md`), `<id>@<box>` provenance labels, and connection status (solid green for active WebSocket session, hollow grey for offline queued).
  - Footer provides active session identity, connection health indicator, and theme switcher.
- **FR-013** — Partial: the selector was removed in `d1648dd0`; `src/utils/verbosity.mjs` has no
  caller. open, owner decision (asked in topic 582f7895). Design record: thread verbosity selector filters by `kind` per
  `./contracts/verbosity-notify-v1.md` §1. Check: table-driven unit test covers
  every kind in `internal/msg/msg.go` `validKinds`. US6, OQ-W3 (a).
- **FR-014** — Implemented (`7e3f9af`, `6618f03`): in-browser notifications escalate only on a
  mention of the signed-in `HUM-*`, a DM received, or any `#alerts` message;
  Web Notification after permission; chime opt-in default off; unread badges
  per channel. Check: `tests/unit/notify.test.mjs`. US7, OQ-W4 (a).
- **FR-015** — Implemented (`7e3f9af`, `6618f03`): read cursors are local per client in
  `localStorage` (`spool.read-cursors`). Hub-synced cursors are OQ-W5 (b) /
  003 OQ-CH2 (b), later. US7, OQ-W5 (a).

- **FR-016** — Implemented (CLE-34990, `./contracts/events-v1.md`): every error the WUI shows
  also slides in as a **snackbar from the top** (`src/utils/error-snackbar.mjs`,
  `components/common/ErrorSnackbar.vue`), fed from the ONE error journal
  (`src/composables/errorJournal.mjs`) — no second error channel. Newest first, at most 3, an
  identical error within 5 s bumps a ×N count, 8 s on screen (paused while hovered/focused),
  close button, `role="alert"`. Owner, 2026-09-25, topic 4335f075: *"implement the feature for
  all of the errors to occur via a cool sliding snackbar from the top"*.
- **FR-017** — Implemented (CLE-34990, `./contracts/events-v1.md`, rdb `0045_human_events.sql`):
  every journal record of a signed-in human, except an `info.*` note (it stays in the tab
  journal and is never shipped, SPL-5740), is saved to their **personal event log** in the hub
  DB (`POST /api/v1/auth/events`, newest 500 kept per human, hub-wide like `human_keys`), and
  read back on `/events`, opened by the left rail's **Event log** icon directly after Flow.
  Only the fields the journal already redacted are stored; the hub refuses any other field.
  Owner, same message: *"all of the errors should get saved into a personal per user event-log
  entry in the db, which sould be accessible from event log, button after the flow icon on the
  left most pane"*.
- **FR-018** — Implemented (SPL-4788): an issue key in a message (`<PREFIX>-<n>`, the
  workspace's own prefix) links to `/issues?issue=<KEY>` only when `n` is at most the
  workspace's `last_number`, the highest number it ever handed out
  (`issue_counters.last_number`, read once with the prefix from `GET /v1/view/issues`;
  numbers are never reused). A higher key, e.g. another workspace's `SPL-4778` cited in a
  workspace with 14 issues, stays plain text, never a dead link. Limit: a key of the same
  prefix from another workspace with `n` at most `last_number` (e.g. t1's `SPL-3` cited in
  a workspace with 14 issues) still links to this workspace's own #3; nothing in the text
  tells them apart. A distinct prefix per workspace (SPL-4788 part 2) removes it. A key
  past the bound re-reads `last_number`, at most once a minute, so an issue filed after
  sign-in links without a reload. A hub that sends no
  `last_number` leaves every key linked, as before. Owner HUM-10, topic d60646d9,
  msgs 9030e104 and 929648b8 ("a bug lane makes unknown keys plain text"). Check:
  `node tests/unit/issue-key-links.test.mjs`, `tests/e2e/commit-links.test.mjs`,
  `go test ./internal/hub -run TestIssueListLastNumber`,
  `go test ./internal/store -run TestIssueLastNumber`.
- **FR-019** — Implemented (SPL-5889): a human is labelled by their name, never by the id
  when a name is known. The name is the roster's `display_name` (`GET /v1/view/roster`, the
  hub's join of first and last name), shown through `HumanName` / `useHumanNames`; the
  `HUM-<n>` id is the fallback when the member has no name, and stays in the title. An
  agent keeps its id. The calendar event pop-over and its phone peek show the event's
  owner and an issue deadline's assignee this way. Owner HUM-10, topic 12ccd587,
  msg ba033650 ("the label for the human should be written in his first name, last name
  and not id"). Check: `node --test tests/unit/calendar-owner-name.test.mjs`,
  `tests/e2e/calendar-owner-name.test.mjs`.
- **FR-020** — Implemented (SPL-5888, SPL-6205): Export to PDF, of one message card or of a
  whole topic. Owner HUM-10, t1 topic 703f2ce5, msg 922da756 ("add the export to pdf
  entry in the right click menu of each msg card, which will export only the msg card
  content into pdf (including the pics in it) add also the export to pdf for a whole
  topic").
  1. **Two entries.** The card's right-click menu has "Export to PDF", after Copy link
     (and Add to note), before Edit, on every card of the desktop menu. The phone's
     long-press sheet lists it right after Add to note, Archive keeping its place
     (SPL-6110, owner msg 4460aad7: "On mobile, at least, doesn't work"; the sheet
     still fits whole, t1 7a6be5a3). A topic card of a channel or lobby feed also lists
     "Export topic to PDF" right after it, desktop menu and phone sheet (SPL-6205, owner
     HUM-10, t1 f798e9aa msg a1ca02fb: "an export-to-PDF option on the topics-level
     right-click menu ... There should not be a button"); a card inside an open topic
     does not, and the topic panes have no export button (it was in the header,
     SPL-5888 to SPL-6205). Both entries are reached by keyboard: the arrow keys in the
     menu, then Enter.
  2. **What goes in.** Card: the author, the time sent, the kind, the body rendered as
     on the card (MessageBody, markdown included) and each picture attached to it at
     the page's full width; any other file is listed by name. Topic: the topic's title,
     then every post of the topic, first to last, each laid out as one card. Every
     post, not only those a pane has loaded (SPL-6205, owner msg 90afbbfd: "It should
     export all of the messages"): on the click the WUI reads the whole topic from the
     hub with the pane's own paging (`order=desc`, `before=<next>`, 200 rows a page,
     until no `next`, at most 50 pages), adds the card itself, and leaves out the
     cards hidden on this device; loop prompt rows never come (the hub's topic read
     leaves them out).
     A card prints whole, whatever the card clip mode or the search hides of its body.
  3. **What stays out.** Menus, buttons, the reactions bar, the composer, side panels,
     every other card.
  4. **File name.** The browser's Save as PDF offers the document title:
     `<topic-title>-<msg8>.pdf` for a card, `<topic-title>.pdf` for a topic. The title
     is slugged: letters and digits of any script, lower case, one dash per gap, at
     most 60 characters; empty gives `topic`. A reply in the open topic takes the
     topic's title, any other card (a topic card is its topic) its own.
  5. **Method.** The browser's own print to PDF on a print-only render, no PDF library
     (c-001 7cb2cd3e). On the click a lazy chunk (`utils/msg-print-run.ts`,
     `components/MessagePrint.vue`) renders the rows under `<body>`, never shown on
     screen; while `html` carries `msg-printing` the `@media print` sheet hides every
     other child of `<body>`. Pictures come through the same verified download and
     page cache as the card's preview. The print waits for every picture to download
     and load or fail (a failed one prints its name, never blocks; at most 15 s for each
     download and again for the loads) and for a markdown body to render (at most 5 s),
     then calls `window.print()`; `afterprint` removes the render and gives the page its
     title back. On a phone (a coarse pointer, SPL-6110: "Does not work on the topic
     levels neither") the print may return at once and fire `afterprint` before the
     page is laid out for print, which removed the render first; there the render
     stays until the next touch or key on the page, or the next export. A second export started while one still waits replaces it: one render,
     one print. The A4 page and its margins are a named `@page` used only by the
     render, so a later print of the WUI keeps the browser's own page. Nothing of it
     is in the initial JS: the whole-topic read (`utils/msg-print.ts`) loads on the
     click too.
  6. **Every page.** A topic longer than one page prints on as many A4 pages as it
     needs (SPL-6023: it printed page 1 only). The screen holds `html` and `body` at
     the viewport's height with `overflow: hidden` (`assets/css/base.css`, and
     UiDialog's inline overflow on `html` while a dialog is open); while `html`
     carries `msg-printing` the print sheet sets both to `overflow: visible`,
     `height: auto`, `max-height: none`. The screen layout does not change.
  Check: `node --test tests/unit/msg-print.test.mjs`, `tests/e2e/msg-export-pdf.test.mjs`
  (its long case: 41 posts, more than a pane first reads, all print from the channel
  card menu on more than one page, each post's link in the PDF),
  `tests/e2e/phone-export-pdf.test.mjs`.
- **FR-021** — Planned (spec 185 `../185-message-forward/spec.md` v0.3, build plan
  `../../doc/md/spec-185-forward-build-plan.md` v1.0, rows F1–F7): **Forward** a message
  card into another existing topic of the same workspace. Owner HUM-10, t1 topic
  `82dc7a90`, msg `078700fb` ("add the "forward" action to each msg reply including those
  which are not written to and from the user of the system"), form `1d2011df` answered
  in msg `61389b91` (Q1–Q7).
  1. **Menu entry.** Every card of the desktop menu, a topic's opening card and every
     reply, whoever wrote it or was addressed, lists "Forward…" right after Copy link
     (before Hide from flow, Add to note, Export to PDF); no keyboard shortcut. The
     phone's long-press sheet does not list it (Q7, like Export to PDF at first). A
     viewer who may not post (`notes.send`), or has neither a channel to post in nor a
     DM peer, sees it greyed with the reason "No topic you can post in"
     (`feed.forward.none`, the `locks` pattern of `utils/msg-menu.mjs`).
  2. **Picker.** A dialog "Forward to a topic" (`feed.forward.title`), one list of
     existing topics only (Q3: never a new topic), newest first, filtered by one query:
     the topics of every channel the viewer may post in (`#channel` as hint; the lobby
     and `issues` left out) and the viewer's DM topics (the peer's name as hint, Q5). The
     source's own topic is not offered. When no other topic is there the list shows
     `feed.forward.none`.
  3. **Wider audience, one confirm (Q5).** When the source is a DM or in a members-only
     channel and the target is another place (another DM peer, another channel, or a
     public one), the dialog asks once: "People who cannot see the original will see
     this card." (`feed.forward.widen`). Another topic of the same members-only channel
     or with the same DM peer does not ask; a source in a public channel never asks.
     The WUI decides it from the two places it already holds; the hub does not re-ask.
  4. **Send.** One wui-live-ws `send` frame with `forward_of` = the source's `msg_id`,
     the target's `task_id` (and `channel`, absent for a DM topic), a client-minted
     `msg_id` and `is_parent: 0`, and no `body`, `files`, `to`, `to_box` or `mc_id`
     (`../003-spool-message-bus/contracts/wui-live-ws.md` §4). The source's reader door
     is checked by the hub (`forward_not_found`), the target topic too
     (`forward_no_topic`), then every rule of an ordinary reply in that topic. On a
     refusal the dialog stays open and shows the reason; on the ack a toast says
     "Forwarded to {topic}" (`feed.forward.done`).
  5. **What arrives.** A plain copy (Q1): a new card of the forwarder, kind `note`,
     with the source's body and files as they were at the moment of the forward (a
     snapshot: a later edit or delete of the original does not change it). No
     "Forwarded from" header, no link back, nothing written into the source topic. It
     reaches the target's agents and people as any reply there (Q6); an @mention in the
     forwarded text dispatches no work and writes no mention note, and an owner's
     priority word in it sets no priority.
  6. **Files stay shared (Q2).** The hub keeps the root card's `msg_id` on the forward
     (`messages.fwd_of`, hub-only, never on a view row or frame); when the original's
     author removes a file with its X, it leaves every forward of that card too,
     forwards of forwards included.
  7. **Keys.** `feed.msg_menu.forward`, `feed.forward.title`, `feed.forward.widen`,
     `feed.forward.done`, `feed.forward.none`, plus the confirm button and refusal
     texts (build plan note N4), in every locale file, checked by Google Cloud
     Translation (`do_spl_lang_review_gct`).
  Check (Planned, rows F3 and F6): `node --test tests/unit/msg-menu.test.mjs` (Forward on
  every desktop card, absent from the touch list), the picker and widening unit test,
  `tests/e2e/msg-forward.test.mjs`.
- **FR-022** — Planned (spec 186 `../186-multicast-prompt/spec.md` v0.6, build plan
  `../../doc/md/spec-186-build-plan.md` v1.0):
  shared topic **select phase** and **Multicast** send, across channels of one
  workspace, on desktop and phone. Owner HUM-10, t1 topic `032d8010`, msgs
  `f7782824`, `5fdfff6c`, `656b2576`, `4b3833e7`, addendum `ae2caeb2` (t1 `906c1b28`),
  poll `d4dcbd90` (H1–H5 A), poll `e486583e` (Q1–Q2 A).
  1. **Shared select phase (M3; reused by spec 153 Set priority).** Topic checkboxes
     appear on topic opener cards in channel feeds (`LiveFeed`, `#lobby` and `general`
     included) and on own-workspace rows of **Monitoring → Topics** (another
     workspace's row shows no box and explains why; never on DM cards, `issues` cards,
     or replies inside an open topic). On desktop, boxes show on hover and focus until
     one topic is ticked, then on every card; click toggles, shift-click selects a
     range, `x` toggles the focused card, and `Esc` clears. On a phone, a topic card's
     menu (long press or right swipe) gets a first item **Select** (Monitoring → Topics
     phone cards show their box always); while the selection is non-empty, every card
     shows its box, tapping a card toggles it instead of opening the topic, and swipes
     and the move handle pause.
  2. **Selection bar, criteria and title patterns.** While the selection is non-empty,
     `TopicSelectBar.vue` (lazy, reusing `utils/issues-bulk.ts`) replaces the list
     header with the page box, count (`n selected`, plus `in k channels` when `k > 1`),
     **Select by title**, registered bulk actions in order (**Multicast**, and spec
     153's **Set priority**), **Clear**, and progress/result lines (icon buttons with
     `aria-label`/`title` on a phone). The page box and **Select all N matching** use
     the list's active filters (on Monitoring → Topics, own-workspace matching rows
     only). The selection (`stores/topicSelect.ts`) is kept in memory per workspace for
     the browser session across filter changes and channel navigation, and is emptied
     by **Clear**, a finished bulk action, a workspace switch, or a page reload.
     **Select by title** (`TopicSelectPatterns.vue`, also reachable from the list
     header when nothing is selected; a sheet on a phone) accepts up to 10 lines of up
     to 256 bytes (`*` = every in-scope topic, else RE2 regex) and always resolves on
     the hub via `topic_select` (never evaluated in JS), unioning returned `task_id`s
     and dropping stale `req_id` replies.
  3. **Multicast action and send (M11, M2, M4).** Clicking **Multicast** opens
     `MulticastDialog.vue` (full-screen sheet on a phone) titled "Send to n topics",
     showing selected topics grouped by channel (each with a remove cross) and its own
     `MessageComposer` instance so the page composer, its draft and the phone dock row
     (`Back | Attach | Send`) stay untouched. On open and on list/text/file changes
     (debounced 300 ms), it sends `multicast_check` over `/v1/wui/ws`
     (`../003-spool-message-bus/contracts/wui-live-ws.md` §4); **Send to n topics** is
     enabled only when `n >= 1` and every target passes (`ok: true`, Q9 ALL), and
     refused targets can be removed to re-check. Sending uploads attachments once
     (`toFileRefs`), mints one `mc_id` UUID, and sends one ordinary `send` frame per
     target (each with its own `msg_id`, `is_parent: 0`, at most 4 in flight); each
     copy routes normally in its topic and counts as one message in the workspace's
     monthly quota (no target cap). Per-target status tracks acks, reconnect resends
     under the same `msg_id`, and send-time refusals with **Retry**; when every target
     acks, the dialog closes and the selection clears. Composes with spec 182 loops
     (M10) via a "Send to several topics" switch reusing the selection and pattern
     field.
  Check (planned): spec 186 rows M3, M11, M7 (`tests/e2e/multicast-prompt.test.mjs`).
- **FR-023** — Implemented (SPL-7662; owner HUM-10, t1 topic `8c4ce6ab`, msgs
  `2bae893f`, `702d6801`, `b101d58e`; evolves spec 153 row B5b / SPL-7357):
  **Topic header linked-issue accordion groups** in both `TopicPane.vue` and
  `LiveTopicPane.vue` (`TopicIssueChips.vue`, grouping helper `utils/topic-issues.ts`).
  1. **Placement and spacing.** Replaces the chip row above the title. Sits inside
     `.topic-head__row2` directly after the priority control (`.prio-slot`), separated
     by roughly 5 mm (~17–19 px via `--spacing-sm` plus the row's flex column-gap).
  2. **Grouping rule.** Reads `GET /v1/view/issues?discussion=<task_id>` unchanged.
     Terminal / closed statuses (`done`, `diss`, plus legacy `canceled`) belong to
     the **OK** group (`kind-result` icon + count); every open status (`eval`, `todo`,
     `wip`, `blocked`, `onhold`, `qas`, or any unknown status) belongs to the
     **not-OK** group (`kind-reject` icon + count).
  3. **Zero-count and single not-done rules.** A topic with no linked issue renders
     no control. A group with 0 issues is hidden (not shown). When there is exactly
     **one** not-done issue, that issue is also rendered as a direct link chip
     (`SPL-n <status>` to `/issues?issue=<KEY>`) **between** the OK and not-OK icons.
  4. **Accordion and phone.** Clicking an OK or not-OK button toggles a scrollable
     accordion panel under row 2 listing each issue's key, title, and status as a link
     to `/issues?issue=<KEY>`. Clicking again collapses it; only one group is open at
     a time. Supports keyboard activation (`Enter` / `Space`), `Escape` to close and
     return focus, and `aria-expanded` / `aria-controls`. Capped `max-height` with
     vertical scrolling ensures expanding a large list on phone (390×844) never pushes
     the composer off screen.
  5. **Performance budget.** `LazyTopicIssueChips` stays lazy-mounted, binds the mock
     store dynamically on mock builds only, and is listed in `ON_DEMAND_COMPONENTS`
     (`utils/i18n-first-screen.mjs`, gated on `te('topic.issue_groups.done_label')`),
     keeping 0 B added to the first-screen bundle.
  Check: `tests/unit/topic-issues.test.mjs`, `tests/unit/issue-discussions.test.mjs`,
  `tests/e2e/topic-issue-groups.test.mjs`, `tests/e2e/issue-discussions.test.mjs`.

## 3. Success criteria

- **SC-001**: on dev, a thread sent box-a → box-b with `spool send` appears in the
  viewer list and opens with its messages newest-first on `/t` (013).
- **SC-002**: `pnpm test:unit` and `pnpm test:e2e` green, with unit tests on the live
  (non-mock) client paths.
- **SC-003**: FR-003 stays clean (no token in `localStorage`).
- **SC-004**: `node --test tests/unit/*.test.mjs` stays green (`# pass 1141 # fail 0` on `28442ef6`; was 17 then 29 then 94 then 122 then 123); verbosity covers every v:1 kind;
  notify tests cover mention / DM / `#alerts` / negatives; the no-x-scroll
  unit guard stays green.

## 4. Out of scope

Hub-stored per-human cursors (OQ-W5 (b)). (Send and sign, live channels / DMs /
roster and hub `read=` unread were here and are now Implemented: tasks T021–T024,
P1–P4.) a diagnostic-note kind or verbosity envelope field (OQ-W3 (b),
rejected for M3); anything in M1/M2; CI logs in chat (008).

## 5. Gaps (measured 2026-09-18) and owners

| # | Gap | Evidence | Owner |
|---|---|---|---|
| G1 | ~~No door for humans on the view API~~ **partial**: member session door Implemented (003 T033b / 010 T013, `SPOOL_HUB_VIEW_DOOR=session`); view-token door still OQ-16 | `command grep -rniE 'cookie\|oauth\|view_door' csi-spl-api/src/go/spool-hub-api/internal/hub/*.go \| wc -l` → 33 (`28442ef6`); view-token door open, owner decision (asked in topic 582f7895) | 003 (token) / 010 (session) |
| G2 | ~~No `box-wui` signer~~ **closed** by 014 (`9f4f0b9`): hub-held `box-wui` key + dispatch. Browser live send is `/v1/wui/ws`; spool-client live channel/DM send still `ReadOnlyError` (005 phase-3 / A1) | `command grep -rn box-wui csi-spl-api/src/go \| wc -l` → 115 (`28442ef6`) | 014 |
| G3 | ~~`channel` / `parent_task_id` are not `v:1` fields~~ **closed** 2026-09-19: hub-envelope fields (OQ-W1 (a)), v:1 untouched | `grep -c 'ParentTaskID\|Channel' csi-spl-api/src/go/spool-hub-api/internal/wire/wire.go` -> non-zero; `grep -cE 'channel\|parent_task' ../002-box-agent-messaging/contracts/message-schema.md -> 0` | 003 (`contracts/channels-v1.md`) |
| G4 | ~~No read-only roster for humans yet~~ **closed** | `view.go:40` `GET /v1/view/roster`; `humans` at `view.go:192` | 003 |
| G5 | ~~view-v1 not implemented~~ **closed** `ec3d593` | `grep -c 'HandleFunc("GET /v1/view' csi-spl-api/src/go/spool-hub-api/internal/hub/view.go -> 5` (routes `/v1/view/topics` since `57f8a670`) | 003 |
| G6 | ~~WUI live client calls routes that will not exist~~ **closed** `9eafd8c` | `grep -c '/v1/messages\|/v1/channels' csi-spl-wui/src/utils/spool-client.mjs -> 14` (`28442ef6`: PATCH / DELETE messages, reactions, channel members — routes that now exist) | 005 (T004) |

## 5.1 Code not yet covered by a spec

Measured on `28442ef6`: `grep -rliE <term> csi-spl-doc/specs` → no spec dir for each.
Named here, not specified.

| Feature | Code / sha |
|---|---|
| Emoji reactions | `PUT` / `DELETE /v1/messages/{msg_id}/reactions` (`internal/hub/server.go:229-231`); `374a36e0`, `4efd1ee8` |
| Message delete | `DELETE /v1/messages/{msg_id}` (`server.go:227`, `edit.go:284`); `6109909d`, `b3d7c6b3`. `edit.go` says the revision register cascades with the row: delete vs revisions is open, owner decision (asked in topic 582f7895) |
| Message merge (previous / next) | `cf33a5f0` |
| Right-click message menu | `MessageMenu.vue`, `useMessageMenu.ts`; `b3d7c6b3`, `bcb954ea` |
| PWA install | `src/plugins/pwa.client.ts`; `2d425bc5` |
| Login wallpaper / crossfade | `d9daaa08`, `a79b74ee`, `74a1c40b` |
| Picture preview | `src/utils/file-preview.ts` (was `.mjs`, `4eab6fc6`) |
| Clickable links in bodies | `src/utils/code-blocks.mjs`; `2b0f356c` |
| Paste / drop to attach | `7267e602` |
| Hide a DM row | `src/utils/sidebar-row-menu.mjs:71`; `6da1eaf9` |
| Tenant drop box | `ChannelSidebar.vue:5`; `be3e3f0e` |
| Middle-pane Load more (30 rows) | `4843828b`. SPL-6926: the button shows only when held cards are past the window, or the hub names an older topic page (`next`) and the list already holds 30 cards; a shorter first page with a cursor first reads up to 5 older pages behind it (a hub topic row is not always a card), and a cursor still left after those shows it too, as does any cursor under a /search (`moreToLoad`, `fillShortList` in `csi-spl-wui/src/utils/feed-read.mjs`; test `tests/unit/load-more-short-list.test.mjs`) |
| Message-list Load more (#lobby, topic pane) | SPL-6954: the hub's message page names `next` on a full page of rows before it drops the ones the reader may not see (`internal/hub/view.go` handleViewTopic: lockedRows, moderatedRows), so a page can come back short with a cursor. The #lobby and the right pane (`stores/live.ts`) and the topic pane (`composables/useTopicPaneRead.ts`) apply the SPL-6926 rule (`moreToLoad`): no Load more under a page shorter than one page of rows (the reader's page size, `currentPageSize()`, SPL-6933, default 30); such a page with a cursor first reads up to 5 older pages behind it (`fillShortList`), and a cursor still left after those shows it; test `tests/unit/load-more-short-msg-page.test.mjs` |

## 6. Open questions (to the owner via CLE-00)

- ~~**OQ-W1**~~ **Answered 2026-09-19** (003 spec, WIRE lane; recommended option,
  owner may overturn): (a) hub-envelope field like `to_box`, optional and signed
  when present — chosen; (b) a 002 amendment — rejected (v:1 frozen); (c) drop
  channels from M3 — rejected. `contracts/channels-v1.md`.
- **OQ-W2** — *answered for lde/dev* (ORC, 2026-09-18): open reads on lde + dev,
  prd fail-closed. Measured `28442ef6`: dev and prd both run the session door
  (`SPOOL_HUB_VIEW_DOOR: "session"`). The view-token door (003 OQ-16) is open, owner decision (asked in topic 582f7895).
- **OQ-W3** — how a thread knows which notes are milestone vs diagnostic when
  frozen `v:1` has a single `note` kind: **(a) chosen** — infer from `kind`
  only (`task`/`result`/`reject` = `minimal`, `note` = `normal`, any other
  kind string = `verbose`); **(b)** add a verbosity envelope field (rejected
  for M3; would be the same class of decision as OQ-W1 and reopens the
  frozen inner object or adds a hub field this slice does not own).
- **OQ-W4** — which events escalate to Web Notification / chime: **(a) chosen**
  — mention of the signed-in `HUM-*`, a DM received, any message in `#alerts`,
  nothing else; **(b)** also `kind=reject` and every channel message (rejected:
  too noisy for M3).
- **OQ-W5** — where read cursors live: **(a) chosen** — local per client in
  `localStorage` (aligns with 003 OQ-CH2 (a) client-held); **(b)** hub-synced
  per-human cursors (needs HUMANS 0006; later).

<!-- version: 1.17.0 · updated: 2026-12-10 · last-edit: 2026-12-10T22:25:00Z -->
