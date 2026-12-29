# The desk's new-topic lease gate

SPL-3520, grade fix C (owner HUM-10, t1 99ffa592, answer msg ce2045be).
The grounds are in [the grok dispatch grade](grok-dispatch-grade-2026-10-25.md),
section 5: a seat outside the lease wrote 14 first replies, and three graded
cases had two seats answering the same post.

## 1. The rule it enforces

The routing rule is in [fleet roles](SPEC-spool-fleet-roles.md), section 3.
A new topic belongs to the dispatch lease holder, and the first agent reply in
a topic makes its author the topic's owner. Until now that rule was a prompt
habit. Now `do_spl_desk_reply` enforces it.

## 2. What the desk refuses

For every vendor, `do_spl_desk_reply` refuses the **first** agent reply in a
topic. It exits 8, sends nothing, and the FATAL names the lease holder to
leave the post to or send the answer to. The reply goes through when the seat
is one of these:

| the seat | how the desk knows |
|---|---|
| the dispatch lease holder, right now | `<spool root>/dispatch/lease`, `<ID>[@<box>]`. The box must match `LEASE_MACHINE`, else `lease.conf`, else this machine's desk box id |
| the orchestrator lease holder (the 3-minute backstop, which then owns the topic) | `<spool root>/dispatch/lease.orch` |
| a workspace seat in its own workspace | this box is claimed by the reply's workspace (spec 108 3.5, `spl_box_ws_claim`) |
| a channel seat of the topic's channel | its brief `<spool root>/<id>/lifetime/brief.md` has `Channel: <tenant> #<channel>` (SPL-3500), and the topic was posted in that channel (`spool hub-tail --with-channel`). A spool binary without that flag: the tenant alone is matched |
| a seat the human addressed | a human post in the topic is a DM to it, or names it (`@<id>`) |

**A sole-seat channel comes first** (SPL-3542). When the channel-rules map
(`$SPOOL_CHANNEL_RULES_MAP`, default `<spool root>/channel-rules.tsv`) names
the topic's channel a sole seat (column 6, `<id>@<box>`, read with
`cr_sole_seat`), only that seat posts the first reply there. The table above
does not apply: the dispatch and orchestrator lease holders are refused too,
and the FATAL names the sole seat to send the answer to. A column 6 that is
not `<id>@<box>`, or a topic that cannot be read while the map exists:
refused (fail closed). A spool binary without `hub-tail --with-channel`
cannot name the topic's channel: the rule is skipped with a WARN. A tree
without `cr_sole_seat` (before SPL-3542 lands) skips it silently.

A reply that is not the first is never refused here. That covers the topic's
owner answering again, and anyone after an agent has already answered.

### 2.1 A second seat on the same human post (SPL-5932)

The table above gates only the first reply in a topic. On 2026-11-18, in t1
topic 035cb09e, one owner post got two contradicting answers 47 s apart
(c-002 at 12:16:08Z, c-003 at 12:16:55Z). Both seats had answered in that
topic before, so neither reply was a first one and neither was gated.

So `do_spl_desk_reply` also refuses a reply (exit 10, nothing sent) when,
since the topic's newest human (`HUM-*`) post, another seat has already
posted, unless:

- the seat holds the dispatch lease right now (`<spool root>/dispatch/lease`,
  read as in the table above), or
- that human post is a DM to the seat or names it (`@<id>`).

The FATAL names the seat that answered, its message id and the holder to
send the answer to. The check runs after the first-reply gate and before the
human-to-human gate (exit 9), and it is independent of the first-reply rules:

- The orchestrator lease holder, a workspace seat, a channel seat and a sole
  seat pass the first-reply gate, but not this check: one human post gets
  one seat's answer, and only the holder or the addressed seat adds another.
- The holder may still reply after a standby seat that was finishing the
  message in hand.
- The seat's own earlier answer, a responder's (`RSP-*`) and a guest's
  (`GST-*`) post are no other seat's answer. A newer human post opens the
  topic again.
- A seat placed on the topic is never a second seat there (SPL-7544): its
  brief (`<spool root>/<id>/lifetime/brief.md`) has a top-level `Topic:` or
  `Discussion:` line (markdown bold allowed) whose value starts with the
  topic's full id, or with its first 8 hex as a whole word. Two seats placed
  on one topic may each answer. A quoted (`> `) or bulleted (`- `) line, a
  `none` value, an id further on the line or another id with the same 8 hex
  places no seat.
- For a seat that is not a role seat (`SPL_ROLE_SEAT_RX`, `[acgmoqu]-00[1-3]`),
  a role seat's take line (`Taken by ...: ... I post the result here.`) is no
  seat's answer; a role seat's real answer is. Between role seats a take
  line still counts. Why: c-001 finding 5cb9010c, 2026-12-08: in a customer
  channel topic with two seats placed on it, the orchestrator's take line and
  each relay after it refused both seats 4 times, for owner posts newer than
  the take line too.
- No lease file, or a lease that names no holder: no check, as above. A
  topic the box cannot read: a WARN, and the reply goes.
- The read is the seat's own desk box (`hub-tail --json`), so another
  machine's seat's answer is not seen (section 3).

### 2.2 Starting jobs and taking posts: only the seat that holds its role (SPL-9992)

Owner HUM-10, t1 75e345ae, answer 2e63ead1. `do_spl_spawn_enqueue` and
`do_spl_take` call `spl_role_holder_gate` first. The switch is cnf
`env.box.role_holder_gate`, `off` until it is turned on for the fleet.

| caller, with no lease that names it on this box and is at most 180 s old | enqueue | take |
|---|---|---|
| dispatcher (002, 003) | refused | refused |
| orchestrator (001), a row pinned to no box or to its own | passes | refused |
| orchestrator (001), a row pinned to another box | refused | refused |
| a lane, a human, a cron job (review GO, land train, placer) | not asked | not asked |

- The caller is its proven id, the tmux window it runs in, never `ASK_BY` or
  `DESK_AGENT`. The dispatch and the orch lease both count.
- A refusal is one FATAL line that names the holder and the age of the lease;
  nothing is queued or posted. Switch off, or no lease file: one INFO line.
- The lease is read once, at the start: a role that moves during the call, or
  before a deferred take line is posted, does not stop it.
- Not covered: `do_spl_spawn_group_put`, which queues through its own path.
- Test: `csi-spl-orc/src/bash/tests/spl-role-holder-gate.tst.sh`.

## 3. Edges

- The topic is read from the seat's own desk box (`spool hub-tail`), and the
  hub gives a box only the messages it sent or was sent. A reply made from
  another machine's box is not in that read. On 2026-10-30 (topic
  63674838) this refused the routed seat twice: the dispatch holder had taken
  the topic from the other box. So when the box's own read shows no agent
  post and no human addressing the seat, the gate asks the hub for one more
  number, `spool hub-tail --task <id> --agent-count` (SPL-4444). It is the
  count of the topic's agent posts from every box: not a person's, not the
  responder's, not a guest's. One or more means the reply is not the first.
  The hub answers it for a topic the box holds something of, as it does
  for `hub-rsp`, and for a channel topic the box may carry: a channel that
  is not hidden, whose agents hear, whose box pins admit the box, and a
  topic in no private scope (SPL-8216). Before SPL-8216 only the first
  door was open, so a desk box that was never sent anything of the topic
  read 0 in exactly the case the gate asks: t1 457d4cd2, 2026-12-16, a
  desk box read 0 at 16:23Z although c-002 had answered there 5 times from
  another box. A DM topic still needs the first door. It sends a count, never the
  posts. A count that cannot be
  read means the reply is treated as the first, and it is refused with a
  WARN. That covers a hub down, an older hub and an older spool binary.
- A `RSP-*` responder post is not an agent reply.
- No lease file (a box without dispatchers): no gate. A lease that names no
  holder: no gate, with a WARN.
- A `hub-tail` that fails: refused. The seat is not the holder, and the holder
  can answer.
- `do_spl_take` posts its take line through `do_spl_desk_reply`, so a take by
  a seat that may not take the topic is refused the same way.

## 4. Code and test

- Gate: `csi-spl-orc/lib/bash/funcs/spl-desk-lease-gate.func.sh`
  (`spl_desk_lease_gate`), one call in `do_spl_desk_reply` right after the
  conversation is chosen; the second-seat check
  (`spl_desk_second_seat_gate`, section 2.1) is the next call.
- Test: `csi-spl-orc/src/bash/tests/desk-reply-lease-gate.tst.sh`. 59 cases.
  With the gate call removed, 7 of the first 16 fail. With the sole-seat
  block removed, 6 of the 11 SPL-3542 cases fail. With the old tenant-only
  channel match, 1 of them fails. With the old gate (no hub count), 5 of the
  7 SPL-4444 cases fail. With the second-seat call removed, 4 of the 11
  SPL-5932 cases fail: the non-holder's answer is sent. On the SPL-5932
  gate alone, 6 of the first 13 SPL-7544 cases fail; without the `Topic:` /
  `Discussion:` rule, 3 of them (the seats placed on the topic, after a
  relay). On
  the first SPL-7544 gate (1c63261ea1, R7 a-722 FAIL), 6 of the 7 R7
  controls fail: the role seat's real answer and 5 brief lines that do not
  place a seat. With a space-only class after the colon (R7 N1), the
  `Topic:<tab><id>` case fails: 1 of the 14.
- The hub count: `onTailCount` in `csi-spl-api/src/go/spool-hub-api/internal/hub/ws.go`
  (an `agent_count` tail frame), the client's `Session.AgentCount`, and the
  `hub-tail --agent-count` flag. Its test is `internal/hub/agent_count_test.go`.
  Another box's agent post is counted, the box's own tail still holds only its
  share, and `rsp_count` is unchanged. A box that holds nothing of a DM
  topic reads 0, and a frame asking both counts is refused. The channel
  door is `countDoorOpen` (`internal/hub/tail_count_door.go`), its test
  `internal/hub/agent_count_channel_test.go`: a box holding nothing of an
  unpinned channel's topic reads both agents' posts; a channel pinned to
  other boxes, a topic in a private scope and `rsp_count` read 0.
