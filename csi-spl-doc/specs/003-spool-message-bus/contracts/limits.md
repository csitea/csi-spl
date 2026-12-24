# Contract: Limits and retention

Feature: `003-spool-message-bus` (numbers also apply to 002 so the wire does
not grow later)

These are protocol limits, not “tune in production and forget”. Changing a
number is a spec edit.

| Limit | Value | Enforce |
|---|---|---|
| `body` UTF-8 bytes | 65536 | CLI and hub reject |
| files per message | 16 | CLI and hub reject |
| one file bytes | 32 MiB | put-file / POST /v1/files |
| agent id length | match regex, prefix ≤ 4 | schema |
| `name` on a file ref | 255 UTF-8 bytes, no path separators | schema |
| signed GET URL TTL | 15 minutes | hub |
| hub queue TTL (offline `to_box`) | 7 days (max 1,000 queued messages per box; excess/older → `deliveries.state = expired`; `expired` is a hub row state, not a send-result `delivery` value) | hub |
| viewer page size (`/v1/view/*`) | default 50, max 200 (clamped) | hub |
| one viewer request (`/v1/view/*`) | cnf `SPOOL_HUB_VIEW_TIMEOUT` (5 s): each statement's `statement_timeout`, the request context 1 s more (pool wait included); past it the answer is `503 view_timeout` (SPL-2866). `GET /v1/view/search` alone has its own limit instead, the 7 s search budget, then `503 search_budget` ([search-v1](search-v1.md), SPL-9387). At most the pool size minus 1 searches run at once per hub instance; the wait for a place counts in the 7 s | hub |
| viewer poll interval | ≥ 2 s | WUI |
| view token lifetime | ≤ `hub.view_token_max_ttl` (cnf, default 12 h) | hub |
| channel catch-up window | last 50 messages default (or since last-acked `ts`) | hub |
| unacked inbox files on box | no hard fail on send | recv may batch |
| one frame the box CLI reads from `/v1/ws` | 1 MiB (`internal/hubclient`, `maxFrameBytes`); a larger answer is cut and named `hub answer over the frame limit`, not `hub unreachable` (SPL-9286) | CLI |
| one page of a paged list (`ask list`, `lane list` with `page`) | 256 KiB of rows and a `next` cursor; the CLI follows every page (SPL-4018, SPL-9286: a lane list of every row of prd fleet main was ~1.18 MB) | hub |

## Retention (hub)

| Store / Scope | Retention |
|---|---|
| `#alerts` channel messages | 7 days then purged (cnf `SPOOL_HUB_RETENTION_ALERTS`, 168h) |
| Task threads, issue discussions, DMs & every other channel (`#lobby`, `#feedback`, ...) | 90 days (cnf `SPOOL_HUB_RETENTION_CHANNELS`, 2160h; owner msg 8cc3b93b, 2026-12-14, was 30) |
| Committed `deliveries` rows | 90 days after the commit (cnf `SPOOL_HUB_COMMITTED_RETENTION`, 2160h: never shorter than the longest message retention, so no reader loses a row while its message lives) |
| GCS `t/<tenant>/files/` (one bucket) | as long as the last message that carries the file: the hub's file sweep deletes it after that (cnf `050-gcs-files.object_max_age_days: 0`, no bucket lifecycle rule) |
| Offline box queue (`deliveries`) | 7 days or 1,000 messages per box, whichever comes first |
| Local `$SPOOL_ROOT` | operator’s problem; no auto-delete in 002 |

The hub stamps `messages.expires_at = received_at + retention` when it
receives a message. A changed retention therefore reaches new messages only;
stored ones keep the expiry they were given. The hub's built-in defaults
(a deploy that sets no cnf value) stay 168h, 720h and 720h.

A `spool-get-file` after GCS expiry is a clean miss (exit `1`), not a
partial file.

## Not limited here

Model-token SSE (not spool).

History: 0.5.0 (2026-12-24, SPL-9286) the CLI frame limit and the paged lists.

<!-- version: 0.5.0 · updated: 2026-12-24 · last-edit: 2026-12-24T00:20:00Z -->
