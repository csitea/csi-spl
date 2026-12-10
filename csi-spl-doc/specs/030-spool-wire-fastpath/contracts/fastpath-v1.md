# fastpath-v1 — hello capability negotiation and the paths it enables

**Version**: 0.2.0 · spec `030-spool-wire-fastpath` · extends 003
`contracts/http-v1.md` §2.2 (hello) and §2.3 (welcome).

> **STATUS: `caps` is DEFINED HERE BUT NOT YET CARRIED ON THE WIRE.**
> `wire.Frame` has no `caps` field and the hub neither reads nor sends one
> (`grep -n '"caps"' internal/wire/wire.go` → no match). Nothing negotiates
> capabilities today, and nothing needs to: **FP-2, the only fast path 030
> shipped, requires no agreement with the hub at all.** It is box-local —
> the CLI hands its envelope to a sidecar on the same machine, which writes
> the identical bytes on a socket the hub already accepted. The hub cannot
> tell the two paths apart, so there is nothing to negotiate; the CLI
> "negotiates" by finding a local listener or not, and falls back by dialling.
>
> This contract exists because the NEXT fast path or capability-gated box frame
> may not have that property, and because an unsigned hello field is the
> cheapest safe vehicle when one does. **Whoever needs it implements §1–§2
> then** — and should not assume a deployed hub understands `caps` before that.
> [Spec 195](../../195-message-revoke/spec.md) (build rows T5 and T4) is the
> first planned consumer, introducing token `revoke` (§3, §3.1).

This contract adds **one optional, unsigned field** (`caps`) to `hello` and
`welcome` for capability negotiation. Fast-path capabilities add no new message
semantics (they change only how or when a stored message is carried); §3.1 adds
two cap-gated box frames (`revoke`, `revoke_ack`) that carry local revocation
effects.

## 1. The field

```
caps: ["<token>", ...]     // sorted, short lowercase tokens, optional
```

On `hello` it is what the CLIENT can do. On `welcome` it is what the HUB can
do. Both are optional.

**It is not covered by any signature.** `wire.HelloPayload` remains
`jq -cS '{box_id,nonce,ts}'`, exactly as 020 left `msg_versions` outside it. A
peer that adds `caps` produces a byte-identical hello signature to one that does
not, so no deployed verifier changes behaviour.

## 2. Rules

1. **Absent or empty = pre-030.** The peer MUST be treated exactly as it is
   treated today. This is the mixed-fleet rule of 020 `migration.md` §3, and it
   is what keeps every already-deployed box and browser working.
2. **Unknown tokens are ignored**, never an error, in both directions. A newer
   client may therefore announce tokens an older hub has never heard of, and an
   older hub's silence is a valid answer.
3. **A fast path is used only when BOTH sides name it.** The intersection of the
   two `caps` lists decides; anything outside it uses the old path. For a
   hub-to-box frame that an older box sidecar cannot ignore (such as `revoke`,
   §3.1), the client announces the token in `hello.caps` and the hub gates frame
   delivery on that announcement; an older hub ignores the unknown token (Rule 2).
4. **No capability changes what a message IS.** The envelope, the inner object,
   the canonical bytes and every signature are identical on both paths (spec
   FR-006). A capability may change only *which connection* carries it, *when*
   it is carried, or *what else is carried alongside*.
5. **Withdrawing a token is a rollback**, and takes effect on the next hello.
   No redeploy of the peer, no stored data touched.

## 3. Tokens

| token | side | meaning |
|---|---|---|
| `submit` | client | *Reserved, not emitted.* This box runs a local submit listener: its CLI hands outbound envelopes to the sidecar's warm hub session instead of dialling a new `role=cli` socket (spec FP-2). Purely box-local — the hub never sees the difference, which is exactly why FP-2 ships without sending this token. It is listed so a later reader knows the name is taken and why it was not needed. |
| `revoke` | client (`role=box` hello) | *Planned* ([spec 195](../../195-message-revoke/spec.md) §4.3, D4, build rows T5 and T4). This box sidecar handles `revoke` frames on `/v1/ws` and sends `revoke_ack` (§3.1). Wire field: `Caps []string` (`json:"caps,omitempty"`) on `wire.Frame`, next to `MsgVersions`, outside `wire.HelloPayload`. The hub sends a `revoke` frame only to a `role=box` session whose `hello` announced `"revoke"` in `caps`; an older sidecar without it routes unknown frame types into its bounded `s.replies` channel (buffer 64) and would stall if sent unasked frames. Control: a box without `"revoke"` in `caps` receives no `revoke` frame and its `box_revokes` rows stay `queued`. |

A token is added to this table by the spec that introduces it, together with
the control that proves an old peer still works without it.

### 3.1 `revoke` and `revoke_ack` frames (Planned, [spec 195](../../195-message-revoke/spec.md) §4.3)

Extends [http-v1.md](../../003-spool-message-bus/contracts/http-v1.md) §2.1
(frames 16 and 17) and §2.2 (hello drain). Gated strictly on `"revoke"` in the
box's `hello.caps` (D4).

**Hub → box (`revoke`):**

```json
{ "type": "revoke", "revoke_id": "<uuid>",
  "msg_ids": ["<uuid>"], "task_ids": ["<uuid>"] }
```

- Written first by the hub as `box_revokes` rows (`state: "queued"`, PK
  `(tenant_id, revoke_id, to_box)`) for every box that holds a delivery of any
  revoked row (`deliveries`) or is an end (`from_box` / `to_box`).
- Pushed at once to any connected `role=box` session that announced `"revoke"`
  in `caps`; on reconnect (`hello`), the hub drains that box's `queued` rows
  oldest-first after `QueuedFor` (after the queued `recv` frames).
- A box whose session did not announce `"revoke"` gets no frame; its
  `box_revokes` rows stay `queued` until it reconnects with the cap, and the
  revoke walker flags its copies as `box sidecar too old`.
- `readLoop` never forwards `revoke` to `s.replies`; instead it enqueues the
  frame for a per-session worker (`drainRevokes`, FIFO, off `readLoop` so
  keepalive pongs are never stalled by disk scans). The worker moves every
  local file of each listed `msg_id` across `inbox`, `archive`, `outbox`,
  `FleetRoot`, and `.retired/` to `<root>/<id>/revoked/<subdir>/<file>` (or
  `<root>/.retired/<entry>/revoked/<subdir>/<file>`, spec 195 D5), and sends
  `revoke_ack` only after the move succeeds on a live session. Because the
  move runs off `readLoop`, there is a short window — the duration of the
  scan — in which a subsequent `REVOKED` notice can land in an agent's inbox
  before the move ends. Local readers (`spool recv`, `spool tail`, the agent
  hook, `agent-inbox.sh`) skip `revoked/`.

**Box → hub (`revoke_ack`):**

```json
{ "type": "revoke_ack", "revoke_id": "<uuid>" }
```

- Sent once the local move for `revoke_id` is complete.
- The hub updates that box's `box_revokes` row from `queued` to `sent`
  (stamping `sent_at`).
- A revoke is final (spec 195 D2): there is no `op` field and no unrevoke
  frame.

## 4. What is deliberately NOT here

- **No binary or length-prefixed frame.** Measured 2026-09-21 (spec §0): the
  whole in-process protocol — canonicalise, sign, verify, encode, decode — costs
  ~0.26 ms for an interactive line against a 61.5 ms round trip. A binary frame
  would put the canonical signing bytes at risk to save ~0.4 % of one hop.
- **No change to the message envelope.** `v:1` is frozen (002); `v:2` readers
  are as 020 deployed them.
- **No new fetch.** Both sockets already push the full body; there is no
  notify-then-fetch here to collapse.
