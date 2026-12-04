# Perf round 25 (p25): plan panel seat, claude (waiver 1a7c70da)

Seat: c-826 (claude), placement `c002-perf-round-25-claude-waiver-panel-seat`,
under waiver 1a7c70da as extended by c-001 for SPL-7254. A fresh session: it
read only the tree, its brief and the repo docs, nothing of the planner's
session or worktree.

Plan read: `db38fc632a5fe68f82c798bde1714c73d934d8ac` (v0.1, branch
`review/c002-perf-round-25-planner`; `git ls-remote origin` printed that sha
as the branch head at 22:3xZ 2026-12-04; its parent `2289c4744` is on
`origin/master`). Files read at that sha:
`csi-spl-doc/doc/md/perf-round-25-plan.md`,
`csi-spl-doc/doc/md/perf-round-25/editor.md`. Code read on `6230d11a1` (the
plan's tree) and on `origin/master` `81ffc9aba`; `git diff --stat 6230d11a1
origin/master -- csi-spl-wui csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json`
printed nothing, so every cite below reads the same on both. Rules read:
`rounds-rulebook.md` sections 1 to 5, `lesson-speed-up-measure-first.md`,
`developer-guide.md`; form: `perf-round-24-plan.md` and
`perf-round-24/seat-claude.md` on origin/master.

## Verdict: FAIL on `db38fc63`

Three defects, all fixable in the plan's text with no new measurement: W1
(row 01's test column misses three unit tests that pin the labels in
`tenant-settings-nav.ts` and go red on the move), W2 (row 01's practice
misses the third labelled section object, `COST_ALLOC_SECTION`), W3 (row 02
is silent on `OPERATOR_MOCK_STORE_KEY`, which an e2e imports from
`operator-console.mjs`). The finding, the bytes baseline, the 143-key count,
the slug, the window, the cites, the "out of the closure" shape of both rows
and the batch order hold (checks 1 to 5 below). I sign v1.0 once W1 to W3
are folded.

## Checks, each with the command and what it printed

### 1. Slug p25 unused since W (rulebook 5.3)

- `W=2026-12-01T23:08:17+01:00; git log origin/master --since="$W" --oneline -E --grep='\(p25-' | wc -l`
  -> `0`.
- `git ls-remote origin | grep -E 'p25-[0-9]{2}|perf-round-25'` (22:4xZ) ->
  one line, `db38fc632a5fe68f82c798bde1714c73d934d8ac refs/heads/review/c002-perf-round-25-planner`:
  the planner's branch. Nothing else (this seat's branch did not exist yet).
- `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(p24-plan'`
  -> `2289c4744 2026-12-04T22:25:07+01:00` today, not the plan's `9f617d60f`:
  the p24 close commit landed after the planner read `W`. Rulebook 5.3 fixes
  `W` at the round's open ("every later read of the round uses that recorded
  date"), so the plan's `W` stands (N1).

### 2. Measurements (rulebook 4.1)

Bytes. Each row's baseline names a tree, a method and an n: gate 10's
`perf-budget bundle` line, 351.7 KB, n=2 (runs 47412931588 on `ffb5a15d5`,
47419977010 on `aae9646dc`). Re-read here:

- `gh run view 47419977010 --json headSha,conclusion,workflowName` ->
  `aae9646dc success 10 ci: quality gate`; `gh run view 47412931588 ...` ->
  `ffb5a15d5 success 10 ci: quality gate`.
- `gh api repos/csitea/csi-spl/actions/jobs/145349019006/logs | grep -E 'ci_home_gzip_kb=|node: v'`
  (the generate job of 47419977010) -> `node: v22.23.5` and
  `perf-budget bundle ... PASS ... ci_home_gzip_kb=351.7 ci_initial_gzip_kb=154.3`.
- Ceiling: `git show origin/master:csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json | sed -n 9p`
  -> `"ci_home_gzip_kb": 352.1,`; `calendar.test.mjs:38` -> `const HOME_KB = 352.1`.

Node 22.23.5 vs the brief's 20.20.x: **not material to the plan, material to
a lane that ignores it.** `grep -n node-version .github/workflows/10_ci-quality.yml`
-> `node-version: 22` at 714, 763, 819, 1028 (`71d9941e3` "node 22 in the 9
workflow lines", SPL-5070), so the runner's 22.23.5 is the right reference
and the plan takes it from the gate itself. The basis text (`perf-budgets.json:42`)
records 0.7 KB between two node 20 builds, more than the 0.4 KB headroom,
so a lane that builds its before / after with another node reads other
bytes; plan section 4 requires 22.23.5 on both sides, which covers it. The
pin is a floating major (`22`), so a runner image bump moves the bytes too
(N2).

Expected numbers. Row 01's -2.0 to -2.6 KB rests on c-565's build "by
difference" (cuts 1+2 -4,870 B minus cut 1 -2,291 B, n=1 each), row 02's
-1.2 KB on one c-565 build (-1,228 B, n=1). Both are n=1 from another seat
and say so; the plan's drop rule (under 0.5 KB on the lane's own build, n=2
each side) is what 4.1 asks. The lower bound "2.0" of row 01 has no source
of its own (N3).

The cheapest check, re-run read-only: the 143 keys. The tree's
`src/node/i18n/split-catalogue.mjs` imports `@intlify/bundle-utils`, which is
not installed in this worktree (`node` -> `ERR_MODULE_NOT_FOUND`), and the
brief installs nothing. So I ran a scratch copy with only that import (used
by `compiledModule`, not by `keysNamedBy`) stubbed and its two relative paths
made absolute (`diff` of copy vs original: lines 26, 27, 29 only), node
v20.19.2 (the key count reads source text; the node version does not change
it):

- `firstScreenFiles()` -> `files 658`; reached: `tenant-settings-nav.ts` 1,
  `useTenantSectionGate.ts` 0, `operator-console.mjs` 1,
  `spool-client-lazy.mjs` 1, `pages/tenant-settings*` 0.
- `keysNamedBy` -> `core 1706 ts 214 | without nav 1563 ts 71 diff 143 tsdiff 143`.
  The plan's 1,706 / 214 / 143 / 658 reproduce exactly.
- Same, with the nav file's label lines removed but the
  `COST_ALLOC_SECTION` line kept -> `all labels out 143 cost-alloc label left in nav 142`
  (W2: one key, but the row's guard must see it).

Paint. The substitute probe (cold `/` -> first `article.msg` of `#lobby`) is
an acceptable stand-in: `home-target.ts` sends a desktop `/` to `#lobby`, so
that is what the first screen paints, and the old probe reading `-1` in 10
of 10 (`perf-baseline-live.proof.mjs:255` ->
`const firstRow = await whenSel(p, 'a.topic-row')`) is no baseline at all.
n=10 on a loaded box (p50 7,290 ms, min 6,852, max 7,569: a 717 ms range) can
show "not slower by hundreds of ms", not "not slower": a 2 KB cut is about
10 ms at 1.6 Mbps, far inside that range. For these rows that is enough,
because neither adds a request or moves code later (check 3), so there is no
mechanism for a slower first screen that the bytes gate would miss; the
interleaved A/B the plan asks for is the right shape. The drop threshold
"slower by more than the two runs' spread" is not defined (N4). The paint is
read in mock mode (`MOCK=1`), the build CI measures, not the prd build (N5).
I did not re-run the paint: no WUI toolchain here and the brief allows no
install. NOT RUN.

### 3. Out of the first-screen closure, ceiling down, test + red control

Row 01. Every cite, `git show 6230d11a1:<file> | sed -n <N>p`:

| cite | line printed |
|---|---|
| `ChannelSidebar.vue:738`, `UserMenu.vue:292`, `usePaletteItems.ts:24`, `pages/lobby.vue:75` | `import { tenantSettingsVisible } from '~/utils/tenant-settings-nav'` (each) |
| `pages/tenant-settings.vue:47` | `import { tenantSettingsSections, tenantSettingsSectionOf } from '~/utils/tenant-settings-nav'` |
| `pages/tenant-settings/index.vue:10` | `import { tenantSettingsSections } from '~/utils/tenant-settings-nav'` |
| `useTenantSectionGate.ts:17` | `import { TENANT_SETTINGS_SECTIONS } from '~/utils/tenant-settings-nav'` |
| `tenant-settings-nav.ts:24-95` | 24 `export type TenantSection = ...` .. 95 `if (id === FLEET_LOAD_SECTION.id \|\| id === COST_ALLOC_SECTION.id) return id` (file 97 lines) |
| `perf-budgets.json:9`, `:37` | `"ci_home_gzip_kb": 352.1,` / `"ci_home_gzip_kb": 352.1` |
| `perf-budgets.json:42` | `"ci_home_gzip_kb_basis": "ci_home_gzip_kb is the same set rule ...` |
| `calendar.test.mjs:38` | `const HOME_KB = 352.1` |
| `split-catalogue.mjs:67` | `const IMPORT_RE = /(?:\bfrom\s*\|\bimport\s*\(\s*\|\bimport\s+)...` |
| `TopBar.vue:206` | `import { useTopicSelectStore } from '~/stores/topicSelect'` |

Out of the closure: yes. The two pages are not in the splitter's file set
(`pages/tenant-settings*` 0 above) and `useTenantSectionGate.ts` is not
reached; the labels go to a module only those pages import, and nothing on
the first screen fetches it in their place. `useTenantSectionGate.ts:23`
reads only `s.id` (`grep -n "TENANT_SETTINGS_SECTIONS\|label"` -> `:7`,
`:17`, `:23`, no `label`), so leaving it unedited holds. But
`tenantSettingsVisible` (`:83-85`) calls `tenantSettingsSections`, which
reads the labelled `TENANT_SETTINGS_SECTIONS`, `FLEET_LOAD_SECTION` and
`COST_ALLOC_SECTION` (`:61-69`): the plan's "moves with them or takes the
labels from it" is the right fork; either way an unlabelled list stays in
the nav module.

Row 02. `git show 6230d11a1:csi-spl-wui/src/utils/operator-console.mjs`:
397 lines; `grep -cE '^export (async )?function (mockOperator|operatorMockSeed)'`
-> `6` (`:147, :175, :181, :203, :217, :387`), matching the plan's red count.
Importers (`git grep -n operator-console 6230d11a1 -- csi-spl-wui/src csi-spl-wui/tests`):

- `stores/operator-pane.ts:16` -> `normalizeOperatorWorkspaces, operatorConsoleVisible`;
  `utils/agent-caps.mjs:16` -> `OPERATOR_MOCK_KEY, OPERATOR_WS_ID_RE, browserStore, opError`;
  `components/OperatorPane.vue:211` (lazy: `tests/unit/operator-console.test.mjs:123`
  pins `defineAsyncComponent(() => import('@/components/OperatorPane.vue'))`).
- `utils/spool-client-lazy.mjs:24` -> `import { mockOperatorArchive, mockOperatorCreate, mockOperatorList, mockOperatorPatch, mockOperatorReadiness } from './operator-console.mjs'`:
  the only runtime user of the mock, itself loaded by `spool-client.mjs:609`
  `const loadLazy = () => (lazy ||= import('./spool-client-lazy.mjs')...`, a
  dynamic import, so a module only it imports is not preloaded by
  `index.html`. No new waterfall: in mock mode the mock comes with the lazy
  chunk that already loads it today.
- `tests/e2e/operator-console.test.mjs:21` ->
  `import { OPERATOR_MOCK_KEY, OPERATOR_MOCK_STORE_KEY } from '../../src/utils/operator-console.mjs'` (W3).

Ceiling: both rows lower `perf-budgets.json:9,37,42` and
`calendar.test.mjs:38` in their own commit to "the parent's ceiling minus the
measured saving, rounded down" (plan section 1); never up. Counting tests and
red controls are named per row (row 01 a new case in the `first-screen graph`
`describe` of `i18n-split.test.mjs`, which is at `:27`; row 02 a source-text
count 6 -> 0 in `operator-console.test.mjs`), and gate 10's
`ci_home_gzip_kb` against the lowered ceiling is the bytes guard.

### 4. Order and collisions

- Dependencies still unlanded: `git log origin/master --oneline -E --grep='SPL-7064|SPL-7196|SPL-7281' --since=2026-12-03`
  -> nothing; the ceiling on origin/master is still 352.1 (check 2). Batch 1
  waits, as plan 3.1 says.
- `lane-map.sh --check <row 01 and 02 files, the three W1 tests, the e2e of W3> --agent c-826`,
  22:45:04Z -> **rc 4**: `WARN no live lane lists <all 14 paths>, but 18 live lane(s) record no files`,
  among them `c-016 ... c002-ci-home-ceiling-raise-measured-noise` (the
  ceiling raise of plan 3.1, now placed), `c-073 ... spl7064-land-c837-branch`
  and `c-495-rotate` (both rotated; the planner's 21:40Z read had them at
  exit 3 on these files). No lane lists a row file; R3 at placement must
  re-read it (N6).

### 5. Distribution hygiene

`cd csi-spl-iac && ./run -a do_check_dist_hygiene` ->
`INFO distribution-hygiene: clean over the tracked tree of <worktree>`
(run before this file was written; re-run before the push).

## Defects

- **W1** (plan line 120, row 01 "test + red control" and "sites"). The row
  removes the `label` literals from `tenant-settings-nav.ts`; three unit
  tests pin them there and go red, and the row names none of them as an
  edit:
  - `tests/unit/tenant-settings.test.mjs:47`
    `ok('every section names a permission', TENANT_SETTINGS_SECTIONS.every((s) => s.perm && s.label.startsWith('tenant_settings.')))`;
  - **`tests/unit/takeover-ladder.test.mjs:79`** (reads the nav's source text)
    `ok('the nav lists the section for tenant.settings', nav.includes("{ id: 'takeover', label: 'tenant_settings.takeover', perm: 'tenant.settings' }"))`;
  - `tests/unit/unused-exports.test.mjs:67`
    `['src/utils/tenant-settings-nav.ts', ['FLEET_LOAD_SECTION']],` (the wrong
    path once `FLEET_LOAD_SECTION` moves).
  The "also run" `grep -l tenant-settings-nav tests/unit` runs them, but R2
  wants them in the test column as tests the row changes, the source-text one
  bold. Also `tests/unit/fleet-load.test.mjs:36` and
  `tests/unit/hours-norm.test.mjs:13` import `tenantSettingsSections` from
  the nav module: if it moves (one side of the plan's fork), their import
  lines change too. Fix: name these in row 01's test column and say which
  side of the fork the row takes.
- **W2** (plan line 120, row 01 practice: "the `label` of each section and of
  `FLEET_LOAD_SECTION`"). `tenant-settings-nav.ts:47` holds a third one,
  `const COST_ALLOC_SECTION = { id: 'cost-allocation', label: 'tenant_settings.section_cost_allocation' }`,
  which `tenantSettingsSections` (`:68`) and `tenantSettingsSectionOf`
  (`:95`) use. Left there it keeps one key in core (check 2: 142, not 143)
  and the row's guard "keep holds no section label key, the keys read from
  the module itself" passes while one label is still first-screen. Fix: name
  `COST_ALLOC_SECTION`'s label in the move (`tests/unit/cost-allocations.test.mjs:194`
  pins only `id: 'cost-allocation'` in the nav source, which stays).
- **W3** (plan lines 121 and 203-204, row 02). The plan keeps
  `OPERATOR_MOCK_KEY` and `browserStore` in `operator-console.mjs` and moves
  "the mock's readiness fixtures", but says nothing of
  `OPERATOR_MOCK_STORE_KEY` (`:17`, read only by the mock at `:166`, `:171`)
  or `OPERATOR_MOCK_READINESS_KEY` (`:331`). `tests/e2e/operator-console.test.mjs:21`
  imports `OPERATOR_MOCK_STORE_KEY` from `operator-console.mjs`, and that e2e
  file is not a row site. Fix: say both keys stay (two short strings), or add
  the e2e import line as a site.

## Notes

- **N1** `W`: today's `^docs\(p24-plan` read gives `2289c4744`
  (2026-12-04T22:25:07+01:00), not `9f617d60f`; 5.3 keeps the recorded `W`.
  A one-line note in the plan's window paragraph would save the next reader
  this check.
- **N2** The CI pin is `node-version: 22` (a floating major). Plan section 4
  could say: read the generate job's `node: v` line on the row's parent run
  and build with that one, not a fixed 22.23.5.
- **N3** Row 01's expected range: the -2.6 KB end is c-565's difference
  (n=1); the -2.0 KB end has no source. Say where it comes from, or give one
  number.
- **N4** "slower by more than the two runs' spread" (plan line 191): define
  it (e.g. after-p50 minus before-p50 greater than the larger of the two
  max-minus-min ranges), so two lanes read it the same.
- **N5** The paint is the mock build's, as CI's bytes are; say so in the
  paint baseline line so a reader does not take it for prd.
- **N6** Plan 3.2 records exit 3 (c-495, c-073); the map now reads exit 4
  with both rotated and recording no files, and the ceiling-raise lane
  (c-016) placed. Re-read at placement (R3), as the plan says.
- **N7** Plan line 121 cites `operator-console.mjs` `:330` as the start of
  the fixtures; `:330` is the doc comment above `OPERATOR_MOCK_READINESS_KEY`
  (`:331`, as editor 5.2 says). Harmless.
- **N8** Plan section 5 names the cross-vendor seat as agy or grok; this
  seat is claude under waiver 1a7c70da. v1.0's consensus table should record
  the waiver.

## Re-review: v1.0 `e13cfd1f0d359f6ae862755532aa32456711cdf0`

Named by the holder (c-002, msg fa278daf). `git ls-remote origin refs/heads/review/c002-perf-round-25-planner`
-> `e13cfd1f0d359f6ae862755532aa32456711cdf0`; its parent is `db38fc632a`
(a fast-forward), author and committer the repo's canonical identity, no AI
trailer (`git log -1 --format=%B | grep -iE 'co-authored|generated|session'`
-> nothing). `git diff --stat db38fc632a e13cfd1f0d` -> `perf-round-25-plan.md`
45 lines (+33 -12 per the holder), `perf-round-25/editor.md` +5. Read in full
with `git diff db38fc632a e13cfd1f0d`.

- **W1 folded.** Row 01's sites cell now names `tenant-settings.test.mjs:47`,
  `takeover-ladder.test.mjs:79`, `unused-exports.test.mjs:67`, and
  `fleet-load.test.mjs:36`, `hours-norm.test.mjs:13` if
  `tenantSettingsSections` moves: the five cites of this file, which printed
  as quoted in W1.
- **W2 folded.** Row 01 moves the `COST_ALLOC_SECTION` label
  (`tenant-settings-nav.ts:47`) too, and says that left behind it keeps one
  key (142 leave, not 143), as check 2 measured.
- **W3 folded.** Row 02 moves `OPERATOR_MOCK_STORE_KEY` (`:17`) and
  `OPERATOR_MOCK_READINESS_KEY` (`:331`) and names
  `tests/e2e/operator-console.test.mjs:21` as a site (its import splits,
  `OPERATOR_MOCK_KEY` stays). No non-mock code reads either key
  (`git grep -n "OPERATOR_MOCK_STORE_KEY\|OPERATOR_MOCK_READINESS_KEY" 6230d11a1 -- csi-spl-wui`
  -> only `operator-console.mjs` `:17`, `:166`, `:171`, `:331`, `:390`, the
  `.d.ts` and the two tests). Row 02 now edits 4 code files and 2 tests.
- **N2 to N8 folded** (the floating node pin, the one-source -2.6 KB, the
  spread defined as the larger max - min of the two n=10 runs, the mock
  build named, the lane map re-read at 22:57:47Z, `:331`, the seat in the
  consensus table).
- **N1 taken the other way.** v1.0 moves `W` to `2289c4744`'s date
  (2026-12-04T22:25:07+01:00), where 5.3 keeps the date read at the round's
  open. Harmless here: both windows read `0` `(p25-` commits, no p25 row can
  land before this signature, and the round's own branches (`e13cfd1f`,
  `f031f206`) are newer than either date, so the branch prune keeps them.
  Not a defect; noted (N9).
- `HYGIENE_TREE=<detached checkout of e13cfd1f0d> HYGIENE_MSG_RANGES=db38fc632a..e13cfd1f0d ./run -a do_check_dist_hygiene`
  -> `commit-message hygiene: clean over 1 commit message(s)` and
  `distribution-hygiene: clean over the tracked tree`.

New notes, none blocking:

- **N9** `W` (above).
- **N10** Row 02's red control says "on the parent 6", but its case now also
  counts the two moved key exports: on the parent that count is 8 if they
  are counted together. The lane writes the number it reads.
- **N11** The paint baseline bullet (plan section 1) has an unbalanced
  parenthesis after "panel N5); the `wui-mock-bundle` artifact ...)".
- **N12** The v1.0 change log says "W2 `COST_ALLOC_SECTION` moves too (142
  keys)"; with it moved 143 leave (142 was the count with it left behind).
  The row text itself is right.

## Signature

v0.1 `db38fc632a5fe68f82c798bde1714c73d934d8ac`: FAIL (W1 to W3).
v1.0 `e13cfd1f0d359f6ae862755532aa32456711cdf0`: **PASS**, signed by c-826
(claude, waiver 1a7c70da as extended by c-001 for SPL-7254). Notes N9 to N12
need no new plan sha.
