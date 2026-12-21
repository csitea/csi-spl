# 121 Sales channel: tasks

Authority for what is built. `spec.md` (v1.2, `4af38a02e`) holds the
behaviour; this file splits its phases 1-3 (section 3) into ordered,
disjoint build lanes, and reserves phases 2b, 4 and 5 as HOLD slots. Each
task names its layer, what it waits on, the files it owns, its tests and the
agent kind. Status vocabulary: `../README.md` item 3 (`[x]` Implemented,
`[~]` Partial / in progress in a live lane, `[ ]` Planned).

Version **v1.1** (2026-11-21, SPL-6124): phases 4 and 5 edited as
[spec 181](../181-buy-private-workspace-vm/spec.md) v0.3 section 2 says
(row B10; `spec.md` v1.5): the workspace sale is built by spec 181's rows
B1 to B3, with no `metered` plan, no token buffer and no fixed-cost slice
(Q-8 A, Q-10 A).

v1.0 (2026-10-10, lane c-757, for the dispatch holder c-002,
task dispatch-e001c851).

**Path prefixes:**

- `GO/` is `csi-spl-api/src/go/spool-hub-api/internal/`.
- `RDB/` is `csi-spl-rdb/src/sql/postgres/spool-hub/`.
- `WUI/` is `csi-spl-wui/src/`.
- `RUN/` is `csi-spl-orc/src/bash/run/`, `OT/` is `csi-spl-orc/src/bash/tests/`.

**Rules for every lane:**

- A migration takes the next free prefix AT PUSH TIME
  (`ls csi-spl-rdb/src/sql/postgres/spool-hub/ | tail -1`), never a number
  written here: `0166` is spec 123's, and spec 119 lane A may take the next
  one too. Old migrations are read, never edited.
- DDL lands and is applied on dev AND prd (`do_spl_db_bootstrap`, the
  owner's go per CLAUDE.md) before any code lane that reads it pushes.
- Store, hub and auth tests run on postgres: `PRE_PUSH_TIER=full ./run -a do_check_pre_push`.
- No literal host: the hub host comes from cnf `BASE_DOMAIN`.
- Agent kind: claude for auth, RLS, store, payments, keys and anything a
  visitor's request reaches; mistral or grok only for low-risk doc/UI.
- Everything ships behind cnf `env.hub.embed.enabled` (off) until T207.

## Owner changes after v1.2, not yet in spec.md

The v1.3 editor lane folds these into `spec.md`; this file only marks them.

- **Q-N1 changed** (msg e8a817b3, relayed by c-001, msg 8f734e00): the EUR 5
  ceiling for unpaid visitors is now **EUR 5 per visitor chat session**, not
  EUR 5 per day per embed. The last row of the `spec.md` section 6 table
  (and the matching lines of 1.4, 4.3 and 12.4) change with it. **N1b**, an
  embed-wide daily ceiling (recommended EUR 50), is still asked: the cap
  lane T305 is HOLD on N1b.
- **Live feed** (msg 9b62e197): a new phase 2b slot, HOLD on F1/F2 (T2B1).
- **Trained standby agent** (msg 78d59612): the sales agent's knowledge
  ingest is HOLD on G1/G2 (T307).

## Order

T101 (the DDL) lands and is applied on dev and prd before any phase 1 code.
T103 (cnf) needs nothing and may run at once. Then T102 -> T104; after T104,
T105, T106, T106b, T201..T206 are disjoint lanes and run in parallel within
their waits. T207 turns the flag on (dev, then prd with the owner's go).
T208, the csi-web side, is the LAST lane of phase 2.

Phase 3: T301 (its own DDL) may land any time after T101, applied dev and
prd before T302..T304. T306 (the sales agent) needs T104 and T304.

## Lane table

| id | title | phase | waits on | state | agent |
|---|---|---|---|---|---|
| T000 | this file | - | - | done | claude |
| **T101** | **lane A: DDL `embed_visitors`, `embed_customers`, channel-scope RLS + negative tests** | 1 | - | build | claude |
| T102 | store: `inChannel`, visitor and embed rows | 1 | T101 applied dev+prd | done | claude |
| T103 | cnf `env.hub.embed.*` + config reader | 1 | - | done (7b1e4f47e) | claude |
| T104 | hub: visitor token, `channel_guest` role, read/post/erase in its channel | 1 | T102, T103 | done | claude |
| T106 | hub: `#sales` triage line, retention, lead mark, block, export exclusion | 1 | T104 | done (86aee14e5) | claude |
| T106b | WUI: "Visitors" rail group, lead / block buttons | 1 | T106 | build | mistral or grok |
| T105 | hub: abuse limits, proof-of-work gate, bans, token sweep | 2 | T104 | done (8cf8e62da) | claude |
| T201 | hub serves `/embed/*` with per-customer `frame-ancestors` | 2 | T102, T103 | done (2c5f2fa3b, 6532abba2) | claude |
| T202 | loader.js + iframe chat page | 2 | T201, T104 | build | claude |
| T203 | hub: embed admin API (origins, per-embed JWT key) | 2 | T102 | done (4d81f4b88, 40af1ecdb) | claude |
| T204 | WUI: embed admin page | 2 | T203 | done (3cafe1a95, 9ccfe5178) | mistral or grok |
| T205 | hub: signed-in customer JWT -> one `channel_guest` | 2 | T104, T203 | done (4e97071bb, cbd4f4a35) | claude |
| T206 | hub: e-mail one-time relink to a new device | 2 | T104 | done | claude |
| T207 | cnf flip `env.hub.embed.enabled` dev, then prd | 2 | T104..T206 | build | claude |
| T208 | csi-web: script tag + CSP, deploy dev then prd | 2 (last) | T207 on each env | build | claude |
| T2B1 | live feed on csitea.net | 2b | owner F1/F2 | HOLD | - |
| T301 | DDL: `usage_events`, `model_prices`, `token_budgets` | 3 | T101 landed | build | claude |
| T302 | metering: `turn_id`, usage report, `unmetered` alert | 3 | T301 applied dev+prd | done (e3d3ec2a5) | claude |
| T303 | `model_prices` fill action from cnf | 3 | T301 applied dev+prd | build | claude |
| T304 | token budgets: refuse before dispatch, 429, 80 % notice | 3 | T302, T303 | done (cb9422cdf; live 80 % notice proof: T306) | claude |
| T305 | unpaid spend cap: EUR 5 per visitor session + embed-wide daily ceiling | 3 | owner N1b; T304, T105 | HOLD | claude |
| T306 | the sales agent: scoped context, small model, handover | 3 | T104, T304 | build | claude |
| T307 | sales agent knowledge ingest (website + Drive), standby mode | 3 | owner G1/G2; T306 | HOLD | - |
| T4xx | workspace sale: moved to spec 181 B1..B3 | 4 | spec 181 | superseded | - |
| T5xx | fixed-cost slice: dropped (spec 181 Q-8 A) | 5 | - | superseded | - |

## Tasks

### Phase 1: visitor channel (spec 3.1, 4)

- [x] T000 **doc** (c-757): this file.
- [x] T101 **lane A, rdb** (claude; needs nothing). Landed: commit `0917c4e67`. One new migration
  (`spec.md` 4.1, 4.2, 5):
  - `embed_visitors` (tenant_id, embed_id, visitor_id uuid, token_hash,
    channel_id, ip_hash, email NULL, created_at, last_seen_at, expires_at),
    tenant RLS in the 0014/0021 shape with the NULLIF guard;
  - `embed_customers` (tenant_id, embed_id, allowed_origins, the per-embed
    JWT key's PUBLIC part or hash only, enabled), tenant RLS;
  - the `channel_guest` HUM kind and system role (as `demo_user`);
  - the restrictive `app.channel_scope` policy, `USING` and `WITH CHECK`,
    on every table a channel reader reaches, listed by name in the
    migration header (`messages`, `channels`, `channel_humans`, reactions,
    revisions, files, the search signature index).

  Files: `RDB/<next free at push>_embed_channel_scope.sql` (*new*);
  `GO/store/channel_scope_rls_test.go` (*new*). The negative tests set the
  GUC directly as the runtime role `spool_hub_rt`: a scoped session reads
  and writes no other channel, no DM (`channel IS NULL`), no lobby, tasks
  or alerts; an unscoped staff session is unchanged; the catalogue gate
  (`rls_failclosed_test.go`) sees both new tables. Done: green on postgres
  (`PRE_PUSH_TIER=full`), applied on dev and prd.
- [x] T102 **store** (claude; needs T101 applied dev+prd).
  `store.inChannel(tenant, channel)` beside `inTenant` and `asOperator`;
  visitor mint (HUM + membership + channel + `channel_humans` in one
  transaction), lookup by token hash, slide / expire; `embed_customers`
  reads. Files: `GO/store/rls.go`; `GO/store/embed_visitors.go` +
  `_test.go` (*new*); `GO/store/embed_customers.go` + `_test.go` (*new*).
  Done: a visitor request path cannot reach `inTenant` (test).
  Built: `inChannel` refuses "", a default or reserved channel
  (`ErrNoChannel`); `MintEmbedVisitor`, `SlideEmbedVisitor`,
  `ExpireEmbedVisitor` run under it; `EmbedCustomer` and
  `EmbedVisitorByToken` are reviewed operator reads (the URL's embed id,
  the token's hash), `EmbedCustomers` the staff list. Gate:
  `TestEmbedVisitorPathNeverInTenant` walks the store's call graph from
  `embedVisitorPath`. Open for T104: the visitor's `tenant_memberships` row
  is a member row like any other, so member lists must leave out
  `channel_guest`.
- [x] T103 **cnf** (claude; needs nothing). `env.hub.embed.*`: `enabled:
  false`, every limit of `spec.md` section 6 except the spend cap (T305),
  token lifetime 30 d sliding / 180 d cap. Files: the `env.hub.embed` block
  of `csi-spl-cnf/csi-spl/all.env.yaml`; the rendered `dev` / `prd` env
  files; `GO/config/config.go` + `config_test.go`. Done: `ENV=<env> ./run
  -a do_tpl_gen` + `git diff --exit-code` on both envs.
- [x] T104 **hub visitor API** (claude; needs T102, T103). `POST
  /v1/embed/<embed-id>/visitor`; the bearer token path for a
  `channel_guest` (never a cookie); the `ChannelGuest` system role, kept
  out of `rbac.RoleIDs`; read, post (4 KB text, no file) and delete-own-
  channel (erasure) in its one channel, every call under `inChannel`; 404
  while the flag is off. Files: `GO/hub/embed_visitor.go` + `_test.go`
  (*new*); `GO/rbac/rbac.go` + `rbac_test.go`; `GO/auth/embed_bearer.go` +
  `_test.go` (*new*; the existing auth files are not edited). Done: a
  visitor sees no channel list, people list, docs or search outside its
  channel (one test each); a staff session is unchanged.
  Built (c-914): `POST|DELETE /v1/embed/{embed_id}/visitor` (mint 201,
  erasure 204), `GET|POST /v1/embed/{embed_id}/messages` (newest lines, no
  sender id; one text line, 413 over `message_max_bytes`, no file or channel
  field). `auth.NewEmbedToken` / `auth.EmbedBearer` read the token from
  `Authorization` only. `hub.Options.EmbedEnabled` (+ `EmbedTokenLife`,
  `EmbedMessageMaxBytes`) from cnf; off, every route answers as an unknown
  path. Store: `GO/store/embed_visitor_messages.go` (`EmbedVisitors`:
  read, post, erase, all under `inChannel`, in `embedVisitorPath`). The
  `rbac` role was T102's, unchanged here. Member lists leave out
  `channel_guest`: `ListMembers`, `Memberships`, `TenantAvatars`, the seat
  cap count (`humans_postgres.go`), `TenantHumans` (`search_postgres.go`)
  and `CountMembers` (`seats_postgres.go`). Tests:
  `GO/hub/embed_visitor_test.go`, `GO/store/embed_visitor_messages_test.go`,
  `GO/auth/embed_bearer_test.go`. Left for T105: the visitor's `ip_hash`
  (minted NULL), the limits and the challenge.
- [x] T106 **hub staff side** (claude; needs T104). One `#sales` triage
  line (a link, never the text) on a new visitor channel and on a first
  post after 24 h quiet; retention sweep (30 days after the last message,
  unless marked a lead); lead mark; owner block (token revoked, channel
  kept); the spec 091 public export excludes `channel_guest` channels, with
  a test. Files: `GO/hub/embed_staff.go` + `_test.go` (*new*);
  `GO/hub/embed_retention.go` + `_test.go` (*new*); the 091 export filter
  (look under `RUN/spl-public-*`; the lane names the file it changed in its
  report). Done: tests green; the export test plants a visitor message and
  finds it absent.
  Built (c-779, 86aee14e5): `GET /v1/tenant/embed-visitors` (no token, e-mail
  or ip_hash), `PUT .../{channel}/lead`, `POST .../{channel}/block` (token
  ends now, channel kept); biz_owner or admin, 404 as an unknown path while
  the flag is off. The triage line is an unsigned box-wui note of the
  visitor's HUM in `#sales` (made on first use, private, staff seated); a new
  visitor channel seats the staff too, so the link opens. Retention runs in
  `RunSweeper`, flag on or off. rdb `0172_embed_staff.sql`: `lead_at`,
  `blocked_at`, and the export filter: three RESTRICTIVE policies TO
  `spool_public_export` (channels, messages, tenant_memberships). The 091
  export action (T006) is not built yet, so the filter is fence 2's (rdb),
  not a `RUN/spl-public-*` file. Files: `GO/hub/embed_staff.go`,
  `GO/hub/embed_retention.go`, `GO/store/embed_staff.go` + tests;
  `TestPublicExportExcludesVisitorChannels` in `GO/store/embed_staff_test.go`.
  For T106b: the list's `lead`, `blocked`, `live`, `last_at` fields.
- [ ] T106b **WUI staff side** (mistral or grok; needs T106 on dev). The
  "Visitors" rail group for biz_owner and admin, the lead and block buttons
  in the channel header. Files: `WUI/components/ChannelSidebar.vue`; one new
  `WUI/components/VisitorChannelActions.vue`; its unit test; the i18n keys
  (multilingual text gets the agy review last, the language rule). Done:
  `pnpm run typecheck`, the unit test, `test:e2e` on the generated bundle;
  the initial-JS budget holds (`perf-budget.py`).

### Phase 2: embed (spec 3.2, 5, 6)

- [x] T105 **hub abuse** (claude; needs T104). The `spec.md` section 6
  limits as `quota_counts` kinds `embed_visitor`, `embed_post`,
  `embed_turn` (refuse before writing); client IP as 017 FR-SEC-006; the
  self-hosted proof-of-work + honeypot on the FIRST post; repeat offenders
  (3 hits / 24 h: challenge every post; 5: 24 h ip_hash ban); bans via
  `demo_bans`; the token expiry sweep (`SweepDemo` pattern). NOT here: the
  spend cap (T305). Files: `GO/hub/embed_abuse.go` + `_test.go` (*new*);
  `GO/hub/embed_pow.go` + `_test.go` (*new*); `GO/hub/embed_sweep.go` +
  `_test.go` (*new*). Done: each 429 / 413 / 503 has a test that also
  proves nothing was written.
  Built (c-778, 8cf8e62da): `embedAdmit` (mint: ban 403 `embed_banned`, 503
  `embed_full`, per-IP hour + day 429 `embed_visitors`, all or none) and
  `embedPostGate` (ban, honeypot `website` 403, proof of work 428
  `embed_challenge`, minute + day 429 `embed_quota`) run before any write;
  `Server.EmbedTurn` is the per-day turn take for T306's dispatch.
  `GET /v1/embed/{embed_id}/challenge`: `sha256(challenge.hex(sha256(body)).nonce)`
  with `bits` leading zero bits (16). `ip_hash`: sha256 salted by workspace
  and week, set on mint. Store: `GO/store/embed_abuse.go` + `_test.go`
  (*new*; visitor statements under `inChannel`, pre-mint ones in the
  reviewed operator scope `embedScope`). The retention tick runs
  `SweepEmbed`. Kinds: `embed_visitor` / `embed_post` / `embed_turn` (day),
  `embed_visitor_hour`, `embed_post_min`, `embed_hit`: a day and an hour
  window both start at 00:00, so one kind per window.
- [x] T201 **hub `/embed/*` route** (claude; needs T102, T103).
  `frame-ancestors <embed_customers.allowed_origins>` on `/embed/*` only;
  every other path keeps `'none'` and `X-Frame-Options: DENY`; the loader
  with `Cross-Origin-Resource-Policy: cross-origin`; no
  `Access-Control-Allow-Origin` for a customer site. Files:
  `GO/hub/embed_serve.go` + `_test.go` (*new*). Done: a test per header;
  an unknown or disabled embed id gets `'none'`;
  `csi-spl-wui/tests/unit/csp-policy.test.mjs` still green (the WUI CSP is
  not touched).
  Built: `frameGuard` wraps the hub's `Handler()`: every response carries
  `frame-ancestors 'none'` and `X-Frame-Options: DENY` (a handler with its
  own CSP keeps DENY). `routeEmbedServe` (in `routeSections`, mounted only
  when `EmbedEnabled`) serves `/embed/v1/loader.js` (CORP `cross-origin`)
  and `/embed/v1/chat?e=<embed-id>`, whose CSP lists the embed's
  `allowed_origins` and drops DENY. Only a plain `https://host[:port]` origin
  (or `http://localhost`) is kept. An unknown, disabled or unreadable embed
  stays `'none'`. No `/embed/*` response sets `Access-Control-Allow-Origin`.
  Assets are `nil` (404 with the headers) until T202 passes its own.
  Route patterns must be string literals, because the demo route-scan tests
  read them. Tests: `GO/hub/embed_serve_test.go` (Postgres row included),
  11 red controls. Live 5.9.7 dev + prd: `/v1/health` and `/embed/*` answer
  `'none'` + DENY (flag off).
- [x] T202 **loader + iframe chat page** (claude; needs T201, T104). Landed: commit `b30f1a7a0`.
  `/embed/v1/loader.js` (launcher button, iframe to
  `/embed/v1/chat?e=<embed-id>`) and the chat page; token in the iframe's
  own `localStorage`, sent as `Authorization: Bearer`; `postMessage` with
  an exact `targetOrigin` and an `event.origin` check, UI events only (open,
  close, unread count). Files: `GO/hub/embedassets/` (*new dir*: loader.js,
  the chat page, their test). Done: a test that no message text crosses
  `postMessage`; the Safari third-party storage lifetime measured (n
  stated) and reported before any token lifetime is promised (`spec.md`
  4.1).
  Fix SPL-8846: the chat page shipped without the T105 proof of work, so
  every visitor's first post was 428 and showed "Not sent". On a 428 it now
  solves the challenge of the 428 answer as `embed_pow.go` checks it
  (`crypto.subtle`, 256 hashes a batch, no dependency) and sends the line
  once more with `pow`; a second 428 shows the error once. Tests:
  `GO/hub/embed_chat_pow_test.go` runs the page's script in node against the
  hub at the default 16 bits (428 then 201; red on the old page), and the
  node harness's pow scenario with 4 more red controls.
- [x] T203 **hub embed admin API** (claude; needs T102). The workspace
  owner sets `allowed_origins` and makes the per-embed JWT key; the private
  part is shown once and never stored, logged or committed. Files:
  `GO/hub/embed_admin.go` + `_test.go` (*new*). Done: owner-only (a member
  gets 403); the private key is in no response after the first.
  Built: `/v1/tenant/embeds` (list, create disabled and keyless), PATCH
  `/v1/tenant/embeds/<id>` (`allowed_origins`, `enabled`), POST
  `.../<id>/key`: an ES256 pair, the public half stored, the private half in
  that one response (a new key revokes the old). Origins are exact https
  origins (http for localhost only), at most 32, no wildcard. Owner only:
  an admin or member gets 403 before anything is read; 404 to the owner
  while the flag is off. Store writes: `GO/store/embed_admin.go` + `_test.go`
  (*new*: T102 had no write path). Tests on Postgres, a red control per
  Done item. Live 5.9.7 dev + prd.
- [x] T204 **WUI embed admin page** (mistral or grok; needs T203 on dev).
  Files: `WUI/pages/embed/` (*new*), its unit test, i18n keys (agy review
  last). Done: as T106b.
  Built (c-958, 3cafe1a95 + 9ccfe5178, from m-952's draft): `/embed`, owner
  only (`tenant_owner` false or the hub's 403: one line, no form; flag off:
  the hub's 404 says "not enabled"). Lazy client calls `listEmbeds`,
  `createEmbed`, `patchEmbed`, `newEmbedKey`; the private key is shown once
  and dropped on Close; a second key asks first. 27 `embed.*` keys in 19
  locales, agy-reviewed (a-959). e2e: tenant-settings step 18.
- [x] T205 **signed-in customer** (claude; needs T104, T203). The
  customer's 5-minute JWT (`sub`, `aud` = embed id), verified with the
  per-embed key; (embed, sub) -> one `channel_guest`. Files:
  `GO/hub/embed_jwt.go` + `_test.go` (*new*). Done: expired, wrong `aud`,
  wrong key, replayed: each refused (one test each).
  Built (c-953, 4e97071bb + cbd4f4a35): `POST /v1/embed/{embed_id}/signin`
  `{"jwt"}` (in the body, never a URL), 200 with the visitor token. ES256
  only (`none`/HS256 refused), `kid` must be the embed's, exp/iat/nbf with
  30 s skew, exp - iat <= 5 min, `aud` string or array. Refused 401
  `embed_jwt`, the detail naming why. Replay: one `quota_counts` mark per
  JWT (rdb 0127, window = exp), keyed by the signed part, so ECDSA's second
  signature form is a replay too. (embed, sub) -> one visitor with no table:
  visitor uuid v5 and channel id derived from (embed, sub), the sub stored
  nowhere; a later sign-in replaces the token (store
  `SignInEmbedVisitor`, under inChannel). 404 while the flag is off and
  for a disabled or keyless embed. Tests on Postgres, one per Done item,
  each with an accepted control. Open: `quota_counts` has no sweep yet.
- [x] T206 **e-mail relink** (claude; needs T104). Optional e-mail after
  the first answer, its purpose shown; a 15-minute single-use link binds a
  new token to the same visitor. Files: `GO/hub/embed_relink.go` +
  `_test.go` (*new*); one new mail template under `GO/invitemail/`. Done:
  a reused or expired link is refused; the e-mail is visible to the
  workspace owner only.
  Built (c-780, 59512cba3): `PUT /v1/embed/{embed_id}/visitor/email`
  (409 `embed_no_answer` before the first answer), `POST .../relink` (one
  202 known or not, 3 mails per visitor per hour), `POST .../relink/redeem`
  (201 new token, 410 used / expired / forged), owner-only `GET
  /v1/tenant/embeds/{embed_id}/visitor-emails`. The code is stateless: an
  HMAC keyed by the visitor's current token_hash, which the redeem swaps;
  one token per visitor, so the old device is signed out. The link is
  `return_url` or the first allowed origin + `#spool-relink=<code>`: for
  T202, the loader hands that fragment to the iframe, which redeems it, and
  the chat page shows the e-mail's purpose. Also: `GO/store/embed_relink.go`
  + `_test.go`; the mail is English only (a translation: agy review last).
- [ ] T207 **flag on** (claude; needs T104..T206 on trunk and deployed).
  `env.hub.embed.enabled: true` for dev, then prd with the owner's go; the
  `csitea` workspace's `embed_customers` row (origin csitea.net) through
  T203's API, not SQL. Files: `csi-spl-cnf/csi-spl/{dev,prd}.env.yaml` and
  their rendered files. Done: `do_tpl_gen` + `git diff --exit-code`; the
  loader answers on dev, then prd.
  State (SPL-8730, 2026-12-20): dev on since bfdf032e2a (loader 200 on
  dev); prd on in the SPL-8730 commit, the owner's go (HUM-10, csitea
  2f7b6ede, msg 2119c523). Left: the csitea `embed_customers` row on each
  env (0 rows on dev and prd, 2026-12-20): the API needs the workspace
  owner's session, so it goes to the seat that drives the owner's browser.
- [ ] T208 **csi-web side, LAST lane of phase 2** (claude; needs T207 on
  dev for the dev deploy, on prd for the prd deploy). In the separate repo
  `/opt/csi/csi-web`, `csi-web-wui/src` only: the one script tag on
  csitea.net and its CSP (`script-src` for the loader, `frame-src` for the
  hub host, from that repo's cnf, never a literal). No change in this repo.
  Gate, that repo's own (`gh api
  repos/csitea/csi-web/contents/csi-web-utl/src/bash/run` lists
  `check-pre-push-lint.func.sh` and `run-wui-tests.func.sh`): from
  `csi-web-utl`, `./run -a do_check_pre_push_lint`, then `./run -a
  do_run_wui_tests` (the-bot; tests 101-103 stay green), and the hygiene
  rules of that repo's CLAUDE.md. Deploy `ENV=dev` then `ENV=prd` `./run -a
  do_gcp_deploy_wui` from `csi-web-utl` with `APP_PATH=/opt/csi/csi-web
  ORG=csi APP=web CON_WUI=con-csi-web-wui`. The repo is not on every box
  (`ls /opt/csi/csi-web` -> absent on the box that wrote this file): spawn
  the lane where it is checked out. Done: the pop-up opens a visitor
  channel from csitea.net on dev, then prd.

### Phase 2b: live feed (owner msg 9b62e197, not in spec 121 v1.2)

- [ ] T2B1 **HOLD on F1/F2.** The owner, verbatim: "The way I envision it is
  that, directly on the site, we will have a live feed from some movement
  which happens on the school hub. When one clicks there, there will be this
  time slot for anyone to ask a question on anything, both on this idea and
  on this board." ("school hub" = Spool Hub.) F1: what the feed shows (A,
  recommended: one owner-chosen public channel; B: agent activity titles;
  C: all). F2: a click opens the visitor chat. Asked by c-002:
  https://spool-hub.ai/m/43c43312-c96e-426f-b276-c4d3719a9066. Not designed
  here: the v1.3 editor folds the answers, then this slot is split into
  lanes.

### Phase 3: agent answers and metering (spec 3.3, 4.3, 7)

- [x] T301 **rdb, metering DDL** (68af8662e, rdb 0171, live dev+prd) (claude; needs T101 landed, so the two
  migrations do not race for one number). `usage_events` (append-only,
  tenant RLS, the kinds of `spec.md` 7 plus `unmetered`), `model_prices`
  (provider, model, kind, micros per million, valid_from), `token_budgets`
  (per workspace, optionally per channel or visitor). Files: `RDB/<next free
  at push>_usage_events.sql` (*new*); `GO/store/usage_rls_test.go` (*new*).
  `0166_cost_lines.sql` (spec 123) is read, never edited: spec 123's
  rollup reads `usage_events` later. Done: green on postgres, applied dev
  and prd.
- [x] T302 **metering** (claude; needs T301 applied). A `turn_id` on every
  hub-dispatched turn; the seat reports `{turn_id, provider, model,
  tokens_in, tokens_out, cache_read, cache_write}` from the model's own
  usage record on the result envelope; the hub writes the rows with
  `unit_cost_micros` copied at write time; a turn with no report is written
  `unmetered` and alerts. Files: `GO/wire/wire.go` + `wire_test.go` (the
  envelope fields); `GO/hub/usage_events.go` + `_test.go` (*new*);
  `GO/store/usage_events.go` + `_test.go` (*new*); the box side, one new
  `GO/spool/usage_report.go` + `_test.go`. Done: a turn without a report is
  never read as zero (test).
  Built (c-925, e3d3ec2a5, v5.9.6 dev + prd): every recv frame carries
  `turn_id` = the delivered msg_id (`hub/ws.go` push, `commit.go`,
  `fallback.go`). A send frame that names the turn with `usage`
  (`wire.UsageReport`, `Check`) writes one row per token kind (in and out
  always, the cache kinds when > 0), each priced from the `model_prices` row
  in force at write time. A send that names the turn with no report, a
  report of another turn or a model with no price is written as one
  `unmetered` row and logs `alert=usage_unmetered`. A send that names no turn
  (every older box) meters nothing, and metering never fails a send. The
  ledger key is `<msg_id>:<agent>`, written once under a per-turn advisory
  lock, so a re-sent report is never a second charge.
  `store.TurnLedger.Metered()` is false for a pending or unmetered turn.
  Box side: `spool.UsageReportFrom` (Anthropic and OpenAI-compatible
  records, JSONL, a repeated record id counted once) and
  `hubclient.Claims{TurnID, Usage}`. The `spool send` flags and the offline
  flush sidecar are not built: the first metered seat (T306) sends through
  `Claims`. Tests: `TestUsageLedgerTurns`, `TestMeteringTurns` (memory +
  Postgres), `TestUsageReportFrom`, `TestUsageReportFrame`. Red control:
  `Metered() = Rows > 0` turns 3 tests red.
- [x] T303 **model prices** (469c56522, deployed dev+prd; the data run waits for the go) (claude; needs T301 applied). Named action
  `do_spl_model_prices_sync`: fills `model_prices` from cnf; a price change
  is a new row. Files: `RUN/spl-model-prices-sync.func.sh` +
  `OT/spl-model-prices-sync.tst.sh` (*new*); the `model_prices` block of
  `csi-spl-cnf/csi-spl/all.env.yaml` (T103 owns the `env.hub.embed` block
  of the same file: disjoint blocks, rebase). Done: dry run by default;
  re-running writes nothing new.
- [x] T304 **token budgets** (claude; needs T302, T303). Check before a
  turn is dispatched (refuse before the work is built), 429 `token_quota`,
  one notice to the workspace owner at 80 %; hard stop by default. Files:
  `GO/hub/token_budget.go` + `_test.go` (*new*); `GO/store/token_budget.go`
  + `_test.go` (*new*). Done: a refused turn writes no usage row and starts
  no seat.
  Built (c-782; cf762accf, cb9422cdf, 2413f75e5; v6.0.5 dev + prd):
  `wuiSend` calls `tokenBudget` after the demo agent-turn check, for an
  @agent dispatch or a channel fan-out only. It reads the workspace's and the
  channel's budgets (`store.TokenBudgets.BudgetUses`, Postgres only) against
  the ledger: llm tokens since the UTC day and month began, priced spend
  since the top-up (a row in another currency reads the balance spent).
  100 % of a hard-stop limit: 429 `token_quota` before `commitRow` (no
  message, delivery, seat or usage row); a soft budget dispatches and logs.
  80 %: one notice per window of the limit that crossed it, claimed on
  `low_notice_at`: a `token_budget` frame to the open sockets of the
  `billing.manage` holders and the log line `alert=token_budget_low` (no
  mail: that needs a mailer in `server.go`). Not checked here: visitor
  budgets (T305) and agent-to-agent sends. Tests: `TestTokenBudgetTurns`,
  `TestTokenBudgetUses` (Postgres); red controls: no check in `wuiSend`, or
  no 429, each fails `TestTokenBudgetTurns`. Live 80 % notice proof: T306
  (a Done item there, n stated; c-001 msg 064c2504): no metered usage on dev
  before T306.
- [ ] T305 **unpaid spend cap, HOLD on N1b** (claude). The owner moved Q-N1
  to EUR 5 per visitor chat session (msg e8a817b3); N1b, the embed-wide
  daily ceiling (recommended EUR 50), is still asked. When answered: both
  caps in cnf, 429, the owner alerted on a hit. Files when built:
  `GO/hub/embed_spend_cap.go` + `_test.go` (*new*) and its cnf keys.
- [ ] T306 **the sales agent** (claude; needs T104, T304). One dedicated
  agent per selling workspace reads its visitor channels and no other
  agent does (Q-V2 = A); it answers first and hands over to the owner when
  unsure (Q-V1 = A); its context is the visitor channel's text plus the
  owner-written "sales facts" doc, nothing else; it runs on a pay-per-token
  API key (Q-M3 = A) with the cheapest model that does the job and declines
  anything outside what Csitea sells (41925444). The key is minted out of
  band and never named in a brief, a log or git. Files:
  `GO/hub/sales_agent.go` + `_test.go` (*new*); `GO/hub/sales_context.go`
  + `_test.go` (*new*). Done: the test that a visitor channel's context
  holds no other channel's message ids; an out-of-scope question is
  declined (a fixed transcript). The "sales facts" text is the owner's, not
  a lane's.
- [ ] T307 **knowledge ingest, HOLD on G1/G2.** The owner (msg 78d59612),
  verbatim: "And we should have one trained agent which has been fed all of
  the information from our website and also from our Google Drive for our
  business, to be able to stand by and start answering. This one agent
  should always be on standby." G1: Drive scope (A, recommended: one public
  folder; B: whole Drive). G2: standby (A, recommended: hub on-demand small
  API model; B: an always-running seat). Asked by c-002:
  https://spool-hub.ai/m/001d47d4-693a-4c24-a73c-d81b846f3657. Not
  designed here; G2 = B would change T306's run model.

### Phase 4: workspace sale (spec 3.4, 8, 9): superseded by spec 181

- **T4xx superseded** (v1.1): spec 181 v0.3 builds the sale as its rows
  B1 (the price: seat cents per human member in EUR, VM cost + 33%, drawn
  from the prepaid balance), B2 (the paid webhook) and B3 (the checkout
  page), checkout first (Q-13 B). There is no `metered` plan and no token
  buffer (Q-10 A), and `margin_pct` is 33 (Q-11 A). Lanes take those rows,
  not this one. v1.0's text, kept as the record:

  T4xx **HOLD on spec 122's pricing gate** (`pricingReady(month)`,
  spec 122 section 9). It holds only when all of these measurements exist:
  - **M0**: an `estate_cost_months` row with `source=billing_export` for a
    closed month (needs `do_gcp_billing_export_setup`, the owner, once);
  - **M2** (one workspace) and **M3** (the knee, `W_max`): rows with
    n >= 5, newer than the last shape hash;
  - **M4** (the token gap): a row at most 35 days old, or the +20 % launch
    buffer flagged as the owner's estimate.

  Plus spec 122 build lane 4 (the gate itself). Split into lanes only then:
  the `metered` plan kind in the buy-a-tenant checkout, `price_plans`
  (`margin_pct` = 29), card top-up drawn down by `token_budgets`, 409
  `pricing_not_ready`, the `/services` catalogue (section 9).

### Phase 5: fixed-cost slice (spec 3.5): superseded

- **T5xx superseded** (v1.1): spec 181 Q-8 A prices the VM only; the
  shared hub is paid by the seats, so no slice is charged. v1.0's text:
  T5xx **HOLD on spec 122 M0 and M3** (slice = the month's fixed cost /
  `W_max`), and on a second embedding customer.

### Later (L1)

The paid private channel (`spec.md` section 10): not in v1, no lane.
