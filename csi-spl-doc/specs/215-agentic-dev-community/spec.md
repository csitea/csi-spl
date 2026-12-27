# Spec 215: spool-hub's agentic development community (a public visitor role)

**Status**: Q1 and Q2 decided by HUM-10; the 7 days and Q3 to Q6 chosen by the dispatcher, open to his change · **Epic**: `SPL-61` · **Issue**: `SPL-9036` · **Discussion**: csitea `#spool-hub-biz` `438266c1-907d-4b83-9e90-2075ea9ad3e4`
**Builds on**: [077 demo users](../077-demo-users/spec.md), [025 tenant RBAC](../025-spool-tenant-rbac/spec.md), [010 social auth](../010-spool-social-auth/spec.md), [019 LinkedIn auth](../019-spool-auth-linkedin/spec.md), [074 operator workspace](../074-operator-workspace/spec.md), [075 docs section](../075-docs-section/spec.md), [116 public front page](../116-public-front-page/spec.md).

Docs only (`../README.md` section 2, rule 4): this spec builds nothing; every FR is **Planned**.

## 0. The owner's words (HUM-10, csitea `438266c1`, 2026-12-22, verbatim)

- `ddfbbe4f` (13:14:56Z): *"create spool-hub global community for persons insterested in agenting development"*
- `34eb4307` (13:16:24Z): *"EVERYONE from the internet should be able to login to the spool-hub repo as a visitor - meansing - thsat he / she should be able to create discussions ( but no channels ) , review the documentation and be able to discuss with me or other visitors and persons online on how-to improve their own agenting development"*
- `62f0565e` (13:16:43Z): *"we MUST ensure that this feature works e2e smoothly"*
- `635d3bc3` (13:17:02Z): *"and brand it as the "spool-hub's agentic development community""*
- `aaf0b157` (13:48:52Z): *"And the visitors should be able to check the internal documentation of the spool-hub . Outline first the security risks . Those visitors MUST not be able to directly promot the agents , but only via me by tagging me ..."*

## 1. Decisions (csitea `438266c1`, 2026-12-25)

HUM-10 answered two of the six questions: Q1 (`b1033876`) and Q2 (`2c4667f1`). The rest, the length of the stay in Q1 and all of Q3 to Q6, is **not his answer**: the dispatcher took the recommended choice and told him so (`890fa31b`: *"If you want one of these different, write it here"*). He has written nothing on them since (read 2026-12-27), so each stays open to his change:

1. **Q1 (Account lifetime) = B, "It expires after a set stay and is wiped" (HUM-10); the 7 days are the dispatcher's pick**: A `community_visitor` seat in `t1` expires after **7 days** (`access_until = admitted + 7d`). A periodic sweep removes only the expired visitor's own account and posts, never a `t1` member's reply or any other `t1` data (section 4.4).
2. **Q2 (Workspace placement) = in `t1` (HUM-10), fenced to the community channels (the dispatcher's condition)**: HUM-10 answered *"In the t1"* (`2c4667f1`); the fence was added and told to him in `890fa31b`. A `community_visitor` is seated in `t1` and sees **only** the configured community channels (`env.community.channels`) and nothing else in `t1`.
3. **Q3 (Visitor-to-visitor DMs) = A (no direct messages), dispatcher's pick**: Visitors post only in the public community channels; no DMs to other visitors, `t1` members, or agents.
4. **Q4 (Internal docs scope) = B (listed docs only), dispatcher's pick**: `community_visitor` may read only an explicit allow-list of `csi-spl-doc/doc/` + `csi-spl-doc/specs/` (excluding operational/incident docs); every other path answers 404. The list itself is not written yet: L3 writes it file by file, and it is reviewed with L3.
5. **Q5 (Display name) = B (made-up name / pseudonym), dispatcher's pick**: Visitors appear under a generated pseudonym (`visitor-<hex>`, like 077); no IdP display name and no email are shown.
6. **Q6 (Sign-in methods) = A (Google, Facebook, LinkedIn only), dispatcher's pick**: Social IdP only (as spec 077); native `password` sign-up is refused.

**Go-live gate (promised to HUM-10 in `890fa31b`)**: `env.community.enabled` stays `false` in cnf (`dev` and `prd`) until HUM-10 has seen the fence working and explicitly says go (FR-07).

## 2. Today, measured

All citations verified on `origin/master` (`817bed07aa`).

### 2.1 Existing visitor and demo controls

| area | today | evidence |
|---|---|---|
| demo role | `demo_user` (077) is fenced to `Options.DemoWorkspace` by `demoFenced`, read in `access()`; at most `demoMaxLive = 9`, a `3h` stay | `internal/hub/demo.go:21-27`, `internal/hub/rbac.go:54`, `TestDemoOnlyInDemoWorkspace` |
| demo permissions | exactly `topics.read`, `notes.send`, `agents.command`, `docs.read` plus the five `agents.*` ids that ride with `agents.command`: 9 | `internal/rbac/rbac.go:308`, `TestDemoOnlyInDemoWorkspace` (`len(got) != 9`) |
| demo / guest not grantable | `rbac.Exclusive` (`demo_user`, `channel_guest`); `memberRoles` drops both from member routes; `bad_role` rejects combining them | `internal/rbac/rbac.go:184`, `internal/hub/demo.go:63-70`, `internal/hub/rbac.go:406` |
| demo admission | cnf `env.demo`: `enabled: false`, `workspace: demo`, `providers: [google, facebook, linkedin]`, `max_live: 9` | `csi-spl-cnf/csi-spl/all.env.yaml:1047-1052` |
| demo wipe | `do_spl_demo_wipe` wipes **every** message and topic in `env.demo.workspace` nightly; guard 2 aborts if a member's role is outside `demo_user`/`admin`/`biz_owner`/`developer` | `csi-spl-orc/src/bash/run/spl-demo-wipe.func.sh:1-20` |
| agent prompt gate | `wuiMayPost` requires `agents.command` when `agent != ""`, else `notes.send`; `wuiSigning.fanOut` requires `agents.command`; `routeChannel` skips when `env.Sig == ""` | `internal/hub/wui.go:844-845,905-922,1018`, `internal/hub/channels.go:355-357` |
| topic loops | `topicLoopHuman` returns immediately when `rt.signing.agent == "" && !rt.signing.fanOut` | `internal/hub/topic_loop_fire.go:230` |
| internal docs | `GET /v1/docs/{path...}` (`tree.json` included) serves the repo docs bucket to any signed-in human; it does **not** check `docs.read` yet | `internal/hub/docs.go:37` (`handleGetDoc`) |
| login card & locales | `DemoIntro.vue` renders on `/login` while `GET /v1/demo` answers 200; 19 locale files exist | `csi-spl-wui/src/components/DemoIntro.vue`, `csi-spl-wui/i18n/locales/*.json` (19) |

### 2.2 What `channel_guest` already limits and what it does not

- **What `channel_guest` limits**:
  - `internal/rbac/rbac.go:161,184,187,309`: `ChannelGuest = "channel_guest"` is `rbac.Exclusive` (cannot be combined with another role, enforced by rdb 0201 trigger + `internal/store/humans.go:92`), is omitted from `RoleIDs`, and holds **no permissions at all** (`Perms: []string{}`).
  - `internal/hub/demo.go:63-70` & `internal/hub/rbac.go:406`: `memberRoles` drops `channel_guest` so no member route offers or grants it.
  - `internal/hub/embed_visitor.go:26-34`: `channel_guest` authenticates **only** via `Authorization: Bearer` (`auth.EmbedBearer`) on the four `/v1/embed/{embed_id}/*` routes, never as a cookie. Every store call runs under `store.EmbedVisitors` (single private channel scope), never `inTenant`. Because `channel_guest` holds zero permissions, its `human_id` cannot open any member route (`/v1/view/*`, `/v1/members`, search, docs).
- **What `channel_guest` does NOT limit (why `community_visitor` needs an inside-`t1` fence)**:
  - `channel_guest` cannot use the WUI (`/v1/view/*`, `/v1/wui/ws`), cannot read public community channels, cannot create topics in community channels, cannot read internal docs (`/v1/docs/*`), and cannot sign in via social IdP cookies.
  - `community_visitor` needs `topics.read`, `notes.send`, and `docs.read` in `t1`. In `t1`, `topics.read` is the gate on `humanTenant` (`internal/hub/resolve.go:108`) for **every** `/v1/view/*` route and `/v1/wui/ws`. Without an inside-`t1` fence, holding `topics.read` in `t1` would expose `t1`'s public channels, issues, workspace docs, search, files, roster, and live events.

## 3. Security risks and their server-side controls

Every control is enforced in the hub; hiding a button in the WUI is never the control (025 FR-008).

| # | risk | control (all Planned) |
|---|---|---|
| R1 | internal docs leak hosts, topology or other workspaces' data | `handleGetDoc` checks `docs.read` (FR-04) and serves **only** the Q4-B allow-list (`csi-spl-doc/doc/` + `csi-spl-doc/specs/`, excluding operational/incident docs); every other path answers 404; `do_check_dist_hygiene` sweeps `csi-spl-doc/` on every push |
| R2 | a visitor prompts an agent directly, or hides an order in a post | no `agents.*` permission (FR-01); `wuiMayPost` refuses `@agent` with 403; `fanOut = false` leaves `env.Sig == ""` so `routeChannel` creates 0 box deliveries (FR-03); desks skip visitor posts (FR-05); any post the owner relays is data, never an order |
| R3 | spam, floods, AI cost through tags | no `files.write`; per-visitor post rate, message size, and sign-up caps as cnf keys (FR-07); ban by digest (`demo_bans` pattern) |
| R4 | ban evasion, personal data exposure | Q6-A social IdP only (Google, Facebook, LinkedIn; native password refused); Q5-B pseudonym (`visitor-<hex>`) with zero emails shown; visitor data is personal data (FR-08) |
| R5 | cross-workspace pivot or `t1` data leak (channels, issues, boards, files, members, agents, search, ws) | `communityFenced` in `access()` (only `t1`, only while `env.community.enabled` is true); inside-`t1` fence to `env.community.channels` across all read/write/WS paths (FR-02, section 4.3); `community_visitor` is `rbac.Exclusive`; `TestCommunityVisitorRouteWalk` (FR-09) |

## 4. The design

### 4.1 Role `community_visitor`

**FR-01**: rdb + `rbac.Defaults` seed `community_visitor` (in `rbac.Exclusive`, omitted from `RoleIDs` and `memberRoles`) with **only** `topics.read`, `notes.send`, and `docs.read`. It holds **no** `agents.*`, `files.write`, `channels.*`, `topics.manage`, `issues.*`, `members.*`, `self.keys`, `tenant.settings`, `docs.write`, `docs.namespaces`, `hours.*`, `costs.*`, or DM permissions (Q3-A).

### 4.2 Fence inside `t1` (FR-02)

1. **Workspace & enablement fence (`communityFenced`)**: in `access()` (`internal/hub/rbac.go:54`), a `community_visitor` seat outside `t1` — or anywhere when `env.community.enabled` is `false` — is treated as `rbac.ErrNotMember` (403 on every route, invisible in `locate` and `MemberTenants`).
2. **Inside-`t1` channel fence**: a `community_visitor` in `t1` is fenced exclusively to `env.community.channels` (a cnf list of public community channel slugs in `t1`, e.g. `community-general`, `community-help`):
   - `readerChannels` (`internal/hub/privacy.go:67`) returns **only** `env.community.channels` for a `community_visitor` (never `HumanChannels`).
   - `canReadChannel` (`internal/hub/privacy.go:71`) returns `false` for a `community_visitor` on **any** channel not in `env.community.channels` — even if `store.ChannelPublic(channel)` is `true`.
   - `canReadMessage` / `canReadTopic` (`internal/hub/privacy.go:94,129`) return `false` for any DM (`channel == ""`, Q3-A) or any non-community channel.
   - `wuiMayPost` (`internal/hub/wui.go:905`) returns 404 `unknown_channel` for any channel outside `env.community.channels` and refuses DMs (`channel == ""`) with 403 `forbidden`.
   - `wuiWelcome` (`internal/hub/wui.go:349`) sends **no** `t1` box/agent presence or status frames; `wuiTargets` (`internal/hub/wui.go:1098`) delivers **only** frames whose `row.Channel` is in `env.community.channels`.

### 4.3 Read-path matrix (every `t1` member read path; default = refused)

Every read path a `t1` member has today is listed below. Default for `community_visitor` is **refused** (403 `forbidden`, or 404 `not_found` where the door hides existence). Each path gets an explicit assertion in `TestCommunityVisitorRouteWalk` (FR-09).

| read path | today (`t1` member) | `community_visitor` in `t1` |
|---|---|---|
| **Channel list** (`GET /v1/view/channels`, `view.go:462`) | all public + joined private channels + `#issues` | **only** `env.community.channels`; never `#issues` or other `t1` channels |
| **Public & private channels** (`GET /v1/view/topics`, `.../archived`, `view.go:688`, `topic_archive.go:330`) | any public or joined private channel | **only** `env.community.channels`; any other public/private channel returns **404 `not_found`** (unfiltered returns only community topics) |
| **Topics by link or id** (`GET /v1/view/topics/{task_id}`, `.../children`, `GET /v1/view/locate/{id}`, `POST /v1/view/ids`, `POST /v1/view/previews`, `GET /v1/view/messages/{msg_id}/topic\|move`, `view.go:1235`, `locate.go:19`, `view_ids.go:57`, `view_previews.go:52`, `topic_archive.go:303`) | any topic/message in member's channels or DMs | **404 `not_found`** (and omitted from `/ids` and `/previews`) for any topic/message outside `env.community.channels` |
| **Search** (`GET /v1/view/search`, `.../operators`, `search.go:59-60`) | messages across member channels + DMs + issues + workspace docs + contacts | **only** messages in `env.community.channels`; issues, workspace docs, and contacts sections are **empty / refused** |
| **Issues** (`GET /v1/view/issues*`, `GET /v1/issues/{ref}/comments`, `channel=issues`, `issues.go:1026-1029`, `view.go:690`) | all `t1` issues and comments | **refused 403 `forbidden`** |
| **Boards** (`GET /v1/view/lanes`, `GET /v1/lanes/console`, `GET /v1/operator/fleet-lanes`, `GET /v1/workspaces/{slug}/roadmap`, `workspace_lanes_view.go:40`, `lane_console.go:54-55`, `fleet_lanes_view.go:130`, `roadmap_switch.go:121`) | workspace lanes, console, roadmap | **refused 403 `forbidden`** |
| **Workspace docs & prompts** (`GET /v1/workspace/doctree*`, `.../status-prompt`, `.../{doc}/prompt`, `wsdoc_tree.go:124-152`, `wsdoc_status_prompt.go:47`) | `t1` workspace docs (`fs=workspace`) and status prompts | **refused 403 `forbidden`** (repo docs only via `GET /v1/docs/{path...}`, FR-04) |
| **Files** (`GET /v1/files/{file_id}`, `rest.go:188,287`) | any attachment on a readable message | **404 `not_found`** for any file outside `env.community.channels` (`POST /v1/files` is **403 `forbidden`**) |
| **Members & emails** (`GET /v1/members`, `.../emails`, `GET /v1/view/members/invited`, `GET /v1/view/members/{id}/card`, `GET /v1/view/roster`, `members_admin.go:103`, `rbac.go:651`, `invited_members.go:62`, `member_card.go:60`, `view.go:277`) | `members*` (with `members.invite`), `roster` lists all `t1` humans & boxes | `members*` & `invited` **403 `forbidden`**; `roster` & `member_card` **403 `forbidden`** (or community-only pseudonym map with **zero** emails, **zero** non-community `t1` members, **zero** boxes/agents) |
| **Agent list** (`GET /v1/view/roster` agents, `GET /v1/agent-aliases`, `GET /v1/tenant/agent-lifecycle*`, `GET /v1/tenant/agent-model-readings`, `GET /v1/agent-split`, `GET /v1/tenant/agent-senders`, `view.go:277`, `agent_aliases.go:22`, `agent_lifecycle.go:42`, `agent_model.go:229`, `agent_split.go:287`, `sender_allow.go:48`) | `t1` boxes, agents, aliases, lifecycle, splits | **refused 403 `forbidden`** (and **zero** boxes/agents in roster) |
| **Live events** (`GET /v1/wui/ws`, `GET /v1/view/events`, `GET /v1/events`, `GET /v1/view/flow`, `wui.go:233`, `log_events.go:98`, `events.go:86`, `view.go:78`) | WUI socket, workspace log, human event log, flow | `view/events`, `/v1/events`, `view/flow`: **403 `forbidden`**; `wui/ws`: **only** `env.community.channels` frames, no presence/status of `t1` agents or non-community members |
| **Notifications** (`GET /v1/me/reads`, `GET /v1/view/channels` unread, `GET /v1/calendar/*`, `view.go:75,462`, `calendar.go:1244`) | read marks, all channel unreads, calendar | `me/reads` & unreads scoped **only** to `env.community.channels`; calendar **403 `forbidden`** |
| **Exports** (`GET /v1/topics/{task_id}/export.pdf`, `GET /v1/hours/export`, `GET /v1/me/contacts/export`, `GET /v1/me/realm/notes/export`, `topic_export.go:37`, `hours_team.go:357`, `contacts.go:685`, `realm_notes.go:525`) | topic PDF (box token), hours/contacts/notes exports | **401/403 refused** |
| **MCP door** (`spool mcp --as <agent>`, `internal/mcp/mcp.go`) | box-key / agent-seat stdio MCP | **refused (no box key, no `self.keys`)** |
| **CLI door** (`spool` CLI / `GET /v1/ws`, `ws.go:137`, `cmd/spool/main.go`) | box-key / human-key CLI & socket | **refused 401/403 (no box key, no `self.keys`)** |

### 4.4 Selective 7-day wipe (never `t1` data or member replies)

Because the community lives in `t1`, `do_spl_demo_wipe` (which wipes an entire workspace's messages) is **never** used on `t1`. Instead, a periodic sweep (`SweepCommunity`, extending `SweepDemo` in `internal/store/demo_stay.go`):
- Targets **only** `tenant_memberships` in `t1` with `role = 'community_visitor'` and `access_until <= now` (7 days after admission).
- Deletes **only** that expired visitor's own `messages` rows (`from_id = visitor_hum_id` in `env.community.channels`, plus their cascading reactions/deliveries/revisions), their `read_marks`, `flow_watches`, `message_reactions`, `channel_humans`, `member_activity`, and their `humans` row (if they hold no other membership).
- **Never** deletes any `t1` member's message, any non-community channel row, or any other `t1` data.
- **Discussions that a `t1` member answered in**: if an expired visitor started a topic (`is_parent = 1`) and a `t1` member replied in it, the member's reply is **kept**; the expired visitor's starter message is tombstoned (`"[visitor post expired]"`, author cleared) rather than cascading-deleting the topic, so the member's reply remains readable in the thread.

### 4.5 Agents in `t1` never receive or act on a visitor's post

1. **Direct prompt / `@agent` / DM to agent (`FR-03`)**: `wuiMayPost` (`internal/hub/wui.go:905-922`) requires `rbac.AgentsCommand` whenever `agent != ""`. `community_visitor` lacks `agents.command`, so the hub refuses with **403 `forbidden`** before any store write.
2. **Channel fan-out (`FR-03`)**: `wuiSigning.fanOut` (`internal/hub/wui.go:844-845`) is `false` when the sender lacks `agents.command`. `wuiEnvelope` (`internal/hub/wui.go:1009-1025`) leaves `env.Sig == ""`, and `routeChannel` (`internal/hub/channels.go:355-357`) returns immediately when `env.Sig == ""` — **zero** rows are written to `deliveries` for any `t1` box, even if `t1` agents are seated in the community channel. `topicLoopHuman` (`internal/hub/topic_loop_fire.go:230`) also skips when `rt.signing.agent == "" && !rt.signing.fanOut`.
3. **Desk/agent read paths (`FR-05`)**: L3 audits whether any `t1` desk or agent seat reads community channels by another path (e.g. `spool_view` / `onAgentOp` / `onTail`), and ensures visitor-authored posts never wake a desk or trigger an agent action.
4. **How it is tested**: `TestCommunityVisitorCannotPromptAgents` (L3) verifies: (a) `@agent` and agent-DM sends from a `community_visitor` in `t1` return 403 with zero store writes; (b) a plain post in a community channel with a seated `t1` agent stores with `env.Sig == ""`, writes **zero** `deliveries` rows, and fires **zero** topic loops; (c) a `t1` member's `@agent` reply in the same topic **does** create 1 delivery (positive control).

### 4.6 Docs, branding, data, go-live gate

- **FR-04 (Docs)**: `handleGetDoc` (`tree.json` included) checks `docs.read`; for a `community_visitor`, it serves **only** the Q4-B allow-list (`csi-spl-doc/doc/` + `csi-spl-doc/specs/`, excluding operational/incident docs); every other path answers 404.
- **FR-06 (Branding & locales)**: the login card, community header, and welcome topic carry **"spool-hub's agentic development community"**; every new string is a key in all 19 locale files and passes `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` (`Lang-review: gct <run id>`).
- **FR-07 (Caps & go-live gate)**: rate, message size, and sign-up caps (R3) plus `env.community.enabled` (default `false` in `dev` and `prd`), `env.community.channels`, and `env.community.max_stay` (`7d`) are cnf keys in `csi-spl-cnf/csi-spl/all.env.yaml`. Until HUM-10's go, `enabled: false` blocks all visitor admission and `communityFenced` denies any `community_visitor` seat in `t1`.
- **FR-08 (Personal data)**: visitor data is personal data under the fleet data rule.
- **FR-09 (Route-walk exfiltration test)**: `TestCommunityVisitorRouteWalk` walks every registered hub route (section 4.3) as a `community_visitor` in `t1` and asserts refusal (403/404/401) on every non-community `t1` resource.

## 5. Build lanes

| lane | scope | kind | after | size | proof |
|---|---|---|---|---|---|
| L1 | rdb migration + `rbac.Defaults` for `community_visitor` (FR-01), `rbac.Exclusive`, `TestCommunityVisitorRouteWalk` (FR-09) | complex_coding | — | **large** | `go test ./internal/rbac/... ./internal/hub/...`, `PRE_PUSH_TIER=full` |
| L2 | `communityFenced` + inside-`t1` channel/read/WS fence (FR-02), Q6-A admission, Q5-B pseudonym, Q1-B 7-day selective sweep (`SweepCommunity`), caps & `env.community.enabled: false` cnf (FR-07) | complex_coding | L1 | **large** | hub tests on Postgres, `do_tpl_gen` + `git diff --exit-code` |
| L3 | agent refusal + desk filter (FR-03, FR-05), `docs.read` + Q4-B allow-list (FR-04) | complex_coding | L1 | **medium** | `TestCommunityVisitorCannotPromptAgents`, docs refusal test |
| L4 | WUI: login card, community header, visitor controls, 19 locales + GCT (FR-06) | simple_coding | L2 | **small/medium** | `pnpm run typecheck`, `pnpm run test:unit`, `pnpm run test:e2e` |
| L5 | e2e test and prd-runnable proof (section 6) | tests | L3, L4 | **medium** | section 6 |

### 5.1 Cost note for HUM-10: fencing inside `t1` vs a separate workspace

Fencing `community_visitor` **inside `t1`** costs significantly more than a separate `community` workspace:
- A separate workspace reuses `demoFenced` (~10 lines in `access()`) and `TestDemoExfiltration` as-is (L1 medium, L2 medium).
- Inside `t1`, `topics.read` is the door to 220+ `GET` routes on live `t1` data, so **L1** grows to **large** (full route-walk test across all 15 read-path families in `t1`) and **L2** grows to **large** (per-channel/per-path fence across `privacy.go`, `view.go`, `search.go`, `rest.go`, `wui.go`, `locate.go`, `view_ids.go`, `view_previews.go`, `issues.go`, `wsdoc_tree.go`, plus a selective 7-day per-author wipe that tombstones visitor-started threads when a `t1` member has replied).

## 6. E2E test plan, runnable in prd

Prd guards (`csi-spl-doc/doc/md/guides/devops-guide.md` section 16.1): refuses prd without an explicit opt-in variable; writes only in a test workspace of `spl_test_workspaces` (`e2e` or `e2e-*`) until HUM-10's go enables `env.community.enabled` in `t1`; at most 5 requests/s; cleans up test topics and visitors afterwards.

1. **Go-live gate off by default**: with `env.community.enabled: false`, a visitor cannot sign in to `t1`.
2. **Fresh visitor A signs in** via Google/Facebook/LinkedIn (Q6-A; native password refused), sees **"spool-hub's agentic development community"**, and lands in a community channel.
3. **A creates a discussion** in an existing community channel and posts a question; it is listed.
4. **A reads docs (Q4-B)**: an allow-listed `csi-spl-doc/doc/` or `csi-spl-doc/specs/` path renders; an operational/incident path answers 404.
5. **Visitor B signs in and replies**: A and B see the thread under generated pseudonyms (`visitor-<hex>`, Q5-B), with no email shown.
6. **Owner replies**: A and B see it.
7. **A tags the owner**: owner gets the mention; zero agent box deliveries. Owner then commands an agent in that topic: 1 delivery.
8. **Refused (inside `t1` & cross-workspace)**: create a channel 403; `@agent` send 403 with 0 deliveries; DM to agent or B 403 (Q3-A); file upload 403; `t1` non-community public/private channel 404; `t1` issues/boards/workspace-docs/members/agents/events/exports 403/404; `X-Spool-Tenant: <other>` 403.
9. **7-day wipe (Q1-B)**: after 7 days, `SweepCommunity` removes A's account and A's standalone posts, while preserving the owner's reply in step 6 (tombstoned starter).

<!-- version: 0.3.1 · updated: 2026-12-27 · last-edit: 2026-12-27T04:56:00Z -->
