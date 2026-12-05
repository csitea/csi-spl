# Perf round 25 (p25): plan panel seat, claude, v1.0 re-review (waiver 1a7c70da)

Seat: c-046 (claude), placement `c002-perf-round-25-v1-claude-waiver-panel-seat`,
under waiver 1a7c70da as extended by c-001 for SPL-7254. A fresh session: it
read only the tree, its brief and the repo docs, nothing of the planner's or
the v0.1 seat's session or worktree.

Plan read: `d4177705b8527b3cde6123716a86c1611d0bcd7a` (v1.0, on `origin/master`
since 2026-12-05 00:29Z; author and committer the repo's canonical address:
`git log -1 --format='%H %ae %ce %ci' d4177705b...` printed the csitea
address twice). Files read at that sha:
`csi-spl-doc/doc/md/perf-round-25-plan.md`,
`csi-spl-doc/doc/md/perf-round-25/editor.md`. The v0.1 verdict read with
`git show origin/review/c002-perf-round-25-claude-seat:csi-spl-doc/doc/md/perf-round-25/seat-claude.md`
(branch tip `7b225b350f5baf1d9dcdeba0c164b359741c5c77`). Code read on
`origin/master` `3e86f1fce97a1aaae3f55f26f13eff8214830363` (fetched 13:2xZ).
Rules read: `rounds-rulebook.md` sections 2.1, 2.2, 3.1, 3.2, 4.1 to 4.5,
5.1, 5.3; `developer-guide.md`.

The landed v1.0 is the sha c-826 signed: `git diff --stat
e13cfd1f0d359f6ae862755532aa32456711cdf0 d4177705b8527b3cde6123716a86c1611d0bcd7a --
csi-spl-doc/doc/md/perf-round-25-plan.md csi-spl-doc/doc/md/perf-round-25/editor.md`
printed nothing (rc 0). The signature came first: `git log -1 --format='%h %cI'
7b225b350` -> `2026-12-05T01:31:43+02:00` (23:31Z on 12-04), the plan landed
`2026-12-05T01:29:21+01:00` (00:29Z on 12-05).

## Verdict: PASS on `d4177705`

W1 to W3 of the v0.1 FAIL are folded and every file:line they name prints
as quoted on today's `origin/master`. N1 to N8 are folded (N1 the other way,
with its reason). The 143-key count reproduces on today's tree with the
tree's own splitter. Order and dependencies are stated (row 01 waits for
SPL-7064, row 02 after row 01). No new defect; notes N1 to N7 below need no
new plan sha.

## Checks, each with the command and what it printed

### 1. W1, W2, W3 folded

Each cite was read with `git show 3e86f1fce:csi-spl-wui/<file> | sed -n <N>p`
(`M` = `3e86f1fce`).

W1, plan line 125 (row 01 sites): "Tests that pin the labels in
`tenant-settings-nav.ts` and go red on the move, edited to read the new
module (panel W1): `wui/tests/unit/tenant-settings.test.mjs:47` ...,
`takeover-ladder.test.mjs:79` ..., `unused-exports.test.mjs:67` ..., and, if
`tenantSettingsSections` moves, `fleet-load.test.mjs:36` and
`hours-norm.test.mjs:13`". Folded, and correct:

| cite | line printed on `3e86f1fce` |
|---|---|
| `tests/unit/tenant-settings.test.mjs:47` | `ok('every section names a permission', TENANT_SETTINGS_SECTIONS.every((s) => s.perm && s.label.startsWith('tenant_settings.')))` |
| `tests/unit/takeover-ladder.test.mjs:79` | `ok('the nav lists the section for tenant.settings', nav.includes("{ id: 'takeover', label: 'tenant_settings.takeover', perm: 'tenant.settings' }"))` |
| `tests/unit/unused-exports.test.mjs:67` | `['src/utils/tenant-settings-nav.ts', ['FLEET_LOAD_SECTION']],` |
| `tests/unit/fleet-load.test.mjs:36` | `const { tenantSettingsSectionOf, tenantSettingsSections } = await importTs('src/utils/tenant-settings-nav.ts')` |
| `tests/unit/hours-norm.test.mjs:13` | `const { tenantSettingsSections } = await importTs('src/utils/tenant-settings-nav.ts')` |

W2, plan line 125 (row 01 practice): "The labels (the `label` of each
section, of `FLEET_LOAD_SECTION` and of `COST_ALLOC_SECTION`,
`tenant-settings-nav.ts:47`; left behind, core keeps
`tenant_settings.section_cost_allocation`: 142 keys leave, not 143, panel
W2) move". Folded, and correct:

- `tenant-settings-nav.ts:47` -> `const COST_ALLOC_SECTION = { id: 'cost-allocation', label: 'tenant_settings.section_cost_allocation' }`.
- `:24` -> `export type TenantSection = { id: string, label: string, perm: string, also?: string[] }`;
  `:95` -> `if (id === FLEET_LOAD_SECTION.id || id === COST_ALLOC_SECTION.id) return id`;
  `wc -l` -> 97: the site `:24-95` holds.
- `grep -c "label: 'tenant_settings\."` on the file -> `13` literals, and every
  `tenant_settings.*` literal in the file is a label (my scan: `tenant_settings literals in nav 13 []`).
- The 143 / 142: check 3.

W3, plan line 126 (row 02) and lines 216-217: the two mock-only keys move
(`OPERATOR_MOCK_STORE_KEY` `:17`, `OPERATOR_MOCK_READINESS_KEY` `:331`) and
`wui/tests/e2e/operator-console.test.mjs:21` is a site ("the import splits,
`OPERATOR_MOCK_KEY` stays"). Folded, and correct:

- `operator-console.mjs:17` -> `export const OPERATOR_MOCK_STORE_KEY = 'spool.mock.operator_workspaces'`.
- `operator-console.mjs:331` -> `export const OPERATOR_MOCK_READINESS_KEY = 'spool.mock.operator_readiness'`.
- `tests/e2e/operator-console.test.mjs:21` -> `import { OPERATOR_MOCK_KEY, OPERATOR_MOCK_STORE_KEY } from '../../src/utils/operator-console.mjs'`.
- Every file that names a moved symbol (R2, third bullet):
  `git grep -lE "operatorMockSeed|mockOperator(List|Create|Patch|Archive|Readiness)|OPERATOR_MOCK_STORE_KEY|OPERATOR_MOCK_READINESS_KEY" origin/master -- csi-spl-wui`
  -> `src/types/operator-console.d.ts`, `src/utils/operator-console.mjs`,
  `src/utils/spool-client-lazy.mjs`, `tests/e2e/operator-console.test.mjs`,
  `tests/unit/operator-console.test.mjs`: all five are row 02 sites.
- What stays is real code: `operator-console.mjs` `:240`
  `export function readinessStuck`, `:252` `export function normalizeOperatorReadiness`
  (both before `:331`, both pinned by `tests/unit/operator-console.test.mjs:131-132`);
  lines 331 to 397 hold only `OPERATOR_MOCK_READINESS_KEY`, `READINESS_AT`,
  `readinessStep`, `readinessDone`, `readinessPatch`, `readinessDefault` and
  `mockOperatorReadiness` (`sed -n 325,397p | grep -nE '^(export )?(const|function|async)'`).

### 2. N1 to N8

| v0.1 note | v1.0 | where |
|---|---|---|
| N1 `W` | taken the other way: `W=2026-12-04T22:25:07+01:00` (`2289c4744`), with the reason (v0.1 read W before the p24 close landed) | plan lines 39-41, editor 1 |
| N2 node floats | folded: "the workflow pins `node-version: 22`, which floats, so a row reads the node version from its own gate 10 log" | plan line 62 |
| N3 one source | folded: "about -2.6 KB ... c-565's -2,579 B, n=1, by difference: the only source, panel N3" | plan line 125 |
| N4 spread | folded: "slower than the parent's by more than the larger of the two bundles' max - min over their n=10 (the spread, panel N4)" | plan line 204 |
| N5 mock build | folded: "`NUXT_PUBLIC_USE_MOCK=1`: the paint of the mock bundle, not of prd, panel N5" | plan line 70 |
| N6 lane map | folded: re-read 22:57:47Z on `1bc67fb6a`, 7 overlaps, "not free: the rows wait" | plan lines 168-175 |
| N7 `:331` | folded: `OPERATOR_MOCK_READINESS_KEY` (`:331`) | plan line 126 |
| N8 the seat | folded: c-826 claude, cross-vendor waiver `1a7c70da` in the consensus table | plan line 294 |

N1 taken the other way is not a defect: check 5 below reads 0 rows in that
window, and the round's branches are newer than either date.

### 3. The cheapest measurement, re-run read-only

The 143 keys, on `origin/master` `3e86f1fce`, with the tree's own
`src/node/i18n/split-catalogue.mjs`. Its import of `@intlify/bundle-utils`
is not installed on this box (`ls <main checkout>/csi-spl-wui/node_modules/@intlify/bundle-utils`
-> `No such file or directory`) and the brief installs nothing, so: `git
archive 3e86f1fce csi-spl-wui/src csi-spl-wui/i18n/locales/en.json` into a
scratch dir, that one import stubbed (`diff` original vs copy: line 26 only;
`generateJSON` is used by `compiledModule`, not by `keysNamedBy`), node
v20.19.2, a scratch script calling `firstScreenFiles()` and `keysNamedBy()`:

- `files 659 nav 1 gate 0 opc 1 lazy 1 ts-pages 0`: the first-screen graph
  reaches `tenant-settings-nav.ts`, `operator-console.mjs` and
  `spool-client-lazy.mjs`, not `useTenantSectionGate.ts` and no
  `pages/tenant-settings*` (as plan line 125 and editor 5.1 say).
- `core 1711 ts 214 | without nav 1568 ts 71 diff 143 tsdiff 143`: **143
  `tenant_settings.*` keys** leave core when the nav module leaves the set,
  the plan's number, on a tree 1 file and 5 core keys larger than `6230d11a1`
  (658 / 1,706 there).

Importers of `utils/operator-console.mjs`, `git grep -n "operator-console\.mjs" origin/master -- csi-spl-wui/src csi-spl-wui/tests | grep import`:
`components/OperatorPane.vue:212` (type only), `stores/operator-pane.ts:16`
(`normalizeOperatorWorkspaces, operatorConsoleVisible`) and `:17` (type),
`utils/agent-caps.mjs:16` (`OPERATOR_MOCK_KEY, OPERATOR_WS_ID_RE, browserStore, opError`),
`utils/spool-client-lazy.mjs:24` (the five `mockOperator*`),
`tests/e2e/operator-console.test.mjs:21`, `tests/e2e/section-closes-pane.test.mjs:25`
and `tests/unit/agent-caps.test.mjs:21` (`OPERATOR_MOCK_KEY` only, which
stays). Only `spool-client-lazy.mjs` imports the mock at run time, as plan
line 126 says.

Bytes today (not a plan claim, context for the rows): gate 10 run
47520915673 on `91a605888`, generate job 145681012096,
`gh api .../jobs/145681012096/logs | grep -oE 'node: v[0-9.]+|ci_home_gzip_kb=[0-9.]+ ...'`
-> `node: v22.23.5`, `ci_home_gzip_kb=351.9 ci_initial_gzip_kb=154.4`, `PASS`
(n=1). See N2.

Paint: NOT RUN (no WUI toolchain in this worktree; the brief allows no install).

### 4. Order and collisions

The plan says so. Plan 3.1 (lines 132-144): "c-073's SPL-7064 (it edits
`tests/unit/i18n-split.test.mjs` and `utils/spool-client-lazy.mjs` ...): R3
at placement; each row waits for the lane that holds one of its files";
"**Batch 2**: row 02 ... after row 01 lands: both rows set the same ceiling
lines"; row 02's batch cell (line 126): "**2**: after row 01 lands (R1: the
ceiling files); placed within 30 minutes of it (R16)".

State of the dependencies on `3e86f1fce`:

- SPL-7064 has not landed: `git merge-base --is-ancestor 443efb56f 3e86f1fce`
  -> not an ancestor; `git branch -r --contains 443efb56f` ->
  `origin/review/c-073-spl7064-rebase-443e`. Row 01 still waits.
- The ceiling raise has landed: `git log -3 -- .../perf-budgets.json` ->
  `857039d46 chore(doc, SPL-7281): raise ci_home_gzip_kb 352.1 -> 352.2 ...`;
  `perf-budgets.json:9` -> `"ci_home_gzip_kb": 352.2,`, `:37` ->
  `"ci_home_gzip_kb": 352.2`; `calendar.test.mjs:38` -> `const HOME_KB = 352.2`.
- SPL-7196 has landed its `spool-client-lazy.mjs` edit:
  `git log --since=2026-12-04T22:25:07+01:00 -- csi-spl-wui/src/utils/spool-client-lazy.mjs`
  -> `52fb6113e ... feat(wui, SPL-7196): ...`.

`lane-map.sh --check <the 18 row paths: row 01's nav, labels module, two
pages, five unit tests and i18n-split.test.mjs; row 02's
operator-console.mjs, operator-console-mock.mjs, spool-client-lazy.mjs,
operator-console.d.ts, the unit and e2e operator-console tests; perf-budgets.json,
calendar.test.mjs> --agent c-046`, 13:23:57Z -> **rc 4**:
`WARN no live lane lists <all 18 paths>, but 13 live lane(s) record no files:
their scope is unknown, not free`; among the 13 `unknown: c-073@<box>
c-073-c001-spl7064-land-c837-branch has no files recorded`. No lane lists a
row file; R3 at placement re-reads it (N7).

### 5. Slug and window

- `git log origin/master --since=2026-12-04T22:25:07+01:00 --oneline -E --grep='\(p25-' | wc -l`
  -> **`2`**, not 0. The two are the plan's own commits:
  `d4177705b ... docs(p25-plan, SPL-7254): perf round 25 plan v1.0 ...` and
  `7164c30cf ... docs(p25-plan, SPL-7254): perf round 25 plan v0.1 ...`
  (same command with `--format='%h %cI %s'`).
- Rows only: the same with `--grep='\(p25-0[0-9]'` -> `0`; with
  `--grep='^perf\(p25-'` -> `0`. **No row has landed.** See N1.
- `git ls-remote origin 'refs/heads/*p25*' 'refs/heads/*perf-round-25*'` ->
  one line, `7b225b350f5baf1d9dcdeba0c164b359741c5c77 refs/heads/review/c002-perf-round-25-claude-seat`
  (this seat's branch).

### 6. Distribution hygiene

`cd csi-spl-iac && ./run -a do_check_dist_hygiene` ->
`INFO distribution-hygiene: clean over the tracked tree of <worktree>`
(before this file was written; re-run before the push).

## Defects

None.

## Notes

- **N1** The plan's status command (section 7, line 264,
  `--grep='\(p25-'`) and the brief's check 5 also count the plan's own
  `docs(p25-plan` commits: it prints 2 today with no row landed. Rulebook 4.5
  and 5.3 use the same pattern, so it is the rule's form; a reader of R6
  status must subtract the plan commits, or grep `\(p25-0`. The review count
  (line 265, `\(p25-0[12]`) is already row-only.
- **N2** The bytes baseline moved: 351.7 KB (plan lines 63, 125, 126, n=2 on
  `ffb5a15d5`) -> 351.9 on `91a605888` (gate 10 run 47520915673, n=1), with
  the ceiling now 352.2 (`857039d46`): 0.3 KB of headroom. Plan 3.1's last
  bullet ("every row re-measures its baseline on its parent") covers it.
- **N3** Plan 3.2 (lines 176-178) says spec 196 T6 (SPL-7138) "adds bytes,
  edits no row file". It landed `181f603b7` (2026-12-05 00:48Z), which edits
  `tests/unit/i18n-split.test.mjs`, row 01's test file (`git log
  6230d11a1..3e86f1fce -- csi-spl-wui/tests/unit/i18n-split.test.mjs` -> that
  commit, +5 -1, the `ON_DEMAND_COMPONENTS` list and a tag-bar case). It is
  on trunk, so it is a rebase for row 01, not a collision.
- **N4** `tests/unit/help-settings-coverage.test.mjs:19` imports
  `TENANT_SETTINGS_SECTIONS` from the nav module and is not named in row 01.
  It reads only `s.id` (`:77-79`), which stays, so it does not go red; row
  01's "also run" `grep -l tenant-settings-nav tests/unit` runs it.
- **N5** If `tenantSettingsSections` moves, `tests/unit/tenant-settings.test.mjs:8`
  (its import line, `const { TENANT_SETTINGS_SECTIONS, tenantSettingsSectionOf, tenantSettingsSections, tenantSettingsVisible } = await importTs('src/utils/tenant-settings-nav.ts')`)
  changes too; the plan names that file at `:47` only. Same file, so no
  missing site.
- **N6** c-826's N10 and N12 stay in the v1.0 text (it is the sha they
  signed): row 02's red count "on the parent 6" (line 126) is 8 if the two
  moved key exports are counted with the six functions (`grep -nE
  '^export (async )?function (mockOperator|operatorMockSeed)|^export const OPERATOR_MOCK'`
  -> 6 functions and 3 keys, of which `OPERATOR_MOCK_KEY` stays); the change
  log (line 281) says "(142 keys)" where the row text and the commit body
  say 143 leave. The lane writes the number it reads.
- **N7** The lane map reads rc 4 at 13:23:57Z with 13 lanes that record no
  files, c-073 (SPL-7064) among them. R3 at placement, as the plan says.

## Signature

v1.0 `d4177705b8527b3cde6123716a86c1611d0bcd7a`: **PASS**, signed by c-046
(claude, waiver 1a7c70da as extended by c-001 for SPL-7254). Notes N1 to N7
need no new plan sha.
