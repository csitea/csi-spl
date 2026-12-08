# First-screen floor, headroom rule and lazy-loading plan (2026-12-08)

Issue SPL-7454, epic SPL-2402, spec 027. Evaluation only: no product code and
no `perf-budgets.json` change in this lane. The owner's question (t1 Perf
round 25, msg 1b2f5932): what is possible with today's features, since we
cannot shrink endlessly, and can the bundle load lazily; follow-up msg
35f83d61: can bundles load by most-used and least-used features.

## 1. How it was measured

| item | value |
|---|---|
| tree | `c93112cf5d` (origin/master, 2026-12-07 22:50Z) |
| build | mock `nuxt generate` (`NUXT_PUBLIC_USE_MOCK=1`, locale `en`), the gate 10 bundle build; `perf-budget.py bundle` against `contracts/perf-budgets.json` |
| node | v22.23.5 (gate 10 `10_ci-quality.yml` pins `node-version: 22`) |
| browser | headless Chrome on the box, 16 cores, CPU throttle 1x, d1440-4g = 1440x900, 150 ms RTT, 1.6 Mbps down, 750 kbps up |
| builds | trunk n=2 (`ci_home_gzip_kb` 349.5 both; 353.1 in the source-map build used for attribution, the 3.6 KB is the map comments); padded builds at 416.1 and 482.5 KB home gzip for the KB-to-ms slope |
| attribution | client source maps, gzip per source module, 468 sources in the home set, n=1 (one source-map build) |
| coverage | Chrome JS precise coverage from `/` to the first lobby message, n=2 |
| paint | cold `/` to the first `article.msg`, n=10 per build, interleaved |
| first click | client-route to a lazy page right after the first message (cold) or after 20 s idle, n=3 per page |
| usage | prd hub request log, route table, 200 000 entries (the read limit), span 2026-12-07 14:47Z..2026-12-08 00:12Z; counts per route only, no user field read |

The scratch scripts and raw JSON stayed off the tree (box scratch dir); the
numbers below are copied from them.

## 2. What the home set is made of (349.5 KB gzip)

| group | KB gzip | executed by first paint |
|---|---:|---:|
| vendor: vue runtime | 35.2 | 59% |
| vendor: nuxt runtime + helpers | 35.0 | 48% |
| SFC templates + chunk glue (no map line) | 30.4 | n/a |
| i18n core catalogue (en) | 23.1 | n/a (data) |
| app: client, live socket, auth | 17.4 | 32% |
| app: sidebar + rail | 16.3 | 35% |
| app: feed render (lobby) | 15.0 | 29% |
| app: composer | 14.6 | 36% |
| app: layout + panes | 13.4 | 43% |
| vendor: vue-i18n | 12.6 | 41% |
| app: move, archive, drag, undo | 11.3 | 6% |
| app: top bar + omnibox + search | 10.1 | 35% |
| app: message menu + shortcuts | 10.1 | 18% |
| Nuxt virtual (route table, config, i18n options) | 9.6 | 52% |
| app: user menu + workspace switch | 9.2 | 31% |
| vendor: vue-router | 9.1 | 65% |
| app: notifications + errors | 8.5 | 29% |
| app: operator + reporting | 4.6 | 32% |
| app: icons | 4.0 | 100% |
| vendor: pinia, devalue, ohash, other | 5.3 | 17..37% |
| other app modules (210 modules, none over 1.4 KB) | 54.6 | 36% |

"Executed" is the share of the module's raw bytes Chrome ran before the first
lobby message (function-level coverage). Every imported module runs its top
level, so a low share means "imported, defined, not used yet": exactly what
lazy loading can move.

Coverage, n=2: 48.6% and 48.8% of the home bytes run before the first
message (raw 463.6 of 954.0 KB). Before the first message the browser also
fetches 46 chunks outside the home set (127.2 KB gzip, 45.8 KB of it run):
the lobby page and its children, loaded after hydration. Total JS on the
wire to the first message: 547 KB (trunk, p50 of n=10).

## 3. Paint trade-off: ms per KB

| build | home KB gzip | first message p50 (n=10) | min..max | FCP p50 |
|---|---:|---:|---:|---:|
| trunk | 349.5 | 7 284 ms | 7 062..7 823 | 1 918 ms |
| +66.6 KB | 416.1 | 7 644 ms | 7 340..8 034 | 2 134 ms |
| +133.0 KB | 482.5 | 7 951 ms | 7 714..8 647 | 2 082 ms |

Slope: +360 ms for +66.6 KB (5.4 ms/KB) and +667 ms for +133.0 KB (5.0 ms/KB).
**About 5 ms of first-message p50 per KB of home gzip on d1440-4g.** The
spread inside one build (~760 ms) is far larger than the 1.5 KB a typical
feature adds (~8 ms), so a single feature is not measurable in paint; only
the accumulation is.

The first message at 7.3 s is mostly not the home bundle: at 5 ms/KB the
whole 349.5 KB accounts for about 1.7 s. The rest is the after-hydration
chunks, the view fetches and the 150 ms round trips.

## 4. The floor

| layer | KB gzip | movable? |
|---|---:|---|
| framework: vue, nuxt, vue-router, vue-i18n, pinia, small vendor | 97.2 | no (the app needs it to hydrate) |
| Nuxt virtual (route table, config, i18n options) | 9.6 | no (generated) |
| SFC templates + glue | 30.4 | only with the components they belong to |
| i18n en catalogue | 23.1 | partly: per-section lazy catalogues (used share not measured: the key-match run failed) |
| app code, modules with >=15% executed | ~142 | no, the first paint uses it |
| app code, 101 modules with <15% executed | 47.2 | yes: the lazy candidates |

- **Theoretical floor** (only the bytes the first paint executes, gzip-
  weighted): about 166..186 KB. No module-granular build reaches it; it is
  a lower bound, not a target.
- **Realistic floor with today's features**: 349.5 minus the low-risk
  candidates (~28..39 KB, section 6) = about 311..321 KB; the lower end,
  ~300 KB, also needs part of the catalogue moved, whose used share is not
  measured (section 6, candidate 3). So **about 300..320 KB**, i.e. 30..50
  KB (150..250 ms p50) below today.
- Below ~300 KB each further KB means splitting modules the first paint
  partly uses: the cost rises and the gain is under the paint noise.

## 5. Headroom rule (proposal for spec 027)

Today the ratchet sets `ci_home_gzip_kb` to exactly the measured value after
each perf row, so a 0.2 KB feature fails the gate (SPL-7385 +1.5 KB and
SPL-7387 +0.2 KB are blocked; SPL-7332 lands with 74 B to spare).

Proposal: **ceiling = last measured + a fixed feature allowance of 5 KB**.

- The perf row that lowers the bundle sets the ceiling to its measured value
  plus 5 KB, not to the value itself.
- Reviewed features spend the allowance without a perf row first. 5 KB is
  about 25 ms of first-message p50 (section 3), under the run-to-run spread.
- When less than 1 KB of allowance remains, the next perf round carries a row
  that wins it back (one of section 6), and that row re-arms the 5 KB.
- The measured base still only ratchets down; only the allowance on top is
  fixed.
- A stop at the realistic floor: no perf row is asked to go below ~300 KB;
  below it perf rounds target paint ms (after-hydration chunks, view
  fetches), not home KB.

## 6. Lazy-loading plan: top 10 candidates

Ranked by KB moved per unit of risk. KB is gzip in the home set; "executed"
is from section 2.

| # | candidate | how | KB | executed | risk |
|---:|---|---|---:|---:|---|
| 1 | move, archive, drag, undo (`useMove`, `move-apply`, `move`, `move-drag`, `topic-archive`, `useDragReorder`, `useArchiveUndo`, `useDeleteUndo`, `reselect-row`, `useSidebarRowKeys`, `place-popover`; not `UndoSnackbar`, see 8) | dynamic import on first drag start or menu move/archive | 10.6 | 6% | low: the first drag waits one chunk (~150..250 ms) |
| 2 | message menu + shortcuts (`msg-menu`, `msg-shortcuts-dom`, `useMsgShortcuts`, `add-to-note`, `link-target`, `slash-focus`) | load on first message hover, menu open or keydown | 10.1 | 18% | medium: the first shortcut press must not be lost (queue the key) |
| 3 | i18n catalogue per section | split the en catalogue: first-screen keys stay, dialog and settings keys lazy per section | up to 23.1 | not measured | medium: a missing-key flash if a section opens before its catalogue |
| 4 | user menu + workspace switch (`UserMenu.vue`, `user-menu`, `TenantDropBox`, `tenant-host`) | `defineAsyncComponent` on open | ~5..9 | 14..31% | low |
| 5 | notifications + errors (`ErrorNotice`, `PlainErrorNotice`, `errorJournal`, `notify`) | async components, loaded on the first error or notice | ~3..8.5 | 0..29% | low: an error must still render if its chunk fails (keep a plain fallback) |
| 6 | operator + reporting (`operator-console`, reporting) | load for the operator role only | 4.6 | 32% | low |
| 7 | composer extras (`mention-autocomplete`, `code-view`, file preview) | load on first `@`, first attach, first code block | ~3..4 | 4..29% | low |
| 8 | dialog and snackbar shells (`UiDialog` 1.4, `UndoSnackbar` 0.7; `UndoSnackbar` is imported by 15+ components outside candidate 1, so only an async shell removes it) | async on first open | ~2 | 0..9% | low |
| 9 | view API helpers (`view-api-core`, `view-api`) | check the importer; move behind the views that call them | ~2 | 2..8% | medium: shared client code |
| 10 | feed code-block and rich render (`channel-feed-core`, `code-blocks`) | split the rich-render path from the plain render | ~3..6 | 16..32% | medium: the lobby renders code blocks on first paint when a post has one |

Not candidates: the vendor layer, the Nuxt route table (generated) and the
icon set (100% executed).

Low-risk sum (1, 4, 5, 6, 7, 8), adding the row ranges, `UndoSnackbar`
counted in row 8 only: 10.6 + 5..9 + 3..8.5 + 4.6 + 3..4 + 2 = about
28..39 KB, i.e. 140..195 ms p50 and the allowance for the blocked SPL-7385
and SPL-7387 several times over.

**Perf round 26 rows**: (a) candidate 1; (b) candidates 4 + 5 + 8 (async
shells, one row); (c) candidates 6 + 7; (d) candidate 2 with the key queue;
(e) measure the used share of the catalogue, then candidate 3. Each row
ratchets with the 5 KB allowance of section 5.

## 7. Usage-tiered bundles (owner msg 35f83d61)

Yes, it is possible, and Nuxt already provides the mechanism: each page is
its own chunk. Today those page chunks load on navigation only, and all
first-screen code is one tier. A usage-tiered split has three tiers:

1. **first bundle**: the lobby, sidebar, feed and composer core;
2. **idle prefetch**: the most-used features off the first screen, fetched
   after the first message when the network is idle;
3. **on first use**: the least-used features.

### 7.1 Usage data (prd hub requests, n = 200 000 entries, ~9.4 h span)

Counts per API route group, aggregated; no user field was read.

| feature (hub route) | requests |
|---|---:|
| topics view (`/v1/view/topics*`) | 6 675 |
| roster (`/v1/view/roster`) | 2 972 |
| channels (`/v1/view/channels`) | 2 724 |
| flow (`/v1/view/flow`) | 2 252 |
| issues (`/v1/view/issues`) | 2 035 |
| notes doctree (`/v1/workspace/doctree*`) | 985 |
| calendar reminders (`/v1/calendar/reminders`) | 215 |
| channel moves (`/v1/operator/channel-moves`) | 113 |
| hours (`/v1/me/hours`) | 57 |
| file downloads (`/v1/files/{hash}`) | 50 |
| search (`/v1/view/search`) | 23 |
| operator calendar, workspaces, invites, fleet | 3..8 each |

Limits: these are API calls, not page opens; they include agents and polls
(the issues and reminders counts are partly sidebar badges and timers), and
the read hit the 200 000-entry limit, so the span is 9.4 h, not 7 days.
The WUI records no route-open counts today. A trustworthy ranking needs an
aggregated per-route open counter in the WUI (count per route per day, no
user id); that is a small product change for its own row.

### 7.2 What it saves and what a first click costs

- **Saved on the first screen**: only what moves out of the home set. The
  pages (calendar, notes, roadmap, costs) are already outside it; the tiered
  split adds the in-page features of section 6 (~28..39 KB at low risk).
- **First click on a lazy page today** (d1440-4g, n=3, median):

| page | cold click | after 20 s idle | JS fetched on click, cold / idle |
|---|---:|---:|---:|
| /calendar | 1 490 ms | 1 510 ms | 56.8 / 47.8 KB |
| /notes | 547 ms | 583 ms | 22.8 / 12.0 KB |
| /roadmap | 726 ms | 536 ms | 17.2 / 7.8 KB |

  A 20 s idle wait did not help calendar or notes today: the page chunks
  are not prefetched, only some shared chunks are. Roadmap fell 726 -> 536
  ms, as some of its shared chunks were already loaded (n=3). Tier 2
  (idle prefetch of the most-used pages, e.g. notes and calendar) would remove most of the ~48 KB the calendar
  click still fetches, at no first-screen cost (prefetch starts after the
  first message). Not measured with prefetch on; it is the expected effect.
- **Cost of tier 3 on a first click**: one round trip plus ~5 ms per KB on
  d1440-4g, i.e. ~200 ms for a 10 KB feature, once per session (estimate
  from section 3, not measured per feature).

## 8. Decisions for the owner

1. Adopt the headroom rule: ceiling = last measured + 5 KB allowance (~25 ms
   p50), re-armed by each perf row.
2. Accept the realistic floor (~300..320 KB with today's features): perf
   rounds stop cutting below it and target paint ms instead.
3. Approve the usage-tiered split: round 26 rows (a)..(e) for tier 3, idle
   prefetch of the most-used pages for tier 2, and an aggregated per-route
   open counter in the WUI so the tiers follow real use.
