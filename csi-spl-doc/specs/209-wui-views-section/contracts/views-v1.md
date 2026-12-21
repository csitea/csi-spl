# views-v1: the saved views API

Spec [209](../spec.md) sections 4.1-4.7, build row **A2** (SPL-8761). The
hub's saved searches, the Favorites of the Views section. Code:
`csi-spl-api/src/go/spool-hub-api/internal/hub/views.go` (routes),
`internal/store/saved_views.go` (the `SavedViewStore` contract and the Memory
driver), `internal/store/saved_views_postgres.go` (Postgres, rdb
`0407_saved_views.sql`). Tests: `internal/hub/views_test.go`,
`internal/hub/views_live_test.go`.

Not in this version: the built-in **Unanswered polls** view (row A5: its
`builtin` field, `409 built_in_view`) and the CLI and MCP verbs (row C1).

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

## 3. Routes

| route | body | answer |
|---|---|---|
| `GET /v1/views` | | `200 {"views": [<view>...]}`, the owner's, by position |
| `POST /v1/views` | `{"name", "q", "sort"?, "types"?}` | `201 {"view": <view>}` |
| `PATCH /v1/views/{view_id}` | any of `{"name", "q", "sort", "types"}`; `"types": null` clears it | `200 {"view": <view>}` |
| `PUT /v1/views/order` | `{"view_ids": [...]}`: every one of the owner's views, each once | `200 {"views": [<view>...]}` |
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
| `400 bad_order` | `view_ids` is not exactly the owner's stored ids, each once |
| `403 demo_read_only` | a demo visitor's write |
| `404 not_found` | no such view of the caller in this workspace (another owner's, a deleted one, not a uuid) |
| `409 view_name_taken` | the folded name is another of the owner's views |
| `409 views_cap` | the owner already has 100 views in this workspace |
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

<!-- version: 1.0.0 · updated: 2026-12-21 · last-edit: 2026-12-21T12:00:00Z -->
