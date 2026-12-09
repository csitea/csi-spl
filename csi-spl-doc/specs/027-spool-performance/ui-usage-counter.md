# The web UI usage counter (SPL-7607)

- **Issue**: SPL-7607 · **Epic**: SPL-2403 · **Spec**: this folder
- **Source**: owner poll 227a22c7, answer A (2026-12-09): Batch 1 of the
  lazy-load study plus this counter, as two lanes. Study row `L0`
  (`lazy-load-study-2026-12-agy.md`, branch `review/a-117-spl7597-study`).

## 1. Why

The lazy-load study ranked the rarely used parts of the web UI by code
reachability: no measured usage existed
(`git grep -iE 'heat.?map' csi-spl-wui/ csi-spl-api/ csi-spl-doc/specs/` -> 0).
The counter records how often each part is opened, per workspace and day,
so the next round ranks by real use.

## 2. What is counted, and what is never sent

A key names a part of the UI, from a fixed allow-list:

| kind | counted when | example |
|---|---|---|
| `route:*` | the tab shows a page; the key is the page kind (first path segment), never the id after it | `/t/<uuid>` -> `route:topic` |
| `dialog:*`, `panel:*`, `action:*`, `composer:*` | a click on a trigger whose existing `data-testid` / `data-test` marker is listed | `data-test="user-menu-trigger"` -> `panel:user_menu` |
| `action:drag_move` | a drag starts | |
| `composer:mention` | `@` typed in a text box | |

The request body is `{"counts": {"<key>": <n>}}` and nothing else: no user
or session id, no text, no URL, no time. The hub takes the workspace from
the session and the day from its own clock, and refuses (400) any key
outside its allow-list, any other field and any count outside 1..1000.

The allow-list has two copies held equal by a test:

- hub: `store.UIFeatureKeys`
  (`csi-spl-api/src/go/spool-hub-api/internal/store/ui_feature_counts.go`)
- web UI: `csi-spl-wui/src/utils/ui-usage-keys.mjs` (`UI_MARKS`, the route
  segments)

Adding a key is a change to both; `tests/unit/ui-usage-counter.test.mjs`
also fails when a listed marker is no longer on any template.

## 3. How it runs

- **Web UI**: `src/utils/ui-usage-counter.mjs`. `perf-rum.mjs` (itself
  loaded after the load event, in an idle slot, only when cnf
  `perf.rum_enabled` is on) imports it in one more idle slot, for every tab
  whatever the timing sample rate. It adds passive capture listeners
  (click, dragstart, keydown) that read one attribute, sends at most once a
  minute while something was counted and only with a member session, and
  sends the rest in a beacon when the tab hides. A failed send keeps the
  counts; three failures in a row stop it.
- **Hub**: `POST /v1/perf/ui-counts` is fire-and-forget like
  `POST /v1/perf/samples`: check, queue (128), answer 202; one writer adds
  each batch (`INSERT .. ON CONFLICT DO UPDATE`). A full queue, a member
  over 5000 opens an hour or a store error drops the batch (204 or a log
  line), never a 5xx. The per-member hourly cap is kept in memory only.
  Before the body is read, more than 20 POSTs a minute from one member of
  one workspace get `429 rate_limited` with `Retry-After` (the web UI sends
  one a minute per tab). A demo visitor gets 403: strangers' clicks in the
  open demo workspace are not its use. Opens add into one row per
  (workspace, day, key), never a row per POST, so a workspace has at most
  one row per listed key a day.
- **Store**: `wui_ui_feature_counts (tenant_id, day, feature_key, opens)`,
  rdb `0365`, with tenant RLS and a `feature_key` shape CHECK. The retention
  sweep deletes days older than 90 (`store.UIFeatureCountRetention`).

## 4. Reading it

`GET /v1/admin/perf/ui-counts?days=<1..90>` (default 14, today included),
permission `tenant.settings`, the caller's workspace only:

```json
{"days": 14, "rows": [{"key": "route:topic", "opens": 812, "days": 14}]}
```

Rows are summed per key, most opened first. Read it once the counter has
run 14 days on prd, before the next lazy-load round is planned.

## 5. Cost on the first screen

Measured on one box, A/B (`nuxt generate` in the `wui-generate` env of
`.github/workflows/10_ci-quality.yml`, node v22.23.5, `perf-budget.py
bundle`, n=1 per arm; A = master `84594500`, B = A + the web UI half):

| set | A | B | delta |
|---|---:|---:|---:|
| `200.html` (`ci_initial_gzip_kb`), 3 chunks | 444,831 B raw, 154.0 KB gz | 444,831 B raw, 154.0 KB gz | +0 B raw (gzip -3 B, chunk-name noise) |
| `index.html` (`ci_home_gzip_kb`), 110 chunks | 965,948 B raw, 347.4 KB gz | 965,948 B raw, 347.4 KB gz | +0 B raw (gzip -3 B) |
| the counter chunk | - | 4,574 B raw, 1,944 B gz, named by no HTML document | loaded on demand |
| the RUM collector chunk (`prefetch`, outside both sets) | 9,019 B raw | 9,377 B raw | +358 B raw |

`chunk-cycles.mjs`: 0 cycles in both arms.
