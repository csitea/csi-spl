# views-v1: the saved views API

Spec [209](../spec.md) sections 4.1-4.7 and 4.9, build rows **A2** (SPL-8761)
and **A5** (SPL-8763, the built-in view). The hub's saved searches, the
Favorites of the Views section. Code:
`csi-spl-api/src/go/spool-hub-api/internal/hub/views.go` (routes),
`internal/hub/views_builtin.go` (the built-in view),
`internal/store/saved_views.go` (the `SavedViewStore` contract and the Memory
driver), `internal/store/saved_views_postgres.go` (Postgres, rdb
`0407_saved_views.sql`). Tests: `internal/hub/views_test.go`,
`internal/hub/views_live_test.go`, `internal/hub/views_builtin_test.go`.

## 1. Who calls, and whose views

- A member session of the workspace (the browser): the owner is the
  person, `HUM-n`.
- An agent token of the workspace (`Authorization: Bearer <upload token>`
  of a box other than the WUI's own): the owner is the box, `box:<box>`.
  Every agent of one box shares that box's list (spec 209 Q5 = B, poll
  `689a1893`).
- The owner is never a field of a request (a body that names one is
  `400 bad_json`). A person never reads a box's views, a box never reads a
  person's, and nobody reads another person's: every route on another
  owner's `view_id` is `404 not_found`. An admin is no exception.
- A demo visitor reads an empty list; every write is
  `403 demo_read_only`.
- Neither a session nor a token: the browser door's own refusal
  (`403 not_allowed` with the door off, `401 view_door` with it on).

## 2. The view object

```json
{"view_id": "<uuid>", "name": "Q4 plan", "q": "tag:plan", "sort": "newest",
 "types": null, "position": 0, "updated_at": "2026-12-21T10:00:00Z"}
```

| field | rule |
|---|---|
| `view_id` | uuid, minted by the hub |
| `name` | 1..80 characters after trim (stored trimmed); unique per owner per workspace after folding (lower case, accents off), so "Q4 plan" and "q4 PLAN" are one name |
| `q` | the search line, as `GET /v1/view/search` takes it (search-v1): 1..512 UTF-16 units, at most 32 terms, must parse |
| `sort` | `newest` (the default) or `relevance` |
| `types` | `null`, or a comma list of search kinds (the share link's `type=`, at most 200 characters); only when `q` holds no `type:` term |
| `position` | the owner's order; a new view goes to the end |
| `updated_at` | RFC 3339 |
| `builtin` | `true` on the built-in view (2.1); absent on a stored view |

### 2.1 The built-in view: Unanswered polls

Every person's list starts with one view that is not stored:

```json
{"view_id": "00000000-0000-4000-8000-000000000001", "name": "Unanswered polls",
 "q": "has:poll is:unanswered", "sort": "newest", "types": null, "position": 0,
 "builtin": true, "updated_at": "1970-01-01T00:00:00Z"}
```

- It is the first item of `GET /v1/views` and of the answer of
  `PUT /v1/views/order`, also with no stored view. The first stored view may
  have `position` 0 too: the list's order is the order to show.
- The same `view_id` for every person in every workspace; `updated_at` is
  always the epoch, since nobody edits it.
- It cannot be renamed, edited, moved or deleted, and it does not count toward
  the 100 stored views: a person with 100 of them reads 101 items.
- A box's list and a demo visitor's list do not have it.

## 3. Routes

| route | body | answer |
|---|---|---|
| `GET /v1/views` | | `200 {"views": [<view>...]}`, the owner's, by position; a person's built-in view first |
| `POST /v1/views` | `{"name", "q", "sort"?, "types"?}` | `201 {"view": <view>}` |
| `PATCH /v1/views/{view_id}` | any of `{"name", "q", "sort", "types"}`; `"types": null` clears it | `200 {"view": <view>}` |
| `PUT /v1/views/order` | `{"view_ids": [...]}`: every one of the owner's stored views, each once, without the built-in one | `200 {"views": [<view>...]}` |
| `DELETE /v1/views/{view_id}` | | `204` |

`OPTIONS` answers the CORS preflight of `/v1/views` and `/v1/views/{id}`.
Answers carry `Cache-Control: no-store`.

## 4. Refusals

| status, `error` | when |
|---|---|
| `400 bad_json` | the body is not the route's JSON shape, or names an unknown field |
| `400 bad_view_name` | `name` empty after trim (or missing on `POST`), or over 80 characters |
| `400 bad_query` | `q` empty, over 512 UTF-16 units or 32 terms, or a parse error: the body is the search's own answer, `{"error", "detail", "pos", "token"}`. Also `types` with a `q` that holds `type:` (search-v1 admits one `type:`), and a `types` that is not a comma list of search kinds |
| `400 bad_sort` | `sort` not `newest` or `relevance` |
| `400 bad_order` | `view_ids` is not exactly the owner's stored ids, each once (the built-in `view_id` is not one of them) |
| `403 demo_read_only` | a demo visitor's write |
| `404 not_found` | no such view of the caller in this workspace (another owner's, a deleted one, not a uuid) |
| `409 built_in_view` | `PATCH` or `DELETE` on the built-in `view_id` |
| `409 view_name_taken` | the folded name is another of the owner's views |
| `409 views_cap` | the owner already has 100 stored views in this workspace |
| `501 not_implemented` | the hub's store keeps no views |

A refused write stores nothing.

## 5. Concurrency

A create, rename, edit, reorder and delete run in one transaction that
first takes the owner's lock,
`pg_advisory_xact_lock(hashtextextended('saved_views:' || tenant || ':' || owner, 0))`,
then counts (the cap), reads the end position and checks the name. Two
writers of one owner in one workspace are serialised; two owners never wait
on each other. The Memory driver does the same under its own mutex.

## 6. Live update: `views_changed`

A person's write sends one WUI socket frame, `{"type": "views_changed"}`, to
that person's sockets in that workspace, on every hub process, and to no one
else. It carries no fields: the client re-reads `GET /v1/views` on it (and on
a reconnect).

- Postgres: the write's transaction ends with
  `SELECT pg_notify('spool_wui', '<tenant>|v:<HUM-n>')`, delivered on commit.
  Each process's WUI wake worker reads a `v:` key (a msg id is a uuid, never
  holding a colon) and pushes the frame to the sockets it holds.
- Memory: the same key through the store's in-process wake.
- A hub with no wake worker pushes on its own process.
- A box's write sends none (a box holds no browser socket).

## 7. Member removal

When a person leaves a workspace (removed or banned, the store's
`removeMemberTx`), their views there are deleted in the same transaction,
under rdb 0407's `saved_views_member_gone` scope, which can read and delete
but never write a row. The scope the transaction held before is put back.
A box's views stay until the workspace is deleted. A workspace delete
cascades through the `tenants` foreign key.

<!-- version: 1.1.0 · updated: 2026-12-26 · last-edit: 2026-12-26T04:52:00Z -->
