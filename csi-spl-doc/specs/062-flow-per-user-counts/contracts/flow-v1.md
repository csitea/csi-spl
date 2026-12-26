# flow-v1: the per-member Flow (spec 062, frozen contract)

Status: **frozen** for lanes L3 (hub) and L4 (WUI). A change needs both lanes.
It refines spec 062 sections 3.2 and 4.2; where they differ, this file wins.

## 1. Who gets events

- Only members with a human seat (`HUM-<n>`, `GST-<n>`). Agents get none (Q5).
- Never for the member's own line, nor a line they typed at a terminal (`typed_by`).
- Never for a line the member cannot read (the read door: a DM by its two
  ends, a created channel by its member list). The door is applied again on
  every read, so a member removed from a channel stops counting its events.
- One event per (member, message). Kind precedence: `mention` > `poke` > `dm` > `reply`.

| kind | when |
|---|---|
| `mention` | the body names `@X` / `@X@<box>` (the WUI `MENTION_RE` grammar), or a channel line's `to` is X |
| `poke` | a poke DM to X (`<ID> needs you in <url>/t/<task_id>: "...`, or `<url>/issues?issue=<KEY>` for the issue's discussion task, SPL-7376) when X has no `mention` event in `<task_id>` yet; with one, the poke folds in and writes **no** event |
| `dm` | a DM whose `to` is X |
| `reply` | a line in a thread X watches (X posted in it, was mentioned in it, or was its `to`) |

## 2. GET /v1/view/flow

Signed-in member session only (403 `forbidden` otherwise, as `/v1/me/reads`).

| query | meaning |
|---|---|
| `limit` | 1..50, default 30 |
| `before` | the `cursor` of the last event of the previous page (opaque) |
| `kind` | `mention` (includes `poke`), `reply` or `dm`; absent = all |
| `counts_only=true` | answer `{counts, unread, keys}` only |
| `member` | additive (spec 130 section 3.1, Q3): the Flow of that HUM-* member or agent `<id>@<box>` of the session's workspace; absent or the reader = the reader's. 404 `not_member` for any other id; 403 for a guest or demo reader, and for any read of someone else while a box of the workspace is locked to someone other than the reader. Read-only: no mark moves. |

```json
{
  "events": [],
  "next": "",
  "counts": {"mention": 2, "reply": 5, "dm": 1, "total": 8, "channels": 7, "dms": 1},
  "unread": {"mention": 3, "reply": 9, "dm": 1, "total": 13, "channels": 11, "dms": 2},
  "keys": {"ch:lobby": 11, "dm:c-034@box-a": 2, "t:<task_id>": 13}
}
```

- `events` is newest first. `next` is `""` on the last page.
- `counts` = **unseen and unread**, the badge: newer than the `f:seen` mark
  AND not covered by a mark (section 3). It drops to 0 when the pane opens.
- `unread` = **unread regardless of `f:seen`**: the in-pane chips.
- `mention` counts include `poke`. `total` = `mention + reply + dm`.
- `channels` + `dms` = `total` again, split by where the line is (a channel
  line / a DM). The WUI shows `unread.channels` and `unread.dms` as the red
  numbers on the Channels and Direct messages tabs (owner, t1 f4e6c677: new
  messages only in the discussions the member takes part in). Additive: an
  older hub omits them and the tabs keep their pip.
- `keys` = `unread` per sidebar row (owner, t1 77540e6f: a section's total
  is the sum of its rows). Every unread line counts once under its place,
  `ch:<channel>` or `dm:<peer>` (the sender as the sidebar labels it,
  `<id>@<box>`), and once under its topic, `t:<task_id>`. A channel row and
  a topic card count every unread line of a channel the member can read,
  as the channel view does, also the lines that concern nobody in
  particular (a new topic that names no one, a reply in a topic the member
  opened but does not watch; SPL-2837, bug round 3 row 03); the
  `counts`/`unread` badges still count only the member's own events. So the
  `dm:` keys sum to `unread.dms`, while the `ch:` keys are at least
  `unread.channels`. The WUI draws each row's badge and each section's
  number from `keys` alone; a `dm:` key with no listed peer gets a row.
  A line in `issues` is in `keys` only when its text tags the member,
  `@<id>` (SPL-9453, owner t1 9ae1bc6e); its Flow event still counts in
  `counts` and `unread`, so `ch:issues` may be below its share of
  `unread.channels`.
  Only keys > 0; `{}` when nothing is unread. Additive: an older hub omits it.
- `kind` filters `events` only; `counts`, `unread` and `keys` are always the whole flow.
- Expired events (the message's `expires_at`) are never listed or counted.
- A box owner lock cuts the reader's own Flow (spec 130 section 3.1): a
  line whose message's `from_box` or `to_box` is a box locked to someone
  other than the reader is never listed (in `events` or, with `fold=day`,
  `lines`) nor counted in `counts`, `unread` or `keys`. The `flow` frame
  (section 4) is cut the same way.

### 2.1 Event (the thin entry, no `env`)

| field | type | note |
|---|---|---|
| `msg_id` | string | |
| `cursor` | string | for `before=` |
| `received_at` | RFC 3339 | |
| `kind` | `mention` \| `poke` \| `dm` \| `reply` | |
| `unread` | bool | false once a mark covers it |
| `from`, `from_box` | string | |
| `to`, `to_box` | string | `""` when none |
| `typed_by` | string | omitted when empty |
| `channel` | string \| null | null = a DM |
| `task_id` | string | |
| `parent_task_id` | string | omitted for a root topic |
| `text` | string | the body, whitespace folded, at most 90 characters (a cut ends in `…`) |
| `files` | int | attachment count |

## 3. Marks (PUT /v1/me/reads, the existing route)

- `f:seen` `{ts}`: the member opened the Flow pane. Forward-only like every mark.
- `f:<msg_id>` `{ts}`: the member opened that entry from the Flow.
- An event is **covered** (unread = false) by `f:<msg_id>`, by a `t:<task_id>`
  mark at or past it, by `ch:<channel>` at or past it (a channel line whose
  topic has no `t:` mark of the member: SPL-2124, the thread mark alone
  decides its topic's lines, as the card counts them), or by
  `dm:<from>` / `dm:<from>@<from_box>` at or past it (a DM).
- A channel line whose topic (a sub-thread line: its parent topic) has no
  live `is_parent` 1 row in that channel is read too (SPL-2506, owner t1
  bd5edeb3): the channel lists a topic by that row, and the sweep purges an
  expired head while later replies live on, so such a line had no card to
  show it on. The `issues` and `tasks` boards and the lobby's thread are left
  out (their lines are rows of their own pages).
- `f:<msg_id>` rows are swept with their message.

## 4. WS frame on /v1/wui/ws

```json
{"type": "flow", "counts": {}, "unread": {}, "keys": {}, "event": null}
```

- `counts`, `unread` and `keys` as in section 2; `event` an Event (2.1) or null.
- Only to the sockets of the member the event is for, on every hub process.
- `event` set: a new event was written for that member.
- `event` null (counts only): the member's marks moved (any `PUT /v1/me/reads`),
  pushed to every socket of that member, the writing tab included.
- On reconnect the WUI re-reads `GET /v1/view/flow?counts_only=true`.
- The `message` frame is unchanged.
