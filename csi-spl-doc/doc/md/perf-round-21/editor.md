# Perf round 21 (p21): editor's measurements

Seat: c-222 (claude), planner and editor of [perf-round-21-plan.md](../perf-round-21-plan.md).
Every number below was read on 2026-11-29 between 12:20Z and 12:55Z on one
tree. Raw outputs stay in the measuring user's scratch dir (`<scratch>`
below); this file quotes them. Nothing was posted and nothing was written to
dev or prd.

<a id="p21e-1"></a>

## 1. The one tree

- `origin/master` at the reading: `17b281967`. Its `csi-spl-wui/` is the
  tree of `e55f43e7e`: `git diff --stat e55f43e7e 17b281967 -- csi-spl-wui`
  -> empty.
- CI bundle: wf 10 run `46260298072` (head `e55f43e7e`, success), artifact
  `wui-mock-bundle` (`gh run download 46260298072 -n wui-mock-bundle`). Older
  runs' artifacts are gone (`retention-days: 1` in
  `.github/workflows/10_ci-quality.yml`; run `45995906729` -> "no valid
  artifacts found"), so the growth since 2026-11-24 cannot be read run by run.
- Dev serves the same tree: `do_spl_wui_perf_first_load_net` printed `build
  4.9.2 sha e55f43e7` (section 4).
- Box load average was 50 to 72 during the A/Bs (`uptime` at 12:52Z: 71.61,
  66.69, 49.30). Step times swing with it; the A/B arms ran interleaved, so
  both arms of a pass saw the same load.

<a id="p21e-2"></a>

## 2. First-load bytes (CI's own bundle)

`python3 csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub <CI bundle>
--budgets csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`
(n=1; the script computes the gzip itself, so the box's node does not enter):

```
DOC 200.html 3 chunk(s) gzip 154.3 KB
DOC index.html 101 chunk(s) gzip 343.7 KB
PASS ci_initial_gzip_kb 154.3 <= 155
PASS ci_home_gzip_kb 343.7 <= 352.1
```

The basis in `perf-budgets.json` is `ci_initial_gzip_kb` 151.9 (SPL-6342,
2026-11-24): +2.4 KB in five days, and 0.7 KB is left under the ceiling.
The three first-paint chunks of `200.html` (`gzip -9c <f> | wc -c`): the entry
`CtTrtbun.js` 97,705 B, `CYZme6x6.js` 40,921 B and `CAqfdXUJ.js` 18,905 B.

<a id="p21e-3"></a>

## 3. What the entry chunk holds (box build with sourcemaps)

The box has node 20.20.2, and CI runs node 22 (`71d9941e3`). Nothing was
installed. So the attribution comes from a box build of the same tree, and
it is used ONLY to name modules, never as the budget reading:

`git archive e55f43e7e csi-spl-wui | tar -x -C <scratch>`, then in it
`pnpm install --frozen-lockfile --prefer-offline --config.engine-strict=false`,
and `pnpm run generate` with `NUXT_CLIENT_SOURCEMAP=true` plus wf 10's
generate env (1 m 38 s). `perf-budget.py bundle` on that build gives
`ci_initial_gzip_kb 154.3`, the same as CI's artifact (n=1).

Per source module, the bytes the sourcemap maps to it inside the entry
chunk (raw, and gzip of that module's code alone), top rows:

| module | raw B | gzip B |
|---|---|---|
| `src/utils/spool-client.mjs` | 18,012 | 6,673 |
| `.nuxt/routes.mjs` (the route table) | 16,586 | 3,660 |
| `src/stores/channel.ts` | 12,507 | 4,663 |
| `src/utils/channel-feed-core.mjs` | 10,245 | 3,650 |
| `src/stores/notification.ts` | 6,646 | 2,906 |
| `src/utils/auth-client-core.mjs` | 6,361 | 2,447 |
| `src/utils/notify.mjs` | 4,561 | 1,859 |
| `src/composables/errorJournal.mjs` | 4,281 | 1,773 |
| `src/utils/error-journal-format.mjs` | 3,370 | 1,501 |

Source growth of the eager modules, `git show <sha>:<file> | wc -c` from
69dc02d2f (the SPL-6342 basis) to e55f43e7e: `spool-client.mjs` 41,073 ->
43,869, `stores/channel.ts` 38,440 -> 42,110, `stores/notification.ts` 25,918
-> 27,165. In `spool-client.mjs`, `git blame` dates the eager methods added
since 2026-11-24: `setRequester`, `canTopicSelect`, `topicSelect`,
`canMulticastCheck`, `multicastCheck`, and the multicast field of
`sendMessage`.

**What a cut is worth (computed, not measured).** A script removes the code
the sourcemap maps to the named source lines from the built entry chunk and
gzips the rest (`-9`). It leaves dangling names and adds no lazy stubs, so it
bounds a cut; it is not a build. Lines are of `e55f43e7e`.

Its control is Python `gzip.compress(level 9)` of the box build's entry
`BVBDG2y9.js` (286,410 B raw, with its `sourceMappingURL` line): 97,796 B.
CI's entry `CtTrtbun.js` reads 97,705 B with `gzip -9c`, 97,774 with Python
level 9 and 97,962 with node's `zlib.gzipSync` (level 6, what
`perf-budget.py` uses, as KiB = bytes / 1024). Re-run at 14:3xZ on the same
build, `python3 cut.py BVBDG2y9.js <ranges>`: control 97,796 -> 97,796;
row 01's three bodies 97,796 -> 97,221 (-575); row 02's half 97,796 -> 97,377
(-419). Only the differences are used: about -0.56 and -0.41 KB.

| cut from the entry chunk | raw B | gzip B |
|---|---|---|
| none (control) | 0 | 0 |
| `spool-client.mjs` `sendMethods` (944-999), `topicSelect` (1015-1022), `multicastCheck` (1027-1035) | -2,025 | -575 |
| `error-journal-format.mjs` display half without `ageParts` (180-237, 278-346) | -1,323 | -419 |
| both | -3,348 | -995 |
| all of `spool-client.mjs` (the ceiling of any split) | -18,012 | -5,872 |
| all of `error-journal-format.mjs` | -3,370 | -1,128 |
| `stores/notification.ts` (not a candidate: the unread state is first screen) | -6,646 | -2,334 |

`DebugPanel.vue` is the only reader of the display half besides `ageParts`
(`grep -rn "groupByOrigin\|summariseRecord\|formatRecords\|shouldCollapseOnRouteChange" src`
-> `components/common/DebugPanel.vue` and the re-export in
`composables/errorJournal.mjs`). It is its own chunk, linked from
`index.html` as `rel="prefetch"` only and absent from `200.html`, so the
half leaves the first load and the home set does not grow. `ageParts` stays
eager: `components/IssueHistory.vue` imports it from `errorJournal.mjs`.

<a id="p21e-4"></a>

## 4. First load on a phone, network (dev, read-only)

`ENV=dev PFL_N=5 PFL_PROFILES=m390 PFL_CACHES=cold PFL_NET=fast4g ./run -a
do_spl_wui_perf_first_load_net` (csi-spl-orc; 390 x 844, 150 ms RTT,
9 Mbit/s; it signs in as the env's test member, loads and reads, and never
posts), 12:41Z:

| first load (median / p90) | m390-cold (n=5) |
|---|---|
| rail visible ms | 1881 / 3251 |
| requests before rail | 165 / 166 |
| KB before rail (wire) | 931.2 / 935.5 |
| js before rail (n / KB) | 128 / 791.1 |
| api before rail (n / KB) | 7 / 11.3 |
| prefetch before rail | 0 / 0 |

Hub reads, counted over the 5 loads:

| read | before rail | 4 s after |
|---|---|---|
| `/api/v1/auth/session`, `/v1/view/me`, `/v1/view/roster`, `/v1/view/channels` | 5 each | 0 |
| `/v1/view/topics?limit=50` | 5 | 0 |
| `/v1/view/topics?...dm=true&dm_counts=true` | 4 | 1 |
| `/v1/view/search/operators` | 3 | 2 |
| `/build.json` | 6 | 4 |
| `/v1/view/issues?assignee=me` and `?limit=1` | 0 | 5 and 5 |

The repeated paths are different queries (rounds 0 to 2 listed request by
request). `view/channels` is read once per load (p20-06's effect; p20 saw it
twice). No hub read is a duplicate, so there is no hub row.

<a id="p21e-5"></a>

## 5. Clicks on a phone, CPU A/Bs (CI's mock bundle, localhost)

The CI bundle above is served by `node src/node/test/serve-generated.mjs
--root <bundle> --port <p>` (csi-spl-wui) and driven by a scratch puppeteer
probe (not committed): 390 x 844, touch, DPR 3, CPU 4x, no network throttle.
Per round it loads `/`, opens the Channels tab, then times two steps, each
ending when its target is first on screen: **channel open** (`#lobby` -> the
first card, `[aria-describedby=feed-open-hint]`) and **topic open** (the first
card -> `[data-test=topic-root]`). It takes a V8 sampling profile (200 us)
per step and credits a native layout getter's self time to its caller.

The arms are bundle copies that differ in ONE patched chunk, run interleaved
(A, X, A, X ...), 4 runs x 3 rounds, n=12 per arm and step:

- **A**: CI's bundle as built.
- **B** (12:28Z to 12:31Z): `fitStrip` reads no width
  (`String(nt(e.clientWidth,ul(e).length))` -> `String(nt(390,ul(e).length))`
  in the default-layout chunk) and `measureJump` reads nothing
  (`function d(){if(` -> `function d(){if(1||` in the live-feed chunk): the
  best case of p20-01 and p20-04.
- **C** (12:45Z to 12:49Z): Vue's TransitionGroup records no position on
  render (`(s.push(t),B(t,G(t,p,r,n)),Ye.set(t,st(t.el)))` ->
  `(B(t,G(t,p,r,n)))` in the Vue runtime chunk): the best case of a LiveFeed
  that skips FLIP while its `:css` is false.

Self ms per open (mean of the 4 runs; each run's value in brackets where it
decides):

| step, site | A | B | A, 2nd pass | C |
|---|---|---|---|---|
| channel open, `fitStrip` (`useLoopStrip.ts:170-174`) | 30.9 [23.6 38.4 25.7 35.8] | gone | 84.3 | 97.4 |
| channel open, `readSnap`'s `getBoundingClientRect` (`useLoopStrip.ts:100-123`) | under 2 | **43.7** [43.2 32.7 25.9 72.9] | under 2 | under 2 |
| channel open, TransitionGroup `getBoundingClientRect` | 51.3 [32.1 60.1 33.1 79.9] | 57.3 | 72.7 | gone |
| topic open, `measureJump` (`useLiveFeedThreadEnds.ts:33-51`) | 18.7 [13.5 5.6 11.8 43.7] | gone | 19.6 | **33.7** |

Step time in ms (n=12; median, then p25..p75):

| step | A | B | A, 2nd pass | C |
|---|---|---|---|---|
| channel open | 442 (322..794) | 481 (332..1354) | 901 (835..1631) | 1208 (825..1817) |
| topic open | 253 (205..452) | 232 (191..697) | 738 (379..865) | 799 (657..929) |

Reading: each step pays ONE forced layout of the new view. Deleting the
reader that pays it moves the cost to the next reader (B: into `readSnap`; C:
into `fitStrip` and `measureJump`), and no arm is faster than its A outside
the noise. The second pass ran at load average ~70, hence its larger times.

Reads per step (a counting wrapper on the layout getters, n=5 rounds, CI's
bundle, 12:32Z): on channel open, `fitStrip` reads `clientWidth` 2 times and
`readSnap` reads 26 `getBoundingClientRect`, 2 `clientWidth` and 2
`scrollWidth`. On topic open, `measureJump` reads `scrollTop`,
`scrollHeight` and `clientHeight` 2 times each (p20-04 expected 3 triggers and
3 reads; 2 are seen).

<a id="p21e-6"></a>

## 6. Slug and window (rulebook 5.3)

Read at 12:20Z on `17b281967`:

- `W=$(git log origin/master -1 --format=%cI -E --grep='^docs\(p20-plan')` ->
  `2026-11-24T21:21:34+02:00` (`92caf63c2`).
- `git log origin/master --since="$W" --oneline -E --grep='\(p21-' | wc -l` -> `0`.
- `git ls-remote origin 'refs/heads/review/p21-*' 'refs/heads/wip/*p21*' 'refs/heads/*-p21-*' 'refs/heads/*perf-round-21*'` -> nothing.
- `ls csi-spl-doc/doc/md/ | grep perf-round-2` -> `perf-round-20`,
  `perf-round-20-plan.md`: no `perf-round-21*`.

<a id="p21e-7"></a>

## 7. Perf round 20's unserved rows

`git log origin/master --format='%h %s' --grep='(p20-'` -> rows 02, 03, 05
(`95650995f` and its fix `589a62983`), 06 and 07; no 01, no 04.
`git ls-remote origin | grep -E 'p20-0[14]'` -> nothing; the spawn queue at
12:37Z names neither. `git log origin/master -- <file>`: `useLoopStrip.ts`
last changed in `c81086c16` (2026-10-16) and `useLiveFeedThreadEnds.ts` in
`22d363c9e` (2026-10-21), so both are as p20 measured them. No
`perf-round-20-retro.md` exists.

- **p20-01** (`fitStrip` reads the width once): **left out, measured**.
  Section 5 arm B: `fitStrip`'s 30.9 ms becomes `readSnap`'s 43.7 ms, and
  channel open goes 442 -> 481 ms median (n=12). This is p20's own drop risk
  W1, now measured.
- **p20-04** (`measureJump` once per frame): **left out, measured**. Even
  reading nothing (arm B, the upper bound of any batching), topic open goes
  253 -> 232 ms median with overlapping quartiles (n=12). Arm C shows its
  cost is the view's layout (18.7 -> 33.7 ms when another reader goes).
  Batching keeps one of the 2 reads, so it saves less than B.

<a id="p21e-8"></a>

## 8. Seat state (for a restart of this seat)

At 14:4xZ, 2026-11-29:

- Plan v0.1 `ea91beb289391f5578694574097d7b3a64f3452e` got grok g-270's
  FAIL (msg `cd060d51`; W1 must fix, N1 to N5); the holder sent it back
  (msg `0b7042b3`, task `d72ac41d-3726-5587-94c9-4e5a164b3357`).
- Plan v0.2 fixes W1 and N1 to N5 (plan section 8). Its sha is the head of
  `review/c002-perf-round-21-planner` once pushed, named to the holder on
  task `d72ac41d-3726-5587-94c9-4e5a164b3357`; g-270 re-reviews it.
- Waiting for: g-270's verdict on v0.2, then its review line through
  `do_spl_review_line_check` (rc 0) and the holder's confirmation before
  the plan lands on master (`PUSH_BRANCH` unset), then the Qto import
  (`do_spl_doctree_import_md`, `QTO_FS=repo`, `TENANT_ID=t1`).
- Row 01 is batch 2: it waits for SPL-5028 V2 (`review/c003-spl5028-s158-v2-operator-readiness-row-grok`) to land or end.
- After the rows land, this seat writes the close record (with
  `Closes: SPL-6813` in the last paragraph of its commit message) and
  `perf-round-21-retro.md`, and folds the rows' `ci_initial_gzip_kb` into
  spec 027's basis. It exits only on a message whose body starts with
  ACCEPTED.
- Scratch, not committed: the CI bundle and its patched copies, the probe,
  the sourcemapped box build and the cut script, under the measuring
  user's scratch dir.
