# Perf round 21 (p21) - first-load bytes - plan (2 rows, v0.2)

> Generated from qto doc `84ed4a9a-94f7-49b6-84bf-8b47712f40d8`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Epic: SPL-2402  
Spec: csi-spl-doc/specs/027-spool-performance  
Class: refactor  
Kind: specs_and_docs  
Issue: SPL-6813  
Topic: a345b231-0ef2-436a-a568-5389460dd3e8  

A perf round under section 4 of [rounds-rulebook.md](rounds-rulebook.md). The
plan points to the rules and does not copy them:

- Sections 1 to 3: at most 10 rows; per row, aim for 1 push, up to 3, never
  more than 5; R1-R16.
- Sections 4.1 to 4.5: every row is measured first and lands with a counting or
  timing test and its red control. A candidate with no measured gain is
  dropped.
- Section 5.1: aim at 2 rows, at most 3. **This round has 2.**

Why this round now: on `e55f43e7e` the rulebook 4.4 count printed `perf 28
refactor 120 perf-share 18.9% under-20`, so under the owner's floor (HUM-10
msg 98dedfc4) this perf round takes the place of refactor round 16. Rounds
need no owner go (msg 3d22fcea; rulebook 1.4, 4.2). No mistral row, panel or
review seat (developer guide 5.1; rulebook 2.7.2).

**Status: closed 2026-11-30**: both rows landed and served, p21-02 `59c6b8009`, p21-01 `871194f1a`; retro [perf-round-21-retro.md](perf-round-21-retro.md). v0.2 was signed by the panel (v0.1 `ea91beb28`: grok FAIL, section 8). Editor: c-222 (claude). Kind
`specs_and_docs` has agy as its main vendor; agy's quota was out until about
2026-12-03, so this seat is the claude backup.

**Slug (5.3)**, read at 12:20Z on `17b281967`. `Window:
W=2026-11-24T21:21:34+02:00` (the newest `docs(p20-plan` commit,
`92caf63c2`). `git log origin/master --since="$W" --oneline -E --grep='\(p21-'
| wc -l` -> `0`; `git ls-remote origin 'refs/heads/review/p21-*'
'refs/heads/wip/*p21*' 'refs/heads/*-p21-*' 'refs/heads/*perf-round-21*'` ->
nothing; no `perf-round-21*` file under `csi-spl-doc/doc/md/` before this one.

**One tree.** `origin/master` `17b281967`, whose `csi-spl-wui/` equals
`e55f43e7e`'s (`git diff --stat e55f43e7e 17b281967 -- csi-spl-wui` ->
empty). CI bundled `e55f43e7e` (wf 10 run `46260298072`, artifact
`wui-mock-bundle`) and dev serves it (`build 4.9.2 sha e55f43e7`). Raw
commands and outputs: [perf-round-21/editor.md](perf-round-21/editor.md).

<a id="p21-how-to-read"></a>

<a id="ws-doc-5116d459-e5e8-4733-8ff2-1ce28638c731"></a>
## 1. How to read this

- A row is one logical change made by one lane, subject
  `perf(p21-<NN>-<slug>, SPL-<n>): ...`, review branch `review/p21-<NN>`
  (rulebook 4.5).
- **Baseline** = the command, the number and `n`, on the tree above.
  "editor N" = section N of [perf-round-21/editor.md](perf-round-21/editor.md).
- **Expected** = what the editor's numbers allow. Both rows' gains are
  "computed, not measured": a script cut the mapped bytes out of a built
  entry chunk (editor 3). It adds no lazy stub, so the real cut is a little
  smaller. The lane measures both arms with a real generate and drops the row
  if the gain is not there (4.1). The cut numbers are Python `gzip` level 9
  of the box build's entry (`BVBDG2y9.js`, 286,410 B raw, control 97,796 B);
  CI's entry `CtTrtbun.js` reads 97,705 B with `gzip -9c`. Only the
  differences are used. `perf-budget.py` reads KiB (bytes / 1024) of node's
  level-6 gzip, so a difference of N B is quoted as about N / 1024 KB.
- **Test + red control (C2)**: the counting test the row lands with, and the
  plant that turns it RED before the fix turns it GREEN. Both outputs go in
  the commit body.
- **Bytes, every row**: `perf-budget.py bundle` on a `pnpm run generate` with
  wf 10's generate env, parent and head on the same box, n=2 each side, in
  the commit body, as SPL-6342 did (`c68cca820`). The box has node 20.20.2
  and CI node 22; a box generate of `e55f43e7e` read 154.3, the same as CI's
  artifact (editor 3). After the land, the lane quotes CI's reading of its
  sha: `perf-budget.py bundle` on that run's `wui-mock-bundle` (kept 1 day).
- Paths: `wui/` = `csi-spl-wui/`.

<a id="p21-inputs"></a>

<a id="ws-doc-47248dd0-b958-45fc-b20d-c6c8dd84a791"></a>
## 2. Where the rows come from

| input | finding | here |
|---|---|---|
| brief: the WUI initial JS budget | `ci_initial_gzip_kb` **154.3** of 155.0 on CI's bundle of `e55f43e7e` (n=1); the basis was 151.9 on 2026-11-24 (SPL-6342): +2.4 KB in 5 days, 0.7 KB left. SPL-6342's commit records that a new route record alone took 0.1 KB and that every new-page lane was refused at the ceiling | **rows 01, 02** |
| new, editor 3: what the entry chunk holds | `spool-client.mjs` is 6.7 KB gzip of it; its eager half gained `sendMessage`'s multicast field, `topicSelect` and `multicastCheck` since 11-24. `errorJournal.mjs` re-exports `error-journal-format.mjs`'s display functions, which only the lazy `DebugPanel.vue` calls | **row 01**, **row 02** |
| p20's unserved rows 01 and 04 | re-measured with A/B arms on CI's bundle: no gain | section 6 |
| p20 section 6, "a smaller default-layout closure" | the layout chunk is 38.4 KB gzip now (p20: 53.9); its closed-at-paint parts are about 0.7 KB (toasts, merge dialog) plus a `UserMenu` panel split (at most 2.5 KB); `ci_home_gzip_kb` has 8.4 KB of headroom | section 6 |
| hub calls the web UI waits on | dev, phone, cold, slow 4G, n=5: 7 hub reads before the rail, none a duplicate; `view/channels` once (p20 saw it twice) | section 6 |
| new, editor 5: the click-path layout reads | three A/Bs: each step's forced layout moves to the next reader when one goes | section 6 |
| spec 027 `tasks.md` | its open items are owner decisions D1 to D6 (T050, T070, T080 to T110); none is a lane's row | - |
| `lesson-speed-up-measure-first.md` | measure, count, guard with a counting test | applied: editor 3 to 5 |

<a id="p21-rows"></a>

<a id="ws-doc-a406f87b-d269-4a36-bded-aaf5da1a514a"></a>
## 3. The rows

In priority order: gain per cost, highest first.

| # | id | practice | baseline (command, number, n) | expected | sites (file:line) | test + red control (C2) | box | vendor / kind | batch |
|---|---|---|---|---|---|---|---|---|---|
| 01 | `perf(p21-01-wui-entry-spool-client-send-select-lazy)` | the spool client's `sendMessage`, `topicSelect` and `multicastCheck` move to its lazy half, as P3-30 did for the other writers: they join `LAZY_METHODS` and `lazySpoolMethods` (each takes the client's `ctx` first; `conn` is in it), and `spool-client.mjs` keeps a stub per name. `canTopicSelect`, `canMulticastCheck`, `setSender` and `setRequester` stay eager: components read the two `can*` synchronously, and the live socket sets the two transports when it starts | editor 2, `perf-budget.py bundle` on CI's bundle of `e55f43e7e`: `ci_initial_gzip_kb` **154.3** (n=1), entry chunk 97,705 B gzip; editor 3: `spool-client.mjs` is 18,012 B raw / 6,673 B gzip of the entry | computed, not measured: about **-0.56 KB** gzip off `ci_initial_gzip_kb` (the three bodies cut from the box build's entry: 97,796 -> 97,221 B, -575 B; section 1); the stubs add a little back. Cost: the first post or select of a fresh tab waits once for the lazy chunk, as every P3-30 writer does; the lane measures that wait | `wui/src/utils/spool-client.mjs:22` (`LAZY_METHODS`), `:944-999` (`sendMethods`), `:1015-1022` (`topicSelect`), `:1027-1035` (`multicastCheck`); `wui/src/utils/spool-client-lazy.mjs` (`lazySpoolMethods`); its test; 3 files | **`tests/unit/initial-js-trims.test.mjs`** (a new case): `sendMessage`, `topicSelect` and `multicastCheck` are in `LAZY_METHODS` and `lazySpoolMethods`, their bodies are not in `spool-client.mjs`, and the eager client's own methods equal a pinned list, so a new eager method fails until it is listed or made lazy. Red: today's file -> the 3 names are eager, the case fails. Gate: `perf-budget.py bundle`, parent vs head (n=2 each). Also run: `spool-client.test.mjs`, `topic-select.test.mjs`, every unit test that calls `sendMessage` (`grep -rl sendMessage tests/unit`), and the e2e files the pre-push map selects (`WUI_E2E_RANGE`) | either fleet box | claude / simple_coding | **2**: after SPL-5028 V2 (g-392, `review/c003-spl5028-s158-v2-operator-readiness-row-grok`) lands or ends; it edits both client files |
| 02 | `perf(p21-02-wui-entry-error-journal-view-lazy)` | the error journal's display half (`groupByOrigin`, `shouldCollapseOnRouteChange`, `summariseRecord`, `formatRecords` and their helpers `RECENT_ERROR_MS`, `normaliseRoute`, `isSameRoute`) moves from `error-journal-format.mjs` to a new `error-journal-view.mjs`; `errorJournal.mjs` stops re-exporting the four, and `DebugPanel.vue` (its own lazy chunk) and the two unit tests that import them from `errorJournal.mjs` (`error-journal.test.mjs`, `display-version.test.mjs`) import them from the new module. Nuxt auto-imports a new `utils/` module, so every reader imports it by path, as row 01's lazy module is read. `redactText` / `redactPath` / `redactUrl` (record time) and `ageParts` (`IssueHistory.vue` reads it from `errorJournal.mjs`) stay | editor 2: `ci_initial_gzip_kb` **154.3** (n=1); editor 3: `error-journal-format.mjs` is 3,370 B raw / 1,501 B gzip of the entry; `DebugPanel` is a `rel="prefetch"`-only chunk of `index.html`, absent from `200.html` | computed, not measured: about **-0.41 KB** gzip off `ci_initial_gzip_kb` (box build's entry 97,796 -> 97,377 B, -419 B; section 1); `ci_home_gzip_kb` unchanged (the half goes to a prefetch-only chunk) | `wui/src/utils/error-journal-format.mjs:169-228` (`RECENT_ERROR_MS` with its JSDoc, `normaliseRoute`, `isSameRoute`, `groupByOrigin`), `:256-346` (`shouldCollapseOnRouteChange` with its JSDoc, `summariseRecord`, `formatRecords`); `ageParts` and its JSDoc (`:229-255`) stay; `wui/src/utils/error-journal-view.mjs` (new); `wui/src/composables/errorJournal.mjs:35-44` (the re-export); `wui/src/components/common/DebugPanel.vue:135-141` (the import); `wui/tests/unit/error-journal.test.mjs:15,17,24,25` and `wui/tests/unit/display-version.test.mjs:8` (the imports); its test; 7 files. The cut in editor 3 used `180-237` and `278-346`: comments map no bytes, so the number holds for the full ranges | **`tests/unit/error-journal-view-lazy.test.mjs`** (new; not `initial-js-trims.test.mjs`, which row 01 edits): `errorJournal.mjs` names none of the view half's exports, `error-journal-format.mjs` defines none of them, and the view module's exports equal the moved list. Red: today's files -> `errorJournal.mjs` re-exports 4 of them, the test fails. Gate: `perf-budget.py bundle`, parent vs head (n=2 each). Also run: every unit test that imports `errorJournal.mjs` or `error-journal-format.mjs` (`grep -rlE 'errorJournal|error-journal-format' tests/unit`), `util-docs.test.mjs`, `mjs-shims-exist`, `shims:check`, typecheck, and the e2e files the pre-push map selects | either fleet box | claude / simple_coding | 1 |

<a id="p21-batches"></a>

<a id="ws-doc-671a2286-6dae-4feb-ae2d-f64dbe936c94"></a>
### 3.1 Batches and disjoint files (R1)

- **Batch 1**: row 02, on its own 7 files: `error-journal-format.mjs`,
  `error-journal-view.mjs` (new), `errorJournal.mjs`, `DebugPanel.vue`,
  `error-journal.test.mjs`, `display-version.test.mjs` and
  `error-journal-view-lazy.test.mjs` (new).
- **Batch 2**: row 01: `spool-client.mjs`, `spool-client-lazy.mjs` and
  `initial-js-trims.test.mjs`. It waits for SPL-5028 V2, whose unlanded
  change edits both client files (`git diff --stat $(git merge-base
  origin/master e5c44c418) e5c44c418 -- <the two files>` -> 1 and 10 lines
  added), and is placed within 30 minutes of that lane landing or ending
  (R16).
- The two rows share no file.
- Neither row edits `perf-budgets.json`, `perf-budget.py`,
  `IssueHistory.vue`, `nuxt.config.ts` or a locale file. Each lane puts its
  `ci_initial_gzip_kb` readings in its commit body; the editor folds the
  round's reading into spec 027's basis in the close record (section 8), so
  two lanes never edit the budget file.

<a id="p21-r3"></a>

<a id="ws-doc-93f39327-45e8-4e51-b4d6-3b2ee5ddb66f"></a>
### 3.2 Off every live lane, every queued row and every open round row (R3)

Read on 2026-11-29, each with its time:

- **Lane map, every machine**, 12:36:59Z (`do_spl_lane_map`): 26 live rows
  shown (7 older rows hidden), on two boxes.
- **`lane-map.sh --check`** of the 8 row files and the 2 plan files,
  12:49:49Z -> exit 4: no live lane lists any of them, and 7 lanes on the
  other box record no files (c-553 spec 158 S2, c-591 a scratch sweep, c-593
  spec 190 B1/H2, g-388 SPL-6750, g-392 SPL-5028 V2, g-397 spec 196 T2, g-453
  spec 187 S3). Their spawn briefs were read for the row files: only SPL-5028
  V2's names `spool-client.mjs` and `spool-client-lazy.mjs`, and its branches
  `review/c003-spl5028-s158-v2-operator-readiness-row-grok` (`e5c44c418`) and
  `wip/g-392-c003-spl5028-s158-v2-operator-readiness-row-grok` (`ad54459b4`)
  change both. Hence row 01 is batch 2.
- **v0.2's two added files** (`error-journal.test.mjs`,
  `display-version.test.mjs`), `lane-map.sh --check` at 14:31:50Z -> exit 4:
  no live lane lists them; the same lanes record no files, plus c-612 (spec
  173 build planner) and c-622 (lanes queue view) on the other box, whose
  briefs are not on this box: unread. `git diff --stat 17b281967
  origin/master` (`748c86ffc`) over the 8 files row 02 and row 01 edit ->
  empty, so the line numbers hold.
- **Live WUI lanes on this editor's box**: c-217 (spec 190 W1), c-453
  (SPL-6750), c-526 (spec 196 T2) and c-922 (SPL-5028 V2's R7 seat):
  `git diff --name-only origin/master...HEAD; git status --short` in each
  worktree -> none of the row files.
- **Briefs that name a row file** (`grep -l` over the spawn brief dirs on
  this box): SPL-5028 V2 (above); spec 162 B8 (landed, `0ef01153c`); r14-02
  (landed, `454bf1f6b`); SPL-6684 (landed, `ed3ae92d3`); spec 153 Q4 (11-28,
  `spool-client-lazy.mjs`, not on the lane map); a bug brief of 2026-11-25
  (ask topic `3eb3fb48`, issue comment edit) names `IssueHistory.vue`, which
  no row edits.
- **Spawn queue**, 12:37:17Z: 90 queued, 0 placing. The asks queued on the
  other box show only their brief name here; none of those names points at a
  row file (spec 190 W2 to W4, X1, X2 and E1 are media and file-card work;
  spec 177, 039, 193, 195 and 112 rows; others). The holder re-runs this check
  before each spawn (R3), and reads spec 153 Q4's state before row 01.
- **Open rounds**: refactor round 15 closed (`5c73a6c68`); perf round 20's
  open rows 01 and 04 are left out (section 6).

<a id="p21-per-row"></a>

<a id="ws-doc-d140ca30-e175-4e64-8273-11140a42b13f"></a>
## 4. Per row: what the lane does

- **Every row**: read editor 2 and 3 first; generate parent and head on the
  same box with wf 10's generate env and read both with `perf-budget.py
  bundle` (n=2 each side); name both shas in the commit body. A row with no
  gain is dropped (4.1) with its numbers, sent to the holder.
- **01**: keep the order of calls and the answers exactly. The mock path
  (`mk.answers()`) and the live path (`conn.send` / `conn.request`) move as
  they are. Mind the Nuxt auto-import trap the file's header and P3-15 name:
  read the lazy module as a member, never a bare `utils/` name, or the static
  import comes back (the existing cases of `initial-js-trims.test.mjs` check
  it). The first post of a fresh tab now waits for the lazy chunk: the lane
  measures that wait on the mock bundle (n >= 5) and says it in the commit
  body. If `canTopicSelect` / `canMulticastCheck` cannot stay synchronous,
  the lane stops and tells the holder.
- **02**: `noteError` does not change: the redaction runs at record time and
  stays in the entry. `DebugPanel.vue` behaves the same (its copy text, the
  grouping, the collapse on a route change). If the eager half needs
  `normaliseRoute` too, it stays there and the view module imports it.

<a id="p21-panel"></a>

<a id="ws-doc-aeda1daa-ed7e-48c7-82bf-56a0d2f117c5"></a>
## 5. Panel and reviewers (R7)

- **Plan panel (rulebook 3.2)**: editor c-222 (claude), and one grok seat
  the holder queues once this editor names a plan sha (cross-vendor: grok
  reviews a claude plan; no mistral seat). A seat signs only a sha this editor
  names. No row lane starts before the panel signs the plan sha and its
  review line passes `do_spl_review_line_check` (rc 0).
- **Row reviewers (2.7.2)**: the row authors are claude. Code R7 is the
  holder's pick at placement, of another vendor, never a plan seat. A WUI row
  never goes to mistral (developer guide 5.1). A row never pushes without its
  R7 PASS; the review line names the e2e files the pre-push map selects
  (2.7.4, SPL-3438).
- Planner by day, rows by night (rulebook 1.4).

<a id="p21-left-out"></a>

<a id="ws-doc-df6dbacd-ce03-4b1f-8fe8-f1e6f0828d03"></a>
## 6. Left out, measured or not measurable here

| candidate | why not a row | measurement |
|---|---|---|
| **p20-01**, the phone rail strip reads its width once (`useLoopStrip.ts` `fitStrip`) | **no gain**: with no width read, the forced layout moves into `readSnap` (p20's drop risk W1) | editor 5 arm B, n=12: `fitStrip` 30.9 ms/open -> `readSnap` 43.7 ms/open; channel open 442 -> 481 ms median |
| **p20-04**, the thread-end measure once per frame (`useLiveFeedThreadEnds.ts` `measureJump`) | **no gain**: even reading nothing, topic open is within the noise; it reads 2 sets per open, not 3, so batching saves at most one | editor 5 arm B, n=12: topic open 253 -> 232 ms median, quartiles overlap; arm C: its 18.7 ms becomes 33.7 ms when another reader goes |
| LiveFeed's TransitionGroup position reads on a channel open (Vue's `getPosition`, 51.3 ms/open) | **no gain**: the same layout moves into `fitStrip` and `measureJump` | editor 5 arm C, n=12: channel open 901 -> 1208 ms median (load ~70) with the reads gone |
| the rest of `spool-client.mjs` out of the entry | **not a row yet**: its first-screen reads (`listTopics`, the view calls) are first paint; the whole module is 5.9 KB of the entry, so a deeper split first needs a per-method map of what the first screen calls | editor 3 (computed) |
| `stores/notification.ts`, `notify.mjs` (2.3 and 1.5 KB of the entry) | **not a row**: the unread state and the muted-channel set are first screen | editor 3 (computed) |
| the default layout's closed-at-paint parts (five toasts, `MergeConfirmDialog`, `UserMenu`'s panel) | **next round, if the home set tightens**: about 0.7 KB, plus at most 2.5 KB for a `UserMenu` panel split; `ci_home_gzip_kb` 343.7 of 352.1. `SidebarRowMenu` and `NotificationCenter` paint visible buttons, so they stay | editor 3 (computed) |
| hub reads before the rail | **not a row**: 7 reads, each a different query; `view/channels` once | editor 4, n=5 |
| `/build.json` read twice per load (3.4 KB, then about 0.2 KB) | **not a row**: the second read is small and comes after the rail | editor 4, n=5 |
| p20's other left-outs: the first load's longest task and the vendor / entry self time; `view/search/operators` before the rail; scrolling a long topic; search (the probe's end marker); posting | **not re-read this round**: none is a byte row, and this round's input is the first-load byte budget. Each keeps p20's verdict and number (p20 plan section 6); `search/operators` is one of the 7 reads in editor 4 | p20 editor 3 to 5 |
| field p75 per (metric, device, view) | **not read this round**: `do_spl_wui_perf_report` needs a workspace admin's sign-in, as in p20 | - |

<a id="p21-counts"></a>

<a id="ws-doc-5b2e2234-f964-4973-976e-2511c7325ffd"></a>
## 7. Counts

- Rows: 2 (rulebook 5.1: aim at 2, at most 3).
- Every row aims for one push (1.2) and lands with a counting test and its red
  control (4.1).
- Status (R6): `git fetch origin master && git log origin/master --since=2026-11-24T21:21:34+02:00 --grep='(p21-' --format='%h %cI %s'`.
- Review count (2.7.5): `git log origin/master --since=2026-11-24T21:21:34+02:00 --grep='p21-' --format=%B | grep -c '^review: '` must reach the row count.

<a id="p21-changes"></a>

<a id="ws-doc-88ca9b0d-9fdd-4343-bd35-9fb44e28c2d4"></a>
## 8. Changes

Qto (rulebook 4.5): this file is imported once into the `system` workspace with
`do_spl_doctree_import_md` (`QTO_FS=repo`, `TENANT_ID=t1`) after the panel
signs and the plan lands on `master`, not from the review branch, as in round
20. From then on the Qto doc is the primary copy. The round's close record
folds the rows' `ci_initial_gzip_kb` readings into spec 027's
`perf-budgets.json` basis.

- v0.1 (c-222, 2026-11-29): first draft on `17b281967`. Its commit subject
  says the rows were "measured on 17b281967": the baseline `154.3` is
  measured (CI's bundle of `e55f43e7e`, whose WUI tree equals
  `17b281967`'s); both expected gains are computed, as the rows say.
- v0.2 (c-222, 2026-11-29), after grok g-270's FAIL on v0.1 (W1, N1 to N5):
  row 02 names the two unit tests that import the four names (7 files, batch
  1 too); the cut's control and compressor are stated and the KB are bytes /
  1024 (-0.56 and -0.41 KB, was -0.58 and -0.42); row 02's ranges cover the
  JSDoc edges (`169-228`, `256-346`, `ageParts` `229-255` stays); p20's other
  left-outs are restated in section 6; row 02 notes the `utils/` auto-import.

<a id="p21-consensus"></a>

<a id="ws-doc-277ce008-ef81-4c04-a270-ed435045a60d"></a>
## 9. Consensus

| seat | vendor | plan sha | verdict |
|---|---|---|---|
| c-222 (editor) | claude | v0.1, v0.2 | author |
| g-270 | grok | v0.1 `ea91beb28` | FAIL (W1; N1 to N5), fixed in v0.2 |
| g-270 | grok | v0.2 `01452f49` | PASS: commit `58d3432d9` on `review/c002-perf-round-21-grok-seat` |
