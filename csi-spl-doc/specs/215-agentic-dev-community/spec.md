# Spec 215: spool-hub's agentic development community (a public visitor role)

**Status**: Q1 and Q2 decided by HUM-10 (2026-12-25); closed-by-default allow-list, channel open mark, and `csitea` tag decided by HUM-10 (2026-12-27); the 7 days and Q3 to Q6 chosen by the dispatcher, open to his change · **Epic**: `SPL-61` · **Issue**: `SPL-9036` · **Discussion**: csitea `#spool-hub-biz` `438266c1-907d-4b83-9e90-2075ea9ad3e4`
**Builds on**: [077 demo users](../077-demo-users/spec.md), [025 tenant RBAC](../025-spool-tenant-rbac/spec.md), [010 social auth](../010-spool-social-auth/spec.md), [019 LinkedIn auth](../019-spool-auth-linkedin/spec.md), [074 operator workspace](../074-operator-workspace/spec.md), [075 docs section](../075-docs-section/spec.md), [116 public front page](../116-public-front-page/spec.md).

Docs only (`../README.md` section 2, rule 4): this spec builds nothing; every FR is **Planned**.

## 0. The owner's words (HUM-10, verbatim)

From csitea `438266c1` (2026-12-22):
- `ddfbbe4f` (13:14:56Z): *"create spool-hub global community for persons insterested in agenting development"*
- `34eb4307` (13:16:24Z): *"EVERYONE from the internet should be able to login to the spool-hub repo as a visitor - meansing - thsat he / she should be able to create discussions ( but no channels ) , review the documentation and be able to discuss with me or other visitors and persons online on how-to improve their own agenting development"*
- `62f0565e` (13:16:43Z): *"we MUST ensure that this feature works e2e smoothly"*
- `635d3bc3` (13:17:02Z): *"and brand it as the "spool-hub's agentic development community""*
- `aaf0b157` (13:48:52Z): *"And the visitors should be able to check the internal documentation of the spool-hub . Outline first the security risks . Those visitors MUST not be able to directly promot the agents , but only via me by tagging me ..."*

From form `m/5b8321a0` (2026-12-27):
- *"A — Narrow it: closed by default, and a test reads the list from the code"*

From t1 DM `e4aa9678` (2026-12-27):
- 09:25:44Z: *"we will explicitly mark the channels which are open for visitors and add a tag named csitea , which will deny the visitors view access ( including search and list ) for a discussion , document etc."*
- ~09:27Z: *"Because I do not want any of the visitotors to have even a slight undertanding what everything csitea automaticions and data are in the spool-hub !!!"*

This last sentence is the measure of the whole spec: a visitor must not learn even that something closed exists. A refused route, channel, discussion, document, issue, or agent gives the same answer as one that never existed (one status, one body, no hint in counts, unread numbers, id gaps, names, mentions, link previews, error text, page titles, menu entries, agent lists, issue keys, live events, tag lists, or saved-search results).

## 1. Decisions (csitea `438266c1`, 2026-12-25 & 2026-12-27)

HUM-10 answered Q1 (`b1033876`) and Q2 (`2c4667f1`) on 2026-12-25, and narrowed the design on 2026-12-27 (closed by default with code-derived route-walk test, explicit channel open mark, and `csitea` deny tag). The rest — the length of the stay in Q1 and all of Q3 to Q6 — is **not his answer**: the dispatcher took the recommended choice and told him so (`890fa31b`: *"If you want one of these different, write it here"*). He has written nothing on them since, so each stays open to his change:

1. **Q1 (Account lifetime) = B, "It expires after a set stay and is wiped" (HUM-10); the 7 days are the dispatcher's pick**: A `community_visitor` seat in `t1` expires after **7 days** (`access_until = admitted + 7d`). A periodic sweep removes only the expired visitor's own account and posts, never a `t1` member's reply or any other `t1` data (section 4.4).
2. **Q2 (Workspace placement) = in `t1` (HUM-10), fenced inside `t1` (HUM-10 + dispatcher)**: HUM-10 answered *"In the t1"* (`2c4667f1`) and on 2026-12-27 defined the two gates: a `community_visitor` is seated in `t1`, sees **only** channels explicitly marked open to visitors, and is denied every object tagged `csitea` (including search and lists), with every hub route closed by default unless allow-listed.
3. **Q3 (Visitor-to-visitor DMs) = A (no direct messages), dispatcher's pick**: Visitors post only in open community channels; no DMs to other visitors, `t1` members, or agents.
4. **Q4 (Internal docs scope) = B (listed docs only), dispatcher's pick**: `community_visitor` may read only an explicit allow-list of `csi-spl-doc/doc/` + `csi-spl-doc/specs/` (excluding operational/incident docs); every other path answers 404. The list itself is not written yet: L3 writes it file by file, and it is reviewed with L3.
5. **Q5 (Display name) = B (made-up name / pseudonym), dispatcher's pick**: Visitors appear under a generated pseudonym (`visitor-<hex>`, like 077); no IdP display name and no email are shown.
6. **Q6 (Sign-in methods) = A (Google, Facebook, LinkedIn only), dispatcher's pick**: Social IdP only (as spec 077); native `password` sign-up is refused.

**Go-live gate (promised to HUM-10 in `890fa31b`)**: `env.community.enabled` stays `false` in cnf (`dev` and `prd`) until HUM-10 has seen the fence working and explicitly says go (FR-07).

## 2. Today, measured

All citations verified on `origin/master` (`748aaeca35`).

### 2.1 Existing visitor, demo, channel, tag, and routing controls

| area | today | evidence |
|---|---|---|
| demo role | `demo_user` (077) is fenced to `Options.DemoWorkspace` by `demoFenced`, read in `access()`; at most `demoMaxLive = 9`, a `3h` stay | `internal/hub/demo.go:21-27`, `internal/hub/rbac.go:54`, `TestDemoOnlyInDemoWorkspace` |
| demo permissions | exactly `topics.read`, `notes.send`, `agents.command`, `docs.read` plus the five `agents.*` ids that ride with `agents.command`: 9 | `internal/rbac/rbac.go:308`, `TestDemoOnlyInDemoWorkspace` (`len(got) != 9`) |
| demo / guest not grantable | `rbac.Exclusive` (`demo_user`, `channel_guest`); `memberRoles` drops both from member routes; `bad_role` rejects combining them | `internal/rbac/rbac.go:184`, `internal/hub/demo.go:63-70`, `internal/hub/rbac.go:406` |
| demo admission | cnf `env.demo`: `enabled: false`, `workspace: demo`, `providers: [google, facebook, linkedin]`, `max_live: 9` | `csi-spl-cnf/csi-spl/all.env.yaml:1047-1052` |
| demo wipe | `do_spl_demo_wipe` wipes **every** message and topic in `env.demo.workspace` nightly; guard 2 aborts if a member's role is outside `demo_user`/`admin`/`biz_owner`/`developer` | `csi-spl-orc/src/bash/run/spl-demo-wipe.func.sh:1-20` |
| agent prompt gate | `wuiMayPost` requires `agents.command` when `agent != ""`, else `notes.send`; `wuiSigning.fanOut` requires `agents.command`; `routeChannel` skips when `env.Sig == ""` | `internal/hub/wui.go:844-845,905-922,1018`, `internal/hub/channels.go:355-357` |
| topic loops | `topicLoopHuman` (`:219`) fires `loopEventPost` for any `HUM-*` post unless `rt.noteToSelf`; `topicLoopBeforeAgent` (`:229`) returns immediately when `rt.signing.agent == "" && !rt.signing.fanOut` | `internal/hub/topic_loop_fire.go:219,229` |
| internal docs | `GET /v1/docs/{path...}` (`tree.json` included) serves the repo docs bucket to any signed-in human; it does **not** check `docs.read` yet | `internal/hub/docs.go:37` (`handleGetDoc`) |
| route registration & walk | `Server.Handler()` mounts all HTTP routes on `mux := http.NewServeMux()` wrapped by `s.middleware` (`r.Pattern` available after mux match); `mutatingRoutes` / `TestDemoRouteWalk` and `readRoutes` / `TestDemoExfiltration` scan `HandleFunc(...)` from source | `internal/hub/server.go:534-598,996`, `internal/hub/demo_test.go:205,253`, `internal/hub/demo_exfil_test.go:139,155,341` |
| channel fields | `channels` table (`0002_channels.sql:5`) and `store.Channel` (`TenantID`, `ChannelID`, `Name`, `Description`, `MembersOpenInvite`, `ArchivedAt`, `ArchivedBy`, `CreatedBy`, `CreatedAt`); settings use `ALTER TABLE channels` + dedicated `PUT /v1/channels/{channel}/...` routes; no visitor-open mark exists yet | `csi-spl-rdb/src/sql/postgres/spool-hub/0002_channels.sql:5`, `internal/store/channels.go:91-110`, `internal/hub/channel_default_priority.go:42` |
| tags & labels | topics carry `topic_tag_links` (`kind='topic'`, `POST/DELETE /v1/topics/{task_id}/tags`); messages carry `kind='message'` (`GET/POST/DELETE /v1/messages/{msg_id}/tags`); Qto workspace docs (`fs=workspace`) carry `kind='doc'` (`GET/POST/DELETE /v1/workspace/doctree/{doc}/tags`, `spool doctree` SPL-9483); repo docs (`fs=repo`) carry no workspace tags (`403 repo_docs_untaggable`); issues sync `issues.labels` into `topic_tag_links`; files (`mayReadFile`) have no own tag table and inherit message visibility | `internal/hub/topic_tags.go:40-46`, `internal/hub/message_tags.go:32-38`, `internal/hub/wsdoc_tags.go:29-33,45-47`, `internal/hub/object_labels.go:39-48`, `internal/store/issues.go:812,875`, `internal/hub/rest.go:188,287` |
| login card & locales | `DemoIntro.vue` renders on `/login` while `GET /v1/demo` answers 200; 19 locale files exist | `csi-spl-wui/src/components/DemoIntro.vue`, `csi-spl-wui/i18n/locales/*.json` (19) |

### 2.2 What `channel_guest` already limits and what it does not

- **What `channel_guest` limits**:
  - `internal/rbac/rbac.go:161,184,187,309`: `ChannelGuest = "channel_guest"` is `rbac.Exclusive` (cannot be combined with another role, enforced by rdb 0201 trigger + `internal/store/humans.go:92`), is omitted from `RoleIDs`, and holds **no permissions at all** (`Perms: []string{}`).
  - `internal/hub/demo.go:63-70` & `internal/hub/rbac.go:406`: `memberRoles` drops `channel_guest` so no member route offers or grants it.
  - `internal/hub/embed_visitor.go:26-34`: `channel_guest` authenticates **only** via `Authorization: Bearer` (`auth.EmbedBearer`) on the four `/v1/embed/{embed_id}/*` routes, never as a cookie. Every store call runs under `store.EmbedVisitors` (single private channel scope), never `inTenant`.
- **What `channel_guest` does NOT limit (why `community_visitor` needs a closed-by-default fence inside `t1`)**:
  - `channel_guest` cannot use the WUI (`/v1/view/*`, `/v1/wui/ws`), cannot read open community channels, cannot create topics in them, cannot read internal docs (`/v1/docs/*`), and cannot sign in via social IdP cookies.
  - `community_visitor` needs `topics.read`, `notes.send`, and `docs.read` in `t1`. In `t1`, `topics.read` is the gate on `humanTenant` (`internal/hub/resolve.go:108`) for `/v1/view/*` routes and `/v1/wui/ws`. Without a closed-by-default gate before handlers and an inside-`t1` channel + `csitea`-tag filter, holding `topics.read` and `docs.read` in `t1` would expose `t1`'s channels, issues, workspace docs, search, files, roster, tasks, and live events.

## 3. Security risks and their server-side controls

Every control is enforced in the hub; hiding a button in the WUI is never the control (025 FR-008).

| # | risk | control (all Planned) |
|---|---|---|
| R1 | internal docs leak hosts, topology or other workspaces' data | `handleGetDoc` checks `docs.read` (FR-04) and serves **only** the Q4-B allow-list (`csi-spl-doc/doc/` + `csi-spl-doc/specs/`, excluding operational/incident docs); every other path answers 404; `do_check_dist_hygiene` sweeps `csi-spl-doc/` on every push |
| R2 | a visitor prompts an agent directly, or hides an order in a post | no `agents.*` permission (FR-01); `wuiMayPost` refuses `@agent` with 403; `fanOut = false` leaves `env.Sig == ""` so `routeChannel` creates 0 box deliveries (FR-03); `topicLoopHuman` and desks skip visitor posts (FR-03, FR-05); any post the owner relays is data, never an order |
| R3 | spam, floods, AI cost through tags | no `files.write`; per-visitor post rate, message size, and sign-up caps as cnf keys (FR-07); ban by digest (`demo_bans` pattern) |
| R4 | ban evasion, personal data exposure | Q6-A social IdP only (Google, Facebook, LinkedIn; native password refused); Q5-B pseudonym (`visitor-<hex>`) with zero emails shown; visitor data is personal data (FR-08) |
| R5 | cross-workspace pivot or `t1` data leak (routes, channels, discussions, docs, search, live events) | `communityFenced` in `access()` (only `t1`, only while `env.community.enabled` is true); single pre-handler default-deny gate for `community_visitor` (section 4.2); explicit channel `community_open` mark + `csitea` deny tag (section 4.2a); `community_visitor` is `rbac.Exclusive`; `TestCommunityVisitorRouteWalk` (FR-09) |

## 4. The design

### 4.1 Role `community_visitor`

**FR-01**: rdb + `rbac.Defaults` seed `community_visitor` (in `rbac.Exclusive`, omitted from `RoleIDs` and `memberRoles`) with **only** `topics.read`, `notes.send`, and `docs.read`. It holds **no** `agents.*`, `files.write`, `channels.*`, `topics.manage`, `issues.*`, `members.*`, `self.keys`, `tenant.settings`, `docs.write`, `docs.namespaces`, `hours.*`, `costs.*`, or DM permissions (Q3-A).

### 4.2 Closed-by-default gate and workspace fence (FR-02)

1. **Workspace & enablement fence (`communityFenced`)**: in `access()` (`internal/hub/rbac.go:54`), a `community_visitor` seat outside `t1` — or anywhere when `env.community.enabled` is `false` — is treated as `rbac.ErrNotMember` (403 on every route, invisible in `locate` and `MemberTenants`).
2. **One pre-handler refusal before every hub route (why a handler cannot forget it)**:
   - Today, `Server.Handler()` (`internal/hub/server.go:534-598`) mounts all HTTP routes on `mux := http.NewServeMux()`, wrapped by `frameGuard(etagViews(s.viewDeadline(s.edge.Wrap(mux))))` and `s.middleware` (`internal/hub/server.go:996`).
   - A new single middleware `communityGate` wraps `mux` inside `Server.Handler()` (before any route handler runs). For every request, it resolves the matched `ServeMux` pattern via `_, pattern := mux.Handler(r)` and checks whether the caller's active session holds role `community_visitor` (via `humanTenant` / `access()`, or if unauthenticated/box-token it passes through to the route's own auth check, which already refuses a visitor who has no box/embed token).
   - If the caller is `community_visitor` and `pattern` is **not** in the explicit allow-list (`communityAllowedRoutes`, section 4.3), `communityGate` refuses the request immediately with **403 `forbidden`** (or **404 `not_found`** for object-id doors so closed objects cannot be distinguished from absent ones) without ever invoking the handler.
   - Because `communityGate` sits in front of `mux` and keys off `mux.Handler(r)`'s matched pattern, **no handler can forget it**: a newly added `mux.HandleFunc(...)` route with no allow-list entry is refused automatically.
3. **Every other door**:
   - **WebSocket (`GET /v1/wui/ws`, `internal/hub/wui.go:233`)**: in the allow-list, but `wuiWelcome` (`internal/hub/wui.go:349`) suppresses `t1` box/agent presence, `t1` member roster, and unmarked channels; `wuiTargets` (`internal/hub/wui.go:1098`) delivers only frames for `community_open` channels without `csitea`; `wuiMayPost` (`internal/hub/wui.go:905`) returns 404 `unknown_channel` for any unmarked channel or `csitea`-tagged topic, and 403 `forbidden` for DMs (`channel == ""`, Q3-A) or `@agent`.
   - **CLI / box socket (`GET /v1/ws`, `internal/hub/ws.go:137`, `cmd/spool/main.go`)**: requires a box key or `self.keys`; `community_visitor` has neither and is refused 401/403.
   - **MCP (`internal/mcp/mcp.go`)**: stdio/box-key door; `community_visitor` has no box key and cannot open it.
   - **Embed (`internal/hub/embed_visitor.go:26-34`)**: requires `auth.EmbedBearer`; a `community_visitor` cookie session is refused.

### 4.2a HUM-10's two gates: channel open mark and `csitea` deny tag (FR-02a)

1. **Gate 1 — Explicit channel mark (`community_open`)**:
   - **Where it is kept (new)**: a forward-only rdb migration adds `community_open boolean NOT NULL DEFAULT false` (plus `community_open_by text NOT NULL DEFAULT ''`, `community_open_at timestamptz`) to `channels` (`0002_channels.sql:5`), exposed on `store.Channel` (`internal/store/channels.go:91-110`). Every existing channel and every newly created channel defaults to `false` (closed). This replaces any fixed `env.community.channels` list in cnf.
   - **Who may set it (spec proposal)**: workspace admins only (`rbac.Admin`), via `PUT /v1/channels/{channel}/community-open` (following `internal/hub/channel_default_priority.go:42` and `internal/hub/channel_ai_agents.go`). Never settable by `community_visitor` or non-admin channel creators.
   - **When taken off again**: setting `community_open = false` takes effect immediately: the channel disappears from `GET /v1/view/channels`, its topics/messages/files answer 404 `not_found`, search returns zero hits from it, and open `wui/ws` connections stop receiving frames for it.
2. **Gate 2 — The `csitea` deny tag**:
   - **What exists today**: `topic_tag_links` already stores tags of `kind = 'topic'` (`internal/hub/topic_tags.go:40-46`), `kind = 'message'` (`internal/hub/message_tags.go:32-38`), and `kind = 'doc'` for Qto workspace documents (`internal/hub/wsdoc_tags.go:29-33`, `spool doctree` SPL-9483). Issues sync `issues.labels` into `topic_tag_links` (`internal/store/issues.go:812,875`), and all issue routes are refused to visitors. Repo docs (`fs=repo`, `GET /v1/docs/{path...}`) cannot carry workspace tags (`wsdoc_tags.go:45-47`, `403 repo_docs_untaggable`). Files (`mayReadFile`, `internal/hub/rest.go:188,287`) have no tag table of their own and inherit visibility from the messages carrying them.
   - **Rule for `community_visitor`**: any object carrying the tag `csitea` is denied to visitors — even inside a `community_open` channel — and answers **404 `not_found`** (same status and body as an object that never existed). It is absent from all lists, topic/unread counts, search results (`tag:csitea` returns 0 hits), tag lists (`GET /v1/view/topic-tags` hides `csitea` and counts only non-`csitea` objects), live events (`wuiTargets`), links (`/locate`, `/ids`), and link previews (`/previews`).
   - **Coverage (spec proposal)**: a `csitea` tag on a **discussion** (topic) denies the entire discussion: its starter post, all its messages/replies, its attached files (`mayReadFile`), and any linked issues' titles/cards. A `csitea` tag on a **message** denies that message and its attached files. A `csitea` tag on a **Qto document** denies that document across all doc/search/tag routes (if any Qto doc is ever allow-listed).
   - **Visibility & mutation**: the `csitea` tag slug is never shown to a `community_visitor` in any response or frame, and `community_visitor` can neither set nor remove any tag (`POST/DELETE .../tags` refused by default).

### 4.3 Allow-list for `community_visitor` (default = refused)

Every registered hub route and every other door is **refused** to `community_visitor` by `communityGate` (section 4.2) unless listed in `communityAllowedRoutes` below. Closed routes (for example `GET /v1/view/issues*`, `GET /v1/view/lanes`, `GET /v1/view/roster`, `GET /v1/view/events`, `GET /v1/view/flow`, `GET /v1/channels/{channel}/members`, `GET /v1/channels/{channel}/box-pins`, `GET /v1/topics/{task_id}/loops*`, `GET /v1/topics/{task_id}/labels`, `GET /v1/messages/{msg_id}/tags`, `GET /v1/messages/{msg_id}/labels`, `GET /v1/tasks*`, `GET /v1/workspace/docs/{path...}`, `GET /v1/workspace/doctree*`, `GET /v1/members*`, `GET /v1/agent-*`, `GET /v1/tenant/*`, `GET /v1/calendar/*`, `POST /v1/channels`, `POST /v1/files`) are **not** listed here and are refused automatically with 403/404.

| route | why a visitor needs it | what is filtered inside it |
|---|---|---|
| `GET /{$}`, `GET /healthz`, `GET /v1/health`, `GET /version` | public health and version checks | no tenant data |
| `GET /api/v1/auth/providers`, `GET /api/v1/auth/{provider}/start`, `GET /api/v1/auth/{provider}/callback`, `POST /api/v1/auth/logout` | Q6-A social sign-in (Google, Facebook, LinkedIn) and sign-out | native password, `tenant` switch, and `act-as` routes remain refused |
| `GET /api/v1/auth/session`, `GET /api/v1/auth/profile`, `GET\|PUT\|DELETE /api/v1/auth/avatar`, `PUT /api/v1/auth/preferences` | own session, pseudonym profile, avatar, and UI preferences | only own `visitor-<hex>` record; no email, no other members, no `t1` roles/boxes |
| `GET /v1/view/channels` (`view.go:53`) | list open community channels | **only** `t1` channels with `community_open = true` (not archived/deleted); counts exclude `csitea`-tagged topics/messages; never `#issues` or unmarked channels |
| `GET /v1/view/topics` (`view.go:54`), `GET /v1/view/archived` (`view.go:63`) | list discussions in open community channels | **only** `community_open` channels, excluding any topic tagged `csitea`; requesting an unmarked channel answers 404 `not_found` |
| `GET /v1/view/topics/{task_id}` (`view.go:55`), `GET /v1/view/topics/{task_id}/children` (`view.go:56`) | read a discussion thread | 404 `not_found` unless channel is `community_open` and topic is not tagged `csitea`; `csitea`-tagged messages omitted; visitor authors shown as `visitor-<hex>`; zero emails, zero box ids |
| `GET /v1/view/messages` (`message_tag_reads.go:26`), `GET /v1/topics/{task_id}/messages` (`message_tag_reads.go:27`) | read messages / filter by non-`csitea` tag | **only** `community_open` channels and non-`csitea` topics/messages; `csitea` stripped from tag fields; `?tag=csitea` returns empty |
| `GET /v1/view/locate/{id}` (`view.go:57`), `POST /v1/view/ids` (`view.go:59`), `POST /v1/view/previews` (`view.go:61`) | resolve discussion/message links and previews | **only** targets in `community_open` channels without `csitea`; any other target is omitted or answers 404 `not_found` |
| `GET /v1/view/search` (`search.go:59`), `GET /v1/view/search/operators` (`search.go:60`) | search community discussions | **only** messages/topics in `community_open` channels without `csitea` (and allow-listed docs); issues, workspace docs, contacts, and `csitea` objects excluded (`tag:csitea` = 0 hits) |
| `GET /v1/view/topic-tags` (`topic_tags.go:41`) | list community topic tags | counts **only** non-`csitea` topics in `community_open` channels; `csitea` slug never returned; `?kinds=all` excludes issues and non-allow-listed docs |
| `GET /v1/wui/ws` (`wui.go:233`) | live updates and posting (`wuiSend`) in open channels | `wuiWelcome` omits `t1` boxes/agents/roster and unmarked channels; `wuiTargets` sends only `community_open` non-`csitea` frames; `wuiMayPost` refuses DMs, `@agent`, unmarked channels, and `csitea` topics |
| `PATCH\|DELETE /v1/messages/{msg_id}` (`server.go:603-604`), `PUT\|DELETE /v1/messages/{msg_id}/reactions` (`server.go:614,568`) | edit/delete own post and react in open discussions | 404 `not_found` outside `community_open` or on `csitea`-tagged topics/messages |
| `GET\|PUT /v1/me/reads` (`view.go:75-76`), `PUT /v1/me/channel-order` (`channel_order.go:114`) | own read marks and channel order | scoped strictly to `community_open` channels and non-`csitea` topics |
| `GET /v1/files/{file_id}` (`server.go:552`, `rest.go:188`) | download attachment on a readable community post | 404 `not_found` unless attached to a message in a `community_open` channel with no `csitea` tag on topic or message |
| `GET /v1/docs/{path...}` (`docs.go:37`) | Q4-B internal documentation | checks `docs.read`; serves **only** Q4-B allow-list (`csi-spl-doc/doc/` + `csi-spl-doc/specs/`, excluding operational/incident docs); `tree.json` filtered to allow-list; everything else 404 `not_found` |
| `OPTIONS` preflight on the allow-listed routes above | browser CORS preflight | returns 204 with no tenant data |

### 4.3a Route-walk and gate tests (FR-09)

1. **Code-derived route walk (`TestCommunityVisitorRouteWalk`)**:
   - Reads every registered hub route directly from the Go source (`mux.HandleFunc` in `internal/hub` and `internal/auth`, reusing the source-scan pattern of `mutatingRoutes` in `internal/hub/demo_test.go:205` and `readRoutes` in `internal/hub/demo_exfil_test.go:139,155`), **not** from this spec.
   - **(a) Default-deny across all routes**: calls every registered route as a `community_visitor` in `t1` and asserts 403 or 404 (or 401 on box/embed-only doors) unless the route is in `communityAllowedRoutes`.
   - **(b) Planted-route red control**: a route added with no allow-list entry is refused automatically by `communityGate`, proven by a planted route test that fails if `communityGate` is bypassed.
   - **(c) Stale allow-list check**: any entry in `communityAllowedRoutes` whose pattern no longer exists in the scanned `mux.HandleFunc` set fails the test.
   - **(d) Data-leak check on every open route**: for each route in `communityAllowedRoutes`, calls it asking for data in an unmarked channel, a `csitea`-tagged discussion, or a `csitea`-tagged document (where applicable), and asserts zero closed data, zero member emails, and zero box ids are returned.
2. **Gate tests for `community_open` and `csitea`**:
   - An unmarked channel (`community_open = false`): absent from channel list, 404 on topic/message/file reads, 0 search hits, 0 WS frames; same when `community_open` is turned back off.
   - A marked channel (`community_open = true`): visible, visitor can create/read discussions.
   - A `csitea`-tagged discussion and a `csitea`-tagged document in or under a marked channel: tested by direct link, list, search, count/unread, and live event (all 404 / absent / 0).
   - Dynamic tag addition: adding `csitea` to a discussion while a visitor has the page/`wui/ws` open stops any further live frames for it and turns subsequent reads into 404.

### 4.4 Selective 7-day wipe (never `t1` data or member replies)

Because the community lives in `t1`, `do_spl_demo_wipe` (which wipes an entire workspace's messages) is **never** used on `t1`. Instead, a periodic sweep (`SweepCommunity`, extending `SweepDemo` in `internal/store/demo_stay.go`):
- Targets **only** `tenant_memberships` in `t1` with `role = 'community_visitor'` and `access_until <= now` (7 days after admission).
- Deletes **only** that expired visitor's own `messages` rows (`from_id = visitor_hum_id` in `community_open` channels, plus their cascading reactions/deliveries/revisions), their `read_marks`, `flow_watches`, `message_reactions`, `channel_humans`, `member_activity`, and their `humans` row (if they hold no other membership).
- **Never** deletes any `t1` member's message, any unmarked channel row, or any other `t1` data.
- **Discussions that a `t1` member answered in**: if an expired visitor started a topic (`is_parent = 1`) and a `t1` member replied in it, the member's reply is **kept**; the expired visitor's starter message is tombstoned (`"[visitor post expired]"`, author cleared) rather than cascading-deleting the topic, so the member's reply remains readable in the thread.

### 4.5 Agents in `t1` never receive or act on a visitor's post

1. **Direct prompt / `@agent` / DM to agent (`FR-03`)**: `wuiMayPost` (`internal/hub/wui.go:905-922`) requires `rbac.AgentsCommand` whenever `agent != ""`. `community_visitor` lacks `agents.command`, so the hub refuses with **403 `forbidden`** before any store write.
2. **Channel fan-out (`FR-03`)**: `wuiSigning.fanOut` (`internal/hub/wui.go:844-845`) is `false` when the sender lacks `agents.command`. `wuiEnvelope` (`internal/hub/wui.go:1009-1025`) leaves `env.Sig == ""`, and `routeChannel` (`internal/hub/channels.go:355-357`) returns immediately when `env.Sig == ""` — **zero** rows are written to `deliveries` for any `t1` box, even if `t1` agents are seated in the community channel.
3. **Topic loops (`FR-03`)**: `topicLoopBeforeAgent` (`internal/hub/topic_loop_fire.go:229`) returns immediately when `rt.signing.agent == "" && !rt.signing.fanOut`. `topicLoopHuman` (`internal/hub/topic_loop_fire.go:219`) currently fires `loopEventPost` for any `HUM-*` post unless `rt.noteToSelf` is true; L3 must add a `community_visitor` skip in `topicLoopHuman` so a visitor's post starts **zero** loops (`after_human_reply`, `post_has_keyword`, `blocker_posted`, `no_reply_after_human`, etc.).
4. **Desk/agent read paths (`FR-05`)**: L3 audits whether any `t1` desk or agent seat reads community channels by another path (e.g. `spool_view` / `onAgentOp` / `onTail`), and ensures visitor-authored posts never wake a desk or trigger an agent action.
5. **How it is tested**: `TestCommunityVisitorCannotPromptAgents` (L3) verifies: (a) `@agent` and agent-DM sends from a `community_visitor` in `t1` return 403 with zero store writes; (b) a plain post in a `community_open` channel with a seated `t1` agent stores with `env.Sig == ""`, writes **zero** `deliveries` rows, and fires **zero** topic loops (both `topicLoopBeforeAgent` and `topicLoopHuman`); (c) a `t1` member's `@agent` reply in the same topic **does** create 1 delivery (positive control).

### 4.6 Docs, branding, data, WUI visibility, and open points

- **FR-04 (Docs)**: `handleGetDoc` (`tree.json` included) checks `docs.read`; for a `community_visitor`, it serves **only** the Q4-B allow-list (`csi-spl-doc/doc/` + `csi-spl-doc/specs/`, excluding operational/incident docs); every other path answers 404.
- **FR-06 (Branding, WUI, & locales)**: the login card, community header, and welcome topic carry **"spool-hub's agentic development community"**; every new string is a key in all 19 locale files and passes `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` (`Lang-review: gct <run id>`). For a `community_visitor`, the WUI draws nothing of the closed parts (no issues, boards, workspace docs, members, agents, tasks, or channel-create UI).
- **Public static WUI files**: because `csi-spl-wui` ships as a static `nuxt generate` bundle on Firebase Hosting, its compiled JS/CSS chunks and public assets (`csi-spl-wui/src/public/*`, including `agent-install.sh`, `help-md/*`, `sw.js`) are already public to any unauthenticated browser; they contain UI code and generic help docs, never `t1` data.
- **FR-07 (Caps & go-live gate)**: rate, message size, and sign-up caps (R3) plus `env.community.enabled` (default `false` in `dev` and `prd`) and `env.community.max_stay` (`7d`) are cnf keys in `csi-spl-cnf/csi-spl/all.env.yaml`. Until HUM-10's go, `enabled: false` blocks all visitor admission and `communityFenced` denies any `community_visitor` seat in `t1`.
- **FR-08 (Personal data)**: visitor data is personal data under the fleet data rule.
- **Open points (traces the hub cannot hide today, with cost)**:
  1. **Prose mentions by `t1` members in open channels**: if a `t1` member types a closed channel name (`#ops`), an issue key (`SPL-n`), or an agent id (`@c-001`) in a message inside a `community_open` channel, the hub strips link previews (`/previews`, `/ids`) but does not automatically redact raw message text (cost of automatic redaction: content-filter maintenance + false positives).
  2. **UUID vs malformed-ID timing**: handlers that validate `uuidRe` before DB lookup (`canReadTopic`, `mayReadFile`) return 404 faster on non-UUIDs than on real-format UUIDs; unifying constant-time 404 across all DB lookups is non-trivial (cost: extra dummy query per bad ID).
  3. **Repo doc tagging**: repo docs (`fs=repo`) cannot carry workspace `csitea` tags (`wsdoc_tags.go:45-47`); they rely on the Q4-B file allow-list rather than dynamic `csitea` tagging (cost to change: per-doc metadata index).
  4. **Static WUI bundle**: hiding closed-feature route names/strings from the compiled JS bundle itself would require a separate visitor WUI build and deploy (cost: second Firebase Hosting target + CI pipeline).

## 5. Build lanes

| lane | scope | kind | after | size | proof |
|---|---|---|---|---|---|
| L1 | rdb migration (`community_visitor` role + `channels.community_open`), `rbac.Defaults`, `rbac.Exclusive`, `communityGate` pre-handler default-deny, `TestCommunityVisitorRouteWalk` (FR-01, FR-02, FR-09) | complex_coding | — | **large** | `go test ./internal/rbac/... ./internal/hub/...`, `PRE_PUSH_TIER=full` |
| L2 | `communityFenced` + `PUT /v1/channels/{channel}/community-open` + `csitea` tag exclusion across reads/counts/search/tags/WS/files (FR-02, FR-02a), Q6-A admission, Q5-B pseudonym, Q1-B 7-day selective sweep (`SweepCommunity`), caps & `env.community.enabled: false` cnf (FR-07) | complex_coding | L1 | **large** | hub tests on Postgres, gate tests for `community_open` + `csitea`, `do_tpl_gen` + `git diff --exit-code` |
| L3 | agent refusal (`topicLoopHuman` skip + `wuiMayPost` + desk filter; FR-03, FR-05), `docs.read` + Q4-B allow-list (FR-04) | complex_coding | L1 | **medium** | `TestCommunityVisitorCannotPromptAgents`, docs refusal test |
| L4 | WUI: login card, community header, visitor-only nav (draws nothing closed), 19 locales + GCT (FR-06) | simple_coding | L2 | **small/medium** | `pnpm run typecheck`, `pnpm run test:unit`, `pnpm run test:e2e` |
| L5 | e2e test and prd-runnable proof (section 6) | tests | L3, L4 | **medium** | section 6 |

### 5.1 Cost note for HUM-10: fencing inside `t1` vs a separate workspace

Fencing `community_visitor` **inside `t1`** costs significantly more than a separate `community` workspace:
- A separate workspace reuses `demoFenced` (~10 lines in `access()`) and `TestDemoExfiltration` as-is (L1 medium, L2 medium).
- Inside `t1`, `topics.read` is the door to 200+ `GET` routes on live `t1` data, so **L1** grows to **large** (`communityGate` pre-handler allow-list + full code-derived route-walk test) and **L2** grows to **large** (`channels.community_open` + `csitea` tag filtering across `privacy.go`, `view.go`, `search.go`, `topic_tags.go`, `message_tag_reads.go`, `rest.go`, `wui.go`, `locate.go`, `view_ids.go`, `view_previews.go`, plus a selective 7-day per-author wipe that tombstones visitor-started threads when a `t1` member has replied).

## 6. E2E test plan, runnable in prd

Prd guards (`csi-spl-doc/doc/md/guides/devops-guide.md` section 16.1): refuses prd without an explicit opt-in variable; writes only in a test workspace of `spl_test_workspaces` (`e2e` or `e2e-*`) until HUM-10's go enables `env.community.enabled` in `t1`; at most 5 requests/s; cleans up test topics and visitors afterwards.

1. **Go-live gate off by default**: with `env.community.enabled: false`, a visitor cannot sign in to `t1`.
2. **Fresh visitor A signs in** via Google/Facebook/LinkedIn (Q6-A; native password refused), sees **"spool-hub's agentic development community"**, and lands in a `community_open` channel.
3. **A creates a discussion** in a `community_open` channel and posts a question; it is listed.
4. **A reads docs (Q4-B)**: an allow-listed `csi-spl-doc/doc/` or `csi-spl-doc/specs/` path renders; an operational/incident path answers 404.
5. **Visitor B signs in and replies**: A and B see the thread under generated pseudonyms (`visitor-<hex>`, Q5-B), with no email shown.
6. **Owner replies**: A and B see it.
7. **A tags the owner**: owner gets the mention; zero agent box deliveries, zero topic loops. Owner then commands an agent in that topic: 1 delivery.
8. **Refused & hidden (`community_open` + `csitea` + default-deny)**: unmarked channel 404/absent; `csitea`-tagged discussion in a `community_open` channel absent from list/search/counts/WS and 404 by direct link (including when tagged live); create a channel 403; `@agent` send 403 with 0 deliveries; DM to agent or B 403 (Q3-A); file upload 403; closed `t1` routes (issues/boards/members/agents/events/tasks/loops/exports) 403/404; `X-Spool-Tenant: <other>` 403.
9. **7-day wipe (Q1-B)**: after 7 days, `SweepCommunity` removes A's account and A's standalone posts, while preserving the owner's reply in step 6 (tombstoned starter).

<!-- version: 0.4.0 · updated: 2026-12-27 · last-edit: 2026-12-27T10:35:00Z -->
