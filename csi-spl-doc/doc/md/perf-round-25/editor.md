# Perf round 25 (p25) - editor notes (c-999, claude)

Raw commands and outputs behind [perf-round-25-plan.md](../perf-round-25-plan.md).
Read 2026-12-04 from 21:19Z on `origin/master` `6230d11a1` unless stated. Times UTC.

## 1. Why this round, window and slug (rulebook 4.4, 5.3)

- 4.4 count, 21:22Z, on `6230d11a1`:
  `git fetch -q origin master && git log origin/master --since='14 days ago' --format=%s | grep -oE ... | awk ...`
  -> `perf 15 refactor 77 perf-share 16.3% under-20`. The brief's reading on
  `d360a5977` was `perf 15 refactor 86 perf-share 14.9% under-20`; both under.
- Window: `W=$(git log origin/master -1 --format=%cI -E --grep='^docs\(p24-plan')`
  -> `2026-12-01T23:08:17+01:00` (`9f617d60f`, the signed p24 plan).
  v1.0 (panel N1): after this round's p24 close landed the same command reads
  `2026-12-04T22:25:07+01:00` (`2289c4744`); the plan uses that W. Slug proof
  re-read 22:58Z on `1bc67fb6a`: `(p25-` commits 0, `*p25*` /
  `*perf-round-25*` branches only this round's two review branches, no
  `perf-round-25*` doc on master.
- Slug proof, 21:22Z: `git log origin/master --oneline -E --grep='\(p25-' | wc -l` -> `0`;
  `git ls-remote origin 'refs/heads/*p25*' 'refs/heads/*perf-round-25*' | wc -l` -> `0`;
  `ls csi-spl-doc/doc/md/ | grep -c perf-round-25` -> `0`.

## 2. Bytes baseline: `ci_home_gzip_kb` on the CI runner

The CI runner's node is **22.23.5**, not the 20.20.x the brief and the budget's
basis text name: gate 10's generate job prints `node: v22.23.5` (job
144842504376, 05:26Z), and c-565's report (section 1) dates the switch to
`71d9941e3` (11-24, SPL-5070). The budget's basis text still says 20.20.2; that
is a doc fix for the lane that next edits the basis (the ceiling-raise lane).

Gate 10 generate job, `perf-budget bundle` line, newest master runs (job log
via `gh api repos/csitea/csi-spl/actions/jobs/<id>/logs`):

| run | head | ci_home_gzip_kb | ci_initial_gzip_kb |
|---|---|---|---|
| 47419977010 | `aae9646dc` | 351.7 | 154.3 |
| 47412931588 | `ffb5a15d5` | 351.7 | 154.3 |
| 47408695701 | `5a4f79d4f` | 351.7 | 154.3 |
| 47401165882 | `5bbfbda5f` | 351.7 | 154.3 |
| 47399759671 | `5bbfbda5f` | 351.7 | 154.3 |
| 47368219095 | `18255ffc7` | 351.5 | 154.3 |
| 47273665281 | `93af2ddd4` | 351.5 | 154.3 |

- `git log -1 origin/master -- csi-spl-wui` -> `ffb5a15d5` (SPL-7244);
  `git diff --stat ffb5a15d5 6230d11a1 -- csi-spl-wui` -> empty. So the WUI tree
  of trunk is `ffb5a15d5`'s, read **351.7 KB, n=2** (runs 47412931588 and
  47419977010), same as every run since `45dd104ff`.
- The same artifact (`wui-mock-bundle` 15886881355 of run 47419977010),
  re-read on this box: `python3 csi-spl-orc/src/bash/scripts/perf-budget.py
  bundle --pub <artifact> --budgets <perf-budgets.json>` -> `ci_home_gzip_kb=351.7
  ci_initial_gzip_kb=154.3` (the runner's build, this box's gzip: the same).
- Ceiling 352.1 (`perf-budgets.json` `ceilings.ci_home_gzip_kb`): **0.4 KB of
  headroom** on trunk.

## 3. Paint baseline: cold `/` -> first lobby message, `d1440-4g`, n=10

The runner's own bundle (section 2's artifact), served by
`tests/e2e/lib/serve-hosting-h2.mjs` on this box (TLS + h2, port 18443), Chrome
mapped to it (`LOCAL_MAP`), mock mode:

```
BASE=https://p25.example.test:18443 LOCAL_MAP=127.0.0.1:18443 MOCK=1 N=10 PROFILES=d1440-4g \
  OUT=<dir> PUPPETEER_CORE=<wui node_modules>/puppeteer-core/lib/puppeteer/puppeteer-core.js \
  node tests/e2e/perf-baseline-live.proof.mjs
```

Run 1, 21:44Z to 21:59Z: `perf-baseline-live.proof.mjs` with the command
above. Its `cold / first topic row` is empty: `home.firstRow` is `-1` in all 10
rounds (`baseline.json`). A desktop `/` goes to `#lobby`
(`src/utils/home-target.ts` `lobbyHomeTarget`, owner t1 e4bfddb1 msg a78e06c8,
"Remove the whole topics view"); the probe still waits for `a.topic-row`
(`:255`), which no component renders any more (`grep -rn topic-row
src/components/*.vue` with a `class=` -> none). A Chrome read of the served `/`
ends on `/lobby` with no `a[href*="/t/"]`. The same run's other columns (all 10
rounds `loaded`, load / cores p50 1.64, longest connect p50 4 ms): cold
`/lobby` first message p50 / p95 4,385 / 4,666 ms, cold `/` FCP 1,888 / 2,260
ms, cold JS 870.9 KB on the wire, 429 requests.

Run 2, 21:59Z to 22:01Z: what `index.html`'s closure gates now, cold `/` until
the first `article.msg` of `#lobby`, the probe's `d1440-4g` network (150 ms
RTT, 1.6 Mbps down, 750 kbps up, CPU 1x), 1440 x 900, a fresh browser context
and a cleared cache per round, the same server and bundle (a scratch script,
`home-paint.mjs`, kept by this seat; the row lanes may copy it):

| round | first lobby message ms | FCP ms | load / cores | ended on |
|---|---|---|---|---|
| 0 | 7,290 | 2,232 | 1.65 | /lobby |
| 1 | 7,344 | 1,916 | 1.70 | /lobby |
| 2 | 7,569 | 1,876 | 1.68 | /lobby |
| 3 | 6,859 | 1,984 | 1.66 | /lobby |
| 4 | 7,072 | 1,896 | 1.65 | /lobby |
| 5 | 7,343 | 2,264 | 1.68 | /lobby |
| 6 | 7,082 | 1,860 | 1.71 | /lobby |
| 7 | 6,852 | 1,840 | 1.68 | /lobby |
| 8 | 6,990 | 1,844 | 1.61 | /lobby |
| 9 | 7,301 | 1,888 | 1.64 | /lobby |

**p50 7,290 ms**, min 6,852, max 7,569 (n=10). Every round ran with load /
cores over 1, so this is a loaded-box reading; a row's before and after must be
read interleaved on one box (plan section 4).


## 4. Where the bytes are (c-565's report, SPL-7252, re-read)

The holder passed on c-565's FINAL read-only report (ask 55ef034b; msg
ac8c1e35, 21:3xZ). Its findings, as used here:

- Growth: home 334.6 KB on 11-24 (Nuxt 4 landed) -> 352.1 on 12-02, +17.5 KB in
  8 days, while `ci_initial_gzip_kb` stayed at 153.2..154.3. **Nuxt 4 is not the
  cause**: its own step was -1.8 KB in CI (-1,475 B locally).
- The 4 largest windows grew through (a) a store or util an eager component
  starts to import (TopBar -> `stores/topicSelect` +1,671 B), (b) mock code in
  the same module as real code (`utils/operator-console.mjs` +1,405 B), (c) the
  core catalogue (+80..+1,036 B per window; +3.9 KB in all, about 22% of the
  growth). No window grew through a dialog: the dialogs stay lazy.
- Home split on `93af2ddd4` (109 chunks, 359,971 B): entry 98,056; vue runtime
  41,089; default layout 38,551; en core catalogue 25,965; vue-router vendor
  18,934; MessageComposer 15,490; 103 others 121,886.
- Cuts, built by c-565 on `d360a5977` (base 359,975 B), node 22.23.5, n=1 each:
  catalogue cuts 1+2 -4,870 B; cut 1 alone -2,291 B (so cut 2 alone about
  -2,579 B, by difference, not built alone); operator mock to its own module
  -1,228 B. Estimates only: TopBar's selection store about -1.7 KB; the pause and
  bulk helpers up to about -1.2 KB.
- Rebuild noise: CI reads one tree the same every time (n=98 runs, 31 trees);
  locally two checkout paths differ by 5 B, all in the entry chunk.

This seat did not rebuild c-565's cuts (no WUI toolchain in this worktree;
the brief installs nothing). Each row's lane builds its own before and after
(plan section 4).

## 5. The candidate sites, read on `6230d11a1`

### 5.1 Cut 2: the tenant-settings section labels

- `csi-spl-wui/src/utils/tenant-settings-nav.ts`: `TENANT_SETTINGS_SECTIONS`
  (:28), `FLEET_LOAD_SECTION` (:45), `tenantSettingsSections` (:61),
  `tenantSettingsVisible` (:83), `tenantSettingsSectionOf` (:91). The section
  objects carry `label: 'tenant_settings.<...>'` literals, so every file that
  reaches this module puts those keys in core.
- `grep -rn "tenant-settings-nav" src | grep import`: `ChannelSidebar.vue:738`,
  `UserMenu.vue:292`, `usePaletteItems.ts:24`, `pages/lobby.vue:75` import only
  `tenantSettingsVisible` (a boolean); `composables/useTenantSectionGate.ts:17`
  imports `TENANT_SETTINGS_SECTIONS`; only `pages/tenant-settings.vue:47` and
  `pages/tenant-settings/index.vue:10` use the labelled list. Those two pages
  are not first-screen pages, so `i18n-more.client.ts` merges the rest
  catalogue before they resolve (`router.beforeResolve`).
- What the module costs the core catalogue, read only on the main checkout at
  `6230d11a1` (the tree's own `split-catalogue.mjs`, node 20.20.2, n=1):
  `keysNamedBy(firstScreenFiles(), en)` -> 1,706 core keys, 214 of them
  `tenant_settings.*`; the same with `utils/tenant-settings-nav.ts` taken out of
  the file set -> **143 keys fewer** (all `tenant_settings.*`, about 9.7 KB of
  raw key + value text). Most come in through the prefix rule: the label
  literal `'tenant_settings.performance'` keeps `performance_title`,
  `performance_hint`, `performance_window`, `performance_days`, ... The
  graph's reach on the same tree: `tenant-settings-nav.ts` true,
  `useTenantSectionGate.ts` **false**, `operator-console.mjs` true,
  `spool-client-lazy.mjs` true (through a dynamic import),
  `stores/topicSelect.ts` true, `utils/issues-bulk.ts` true; 658 files reached.

### 5.2 Cut 3: the operator mock

- `csi-spl-wui/src/utils/operator-console.mjs` (397 lines): `operatorMockSeed`
  (:147), `mockOperatorList` (:175), `mockOperatorCreate` (:181),
  `mockOperatorPatch` (:203), `mockOperatorArchive` (:217), and the mock's
  readiness fixtures from `OPERATOR_MOCK_READINESS_KEY` (:331) on.
- Real code that the first screen needs from the same module:
  `stores/operator-pane.ts:16` imports `normalizeOperatorWorkspaces`,
  `operatorConsoleVisible`; `utils/agent-caps.mjs:16` imports
  `OPERATOR_MOCK_KEY`, `OPERATOR_WS_ID_RE`, `browserStore`, `opError`.
- The mock's one runtime user: `utils/spool-client-lazy.mjs:24` (not in home).
  Test users: `tests/unit/operator-console.test.mjs`; types
  `src/types/operator-console.d.ts`.
- `grep -cE '^export (async )?function (mockOperator|operatorMockSeed)'
  src/utils/operator-console.mjs` -> 6 (`:147, :175, :181, :203, :217`, and
  `mockOperatorReadiness` at `:387`).

### 5.3 Cut 1: the splitter follows dynamic imports (left out, plan section 6)

- `src/node/i18n/split-catalogue.mjs:67` `IMPORT_RE` matches `import(...)` as
  well as static imports, so every lazy chunk's keys reached from the first
  screen are in core.
- The rest catalogue is merged before a non-first-screen route and when the
  browser is idle (`src/plugins/i18n-more.client.ts`: `requestIdleCallback`
  with a 3,000 ms timeout after `app:suspense:resolve`). A lazy dialog on a
  first-screen page opened before that merge would show its keys until it
  lands. The safe form used so far is one component at a time, gated on
  `te('<key>')` (`src/utils/i18n-first-screen.mjs` `ON_DEMAND_COMPONENTS`, 15
  entries). `grep -rlE "import\(\s*['\"]" src` (non-node) -> 129 files, 443
  dynamic imports: no single gate covers them today.

### 5.4 Cut 4: TopBar's selection store (left out, plan section 6)

- `components/TopBar.vue:206` imports `useTopicSelectStore`; it reads `count`,
  `busy`, `picks` and calls `clear` (:283-312) for the omnibox multicast
  target (SPL-6741). The store reaches `utils/issues-bulk.ts`. c-565's estimate
  is the window's +1,671 B; how much leaves depends on whether the store itself
  can leave TopBar or only its helpers. Not built.

## 6. Live lanes, queue and commits (R1, R3)

- `lane-map.sh --check <the row files, the plan>` --agent c-999, 21:40:56Z ->
  exit 3:
  - `perf-budgets.json`, `tests/e2e/calendar.test.mjs`,
    `src/utils/spool-client-lazy.mjs`: owned by c-495 (SPL-7196, a paused lane's
    state in the WUI; branch `c-495-rotate`, 5 unlanded commits, one of them `chore(perf,
    SPL-7196): ci_home_gzip_kb ceiling 352.1 -> 352.2 for measured hash noise,
    on the owner's go` `3e6d67150`).
  - `src/utils/spool-client-lazy.mjs`, `tests/unit/i18n-split.test.mjs`: owned
    by c-073 (SPL-7064, topic free requests; branch
    `c-073-c001-spl7064-land-c837-branch`, unlanded).
  - No live lane lists `tenant-settings-nav.ts`, the two tenant-settings pages,
    `useTenantSectionGate.ts`, `operator-console.mjs`, `TopBar.vue`,
    `stores/topicSelect.ts` or the plan path.
- Spawn queue, 21:41:11Z (`SPAWN_QUEUE_SHARE=0 ./run -a do_spl_spawn_queue`):
  42 rows; near these files:
  - `1a4c6507` `c002-ci-home-ceiling-raise-measured-noise` (ci): the ceiling raise
    352.1 -> 352.2 (owner answer R). Edits `perf-budgets.json` and its e2e copy.
  - `bcfb87f6` spec 196 T6 (SPL-7138), held: adds about 0.25 KB to home
    (c-693's measure in brief 9ded1653).
- Briefs naming the row files (`grep` over briefs of the last 2 days): the T6
  offset-trim lane brief (9ded1653, landed as `dbdf916eb` SPL-7210 and
  `409fc2c4a` SPL-7236, both on trunk and inside the baseline) and T6's two R7
  briefs (they name `perf-budgets.json` only as a check). No brief names
  `tenant-settings-nav.ts` or `operator-console.mjs`.
- The brief's known lane c-568 (SPL-7253) edits `AgentSplitKinds.vue` and
  `utils/tenant-settings.mjs`: neither is a row file (`tenant-settings-nav.ts`
  is a different file).

## 7. Reads not done

- c-565's cuts were not rebuilt here (section 4).
- Field p75 per view: `do_spl_wui_perf_report` needs a workspace admin's
  sign-in, as in p20 to p24.
