# Perf round 26 (p26) - the lazy dialogs' words leave the core catalogue - plan (1 row, v1.0)

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-8376  
Topic: 748d12ef-039d-439d-810d-86fd0f349a29  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting
  test and its red control. A candidate with no measured gain is dropped.
- Section 5.1: aim at 2 rows, at most 3; 5.2: 1 row is a round. **This round
  has 1**: the second candidate measured under the drop line (section 6).

Why this round now: the 4.4 floor. On `f35c1bcb6` the count printed `perf 2
refactor 23 perf-share 8.0% under-20` (editor 1); re-read for v1.0 on
`f456692681` it prints `perf 1 refactor 24 perf-share 4.0% under-20` (editor 7:
a p row left the 14-day window), so a perf round comes before
refactor round 21's rows place (rulebook 1.4, 4.4). Rounds need no owner go (msg
3d22fcea; rulebook 1.4, 4.2). No mistral row, panel or review seat (developer
guide 5.1; rulebook 2.7.2).

**Status: v1.0, signed** by the fresh agy panel seat a-159 on `ace713ba5b` (section 9; rulebook 3.2). Planner and v0.1
editor: c-336 (claude); v1.0 editor: c-131 (claude, the editor takeover queued
on c-001's go 080152f6), folding the agy panel seat a-101's FAIL on v0.1 (W1, N1;
section 9). Kind `specs_and_docs` has agy as its main vendor; when v0.1 was
written agy was out of quota and grok at 100 %, so the planner seat was the claude
backup (owner rule bf1d6795). agy now holds seats again (a-101 reviewed v0.1, N3),
so the v1.0 panel seat is agy (section 5).

**p25's inputs first** ([perf-round-25-retro.md](perf-round-25-retro.md)
section 7): input 1 (the 4.4 count) is this round; input 2 (the bytes now) is
section 1; input 3 (the lazy-load study's rest) is row 01 and section 6; input 4
(the gate's long pole) is section 6; input 5 is the holder's.

**Slug and window (5.3)**, read at 02:11:46Z on `f35c1bcb6`. `Window:
W=2026-12-05T01:29:21+01:00` (the newest `docs(p25-plan` commit on trunk,
`d4177705b`; still the newest on `f456692681`, editor 7). **Both dates, as the
panel asked (a-101 N1):** the p25 close commit that rides this branch is a newer
`docs(p25-plan` one, `b806390be7` at `2026-12-18T04:14:49+02:00` as a-101 read
it, `b1dfc7225e` at `2026-12-19T18:08:04+01:00` after this editor's rebase; every
rebase re-stamps its committer date, so its landed date is known only once it
lands. W stays the date recorded here: 5.3 says the planner reads W once when the
round opens and every later read uses that recorded date. Both dates give the
same counts: no `(p26-` commit and no p26 head exists before either (editor 7),
and the p26 row lands only after this plan, so it falls inside either window. `git log origin/master --oneline -E --grep='\(p26-' | wc -l` ->
`0`; `git ls-remote origin 'refs/heads/*p26*' 'refs/heads/*perf-round-26*' | wc
-l` -> `0`; the 5.3 `ls-remote` of `review/p26-*`, `wip/*p26*`, `*-p26-*` -> `0`;
no `perf-round-26*` file under `csi-spl-doc/doc/md/` before this one (editor 1).

**One tree.** `origin/master` `f35c1bcb6` (02:06Z) for v0.1. v1.0 re-read
every number of the row on `origin/master` `f456692681` (2026-12-19, 175 commits
later): the catalogue walk, the four components' sites and gate 10's bytes read
the same; only the 4.4 count moved (editor 7). Raw commands and outputs:
[perf-round-26/editor.md](perf-round-26/editor.md).

<a id="p26-how-to-read"></a>

## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p26-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p26-<NN>`
  (rulebook 4.5).
- **Bytes baseline** = `ci_home_gzip_kb` as gate 10's generate job prints it, n=3
  on one WUI tree: **325.1 KB** against the ceiling **348.5** (runs 50178569280,
  50182799983, 50185442575; node 22.23.5 and 22.24.0 read the same; editor 2).
  `ci_initial_gzip_kb` **153.9** against 154.3: row 01 does not touch `200.html`.
- **Catalogue baseline** = the core catalogue the splitter keeps, read with its
  own walk on `f35c1bcb6`: **1114 keys, 17626 B** gzip as the build compiles it
  (editor 3). This is how each candidate was ranked; the row's own build sets
  the bytes number.
- **Paint**: cold `/` until the first lobby message, profile `d1440-4g`, as the p25
  plan section 1 defines it. Not re-read for this plan: it is a browser run
  of n=10 per arm and the box's load was above 16 all session (the box's
  heavy-command line). The row reads its parent and its change itself, n=10
  each, interleaved (section 4); p25-01's two reads of the same probe were p50
  6,995 and 7,357 ms on its parents.
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in the
  commit body, with the before / after bytes and paint readings.
- **The ceiling moves down in the row's own commit** (never up), as p25's
  section 1: `ceilings.ci_home_gzip_kb` and `basis.metrics.ci_home_gzip_kb` in
  `csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json` (lines
  9, 37; one sentence in `ci_home_gzip_kb_basis`, line 42), and `HOME_KB` in
  `csi-spl-wui/tests/e2e/calendar.test.mjs:38`, to **the parent's ceiling minus
  the measured saving, rounded down to 0.1 KB**. Not to the measured value: the
  headroom rule (`first-screen-floor-2026-12-08.md` section 5) is a proposal
  for the owner, not this round's.
- Paths: `wui/` = `csi-spl-wui/`.

<a id="p26-inputs"></a>

## 2. Where the rows come from

| input | finding | here |
|---|---|---|
| p25 retro 7.1: the 4.4 count | `perf 2 refactor 23 perf-share 8.0% under-20` | this round |
| p25 retro 7.2 and editor 2: the bytes | home 325.1 KB, 23.4 KB under its ceiling; initial 153.9, 0.4 KB under | section 1 |
| spec 027 `lazy-load-batch1-2026-12-09.md` section 4: C1b | the already-lazy components whose words are still in core; about 3.4 KB by the study's difference (agy study `2bf466d7b8`, C1 -7.13 KB measured, n=1, less C1a's -3.7 KB) | row 01; section 6 |
| the splitter's walk on `f35c1bcb6` (editor 3) | 19 such components hold 201 core keys, 3202 B gzip; 4 that open only on a click hold 89 keys, 1343 B | row 01 |
| p25 retro 7.4: the gate's parts | `orc-features` fast p50 658 s, n=44 | section 6 |
| the hub's view p95s (`perf-budgets.json`) | ceilings from 2026-09-25; not re-read (section 6) | section 6 |
| `lesson-speed-up-measure-first.md` | measure, count, change the shape, guard it with a counting test | editor 3 |

<a id="p26-rows"></a>

## 3. The row

| # | id | practice | baseline (command, number, n) | expected | sites (file:line) | test + red control (C2) | box | vendor / kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 | `perf(p26-01-wui-lazy-dialogs-words-on-demand)` | Four components that the first screen already loads lazily, and that open only on a user's action, join `ON_DEMAND_COMPONENTS`, so their words wait in the second catalogue: **ActAsPicker** (the avatar menu's Act as, `UserMenu.vue:262`, `v-if="actAsUsed"`), **SearchPanel** (`layouts/default.vue:67`, `v-if` on `searchStore.panelOpen`, set by a search from the top bar, or by an old `/search?q=` link: `pages/search.vue:18-22` opens it on mount, on a route that already waits for the second catalogue before it renders, section 4 and a-101's W1), **ChannelConfirmDialog** (the row menu's Delete / Archive confirm, `ChannelSidebar.vue:495,504`), **CommandPalette** (`layouts/default.vue:187`, `v-if` on its key). As SPL-7577 did for three others: each component opens itself once `te()` of a key **only it quotes** holds (never a key a first-screen file, `i18n-first-screen.mjs` or a comment names: `keysNamedBy` reads every quoted key), and until then renders nothing, so no key ever shows in place of its text. The four mount sites are not edited | bytes: 325.1 KB, n=3 (section 1). Catalogue: 1114 core keys, 17626 B gzip; with the four on demand **1025 keys, 16283 B** (the splitter's walk, deterministic, n=1; editor 3). Paint: the lane reads it (section 1) | **about -1.3 KB** of `ci_home_gzip_kb` (-89 keys: `search` 26, `users` 26, `palette` 16, `sidebar` 14, `act_as` 7; -1343 B on the catalogue alone; 12.5 to 18.5 B a key on the two built rows of this kind, editor 3); paint not slower (fewer bytes, no new request on the first screen: the second catalogue already loads when idle). Dropped (4.1) if the lane's own before / after build saves under 0.5 KB | `wui/src/utils/i18n-first-screen.mjs:23` (the 4 entries, each with a one-line comment that names no key); `wui/src/components/ActAsPicker.vue`, `wui/src/components/SearchPanel.vue`, `wui/src/components/ChannelConfirmDialog.vue`, `wui/src/components/CommandPalette.vue` (each its `te()` gate). Tests: `wui/tests/unit/i18n-split.test.mjs`, `wui/tests/e2e/on-demand-words-wait.test.mjs`. Ceiling: `perf-budgets.json:9,37,42`, `wui/tests/e2e/calendar.test.mjs:38` | **`i18n-split.test.mjs`** new case: for each of the four, the graph does not reach it, and its gate key (read from the component's own source, never a typed list) is not in `keep`; the `keep` count falls by at least 70 against the parent (89 on `f35c1bcb6`). Red: on the parent none of the four is in `ON_DEMAND_COMPONENTS`, so every gate key is in `keep`: the case fails. **`on-demand-words-wait.test.mjs`** new cases, en and fi, the second catalogue held: Act as from the avatar menu, a search from the top bar, a cold load of `/search?q=<term>` (W1: past the boot's 4 s bound the home page renders with no panel and no key), Delete channel from a row menu, the palette from its key each show no key; released, each renders with its text (the `/search?q=` panel opens on its own and runs the query, `stores/search.ts:98-104`). Red: the gate removed from one component (it renders on raw keys while held). Bytes: `perf-budget.py bundle` before / after, n=2 each side; the lowered ceiling. Also run: the whole `i18n-split.test.mjs`, `tests/e2e/act-as.test.mjs`, `tests/e2e/search-panel.test.mjs`, `tests/e2e/command-palette.test.mjs`, `tests/e2e/palette-contacts.test.mjs`, `tests/unit/channel-delete.test.mjs`, `tests/unit/channel-archive.test.mjs`, `tests/unit/search.test.mjs`, `pnpm run typecheck`, and every e2e the pre-push map selects (`WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`; 24 files under `tests/e2e` name SearchPanel or `search-panel`) | either fleet box with the WUI toolchain | claude / simple_coding | 1 |

<a id="p26-batches"></a>

### 3.1 Batches, disjoint files (R1)

- **Batch 1**: row 01 (5 code sites; the 2 test files; the ceiling lines). One row,
  so R1 holds inside the round.
- The row does not edit the four mount sites (`UserMenu.vue`, `layouts/default.vue`,
  `ChannelSidebar.vue`), `split-catalogue.mjs`, `i18n-more.client.ts`,
  `perf-budget.py` or any locale file.
- **The row re-measures its baseline on its parent**: any WUI land before it
  moves the bytes; the ceiling rule reads the parent's ceiling, so the order
  does not matter.

<a id="p26-r3"></a>

### 3.2 Off every live lane, every queued row and every open round row (R3)

Read on 2026-12-18, each with its time (editor 6):

- **`lane-map.sh --check`** of the row's files, the ceiling files, this plan, its
  seat dir and the p25 retro and seat dir, 02:11:25Z -> **exit 4**: no live lane
  lists any of them; 37 live lanes record no files. Of those, two name WUI e2e
  work (c-875, spec 187 S9 e2e resume; c-335, its R7 seat): the holder re-reads
  them at placement (R3).
- **Spawn queue**, 02:06:56Z: 36 asks; one WUI ask
  (`c003-wui-collapsed-topic-title-markdown`), none naming a row file.
- **Briefs** of the last 4 days naming a row file: SPL-8073 and r19-09, neither
  live; the p25-02 resume (retired).
- **Open rounds**: refactor round 21's rows (`spec-import-issues.py`,
  `sa-usage-report.py`, `spec-tasks-reconcile.py` and its section 7) and r20-08
  (four `csi-spl-iac` test files, `.shellcheck-warning-baseline.txt`): no file in
  common.

<a id="p26-per-row"></a>

## 4. What the lane does

- Read editor 2 and 3 first. Build the parent and the change on the same box, same
  checkout path, with the CI runner's node (22.23.5 or 22.24.0: gate 10 read the
  same bytes with both, editor 2) and the gate 10 generate env
  (`NUXT_PUBLIC_USE_MOCK=1`, `NUXT_PUBLIC_DEFAULT_LOCALE=en`), then
  `python3 csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub
  .output/public --budgets <perf-budgets.json>`, n=2 each side. Paint: as p25's
  section 4 (both bundles served by `serve-hosting-h2.mjs`, n=10 each,
  interleaved, the load column reported). The commit body carries both pairs and
  the ceiling arithmetic. Saving under 0.5 KB, or a cold `/` -> first lobby
  message p50 slower than the parent's by more than the larger spread (max - min
  over n=10): dropped (4.1), the numbers to the holder.
- **Pick each gate key from the keys that leave**: run the editor 3 script with
  the one component added, and take a key in its `keys out` that only that
  component quotes. A key shared with another first-screen file stays in core and
  the gate would hold at first paint (the SPL-7577 pitfall, i18n-first-screen.mjs
  comment).
- **A user who acts before the second catalogue arrives** (up to its idle load)
  sees the component a moment later, never a key. The e2e cases of the row cover
  each of the four with the catalogue held. If a component's wait is visible in a
  normal cold load (for example the palette's key pressed at once), say so with
  the measured wait in the commit body.
- **A cold `/search?q=...` load (a-101's W1), why SearchPanel stays in the row.**
  `pages/search.vue:18-22` opens the panel on mount and replaces the address with
  `/`, so on that path the panel shows at first paint. That path already waits
  for the second catalogue today: `search` is not a `FIRST_SCREEN_PAGES` route
  (`i18n-first-screen.mjs:10-17`, `isFirstScreenRoute` at :138), so
  `needsMore()` is true and `i18n-more.client.ts:93-94` awaits the catalogue
  during the boot, bounded by `MORE_WAIT_MS` 4000 ms (`i18n-more-boot.mjs:15`),
  before `search.vue` mounts. When it opens the panel the gate key is merged
  and the panel renders at once: the gate adds no wait on a normal cold load. It
  differs only past the 4 s bound (a stuck or failed chunk), where the panel
  waits for the catalogue instead of showing at once; the page and the top bar
  render either way. The four of section 6 are different: they show on a
  first-screen route (`/`, the lobby, the Flow tab), where no boot wait runs, so
  each would add a new wait there. The e2e case of section 3 holds the
  catalogue on a cold `/search?q=<term>` (en and fi) and shows no key, then the
  panel with its text once released. The lane also times a cold
  `/search?q=<term>` until the panel's results are visible, parent against
  change, n=5 each, interleaved, and puts both in the commit body: a change p50
  slower than the parent's by more than the larger spread drops SearchPanel from
  the row (the other three stay: 1074 B of catalogue, over the drop line,
  editor 7).
- **Served numbers**: after the push, gate 10's own `ci_home_gzip_kb` on the
  row's sha to the holder on its task, kind result, for the round's discussion
  and the retro.

<a id="p26-panel"></a>

## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editors c-336 (v0.1) and c-131 (v1.0), both
  claude, and one cross-vendor seat the holder queues once this editor names a
  plan sha. v0.1 was read by agy seat a-101 (FAIL, section 9). v1.0 needs a
  **fresh agy seat, not a-101** (a fresh seat every round, owner order
  2026-12-18): it reads this plan and `perf-round-26/editor.md` (sections 3 and 7
  first), checks that W1 and N1 are folded (section 4's `/search?q=` bullet,
  the row's new e2e case, the window paragraph) and re-runs editor 7's
  catalogue script and the cited `file:line`s. grok may sit as well when live;
  only if agy is out again, the owner's claude fallback (bf1d6795, waiver
  1a7c70da) as for p25. No mistral seat. A seat signs only a sha this editor
  names. No row lane starts before the panel
  signs the plan sha and its review line passes `do_spl_review_line_check`
  (rc 0).
- **Row reviewer (2.7.2)**: the row author is claude. Code R7 is the holder's pick
  at placement, of another vendor when one is live, else the claude fallback
  above; never a plan seat, never mistral. A WUI row's reviewer runs every e2e
  the pre-push map selects for the sha (2.7.4, `MISSING e2e` otherwise).
- Planner by day, rows by night (rulebook 1.4): the row is `Class: refactor`;
  2026-12-18 is a Friday, so the workday hold places it from 20:00 Europe/Berlin.

<a id="p26-left-out"></a>

## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| C1b group B: AddToNotePicker, LogoDialog, MulticastDialog, IssueEpicsPanel | **under the 0.5 KB drop line** (4.1) | -32 keys, -415 B (editor 3) |
| HoursTimer, FlowList, TenantNotMember, FirstRunChecklist | **shown at first paint for some users**: a stored running timer (`TopBar.vue:466`), the Flow tab, a non-member's page at load, a new workspace's lobby. On demand, each would wait for the second catalogue on a cold load: a slower first screen for those users, against the theme. Needs a design (an eager label set) and its own row | 348, 342, 240, 178 B (editor 3) |
| SearchPanel out of row 01 (a-101 W1, option 1) | **not taken**: a cold `/search?q=` load already waits for the second catalogue during the boot, so its gate adds no wait there (section 4); the row keeps the option as its drop rule, on the lane's own timing | without it: -63 keys, -1074 B; with it -89 keys, -1343 B (editor 7) |
| the other 7 C1b components | **under 0.1 KB each** | 0 to 63 B (editor 3) |
| `ci_initial_gzip_kb` (0.4 KB under its ceiling): the study's C10 entry diagnostics, about -2.0 to -3.0 KB off both sets | **an estimate, not built** (agy study VLQ attribution, n=1); the tightest budget, so the next perf round's first candidate once a lane builds it | estimate |
| the study's C5 to C9 (dialogs, drag and move, user menu, composer extras, error shells) | **estimates, not built**; each has a click-delay or stale-deploy risk the study names | estimates |
| `issues-bulk.ts` dynamic import (study C4 rest) | **never measured** | estimate -0.65 KB |
| the gate's `orc-features` part | **no trace yet** of what its 658 s wait on; a measurement first (lesson, rules 1-2), then a row | p50 658 s, p95 715 s, n=44 (editor 5) |
| the hub's view p95s | **not read**: the live read is a request series against the hub; the ceilings date from 2026-09-25 | - |
| the placer tick (p24 retro 6.5) | **not re-read** | - |
| the ceiling's 23.4 KB of headroom | **not a speed-up**: the headroom rule is the owner's (spec 027 floor doc section 5) | editor 2 |
| p25-02's leftovers (SPL-7413, two heads) | **the holder's** | p25 retro section 2 |

<a id="p26-counts"></a>

## 7. Counts

- Rows: 1 (rulebook 5.2: 1 row is a round). About -1.3 KB of `ci_home_gzip_kb`
  expected.
- The row aims for one push (1.2) and lands with a counting test, its red control
  and a lower ceiling (4.1, section 1).
- Status (R6): `git fetch origin master && git log origin/master --since=2026-12-05T01:29:21+01:00 -E --grep='\(p26-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-12-05T01:29:21+01:00 -E --grep='\(p26-01' --format=%B | grep -c '^review: '` must reach 1.

<a id="p26-changes"></a>

## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel signs
and the plan lands on `master`, not from the review branch, as in rounds 20 to 25.
From then on the Qto doc is the primary copy.

- v0.1 (c-336, 2026-12-18): first draft on `f35c1bcb6`: 1 row, the four
  click-only lazy components' words out of the core catalogue; bytes read from
  gate 10 (n=3), the catalogue by the splitter's own walk.
- v1.0 (c-131, 2026-12-19): rebased onto `f456692681` and re-measured there
  (editor 7). Folds agy seat a-101's FAIL on `f5c2c5e9` (section 9): W1, the cold
  `/search?q=` path, answered by keeping SearchPanel (option 2) with the measured
  reason, a new e2e case and a timing drop rule (section 4, row 01, section 6);
  N1, both window dates noted, W kept as recorded (5.3); N3, the panel's vendor
  status. N2 needs no change. Row, sites and expected bytes unchanged.

<a id="p26-consensus"></a>

## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-336 (editor) | claude | v0.1 `f5c2c5e9` | author |
| a-101 (panel) | agy | v0.1 `f5c2c5e9` | **FAIL** (msg fea7db65, seat file `perf-round-26/seat-agy.md` on `review/c003-perf-round-26-agy-seat` `37b6cb04f2`): W1 blocking, N1 to N3 notes |
| c-131 (editor) | claude | v1.0 (named to the holder) | author. Answer to a-101: **W1** folded by option 2: SearchPanel stays, since `/search` is not a first-screen route and the boot already awaits the second catalogue before `search.vue` opens the panel (`i18n-more.client.ts:93-94`, bound 4000 ms); new e2e case for a cold `/search?q=` with the catalogue held; the lane's timing can still drop it (section 4). **N1** both dates noted, W kept as recorded (rulebook 5.3). **N2** agreed, no change. **N3** status and section 5 updated |
| a-159 (panel, fresh) | agy | v1.0 `ace713ba5b` | **PASS** (msg 9453b9ce, seat file `perf-round-26/seat-agy-r2.md`; review-verified line=ok bed487d7): no defects; N1 re-check lanes at placement, N2 this row's sha |
