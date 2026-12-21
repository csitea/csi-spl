# WUI generate heap per page (SPL-8854, 2026-12-21)

`nuxt generate` kept about 6.5 MB of live heap per prerendered page (finding
of SPL-8766, n=2 per tree: 5843..6001 MB live at ~700 of 834 pages against the
6144 MB limit of `csi-spl-wui/package.json` `generate`). The next public page
or blog post (19 locales) could turn wf 10 and wf 30 red with no other change.

## 1. Measured

Box with 16 cores and 62 GB, node v22.23.5, tree abfeb0bf7b (origin/master at the lane start) + the probe below.
Live heap read after a forced full GC (`--expose-gc`), reduced generates
(`WUI_HEAP_PROBE_LIMIT`), n=1 per row unless said.

| tree | routes | live heap at the end | renders still held |
|---|---|---|---|
| origin/master | 120 | 1232 MB | 117 of 117 |
| fixed | 120 | 502 MB | 2 |
| fixed | 100 | 502 MB | 2 |

So on master **no prerendered page was ever collected**: every render's Nuxt
app, Vue app, router, pinia and i18n instance stayed alive (a
FinalizationRegistry count, `src/node/heap/prerender-heap-plugin.ts`).

What held them, from a V8 heap snapshot at 42 pages (weak and WeakMap-key
edges excluded from the retainer search):

`global -> __VUE_INSTANCE_SETTERS__ -> (server bundle module context) ->
presenceListeners (Set) -> applyFrame (stores/roster.ts) -> live -> ensure ->
session store -> pinia (_p) -> Vue app (_a) -> _context.provides -> router ->
addRoute -> matcher` (the route table that SPL-8766's sampling found at
3.4..3.6 GB), and with it each render's merged i18n messages.

`src/composables/useLive.ts` keeps its listener sets (`listeners`,
`presenceListeners`, ... `flowListeners`) as module state. On the server that
state lives as long as the server bundle. Stores subscribe while a page
renders (`roster.ts`: `live.onPresence(applyFrame)`, `human-status.ts`), and
nothing unsubscribes on the server, so each render's closure, and its whole
app, stayed in the Set. The server never dials (`ensure()` returns null), so
no frame could ever reach those listeners.

## 2. The fix

`subscriber()` in `useLive.ts` adds nothing on the server and returns an
unsubscribe that does nothing. The browser keeps its listeners as before.
The heap limit in `package.json` is unchanged (6144 MB).

## 3. The guard

- `csi-spl-wui/tests/unit/live-listeners-server-heap.test.mjs` (unit suite):
  runs `useLive.ts` for real (store and api stubbed), subscribes a listener
  holding a page-sized object to every set 20 times on the server, and
  requires every one to be collectable after a GC; in the browser a listener
  is held until its unsubscribe, then released. Red control, n=2: with
  origin/master's `useLive.ts`, "220 of 220 server-side listener closures are
  still reachable"; head: 2 of 2 pass.
- `cd csi-spl-wui && pnpm run check:generate-heap`
  (`src/node/heap/generate-heap-check.mjs`, ~3 min): a reduced generate
  (`LIMIT`, default 120 routes) with the probe on; fails when more than
  `MAX_HELD` (10) renders are held at the end or the live heap grows more than
  `MAX_MB_PER_PAGE` (1) per page after `WARM` (40) pages. Its verdict:
  `tests/unit/generate-heap-check.test.mjs`.
- The probe, `src/node/heap/prerender-heap-probe.mjs`, is a Nuxt module that
  does nothing unless `WUI_HEAP_PROBE=<file>`; then it writes
  `{"pages","heapMB","appsHeld"}` lines every `WUI_HEAP_PROBE_EVERY` routes
  and at `prerender:done`.

## 4. Full generate, before and after

Full `pnpm run generate` (837 routes queued, 834 prerendered), default
`--max-old-space-size=6144` plus `--expose-gc`, probe every 100 routes, same
box and node as section 1, tree eacf49ea1f; "before" swaps in the
`useLive.ts` of abfeb0bf7b (byte-identical, `diff` empty), n=2 each, run
interleaved after/before/after/before.

| run | result | wall | live heap at 400 / 800 / end | renders held at end |
|---|---|---|---|---|
| before 1 | rc 0, 834 pages | 1837 s (prerender 1699 s) | 3538 / 5931 / 5923 MB | 832 |
| before 2 | rc 134, heap out of memory after 800 pages | 397 s | 3604 / 5924 MB / died | 832 at 800 |
| after 1 | rc 0, 834 pages | 208 s (prerender 109 s) | 839 / 503 / 500 MB | 1 |
| after 2 | rc 0, 834 pages | 265 s (prerender 145 s) | 711 / 535 / 497 MB | 1 |

Before: about 6.5 MB more live heap per page, linear (1558 MB at 100 pages,
5931 MB at 800), every render held; run 1 passed only by GC-thrashing at the
limit for 28 min, run 2 died. After: the live heap stays flat at 0.5..0.93 GB
over the whole run (the held count goes up and down as renders finish and
are collected), so master has about 5 GB of room at 6144 MB.
