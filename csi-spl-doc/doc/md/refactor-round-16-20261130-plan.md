# Refactoring round 16 (2026-11-30) - plan (2 rows)

> Generated from qto doc `81421cc5-a175-4988-b921-25de791e8bc8`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Epic: SPL-2402
Spec: csi-spl-doc/specs/011-spool-project-refactor
Class: refactor
Kind: specs_and_docs
Issue: SPL-6876
Topic: d5b1f8e5-eeb5-41bc-a444-7dfa7aa40c18
Discussion: d5b1f8e5-eeb5-41bc-a444-7dfa7aa40c18 (t1 #refactoring, "Refactor round 16", opened by c-002, post 2c1e5ef8)
Window: W=2026-11-29T13:51:11+02:00

Owner HUM-10 directives and fleet rules, by pointer:
- msg 3d22fcea: rounds run continuously, no owner go
  ([rounds-rulebook.md](rounds-rulebook.md) 1.4).
- t1 2026-11-18 (rulebook 5): small rounds, aim at 2 rows, at most 3; one number per
  kind, after 99 comes 01 (rulebook 5.3). The older cycle already created
  `refactor-round-16-plan.md` and `refactor-round-16-retro.md` on `origin/master`, so
  this round carries its open date (rulebook 5.3): plan
  `refactor-round-16-20261130-plan.md`, retro `refactor-round-16-20261130-retro.md`,
  seat dir `refactor-round-16-20261130/`, Qto doc title the same, rows `r16-<NN>`,
  commit scope `docs(r16-plan, SPL-6876)`.
- **The perf floor is overridden for this round.** The rulebook 4.4 count is under 20%
  (1.1), which would put a perf round in this round's place (rulebook 1.4, owner msg
  98dedfc4). The owner answered **C** on poll 29ede56a (t1 7c9f19b8, msg 01491409,
  11:16Z): *"Both: r16 now and p23 alongside it"*. So this refactor round runs, and perf
  round 23 runs beside it (R1 and R3 hold across both: section 2.2).
- owner 10-17 (t1 b61851fb, msg 91bf8278): no mistral coding or testing rows; mistral
  sits on no review since 2026-11-25 (owner t1 91992830 msgs 65a45673, 591ca574).
- Rules: [rounds-rulebook.md](rounds-rulebook.md) (R1-R16, sections 3 and 5). The
  rulebook wins over this plan.

**What this round is.** Round 15
([refactor-round-15-20261128-plan.md](refactor-round-15-20261128-plan.md), SPL-6737) is
closed on `origin/master`: `r15-01` `8d82e6411` (SPL-6795) and `r15-02` `87e2cba80`
(SPL-6796), close commit `5c73a6c68`, retro
[refactor-round-15-20261128-retro.md](refactor-round-15-20261128-retro.md). That retro's
section 6 and r15's section 7 are this plan's first inputs (1.2).

Both rows are **one fact, one copy** (developer guide 2.2.4), web UI only, in the
workspace marketing settings (spec 090), non-secret, zero-PG, with zero behaviour
change. Each moves byte-identical code into `src/utils/marketing-meta.mjs`, a module
every caller **already imports**, so neither adds an import edge (r14-02's and r15's
shape), and each lands with a test that is RED on its parent:
- **Row 01 (the failed-read view once, 4 `csi-spl-wui` files):** `xLoadView`
  (`src/utils/marketing-x.mjs:85-91`) and `liPageLoadView`
  (`src/utils/marketing-linkedin-page.mjs:45-51`) are byte for byte `metaLoadView`
  (`src/utils/marketing-meta.mjs:107-113`), name aside: 503 = `not_configured`,
  404 / 403 = `hidden`, else `failed`. Both modules already import `marketing-meta.mjs`
  (`:8`, for `blogPostUrl`). The row makes each name an alias of `metaLoadView`
  (`export const xLoadView = metaLoadView`), so the callers and their imports do not
  change. Guarded by an identity check in each module's unit test, plus a 403 check the
  three copies never had (1.5, `m1d`).
- **Row 02 (the account status key once, 5 `csi-spl-wui` files):**
  `src/components/MarketingAccounts.vue:87-91`, `MarketingXAccounts.vue:81-85` and
  `MarketingLinkedInPages.vue:85-89` carry the same 5-line `statusKey`, the i18n key of
  a connected account's status line (`tenant_settings.marketing_meta_status_*`). All
  three already import `marketing-meta.mjs` (`:69`, `:63`, `:67`). The row hosts it there
  as `metaStatusKey` and the three components import it. Guarded by 4 new checks in
  `tests/unit/marketing-meta.test.mjs`.

The two rows share no file: both are **Batch 1** (2.1).

**Status: closed.** Both rows landed on `origin/master` (`r16-01` `e494373e6` SPL-6911,
`r16-02` `a1105c6b9` SPL-6914; section 8), each by a claude author with a claude R7 PASS
under waiver `1a7c70da`, and both are served on dev and prd; retro:
[refactor-round-16-20261130-retro.md](refactor-round-16-20261130-retro.md). Plan v1.0
(`ec8fb086d`, landed as `28f9c450a`), signed by the panel (section 9). Editors: **c-006** wrote v0.1, **c-194**
v1.0 (both claude, the specs_and_docs backup: agy, the main, is out of weekly quota
until about 2026-12-03 per the planner brief).

**One sha:** every count is measured on **`68e730c93`**
(`68e730c9334b038c3de46c8aef5a3f438e9a34cc`, `origin/master` at 2026-11-30T11:56:15Z,
commit time 2026-11-30T13:43:56+02:00), n=1 per command unless stated. The tests of 1.5
ran in scratch copies of a `git archive` of `68e730c93` (not committed): "base"
unmodified, "head1" = base + row 01 as in 1.3, "head2" = base + row 02 as in 1.4; each
red control and mutation ran on its own copy. 1.3 and 1.4 print each head as a unified
diff against `68e730c93` (`git apply --check` rc 0 for each, and for head2 on head1), so
a panel or R7 seat can rebuild head1 and head2 and check the sha256 values. Queue, lane
map, brief and branch reads are live state and carry their own times.

**The plan's branch and the measured sha** (panel N3): `review/c002-refactor-round-16-planner`
sits on `8a0bb2a4c`, one commit past `68e730c93`
(`git merge-base --is-ancestor 68e730c93 8a0bb2a4c` rc 0); that commit touches only
`csi-spl-orc/src/bash/run/spl-review-go.func.sh` and its test
(`git diff --name-only 68e730c93 8a0bb2a4c` -> 2 files), none of the 9 row files. The
row files did not move since `68e730c93`: `git diff --name-only 68e730c93 <origin/master> -- <the 9 row files> | wc -l`
-> 0 on `64604e4f6` (c-147, 19:2xZ) and again 0 on `c977cd234` (c-194,
2026-11-30T22:17Z). Every count stays on `68e730c93`. v1.0 re-checked the two patch
files: extracted from this file, `sha256sum` -> the head1 and head2 values of 1.3 and
1.4, unchanged.

<a id="ws-doc-d58aed87-f5fc-45f9-bbd8-f654d49e3857"></a>
## 1. Baseline

<a id="ws-doc-04569d61-fa03-4a62-8261-a6b60ec35aa9"></a>
### 1.1 Window, slug proof, perf floor and old-cycle leftovers (rulebook 5.3, 4.4)

2026-11-30T11:56:15Z, n=1, after a fresh fetch:

- **Window: W=2026-11-29T13:51:11+02:00**, from
  `git log origin/master --format='%h %cI %s' | grep -E '^[0-9a-f]+ \S+ docs\(r15-(plan|close)' | head -1`
  -> `5c73a6c68 2026-11-29T13:51:11+02:00 docs(r15-plan, SPL-6737): refactor round 15 closed: r15-01 8d82e6411 and r15-02 87e2cba80 landed, cross-vendor claude R7 PASS each, retro written`
  (the r15 close commit; the same sha and date the brief quoted at queue time). Read
  once; every later R4, R6, 2.7.5 and `PRUNE_SINCE` read for r16 uses this W.
  The rulebook 5.3 form gives the same (panel N6; re-run by c-194, 2026-11-30T22:1xZ):
  `git log origin/master -1 --format='%h %cI' -E --grep='^docs\(r15-plan'` ->
  `5c73a6c68 2026-11-29T13:51:11+02:00`. It needs the `-E` that 5.3 carries: without
  it git refuses the pattern (`fatal: ... Unmatched ( or \(`).
- **Slug proof since W:**
  `git log origin/master --since="2026-11-29T13:51:11+02:00" --oneline -E --grep='\(r16-' | wc -l`
  -> **0**.
- **Remote heads:**
  `git ls-remote origin 'refs/heads/review/r16-*' 'refs/heads/wip/*r16*' 'refs/heads/*-r16-*' 'refs/heads/*refactor-round-16*'`
  -> **0** lines. So `r16-01` and `r16-02` are free. This plan's own branch is
  `review/c002-refactor-round-16-planner` (not matched by `review/r16-*`).
- **Perf floor (rulebook 4.4):** the 4.4 command on `68e730c93` ->
  `perf 24 refactor 115 perf-share 17.3% under-20` (5 x 24 = 120 < 139). The same
  numbers c-002 read on `5025e3cc3`. Under the floor; the owner's answer C (msg
  01491409) runs this round anyway, with perf round 23 beside it.
- **Old-cycle files (before W):**
  `git ls-tree --name-only origin/master csi-spl-doc/doc/md/ | grep refactor-round-16`
  -> 2: `refactor-round-16-plan.md`, `refactor-round-16-retro.md` (no old seat dir). The
  dated names of this round match 0 entries.
- **Old-cycle row commits (before W):**
  `git log origin/master --format='%h %cI %s' -E --grep='\(r16-' | wc -l` -> 10, all
  2026-10-21 to 2026-10-26: `058b03225` (r16-02), `22d363c9e` (r16-03), `6228bf921`
  (r16-01), `f2715da08` (r16-04), `0fc8e3629` (r16-06), `bc8b0091d` (r16-05),
  `c4884480d` (r16-07), `26e0d8a86` (r16-08), `438c6e906` (r16-09), `2d7fffe42`
  (r16-10). Each is older than W, so no R4 / R6 / 2.7.5 read of this round sees them.
- **Briefs on the planner box**
  (`ls -la /var/spool-hub/dispatch/briefs | grep -E 'r16|round-16'`): besides this
  planner's brief (`c002-refactor-round-16-planner.md`, 2026-11-30T13:28:57 box time,
  +02:00), 20 old-cycle leftovers, all mtime 2026-11-18T12:51 box time (before W): the 8
  `c296-r16-0[1-8]-*` row briefs, `c002-r16-09-*` / `c002-r16-10-*` (row and agy
  reviewer, 4), `c002-r16-agy-r7-reviewer.md`, `c002-r16-b2-agy-r7-reviewer.md`,
  `c002-refactor-round-16-claude-reviewer.md`, and the bug / perf round 16 briefs
  (`c002-bug-round-16-planner.md`, `c002-bug-round-16-mistral-panel-seat.md`,
  `c002-perf-round-16-planner.md`, `c002-perf-round-16-mistral-panel-seat.md`,
  `hand-<box>-c002-perf-round-16-agy-panel-seat.md` (box name masked)). No other r16 head, file or brief
  exists for this cycle.

<a id="ws-doc-c246a1c2-582b-4fa5-83fe-9071a44e7a58"></a>
### 1.2 The brief's inputs, re-measured on `68e730c93`

- **(a) r15 section 7 and the r15 retro, section 6:**
  1. `spl_peer_pids` / `spl_rotate_pids` (the `/proc` PID scan twin): **still deferred
     (R3).** Ask `aa377e76` (`claude:c001-s179-b5-paused-seats-free`), whose brief names
     `spl-rotate-lib.func.sh`, is still queued (4/80, `do_spl_spawn_queue` at
     11:58:37Z). Section 7.
  2. `_sec_<tool>_need` (8 sites), `mockStore`, `mockErr`, `dec`, the calendar pair's
     `save` / `remove` / `addIssue` / `changed`, `disconnect`, `load`, `act`, the
     `spl-issue-*` apply loops and the rest of r15 section 7: unchanged on
     `68e730c93`. The scan of (e) finds each one again; their reasons stand. Section 7.
  3. Retro 6.1 (land a signed plan before its rows run): a holder rule. This plan names
     it in section 9 and in the report: the plan lands on master once the panel signs
     it and the holder confirms the line check, before the rows are placed.
  4. Retro 6.2 (placement vs plan vendor): taken: section 4 says the row vendor and the
     R7 seat are both **re-checked at placement**.
  5. Retro 6.3 (`m2e`'s e2e, the shims typecheck question) and 6.5 (spec 153 Q4 and
     `mockForbidden`): a test-round item and a note for that lane; neither is a
     refactor row.
- **(b) R7 notes of the r15 rows** (read in full on this box, `c-002/archive`):
  - r15-01, c-502 PASS msg b3d36769 on `5e155226a`: N1 (`monitoring-invoices.mjs`'s
    different `mockForbidden(path)`, kept on purpose by r15 section 7), N2 (the one-copy
    import regex matches a one-line import only: a test-strength note), N3 (line numbers
    moved). None is a refactor row. **Taken into this plan:** N2 shapes row 02's
    import check: it matches the name anywhere in the import's braces, so a reordered
    import stays green (`m2d`, 1.5); a wrapped import would still fail it, which the
    r16-02 brief says.
  - r15-02, c-514 PASS msg 166d8fbb on `3c45002b7`: N1 (`IssueSubtaskDialog.vue`'s
    `errorKey` maps to other keys: not a copy) and N2 (a wide shim type, harmless). No
    refactor row.
- **(c) The dispatcher's candidates file** (`/var/spool-hub/dispatch/c002-next-round-candidates.md`,
  221 lines, mtime 2026-11-28T05:41:59 box time): unchanged since r14 and r15 read it
  (221 lines then); nothing new, so r14 1.2 (c) stands: no refactor row. Re-checked
  here: line 115 (`i18n-lang-review-exempt.json:2` `_doc` still says
  `Lang-review: a-NNN`) is still so on `68e730c93`; it is a one-line doc fix in a gate's
  data file, not a refactor (section 7).
- **(d) spec 011 tasks:** `git log 5c73a6c68..68e730c93 --oneline -- csi-spl-doc/specs/011-spool-project-refactor | wc -l`
  -> 0; its open tasks are as r13 1.2 (d) said: each wider than one row or waiting on
  the owner.
- **(e) A duplicate scan of its own** (a script in the planner's scratch dir, on a
  `git archive` of `68e730c93`): WUI `function` declarations over `csi-spl-wui/src`
  (`.mjs`, `.ts`, `.vue`, `.js`), body of 4 lines or more, signature included, own name
  masked, each line trimmed; groups that span 2 or more files (45 printed). Of the
  names never weighed by an earlier plan (`grep -l '\b<name>\b'` over every
  `refactor-round-*`, `perf-round-*` and `bug-round-*` plan and retro -> 0 files):
  - `xLoadView` (`marketing-x.mjs:86`) = `liPageLoadView` (`marketing-linkedin-page.mjs:46`)
    = `metaLoadView` (`marketing-meta.mjs:108`), 6 lines -> **row 01** (1.3).
  - `statusKey` in `MarketingXAccounts.vue:81` = `MarketingLinkedInPages.vue:85` =
    `MarketingAccounts.vue:87`, 5 lines -> **row 02** (1.4).
  - `headersOf` / `rootOf` / `refusal` of `realm-hours-api.mjs` and `hours-team-api.mjs`
    (`refusal` also in `notes-data.mjs` and `stores/notes.ts`), the monitoring pages'
    `ageLabel` / `ago` / `onVisibility`, the marketing components' `ask` and the other
    small twins: section 7.

<a id="ws-doc-6ec33775-0ace-4a6b-8b90-c11727641cb0"></a>
### 1.3 Row 01's site: the failed-read view once, in `marketing-meta.mjs`

On `68e730c93`:

- `marketing-meta.mjs:107-113`: `/** What the section shows for a failed accounts read: 503 = not configured, 404/403 = hidden (the switch says why). */`
  then `export function metaLoadView(err)` with the 5-line body below.
- `marketing-x.mjs:85-91` (`xLoadView`) and `marketing-linkedin-page.mjs:45-51`
  (`liPageLoadView`): their own one-line doc, then the same body:
  `const status = err && typeof err === 'object' ? err.status : 0`;
  `if (status === 503) return 'not_configured'`;
  `if (status === 404 || status === 403) return 'hidden'`; `return 'failed'`.
  `grep -c "if (status === 503) return 'not_configured'"` over the 3 files -> 1 + 1 + 1.
- Both import `marketing-meta.mjs` already (`:8`, `import { blogPostUrl } from './marketing-meta.mjs'`),
  so the alias adds no edge. Their callers (`MarketingXAccounts.vue`: import `:64`,
  call `:94` `view.value = xLoadView(e)`; `MarketingLinkedInPages.vue`: import `:68`,
  call `:98` `view.value = liPageLoadView(e)`; panel N2, `grep -n LoadView` on
  `68e730c93`) and the unit tests keep their names and imports.
- Both modules are lazy (their headers: "Imported only by those lazy components: never
  from the first screen"), and `marketing-meta.mjs` is already in each one's graph:
  no chunk gains a module.
- No `src/types` file declares any of the three names
  (`grep -rn LoadView csi-spl-wui/src/types` -> only `fleet-load.d.ts`'s unrelated
  `FleetLoadView`): the `.mjs` JSDoc is the type.

head1 (`git diff --no-index` of the base and head1 copies, paths made repo-relative;
`sha256sum` of this patch file `bf7d4bf0f1e415ba3f75fcdf5f0d6ac8b6df239d05f2ac0ffdc2459d9834df06`;
`--numstat`: `marketing-linkedin-page.mjs` +3 -8, `marketing-x.mjs` +3 -8,
`marketing-linkedin-page.test.mjs` +2 -0, `marketing-x.test.mjs` +3 -0):

```diff
diff --git a/csi-spl-wui/src/utils/marketing-linkedin-page.mjs b/csi-spl-wui/src/utils/marketing-linkedin-page.mjs
index 0217edb..03f6084 100644
--- a/csi-spl-wui/src/utils/marketing-linkedin-page.mjs
+++ b/csi-spl-wui/src/utils/marketing-linkedin-page.mjs
@@ -5,7 +5,7 @@
  * internal/marketing/linkedin_org.go and internal/hub/marketing_linkedin_org_*.go.
  * Imported only by those lazy components: never from the first screen.
  */
-import { blogPostUrl } from './marketing-meta.mjs'
+import { blogPostUrl, metaLoadView } from './marketing-meta.mjs'
 
 /** LinkedIn's commentary limit of a post, in characters. */
 export const LI_COMMENTARY_MAX = 3000
@@ -42,13 +42,8 @@ export function liPageRows(pages) {
     }))
 }
 
-/** What the Company Page section shows for a failed read: 503 = not configured, 404/403 = hidden. */
-export function liPageLoadView(err) {
-  const status = err && typeof err === 'object' ? err.status : 0
-  if (status === 503) return 'not_configured'
-  if (status === 404 || status === 403) return 'hidden'
-  return 'failed'
-}
+/** What the Company Page section shows for a failed read: metaLoadView, one copy (r16-01). */
+export const liPageLoadView = metaLoadView
 
 /** The i18n key (under tenant_settings.) for a refused Company Page publish. */
 export function liPagePublishErrorKey(err) {
diff --git a/csi-spl-wui/src/utils/marketing-x.mjs b/csi-spl-wui/src/utils/marketing-x.mjs
index fbfc949..4ff84cf 100644
--- a/csi-spl-wui/src/utils/marketing-x.mjs
+++ b/csi-spl-wui/src/utils/marketing-x.mjs
@@ -5,7 +5,7 @@
  * XWeightedLength) and internal/hub/marketing_x_*.go. Imported only by those
  * lazy components: never from the first screen.
  */
-import { blogPostUrl } from './marketing-meta.mjs'
+import { blogPostUrl, metaLoadView } from './marketing-meta.mjs'
 
 /** X's length limit and a link's weight (marketing/x.go XPostMaxWeight, XURLWeight). */
 export const X_POST_MAX = 280
@@ -82,13 +82,8 @@ export function xAccountRows(accounts) {
     .map((a) => ({ id: a.channel_id, platform: 'x', name: a.username ? '@' + String(a.username) : String(a.name || a.user_id || ''), status: String(a.status || '') }))
 }
 
-/** What the X section shows for a failed accounts read: 503 = not configured, 404/403 = hidden. */
-export function xLoadView(err) {
-  const status = err && typeof err === 'object' ? err.status : 0
-  if (status === 503) return 'not_configured'
-  if (status === 404 || status === 403) return 'hidden'
-  return 'failed'
-}
+/** What the X section shows for a failed accounts read: metaLoadView, one copy (r16-01). */
+export const xLoadView = metaLoadView
 
 /** The i18n key (under tenant_settings.) for a refused X publish. */
 export function xPublishErrorKey(err) {
diff --git a/csi-spl-wui/tests/unit/marketing-linkedin-page.test.mjs b/csi-spl-wui/tests/unit/marketing-linkedin-page.test.mjs
index 08f0291..b467123 100644
--- a/csi-spl-wui/tests/unit/marketing-linkedin-page.test.mjs
+++ b/csi-spl-wui/tests/unit/marketing-linkedin-page.test.mjs
@@ -14,6 +14,7 @@ import { readFileSync } from 'node:fs'
 import { dirname, join } from 'node:path'
 import { fileURLToPath } from 'node:url'
 import { LI_COMMENTARY_MAX, liPageCaption, liPageLoadView, liPagePublishErrorKey, liPageRows, liPageUrl } from '../../src/utils/marketing-linkedin-page.mjs'
+import { metaLoadView } from '../../src/utils/marketing-meta.mjs'
 import { runsInUnitSuite } from './lib/in-suite.mjs'
 
 const here = dirname(fileURLToPath(import.meta.url))
@@ -48,6 +49,7 @@ JSON.stringify(rows))
 ok('no vanity name, no link', liPageUrl('') === '' && liPageRows([{ channel_id: 'c', organization_id: '7' }])[0].name === '7')
 ok('503 = not configured, 404 = hidden', liPageLoadView({ status: 503 }) === 'not_configured' && liPageLoadView({ status: 404 }) === 'hidden' &&
   liPageLoadView(new Error('x')) === 'failed')
+ok('r16-01: liPageLoadView is metaLoadView, one copy of the failed-read view', liPageLoadView === metaLoadView)
 ok('403 says only an admin or business owner publishes', liPagePublishErrorKey({ status: 403 }) === 'marketing_li_page_forbidden')
 ok('409, 503 and the rest have their line', liPagePublishErrorKey({ status: 409 }) === 'marketing_meta_conflict' &&
   liPagePublishErrorKey({ status: 503 }) === 'marketing_li_page_not_configured' && liPagePublishErrorKey({ status: 500 }) === 'marketing_publish_failed')
diff --git a/csi-spl-wui/tests/unit/marketing-x.test.mjs b/csi-spl-wui/tests/unit/marketing-x.test.mjs
index a4f2992..a3aff41 100644
--- a/csi-spl-wui/tests/unit/marketing-x.test.mjs
+++ b/csi-spl-wui/tests/unit/marketing-x.test.mjs
@@ -15,6 +15,7 @@ import { readFileSync } from 'node:fs'
 import { dirname, join } from 'node:path'
 import { fileURLToPath } from 'node:url'
 import { X_POST_MAX, X_URL_WEIGHT, xAccountRows, xLoadView, xPostText, xPublishErrorKey, xWeightedLength } from '../../src/utils/marketing-x.mjs'
+import { metaLoadView } from '../../src/utils/marketing-meta.mjs'
 import { runsInUnitSuite } from './lib/in-suite.mjs'
 
 const here = dirname(fileURLToPath(import.meta.url))
@@ -80,6 +81,8 @@ ok('a long post says it was shortened', xPostText(GOLDEN[0].post, 'https://app.e
 const rows = xAccountRows([{ channel_id: 'c1', user_id: '42', username: 'csitea', status: 'active' }, { user_id: 'no-channel' }, null])
 ok('accounts become rows named @username', rows.length === 1 && rows[0].name === '@csitea' && rows[0].platform === 'x' && rows[0].status === 'active', JSON.stringify(rows))
 ok('503 = not configured, 404 = hidden', xLoadView({ status: 503 }) === 'not_configured' && xLoadView({ status: 404 }) === 'hidden' && xLoadView(new Error('x')) === 'failed')
+ok('r16-01: xLoadView is metaLoadView, one copy of the failed-read view', xLoadView === metaLoadView)
+ok('r16-01: 403 = hidden too (the one copy serves Meta, X and LinkedIn)', xLoadView({ status: 403 }) === 'hidden')
 ok('422 = too long', xPublishErrorKey({ status: 422 }) === 'marketing_x_too_long')
 ok('409, 403, 503 have their own line', xPublishErrorKey({ status: 409 }) === 'marketing_meta_conflict' &&
   xPublishErrorKey({ status: 403 }) === 'marketing_x_forbidden' && xPublishErrorKey({ status: 503 }) === 'marketing_x_not_configured')
```

<a id="ws-doc-7b3f2857-9588-4865-8dc9-7d6338fa4015"></a>
### 1.4 Row 02's site: the account status key once, in `marketing-meta.mjs`

On `68e730c93`:

- `MarketingAccounts.vue:87-91`, `MarketingXAccounts.vue:81-85`,
  `MarketingLinkedInPages.vue:85-89`: the same `function statusKey(s: string): string`,
  `'active'` -> `tenant_settings.marketing_meta_status_active`, `'expired'` ->
  `..._expired`, anything else -> `..._other`. Each is called once, in its template's
  status line (`:31`, `:27`, `:30`: `t(statusKey(r.status))`).
  `grep -c '^function statusKey(' <the 3 .vue>` -> 1 + 1 + 1.
- All three import `marketing-meta.mjs` already (`:69`, `:63`, `:67`). `marketing-meta.mjs`
  holds the section's other pure helpers (`metaLoadView`, `metaPublishErrorKey`,
  `metaInitials`), and no `src/types` file declares it
  (`grep -rln marketing csi-spl-wui/src/types` -> `mjs-shims.d.ts`, whose hits are
  other modules' names; no `declare module` for `marketing-meta.mjs`).
- The keys and their text do not change; the i18n suites read the same keys (1.5).

head2 (`sha256sum` of this patch file
`09977a6794a548b12de8431599105350fa36cf928073584dd852e6b9356b4f24`; `--numstat`: the
3 `.vue` +2 -8 each, `marketing-meta.mjs` +7 -0, `marketing-meta.test.mjs` +9 -1):

```diff
diff --git a/csi-spl-wui/src/components/MarketingAccounts.vue b/csi-spl-wui/src/components/MarketingAccounts.vue
index 8168b03..04bda5e 100644
--- a/csi-spl-wui/src/components/MarketingAccounts.vue
+++ b/csi-spl-wui/src/components/MarketingAccounts.vue
@@ -28,7 +28,7 @@
             <span class="ma-avatar" :class="`ma-avatar--${r.platform}`" aria-hidden="true">{{ metaInitials(r.name) }}</span>
             <span class="ma-who">
               <span class="ma-name">{{ r.name }}</span>
-              <small class="muted">{{ t(`tenant_settings.marketing_meta_platform_${r.platform}`) }} · <span data-test="marketing-meta-status" :data-status="r.status">{{ t(statusKey(r.status)) }}</span></small>
+              <small class="muted">{{ t(`tenant_settings.marketing_meta_platform_${r.platform}`) }} · <span data-test="marketing-meta-status" :data-status="r.status">{{ t(metaStatusKey(r.status)) }}</span></small>
             </span>
             <span class="ma-actions">
               <button v-if="r.status === 'active' && r.canPost" type="button" class="btn ghost" :aria-expanded="open === r.id" data-test="marketing-meta-publish-open" @click="open = open === r.id ? '' : r.id">{{ t('tenant_settings.marketing_meta_publish_open') }}</button>
@@ -66,7 +66,7 @@
 import MarketingPublish from '~/components/MarketingPublish.vue'
 import UiConfirm from '~/components/UiConfirm.vue'
 import { useSpoolApi } from '~/composables/useSpoolApi'
-import { metaAccountRows, metaCanDisconnect, metaInitials, metaLoadView, metaRowsWithout } from '~/utils/marketing-meta.mjs'
+import { metaAccountRows, metaCanDisconnect, metaInitials, metaLoadView, metaRowsWithout, metaStatusKey } from '~/utils/marketing-meta.mjs'
 
 type Row = { id: string, platform: string, name: string, status: string, canPost: boolean, linked: string }
 
@@ -84,12 +84,6 @@ const target = ref<Row | null>(null)
 const dialogError = ref('')
 const canDisconnect = metaCanDisconnect(api.mock)
 
-function statusKey(s: string): string {
-  if (s === 'active') return 'tenant_settings.marketing_meta_status_active'
-  if (s === 'expired') return 'tenant_settings.marketing_meta_status_expired'
-  return 'tenant_settings.marketing_meta_status_other'
-}
-
 async function load() {
   try {
     const [pages, chs] = await Promise.all([api.listMetaPages(), api.listMarketingChannels().catch(() => null)])
diff --git a/csi-spl-wui/src/components/MarketingLinkedInPages.vue b/csi-spl-wui/src/components/MarketingLinkedInPages.vue
index 15ed88d..21ab23c 100644
--- a/csi-spl-wui/src/components/MarketingLinkedInPages.vue
+++ b/csi-spl-wui/src/components/MarketingLinkedInPages.vue
@@ -27,7 +27,7 @@
             <span class="lp-who">
               <a v-if="r.url" class="lp-name" :href="r.url" target="_blank" rel="noopener noreferrer" data-test="marketing-li-page-link">{{ r.name }}</a>
               <span v-else class="lp-name">{{ r.name }}</span>
-              <small class="muted">{{ t('tenant_settings.marketing_li_page_platform') }} · <span data-test="marketing-li-page-status" :data-status="r.status">{{ t(statusKey(r.status)) }}</span></small>
+              <small class="muted">{{ t('tenant_settings.marketing_li_page_platform') }} · <span data-test="marketing-li-page-status" :data-status="r.status">{{ t(metaStatusKey(r.status)) }}</span></small>
               <small v-if="r.expiresAt && r.status === 'active'" class="muted" data-test="marketing-li-page-expires">{{ t('tenant_settings.marketing_li_page_expires', { date: r.expiresAt }) }}</small>
             </span>
             <span class="lp-actions">
@@ -64,7 +64,7 @@
 import MarketingPublish from '~/components/MarketingPublish.vue'
 import UiConfirm from '~/components/UiConfirm.vue'
 import { useSpoolApi } from '~/composables/useSpoolApi'
-import { metaInitials } from '~/utils/marketing-meta.mjs'
+import { metaInitials, metaStatusKey } from '~/utils/marketing-meta.mjs'
 import { liPageLoadView, liPageRows } from '~/utils/marketing-linkedin-page.mjs'
 
 type Row = { id: string, platform: string, name: string, url: string, status: string, expiresAt: string }
@@ -82,12 +82,6 @@ const confirmOpen = ref(false)
 const target = ref<Row | null>(null)
 const dialogError = ref('')
 
-function statusKey(s: string): string {
-  if (s === 'active') return 'tenant_settings.marketing_meta_status_active'
-  if (s === 'expired') return 'tenant_settings.marketing_meta_status_expired'
-  return 'tenant_settings.marketing_meta_status_other'
-}
-
 async function load() {
   try {
     const r = await api.listLinkedInPages()
diff --git a/csi-spl-wui/src/components/MarketingXAccounts.vue b/csi-spl-wui/src/components/MarketingXAccounts.vue
index 9c83603..36c6950 100644
--- a/csi-spl-wui/src/components/MarketingXAccounts.vue
+++ b/csi-spl-wui/src/components/MarketingXAccounts.vue
@@ -24,7 +24,7 @@
             <span class="mx-avatar" aria-hidden="true">{{ metaInitials(r.name) }}</span>
             <span class="mx-who">
               <span class="mx-name">{{ r.name }}</span>
-              <small class="muted">{{ t('tenant_settings.marketing_x_platform') }} · <span data-test="marketing-x-status" :data-status="r.status">{{ t(statusKey(r.status)) }}</span></small>
+              <small class="muted">{{ t('tenant_settings.marketing_x_platform') }} · <span data-test="marketing-x-status" :data-status="r.status">{{ t(metaStatusKey(r.status)) }}</span></small>
             </span>
             <span class="mx-actions">
               <button v-if="r.status === 'active'" type="button" class="btn ghost" :aria-expanded="open === r.id" data-test="marketing-x-publish-open" @click="open = open === r.id ? '' : r.id">{{ t('tenant_settings.marketing_meta_publish_open') }}</button>
@@ -60,7 +60,7 @@
 import MarketingPublish from '~/components/MarketingPublish.vue'
 import UiConfirm from '~/components/UiConfirm.vue'
 import { useSpoolApi } from '~/composables/useSpoolApi'
-import { metaInitials } from '~/utils/marketing-meta.mjs'
+import { metaInitials, metaStatusKey } from '~/utils/marketing-meta.mjs'
 import { xAccountRows, xLoadView } from '~/utils/marketing-x.mjs'
 
 type Row = { id: string, platform: string, name: string, status: string }
@@ -78,12 +78,6 @@ const confirmOpen = ref(false)
 const target = ref<Row | null>(null)
 const dialogError = ref('')
 
-function statusKey(s: string): string {
-  if (s === 'active') return 'tenant_settings.marketing_meta_status_active'
-  if (s === 'expired') return 'tenant_settings.marketing_meta_status_expired'
-  return 'tenant_settings.marketing_meta_status_other'
-}
-
 async function load() {
   try {
     const r = await api.listXAccounts()
diff --git a/csi-spl-wui/src/utils/marketing-meta.mjs b/csi-spl-wui/src/utils/marketing-meta.mjs
index 7db3c4f..8b1a7c3 100644
--- a/csi-spl-wui/src/utils/marketing-meta.mjs
+++ b/csi-spl-wui/src/utils/marketing-meta.mjs
@@ -112,6 +112,13 @@ export function metaLoadView(err) {
   return 'failed'
 }
 
+/** The i18n key of a connected account's or Page's status line: active, expired, or any other status (r16-02: one copy for the Meta, X and LinkedIn sections). */
+export function metaStatusKey(s) {
+  if (s === 'active') return 'tenant_settings.marketing_meta_status_active'
+  if (s === 'expired') return 'tenant_settings.marketing_meta_status_expired'
+  return 'tenant_settings.marketing_meta_status_other'
+}
+
 /** The i18n key (under tenant_settings.) for a refused Meta publish. */
 export function metaPublishErrorKey(err) {
   const status = err && typeof err === 'object' ? err.status : 0
diff --git a/csi-spl-wui/tests/unit/marketing-meta.test.mjs b/csi-spl-wui/tests/unit/marketing-meta.test.mjs
index 80e513e..c5b2767 100644
--- a/csi-spl-wui/tests/unit/marketing-meta.test.mjs
+++ b/csi-spl-wui/tests/unit/marketing-meta.test.mjs
@@ -17,7 +17,7 @@ import { dirname, join } from 'node:path'
 import { fileURLToPath } from 'node:url'
 import {
   META_LIMITS, blogPostUrl, linkedInOthers, metaAccountRows, metaCanDisconnect, metaCaption, metaCharCount, metaInitials,
-  metaLoadView, metaNeedsJpeg, metaNumber, metaPageCanPost, metaPublishErrorKey, metaRowsWithout,
+  metaLoadView, metaNeedsJpeg, metaNumber, metaPageCanPost, metaPublishErrorKey, metaRowsWithout, metaStatusKey,
 } from '../../src/utils/marketing-meta.mjs'
 import { runsInUnitSuite } from './lib/in-suite.mjs'
 
@@ -84,6 +84,14 @@ ok('the mock offers Disconnect', metaCanDisconnect(true) === true)
 ok('503 = not configured (one line, no loop)', metaLoadView({ status: 503 }) === 'not_configured')
 ok('404 = hidden (the switch says why)', metaLoadView({ status: 404 }) === 'hidden')
 ok('500 = failed', metaLoadView({ status: 500 }) === 'failed' && metaLoadView(null) === 'failed')
+ok('r16-02: the status line key', metaStatusKey('active') === 'tenant_settings.marketing_meta_status_active' &&
+  metaStatusKey('expired') === 'tenant_settings.marketing_meta_status_expired' &&
+  metaStatusKey('revoked') === 'tenant_settings.marketing_meta_status_other' && metaStatusKey('') === 'tenant_settings.marketing_meta_status_other')
+for (const vue of ['MarketingAccounts.vue', 'MarketingXAccounts.vue', 'MarketingLinkedInPages.vue']) {
+  const src = readFileSync(join(WUI, 'src/components', vue), 'utf8')
+  ok(`r16-02: ${vue} keeps no statusKey copy and reads metaStatusKey`, !/^function statusKey\(/m.test(src) &&
+    /^import \{[^}]*\bmetaStatusKey\b[^}]*\} from '~\/utils\/marketing-meta\.mjs'/m.test(src) && src.includes('t(metaStatusKey(r.status))'))
+}
 ok('422 = needs a JPEG', metaPublishErrorKey({ status: 422 }) === 'marketing_meta_needs_jpeg')
 ok('409, 403, 503 have their own lines', metaPublishErrorKey({ status: 409 }) === 'marketing_meta_conflict' &&
   metaPublishErrorKey({ status: 403 }) === 'marketing_meta_forbidden' && metaPublishErrorKey({ status: 503 }) === 'marketing_meta_not_configured')
```

<a id="ws-doc-da951be8-707d-41b3-bc8b-29151710a99c"></a>
### 1.5 Before and on the rows' heads

Base and heads 2026-11-30T12:0xZ, n=1, as the planner's user in the scratch copies,
node v20.19.2, stdin from `/dev/null`. The marketing suites are plain scripts
(`node tests/unit/<x>.test.mjs`, their `OK` / `FAIL` lines counted); the framework suites
run under `node --test` (`# pass` / `# fail`). "=" means equal to base.

| suite | base | head1 | head2 |
|---|---|---|---|
| `wui:tests/unit/marketing-x.test.mjs` | rc 0, 16 OK | rc 0, 18 OK | = |
| `wui:tests/unit/marketing-linkedin-page.test.mjs` | rc 0, 12 OK | rc 0, 13 OK | = |
| `wui:tests/unit/marketing-meta.test.mjs` | rc 0, 45 OK | = | rc 0, 49 OK |
| `util-docs`, `unused-exports`, `mjs-shims-exist`, `swallow-reasons` | rc 0 (4 / 1 / 1 / 1 pass) | = | = |
| `i18n-no-raw-text`, `i18n-parity`, `i18n-untranslated`, `i18n-more-boot`, `i18n-no-tenant-value` | rc 0 (7 / 1 / 5 / 6 / 1 pass) | = | = |

The framework rows of head1 ran before the 403 line was added to `marketing-x.test.mjs`
(a test-only line; the source files they read are the same).

The unit test column (R2): `grep -lE 'marketing-(x|meta|linkedin-page)|Marketing(Accounts|XAccounts|LinkedInPages)|xLoadView|liPageLoadView|metaLoadView|statusKey'`
over `wui:tests/unit` -> the 3 marketing suites. The e2e files that name the sites
(the same grep over `wui:tests/e2e`): `marketing-meta-accounts`, `marketing-x-accounts`,
`marketing-linkedin-page`, `marketing-draft-handover`; the row lane re-lists them with
`cd csi-spl-iac && WUI_E2E_RANGE=<sha>^..<sha> ./run -a do_check_pre_push_e2e`.

**Not run by the planner** (no `node_modules` in the box's checkouts, and the brief
forbids installs): `cleancode.test.mjs` (needs `typescript`), `i18n-split`,
`i18n-runtime-only`, `i18n-plain-messages` (need `@intlify/bundle-utils`; each is rc 1
on base here for that reason alone), `pnpm run typecheck`, the e2e files. Each row lane
runs them (section 5). Still not run in v1.0 (panel N7, c-147 ran none of them either):
the editor's brief forbids installs, and this box's checkouts still have no
`node_modules`. Each is a named gate of its row's brief (section 5), so no row lands
without it.

**Red controls** (each on a fresh copy):
- r16-01: head1's two test files on base sources: `marketing-x` rc 1, 17 OK,
  `FAIL r16-01: xLoadView is metaLoadView, one copy of the failed-read view`;
  `marketing-linkedin-page` rc 1, 12 OK, `FAIL r16-01: liPageLoadView is metaLoadView, ...`.
  On head1: rc 0 both.
- r16-02: head2's `marketing-meta.test.mjs` on base sources: rc 1,
  `SyntaxError: The requested module '../../src/utils/marketing-meta.mjs' does not provide an export named 'metaStatusKey'`.
  On head2: rc 0, 49 OK. That red is a module load error, not an assertion (panel N4),
  so v1.0 adds a second control that shows the one-copy checks RED on base itself:
  base + `metaStatusKey` added alone (head2's patch applied with
  `git apply --include=csi-spl-wui/src/utils/marketing-meta.mjs --include=csi-spl-wui/tests/unit/marketing-meta.test.mjs`,
  the 3 `.vue` left as on base) -> rc 1, 46 OK, 3 FAIL:
  `FAIL r16-02: MarketingAccounts.vue keeps no statusKey copy and reads metaStatusKey`,
  the same for `MarketingXAccounts.vue` and `MarketingLinkedInPages.vue` (c-194,
  2026-11-30T22:17Z, n=1, a `git archive 68e730c93 csi-spl-wui csi-spl-api/src/go/spool-hub-api/internal/marketing`
  copy, node v20.19.2, stdin from `/dev/null`; the same run: base rc 0, 45 OK; full
  head2 rc 0, 49 OK). The r16-02 lane shows this control too.

**Mutations** (on head1 / head2):

| id | change | result |
|---|---|---|
| `m1a` | `xLoadView` back to its own function (the base body) | `marketing-x` rc 1: `FAIL r16-01: xLoadView is metaLoadView ...` |
| `m1b` | `liPageLoadView = (err) => metaLoadView(err)` (a wrapper, not the one copy) | `marketing-linkedin-page` rc 1: `FAIL r16-01: liPageLoadView is metaLoadView ...` |
| `m1c` | `metaLoadView`: 503 returns `failed` | rc 1 in all 3 marketing suites (1 FAIL each) |
| `m1d` | `metaLoadView`: 403 no longer `hidden` | `marketing-x` rc 1: `FAIL r16-01: 403 = hidden too ...`. **Before the 403 line (and so on base) it was green in every marketing suite**: no suite asserted 403; the new check guards all three names at once |
| `m2a` | a `statusKey` copy back in `MarketingXAccounts.vue` | `marketing-meta` rc 1: `FAIL r16-02: MarketingXAccounts.vue keeps no statusKey copy ...` |
| `m2b` | `metaStatusKey`: `'expired'` no longer matched | rc 1: `FAIL r16-02: the status line key` |
| `m2c` | `MarketingLinkedInPages.vue`'s template calls `statusKey(...)` again | rc 1: `FAIL r16-02: MarketingLinkedInPages.vue keeps no statusKey copy ...` |
| `m2d` | `MarketingXAccounts.vue` imports `{ metaStatusKey, metaInitials }` (reordered) | **green** (rc 0, 49 OK), by design (r15 c-502 N2) |

**Counts on base -> head:**
- row 01: `grep -c "if (status === 503) return 'not_configured'"` over `marketing-x.mjs`,
  `marketing-linkedin-page.mjs`, `marketing-meta.mjs` -> 1 + 1 + 1 on base, 0 + 0 + 1 on
  head1.
- row 02: `grep -c '^function statusKey('` over the 3 `.vue` -> 1 + 1 + 1 on base,
  0 + 0 + 0 on head2; `grep -c '^export function metaStatusKey(' marketing-meta.mjs`
  -> 0 -> 1.

<a id="ws-doc-37bb66d3-bdf2-457f-8b29-bc9f6962f716"></a>
## 2. The 2 rows

| # | practice | why | sites file:line (max 5) | n | test or red control (R2) | box | vendor | kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 `refactor(r16-01-wui-marketing-load-view-once)` | one fact, one copy (developer guide 2.2.4) | `xLoadView` (`marketing-x.mjs:85-91`) and `liPageLoadView` (`marketing-linkedin-page.mjs:45-51`) are byte for byte `metaLoadView` of `marketing-meta.mjs:107-113`, a module both already import (`:8`) (1.3) | `wui:src/utils/marketing-x.mjs:8,85-91`<br>`wui:src/utils/marketing-linkedin-page.mjs:8,45-51`<br>`wui:tests/unit/marketing-x.test.mjs:17,82`<br>`wui:tests/unit/marketing-linkedin-page.test.mjs:16,50` | copies of the failed-read body 3 -> 1 (`grep -c "if (status === 503) return 'not_configured'"` over the 3 modules 1+1+1 -> 0+0+1) | 1.3's shape (head1 diff). **Red control:** head1's two tests on base: rc 1 each (the identity check), then GREEN on head1 (rc 0; 18 and 13 OK). Mutations `m1a`-`m1d` (1.5); outputs in the body. **Behaviour:** none changes (1.3). Tests: **`wui:tests/unit/marketing-x.test.mjs`**, **`wui:tests/unit/marketing-linkedin-page.test.mjs`**, `marketing-meta.test.mjs`, `util-docs`, `unused-exports`, `mjs-shims-exist`, `cleancode.test.mjs`, `pnpm run typecheck`, the e2e files `do_check_pre_push_e2e` selects for the row's sha, `cd csi-spl-iac && ./run -a do_check_pre_push`. | either | claude (re-checked at placement, section 4) | simple_coding | 1 |
| 02 `refactor(r16-02-wui-marketing-status-key-once)` | one fact, one copy (developer guide 2.2.4) | `MarketingAccounts.vue:87-91`, `MarketingXAccounts.vue:81-85` and `MarketingLinkedInPages.vue:85-89` carry the same `statusKey`; all three already import `marketing-meta.mjs`, which holds the section's other pure helpers (1.4) | `wui:src/utils/marketing-meta.mjs:114`<br>`wui:src/components/MarketingAccounts.vue:31,69,87-92`<br>`wui:src/components/MarketingXAccounts.vue:27,63,81-86`<br>`wui:src/components/MarketingLinkedInPages.vue:30,67,85-90`<br>`wui:tests/unit/marketing-meta.test.mjs:20,87` | copies of the status key 3 -> 1 (`grep -c '^function statusKey(' <the 3 .vue>` 1+1+1 -> 0+0+0; `grep -c '^export function metaStatusKey(' marketing-meta.mjs` 0 -> 1) | 1.4's shape (head2 diff). **Red control:** head2's `marketing-meta.test.mjs` on base: rc 1 (the missing export), then GREEN on head2 (rc 0, 49 OK). Mutations `m2a`-`m2c` RED, `m2d` green (1.5); outputs in the body. **Behaviour:** none changes (1.4). Tests: **`wui:tests/unit/marketing-meta.test.mjs`**, `marketing-x`, `marketing-linkedin-page`, the i18n suites of 1.5 plus `i18n-split`, `i18n-runtime-only`, `i18n-plain-messages`, `util-docs`, `unused-exports`, `cleancode.test.mjs`, `pnpm run typecheck`, the e2e files `do_check_pre_push_e2e` selects for the row's sha, `cd csi-spl-iac && ./run -a do_check_pre_push`. | either | claude (re-checked at placement, section 4) | simple_coding | 1 |

`wui:` = `csi-spl-wui/`.

**Re-measure first:** each row lane re-runs its site reads (1.3 / 1.4) on the
`origin/master` it starts from and says in its result if the sites or counts moved.

**Subject** (R6 reads it): `refactor(r16-NN-<slug>, SPL-<row issue>): ...`; review
branch `review/r16-NN` (R7, 2.7.4; the line box-free in a commit body).

**Docs:** both rows fold internal helper copies with zero change to any output, exit
code, env var, path or page a caller sees ->
`Docs: none (internal helper consolidation; no behaviour changes)`. The developer guide
2.2.4 names the rule, not its instances.

<a id="ws-doc-49a199c5-780a-4508-8fef-f31c01a8eda1"></a>
### 2.1 Batches (R1, R16)

- **Batch 1: rows 01 and 02**, at once: disjoint file sets (row 01: the X and LinkedIn
  utils and their 2 unit tests; row 02: `marketing-meta.mjs`, the 3 components and
  `marketing-meta.test.mjs`). Row 01 imports `metaLoadView` from `marketing-meta.mjs`
  but does not edit it; row 02 edits that file after `metaLoadView` and leaves the
  function as it is, so either order rebases cleanly (`git apply --check` of head2 on
  head1: rc 0).
- Neither row edits `marketing-handover.mjs`, `marketing-drafts.mjs`,
  `marketing-share-links.mjs`, `MarketingPublish.vue`, `spool-client*.mjs`, a locale
  file, `src/types/`, `csi-spl-api/`, `csi-spl-cnf/`, terraform, `csi-spl-orc/` or
  `csi-spl-iac/`.

<a id="ws-doc-6f949c2e-35c1-41c1-8b4e-d7d3c9cd138d"></a>
### 2.2 Off every live lane, every queued row and every unlanded row (R3)

Paths checked: the 9 edited files (row 01: 4, row 02: 5).

- **Lane map, every machine:** `lane-map.sh --check <the 9 paths> --agent c-006`, n=1,
  at 2026-11-30T11:58:27Z: **exit 4**, 0 owned, "6 live lane(s) record no files", all
  on the other box: 5 `-rotate` seats (`c-717`, `c-724`, `c-725`, `c-752`, `c-936`) and
  `c-574` (`c003-spl5029-s158-e1-dev-e2e-create-answered`). The brief of `c-574` on this
  box, grep
  `marketing-(x|meta|linkedin-page)|Marketing(Accounts|XAccounts|LinkedInPages)|LoadView|statusKey`
  -> 0. The rotate seats are dispatcher seats with no row files.
- **Perf round 23** (owner answer C: it runs beside this round): its planner brief
  (`c002-perf-round-23-planner.md`, 2026-11-30T13:28:57 box time), the same grep -> 0;
  no `p23` commit since W and no `review/*perf-round-23*` head on origin at 12:05:22Z,
  so p23 has no rows yet. **The holder re-runs R3 against p23's signed plan at
  placement**; a p23 row on a marketing file waits for the r16 row (R1 across both
  rounds, rulebook 4.2).
- **Live lanes on this box:** the 197 worktrees of `git worktree list` other than this
  one: `git diff --name-only $(merge-base) HEAD` plus `git status --porcelain`, grepped
  for the 9 row files, at 11:59:54Z -> 1 hit: `/opt/csi/csi-spl-wt/c-560-red`
  (`MarketingLinkedInPages.vue`, `marketing-linkedin-page.mjs`,
  `marketing-linkedin-page.test.mjs`), the leftover worktree of c-560
  (`registry.retired.tsv`: retired 2026-11-29T11:51:27Z), HEAD `e42545358`
  (2026-11-11, SPL-5258), whose twin landed as `05f7fbec0` (same subject on
  `origin/master`). Not a live lane.
- **Spawn queue** (`do_spl_spawn_queue`, 2026-11-30T11:58:37Z, 80 queued, 80 slugs,
  80 briefs on this box): each brief grepped as above -> **0** hits.
- **Remote branches committed in the last 48 h** (168, at 11:59:39Z):
  `git diff --name-only $(git merge-base origin/master <b>) <b>` grepped for the row
  files -> **0**.
- **Commits in the last 7 days** on the 9 row files
  (`git log origin/master --since='7 days ago' -- <files>`) -> **0**; the newest
  touching the 6 source files is `d1ee90a4e` (2026-11-13, SPL-5258).
- **The panel's re-read (c-147, panel N5, the seat's read as it
  reported it):** `lane-map.sh --check` on the 9 row files at
  2026-11-30T19:17:21Z -> free, exit 0 (this plan's 11:58Z read was exit 4). Perf round 23
  then had a plan: `review/c002-perf-round-23-planner` `a685f135`, touching only
  `spl-spawn-share.func.sh`, `run-all-tests.sh` and `spl-spawn-share.tst.sh`: 0
  marketing hits, disjoint.
- **v1.0 re-check, R1 / R3 (c-194, `origin/master` `c977cd234`, n=1 each):**
  - `lane-map.sh --check <the 9 row files> --agent c-194` at 2026-11-30T22:17:25Z ->
    `free`, exit 0.
  - `./run -a do_spl_lane_map` at 22:17:34Z: 23 live rows shown (17 older hidden), every
    box; none names a marketing file
    (`grep -E 'marketing|Marketing|LoadView|statusKey'` -> 0). The r16 seats (this
    editor, the panel seat c-147) and the p23 seats (editor c-192, panel c-104) are doc
    seats.
  - Perf round 23's rows (R1 across both rounds, rulebook 4.2): `review/c002-perf-round-23-planner`
    is still `a685f1357` at 22:17:45Z (`git ls-remote`); its diff past its merge base
    adds only `perf-round-23-plan.md` and `perf-round-23/editor.md`, and the source paths
    its plan names are `csi-spl-orc/src/bash/run/spl-spawn-share.func.sh`,
    `csi-spl-orc/src/bash/tests/spl-spawn-share.tst.sh` and
    `csi-spl-orc/src/bash/tests/run-all-tests.sh`: 0 shared with the 9 r16 files.
  - `./run -a do_spl_spawn_queue` at 22:17:56Z: 81 queued, 79 distinct placement slugs,
    79 briefs on this box; each brief grepped as above -> **0** hits.
  - `git ls-remote` for `review/r16-*`, `wip/*r16*`, `*-r16-*` -> nothing; only this
    plan's branch and the seat's `review/c002-refactor-round-16-claude-seat` match
    `*refactor-round-16*`.
  - The holder still re-runs R3 at placement, against p23's signed plan.

<a id="ws-doc-ef575d1c-08e2-4d5e-a10e-c8a70cb4a48d"></a>
## 3. Per row: what the lane does

- **r16-01:** applies 1.3's head1 diff on its `origin/master`: in
  `wui:src/utils/marketing-x.mjs` and `wui:src/utils/marketing-linkedin-page.mjs`, adds
  `metaLoadView` to the `marketing-meta.mjs` import (`:8`) and replaces the function
  (`:85-91` / `:45-51`) with `export const <name> = metaLoadView` under a one-line
  `/** */`; adds the `metaLoadView` import and the identity check after the
  503 / 404 line of each unit test, and the 403 check in `marketing-x.test.mjs`.
- **r16-02:** applies 1.4's head2 diff: adds `metaStatusKey` with a `/** */` doc after
  `metaLoadView` in `wui:src/utils/marketing-meta.mjs`, adds it to the
  `marketing-meta.mjs` import of the 3 components, renames their template call
  `t(statusKey(r.status))` -> `t(metaStatusKey(r.status))` and deletes their 3 copies,
  and adds the name to the import list and the `r16-02` checks after the
  `metaLoadView` lines of `wui:tests/unit/marketing-meta.test.mjs`.

<a id="ws-doc-3886ae81-a599-43b3-8e97-6a4ccba7e173"></a>
## 4. Reviewers (R7)

- Editors: **c-006** (v0.1), **c-194** (v1.0), both claude. The panel seat signs the
  plan sha (rulebook 3.2, section 9).
- **Row vendor, re-checked at placement** (r15 retro 6.2):
  `LANE_MIX_KIND=simple_coding ./run -a do_spl_lane_mix` at 2026-11-30T12:05:32Z ->
  `pick=agy` (claude, the main, at 88% of the recent spawns, over its weight). agy is
  out of weekly quota until about 2026-12-03 per the brief, so the plan names
  **claude** (R14); grok (r15's actual row vendor) is as good. The holder decides at
  placement.
- **Row reviewers (code R7), cross-vendor (2.7.2):** the R7 seat's vendor differs from
  the row author's: a claude row gets **grok** (back for the R7 of claude authors since
  2026-11-28, c-001 `f93d4934`, as r15 section 4 says; not re-read by this editor) or
  agy once it has quota; a grok row gets **claude**. The holder re-checks at placement.
  `LANE_MIX_KIND=code_review` at 12:05:32Z -> `pick=agy` (not usable on quota, as
  above). Only if no cross-vendor seat can sit: the claude waiver seat (waiver
  `1a7c70da`), and the review-go cron holds a same-vendor PASS, so the holder sends the
  GO by hand (r14 retro 4.1). Never mistral.
- A row with no reviewer for 15 minutes reports a blocker (2.7.3).

<a id="ws-doc-3b805b63-4011-425d-8d6b-f9e3cecdda65"></a>
## 5. Proposed row briefs

Each brief carries its plan row verbatim (R4), `Spec: csi-spl-doc/specs/011-spool-project-refactor`,
`Epic: SPL-2402`, a `Topic:` of its own row discussion if the holder opens one (rulebook
4.3), the sites of 1.3 / 1.4, its R7 seat, "re-measure first", and the plan's
`Window: W=2026-11-29T13:51:11+02:00` for its R4 slug check.

| row | placement slug | subject | review branch | batch |
|---|---|---|---|---|
| r16-01 | `c002-r16-01-wui-marketing-load-view-once` | `refactor(r16-01-wui-marketing-load-view-once, SPL-<row issue>): ...` | `review/r16-01` | 1 |
| r16-02 | `c002-r16-02-wui-marketing-status-key-once` | `refactor(r16-02-wui-marketing-status-key-once, SPL-<row issue>): ...` | `review/r16-02` | 1 |

Before placing either: R4's slug check reads since W, for both rows at once:
`git log origin/master --since="2026-11-29T13:51:11+02:00" --oneline -E --grep='\(r16-' | wc -l`
must print 0 (it printed 0 at 2026-11-30T11:56Z, `origin/master` `68e730c93`), and
`git ls-remote origin 'refs/heads/review/r16-*' 'refs/heads/wip/*r16*' 'refs/heads/*-r16-*'`
must print nothing (it printed nothing then).

**r16-01 brief, Files: ONLY**
`csi-spl-wui/src/utils/marketing-x.mjs`, `csi-spl-wui/src/utils/marketing-linkedin-page.mjs`,
`csi-spl-wui/tests/unit/marketing-x.test.mjs` and
`csi-spl-wui/tests/unit/marketing-linkedin-page.test.mjs` (1.3's head1 diff). NOT
`marketing-meta.mjs` (row 02 edits it), NOT `MarketingXAccounts.vue` /
`MarketingLinkedInPages.vue` (their imports stay), NOT `xPublishErrorKey` /
`liPagePublishErrorKey` (different keys), NOT any other file. Do: plan section 2 row 01
verbatim, 1.3's shape; red control (head1's tests on their parent: rc 1 each, the
identity check) RED then GREEN in the body; the mutations `m1a`-`m1d` of 1.5 shown RED
in the body, and say whether `m1d` is green on the parent's tests (expected: yes, no
suite asserted 403 before this row). Gates: `pnpm run typecheck` (the alias must keep
the callers' types: say so), the row's unit tests (1.5), `cleancode.test.mjs`,
`BASE_URL=<generated mock bundle> pnpm run test:e2e` on the e2e files
`do_check_pre_push_e2e` selects for the row's sha, `cd csi-spl-iac && ./run -a do_check_pre_push`.
State the generate build's initial gzip KB before and after if you build it (expected:
unchanged; both modules are lazy and already import `marketing-meta.mjs`).
`Docs: none (internal helper consolidation; no behaviour changes)`. Kind
`simple_coding`, vendor claude (re-checked at placement); R7 a cross-vendor seat
(section 4); never mistral.

**r16-02 brief, Files: ONLY**
`csi-spl-wui/src/utils/marketing-meta.mjs`, `csi-spl-wui/src/components/MarketingAccounts.vue`,
`csi-spl-wui/src/components/MarketingXAccounts.vue`,
`csi-spl-wui/src/components/MarketingLinkedInPages.vue` and
`csi-spl-wui/tests/unit/marketing-meta.test.mjs` (1.4's head2 diff). NOT
`metaLoadView` (row 01 reads it as it is), NOT the components' `ask` / `disconnect` /
`load` (component state, section 7), NOT a locale file, NOT `src/types/`, NOT any other
file. Do: plan section 2 row 02 verbatim, 1.4's shape; red control (head2's test on its
parent: rc 1) RED then GREEN in the body, plus 1.5's second control (the parent with
`metaStatusKey` added alone: the 3 one-copy checks FAIL); the mutations `m2a`-`m2c` of 1.5 shown RED in
the body, `m2d` green. The import check reads a one-line import (r15 c-502 N2): keep the
3 imports on one line. Gates: `pnpm run typecheck`, the row's unit tests (1.5),
`i18n-split`, `i18n-runtime-only`, `i18n-plain-messages` (the keys move from 3 `.vue`
to one `.mjs`: say whether their counts change), `cleancode.test.mjs`,
`BASE_URL=<generated mock bundle> pnpm run test:e2e` on the e2e files
`do_check_pre_push_e2e` selects for the row's sha, `cd csi-spl-iac && ./run -a do_check_pre_push`.
The same build note as r16-01. `Docs: none (internal helper consolidation; no behaviour
changes)`. Kind `simple_coding`, vendor claude (re-checked at placement); R7 a
cross-vendor seat (section 4); never mistral.

<a id="ws-doc-fe1c161f-4af5-4457-9a0e-508909bfd35c"></a>
## 6. Counts

| metric | n |
|---|---|
| rows | 2 (both `refactor`, both `simple_coding`, both web UI) |
| vendor | claude 2 (re-checked at placement) |
| batches | batch 1: rows 01 and 02 |
| copies of the failed-read view body (row 01) | 3 on `68e730c93` -> 1 (`metaLoadView`; `xLoadView` and `liPageLoadView` become its aliases) |
| copies of the account status key (row 02) | 3 on `68e730c93` -> 1 (`metaStatusKey`) |
| lines (`git diff --numstat` of each head) | row 01: +11 -16 over 4 files; row 02: +22 -25 over 5 files (1.3, 1.4) |
| unit checks added | row 01: 3 (2 identity, 1 for 403); row 02: 4 (1 mapping, 3 one-copy) |
| perf floor on `68e730c93` | `perf 24 refactor 115 perf-share 17.3% under-20`; run under the owner's answer C (msg 01491409) |
| measured on | `68e730c93`; n=1 per command unless stated |

<a id="ws-doc-38eba385-93ce-409e-9248-7e933150a853"></a>
## 7. Left out, measured

| what | why | measured by |
|---|---|---|
| `orc:src/bash/run/spl-peer-restart.func.sh` (`spl_peer_pids`) and `orc:src/bash/run/spl-rotate-lib.func.sh` (`spl_rotate_pids`) | the same `/proc` scan with a different matcher; deferred a fifth time (R3): queued ask `aa377e76` (4/80) names `spl-rotate-lib.func.sh` | `do_spl_spawn_queue` 11:58:37Z (n=1) |
| `headersOf` / `rootOf` / `refusal` of `wui:src/utils/realm-hours-api.mjs:32-47` = `hours-team-api.mjs:11-26` (and `refusal` again in `notes-data.mjs:43`, `stores/notes.ts`) | 16 lines, 3 functions, but no module the two share holds them (each imports only `fetch-timeouts.mjs`, a constants module): one copy adds an import edge between the calendar hours panel's module and the module of its lazy Team / Download chunks (header: "Loaded only by the panel's lazy Team / Download chunks"), so the chunk split is measured first. The first candidate of the next refactor round (rulebook 5.1), or a perf-round row with its bundle numbers | WUI body scan; `grep '^import'` of the 4 files; the 3 importers of the two modules |
| `ageLabel` (`pages/monitoring/topics/index.vue:227` = `pages/monitoring/lanes/index.vue:330`) | 5 lines calling the page's `t`: one copy is a key function in `monitoring-lanes.mjs` (both pages import it), but that file is spec 153's (the Lanes tab, lane prio) and was edited by r15-01 (and by c-453's SPL-6750 branch, r15 2.2): re-measure next round | WUI body scan; r15 2.2 |
| `ago`, `onVisibility` of the same two pages | they read page state (`view`, `now`, `poll`) | WUI body scan |
| `ask` (`MarketingAccounts.vue:125` = `MarketingXAccounts.vue:119` = `MarketingLinkedInPages.vue:123`), `disconnect` (2 of them, r15 section 7) | component state (refs, the api): a composable, not a pure helper | WUI body scan |
| `openBlank` (`MessageRuns.vue`, `MarkdownBlock.vue`, `LinkPreviews.vue`), `closeTopicPanel` (4 pages), `onKey`, `onMouseUp`, `place`, `toggle`, `retry`, `touch`, `closeMinted`, `refreshOwners`, `typed`, `addReminder` | each reads its component's refs or DOM: a composable each, and most are 4-5 lines | WUI body scan |
| `invokedDirectly` (`node/test/run-live-proofs.mjs:48` = `run-e2e-tests.mjs:60`), `listOut` (`node/docs/sync-public-docs.mjs:80` = `node/blog/sync-blog.mjs:445`) | build and test scripts, not the app; standalone entry points that share no module | WUI body scan |
| `i18n-lang-review-exempt.json:2` `_doc` still says `Lang-review: a-NNN` (candidates file line 115) | still so on `68e730c93`; a one-line doc fix in a gate's data file, not a refactor: a bug or docs item for the holder | `grep -n Lang-review csi-spl-wui/i18n/i18n-lang-review-exempt.json` |
| r15 section 7's other items (`_sec_<tool>_need`, `mockStore`, `mockErr`, `dec`, the calendar pair's `save` / `remove` / `addIssue` / `changed`, `load`, `act`, the `spl-issue-*` apply loops, the error constructors, `browserStore`, `issueQuery`, `_read_json`, Go, the bash families) | unchanged on `68e730c93`, with r15's reasons | r15 plan section 7; scan 1.2 (e) (n=1) |
| r15 retro 6.1, 6.3, 6.5; c-502 N1 / N3, c-514 N1 / N2 | a holder rule, a test-round item, a note for the spec 153 Q4 lane, reads | the retro; the two R7 messages |

<a id="ws-doc-d479efad-a580-45ab-a16d-aadf7db51ecc"></a>
## 8. Changes

- v0.1 (c-006): the rows and every read on `68e730c93`; both heads built in scratch
  copies; the suites of 1.5 run on base and each head; both red controls and the
  mutations as 1.5 says. Pushed to `review/c002-refactor-round-16-planner`.
- v1.0 (c-194, 2026-11-30T22:2xZ): the panel's c-147 PASS on `c4b6d2bdb` with no W
  (msg aa6124f8 on task `dispatch-refactor-r16`; seat file on
  `review/c002-refactor-round-16-claude-seat` `9da1be237`) folded, text only, no row
  changed:
  - N1: the seat dir is the dated `refactor-round-16-20261130/` (rulebook 5.3, as r14 and
    r15); the v0.1 verdict sits at `refactor-round-16/seat-claude.md` on the seat branch
    because the seat's brief named that path. The v1.0 signature goes to the dated path
    (section 9); nothing lands under the undated `refactor-round-16/`.
  - N2: 1.3 cites the callers' call lines `:94` / `:98` beside the import lines `:64` /
    `:68`.
  - N3: the header states the branch base `8a0bb2a4c` (orc-only) and the 0 row files
    moved `68e730c93..origin/master`, re-read on `c977cd234`.
  - N4: folded: 1.5 adds the control "base + `metaStatusKey` alone" (rc 1, 3 FAIL: the
    one-copy checks RED on base); the r16-02 brief asks for it.
  - N5: 2.2 records the panel's 19:17:21Z lane-map read and p23's plan as the panel's,
    then this editor's own R1 / R3 re-check with its times.
  - N6: 1.1 adds the rulebook 5.3 form (with `-E`) and its same result `5c73a6c68`.
  - N7: not folded as a run: typecheck, cleancode, the 3 i18n suites and the e2e files are
    still not run at plan level (no `node_modules`, installs forbidden); 1.5 says so and
    each stays a named gate of its row brief.
  The patch files of 1.3 / 1.4 are unchanged (sha256 re-checked). Pushed to
  `review/c002-refactor-round-16-planner`.

- Close (c-194, claude, 2026-12-01T01:4xZ, on `origin/master` `3a3d610bb`, n=1): R6 since
  W -> the plan's commits and the 2 rows, `r16-01` `e494373e6` (SPL-6911, author c-207,
  R7 c-949, 00:04:43Z) and `r16-02` `a1105c6b9` (SPL-6914, author c-951, R7 c-986,
  01:03:43Z); all four seats claude, under waiver `1a7c70da` (c-001 rulings 80fe347e and
  6136f223: grok held at 100% on both boxes, agy out). R5: is-ancestor of `origin/master`
  rc 0 for both; `do_check_deploy_lag SHA=a1105c6b9` dev and prd: WUI serves `a1105c6b`,
  rc 0, and `e494373e6` is its ancestor (rc 0). CI: wf 10, 16, 30, 50, 61 and 63 success
  on `e494373e6`; on `a1105c6b9` the same except wf 10 cancelled (superseded), then wf
  10 success on `3a3d610bb`, which holds it. C7: the reviewed sha's diff to the landed
  sha over each row's files is empty, patch-ids equal (`db45568fdfdc`, `6b94fb1d8fdd`).
  Review lines: `REVIEW_LINE_SYNTAX=1 do_spl_review_line_check` rc 0 here for both;
  both logs are on the other box, where the holder read the full checks before its GOs (87e79fe5,
  e0deaec9). Detail: the retro.

<a id="ws-doc-2686d7ab-d544-4fc4-a4ca-2e42ba154599"></a>
## 9. Consensus

The panel signs the plan sha (rulebook 3.2). A claude plan's cross-vendor seat is
**grok**; while grok is held on quota, the claude waiver seat under waiver `1a7c70da`
(c-001 ruling on 21e079a5), and then this table says "same-vendor panel, waiver
1a7c70da". The holder placed the seat; this table is filled from its verdict.
Same-vendor panel, waiver 1a7c70da: grok weekly 100% on this box, agy out of quota,
mistral sits on no review (seat brief and verdict).

| seat | vendor | role | plan sha | verdict | review line / note |
|---|---|---|---|---|---|
| `c-006` | claude | editor | v0.1 `c4b6d2bdb` | author | section 8 |
| `c-194` | claude | editor | v1.0 | author | section 8 |
| claude panel seat (`c002-refactor-round-16-claude-waiver-panel-seat`, live as c-147) | claude | panel | v1.0 (pending) (v0.1 `c4b6d2bdb`) | PASS on v0.1, no W (msg aa6124f8, N1-N7 folded in v1.0); v1.0 pending | seat file `refactor-round-16-20261130/seat-claude.md` (the dated seat dir, N1); same-vendor panel, waiver 1a7c70da |
| row R7 `r16-01` | claude (c-949) | R7, author c-207 (claude) | `5a428e915` -> landed `e494373e6` | PASS | same-vendor, waiver 1a7c70da (c-001 ruling 80fe347e); line syntax rc 0 on sat, log on the other box |
| row R7 `r16-02` | claude (c-986) | R7, author c-951 (claude) | `078a31d42` -> landed `a1105c6b9` | PASS | same-vendor, waiver 1a7c70da (c-001 ruling 6136f223); line syntax rc 0 on sat, log on the other box (holder: rc 0, 17 of 17 there) |

Close note (c-194): the panel row above reads "v1.0 pending" as v1.0 wrote it. The seat
signed v1.0 `ec8fb086d` afterwards (c-147 msg 5b2bdbfa, 22:25:46Z, `review: c-147@sat
claude PASS ec8fb086d...`), and its seat file on master records it
(`refactor-round-16-20261130/seat-claude.md`, "Plan sha read: `ec8fb086d...`").

No row lane starts before the panel signs the plan sha and its review line passes
`do_spl_review_line_check` (rc 0), confirmed by the dispatch lease holder. The signed
plan lands on master before its rows are placed (r15 retro 6.1).
