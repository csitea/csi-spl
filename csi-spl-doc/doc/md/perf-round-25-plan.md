# Perf round 25 (p25) - shrink the first-screen bundle - plan (2 rows, v1.0)

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-7254  
Topic: b8f68767-8118-4940-bf9b-70bfa435d964  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting
  test and its red control. A candidate with no measured gain is dropped.
- Section 5.1: aim at 2 rows, at most 3. **This round has 2.**

Why this round now: two things at once. (1) The 4.4 floor: on `6230d11a1` the
count prints `perf 15 refactor 77 perf-share 16.3% under-20` (editor 1), so a
perf round comes before refactor round 17 (rulebook 1.4, 4.4). (2) The owner's
theme (HUM-10, t1 topic 6731a275): "let's first figure out whether there are
any possibilities to reduce the size by factoring before bloating it up" (msg
5ecb5335), and poll c5c17e17 answer R (msg 06900f58): raise the ceiling only by
the measured build noise, "reductions move to a new discussion (spec 109
T003)". This round is that discussion (b8f68767). Rounds need no owner go (msg
3d22fcea; rulebook 1.4, 4.2). No mistral row, panel or review seat (developer
guide 5.1; rulebook 2.7.2).

**Status: closed 2026-12-18**, 1 of 2 rows landed: p25-01 `b2b151433`; p25-02 not landed, superseded by SPL-7606 (`ae098278a` took `operator-console.mjs` off the first screen); retro [perf-round-25-retro.md](perf-round-25-retro.md). Planner and editor: c-999 (claude); closed by c-336 (claude).
Kind `specs_and_docs` has agy as its main vendor; agy is out of quota, so this
seat is the claude backup, as p21's to p24's were.

**p24's inputs first** ([perf-round-24-retro.md](perf-round-24-retro.md)
section 6): input 1 (the 4.4 count) is this round; input 2 (the owner's theme)
is its subject. Inputs 3 to 6 are box-side measurements and holder items, not
bundle rows (section 6).

**Slug and window (5.3)**, read at 21:22Z on `6230d11a1`. `Window:
W=2026-12-04T22:25:07+01:00` (the newest `docs(p24-plan` commit, `2289c4744`, this
round's p24 close; v0.1 read `9f617d60f`'s date before that close landed:
panel N1). Re-read at 22:58Z on `1bc67fb6a`: `(p25-` commits `0`; branches:
only this round's own `review/c002-perf-round-25-planner` and
`review/c002-perf-round-25-claude-seat`; `perf-round-25*` docs on master `0`.
`git log origin/master --oneline -E --grep='\(p25-' | wc -l` -> `0`;
`git ls-remote origin 'refs/heads/*p25*' 'refs/heads/*perf-round-25*' | wc -l`
-> `0`; no `perf-round-25*` file under `csi-spl-doc/doc/md/` before this one
(editor 1).

**One tree.** `origin/master` `6230d11a1` (21:22Z); its WUI tree is
`ffb5a15d5`'s (`git diff --stat ffb5a15d5 6230d11a1 -- csi-spl-wui` empty).
Raw commands and outputs: [perf-round-25/editor.md](perf-round-25/editor.md).

<a id="p25-how-to-read"></a>

## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p25-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p25-<NN>`
  (rulebook 4.5).
- **Bytes baseline** = `ci_home_gzip_kb` as gate 10's generate job prints it
  (the CI runner, node 22.23.5; the workflow pins `node-version: 22`, which floats, so a row reads the node version from its own gate 10 log, panel N2), n>=2 on one WUI tree. On trunk today:
  **351.7 KB**, n=2 (runs 47412931588 on `ffb5a15d5`, 47419977010 on
  `aae9646dc`), ceiling 352.1 (editor 2). The basis text of
  `perf-budgets.json` still names node 20.20.2; the runner moved to 22.23.5 on
  11-24 (editor 2).
- **Paint baseline** = cold `/` until the first lobby message, profile
  `d1440-4g` (the probe's: 1440 x 900, 150 ms RTT, 1.6 Mbps down, CPU 1x), a
  fresh browser context and a cleared cache per round, n=10, on the runner's own
  mock build (`NUXT_PUBLIC_USE_MOCK=1`: the paint of the mock bundle, not of prd, panel N5);
  the `wui-mock-bundle` artifact of run 47419977010) served by
  `tests/e2e/lib/serve-hosting-h2.mjs` on one box: **p50 7,290 ms** (min 6,852,
  p95 / max 7,569; FCP p50 about 1,890 ms; load / cores 1.61 to 1.71 in every
  round, so a loaded box; editor 3). The brief's `cold / first topic row` no
  longer exists on a desktop: `/` sends a desktop to `#lobby`
  (`csi-spl-wui/src/utils/home-target.ts`, owner t1 e4bfddb1 msg a78e06c8), so
  `perf-baseline-live.proof.mjs` read `-1` (no `a.topic-row`) in 10 of 10
  rounds; the first lobby message is what `index.html`'s closure gates now. A
  row's after-number is read the same way on the same box, its parent's bundle
  and its own interleaved, n=10 each. Fixing the probe's `home` phase is not a
  row of this round (section 6).
- **The rule of the theme (brief, spec 109 T003)**: fewer bytes in the
  first-screen closure, never by dropping preloads. c-596 showed (spec 109 T003
  result row) that dropping the preloads meets the bytes and makes the first
  topic row slower (an import waterfall, about 3.9 s -> 5.8..6.3 s). Both rows
  take code or text OUT of the closure; nothing is fetched later in its place
  on the first screen.
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in
  the commit body, with the before / after bytes and paint readings.
- **The ceiling moves down in the row's own commit** (never up): the row sets
  `ceilings.ci_home_gzip_kb` and `basis.metrics.ci_home_gzip_kb` in
  `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`, and
  `HOME_KB` in `csi-spl-wui/tests/e2e/calendar.test.mjs:38`, to **the ceiling on
  its parent minus its measured saving, rounded down to 0.1 KB**, so the
  headroom that the row found is kept, not given away; one sentence in
  `ci_home_gzip_kb_basis` names the row. The CI gate is the counting test of
  the bytes: a later change that puts the cut code back over the new ceiling
  turns gate 10 red.
- Paths: `wui/` = `csi-spl-wui/`.

<a id="p25-inputs"></a>

## 2. Where the rows come from

| input | finding | here |
|---|---|---|
| p24 retro 6.1: the 4.4 count | `perf 15 refactor 77 perf-share 16.3% under-20` | this round |
| owner, t1 6731a275 (msgs 5ecb5335, 201b908f, poll c5c17e17 R) | reduce the first-screen bytes by factoring; the raise is only the noise | this round |
| c-565's read-only report (SPL-7252, ask 55ef034b; FINAL 21:35Z) | +17.5 KB since 11-24, not Nuxt 4 (-1.8 KB); growth through eager imports of stores / utils, mock code beside real code, and the core catalogue; 3 cuts built, 2 estimated (editor 4) | rows 01, 02; section 6 |
| spec 109 T003 result row (c-596) | the 85 preloads are the first-screen closure; dropping them makes the first row slower | the rule of section 1 |
| p24 retro 6.3-6.6 | box-side measurements and holder items | section 6 |
| spec 027 tasks | owner decisions D1 to D6 only | - |
| `lesson-speed-up-measure-first.md` | measure, count, change the shape, guard it with a counting test | applied: editor 2, 3 |

<a id="p25-rows"></a>

## 3. The rows

Gain per cost, highest first. Both rows edit `perf-budgets.json` and
`calendar.test.mjs` (the ceiling), so they run one after the other (3.1).

| # | id | practice | baseline (command, number, n) | expected | sites (file:line) | test + red control (C2) | box | vendor / kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 | `perf(p25-01-wui-tenant-nav-labels-off-core)` | The tenant-settings section labels leave the first screen's catalogue. `utils/tenant-settings-nav.ts` keeps what the first screen needs, with no `tenant_settings.*` label literal: the section ids, their permissions, `tenantSettingsVisible`, `tenantSettingsSectionOf`. The labels (the `label` of each section, of `FLEET_LOAD_SECTION` and of `COST_ALLOC_SECTION`, `tenant-settings-nav.ts:47`; left behind, core keeps `tenant_settings.section_cost_allocation`: 142 keys leave, not 143, panel W2) move to a new module that only the two tenant-settings pages import, and `tenantSettingsSections` (the labelled list) moves with them or takes the labels from it. The four first-screen importers of `tenantSettingsVisible` (`ChannelSidebar.vue:738`, `UserMenu.vue:292`, `usePaletteItems.ts:24`, `pages/lobby.vue:75`) are not edited. `composables/useTenantSectionGate.ts` is not reached from the first screen (editor 5.1) and is not edited. Today the module puts **143 keys** in core that nothing else on the first screen names (the splitter keeps every key a literal is a prefix of, so `'tenant_settings.performance'` keeps `performance_title`, `_hint`, `_window`, ...; editor 5.1). The tenant-settings pages are not first-screen pages, so `i18n-more.client.ts` merges the rest catalogue before they resolve: no key is shown in place of its text | bytes: 351.7 KB, n=2 (section 1); paint: cold `/` -> first lobby message p50 7,290 ms, n=10, loaded box (section 1). The cut: c-565's build on `d360a5977` with `utils/tenant-settings-nav.ts` taken out of the splitter's first-screen set: about **-2,579 B** (cuts 1+2 -4,870 B minus cut 1 -2,291 B, by difference, n=1 each; editor 4). The real change keeps the module's other exports in core, so the lane builds its own | **about -2.6 KB** of `ci_home_gzip_kb` (the catalogue chunk; c-565's -2,579 B, n=1, by difference: the only source, panel N3; the lane's own build sets the number); paint not slower (fewer bytes in the closure, no new request). Dropped (4.1) if the lane's own before / after build saves under 0.5 KB | `wui/src/utils/tenant-settings-nav.ts:24-95`; the new labels module (`wui/src/utils/tenant-settings-labels.ts`, name the lane's); `wui/src/pages/tenant-settings.vue:47`; `wui/src/pages/tenant-settings/index.vue:10`. Tests that pin the labels in `tenant-settings-nav.ts` and go red on the move, edited to read the new module (panel W1): `wui/tests/unit/tenant-settings.test.mjs:47` (`s.label.startsWith`), `wui/tests/unit/takeover-ladder.test.mjs:79` (the takeover entry's source text with its label), `wui/tests/unit/unused-exports.test.mjs:67` (the `FLEET_LOAD_SECTION` path), and, if `tenantSettingsSections` moves, `wui/tests/unit/fleet-load.test.mjs:36` and `wui/tests/unit/hours-norm.test.mjs:13` (their import path). Ceiling: `perf-budgets.json:9,37,42`, `wui/tests/e2e/calendar.test.mjs:38`. Test: `wui/tests/unit/i18n-split.test.mjs` | **`i18n-split.test.mjs`** new case in `first-screen graph`: the graph does not reach the labels module, and `keep` holds no section label key (`keep.has('<each moved label key>') === false`, the keys read from the module itself, so a new section is covered), and no key under a moved label's prefix (e.g. `tenant_settings.performance_title`), while a first-screen key of the same area that stays (the rail's Workspace settings entry) is still in `keep`; the count of `tenant_settings.*` keys in `keep` falls by at least 100 against the parent (143 on `6230d11a1`, editor 5.1). Red: on the parent the labels are in `tenant-settings-nav.ts`, which the graph reaches, so every moved key is in `keep`: the case fails. Bytes: `perf-budget.py bundle` before / after, same box and node, n=2 each side; the lowered ceiling. Also run: the whole `i18n-split.test.mjs`, `tests/unit/` cases that import `tenant-settings-nav` (`grep -l tenant-settings-nav tests/unit`), `tests/e2e/tenant-settings.test.mjs` and `tests/e2e/i18n-split.test.mjs` (the labels render as text on a cold `/tenant-settings` load and after a client route from `/`), `pnpm run typecheck`, and every e2e the pre-push map selects (`WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`) | either fleet box with the WUI toolchain | claude / simple_coding | 1 |
| 02 | `perf(p25-02-wui-operator-mock-module)` | The operator console's mock leaves the first screen. `operatorMockSeed`, `mockOperatorList`, `mockOperatorCreate`, `mockOperatorPatch`, `mockOperatorArchive`, `mockOperatorReadiness`, the mock-only storage keys `OPERATOR_MOCK_STORE_KEY` (`operator-console.mjs:17`) and `OPERATOR_MOCK_READINESS_KEY` (`:331`), and the mock's readiness fixtures move from `utils/operator-console.mjs` to a new `utils/operator-console-mock.mjs`, which only `utils/spool-client-lazy.mjs` (not in home) and the tests import. `operator-console.mjs` keeps the real code the first screen needs (`stores/operator-pane.ts:16`, `utils/agent-caps.mjs:16`), including `OPERATOR_MOCK_KEY` (a storage key name, used by `agent-caps.mjs`). Same behaviour in mock mode; no production path runs the mock | bytes: 351.7 KB, n=2; paint: cold `/` -> first lobby message p50 7,290 ms, n=10, loaded box (section 1). The cut: c-565's build on `d360a5977`: **-1,228 B** (359,975 -> 358,747 B, n=1; editor 4) | **about -1.2 KB** of `ci_home_gzip_kb`; paint not slower. Dropped (4.1) under 0.5 KB | `wui/src/utils/operator-console.mjs:17`, `:147-224` and `:331` to the mock fixtures' end; the new `wui/src/utils/operator-console-mock.mjs`; `wui/src/utils/spool-client-lazy.mjs:24` (the import line only); `wui/src/types/operator-console.d.ts` (the moved declarations); `wui/tests/unit/operator-console.test.mjs` (its imports); `wui/tests/e2e/operator-console.test.mjs:21` (it imports `OPERATOR_MOCK_STORE_KEY` from `operator-console.mjs`: the import splits, `OPERATOR_MOCK_KEY` stays, panel W3). Ceiling: `perf-budgets.json:9,37,42`, `wui/tests/e2e/calendar.test.mjs:38` | **`operator-console.test.mjs`** new case: `operator-console.mjs`'s source exports no `mock*` function, no `operatorMockSeed` and no `OPERATOR_MOCK_STORE_KEY` / `OPERATOR_MOCK_READINESS_KEY`, and imports nothing from `operator-console-mock.mjs` (a source-text count: 0; on the parent 6); the moved functions answer as before (the file's existing mock cases, now importing from the new module). Red: on the parent the count is 6. Bytes: `perf-budget.py bundle` before / after, n=2 each side; the lowered ceiling. Also run: `tests/unit/operator-console.test.mjs`, `tests/unit/agent-caps.test.mjs`, every unit test that imports `spool-client-lazy.mjs` or `operator-console.mjs` (`grep -l`), `tests/e2e/operator-console.test.mjs` (mock mode drives the moved mock), `pnpm run typecheck`, and every e2e the pre-push map selects | either fleet box with the WUI toolchain | claude / simple_coding | **2**: after row 01 lands (R1: the ceiling files); placed within 30 minutes of it (R16) |

<a id="p25-batches"></a>

### 3.1 Batches, disjoint files and dependencies (R1)

- **Before batch 1**, outside this round, each must be on `origin/master`:
  - the ceiling raise 352.1 -> 352.2 for the measured noise only (owner answer
    R): queued ask `1a4c6507` (`c002-ci-home-ceiling-raise-measured-noise`);
    c-495's unlanded `3e6d67150` (SPL-7196) carries the same raise. Whichever
    lands, the rows start from that ceiling, and neither row edits
    `perf-budgets.json` or `calendar.test.mjs` before it lands (brief);
  - c-073's SPL-7064 (it edits `tests/unit/i18n-split.test.mjs` and
    `utils/spool-client-lazy.mjs`, unlanded at 21:40Z) and c-495's SPL-7196
    (it edits `spool-client-lazy.mjs` and `calendar.test.mjs`): R3 at
    placement; each row waits for the lane that holds one of its files.
- **Batch 1**: row 01 (4 code sites, 1 of them a new file; the ceiling lines).
- **Batch 2**: row 02 (5 code sites, 1 of them a new file; the ceiling lines), after row 01 lands: both rows set
  the same ceiling lines.
- The rows share no code file. Neither edits `ChannelSidebar.vue`,
  `UserMenu.vue`, `TopBar.vue`, `layouts/default.vue`, `nuxt.config.ts`,
  `split-catalogue.mjs`, `i18n-first-screen.mjs`, `i18n-more.client.ts`,
  `perf-budget.py`, any locale file, `AgentSplitKinds.vue` or
  `utils/tenant-settings.mjs` (c-568, SPL-7253).
- **Every row re-measures its baseline on its parent**: spec 196 T6
  (SPL-7138, held, about +0.25 KB) and the lanes above may land first and move
  the bytes. The ceiling rule of section 1 reads the parent's ceiling, so the
  order does not matter.

<a id="p25-r3"></a>

### 3.2 Off every live lane, every queued row and every open round row (R3)

Read on 2026-12-04, each with its time (editor 6):

- **`lane-map.sh --check`** of the row files and the plan, 21:40:56Z -> exit
  3: `perf-budgets.json`, `calendar.test.mjs`, `spool-client-lazy.mjs` held by
  c-495 (SPL-7196); `spool-client-lazy.mjs`, `i18n-split.test.mjs` held by
  c-073 (SPL-7064). No live lane holds `tenant-settings-nav.ts`, the two
  tenant-settings pages, `useTenantSectionGate.ts`, `operator-console.mjs`,
  `operator-console.d.ts` or `operator-console.test.mjs`. These are the
  dependencies of 3.1.
- **`lane-map.sh --check`** again for v1.0 (panel N6), 22:57:47Z on
  `1bc67fb6a`, the row files plus the five unit tests of row 01 and the e2e of
  row 02 -> `WARN 7 path(s) overlap`: `perf-budgets.json` and
  `calendar.test.mjs` held by c-016 (the ceiling-raise lane, ask `1a4c6507`)
  and c-495 (rotated); `spool-client-lazy.mjs` and `i18n-split.test.mjs` held
  by c-073 (SPL-7064, rotated) and `spool-client-lazy.mjs` by c-495. Each
  shows "no files recorded", so it is not free: the rows wait for these lanes
  (3.1). No lane holds a file of the panel's W1 / W3 list.
- **Spawn queue**, 21:41:11Z: 42 rows; near these files only `1a4c6507` (the
  ceiling raise) and `bcfb87f6` (spec 196 T6, held; adds bytes, edits no row
  file).
- **Briefs** of the last 2 days naming a row file: the T6 offset-trim lane
  (`dbdf916eb` SPL-7210 and `409fc2c4a` SPL-7236, both landed and inside the
  baseline) and T6's two R7 briefs; none names `tenant-settings-nav.ts` or
  `operator-console.mjs`.
- **The brief's known lanes**: the ceiling-raise lane (3.1); c-568
  (SPL-7253) edits `AgentSplitKinds.vue` and `utils/tenant-settings.mjs`, no
  row file.
- **Open rounds**: none besides this one on the lane map.

<a id="p25-per-row"></a>

## 4. Per row: what the lane does

- **Every row**: read editor 2 to 4 first. Build the parent and the change on
  the same box, same checkout path, with **node 22.23.5** (the CI runner's,
  editor 2; another node builds other bytes: the basis text records 0.7 KB
  between two node 20 builds) and the gate 10
  generate env (`NUXT_PUBLIC_USE_MOCK=1`, `NUXT_PUBLIC_DEFAULT_LOCALE=en`), then
  `python3 csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub
  .output/public --budgets <perf-budgets.json>`, n=2 each side. Paint: serve
  each bundle with `serve-hosting-h2.mjs` and read the paint of section 1
  (editor 3 has the script), n=10
  each, the two bundles interleaved in time (not one after the other), and
  report the load column. The commit body carries both pairs and the ceiling
  arithmetic. A row whose saving is under 0.5 KB, or whose cold `/` -> first
  lobby message p50 is slower than the parent's by more than the larger of the two bundles' max - min over their n=10 (the spread, panel N4), is dropped (4.1) with
  its numbers, sent to the holder.
- **Served numbers**: after the push, gate 10's own `ci_home_gzip_kb` on the
  row's sha (the generate job log) is the bytes after-number; the lane sends
  it to the holder on its task, kind result, for the round's discussion and
  the retro. Not in the commit body (it does not exist before the push).
- **01**: no key may render as its text's key on a first screen. Before the
  move, list every `tenant_settings.*` key the four first-screen importers'
  templates use directly (the rail's and the menu's Workspace settings entry):
  those stay in core because those files name them, not through the nav
  module. The test reads the moved keys from the new module, never a typed
  list.
- **02**: `OPERATOR_MOCK_KEY` and `browserStore` stay in `operator-console.mjs`
  (real code reads them); only mock behaviour and the two mock-only storage keys move (`OPERATOR_MOCK_STORE_KEY`, `OPERATOR_MOCK_READINESS_KEY`), and every importer of them, e2e included, follows (panel W3). `spool-client-lazy.mjs`
  changes its import line only (another lane may hold the file: R3 at
  placement).

<a id="p25-panel"></a>

## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editor c-999 (claude), and one cross-vendor
  seat the holder queues once this editor names a plan sha: agy or grok reviews
  a claude plan; no mistral seat. A seat signs only a sha this editor names. No
  row lane starts before the panel signs the plan sha and its review line
  passes `do_spl_review_line_check` (rc 0).
- **Row reviewers (2.7.2)**: the row authors are claude. Code R7 is the
  holder's pick at placement, of another vendor, never a plan seat, never
  mistral. A WUI row's reviewer runs every e2e the pre-push map selects for the
  sha (2.7.4, `MISSING e2e` otherwise).
- Planner by day, rows by night (rulebook 1.4): both rows are `Class:
  refactor`. Saturday and Sunday have no workday hold.

<a id="p25-left-out"></a>

## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| c-565 cut 1: the splitter stops following dynamic `import(...)` (`split-catalogue.mjs:67`) | **a correctness risk, not only bytes**: a lazy view on a first-screen page opened before the idle merge (`i18n-more.client.ts`, up to 3,000 ms) would show its keys; 129 files hold 443 dynamic imports and the safe form so far is one component at a time, gated on `te()`. Needs a design (a gate the lazy loader awaits) and its own round | -2,291 B (c-565, n=1); editor 5.3 |
| c-565 cut 4: TopBar's selection store (`TopBar.vue:206`) | **an estimate, not built**: +1,671 B came with the import in be54d9792 (SPL-6741); how much leaves depends on whether the store or only its helpers can leave TopBar, and the omnibox multicast path must keep working. The next perf round's first row once a lane builds it | estimate (editor 5.4) |
| c-565 cut 5: the pause and bulk helpers (SPL-6969, SPL-6983) | **an estimate, not built**: up to about -1.2 KB | estimate |
| the default layout's toasts | **eager on purpose** (CLE-77840: a reload after a stale chunk must show its toast) | c-565 section 5 |
| dropping the first-screen preloads | **slower first row** (spec 109 T003 result row, c-596): the import waterfall | 3.9 s -> 5.8..6.3 s, n=10 |
| the 0.5 KB ceiling raise | **not a reduction**: its own lane (ask 1a4c6507, owner answer R) | - |
| p24 retro 6.3: row 01's served `--topics` timing | **a measurement, not a row**: for the holder | p24 retro section 1 |
| p24 retro 6.4: a per-frame store-read count, `laneTopic`'s walk | **not perf rows until measured**: the holder's | p24 retro section 3 |
| p24 retro 6.5: the placer tick | **re-read first** at one load, both sides in one window | p24 retro section 1 |
| spec 027 D1 to D6 | **owner decisions**, not lane rows | `tasks.md` |
| the probe's `home` phase (`perf-baseline-live.proof.mjs:255`, `a.topic-row`) | **a test tool fix, not perf**: a desktop `/` goes to `#lobby`, so the phase reads -1; for the holder as a small test row | editor 3 |
| field p75 per (metric, device, view) | **not read**: `do_spl_wui_perf_report` needs a workspace admin's sign-in, as in p20 to p24 | - |

<a id="p25-counts"></a>

## 7. Counts

- Rows: 2 (rulebook 5.1: aim at 2, at most 3). Together about -3.2 to -3.8 KB
  of `ci_home_gzip_kb` expected (not measured together).
- Every row aims for one push (1.2) and lands with a counting test, its red
  control and a lower ceiling (4.1, section 1).
- Status (R6): `git fetch origin master && git log origin/master --since=2026-12-04T22:25:07+01:00 -E --grep='\(p25-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-12-04T22:25:07+01:00 -E --grep='\(p25-0[12]' --format=%B | grep -c '^review: '` must reach the row count.

<a id="p25-changes"></a>

## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel
signs and the plan lands on `master`, not from the review branch, as in rounds
20 to 24. From then on the Qto doc is the primary copy.

- v0.1 (c-999, 2026-12-04): first draft on `6230d11a1`: 2 rows, both taking
  code or text out of the first-screen closure; bytes read from gate 10 (n=2),
  paint (cold `/` -> first lobby message) on the runner's bundle (n=10).
- v1.0 (c-999, 2026-12-04): the panel's FAIL on `db38fc632a` folded (c-826,
  msg 4d56b57a): W1 row 01 names the five unit tests that pin the labels; W2
  `COST_ALLOC_SECTION` moves too (142 keys); W3 row 02 moves the two mock-only
  storage keys and edits the e2e import; N1 W is `2289c4744`'s date; N2 node
  floats; N3 row 01 expects about -2.6 KB, one source; N4 the spread defined;
  N5 the paint is the mock build's; N6 lane map re-read (3.2); N7 `:331`; N8
  the seat below.

<a id="p25-consensus"></a>

## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-999 (editor) | claude | v0.1 `db38fc632a`, v1.0 (named to the holder) | author |
| c-826@sat | claude, cross-vendor waiver `1a7c70da` (c-001 ruling `87062280`) | `db38fc632a` | FAIL (W1-W3, N1-N8), msg 4d56b57a; seat file `f031f2064f` |
