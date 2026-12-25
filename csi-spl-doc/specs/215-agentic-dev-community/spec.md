# Spec 215: spool-hub's agentic development community (a public visitor role)

**Status**: Draft · **Epic**: `SPL-61` · **Issue**: `SPL-9036` · **Discussion**: csitea `#spool-hub-biz` `438266c1-907d-4b83-9e90-2075ea9ad3e4`
**Builds on**: [077 demo users](../077-demo-users/spec.md), [025 tenant RBAC](../025-spool-tenant-rbac/spec.md), [010 social auth](../010-spool-social-auth/spec.md), [019 LinkedIn auth](../019-spool-auth-linkedin/spec.md), [074 operator workspace](../074-operator-workspace/spec.md), [075 docs section](../075-docs-section/spec.md), [116 public front page](../116-public-front-page/spec.md).

Docs only (`../README.md` section 2, rule 4): this spec builds nothing; every FR is **Planned**. It is a rewrite (three review FAILs on the text of `05dca782`): every choice the owner has not made is a question in section 1, and the rest of the text says only "depends on Q<n>" where it hangs on one.

## 0. The owner's words (HUM-10, csitea `438266c1`, 2026-12-22, verbatim)

- `ddfbbe4f` (13:14:56Z): *"create spool-hub global community for persons insterested in agenting development"*
- `34eb4307` (13:16:24Z): *"EVERYONE from the internet should be able to login to the spool-hub repo as a visitor - meansing - thsat he / she should be able to create discussions ( but no channels ) , review the documentation and be able to discuss with me or other visitors and persons online on how-to improve their own agenting development"*
- `62f0565e` (13:16:43Z): *"we MUST ensure that this feature works e2e smoothly"*
- `635d3bc3` (13:17:02Z): *"and brand it as the "spool-hub's agentic development community""*
- `aaf0b157` (13:48:52Z): *"And the visitors should be able to check the internal documentation of the spool-hub . Outline first the security risks . Those visitors MUST not be able to directly promot the agents , but only via me by tagging me ..."*

## 1. Open questions for the owner (the only place a choice is made)

1. **Q1 (Account lifetime)**: Should a `community_visitor` account be **A)** lasting (visitors keep their account and discussion history across visits, unlike 077's 3-hour demo wipe), or **B)** expiring (e.g. 24 h / 7 d stay, wiped periodically)?
2. **Q2 (Workspace placement)**: Should the community live in **A)** a new dedicated `community` workspace (separate from the `demo` workspace of 077), or **B)** replace/repurpose the `demo` workspace?
3. **Q3 (Visitor-to-visitor DMs)**: Should `community_visitor` be allowed to **A)** post in public community channels only (no DMs at all, even to other visitors), or **B)** DM other human visitors/members (still blocking all agent DMs)?
4. **Q4 (Internal docs scope)**: Which internal docs should `community_visitor` be able to read? **A)** All `csi-spl-doc/` repo markdown (since the repo is open-sourceable under 044 and swept by `do_check_dist_hygiene`), or **B)** an explicit allow-list of `csi-spl-doc/doc/` + `csi-spl-doc/specs/` (excluding operational/incident docs)?
5. **Q5 (Display name)**: In the community, should visitors appear with **A)** their social IdP display name (e.g. first name / handle, no email shown), or **B)** a generated pseudonym (`visitor-7f3a`, like 077)?
6. **Q6 (Sign-in methods)**: How should community visitors sign in from the Internet? **A)** Social IdP only — Google, Facebook, and LinkedIn (as spec 077's owner answers `37c34381` and `fafec44f` chose for the demo; native `password` sign-up refused), or **B)** Social IdPs plus email/password sign-up?

Q1 to Q5 are word for word the old text; Q6 drops the old "recommended default" (a choice this spec does not make).

## 2. Today, measured

All citations verified at `origin/master` `055fa3fd5a`.

| area | today | evidence |
|---|---|---|
| demo role | `demo_user` (077) is fenced to `Options.DemoWorkspace` by `demoFenced`, read in `access()`; at most `demoMaxLive = 9`, a `3h` stay | `internal/hub/demo.go` (`demoMaxLive`, `demoFenced`), `internal/hub/rbac.go` (`access`), `TestDemoOnlyInDemoWorkspace` |
| demo permissions | exactly `topics.read`, `notes.send`, `agents.command`, `docs.read` plus the five `agents.*` ids that ride with `agents.command`: 9 | `TestDemoOnlyInDemoWorkspace` (`len(got) != 9`) |
| demo not grantable | `rbac.Exclusive` (demo_user, channel_guest); `memberRoles` drops both from member routes | `internal/rbac/rbac.go`, `internal/hub/demo.go` |
| demo admission | cnf `env.demo`: `enabled: false`, `workspace: demo`, `providers: [google, facebook, linkedin]`, `max_live: 9` | `csi-spl-cnf/csi-spl/all.env.yaml` (`demo:` block) |
| demo wipe | `do_spl_demo_wipe` empties the demo workspace every night (`46_demo-wipe.yml`); guard 2 aborts if a member's role is outside `demo_user` / `admin` / `biz_owner` / `developer` | `csi-spl-orc/src/bash/run/spl-demo-wipe.func.sh` header |
| demo bans, audit | ban list by sha256 digest (rdb `0130_demo_bans.sql`); every demo post audited (rdb `0131_demo_post_audit.sql`, `internal/hub/demo_audit.go`); the ban needs `members.invite` | rdb files, `internal/hub/demo_moderation.go` (`moderatePerm`) |
| agent prompt gate | `wuiMayPost` asks `agents.command` when the send names an agent, else `notes.send`; channel fan-out (`wuiSigning.fanOut`) needs `agents.command` too | `internal/hub/wui.go` (`wuiMayPost`, `rt.signing = wuiSigning{fanOut: ...}`) |
| internal docs | `GET /v1/docs/{path...}` (index `tree.json`) serves the docs bucket to any signed-in human (`hum != ""`); it does **not** check `docs.read`; `ValidDocsPath`, `CSP: sandbox; default-src 'none'` | `internal/hub/docs.go` (`handleGetDoc`) |
| public docs | signed out, `/docs` shows only `public: true` docs synced at build time | `csi-spl-wui/src/node/docs/sync-public-docs.mjs`, spec 116 |
| login card | `DemoIntro.vue` renders on `/login` while `GET /v1/demo` answers 200 (`demo.intro.*` keys) | `csi-spl-wui/src/pages/login.vue`, `csi-spl-wui/src/components/DemoIntro.vue` |
| locales | 19 files | `ls csi-spl-wui/i18n/locales/*.json \| wc -l` -> 19 |

Not checked here: whether a desk seat reads posts of a workspace it is a member of without a WUI send; L3 measures it (FR-05).

## 3. Security risks and their server-side controls

The owner asked for these first (`aaf0b157`). Every control is in the hub; hiding a button in the WUI is never the control (025 FR-008).

| # | risk | control (all Planned) |
|---|---|---|
| R1 | internal docs leak hosts, topology or other workspaces' data | the docs route checks `docs.read` (FR-04); the paths served depend on Q4; repo docs only, never a workspace's own docs; `do_check_dist_hygiene` already sweeps `csi-spl-doc/` on every push |
| R2 | a visitor prompts an agent directly, or hides an order in a post | no `agents.*` permission (FR-01); `wuiMayPost` and `fanOut` refuse (FR-03); no desk acts on a visitor post (FR-05); a post the owner relays is data, never an order |
| R3 | spam, floods, AI cost through tags | no `files.write`; per-visitor post rate, message size and sign-up caps as cnf values (FR-07), their numbers named in L2's READY for the owner; ban by digest (the `demo_bans` pattern) |
| R4 | ban evasion, personal data exposure | sign-in methods depend on Q6; no visitor sees another's email in either Q5 option; visitor posts and identities are personal data (FR-08) |
| R5 | cross-workspace pivot, privilege escalation | a fence like `demoFenced` in `access()` (FR-02); `community_visitor` is `rbac.Exclusive` and left out by `memberRoles`; a route-walk test like `TestDemoRouteWalk` (FR-09) |

## 4. The design

### 4.1 A new role, `community_visitor`

`demo_user` holds `agents.command` (section 2) and `aaf0b157` forbids a visitor to prompt an agent, so the community gets its own role. **FR-01**: rdb + `rbac.Defaults` seed `community_visitor` with `topics.read`, `notes.send`, `docs.read`, and no `agents.*`, `files.write`, `channels.*`, `topics.manage`, `members.*`, `self.keys` or `tenant.settings`; whether it holds a permission to DM humans depends on Q3.

### 4.2 Where it lives

**FR-02**: one workspace, fenced: a `community_visitor` outside it is no membership (as `demoFenced`). Which workspace depends on Q2:
- Q2-A: a new workspace, its id in a new cnf block `env.community` (L2); L2 seeds its channels.
- Q2-B: the workspace `env.demo.workspace` names. While the demo wipe runs there, its guard 2 aborts on a `community_visitor` member; whether the wipe keeps running and what it does to community posts depends on Q1.

How long an account and its posts stay depends on Q1. How a visitor's name is shown depends on Q5. How a visitor signs in depends on Q6.

### 4.3 What a visitor can and cannot do

| action | | enforced by |
|---|---|---|
| sign in from the Internet | yes, methods depend on Q6 | hub admission for the community workspace (L2) |
| read the community's channels and discussions | yes | `topics.read`, RLS (`inTenant`) |
| create a discussion (topic) in an existing channel, reply, react, edit own post | yes | `notes.send`, author check |
| tag the owner | yes | the normal human mention; no agent dispatch |
| read internal docs | yes, scope depends on Q4 | `docs.read` in `handleGetDoc` (FR-04) |
| DM a human | depends on Q3 | FR-01 permission set |
| prompt an agent (`@agent`, DM to an agent, channel fan-out) | no: 403, or no delivery | FR-03, FR-05 |
| create, rename or archive a channel; upload a file; edit an issue; manage members, keys, settings | no, 403 | missing permissions (FR-01) |
| reach `t1` or any other workspace | no, 403 | FR-02 fence, RLS |

### 4.4 Agents only through the owner

**FR-03**: a WUI send naming an agent from a `community_visitor` is refused 403 by `wuiMayPost` before any store write; a visitor's channel post sets `fanOut = false`; zero box deliveries. **FR-05**: L3 measures whether any desk or agent seat reads community posts by another path, and where one does, it skips posts whose author is a `community_visitor`. An agent acts only on a post by the owner or a member holding `agents.command`.

### 4.5 Docs, branding, data

**FR-04**: `handleGetDoc` (the `tree.json` index included) checks `docs.read`; for a `community_visitor` the served paths depend on Q4: Q4-A every `csi-spl-doc/` markdown path the bucket holds; Q4-B only the allow-listed paths Q4-B names, every other path 404. **FR-06**: the login card, the community header and the welcome topic carry the brand string **"spool-hub's agentic development community"**; every new string is a key in all 19 locale files and passes `cd csi-spl-orc && ENV=dev ./run -a do_spl_lang_review_gct` (`Lang-review: gct <run id>` line). **FR-07**: the rate, size and sign-up caps of R3 are cnf keys. **FR-08**: visitor data is personal data under the fleet data rule. **FR-09**: a route-walk test asserts 403 for a `community_visitor` on every mutating route outside its allow-list.

## 5. Build lanes

| lane | scope | kind | after | proof |
|---|---|---|---|---|
| L1 | rdb migration + `rbac.Defaults` for `community_visitor` (FR-01), `rbac.Exclusive`, route-walk test (FR-09) | complex_coding | Q3 | `go test ./internal/rbac/... ./internal/hub/...`, `PRE_PUSH_TIER=full` |
| L2 | workspace, fence, admission, caps, cnf (FR-02, FR-07) | complex_coding | L1, Q1, Q2, Q5, Q6 | hub tests on Postgres, `do_tpl_gen` + `git diff --exit-code` |
| L3 | agent refusal and desk filter (FR-03, FR-05), `docs.read` + scope (FR-04) | complex_coding | L1, Q4 | `TestCommunityVisitorCannotPromptAgents`, a docs refusal test |
| L4 | WUI: login card, header, visitor controls, 19 locales + GCT (FR-06) | simple_coding | L2, Q5, Q6 | `pnpm run typecheck`, `pnpm run test:unit`, `pnpm run test:e2e` |
| L5 | e2e test and the prd-runnable proof (section 6) | tests | L3, L4 | section 6 |

## 6. E2E test plan, runnable in prd

Prd guards (`csi-spl-doc/doc/md/guides/devops-guide.md` section 16.1): refuses prd without an explicit opt-in variable; on prd it writes only in a test workspace of `spl_test_workspaces` (`e2e` or `e2e-*`), never `t1`, a customer's or the live community workspace, so L5 makes such a test workspace a community workspace; at most 5 requests a second; removes or marks its test topics and visitors afterwards.

1. **Fresh visitor A signs in** by the method under Q6: Q6-A a social IdP (the fake IdP in mock and dev); Q6-B also once by email and password. A sees the brand string and lands in a community channel.
2. **A creates a discussion** in an existing channel and posts a question; it is listed.
3. **A reads docs**: Q4-A any `csi-spl-doc/` path renders; Q4-B an allow-listed path renders and a path outside the list answers 404.
4. **Visitor B signs in and replies**; A and B both see the thread; each sees the other's name as Q5 says (Q5-A the IdP display name; Q5-B a pseudonym), and no email.
5. **The owner replies**; A and B see it.
6. **A tags the owner**: the owner gets the mention; zero agent box deliveries. The owner then commands an agent in that topic: one delivery.
7. **Refused**: create a channel 403; `@agent` send 403 with zero deliveries; a DM to an agent 403; a file upload 403; `X-Spool-Tenant: t1` 403. A DM from A to B: Q3-A 403, Q3-B delivered.
8. **Lifetime, after Q1**: Q1-A A signs in again on a later day and the step-2 discussion is there; Q1-B after the stay Q1 sets, A's membership and posts are gone.

<!-- version: 0.2.0 · updated: 2026-12-25 · last-edit: 2026-12-25T01:50:00Z -->
