# Spec 215: Spool-Hub's Agentic Development Community (Public Visitor Role)

**Status**: Draft
**Epic**: `SPL-61`
**Issue**: `SPL-9036`
**Spec number**: `215` (next free after `213-polyglot-app` on `origin/master`; `214` taken in review)
**Discussion**: `438266c1-907d-4b83-9e90-2075ea9ad3e4` (csitea `#spool-hub-biz`)
**Builds on**: [077 demo users](../077-demo-users/spec.md), [025 tenant RBAC](../025-spool-tenant-rbac/spec.md), [010 social auth](../010-spool-social-auth/spec.md), [019 LinkedIn auth](../019-spool-auth-linkedin/spec.md), [074 operator workspace](../074-operator-workspace/spec.md), [075 docs section](../075-docs-section/spec.md), [116 public front page](../116-public-front-page/spec.md).

Status words follow `../README.md` §2.3 (`Implemented`, `Partial`, `Planned`). Docs only (`../README.md` §2.4): this spec builds nothing.

---

## 0. Owner's Orders (Verbatim)

HUM-10, csitea `#spool-hub-biz` (`438266c1-907d-4b83-9e90-2075ea9ad3e4`), 2026-12-22:

- `ddfbbe4f` (13:14:56Z): *"create spool-hub global community for persons insterested in agenting development"*
- `34eb4307` (13:16:24Z): *"EVERYONE from the internet should be able to login to the spool-hub repo as a visitor - meansing - thsat he / she should be able to create discussions ( but no channels ) , review the documentation and be able to discuss with me or other visitors and persons online on how-to improve their own agenting development"*
- `62f0565e` (13:16:43Z): *"we MUST ensure that this feature works e2e smoothly"*
- `635d3bc3` (13:17:02Z): *"and brand it as the "spool-hub's agentic development community""*
- `aaf0b157` (addendum, 13:48:52Z): *"And the visitors should be able to check the internal documentation of the spool-hub . Outline first the security risks . Those visitors MUST not be able to directly promot the agents , but only via me by tagging me ..."*

---

## 1. Security Risks and Controls (Read First)

Opening a workspace to uninvited visitors from the public Internet who can **read internal documentation** and **post discussions** creates five distinct threat surfaces. Every risk below must have a server-side control before launch; WUI hiding alone fails open (`025` FR-008).

| # | Threat / Risk | What a hostile visitor could do | Server-side Control |
|---|---|---|---|
| **R1** | **Internal documentation leakage** | Internal docs under `csi-spl-doc/` may reference internal hostnames, operational topology, incident details, or non-public runbooks; a path-traversal or bucket-listing bug could expose non-doc files or other workspaces' docs. | 1. **Repo-docs boundary & Q4 scope**: `GET /v1/docs/tree.json` and `GET /v1/docs/{path}` serve repo docs only (never workspace-private docs of `t1` or customer workspaces); whether all `csi-spl-doc/` repo markdown is exposed or an allow-list filter excludes internal-only/restricted paths depends on **Q4** (Section 8).<br>2. **Path & header hardening** (already in `internal/hub/docs.go`): `ValidDocsPath` regex + 512-char cap, `nosniff`, `CSP: sandbox; default-src 'none'`.<br>3. **Distribution hygiene**: `do_check_dist_hygiene` sweeps `csi-spl-doc/` on every push so no secrets, personal names, or literal owner emails exist in repo markdown. |
| **R2** | **Direct or indirect prompt injection into agents** | A visitor posts `@agent` commands, DMs an agent, or embeds hidden instructions in a topic body/title to make an agent run tools, leak workspace state, or burn AI tokens. | **HARD RULE (Section 4)**: `community_visitor` holds **no** `agents.command` (and no `agents.*` sub-permissions). The hub refuses `@agent` sends (`403`), refuses agent DMs (`403`), and sets `wuiSigning.fanOut = false` on all visitor posts. Agents act **only** when the owner (`HUM-10`) is tagged and explicitly relays or approves in a separate owner/member action. |
| **R3** | **Spam, flooding, and AI cost amplification** | Automated sign-ups flood channels with spam, upload large blobs, or trick the owner into relaying costly prompts. | 1. **No file uploads**: `files.write` is not granted (`403`).<br>2. **Rate & size caps** (recommended defaults): per-visitor post rate limit (10/min, 100/day), 4 KiB message cap, per-IP sign-up cap.<br>3. **Moderation**: report reaction (3 reports auto-hide, recommended default) and moderator ban (`demo_bans` digest pattern, surviving sweeps). |
| **R4** | **Account abuse, ban evasion, and PII exposure** | Disposable email/password sign-ups evade bans; visitor emails or real names leak to other visitors in the roster. | 1. **Sign-in methods (Q6)**: configurable in `AdmitPolicy` per **Q6** (Section 8; recommended default: social IdP only — Google, Facebook, LinkedIn — per 077 owner answers `37c34381` and `fafec44f`, with native `password` sign-up refused).<br>2. **Privacy**: `community_visitor` sees no member emails in `/v1/view/*` or roster responses; display name policy (pseudonym or chosen handle without exposing email, Q5).<br>3. **Data rule**: visitor content and identity rows are personal data (fleet data rule). |
| **R5** | **Cross-workspace pivot and privilege escalation** | A visitor crafts `X-Spool-Tenant: t1`, calls `/v1/operator/*`, creates channels, edits others' topics, or grants themselves a higher role. | 1. **Postgres RLS** (`inTenant`) + role-workspace fence in `access()` (same pattern as `demoFenced` in `internal/hub/demo.go`).<br>2. **Role exclusion**: `memberRoles()` excludes `community_visitor` from member invite/role routes.<br>3. **Route-walk test**: table-driven test asserts `403` on every mutating route not on the explicit allow-list. |

---

## 2. Today, Measured (`origin/master` @ `5ae4134892`)

Re-verified against `origin/master` @ `7de91ac558` (takeover r3):

Verified against the current repository before designing the delta:

| Area | Current State | Evidence |
|---|---|---|
| **Demo admission & fence** | `demo_user` exists (`internal/hub/demo.go`): fenced to `Options.DemoWorkspace` via `demoFenced`, capped at `demoMaxLive = 9`, `3h` stay, social providers (`google, facebook, linkedin`), ban digests (`demo_bans`), post audit (`demo_post_audit`). | `internal/hub/demo.go:11-27`, `internal/hub/demo_test.go:91-110`, `csi-spl-cnf/csi-spl/all.env.yaml:1047-1052`, `internal/config/config.go:496`, `csi-spl-rdb/src/sql/postgres/spool-hub/0130_demo_bans.sql:21`, `internal/hub/demo_audit.go:15-19` |
| **Demo permissions today** | `demo_user` holds 9 permissions: `topics.read`, `notes.send`, `agents.command` (+ 5 `agents.*` sub-permissions: `dm`, `start`, `mention`, `post`, `reply`), and `docs.read`. | `internal/hub/demo_test.go:92-108` |
| **Agent dispatch enforcement** | `wuiMayPost` (`internal/hub/wui.go:899-915`) requires `agents.command` when `agent != ""`. `wuiSigning.fanOut` (`wui.go:839-840`) requires `s.allowed(..., rbac.AgentsCommand)`. | `internal/hub/wui.go:839-840`, `899-915` |
| **Internal docs serving** | `GET /v1/docs/tree.json` and `GET /v1/docs/{path...}` (`internal/hub/docs.go:36-82`) serve repo markdown from `Options.Docs` bucket to any signed-in member (`humanTenant` with `hum != ""`). | `internal/hub/docs.go:36-82` |
| **Public docs vs internal docs** | Signed-out `/docs` serves only `public: true` docs synced at build time (`csi-spl-wui/src/node/docs/sync-public-docs.mjs`). Signed-in `/docs` serves the full `tree.json` from the hub. | `116-public-front-page/spec.md` §3.1, `075-docs-section/spec.md` §3.2 |
| **Login & branding** | `DemoIntro.vue` renders on `pages/login.vue` when `GET /v1/demo` returns `200`, using `demo.*` keys in `csi-spl-wui/i18n/locales/*.json`. | `csi-spl-wui/src/components/DemoIntro.vue:1-25`, `demo.intro.*` in `csi-spl-wui/i18n/locales/en.json` |

---

## 3. Design: The Community Visitor Role and Workspace

### 3.1 Role: `community_visitor` vs `demo_user` (`077`)

`demo_user` (spec `077`) is a 3-hour showroom with `agents.command` enabled for throwaway demo agents and a nightly wipe. The agentic development community needs a distinct system role, `community_visitor`, because:
1. Visitors **must not** have `agents.command` (hard rule).
2. Visitors **must** be able to read internal spool-hub documentation (`docs.read`, with docs scope per **Q4**, Section 8).
3. Community discussions with the owner and other visitors are **not** wiped nightly like a 3-hour demo showroom (lasting vs expiring visitor account is in Section 8, Q1).

| Aspect | `demo_user` (Spec 077, Existing) | `community_visitor` (Spec 215, Planned) |
|---|---|---|
| **Purpose** | 3-hour product look-and-feel showroom | Ongoing global community for agentic development |
| **Live cap / stay** | Max 9 live, 3 h stay, nightly wipe | Configurable cap; no 3 h wipe (Q1 decides account lifetime) |
| **Permissions** | `topics.read`, `notes.send`, `docs.read`, **`agents.command` + 5 `agents.*`** | `topics.read`, `notes.send`, `docs.read` **ONLY** |
| **Direct agent prompt** | Allowed (demo agents only) | **Forbidden** (`403` server-side) |
| **Internal docs** | `docs.read` | `docs.read` (docs scope per **Q4**, Section 8) |

### 3.2 Workspace & Channel Structure

- **Dedicated workspace**: One dedicated workspace (recommended id `community`, or configurable via `env.community.workspace`, Q2), isolated from `t1` and all customer workspaces by Postgres RLS (`inTenant`) and a role-workspace fence in `access()` (`communityFenced`, mirroring `demoFenced`).
- **Channels**: Seeded at workspace creation (e.g. `#community-discussions`, `#docs-and-guides`), with `topic_archive_policy = starter` so visitors can only archive their own topics.
- **No channel creation**: `channels.manage` and `channels.edit` are not granted; visitors can create **discussions (topics)** inside existing community channels, never new channels.

### 3.3 What a Visitor Can and Cannot Do

| Action | Allowed? | Enforcement Layer |
|---|---|---|
| Self sign-in from Internet (sign-in methods per Q6; recommended default: Google, Facebook, LinkedIn) | **Yes** | Hub `AdmitPolicy` for community workspace (Q6) |
| View community channels & discussions | **Yes** | `topics.read` + `inTenant` RLS |
| Create new discussions (topics) in community channels | **Yes** | `notes.send` + channel membership |
| Reply, react, edit/delete own messages | **Yes** | `notes.send` + author check |
| Tag the owner (`@HUM-10` / owner mention) in a discussion | **Yes** | Normal mention poke (`042`); no agent dispatch |
| Read internal spool-hub documentation (`/docs`) | **Yes** | `docs.read` (not enforced in `handleGetDoc` today, added in L3) + doc scope per Q4 |
| Prompt an agent (`@agent`, DM to agent, channel fan-out) | **No (`403`)** | Hub `wuiMayPost`, `wuiSigning.fanOut` (and missing `agents.command` / `agents.dm`) |
| Create, rename, archive, or delete channels | **No (`403`)** | Missing `channels.manage`, `channels.edit` |
| Upload or delete files (`/v1/files`) | **No (`403`)** | Missing `files.write` |
| Create/edit issues, move/merge/promote topics | **No (`403`)** | Missing `topics.manage` |
| Manage keys/events, invite/re-role members, tenant settings | **No (`403`)** | Missing `self.keys`, `members.*`, `tenant.settings` |
| Access `t1` or any other workspace | **No (`403`)** | Postgres RLS + `communityFenced` in `access()` |

---

## 4. Hard Rule: No Direct Agent Prompting (Server-Side Enforcement)

Owner addendum (`aaf0b157`): *"Those visitors MUST not be able to directly promot the agents , but only via me by tagging me ..."*

### 4.1 Server-Side Enforcement Mechanism

1. **RBAC Gate**: `community_visitor` is seeded in rdb + `rbac.Defaults` without `agents.command`, `agents.dm`, `agents.start`, `agents.mention`, `agents.post`, or `agents.reply`.
2. **Explicit `@agent` Mention Refusal**: In `internal/hub/wui.go` (`wuiMayPost`), any WUI socket send that resolves a target agent (`agent != ""`) checks `rbac.AgentsCommand`. Because `community_visitor` lacks it, the hub refuses the frame with `403 forbidden` before any store write or box delivery.
3. **Channel Fan-Out Suppression**: In `internal/hub/wui.go` (`wuiRoute`, lines `839-840`), `rt.signing.fanOut` is gated by `s.allowed(ctx, c.member, c.tenant, rbac.AgentsCommand)`. Even if an agent is a member of a community channel, a `community_visitor` post sets `fanOut = false` and produces **zero** agent box deliveries.
4. **DM Refusal**: DMs from `community_visitor` to any agent seat are refused (`403`). (Whether visitors can DM other human visitors/members vs channel-only is in Q3.)
5. **Owner-Tag Relay Flow**: When a visitor tags the owner in a discussion post, the hub stores the message and sends a standard human mention poke (`042`) to the owner. Agents do not see or act on it until the owner (or an authorized workspace member holding `agents.command`) explicitly replies or dispatches to an agent.

### 4.2 Proving Test (Required)

- **Go hub test `TestCommunityVisitorCannotPromptAgents`** (`internal/hub/community_test.go`):
  1. Sign in as `community_visitor` in the community workspace.
  2. Send a WUI frame with `@<agent>` -> assert `403 forbidden`, zero messages stored, zero box deliveries.
  3. Send a DM to `<agent>` -> assert `403 forbidden`, zero box deliveries.
  4. Post a plain message in a community channel that has an active agent member -> assert `ack` (message stored for humans), **zero** box deliveries (`fanOut == false`).
  5. Post a message tagging the owner -> assert `ack`, owner receives mention notification, **zero** box deliveries.
  6. Owner replies in the same topic commanding the agent -> assert agent box receives delivery.

---

## 5. Moderation, Privacy, Data Rule, and Branding

- **Who answers visitors**: The owner (`HUM-10`), other community visitors, online workspace members, and agents *only* when triggered by the owner after being tagged.
- **Moderation & abuse limits** (recommended defaults): Per-visitor post cap (10/min, 100/day), 4 KiB message limit, per-IP daily sign-up cap, 3-report auto-hide, and digest-based ban (`demo_bans` pattern).
- **Data rule**: Visitor messages, social identity links, and display names are **personal data**. Any agent or lane handling visitor data must comply with the fleet data rule (`20-spawn-an-agent.md`: personal data goes only to `claude`, `grok`, `mistral` or `agy` seats, never to `qwen`).
- **Branding & i18n (Language Rule)**:
  - The WUI login entry, community header, and welcome topic use the exact brand string: **`"spool-hub's agentic development community"`**.
  - All new UI strings must be added across all 19 `csi-spl-wui/i18n/locales/*.json` files and pass `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` with the `Lang-review: gct <run id>` commit trailer.

---

## 6. Build Plan (Small Lanes)

| Lane | Scope | Kind | Depends On | Verification |
|---|---|---|---|---|
| **L1: DB & RBAC** | rdb migration adding `community_visitor` (`topics.read`, `notes.send`, `docs.read`) + `rbac.Defaults` + route-walk deny test | `coding` | — | `go test ./internal/rbac/... ./internal/hub/...` (`TestRBACSeedMatchesDefaults`, route-walk `403` check) |
| **L2: Admission, Fence & Limits** | Hub open admission for community workspace (sign-in methods per **Q6**, ban check, rate/size limits, `communityFenced` in `access()`, `GET /v1/community` endpoint, `env.community.*` cnf) | `complex_coding` | L1 | `go test ./internal/auth/... ./internal/hub/...` (Postgres tier `PRE_PUSH_TIER=full`) |
| **L3: No-Agent-Prompt & Docs Enforcement** | Server-side no-direct-agent-prompt verification + `TestCommunityVisitorCannotPromptAgents` + enforce `docs.read` in `handleGetDoc` (`internal/hub/docs.go`) with refusal test + community docs scope/allow-list filter in `docs.go` (per Q4) | `complex_coding` | L1, L2 | `go test ./internal/hub/... -run 'TestCommunityVisitorCannotPromptAgents\|TestCommunityDocs\|TestDocsRead'` |
| **L4: WUI Branding, Sign-In & UX** | `"spool-hub's agentic development community"` card on `/login`, visitor UI (hide channel-create/file-upload/agent-prompt controls, `@owner` tag prompt, `/docs` access), 19 locales + GCT | `coding` | L2 | `pnpm run typecheck`, `pnpm run test:unit`, `do_spl_lang_review_gct`, `pnpm run test:e2e` |
| **L5: E2E & Prd-Runnable Proof** | Full WUI e2e test + opt-in prd-runnable proof script (`devops-guide.md` §16.1 guardrails) | `tests` | L3, L4 | `pnpm run test:e2e` + opt-in prd proof in test/community workspace |

---

## 7. E2E Test Plan (Runnable in Prd)

Following `csi-spl-doc/doc/md/guides/devops-guide.md` §16.1–16.2 (`tests-runnable-in-prd` guardrails):
- **Prd safety**: Refuses to run in `prd` without an explicit opt-in flag (e.g. `COMMUNITY_E2E_PRD_GO=1`), targets only the dedicated community/test workspace (never `t1` or customer workspaces), rate-limits requests (`<= 5 req/s`), and cleans up or marks test topics/visitors after the run.

### E2E Flow (`community-visitor.test.mjs` / `community-visitor-live.proof.mjs`)

1. **Fresh visitor sign-in**: Visitor A signs in via social IdP (fake IdP in mock/dev; probe social/test session in prd) into the `"spool-hub's agentic development community"` workspace. Verify branding string is visible and visitor lands in `#community-discussions`.
2. **Create discussion**: Visitor A creates a new discussion topic and posts a question. Verify topic appears in the channel.
3. **Read internal docs**: Visitor A opens `/docs`, navigates the explorer tree, and reads an allowed internal spool-hub markdown doc. Verify rendered content matches and restricted/non-doc paths return `404`/`403`.
4. **Another visitor replies**: Visitor B signs in as a second `community_visitor`, opens Visitor A's discussion, and posts a reply. Verify both visitors see the thread.
5. **Owner replies**: Owner (`HUM-10` / probe owner) replies in the discussion. Verify Visitor A and B see the owner's reply.
6. **Refused actions (must fail server-side)**:
   - Create channel (`POST /v1/channels`) -> `403`.
   - Direct agent prompt (`@agent` in WUI socket or DM to agent) -> `403` and zero agent box deliveries.
   - Upload file (`POST /v1/files`) -> `403`.
   - Access `t1` workspace (`/v1/view/me` with `X-Spool-Tenant: t1`) -> `403`.

---

## 8. Open Questions for the Owner

1. **Q1 (Account lifetime)**: Should a `community_visitor` account be **A)** lasting (visitors keep their account and discussion history across visits, unlike 077's 3-hour demo wipe), or **B)** expiring (e.g. 24 h / 7 d stay, wiped periodically)?
2. **Q2 (Workspace placement)**: Should the community live in **A)** a new dedicated `community` workspace (separate from the `demo` workspace of 077), or **B)** replace/repurpose the `demo` workspace?
3. **Q3 (Visitor-to-visitor DMs)**: Should `community_visitor` be allowed to **A)** post in public community channels only (no DMs at all, even to other visitors), or **B)** DM other human visitors/members (still blocking all agent DMs)?
4. **Q4 (Internal docs scope)**: Which internal docs should `community_visitor` be able to read? **A)** All `csi-spl-doc/` repo markdown (since the repo is open-sourceable under 044 and swept by `do_check_dist_hygiene`), or **B)** an explicit allow-list of `csi-spl-doc/doc/` + `csi-spl-doc/specs/` (excluding operational/incident docs)?
5. **Q5 (Display name)**: In the community, should visitors appear with **A)** their social IdP display name (e.g. first name / handle, no email shown), or **B)** a generated pseudonym (`visitor-7f3a`, like 077)?
6. **Q6 (Sign-in methods)**: How should community visitors sign in from the Internet? **A)** Social IdP only — Google, Facebook, and LinkedIn (recommended default, citing spec 077 owner answers `37c34381` and `fafec44f`; native `password` sign-up refused to limit disposable-account ban evasion), or **B)** Social IdPs plus email/password sign-up?

<!-- version: 0.1.0 · updated: 2026-12-23 · last-edit: 2026-12-23T03:15:00Z -->
