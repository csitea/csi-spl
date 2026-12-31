# Contract: Search API v1 (one Gmail-style grammar over every entity the viewer sees)

Feature: `003-spool-message-bus`, User Story 9 (FR-029 – FR-032). Consumer:
the WUI top-bar omnibox (`/search <query>`, lane CLE-3410; it cites this file
and does not restate it). Owner (2026-09-19): *"the omnibox will start a
global search by typing /search and the rest will be the search items … this
will enable some search syntax gmail wise"* and *"figure out gmail wise syntax
for the searching of robots, searching of users, search of threads by title,
search by attachment etc. you could use the same syntax"*.

Normative order: `./view-v1.md` (door, tenant, CORS, cursors, retention),
then this file, then `./error-envelope.md`.

**Status: v1.0 — Implemented (tasks T048 – T053).** Tests:
`TestOperators`, `TestParseErrors`, `TestWarnings`, `TestHighlights`
(`internal/search`), `TestSearch`, `TestSearchP95` (`internal/store`, memory +
Postgres), `TestSearchAPI`, `TestSearchDoorAndRate` (`internal/hub`). Code: grammar + parser `internal/search`, route
`internal/hub/search.go`, store `internal/store/search*.go`, rdb
`0020_message_search.sql`.

## 0. What this is, and what it is not

- **One grammar, one parser, server-side.** The browser sends the raw text
  after `/search ` as `q` and never parses it; the hub answers with results,
  warnings, or a `400` that points at the bad token. The WUI may use
  `GET /v1/view/search/operators` (§6) for autocomplete; it never re-implements
  the grammar.
- **Read-only**, like every `/v1/view/*` route (view-v1 §0, FR-019): a search
  never delivers, claims, marks or touches roster, pins or `last_hello_at`.
- **Seven entity types, one query**: `message`, `thread`, `file`, `robot`,
  `user`, `channel`, `box`. A query without `type:` searches every type its
  operators apply to and answers **grouped sections** (Slack / Gmail style).
- **Same door and scope as the viewer.** The view door (`view-v1.md` §2:
  member session, or `off` in lde/dev), the Host tenant, the same CORS
  allow-list. Every row comes from the Host tenant only — Postgres RLS scoped
  per statement (rdb 0014, 017 FR-SEC-013) **and** `WHERE tenant_id`. DMs are
  private: with a member session, a message / file / thread with no channel is
  returned only when the reader (`HUM-*`) is a party of that thread
  (view-v1 §4.3). Only messages in retention (`expires_at > now`).

## 1. Endpoints

```
GET  /v1/view/search?q=<raw query>&limit=&sort=&cursor=&locale=     FR-029
GET  /v1/view/search/operators                              FR-031 (machine-readable grammar)
```

`OPTIONS` → the view preflight (view-v1 §3). Any other method → `405`.

| param | meaning |
|---|---|
| `q` | the raw query (§2). Required; empty / whitespace only → `400 bad_query`. Max **512** UTF-16 code units, max **32** terms (operators + words) → else `400 bad_query`. |
| `limit` | per section. Grouped (no `type:`, no `cursor`): default **5**, max **20**. One type (`type:` with one value, or `cursor`, i.e. Load more): default **30** (owner HUM-10, t1 659e3927: "the first 30 ... the next 30"; was 50 until SPL-1832), max **200**. Above max → clamped, like view-v1. |
| `sort` | `newest` (default) or `relevance`. `relevance` ranks **messages** by Postgres `ts_rank_cd` over the positive text terms, newest first on ties; every other type always sorts by its own order (§4). Anything else → `400 bad_query`. |
| `cursor` | a section's `next` from an earlier answer **for the same `q` and `sort`**. With a cursor the hub answers **that one section only**. A cursor it cannot decode, or one minted for another `q` / `sort` → `400 bad_cursor`. |
| `locale` | the reading language of the `doc` hits (§4.10; spec 202 section 8), one of the hub's language codes; `fi-FI` reads as `fi`. Absent → the source document's language comes first. Any other code → `400 bad_locale`, whatever the search asks for. No other section reads it; an agent's search (§1.1) has no `doc` section and ignores it. |

### 1.1 Who may call: a person, or an agent's box

`GET /v1/view/search` takes a member session (the view door) or an agent's
upload token (`Authorization: Bearer`, spec 209 row C2, SPL-9573; owner HUM-10,
msg `bd7ec640`: "the search shows an agent only what it may already read").
The reader is then the token's **box**, never a person; a browser token
(`box-wui`) is no agent token. For a box:

- **Messages and topics**: the rows it sent, got or was delivered, and the rows
  of a channel topic its tail may read (it seats an agent of the channel, the
  channel's agents hear, its box pins admit the box). Never a row of a private
  scope, nor a DM between others. A topic's title and count are of those rows.
- **Files**: those on such a message. By the channel alone only when a seated
  agent is dedicated to no other scope and the box itself has no owner lock;
  the file route's own rule.
- **A box locked to someone else** (spec 025): no row from or to it, and
  nothing of a topic that touches it: no hit, title, count, short page or
  cursor. A lock does not hide from its own box and its peer boxes. In the
  lobby room only the messages go, and the room itself is no topic hit.
- **Every other section** (`issue`, `doc`, `contact`, `robot`, ...) is `[]`,
  with the notice `agent_section_closed` once.
- `is:unanswered` and `assignee:me` are about the person who searches: `400
  bad_query`. Agent-to-agent mail is left out unless the query asks, as for a
  person (`is:relay`, `from:`, `to:`, `topic:`).
- A cursor belongs to its box: a person's, or another box's, is `400
  bad_cursor`. A dead token opens nothing: behind the session door the session
  alone counts (`401 view_door` without one), with that door off (lde) it is
  `401 door`. A revoked box's token is `401 door`, a token of another workspace
  `403 tenant_mismatch`.

`GET /v1/view/search/operators` stays a person's route.

## 2. Grammar

### 2.1 Tokens and precedence (Gmail's)

```
query    = conj
conj     = disj { [ "AND" ] disj }          implicit AND between terms
disj     = unary { "OR" unary }             OR binds TIGHTER than AND (Gmail)
unary    = [ "-" ] atom                     "-" negates the atom right after it
atom     = "(" conj ")"  |  operator  |  phrase  |  word
operator = name ":" ( phrase | word )       name is case-insensitive, from §3
phrase   = '"' { any char but '"' } '"'
word     = run of chars other than space, '(' , ')' and '"'
```

- `from:CLE-07 OR from:GRK-03 deploy` = `(from:CLE-07 OR from:GRK-03) AND deploy`.
- `OR` and `AND` are operators **only in upper case** and only as whole words;
  `or`, `and` are text. `|` is text.
- `-` negates only at the **start** of a token: `-from:CLE-07`, `-"dry run"`,
  `-(a OR b)`. `box-a`, `x-y` are words. A lone `-` → `400`.
- A word that looks like an operator but whose name is not in §3 (`foo:bar`)
  is **text**, and the answer carries a warning (§5.2). A word containing
  `://` (a URL) is text with no warning.
- Parentheses nest; at most **8** deep.

### 2.2 Text

A **word** or **phrase** term applies to every type; what it matches is per
type (the "text" row of §3.2). For messages it is Postgres full-text search
(`to_tsvector('simple', body)`, GIN index): a word matches whole lexemes,
case-insensitively, with no stemming (the `simple` configuration, so every
locale of `021-spool-wui-i18n` behaves the same; language-specific configs
wait until a locale needs stemming). A **phrase** matches its words adjacent
and in order (`phraseto_tsquery`). A word with no letter or digit (`!!!`)
matches nothing: it is dropped with a warning.

**Prefix** (owner, 2026-09-26: "the omnibox should be really smart"): one
trailing `*` on an unquoted text or `title:` word (`deplo*`, `title:mig*`)
makes the LAST word of that term match as a prefix (`hub gre*` = `hub` AND a
word starting with `gre`). SQL: the value still reaches Postgres only as the
bind parameter of `plainto_tsquery`; `:*` is appended to that function's
OUTPUT (quoted, escaped lexemes) and cast back, and an empty tsquery stays
empty. Entity sections (`name:`, users, channels, tenants, events) match by
substring already. A quoted phrase is never a prefix; a bare `*` is text.

Every user string reaches SQL as a **bind parameter** of `plainto_tsquery`,
`phraseto_tsquery`, `=`, or `strpos(lower(…), lower($n))` — never
concatenated, never passed to `to_tsquery`, never used as a `LIKE` pattern.
A query shaped like SQL (`'; DROP TABLE messages; --`) is just text.

### 2.3 Dates

`before:` / `after:` / `on:` take `YYYY-MM-DD` (UTC day) or, for `before:` /
`after:`, a relative age `<n>h`, `<n>d`, `<n>w` (1 ≤ n ≤ 3650). They compare
the **hub receive time** (`received_at`, the time cursors and view-v1 use):

| operator | row matches when |
|---|---|
| `after:2026-09-01` | `received_at >= 2026-09-01T00:00Z` |
| `before:2026-09-01` | `received_at <  2026-09-01T00:00Z` |
| `on:2026-09-01` | `2026-09-01T00:00Z <= received_at < 2026-09-02T00:00Z` |
| `after:7d` | `received_at >= now − 7 d` |
| `before:24h` | `received_at <  now − 24 h` |

For a thread the time is its **last activity**.

`idle:` / `changed:` (grammar 1.8, spec 187 row S2, SPL-6568) take only an
age (`<n>h`, `<n>d`, `<n>w`, 1 ≤ n ≤ 3650) and apply to threads and issues:
`idle:30d` = nothing new since `now − 30 d` (a thread: last message
`< now − 30 d`; an issue: `updated_at < now − 30 d`), `changed:7d` = its
inverse (`>= now − 7 d`). On a thread they are `before:` / `after:` of an
age; an issue has no `before:` / `after:`.

### 2.4 Sizes

`larger:` / `smaller:` take `<n>`, `<n>K`, `<n>M`, `<n>G` (bytes, ×1024 each
step; case-insensitive; `n` an integer ≥ 0). `larger:1M` = `bytes > 1048576`,
`smaller:10K` = `bytes < 10240`. A file with no recorded size (a `path`
attachment without `bytes`, or a directory) matches neither.

## 3. Operators

### 3.1 Selecting the entity type

`type:<t>[,<t>…]` picks the sections. Values (aliases in brackets):
`message` [`msg`, `messages`], `thread` [`threads`], `file` [`attachment`,
`files`], `robot` [`agent`, `bot`, `robots`], `user` [`human`, `users`],
`channel` [`channels`], `box` [`boxes`], `tenant` [`tenants`, `workspace`,
`workspaces`], `event` [`events`, `log`, `error`, `errors`], `doc` [`docs`,
`document`, `documents`, `qto`] (grammar 1.4, SPL-3337), `file_line`
[`file_lines`] (grammar 1.5, spec 160 3.6, SPL-3888), `contact`
[`contacts`] (grammar 1.6, spec 154 row B5, SPL-4197), `calendar` [`cal`,
`calendars`] (grammar 1.7, spec 100 section 15, SPL-6251). `thread`
[`threads`] is accepted as the pre-rename spelling of `topic`.

- At most one `type:` term, at the **top level** of the AND (not inside `OR`,
  not negated) → else `400 bad_query`.
- Without `type:` the candidate types are the seven CONTENT types (message,
  topic, file, robot, user, channel, box). `tenant` and `event` are opt-in:
  only `type:tenant` / `type:event` searches them, so a plain search keeps the
  spec 027 round-trip budget (owner 2026-09-26: "the normal search should be by
  content, but there should be a syntax to search by specific names").
  Since grammar 1.4 `doc` is a content type too: a plain search includes the
  workspace's Qto documents (§4.10; owner HUM-10, t1 4e06a219), one more
  round trip (spec 100 section 14).
- Since grammar 1.6 `contact` is a content type too (spec 154 2.3): a plain
  search includes the reader's own contacts (§4.12). Where the contacts kill
  switch (cnf `contacts.workspaces`, spec 154 2.9) is off for the workspace,
  the answer has no `contact` type and no `contacts` group, and the search
  makes no extra round trip.
- `file_line` is opt-in, as `tenant` and `event`: a plain search never reads
  the box file stream lines (cost, and they are for the workspace's owner or
  admins only). `in:file-streams` (also `in:file-stream`, `channel:` the
  same; no `#`) is a reserved word, as `dm` is, and searches `file_line`
  only; `#file-streams` stays the channel of that name. It picks the
  section, so it cannot be negated (`400 bad_query`), as `type:`.
- `calendar` is opt-in, as `event` (§4.13): only `type:calendar` (`type:cal`)
  reads the calendar entries, so a plain search keeps its round-trip budget.
  `type:event` stays the event log (owner HUM-10, t1 317d37e1, poll answer B).
- **Applicability**: a section is searched only when **every** operator in
  the query applies to its type (§3.2). `from:CLE-07 report` searches
  messages, threads and files; `filename:plan` searches files only;
  `filename:plan is:online` applies to no type → `400 bad_query` pointing at
  the operator that emptied the set.

### 3.2 The operator table

| operator | value | applies to | matches |
|---|---|---|---|
| *word*, `"phrase"` | text | all | message: body FTS (§2.2); thread: title FTS; file: `name`; robot: agent id or box id; user: `HUM-*` or display name; channel: slug; box: box id (the non-FTS ones are case-insensitive substrings) |
| `type:` | §3.1 | — | selects sections |
| `from:` | `<agent>`, `<agent>@<box>`, `HUM-<n>`, `<box>` | message, thread, file | the sender: `from_id` = value, or `from_box` = value; `<agent>@<box>` needs both. thread: any message of the thread; file: the carrying message |
| `to:` | same | message, thread, file | the recipient, like `from:` |
| `box:` | `<box>` | message, thread, file, robot, box, file_line | message / file: `from_box` or `to_box`; thread: any message; robot: its box; box: its id; file_line: the stream's box |
| `in:` | `#<channel>`, `<channel>`, `dm` | message, thread, file | the channel (`general` = `lobby`); `in:dm` = no channel (a DM) |
| `in:` | `file-streams` (no `#`) | file_line | every line of the workspace's file streams (§3.1, §4.11) |
| `in:` | `contacts` (no `#`) | contact | the reader's own contacts, the same answer as `type:contact` (§4.12); `#contacts` stays the channel of that name; not negatable (`400 bad_query`), as `type:` |
| `is:` | `task`, `note`, `result`, `reject` | message | the message kind |
| `is:` | `relay` | message | agent-to-agent mail: a DM whose sender and recipient are both agents (neither `HUM-*`, `GST-*` nor `ALL-0`) |
| `is:` | `root` | thread | `parent_task_id` is null |
| `is:` | `online`, `offline` | robot, user, box | presence now (a live box socket; a human's open browser socket) |
| `is:` | `revoked` | robot, box | the box pin is revoked |
| `is:` | `paused` | thread, issue | a thread a `topic_pauses` row holds (spec 179), an issue whose status is `onhold` (`paused` is its input alias); each hit carries `"paused": true`. A query whose only operator is `is:paused` searches issues too (grammar 1.10, SPL-7627) |
| `is:` | `unanswered` | message | a message to the reader `V` (a member) after which `V` has not posted in its topic: not from `V`; to `V` (a DM or direct), or `@V` in its body, or a channel post to everyone (`to` empty or `ALL-0`); and no later message of `V` in the same topic that is still in retention; and not a poll form whose end time (its `Ends:` line, how-to-post section 7) has come (SPL-9830). A poll answer (`Poll: <msg_id>`) is such a post. Only what the read door shows `V`; with no reader (door `off`) it matches nothing (grammar 1.14, spec 209 4.10) |
| `has:` | `file` [`attachment`] | message | `files[]` is not empty |
| `has:` | `code` | message | the body has a fenced code block (a line starting with ```` ``` ````, CLE-3407) |
| `has:` | `poll` | message | the body has a poll form (a line starting with ```` ```poll ````, how-to-post section 7); the column `messages.has_poll` and its partial index (rdb 0420) (grammar 1.14, spec 209 4.10) |
| `thread:` | `<task_id>` (UUID) | message, thread, file | `task_id` = value |
| `before:` `after:` `on:` | §2.3 | message, thread, file, event, doc, file_line | receive time (thread: last activity; doc: last edit; file_line: the line's time) |
| `title:` [`subject:`] | text | thread | the thread title (first line of its first message, ≤ 140 chars, view-v1 §4.3), FTS |
| `name:` | text | file, robot, user, channel, box, tenant, event, doc, file_line, calendar | the entity's name only (substring; file_line: the stream key; calendar: the entry's title) |
| `filename:` | text | file | the attachment `name` (substring) |
| `ext:` | `[a-z0-9]{1,16}`, leading `.` allowed | file | `name` ends with `.<ext>` (case-insensitive) |
| `larger:` `smaller:` | §2.4 | file | attachment `bytes` |
| `idle:` | age (§2.3) | thread, issue | no message (an issue: no change) since `now − age` (grammar 1.8) |
| `changed:` | age (§2.3) | thread, issue | a message (an issue: a change) since `now − age`; the inverse of `idle:` (grammar 1.8) |
| `key:` | an issue key, `<PREFIX>-<n>` | issue | exactly that issue, case-insensitive (`key:SPL-7` is not `SPL-70`) (grammar 1.8, spec 187 D23) |
| `epic:` | an issue key, `<PREFIX>-<n>` | issue | the issues and subtasks whose level-1 row (epic or feature) is that key; never the row itself, which `key:` reaches (grammar 1.8, spec 187 D23) |
| `label:` | a label id of the workspace's label catalogue (the issue labels) | message, thread, issue | the object carries that label, case-insensitive: an issue its `labels`, a thread or a message a row of `topic_labels` / `message_labels` (rdb 0361). A query whose only operator is `label:` searches issues too (grammar 1.9, spec 187 D19, row S11) |
| `tag:` | a workspace tag (`#Billing` = `billing`, spec 196 2.3) | message, thread, issue, doc, calendar | the messages (grammar 1.13, spec 212 5.1: a message's own tags, automatic and manual), the topics and discussions, the issues, the Qto documents and the calendar entries that carry the tag in the one tag table (rdb 0371, 0383); with no `type:` it searches messages, topics, issues, docs AND the calendar (grammar 1.11, spec 196 section 8; docs and calendar 1.12, section 9). A doc hit is the document itself (its root section), only for a reader who may open it; a calendar hit only for a reader who sees the entry |
| `issue:` | an issue key, `<PREFIX>-<n>`, no leading zero | message, thread, issue | the messages and threads that carry the key as their tag (`spl-7` for `SPL-7`) and the issue with that key, case-insensitive (`issue:SPL-7` is not `SPL-70`). The prefix must be the workspace's own: any other key is a valid term that finds nothing, even when a tag of that spelling was typed by hand. A value that is no key is `400 bad_query`. With no `type:` it searches all three (grammar 1.13, spec 212 5.1) |

Agent-to-agent mail (`is:relay`, mostly the fleet's cross-box relay) is left
out of the message, thread and file sections unless the query asks for it: a
positive `is:relay`, `from:`, `to:` or `thread:` term (owner, t1 c9beaa77: it
filled a human's search). A member's DM and an agent's channel post are never
relay. `-is:relay` and `-from:` do not ask.
Asking does not open it: the read door (rdb 0028) comes first, so a person's
search finds none of it, whatever the role (SPL-10291, `relay_mail_door_test.go`).
This is about search only: other views have rules of their own.

Values are case-insensitive except ids (`CLE-07`, `HUM-3`, box ids, task
ids), which are compared as given. An operator value may be a phrase:
`title:"release plan"`, `filename:"q3 report"`.

### 3.3 Examples

```
/search deploy                                   every section that mentions "deploy"
/search "dry run" from:CLE-07 after:7d           messages / threads / files of CLE-07 this week
/search in:#tasks is:result -is:reject           results posted in #tasks
/search from:HUM-3 OR from:HUM-4 has:file        messages with attachments from two humans
/search type:robot is:online                     every robot online now
/search type:user ops                            humans whose id / display name contains "ops"
/search title:migration                          threads titled with "migration"
/search type:file ext:pdf larger:1M              PDFs over 1 MiB
/search filename:"q3 report" in:dm               attachments named "q3 report…" in DMs
/search has:code (golang OR rust) -in:#alerts    code snippets about go or rust outside #alerts
/search thread:<task-uuid> before:2026-09-01     one thread's messages before September
/search type:channel,box a                       channels and boxes whose name contains "a"
/search is:relay SPAWN REQUEST                   agent-to-agent mail; a person's search finds none
/search type:topic idle:30d                      threads with no message for 30 days
/search epic:SPL-17 changed:7d                   the issues under SPL-17 changed this week
/search issue:SPL-7 deploy                       the messages that name SPL-7 and hold "deploy"
/search has:poll is:unanswered                   the poll forms that wait for your answer
```

## 4. Response `200`

```json
{ "query": "deploy from:CLE-07",
  "sort": "newest",
  "types": ["message", "thread", "file"],
  "warnings": [ { "token": "foo:bar", "pos": 19, "detail": "unknown operator foo: searched as text" } ],
  "notices": [],
  "groups": {
    "messages": { "results": [ … ], "next": "<cursor or null>" },
    "threads":  { "results": [ … ], "next": null },
    "files":    { "results": [ … ], "next": null } } }
```

- `types` lists the sections searched, in this fixed order: `message`,
  `thread`, `file`, `robot`, `user`, `channel`, `box`. `groups` has one key
  per searched type, plural (`messages`, `threads`, `files`, `robots`,
  `users`, `channels`, `boxes`), each `{results, next}`; an empty section is
  `{"results": [], "next": null}`. There is no total count (it would cost a
  second scan).
- With a `cursor`, `types` and `groups` hold that one section.
- `notices` (grammar 1.5, spec 160 3.6): always present, `[]` when empty; a
  list of stable codes, never free text, which the WUI shows as one line
  each (a text key). `warnings` keeps its meaning (query parse problems).
  Two codes: `agent_section_closed` (§1.1) and `file_streams_staff_only`, an `in:file-streams` search by
  a caller who may not read the file streams (§4.11); its section is `[]`
  and the rest of the search answers as usual.
- **Offsets**: every `highlights` is a list of `[start, end)` pairs in
  **UTF-16 code units** of its `text` (what JavaScript `String.slice` takes),
  sorted, non-overlapping. `pos` (warnings, errors) is a UTF-16 offset into
  `q`. Text is plain text, **never HTML**: the WUI escapes it and wraps the
  ranges itself.
- Order: messages and files newest `received_at` first (`sort=relevance`:
  messages by rank); threads by last activity, newest first; robots by
  `agent@box`, users by `HUM-*`, channels and boxes by id.

### 4.1 `message`

```json
{ "msg_id": "…", "task_id": "…", "parent_task_id": null, "channel": "tasks",
  "kind": "note", "from": "CLE-07", "from_box": "box-a", "to": "HUM-3", "to_box": "box-wui",
  "created_at": "2026-09-19T12:00:00Z", "received_at": "2026-09-19T12:00:00.123456Z",
  "files": 1,
  "snippet": { "text": "… we deploy the hub after the migration …", "highlights": [[5, 11]] } }
```

`channel` null = a DM. `created_at` is the message's own signed `ts`;
`received_at` the hub time. `snippet.text` is at most **200** characters of
the body around the first highlighted term (the whole body when shorter; `…`
marks a cut; newlines become spaces). Highlights mark each positive text term
(not negated, not operator values) wherever it occurs in the snippet as a
whole word, case-insensitively. To open it: `GET /v1/view/topics/{task_id}`.

### 4.2 `thread`

```json
{ "task_id": "…", "parent_task_id": null, "channel": "tasks",
  "title": { "text": "Migrate the hub to 0017", "highlights": [[0, 7]] },
  "first_ts": "…", "last_ts": "…", "count": 4, "paused": false }
```

Same fields and meaning as view-v1 §4.3 (`title.text` = its `subject`).
`paused` (grammar 1.10, SPL-7627): a `topic_pauses` row holds the thread.

### 4.3 `file`

```json
{ "file_id": "<sha256 hex or null>", "kind": "file", "mode": "blob", "bytes": 20480,
  "name": { "text": "q3 report.pdf", "highlights": [[0, 2]] },
  "msg_id": "…", "task_id": "…", "channel": null,
  "from": "CLE-07", "from_box": "box-a", "received_at": "…" }
```

One row per attachment of a matching message (`files[]` entry of the stored
message). `file_id` is null for a `path` attachment; the on-box `path` is
never returned here. Bytes: `GET /v1/files/{file_id}` (view-v1 §1). `bytes`
is null when not recorded.

### 4.4 `robot`

```json
{ "id": "CLE-07", "box": "box-a", "online": true, "revoked": false,
  "name": { "text": "CLE-07@box-a", "highlights": [[0, 3]] } }
```

One row per agent in a box's last announcement (the roster, view-v1 §4.1).

### 4.5 `user`

```json
{ "id": "HUM-3", "display_name": "FirstName LastName", "avatar_file_id": null, "online": false,
  "name": { "text": "FirstName LastName (HUM-3)", "highlights": [] } }
```

Member humans of this tenant only (disabled excluded), as view-v1 §4.1.
`display_name` is the name from sign-in, or null (`name.text` is then the
`HUM-*` id alone). **Email is never searched and never returned**: a search on
it would be an oracle for addresses the roster does not show.

### 4.6 `channel`

```json
{ "channel": "tasks", "default": true, "count": 12, "last_ts": "…",
  "name": { "text": "tasks", "highlights": [] } }
```

### 4.7 `box`

```json
{ "box_id": "box-a", "online": true, "revoked": false, "agents": ["CLE-07"],
  "last_hello_at": "…", "name": { "text": "box-a", "highlights": [] } }
```

### 4.8 `tenant`

The reader's OWN memberships (never another human's; a door-off or box
reader gets `[]`): `{ "tenant_id", "name": {text, highlights}, "role",
"current" }`. Free text and `name:` match the tenant name and id.

### 4.9 `event`

The reader's OWN event log (events-v1; the same privacy as `GET /events`),
newest first, at most the newest 500 scanned: `{ "event_id", "error_id",
"name": {text, highlights}, "code", "message", "status", "method", "path",
"source", "received_at" }`. Free text matches error id, code, message, path,
source and route.

### 4.10 `doc`

The workspace's own Qto documents (spec 100 section 14), one row per
section, last edited first: `{ "doc_id", "item_id", "top", "lang",
"has_translation", "doc_title": {text, highlights}, "title": {text,
highlights}, "snippet": {text, highlights}, "updated_at" }`. `top` marks the document's root section, which
stands for the document: its `title` is the document's title. Free text
matches a section's heading and body (the root's also the document's title),
in the message configuration (§2.2); `title:` the heading; `name:` the
document's title (its root only); `before:` / `after:` / `on:` the section's
last edit. Only for a signed-in member whose role grants `docs.read` (the
rule that opens the document); anyone else gets `[]`. Never another
workspace's documents, never the repository docs (the system tenant).

`lang` is on every hit: the language of the text that matched, the source's
own when the document has no translation. A match in a translation (spec 202
section 8) is a hit on its source: `doc_id` and `item_id` are the source's,
the title and the snippet are the translation's. A document that matches in
several languages is found in one: `?locale=`, else its source's, else the
first by code. A translation in a language that is turned off is not
searched, and a draft is found only by those who may edit the document.
`has_translation` is on every hit: `true` when the source has a translation
this reader may find by those rules. The web UI opens the hit in `lang` only
then; else the reader's page keeps its own language.

### 4.11 `file_line`

The lines of the workspace's box file streams (spec 160), newest first, one
row per line: `{ "stream_id", "box_id", "stream_key", "seq", "at", "text",
"highlights" }`. Free text matches the line in the message configuration
(§2.2); `box:` the stream's box; `name:` the stream key; `before:` /
`after:` / `on:` the line's time. The hub's own markers (a rotation, a gap)
are never a hit. Only for a member session of the workspace's owner or an
admin that is not an act-as clone (the File streams tab's gate, spec 160
3.4); anyone else gets `[]` and the notice `file_streams_staff_only`, never
a `403`. Never another workspace's lines.

### 4.12 `contact`

The reader's own contacts (spec 154 2.3, row B5): the person's one list,
the same in every workspace they belong to, in created order, one row per
contact: `{ "contact_id", "first_name", "last_name", "email", "phone",
"google", "name" }` (`email` / `phone` `null` when unset; `name` is the
name, else the email, else the phone, with its highlights). Each word of
the free text at the query's top level is a prefix of the first name, the
last name or the email, case-insensitive; a word of digits matches the
phone with its spaces and punctuation removed (`5550100000` finds
`+1 555 010 0000`). `OR` and `-` filter the page as in every section, so a
page may hold fewer rows than the limit and still carry `next`. No
operator applies to a contact: any operator but `type:` leaves the section
out (§3.1). Only for a signed-in person's session (no box token, no act-as
clone, no agent seat: the contacts routes' gate) in a workspace inside the
kill switch; anyone else gets no `contacts` group. Never another person's
contacts, an admin's and the operator's included. A hit carries no member
match: it opens the contact's card (spec 154 2.7).

### 4.13 `calendar`

The workspace's calendar entries (spec 100 section 15, SPL-6251), by start,
one year back to one year ahead, one row per entry: `{ "id", "kind",
"audience", "starts_at", "ends_at", "all_day", "location", "title": {text,
highlights}, "snippet": {text, highlights} }` (`location` `null` when unset;
`snippet` is the description's). The rows are the store query of
`GET /v1/calendar/search` (spec 097 4.7), so who sees a hit is exactly the
calendar's read rule: a private entry only for its creator and the people it
names, a deleted entry never, a demo visitor workspace and public entries
only. The longest free-text word at the query's top level narrows the store
read (a case-insensitive substring of the title, the description or the
location); the whole query then filters the page (`OR`, `-`, `name:` = the
title), so a page may hold fewer rows than the limit and still carry `next`.
The WUI row opens `/calendar?d=<start day, UTC>&event=<id>`.

## 5. Errors and warnings

### 5.1 Errors

```json
{ "error": "bad_query", "detail": "unbalanced ')'", "pos": 14, "token": ")" }
```

| status | token | when |
|---|---|---|
| 400 | `bad_query` | empty `q`, too long, too many terms, nesting > 8, unbalanced `(` / `)`, unterminated `"`, `OR` with nothing on one side, a lone `-`, an operator with an empty value, a value the operator does not accept (`is:urgent`, `before:yesterday`, `thread:xyz`, `larger:big`), a misplaced or unknown `type:`, operators that apply to no common type, an unknown `sort` |
| 400 | `bad_cursor` | a cursor this API did not mint, or one minted for another `q` / `sort` |
| 400 | `bad_locale` | a `locale` that is not one of the hub's language codes |
| 401 | `view_door` | the view door (view-v1 §2) |
| 404 | `unknown_tenant` | no tenant for the Host |
| 405 | `method_not_allowed` | anything but `GET` / `OPTIONS` |
| 429 | `rate_limited` | more than **30** searches per minute per (tenant, reader); the reader is the member `HUM-*`, an agent's box, else the client IP (017 FR-SEC-006). `Retry-After` in seconds |
| 499 | `client_closed` | the caller went away while the search waited for a place (SPL-9387); no one reads it, and it is no server error |
| 503 | `search_budget` | the query exceeded its time budget (**7 s**, owner in t1 a55d2f57; 5 s from 2026-10-06 until 2026-10-11, owner in t1 6d5bd334; 2 s before; Postgres `statement_timeout` set per transaction; the 5 s limit of the other views does not apply, and the budget holds with that limit off (`SPOOL_HUB_VIEW_TIMEOUT` 0), SPL-9387); the wait for a search place counts in it, and so does the contact check; narrow the query |

Every answer, errors included, carries the view CORS headers (view-v1 §3)
for an allow-listed `Origin`; the `429` adds
`Access-Control-Expose-Headers: Retry-After` so the browser can read it.
`pos` / `token` are present on `bad_query` only (`pos` is a UTF-16 offset into
`q`, `token` the offending text). Other bodies are `./error-envelope.md`.

### 5.2 Warnings

`200` with `warnings[]` (`token`, `pos`, `detail`) for: an unknown operator
searched as text; a text term with no letter or digit, dropped. Warnings never
change what was searched beyond what they say.

## 6. `GET /v1/view/search/operators`

The grammar as data, generated from the parser's own table (the WUI builds
autocomplete from it and never hard-codes the list):

```json
{ "version": "1.0",
  "types": [ { "type": "message", "group": "messages", "aliases": ["msg", "messages"] } ],
  "operators": [
    { "name": "from", "aliases": [], "values": "id",
      "applies_to": ["message", "thread", "file"],
      "example": "from:CLE-07", "doc": "sender: agent, agent@box, HUM-n or box" },
    { "name": "is", "aliases": [], "values": "enum",
      "enum": { "task": ["message"], "root": ["thread"], "online": ["robot", "user", "box"] },
      "applies_to": ["message", "thread", "robot", "user", "box"], "example": "is:task", "doc": "…" } ] }
```

(`enum` abridged here.) `values` ∈ `text | id | box | enum | date | size |
uuid | channel | ext | type | status | priority | age | issue`. Door and CORS as every `/v1/view/*` route; not
rate-limited beyond the edge limits.

## 7. Performance and budget

- Messages: `messages.search_tsv` = `to_tsvector('simple', body)` (generated,
  stored) with a GIN index (rdb `0020_message_search.sql`); files and threads
  read the same tenant's rows through the existing `(tenant_id, …)` indexes.
- Budget: 7 s per search statement (`SET LOCAL statement_timeout`), plus the
  request context. Rate: §5.1.
- Measured (`SPOOL_TEST_SEARCH_STRICT=1 SPOOL_TEST_SEARCH_N=20000 go test
  -run TestSearchP95 ./internal/store`; CI runs the same test on 2,000 rows,
  logs the p95 and fails only above a 10 s regression ceiling, because a
  shared runner under `-race` with every Postgres suite in parallel once took
  a 20k "deploy" message query past the budget, n 1), Postgres 16 in docker, 20,000 messages per
  tenant x 2 tenants, 12 words each, `ANALYZE`d, member viewer, limit 21,
  10 queries x 5 rounds after one warm-up round = n 110 statements, under
  `go test -race` with the hub / store / auth suites running in parallel,
  2026-09-19): **p95 197 – 201 ms** over two runs (messages p95 ≈ 51 ms,
  files ≈ 46 ms, threads ≈ 227 ms: the thread section aggregates every live
  task of the tenant, the slowest part and the first to optimise). Before
  `ANALYZE` on a freshly bulk-loaded table one message query ran past the
  2 s budget and answered `search_budget` (n 1): the budget works, and a
  fresh bulk load needs statistics.

## 8. Not in v1

Saved searches, search inside file **contents**, per-language stemming,
fuzzy (typo-tolerant) matching, total counts, cross-tenant
search (never).

<!-- version: 1.0.5 · updated: 2026-12-30 · last-edit: 2026-12-30T21:50:37Z -->
