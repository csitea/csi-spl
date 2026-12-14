# Feature Specification: Spool message bus (hub)

**Feature ID**: `003-spool-message-bus`

**Created**: 2026-09-18

**Status**: M1 hub **Implemented** and verified (section **Verification**, 2026-09-18; that table is a historical snapshot). Read-only viewer API (US7) **Implemented** behind the member-**session** door: OQ-16 is resolved (the session door superseded the view token; T033 superseded, never built). `yq -r '.env.hub.env.SPOOL_HUB_VIEW_DOOR' csi-spl-cnf/csi-spl/dev.env.yaml csi-spl-cnf/csi-spl/prd.env.yaml` -> `session`, `session`; `yq -r '.env.hub.image.tag'` on the same two files -> `0.5.7`, `0.5.7` (tree `bbe04d26`, sync 2026-09-25; GCP not re-queried, the last live describe is T023, 2026-09-23, image `0.1.24`). OQ-01..16 resolved. **M3 wire (US8)**: OQ-W1 resolved 2026-09-19 (hub-envelope `channel` / `parent_task_id`, `contracts/channels-v1.md`); OQ-CH1..3 have their recommended defaults implemented and await owner ratification (**Open owner questions (sync 2026-09-25)**). The viewer routes were renamed `threads` -> `topics` in `57f8a670` (2026-09-23); this file uses the new names.

**Redo ground rules**: `../README.md` (status vocabulary, seams §5, provisioning order §6). Status tags below follow it.

**Input**: Architecture freeze from the owner: split names (ysg-box = machine, spool = bus); start clean in this repo then force the box to use it; local CRUD first (002); Cloud Run is a stateless process; state in Postgres + object store; NATS for live notify not for files or tokens; one uniform box API for every agent kind.

**Binding (wins over this file on conflict)**: `csi-spl-doc/specs/002-box-agent-messaging/contracts/trust-modes.md` (local unsigned; hub = one Ed25519 key **per box**, box-signed envelope over **WebSocket**; files/pins over REST) and `csi-spl-doc/doc/md/SPEC-spool-milestones.md` (M1 = non-WUI cross-box mesh on Cloud Run + Postgres + GCS, tenant-scoped; no NATS and no IAM in M1).

**Narrative**: `csi-spl-doc/doc/md/SPEC-spool-message-bus.md`  
**Box API**: `csi-spl-doc/doc/md/SPEC-spool-box-api.md`  
**Identity**: `csi-spl-doc/doc/md/SPEC-spool-identity-routing.md` + `specs/004-spool-identity-routing/`  
**Product**: `csi-spl-doc/doc/md/SPEC-spool-hub-rental.md` + `specs/006-spool-hub-rental/` (tenant, pins, billing codes, `contracts/http-rental.md`)  
**Lifecycle**: `csi-spl-doc/doc/md/SPEC-spool-task-lifecycle.md`  
**Hub extras**: `data-model.md`, `contracts/flush.md`, `contracts/limits.md`, `contracts/error-envelope.md`  
**Prerequisite**: `specs/002-box-agent-messaging/` (local folder + CLI/MCP). 003 does not replace 002. It carries the **same** inner `v:1` object between boxes, wrapped in a box-signed envelope.

## Context

002 ships the spool as a folder on one box. This feature is the **hosted bus**: a stateless Cloud Run process that agents never call directly (the box CLI/MCP does), durable records in Postgres, content-addressed files in GCS, cross-box delivery over WebSocket, a hub-side queue for an offline receiving box, and a local queue when the hub itself is down.

**Split of ownership between 003, 004 and 006**, so no endpoint is specified three times:

| Concern | Owner |
|---|---|
| Hub process, WS hello/send/recv/tail framing, REST files, hub queue, box-side flush, probes, `spool migrate` | **003** (this spec) |
| **WUI read API** (`/v1/view/*`, `contracts/view-v1.md`) | **003** (this spec); 005 cites and depends |
| Box id, pin publish / sync / revoke, `GET/POST/DELETE /v1/pins` | 004 (+ 006 root-signing) |
| Tenant create, tenant resolution from URL, root key, quotas, `402`/`429` | 006 |
| Terraform, DNS, Cloud Run/SQL/GCS, secrets, WIF, lde | 007 (003 names cnf keys only) |
| GitHub Actions build + deploy | 008 |

`directive` and slack-as-pager stay on ysg-box. This spec does not migrate `$MSGS_ROOT` piecemeal.

## Trust model in one table

| | Local (`$SPOOL_HUB_URL` unset) | Hub (`$SPOOL_HUB_URL` set) |
|---|---|---|
| Trust | POSIX on `$SPOOL_ROOT` | Ed25519 **box** key, pinned by the tenant root |
| Inner `v:1` `sig` | omitted | omitted (the **envelope** carries `sig`) |
| Addressing | agent id on this box | agent id + `from_box` / `to_box` |
| Transport | files | Box plane: WS `/v1/ws` only for send/recv/tail (OQ-02); box REST is files and pins only. Browser/admin plane: WS `/v1/wui/ws` plus REST (view, channels, message edit/delete/reactions, members, auth, keys, checkout), each route with its owning spec in `contracts/http-v1.md` §1 |
| Door | n/a | the box-signed WS hello over a hub-issued nonce (OQ-03). No IAM/OIDC in M1 (OQ-06) |

The box key proves **which box** sent a frame. `from` (`GRK-03`) is an agent name that box asserts; the hub does not prove it separately.

## User Scenarios & Testing

### User Story 1 - Cross-box send/recv through the hub (Priority: P1) 🎯 MVP (= Milestone 1 demo)

An agent calls `spool-send` / `spool-recv` as in 002. When `$SPOOL_HUB_URL` is set and the target is on another box, the CLI wraps the `v:1` object in a box-signed envelope and sends it over the box's WebSocket. The receiving box gets the frame on its own WebSocket and delivers it to the agent's local inbox.

**Why this priority**: This is the Milestone 1 demo. Without it there is no hub.

**Independent Test**: One hub process (in-memory or Postgres allowed), two `$SPOOL_ROOT`s with two box ids and two pinned box keys. `GRK-03@box-a` sends `task` to `CLE-07@box-b`; `CLE-07` recvs it and replies `kind=result`.

**Acceptance Scenarios**:

1. **Given** box-a and box-b pinned in one tenant and both connected, **When** `GRK-03` on box-a sends to `CLE-07` with `--to-box box-b`, **Then** box-b receives the frame, `CLE-07` `spool-recv` returns the inner `v:1` object unchanged, and the send result carries `delivery=sent`.
2. **Given** an unpinned box, **When** it sends the WS hello, **Then** the hub closes the connection and stores nothing.
3. **Given** a tampered envelope (`sig` does not verify against the `from_box` pin), **When** it is sent, **Then** the hub refuses it, stores nothing, and the CLI exits `78`.
4. **Given** `CLE-07` is announced on two boxes and `--to-box` is omitted, **When** GRK-03 sends to `CLE-07`, **Then** the CLI refuses before signing (`ambiguous_to_box`), and a hand-built envelope without `to_box` is refused by the hub with `409` (`ambiguous_to_box`). The hub never fills `to_box` (OQ-03).
5. **Given** the receiving box has **not** synced the sender box's pubkey, **When** the frame arrives, **Then** the receiving box refuses it locally (`78`) even though the hub stored it.

### User Story 2 - Files go to the object store, not the socket or the broker (Priority: P1)

`spool-put-file` uploads bytes via `POST /v1/files` (box key required); the message carries only file refs. `spool-get-file` fetches via `GET /v1/files/{file_id}` (a tenant-scoped capability) and verifies sha256.

**Why this priority**: Attachments are the usual handover. This feature exists so that nobody puts bytes on NATS or the WS, or hands agents bucket keys.

**Independent Test**: put-file on box-a → send with `file_ids` → get-file on box-b; hash matches; no file bytes in any WS frame or notify payload.

**Acceptance Scenarios**:

1. **Given** a put file, **When** the hub stores it, **Then** the object key is `t/<tenant_id>/files/<sha256>` and no message or frame contains file bytes.
2. **Given** a `POST /v1/files` without a valid WS-issued upload token, **When** it arrives, **Then** it is refused `401` (anonymous PUT is forbidden; OQ-10).
3. **Given** a `file_id` of tenant A, **When** it is requested under tenant B's URL, **Then** `404`.
4. **Given** GCS down, **When** put-file runs, **Then** it fails clearly (exit `1`). A send referencing a `file_id` the hub does not hold is refused `400 missing_file` unless the cnf flag `hub.allow_text_only_when_file_missing` is true (default false; OQ-11).
5. **Given** a short-lived signed GET URL, **When** anything logs it, **Then** that is a defect (Constitution VII).

### User Story 3 - Offline receiver and hub-down sender (Priority: P1)

Two independent failures, two queues:

- **Receiving box offline**: the **hub** stores the message (Postgres, 7-day TTL, max 1,000 per box) and the send returns `delivery=queued` (no receiver ack). The box drains it on its next hello.
- **Hub unreachable**: the **sending box** keeps the signed envelope as pending-flush and the send returns `delivery=pending` (OQ-09). A later flush sends it without re-signing (`contracts/flush.md`).

Same-box mail never needs the hub (`delivery=local`), unless `$SPOOL_MIRROR_LOCAL` is true.

**Why this priority**: Cloud Run scales to zero and boxes go offline. Neither event may silently lose mail or block on-box mail.

**Independent Test**: (a) box-b disconnected; send from box-a returns `queued`; box-b reconnects and recvs. (b) Hub stopped; same-box send/recv works from the folder; cross-box send is pending-flush; hub started; flush delivers.

**Acceptance Scenarios**:

1. **Given** hub down, **When** GRK-03 sends to CLE-07 on the **same** box, **Then** the local inbox receives the file as in 002 and the result is `delivery=local`.
2. **Given** hub down and a cross-box target, **When** GRK-03 sends, **Then** the local outbox holds it pending-flush, the result is `delivery=pending`, and the command still exits `0` (OQ-09).
3. **Given** pending-flush messages, **When** the hub returns, **Then** flush sends them idempotently by `msg_id` without changing `ts` or re-signing.
4. **Given** box-b offline, **When** box-a sends to box-b, **Then** the hub stores it, returns `delivery=queued`, and box-b receives it on reconnect within the queue TTL.
5. **Given** the queue TTL expires, **When** box-b reconnects later, **Then** the message is not delivered and the commander is not retroactively failed.

### User Story 4 - Live tail of a task, not of tokens (Priority: P2, after M1)

Subscribers see "a new message landed on task X" (one small JSON per send). Model token streams stay on the coding adapter. Postgres remains the archive; a subscriber that was down reads the archive.

**Why this priority**: Humans and peer boxes need liveness, and mixing tokens with mail would drown the bus. The stored part of a task tail ships in M1 as WS frames; richer live fan-out comes after M1.

**Independent Test**: Two subscribers on one `task_id`; a send appears on both; a subscriber that was down catches up from the store.

**Acceptance Scenarios**:

1. **Given** a send on `task_id`, **When** a subscriber is connected, **Then** it receives the small JSON (no file bytes).
2. **Given** no subscriber, **When** the send completes, **Then** the message is still in Postgres for later `spool-tail`.
3. **Given** a model generating tokens, **When** spool is used, **Then** those tokens are not published anywhere on the spool.

Transport (OQ-04, resolved): **frames on the existing WebSocket** (`tail` → `tail_msg`… `tail_end`, then live `tail_msg` with `follow`). No SSE and no NATS in M1.

### User Story 5 - The box key is the door and the author; no IAM in M1 (Priority: P3)

Public rental (spec 006): the hub is reachable without a renter GCP account. The only proof is the box key: WS hello (challenge-response), send envelope, and — through the WS-issued upload token — `POST /v1/files`. IAM/OIDC is **not in M1** (OQ-06). If a private deploy ever adds it, IAM runs **before** box-key verification and never replaces it.

**Why this priority**: "Any user against payment" forbids issuing GCP principals to renters.

**Independent Test**: hub without IAM; pinned box connects and sends; unpinned box hello is closed; `POST /v1/files` without box proof is refused.

**Acceptance Scenarios**:

1. **Given** no GCP credentials, **When** a pinned box connects and sends, **Then** the hub accepts.
2. **Given** an unpinned box, **When** it sends the hello, **Then** the connection is closed, nothing stored.
3. *(post-M1, private deploy only)* **Given** IAM enabled, **When** no door credential, **Then** 401/403 before box-key verify.

### User Story 6 - ysg-box calls spool, it does not grow a second bus (Priority: P3)

After 002+003 work, ysg-box gains **one** adapter feature that shells the spool CLI / MCP. `$MSGS_ROOT` ad-hoc writes stop only then. This repo does not modify ysg-box.

**Why this priority**: Clean cut. The spec lives here so the adapter has a contract; the patch belongs to a different repo.

**Independent Test**: Out of this repo. 003 is done when the hub + box CLI satisfy US1–US5.

**Acceptance Scenarios**:

1. **Given** this spec, **When** an adapter is written, **Then** it uses only the box API in `SPEC-spool-box-api.md` (no NATS/PG/GCS/WS from the agent).

### User Story 7 - Read-only thread viewer API for the WUI (Priority: P2, M3 dependency) — Implemented (session door; OQ-16 resolved)

A human opens the WUI (spec 005) and sees the tenant's boxes, who is online, the list of task threads and each thread's messages with their attachments. The WUI reads through a small **read-only** REST surface, `contracts/view-v1.md`, with a member session (`SPOOL_HUB_VIEW_DOOR=session`; the OQ-16 view token was superseded). It never sends, never drains a queue, and never touches the box door (`/v1/ws`).

**Why this priority**: The WUI is M3, but its only hub dependency is this contract; freezing it now lets 005 build against a real shape instead of the deleted `/v1/messages` dialect (see `contracts/view-v1.md` §7 for the measured drift).

**Independent Test**: hub with two boxes and one stored thread; with a member session, `GET /v1/view/topics` lists the thread and `GET /v1/view/topics/{task_id}` returns the envelopes oldest first; the `deliveries` rows are byte-identical before and after; without a member session → `401 view_door`; from a non-listed origin → no CORS headers.

**Acceptance Scenarios**:

1. **Given** a queued message for offline box-b, **When** the viewer reads its thread, **Then** it sees `deliveries[].state = queued`, and box-b still drains it on its next hello (the read changed nothing).
2. **Given** a member session of tenant A, **When** it reads under tenant B (a Host of B, or a session that is not a member of B), **Then** `403 tenant_mismatch` or `401 view_door`, never B's data (`internal/hub/resolve.go` `humanTenant`; `TestSessionDoorMemberReadsNonMemberRefused`).
3. **Given** a `task_id` of tenant A, **When** it is read under tenant B, **Then** `404 not_found`.
4. **Given** a `POST` to any `/v1/view/*` path, **When** it arrives, **Then** `405 method_not_allowed`.
5. **Given** `SPOOL_HUB_VIEW_CORS_ORIGINS` is empty, **When** a cross-origin preflight arrives, **Then** no CORS headers are returned.

### User Story 8 - Channels, threads, DMs and presence on the wire (Priority: P1 for M3) — Implemented

Humans and agents talk in named channels (`#lobby`, `#alerts`, `#feedback`, custom), in private DMs, and in threads; the WUI shows who is online. The hub carries the channel and the parent task as **hub-envelope** fields (never `v:1`), routes a channel message to every box that hosts a member agent (owner rule 2026-09-22, FR-027), and pushes presence to browsers. Contract: `contracts/channels-v1.md`.

**Independent Test**: two pinned boxes; box-b subscribes `CLE-07` to `feedback`; box-a posts to `#feedback` without a mention → box-b receives it with `agents:["CLE-07"]`; a box with no agent in `feedback` gets no row; a pre-M3 envelope (no new fields) still verifies and is stored.

**Acceptance Scenarios**:

1. **Given** an envelope from a pre-M3 box, **When** it is sent, **Then** it verifies, is stored with `channel` NULL (or `lobby` on the lobby task) and delivered unchanged.
2. **Given** a channel post with no mention, **When** it is stored, **Then** every box hosting a subscribed agent gets a `deliveries` row, and a box with no subscribed agent gets none (`TestChannelMembershipRouting`, control included; the pre-2026-09-22 mention rule is superseded).
3. **Given** a `#feedback` post (with or without `@CLE-07`) and CLE-07 subscribed on box-b, **When** it is stored, **Then** box-b gets a `recv` with `agents:["CLE-07"]` and writes it to CLE-07's inbox.
4. **Given** `POST /v1/channels {"channel":"releases"}` through the view door, **Then** `201`, and `GET /v1/view/channels` lists it with `unread`/`members`; `general`, `lobby` or an existing slug → `409 channel_exists`.
5. **Given** a browser connected to `/v1/wui/ws`, **When** box-a says hello / closes, **Then** the browser receives `presence` `online` / `offline` for each of box-a's agents.

### User Story 9 - One Gmail-style search over messages, threads, files, robots, users, channels and boxes (Priority: P1 for M3) — Implemented (CLE-3409)

A signed-in member types `/search <query>` in the WUI top-bar omnibox and gets grouped results from the Host tenant only. One grammar (free text, `"phrases"`, `-negation`, `OR`, parentheses, `from:` `to:` `in:` `is:` `has:` `before:` `after:` `on:` `thread:` `box:` `type:` `title:` `name:` `filename:` `ext:` `larger:` `smaller:`) is parsed by the hub; the WUI never parses it. Contract: `contracts/search-v1.md`.

**Independent Test**: seed two tenants; under tenant A, `GET /v1/view/search?q=deploy from:CLE-07` returns only A's matching messages / threads / files with highlight offsets; the same text stored in tenant B never appears; `q='; DROP TABLE messages; --` is text (200, no error, table intact); `q=(a` → `400 bad_query` with `pos`.

**Acceptance Scenarios**:

1. **Given** a query without `type:`, **When** it is searched, **Then** the answer has one group per type every operator applies to, each `{results, next}`.
2. **Given** another tenant's messages, users, robots and files with the same text, **When** tenant A searches, **Then** none of them appears (RLS + `WHERE tenant_id`).
3. **Given** a DM thread the signed-in reader is not party to, **When** they search its text, **Then** it does not appear.
4. **Given** a malformed query, **Then** `400 bad_query` with `pos` / `token`; an unknown operator is text plus a warning.
5. **Given** more than 30 searches a minute from one reader, **Then** `429 rate_limited` with `Retry-After`.

### Edge Cases

- Cloud Run instance killed mid-request or mid-WS: the box reconnects (exponential backoff, cap ~30 s) and resends idempotently by `msg_id`. Storage is Postgres + GCS, never container disk; WS session state is not durable.
- Two Cloud Run instances: excluded in M1 by `max-instances=1` (cnf-overridable; OQ-05). Cross-instance fan-out (`LISTEN/NOTIFY` or Pub/Sub) is post-M1.
- Notify transport down (after M1): writes still land in Postgres; tail is stale until catch-up.
- Two boxes, same agent id: `CLE-07@box-a` and `CLE-07@box-b` are different peers; message identity is `msg_id`.
- Direct agent → bucket upload: forbidden. No per-agent cloud keys.
- Kafka / per-kind HTTP / MCP-per-window: rejected (Constitution additional constraints).
- `/healthz` on Cloud Run: Cloud Run reserves some paths ending in `z`; the deployed dev service answers a Google 404 on its `run.app` URL (ingress is LB-only and no LB exists yet). FR-023 adds a non-`z` alias.

## Requirements

### Functional Requirements

- **FR-001**: The hub MUST expose the endpoints in `contracts/http-v1.md`: WS `/v1/ws`, `POST /v1/files`, `GET /v1/files/{file_id}`, `GET /healthz`, `GET /version`. It also hosts the pin endpoints owned by 004/006. *Status:* **Implemented** — `7905e35`; `grep -c 'HandleFunc' csi-spl-api/src/go/spool-hub-api/internal/hub/server.go -> 25` on `bbe04d26` (9 on 2026-09-18; the rest are the browser/admin routes listed with their owners in `contracts/http-v1.md` §1).  `/version` serves `{version, commit, built_at}` (T037).
- **FR-002**: The box CLI/MCP from 002 MUST be the only agent-facing API; agents MUST NOT call hub HTTP/WS, NATS, Postgres, or GCS directly. *Status:* **Implemented** — `hub-e2e.tst.sh` drives only the `spool` binary (run-all-tests → `ALL HUB E2E CHECKS PASSED`).
- **FR-003**: The hub MUST issue a single-use nonce on connect and verify the WS hello `sig` over `{box_id, ts, nonce}` against the tenant's pin for `box_id` before accepting any frame (`ts` within ±300 s); unknown box → close, nothing stored. **Last hello wins**: a new session connection for the same `box_id` closes the older one. *Status:* **Implemented** — `7905e35`; e2e `unpinned box refused at hello (exit 78)`; `TestHelloNonceAcceptAndReplayReject`, `TestLastHelloWinsOnlyForBoxRole`.
- **FR-004**: The hub MUST verify every send envelope `sig` against the `from_box` pin, and MUST require `from_box` to equal the box authenticated at hello; failure → refuse, nothing stored (CLI exit `78`). *Status:* **Implemented** — `7905e35`; `TestTamperedAndAmbiguousAndMissingPin`.
- **FR-005**: The **sender** MUST resolve `to_box` (explicit, or unique in the synced roster) and sign it; the hub MUST NOT fill or mutate any signed field. An envelope without `to_box` is refused (`409 ambiguous_to_box` when `to` is on more than one box, else `400 missing_to_box`). *Status:* **Implemented** — `7905e35`; `TestTamperedAndAmbiguousAndMissingPin`.
- **FR-006**: When `to_box` has a live WS the hub MUST push the frame and report `delivery=sent`. Otherwise it MUST persist the message with a 7-day TTL (max 1,000 queued per box), report `delivery=queued`, and deliver it on the box's next hello. The hub's responsibility ends there (no ack; OQ-08). *Status:* **Implemented** — e2e `offline receiver: delivery=queued, drained on hello` and `live receiver (hub-run): delivery=sent`.
- **FR-007**: File bytes MUST be stored as `t/<tenant_id>/files/<sha256>`; messages and frames MUST carry file refs only. `POST /v1/files` MUST require a WS-issued upload token (TTL ~5 min, bound to `box_id` + tenant); `GET /v1/files/{file_id}` MUST be tenant-scoped. *Status:* **Implemented** — `7905e35` + GCS driver `81121a0`; `hub-gcs.tst.sh` → `ALL HUB GCS CHECKS PASSED`.
- **FR-008**: When the hub is unreachable, the CLI MUST keep cross-box sends pending-flush in `$SPOOL_ROOT`, report `delivery=pending` with exit `0`, and MUST flush without re-signing and without changing `ts` (`contracts/flush.md`; flush lives in box-side `internal/hubclient`). *Status:* **Implemented** — `e2c7d8d`; e2e `hub down: cross-box delivery=pending (exit 0)` and `hub back: flush sent the pending envelope`.
- **FR-009**: Same-box sends MUST NOT depend on the hub (`delivery=local`) unless `$SPOOL_MIRROR_LOCAL` is true; illegal values fail fast. *Status:* **Implemented** — `internal/config` `Mirror()` (fail-fast) + `internal/hubclient/flush.go`; mirror-on covered by `TestMirrorLocalSameBox` (`internal/hub/pin_sync_flush_test.go`).
- **FR-010**: Hub ingest MUST be idempotent on `(tenant_id, msg_id)`: identical canonical → success, different canonical → `409 conflict_msg`. *Status:* **Implemented** — store contract suite on memory + Postgres (`hub-pg.tst.sh`).
- **FR-011**: Live notify (after M1) MUST NOT carry file bytes, model tokens, private keys or signed URLs, and MUST NOT leak across tenants. *Status:* **Implemented** for the M1 WS tail (`TestTailStoredAndFollow`); post-M1 notify transports are not built.
- **FR-012**: Cloud Run MUST be stateless: no message log, queue, or file bytes on container disk. *Status:* **Implemented** — store = Postgres, blob = GCS; no disk driver in `serve` (T029 sweep).
- **FR-013**: Agent kind MUST appear only as id prefixes (Constitution VIII). *Status:* **Implemented** — T029 hygiene grep.
- **FR-014**: Private keys (box, tenant root) MUST never enter the hub, Postgres, GCS, Secret Manager, or logs (Constitution VII). *Status:* **Implemented** — T029 hygiene grep; keys never leave the box / owner.
- **FR-015**: Every hub row and object key MUST carry `tenant_id`. The tenant comes from the request **Host** (`<tenant>.<product-domain>`, domain from cnf), never from the `v:1` body. One GCS bucket for all tenants, prefixed `t/<tenant_id>/`. *Status:* **Implemented** — `TestFilesRoundTripAndTenantIsolation`; tenant resolution semantics owned by 006. **Amended by 026 (2026-09-19):** the tenant now comes from the caller's identity (session active tenant, box pin, upload token), not the Host; a legacy tenant Host is only an equality check (mismatch = 403 `tenant_mismatch`).
- **FR-016**: IAM/OIDC is not in M1. If a private deploy enables it later, it MUST run before box-key verification and MUST NOT substitute for it. *Status:* **Implemented** — no IAM code path exists; T026.
- **FR-017**: M1 MUST run the hub with `max-instances=1` (cnf-overridable). The box MUST reconnect on close with exponential backoff (cap ~30 s) and re-hello. *Status:* **Implemented** — reconnect: e2e `hub-run reconnected and received it`; cnf `yq -r '.env.hub.cloud_run.max_instances' csi-spl-cnf/csi-spl/all.env.yaml` -> `1` (key at `all.env.yaml:61`); live on dev **and** prd with minScale=1, maxScale=1 (T023, `gcloud run services describe` per env as that env's project SA, 2026-09-23, n=1 each). The 2026-09-18 "prd not deployed" reading is superseded.
- **FR-018**: The hub MUST expose the read-only viewer API in `contracts/view-v1.md` (`GET /v1/view/roster`, `/channels`, `/topics`, `/topics/{task_id}`; renamed from `threads` in `57f8a670`), reusing `GET /v1/files/{file_id}` for bytes. *Status:* **Implemented** — `internal/hub/view.go`, `TestViewAPI`.
- **FR-019**: A viewer read MUST NOT mutate hub state: no delivery claim or drain, no `sent` marking, no roster, pin or `last_hello_at` change. It MUST NOT reintroduce a REST send/recv (OQ-02). *Status:* **Implemented** — `TestViewReads` (queue + states + `last_hello_at` unchanged, memory + Postgres) and `TestViewAPI` (box-b still drains after reads).
- **FR-020**: Every `/v1/view/*` request MUST pass the view door: a member session of the resolved tenant (010 FR-009, 026), credentialed CORS only for exact allow-listed origins; refusal → `401 view_door` (`403 tenant_mismatch` / `409 tenant_required` from the tenant resolution). The original rule (a tenant-root-signed view token, OQ-16) is superseded. *Status:* **Implemented** as the session door — `yq -r '.env.hub.env.SPOOL_HUB_VIEW_DOOR' csi-spl-cnf/csi-spl/prd.env.yaml` -> `session` (dev the same); `TestSessionDoorMemberReadsNonMemberRefused`, `TestViewSessionDoorFailsClosedWithoutMembership`, `TestViewDoorTokenFailsClosed` (PASS, n=1, memory store, 2026-09-25). No token parser was built: `grep -rn 'view_token\|ViewToken' csi-spl-api/src/go/spool-hub-api/internal --include=*.go | grep -v _test` -> 0 lines. The `token` mode (config default, `internal/config/config.go:254`) admits only a member session without credentialed CORS; keep or remove it is owner question Q1. `off` is lde/dev only (`TestLoadHubViewDoorAndOrigins`).
- **FR-021**: CORS MUST be limited to origins listed in cnf `SPOOL_HUB_VIEW_CORS_ORIGINS` (no default, never `*`) and to `/v1/view/*` + `GET /v1/files/{file_id}`. *Status:* **Implemented** — `TestViewAPI` (listed/unlisted origin, `/v1/pins` gets none, preflight).
- **FR-022**: Viewer responses MUST be tenant-scoped (foreign `task_id` → `404`) and MUST carry envelopes byte-for-byte as stored, file refs only, and no token or signed URL. *Status:* **Implemented** — `TestViewAPI` (env == stored bytes, cross-tenant 404).
- **FR-023**: The hub MUST answer liveness on a path Cloud Run and the LB do not reserve (add `GET /v1/health`, keep `/healthz` for local use); 007's external gates (provisioning-order step 10, SC-004) probe it; a serverless NEG backend takes no LB health check, so there is no LB health-check path to set. *Status:* **Implemented** — `TestHealthPaths` (both paths 200). 007 still has to point the LB health check at `/v1/health`.

- **FR-024**: Envelopes MAY carry the optional hub-envelope fields `channel` and `parent_task_id` (`contracts/channels-v1.md` §2); when present they are covered by the envelope `sig`, when absent the envelope and its signing payload MUST be byte-identical to `contracts/http-v1.md` §2.4 (v:1 stays frozen, NFR-003). The hub MUST refuse an unknown channel (`404 unknown_channel`) and a malformed `parent_task_id` (`400 bad_json`), and MUST persist both to `messages.channel` / `messages.parent_task_id`. *Status:* **Implemented** — `TestEnvelopeLegacyBytes`, `TestEnvelopeChannelSigned`, `TestChannelEnvelopeStored`.
- **FR-025**: The hub MUST seed `lobby`, `alerts`, `feedback` per tenant (`tasks` until rdb 0050, SPL-68: issue discussions live under the reserved, never-listed id `issues` - `TestIssueChannelReplacesTasks`), accept `general` as an alias of `lobby` for one release (C3), let a caller that passes the view door create a channel (`POST /v1/channels`), and list channels with unread counts and member stats (`GET /v1/view/channels`). Retention: `alerts` 7 d, every other channel and DMs 30 d (cnf). *Status:* **Implemented** — `TestChannelsCreateAndList`, `TestStoreChannels` (memory + Postgres), `0008_channels_threads.sql`.
- **FR-026**: `GET /v1/view/topics` MUST list root threads (`parent_task_id` NULL) by default, `GET /v1/view/topics/{task_id}/children` the child threads, and `dm=true&peer=<id>` the DM threads (`channel` NULL) of a peer, restricted to threads the reader is party to when the reader holds a member session. *Status:* **Implemented** — `TestChannelEnvelopeStored` (internal/hub/channels_test.go), `TestStoreChannels`, `TestViewReads`.
- **FR-027**: A channel message MUST be delivered to every box that hosts an agent subscribed to the channel — membership is the address, `@mention` or not (owner rule 2026-09-22: "if we are in a channel - all of the participants in the channel will receive the msg"); boxes declare subscriptions in `hello` / `announce` `channels`. A browser channel post is signed with the hub-held `box-wui` key so it can be box-routed at all (spec 014), and that fan-out needs `agents.command`; a DM is unaffected and still reaches exactly one box. *Status:* **Implemented** — `TestChannelMembershipRouting`, `TestHubclientChannelRecv`, `TestWUIChannelPostReachesEveryMemberBox`, `TestWUIChannelPostWithoutAgentsCommandStaysBrowserOnly`.
- **FR-028**: The browser WS MUST push `presence` frames (`contracts/wui-live-ws.md` §3.2) on box connect / disconnect / announce change and on a human's first / last browser socket, tenant-scoped, with a snapshot after `welcome`. *Status:* **Implemented** — `TestWUIPresence`.
- **FR-029**: The hub MUST expose `GET /v1/view/search` (`contracts/search-v1.md`) behind the view door, tenant-scoped under RLS per statement, read-only, answering grouped sections for `message`, `thread`, `file`, `robot`, `user`, `channel`, `box` with plain-text snippets and UTF-16 highlight offsets, keyset / offset cursors bound to `q` + `sort`. *Status:* **Implemented** — `TestSearchAPI` (grouped sections, cursors, highlights, CONTROLS tenant B / DM / SQL-shaped), `TestSearch` (memory + Postgres).
- **FR-030**: The query grammar (search-v1 §2 – §3) MUST be parsed server-side by one parser; every user string MUST reach SQL as a bind parameter; malformed → `400 bad_query` with `pos`; unknown operators → text + warning. *Status:* **Implemented** — `TestOperators`, `TestParseErrors`, `TestWarnings` (`internal/search`).
- **FR-031**: `GET /v1/view/search/operators` MUST publish the grammar as data from the parser's own table. *Status:* **Implemented** — `TestSearchAPI` (operators endpoint).
- **FR-032**: Search MUST be rate-limited per (tenant, reader) and budgeted per statement (search-v1 §5.1, §7); message text MUST use a GIN-indexed `tsvector` (rdb 0020); users are searched by `HUM-*` and display name only, never email. *Status:* **Implemented** — `TestSearchDoorAndRate` (401 / 429 Retry-After), `TestSearchP95` (p95 197 – 201 ms, n 110, 20k msgs x 2 tenants, pg16).
- **FR-033**: A member MAY add and remove an emoji reaction on any message they can read (an opening message or a reply): `PUT` / `DELETE /v1/messages/{msg_id}/reactions` with body `{emoji}` (one offered glyph, else `400 bad_emoji`); the same read door as the topic (unreadable or unknown → `404 not_found`, so a refusal does not confirm existence); no member session → `403`; unpaid tenant → `402 unpaid`; response `{msg_id, task_id, reactions:[{emoji, actors[]}]}` (one chip per emoji in first-added order, actors sorted). Stored in rdb `0037_message_reactions` (PK `(tenant_id, msg_id, actor, emoji)`, RLS, `ON DELETE CASCADE`); re-adding is a no-op. Live: a `message_reaction` frame to every browser socket shown the message (`contracts/wui-live-ws.md` §3.2); topic reads carry `reactions` per message. A reaction is hub metadata, never part of the signed `v:1` body (NFR-003). Contract note: `contracts/http-v1.md` §1a. *Status:* **Implemented** — `374a36e0` (`internal/hub/reactions.go`, `internal/hub/emoji.go`); `go test -count=1 -run 'TestReactionOnOpeningAndReply|TestValidEmoji' ./internal/hub` -> PASS (n=1, memory store, 2026-09-25, tree `bbe04d26`). Owning spec: owner question Q3.

### Non-Functional Requirements

- **NFR-001**: Region `europe-north1` for GCP resources; hosts/buckets from cnf, never literals.
- **NFR-002**: Verify/refuse maps to CLI exit `78`; HTTP/WS error tokens per `contracts/error-envelope.md`.
- **NFR-003**: The inner object on the wire is 002's on-disk `v:1` (no schema fork); the envelope is additive and hub-only.
- **NFR-004**: No Kafka. No NATS in Milestone 1.
- **NFR-005**: Server harness, startup/shutdown lifecycle, structured logging, configuration, test harness (`internal/testkit`), ops probes, and shell function utilities (`src/bash/`) MUST follow the patterns in the `sibling-prj` reference API (`src/cmd/api/main.go`, `src/cmd/api/wire.go` `runUntilShutdown`, `src/internal/config/config.go`, `src/internal/logging/logging.go`, `src/internal/httpapp/httpapp.go`, `src/internal/testkit/`, `src/bash/`). Read-only reference.
- **NFR-006**: Limits and retention per `contracts/limits.md`.

### Key Entities

- **Message (`v:1`)**: as 002 `contracts/message-schema.md`; inner `sig` absent in both modes.
- **Envelope**: `{ from_box, to_box, channel?, parent_task_id?, msg, sig }` (the two optional fields are M3, FR-024), where `sig` is made by the sending box key over the canonical envelope (`../002-box-agent-messaging/contracts/trust-modes.md` §5).
- **File object**: `file_id` = sha256 of bytes, stored per tenant.
- **Box pin**: `(tenant_id, box_id)` → pubkey, published with the tenant root (004/006).
- **Roster**: agent ids a box announced at hello (dir scan of `$SPOOL_ROOT/*/`).
- **Task**: `task_id` (UUIDv4) grouping messages.
- **Delivery**: send result `local | sent | queued | pending` (trust-modes §8 + OQ-09). The hub's part ends at `sent`/`queued`; agent `--ack` is local only (OQ-08). `expired` is a hub-side `deliveries.state`, never a send result.
- **View door**: a member session of the resolved tenant (FR-020, 010 FR-009). The stateless view token of OQ-16 was superseded and never built.
- **Reaction**: one member's one emoji on one message, hub metadata outside the signed `v:1` body (FR-033, rdb `0037`).

## Verification (2026-09-18, n=1 each)

Historical snapshot, kept for the record. Current values (sync 2026-09-25, tree `bbe04d26`): `grep -c 'HandleFunc' csi-spl-api/src/go/spool-hub-api/internal/hub/server.go` -> 25; `ls csi-spl-rdb/src/sql/postgres/spool-hub/*.sql | wc -l` -> 43; `/v1/view/*` exists (`internal/hub/view.go`); live Cloud Run on dev and prd per T023 (2026-09-23). Targeted re-run: `go test -count=1 -run 'TestViewAPI|TestViewDoorTokenFailsClosed|TestSessionDoor|TestHealthPaths|TestVersionBody|TestChannelMembershipRouting|TestWUIChannelPost|TestWUIPresence|TestTailStoredAndFollow|TestCrossBoxSendRecvAndResult|TestMirrorLocalSameBox|TestSearchAPI|TestFilesRoundTripAndTenantIsolation' ./internal/hub` -> ok (n=1, memory store, no Postgres).

| Check | Result |
|---|---|
| `bash csi-spl-api/src/bash/tests/run-all-tests.sh` on trunk `9f8f492` (Postgres 16 + fake-gcs via docker) | `ALL csi-spl-api TESTS PASSED` (smoke, hub Postgres gate, binary e2e, GCS gate — none skipped) |
| `ls csi-spl-rdb/src/sql/postgres/spool-hub/` | `0001_hub_core.sql 0002_channels.sql 0003_payment.sql`; e2e: `spool migrate applies 3 file(s); re-run is a no-op` |
| `grep -n 'HandleFunc' …/internal/hub/server.go` | `/healthz`, `/version`, `/v1/ws`, `POST/GET /v1/files`, `GET/POST/DELETE /v1/pins` — no REST send/recv, no `/v1/view` |
| `gcloud run services list --project=csi-spl-dev --account=$GCP_ACCOUNT` | `csi-spl-hub-dev`, image `spool-hub:0.1.0`, min/max scale 1/1, ingress `internal-and-cloud-load-balancing` |
| same for `csi-spl-prd` | `SERVICE_DISABLED` (Cloud Run API not enabled; 007 step 2) |
| `curl https://<dev run.app URL>/healthz` and `/version` | Google 404 (LB-only ingress, no LB yet: 007 step 10) |

## Success Criteria

- **SC-001**: The Milestone 1 demo (`SPEC-spool-milestones.md`) passes end to end with no browser and no GCP credentials on the boxes.
- **SC-002**: An unpinned box or a bad envelope `sig` is refused and absent from storage.
- **SC-003**: put-file → send → get-file across two boxes verifies sha256; no frame or notify payload holds bytes.
- **SC-004**: With the hub process stopped, same-box send/recv still succeeds from `$SPOOL_ROOT`; cross-box sends flush after restart.
- **SC-005**: A send to an offline box returns `delivery=queued` and is received after reconnect within TTL.
- **SC-006**: A grep of hub + CLI source shows no per-kind route, no hostname literal, and no private key or signed URL written to logs.
- **SC-007**: Two tenants with the same `box_id` and agent ids cannot read each other's messages or files.
- **SC-008** (M3 gate): the WUI renders a live thread using only `contracts/view-v1.md` + `GET /v1/files/{file_id}`, and a before/after dump of `deliveries` is identical.

## Assumptions

- 002 CLI/MCP and `v:1` schema are implemented first (or in parallel only for docs).
- 003 runs on in-memory store in unit tests and Postgres in integration/production; production M1 is Cloud Run + Cloud SQL Postgres + GCS.
- ysg-box adapter is a follow-on in that repo, not a task in this one.
- Product DNS is `<tenant>.spool-hub.ai` (owner decision); binaries read it from `$SPOOL_HUB_URL` / cnf and never bake it.
- Cloud Run min instances = 1 and **max instances = 1** in M1 (warm WS, single instance), both cnf-overridable. Boxes refresh pins on hello and on a cnf interval.

## Out of Scope

- Implementing or modifying ysg-box.
- Kafka, Pinbox, Slack-as-bus, token SSE on spool, MCP server per tmux window.
- Per-agent keys on the hub, per-agent IAM identities, per-agent object-store keys.
- Encrypt-to-recipient (the hub can read bodies).
- The WUI itself and human send/channel writes (Milestone 3, spec 005); payment (Milestone 2, spec 006). The **read** API the WUI needs is in scope (US7).

## Resolved decisions (formerly Open Questions)

All fifteen are closed. OQ-07/13/14 were resolved earlier by the owner; the other twelve by the ORC decision record of 2026-09-18, grounded in `../002-box-agent-messaging/contracts/trust-modes.md`, `SPEC-spool-milestones.md` and `SPEC-spool-identity-routing.md`.

- **OQ-01: Box API frozen?** — **Additive change, allowed; split ownership.** `delivery` already shipped in 002 (always `local`). `--to-box` / `to_box` are hub-only and belong to **003**, added with the envelope (trust-modes §2.1.5, §4–5). Unblocks T007.
- **OQ-02: REST message dialect?** — **Dropped.** Public **box** send/recv is WebSocket only; box-plane REST is files + pins only. (Sync 2026-09-25: the browser/admin plane has its own REST — view, channels, message edit/delete/reactions, members, auth, keys, checkout — listed with owners in `contracts/http-v1.md` §1. None of it is a send/recv dialect; wording ratification is owner question Q4.) `POST/GET /v1/messages` and `POST /v1/recv` are deleted from 003, and 006 T008–T010 must be rewritten to WS (trust-modes §1, §4, §7).
- **OQ-03: Envelope canonicalisation and replay.** — (a) The **sender resolves `to_box` locally** (from the synced pins/roster) and includes it **before** signing; the hub never mutates signed bytes. `sig = ed25519(jq -cS '{from_box,to_box,msg}')` with `to_box` present. An omitted `--to-box` is a CLI convenience only when the local roster makes it unambiguous — the CLI still fills it pre-sign; the hub 409s on ambiguity and fills nothing. The receiver re-verifies over the exact `{from_box,to_box,msg}`. (b) Hello is **challenge-response**: the hub issues a single-use nonce on connect; the box signs `{box_id, ts, nonce}`; `ts` skew window **±300 s**.
- **OQ-04: Live-tail transport (US4).** — **Frames on the existing WebSocket.** No SSE, no NATS in M1.
- **OQ-05: Multi-instance fan-out and reconnects.** — **`max-instances=1` for M1** (cnf-overridable), so every box socket terminates on one instance. The box reconnects on close/timeout with exponential backoff (cap ~30 s) and re-hellos; **last hello wins** evicts the stale socket. Cross-instance fan-out (`LISTEN/NOTIFY` or Pub/Sub) is post-M1.
- **OQ-06: Private-deploy IAM.** — **Not in M1.** Box auth is the Ed25519 box key on the WS hello, not OIDC. `boxes.iam_principal` is reserved, nullable and unused in M1.
- ~~**OQ-07: Tenant routing.**~~ **Resolved** by the owner (trunk `cdea288`, `SPEC-spool-milestones.md`): tenant from the **Host** header, `https://<tenant>.spool-hub.ai`, with the host from cnf/env only. Recorded in FR-015. **Superseded by 026** (owner, 2026-09-19): tenant from the identity, one api host.
- **OQ-08: Ack model.** — **The hub's responsibility ends at frame delivery** (`sent`/`queued`). No hub ack frame and no `acks` table in M1. `spool-recv --ack` archives **locally only**. A `result`/`reject` is an ordinary peer send (trust-modes §9).
- **OQ-09: `delivery` when the hub is down.** — **Add `pending`.** A cross-box send while the hub is unreachable → `delivery=pending` (held locally for flush; the hub never saw it), distinct from `queued` (hub stored, receiver offline). Send still exits `0`. `delivery` is now `local | sent | queued | pending`.
- **OQ-10: Box proof on `POST /v1/files`.** — **Short-lived WS-issued upload token.** The box proved its key at hello; the hub mints a capability token (TTL ~5 min, bound to `box_id` + tenant) for `POST /v1/files`. Anonymous PUT forbidden. Chosen over signed headers: no header replay window to specify.
- **OQ-11: "Text-only if policy allows".** — **A hub cnf flag**, `hub.allow_text_only_when_file_missing`, **default false**. By default a send referencing a `file_id` the hub does not hold is refused (`400 missing_file`); a tenant/deploy opts in via cnf.
- **OQ-12: Notify subjects.** — **N/A in M1** (WS frames only; no pub/sub). Deferred with NATS; if revived, subject = `tenant.<tenant>.box.<box_id>.inbox`.
- ~~**OQ-13: Hub queue TTL vs Postgres retention.**~~ **Resolved**: 7-day TTL with max 1,000 queued messages per offline box; older/excess queued rows become `deliveries.state = expired` (a hub row state, not a send-result `delivery`). Tiered retention: `#alerts` purged after 7 days, task threads and every other channel kept 90 days (cnf-configurable per plan). **Amended 2026-12-14** (owner HUM-10, t1 289e549c, msg 8cc3b93b: "B — Longer, e.g. 90 days, #alerts 7 days"): 90 days, was 30. A message's expiry is stamped when the hub receives it, so one received before the new value went live keeps its 30 days. Numbers and cnf keys: `contracts/limits.md`.
- ~~**OQ-14: Local-mode `sig` in the 002 build.**~~ **Resolved** (commit `90786cd` / `2bbe68e`): local mode strictly omits `sig`; local mail is unsigned with POSIX filesystem permissions.
- **OQ-15: Who owns flush?** — **Box-side `internal/hubclient`**, not the server-side `internal/hub`. 004 T010 (`internal/flush`) aligns to `internal/hubclient`; 003 T019 is correct.

- **OQ-16: Viewer door (US7).** — **RESOLVED 2026-09-19 (owner): superseded by the session door** (010 FR-009; prd `SPOOL_HUB_VIEW_DOOR=session`, T033 closed unbuilt). Original proposal: Proposed: a stateless view token signed by the tenant **root** key over `jq -cS '{exp,scope,tenant}'`, minted offline (`spool hub-view-token`), verified against `tenants.root_pubkey`, TTL ≤ cnf `hub.view_token_max_ttl` (12 h). M3 social-auth sessions become a second door for the same endpoints. Alternative: wait for social auth and ship no interim door (the viewer then cannot run before M3). T033 is superseded (never built).

- **OQ-W1: Where does `channel` live?** (asked in 005, 2026-09-18) — **Resolved 2026-09-19 (WIRE lane, recommended option implemented; owner may overturn via ORC)**: (a) *chosen*: a **hub-envelope field** beside `to_box`, optional, signed when present, persisted to `messages.channel`; absent = DM. (b) rejected: a 002 `v:1` amendment (v:1 is frozen; every box would need a schema bump). (c) rejected: drop channels from M3. The same decision carries `parent_task_id`, and settles 005 G3 / gap-analysis G5: threads stay keyed by `task_id`; `parent_task_id` links child tasks only (`contracts/channels-v1.md` §0).
- **OQ-CH1..3** (channel creators, read-state home, `general` alias lifetime) — recommended defaults implemented, awaiting owner ratification (`contracts/channels-v1.md` §8 carries the evidence). Listed as Q2 below.

## Open owner questions (sync 2026-09-25)

- **Q1 — token door: keep or remove.** `SPOOL_HUB_VIEW_DOOR=token` is still the config default (`internal/config/config.go:254` `envDefault:"token"`, `internal/hub/view.go:25`). It builds no token and admits only a member session without credentialed CORS. Options: (a) keep it as the fail-closed default for an env that names no door; (b) remove the mode and default to `session`.
- **Q2 — ratify OQ-CH1..3.** CH1: humans create channels through the view door **and** RBAC `channels.manage` (`internal/hub/channels.go:325`, spec 025); boxes cannot (`grep -rn channel_create csi-spl-api/src/go/spool-hub-api --include=*.go` -> 0). CH2: read state is client-held `read=` cursors (`internal/hub/view.go:259`), no hub column. CH3: `general` is still accepted (`internal/store/channels.go:20` `ChannelGeneralAlias`); no end release is set.
- **Q3 — reactions owner.** FR-033 documents the implemented behaviour (`374a36e0`). No spec owned it before this sync. Options: (a) stay in 003; (b) move to 032 (message edit) or a new spec.
- **Q4 — canon wording.** Ratify the split: box plane WebSocket-only (OQ-02 unchanged), browser/admin plane REST (`contracts/http-v1.md` §1).

### Clarifications (implementation, 2026-09-18)

- **Hello `role`**: `box` (the session socket: receives `recv` frames, announces the roster, subject to last-hello-wins) or `cli` (a one-shot sender; never receives, never evicts). Without it every CLI send would evict the box daemon. `contracts/http-v1.md` §2.2.
- **DDL home**: `csi-spl-rdb/src/sql/postgres/spool-hub/*.sql`, applied by `spool migrate` (`data-model.md`).
- **Follow-up (parked)**: `msg.ValidID` must reject the `BOX-` prefix (identity-routing).

History: 0.9.0 (2026-12-14, SPL-7921) OQ-13 amended: channels and task threads 90 days, `#alerts` 7 days (owner msg 8cc3b93b).

<!-- version: 0.9.0 · updated: 2026-12-14 · last-edit: 2026-12-14T05:04:44Z -->
