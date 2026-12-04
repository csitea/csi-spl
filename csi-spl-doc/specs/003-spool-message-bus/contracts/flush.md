# Contract: Dual-write and flush

Feature: `003` / `006`  
Binding: `../../002-box-agent-messaging/contracts/trust-modes.md` §6

## 1. `spool-send` when hub URL is set

1. Write sender `outbox/`.
2. If same-box (`$SPOOL_ROOT/<to>/` exists and `to_box` is this box or omitted
   unambiguously): write recipient `inbox/`.
3. Decide hub send:
   - cross-box → always
   - same-box → **skip** unless `$SPOOL_MIRROR_LOCAL` is `1`/`true`
4. If hub send: upload files (REST, WS-issued upload token) if needed, then
   the WS envelope (`from_box`, `to_box`, inner `v:1`, box `sig`). `to_box` is
   resolved **on the box** before signing (explicit `--to-box`, else the
   cached tenant roster `$SPOOL_ROOT/.hub/roster.json`); the hub never fills
   it (OQ-03).

`$SPOOL_MIRROR_LOCAL` default unset = false. Illegal values fail-fast.

If step 4 fails after 1–2 because the hub is unreachable: keep the **signed
envelope** as pending-flush (`$SPOOL_ROOT/.hub/pending/<msg_id>.json`),
**only if** a hub send was required, and report `delivery=pending` with exit
`0` (OQ-09). Same-box without mirror never flushes.

`delivery` values (trust-modes §8, extended by OQ-09):

| value | meaning |
|---|---|
| `local` | same-box, hub skipped |
| `sent` | hub pushed the frame to a live `to_box` socket |
| `queued` | hub stored it; the receiving box is offline (7-day TTL) |
| `pending` | the hub was unreachable; the box holds it for flush (the hub never saw it) |

No hub URL: stop after step 2.

If the hub REFUSES the cross-box send with a 4xx whose error frame names this
`msg_id` (e.g. `dm_not_blocker`, `duplicate_to_human`, `unknown_channel`),
nothing was stored: the envelope goes to `$SPOOL_ROOT/.hub/rejected/` with its
`.reason`, and the step 1 `outbox/` copy is removed, so `spool tail` shows only
what was sent (SPL-7217: prd 2026-12-03, four refused desk posts read as
delivered in the tail and were posted again). A refusal that names no `msg_id`
(it may answer another request while this one was stored, SPL-5644), a 5xx and
an unreachable hub keep the copy. A same-box send keeps it too: its inbox
write is the delivery.

Whatever is in `rejected/`, the tail reads it as not stored (SPL-7230): a
copy kept above, or left by a refusal on a later flush (section 2), or by one
from before SPL-7217. `spool tail` and the MCP `spool_tail` print its line as
`REFUSED <token>: <body>`, the token from its `.reason` (`local` when the box
gave up without a hub answer). `--json` (`json=true`) leaves it out, since a
v:1 line cannot carry the mark. A post the hub has not answered yet (still in
`pending/`) keeps its plain line.

## 2. Flush

Walk `$SPOOL_ROOT/.hub/pending/` only, oldest first. Send the stored
envelope bytes as they are: do not re-sign, do not change `ts` or `to_box`.
Idempotent on the hub by `msg_id`. Success (`sent`/`queued`) removes the
pending file. 400/verify → move it to `$SPOOL_ROOT/.hub/rejected/`, stop,
exit 78. Network/5xx → keep it and back off.

Flush runs on every accepted hello: the box daemon (`spool hub-run`) after each
(re)connect, and the one-shot `spool hub-sync`. Reconnect backoff is
exponential, 1 s doubling to a **30 s** cap with jitter; last hello wins
(`./http-v1.md` §2.6).

### 2.1 Queue depth and flush health (SPL-2165)

The pending dir is the box's fallback queue: what a send leaves there while
the hub is unreachable. It says how it is doing in three places, all box-side
(`internal/hubclient/queue_health.go`):

| where | what |
|---|---|
| `$SPOOL_ROOT/.hub/flush-last.json` | every flush leaves `{at, flushed, left, error}`; a flush that moved something logs `fallback queue flushed`, one that stopped logs `fallback queue flush stopped` (WARN) |
| `spool hub-queue` | prints `{box, at, depth, oldest_at, oldest_age_s, rejected, warn_after_s, warn, last_flush}` from disk, with the sidecar up or down; exit 3 when `warn` |
| the `spool hub-run` log | one `fallback queue` line every `$SPOOL_QUEUE_LOG_EVERY`, also while the hub is down; WARN once the oldest entry is `$SPOOL_QUEUE_WARN_AFTER` old |

The age is the oldest pending file's time, i.e. when this box queued it.
`rejected` counts `rejected/*.json`, the envelopes that will never be sent.
Both durations come from cnf `env.box.fallback_queue`
(`log_every_minutes`, `warn_after_minutes`), passed by `do_spl_desk_up`;
unset or 0 turns the line or the WARN off. The code carries no default.

## 3. Recv

`spool-recv` reads the local inbox only (unchanged 002 verb). The box session
socket writes each verified `recv` frame into `$SPOOL_ROOT/<to>/inbox/`; a
frame whose `msg_id` is already in that agent's inbox or archive is not
written twice. `--ack` archives locally; nothing is reported to the hub
(OQ-08).

## 4. Where it runs

Flush is a **box-side** function in `internal/hubclient` (OQ-15). It is not a
hub handler, and 004 T010 (`internal/flush`) is aligned to the same package.
Because the sender fills `to_box` before signing (OQ-03), a flush replays the
exact signed bytes.

Spec mapping: FR-008, FR-009, FR-010 (`../spec.md`).

<!-- version: 0.5.0 · updated: 2026-12-03 · last-edit: 2026-12-03T19:30:00Z -->
