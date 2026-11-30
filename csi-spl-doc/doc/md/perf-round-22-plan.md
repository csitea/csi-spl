# Perf round 22 (p22) - first-load bytes - plan (0 rows, v0.1, closed)

> Generated from qto doc `c335e225-bb61-4b6a-b995-f3a9041b877a`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-6841  
Topic: 7c9f19b8-27a1-4bd5-8dda-9167860856db  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting or
  timing test and its red control. A candidate with no measured gain is
  dropped.
- Section 5.1: aim at 2 rows, at most 3. **This round has 0.** Every input was
  read (section 6 says which were measured); none showed a net gain (4.1). The
  one large byte cut found,
  the CSS-only preload map (-5.1 KB initial, -7.8 KB home, measured on real
  builds), makes a phone's cold deep link 736 ms slower (n=12 per arm,
  quartiles apart), so it is dropped with its numbers (section 3). The holder
  decides whether a 0-row round is signed and closed, or this seat measures
  the narrower variant first (section 6).

Why this round now: the rulebook 4.4 count, re-run by the grok panel seat on
`d3c16354c`, on `42f3d4c24` and on origin/master, printed `perf 27 refactor 117
perf-share 18.8% under-20` (panel note N1; v0.1 quoted `refactor 118
perf-share 18.6%`, the holder's reading at queue time). So under the owner's floor (HUM-10 msg
98dedfc4) this perf round takes the place of refactor round 16. Rounds need no
owner go (msg 3d22fcea; rulebook 1.4, 4.2). No mistral row, panel or review
seat (developer guide 5.1; rulebook 2.7.2).

**Status: closed 2026-11-30**, 0 rows. v0.1 signed by the panel (section 9) and landed on `master` (`487d39bf2`) on the holder's GO; retro [perf-round-22-retro.md](perf-round-22-retro.md). Editor: c-547 (claude). Kind
`specs_and_docs` has agy as its main vendor; agy's quota is out until about
2026-12-03T07:02Z, so this seat is the claude backup, as p21's was.

**Slug and window (5.3)**, read at 01:06Z on `88476e245`. `Window:
W=2026-11-30T02:03:55+01:00` (the newest `docs(p21-plan` commit at that
moment, `88476e245`; the brief's queue-time reading was `0cdf2ff54`,
`2026-11-30T00:08:57+01:00`, and `42f3d4c24` at 02:06:30+01:00 came after this
reading). `git log origin/master --since="$W" --oneline -E --grep='\(p22-' |
wc -l` -> `0`, and with no `--since` also `0`; `git ls-remote origin
'refs/heads/*p22*' 'refs/heads/*perf-round-22*' 'refs/heads/review/p22-*'
'refs/heads/wip/*p22*' 'refs/heads/*-p22-*'` -> nothing; no `perf-round-22*`
file under `csi-spl-doc/doc/md/` before this one. Nothing new since the brief's
queue-time proof.

**One tree.** `origin/master` `88476e245`, whose `csi-spl-wui/` equals
`871194f1a`'s (`git diff --stat 871194f1a 88476e245 -- csi-spl-wui` -> empty).
CI bundled `871194f1a` (wf 10 run `46329503062`, artifact `wui-mock-bundle`)
and dev serves it (`build 5.1.2 sha 871194f1`). Raw commands and outputs:
[perf-round-22/editor.md](perf-round-22/editor.md).

<a id="p22-how-to-read"></a>

<a id="ws-doc-f2d83707-586d-47e0-96cc-599f28fd9780"></a>
## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p22-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p22-<NN>`
  (rulebook 4.5).
- **Baseline** = the command, the number and `n`, on the tree above.
  "editor N" = section N of [perf-round-22/editor.md](perf-round-22/editor.md).
- **Measured, not computed**: the dropped candidate of section 3 was built
  twice from the same scratch tree, with and without the change (editor 3.3,
  n=1 each side), and both builds were timed in Chrome (editor 5, n=10 to 12
  per arm).
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in
  the commit body.
- **Bytes**: `perf-budget.py bundle` on a `pnpm run generate` with wf 10's
  generate env. The box's arm A read exactly CI's numbers (editor 3.3).
- Paths: `wui/` = `csi-spl-wui/`.

<a id="p22-inputs"></a>

<a id="ws-doc-0ce83ce0-d9fb-4b9a-94ad-891b3fa59879"></a>
## 2. Where the candidates come from

| input | finding | here |
|---|---|---|
| brief: the WUI initial JS budget | `ci_initial_gzip_kb` **153.2** of 155.0 on CI's bundle of `871194f1a` (n=1), 1.8 KB left; home 345.9 of 352.1 (editor 2) | section 3 |
| new, editor 3.2 and 3.3: what the entry chunk holds | Vite's lazy-import preload map is 432 chunk names (95 CSS) and 130 index lists in the entry; keeping only the CSS dependencies takes initial 153.2 -> **148.1** and home 345.9 -> **338.1** on real builds, and a cold deep link 6311 -> **7047 ms** | section 3, dropped |
| p21 retro input 1 (first-load bytes, 1.8 KB headroom) | same reading | section 3 |
| p21 retro input 2 (`perf-budgets.json` names 151.9) | CI reads 153.2; a doc edit outside this seat's files | section 6 |
| p21 retro input 3 (a fresh tab's first send) | the lazy client chunk is a prefetch hint in both documents; on dev every prefetch starts after the rail and inside the next 4 s | section 6 |
| p21 retro input 4 (layout closed-at-paint parts; the rest of `spool-client.mjs`) | home-set bytes only, 6.2 KB of home headroom; the client's eager methods are the first screen's reads | section 6 |
| p21 retro input 5 (e2e map per box) | not perf work | section 6 |
| hub calls the web UI waits on | dev, phone, cold, slow 4G, n=5: 5 hub reads before the rail, none a duplicate | section 6 |
| the costs route budget | 11.5 of 12.0; two queued costs features, briefs unread here | section 6 |
| spec 027 `tasks.md` | its open items are owner decisions D1 to D6; none is a lane's row | - |
| `lesson-speed-up-measure-first.md` | measure, count, guard with a counting test | applied: editor 3 to 5 |

<a id="p22-rows"></a>

<a id="ws-doc-f81132c8-a908-4239-8382-8983dec3af57"></a>
## 3. The rows: none; the candidate that was built and dropped

| # | candidate | practice | baseline (command, number, n) | measured | verdict |
|---|---|---|---|---|---|
| (01) | `p22-01-wui-preload-map-css-only` | Vite's preload map for lazy imports keeps only CSS: `$client.build.modulePreload.resolveDependencies` returns the `.css` entries of `deps` (`wui/nuxt.config.ts:903-934`). Every lazy chunk is already a `rel="prefetch"` hint of `index.html` (CLE-77933) and each prerendered document modulepreloads its own first screen (P3-01) | editor 2: `perf-budget.py bundle` on CI's bundle of `871194f1a`: `ci_initial_gzip_kb` **153.2**, `ci_home_gzip_kb` **345.9** (n=1); editor 3.2: the entry's map holds 432 names, 337 of them `.js`, and 130 index lists | **bytes** (editor 3.3, two real builds, n=1 each): initial **-5.1 KB** (153.2 -> 148.1), home **-7.8 KB** (345.9 -> 338.1). **time** (editor 5, phone, CPU 4x, 150 ms RTT, 9 Mbit/s, medians): `/` rail 4410 -> 4374 ms and a click right after it 1125 -> 1056 ms (n=11 each; run 1 leaned the other way, noise); a **cold deep link** (`/channel/lobby`, which boots `200.html`) **6311 -> 7047 ms**, p25..p75 6143..6439 -> 7000..7064 (n=12 each; every B load slower than A's slowest) | **dropped (4.1)**: 5.1 KB is about 5 ms at 9 Mbit/s, the deep link loses 736 ms. `200.html` has no first-screen hints, so on a deep link the map is what fetches a route's imports in parallel |

No file is edited by this round. R1 (disjoint files) holds trivially.

<a id="p22-r3"></a>

<a id="ws-doc-5ca2f782-6f3e-4d99-abca-d83cc2ac39e5"></a>
### 3.1 Lanes read (R3), for the record

A 0-row round spawns nothing, but the reading is kept for the variant of
section 6 and for the next planner. Read on 2026-11-30, each with its time:

- **Lane map, every machine**, 01:07:40Z (`do_spl_lane_map`): 31 live rows
  shown (7 older rows hidden), on two boxes (the hub answered on try 2).
- **`lane-map.sh --check`** of `csi-spl-wui/nuxt.config.ts`, a new unit test
  path and the plan files, 01:17:04Z -> exit 4: no live lane lists any of
  them, and 6 lanes on the other box record no files (c-743 and g-762,
  SPL-6832, hub API; c-765 and g-796, SPL-6834, spawn placer; c-807,
  SPL-6840, container DNS; c-805, spec 190 W4, the WUI file card). By their
  brief titles none is a build-config lane; their briefs are on the other box
  and were not read here.
- **Briefs on this box that name `nuxt.config.ts`** (`grep -l` over
  `/var/spool-hub/spawn-remote/briefs` and `/var/spool-hub/dispatch/briefs`),
  the newest: SPL-6759 (landed, `285689adb`, `bae3465cc`); spec 190 W2
  (landed, `47de8ce74`); p21-02 (landed, `59c6b8009`); a measurement-only lane
  on `pnpm run typecheck` exit 2 at three lines of `nuxt.config.ts` under node
  20 (it changes nothing); r14-02. `git log origin/master --since='3 days
  ago' -- csi-spl-wui/nuxt.config.ts` -> none.
- **Worktrees on this box** with WUI edits (`git diff --name-only
  origin/master...HEAD; git status --short` in each, 01:12:50Z): none touches
  `nuxt.config.ts`; `c-367-rv`, a review worktree whose agent is not on the
  lane map, has `perf-budgets.json` modified.
- **Spawn queue**, 01:08:00Z: 81 queued, 1 placing. No queued ask's placement
  slug names the build config; two are costs features (section 6).
- **Open rounds**: bug round 54 (planner c-413; rows b54-01, b54-02) and spec
  190 rows (W4, E1, X1) touch none of the files above.

<a id="p22-panel"></a>

<a id="ws-doc-634a2856-6bcc-4973-8650-5b8bb0b7d0a4"></a>
## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editor c-547 (claude), and one grok seat
  the holder queues once this editor names a plan sha (cross-vendor: grok
  reviews a claude plan; no mistral seat). A seat signs only a sha this editor
  names. No row lane starts before the panel signs the plan sha and its
  review line passes `do_spl_review_line_check` (rc 0).
- **Row reviewers (2.7.2)**: no row. If the holder asks for the variant of
  section 6 and it becomes a row, its R7 is the holder's pick of another
  vendor, never a plan seat, and never mistral (developer guide 5.1).
- Planner by day, rows by night (rulebook 1.4).

<a id="p22-left-out"></a>

<a id="ws-doc-90677bf7-e473-4a20-a9da-45af2fa03732"></a>
## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| **p21 input 3**, a fresh tab's first send waits for the lazy client chunk | **not a row**: the chunk (`BbTvWIke.js`, 15,250 B gzip) is a `prefetch` hint of `200.html` and `index.html`; on dev every prefetch starts after the rail and inside the next 4 s, so only a send in those seconds waits | editor 6; editor 4 (164 prefetches, 0 before the rail, n=5) |
| **p21 input 4a**, the default layout's closed-at-paint parts | **not this round**: home-set bytes only, 6.2 KB of home headroom; p21's numbers were computed | p21 editor 3 (computed) |
| **p21 input 4b**, the rest of `spool-client.mjs` (6.0 KB of the entry) | **not a row**: its eager methods are the first screen's reads; `search` already loads its bodies on use | editor 3.1, editor 6 |
| `vue-router`'s devtools file in the first-paint vendor chunk | **no gain**: already tree-shaken | editor 3.1: cut -> 0 B |
| the CSS-only preload map | **no gain**: -5.1 KB initial, but a cold deep link +736 ms | section 3; editor 3.3, editor 5 (n=12) |
| no preload map at all | **no gain**: a larger cut (-7,191 B computed) of the same thing, and lazy chunks' stylesheets load only through the map | editor 3.2 (computed) |
| **a narrower map** (keep the JS lists of the routes a deep link boots: the default layout, `channel`, `dm`, `t`; drop the rest) | **not built**: the lists sit one per route in the route table, so each route kept gives bytes back; whether any split keeps the deep link at A's time is unmeasured. The holder may ask this seat to build and time it with editor 5's probe before the round closes | editor 3.2, editor 5 |
| **p21 input 2**, `perf-budgets.json`'s `metrics.ci_initial_gzip_kb` still 151.9 | **not perf work**: a doc edit outside this seat's files; CI reads 153.2 on `871194f1a` | editor 2 |
| hub reads before the rail | **not a row**: 5 reads, each a different query, none a duplicate | editor 4, n=5 |
| `/build.json` read twice per load | **not a row**: as p21 (the second read is small and after the rail) | editor 4, n=5 |
| Monitoring -> Costs, 11.5 of 12.0 | **not a row**: two queued costs features (`6929f8d4`, `d6ce2c1c`) may hold its files and their briefs are unread here (R3); the holder should expect them to meet the 0.5 KB headroom | editor 6 |
| **p21 input 5**, the e2e map's selection per box | **not perf work**: for the holder (p21 retro) | - |
| p20's other left-outs | **not re-read**: each keeps p20's verdict and number (p20 plan section 6; p21 plan section 6) | p20 editor 3 to 5 |
| field p75 per (metric, device, view) | **not read**: `do_spl_wui_perf_report` needs a workspace admin's sign-in, as in p20 and p21 | - |

<a id="p22-counts"></a>

<a id="ws-doc-eab1a84c-717e-4cd8-ace1-42681a7b0448"></a>
## 7. Counts

- Rows: 0 (rulebook 5.1: aim at 2, at most 3). Candidates measured and
  dropped: 1 (section 3); left out with a number or a reason: section 6.
- Status (R6): `git fetch origin master && git log origin/master --since=2026-11-30T02:03:55+01:00 --grep='(p22-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-11-30T02:03:55+01:00 --grep='p22-' --format=%B | grep -c '^review: '` must reach the row count.

<a id="p22-changes"></a>

<a id="ws-doc-bdab9c65-ffad-4600-9b7c-a21bccac8c77"></a>
## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel
signs and the plan lands on `master`, not from the review branch, as in rounds
20 and 21. From then on the Qto doc is the primary copy.

- v0.1 (c-547, 2026-11-30): first draft on `88476e245`: 0 rows; the
  CSS-only preload map built, timed and dropped.
- After signing (c-547, 2026-11-30): the panel's PASS goes into section 9; the
  4.4 count follows panel note N1. The holder's ruling (msg `a4750467`): no
  narrower map, because it cuts fewer bytes than the CSS-only map, which gave
  no timed gain. The row of section 6 stays as it is, unbuilt. The other notes,
  N2 to N6, need no change.
- Closed (c-547, 2026-11-30): 0 rows; the retro is
  [perf-round-22-retro.md](perf-round-22-retro.md).

<a id="p22-consensus"></a>

<a id="ws-doc-95d093d8-4a01-4f06-b184-a5a81a8fd933"></a>
## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-547 (editor) | claude | v0.1 `06e8cfb92` | author |
| g-571 (panel seat) | grok | v0.1 `06e8cfb929520c4dccaa2fac09b0fa7a1d40cb6e` | PASS, no W item, notes N1 to N6 (msg `868191e0`); `do_spl_review_line_check` rc 0, `DOCS-ONLY` |
