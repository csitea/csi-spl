# Perf round 21 grok seat

Verdict: **PASS** on `01452f490512e23b099f7749cda4831a74217a81` (plan v0.2). No defect. Notes N1 to N4 do not change the verdict. Issue SPL-6813. Epic SPL-2402. Spec `csi-spl-doc/specs/027-spool-performance`. Panel seat g-270, grok. This file signs only that sha.

v0.1 `ea91beb289391f5578694574097d7b3a64f3452e` was FAIL in the previous seat commit (W1; N1 to N5). v0.2 is a fast-forward of that commit. The earlier objections are answered in the plan text, and the cited lines still match current `origin/master`.

## 1. What was checked

Named refs, same moment as the pin commands:

```
git ls-remote origin refs/heads/master refs/heads/review/c002-perf-round-21-planner refs/heads/review/c002-perf-round-21-grok-seat
```

Printed:

```
e2a4d9aa7a39902418177e446615f51476ea93d5	refs/heads/master
b0f0113782e7f2792306720da9488ecb22b23937	refs/heads/review/c002-perf-round-21-grok-seat
01452f490512e23b099f7749cda4831a74217a81	refs/heads/review/c002-perf-round-21-planner
```

`git merge-base --is-ancestor ea91beb289391f5578694574097d7b3a64f3452e 01452f490512e23b099f7749cda4831a74217a81` printed `V01_IS_ANCESTOR`. Merge-base with `origin/master` printed `fa3c8c6d6f45121f2d35b6a4053b8fbbea394546`. `git diff --name-only` of that base to the plan sha printed only:

```
csi-spl-doc/doc/md/perf-round-21-plan.md
csi-spl-doc/doc/md/perf-round-21/editor.md
```

Slug p21 is unused on trunk since window W. The newest `docs(p20-plan` commit, and the window commit, both printed:

```
92caf63c21b0879420993d452431986c7ccc19e3 2026-11-24 21:21:34 +0200 docs(p20-plan, SPL-6364): perf round 20 seat state at 19:35Z: plan landed 580bf49e3, Qto doc e7b54b47, v1.1 fold 384916e59, waiting for ACCEPTED
```

`git log origin/master --since="2026-11-24T21:21:34+02:00" --oneline -E --grep='\(p21-' | wc -l` printed `0`. `git ls-remote origin` filtered for `p21-[0-9]{2}|perf-round-21` printed only the two review refs above.

## 2. The v0.1 objections are in the plan, and the lines exist

Plan v0.2 (`git show 01452f490512e23b099f7749cda4831a74217a81:csi-spl-doc/doc/md/perf-round-21-plan.md`):

- Row 02's sites cell names both unit tests, 7 files, ranges `169-228` and `256-346`, and `ageParts` `:229-255` stays. Section 3.1 batch 1 lists those 7 files.
- Section 1 names the cut: Python gzip level 9 of the entry, control 97,796 B, and the other entry 97,705 B with gzip level 9. Both row cells say computed, not measured. Section 8 says the same, and that the KB figures are bytes / 1024.
- Section 6 has the closed-at-paint left-out (about 0.7 KB plus at most 2.5 KB) and a row for the other left-outs from the previous round.
- Row 02 says a new utils module is auto-imported, so every reader imports it by path.
- Section 2 accounts for the initial-script budget, the previous round's left-outs, spec 027 (open items are owner decisions, not rows), and the measure-first lesson.

On `origin/master` `e2a4d9aa7a39902418177e446615f51476ea93d5`, the format file's export lines printed:

```
169 /**
180 const RECENT_ERROR_MS = 15000
190 function normaliseRoute(raw) {
205 function isSameRoute(a, b) {
219 export function groupByOrigin(records, currentRoute) {
228
229 /**
238 export function ageParts(at, nowMs) {
255
256 /**
278 export function shouldCollapseOnRouteChange(records, currentRoute, nowMs, recentMs) {
298 export function summariseRecord(rec) {
329 export function formatRecords(recs, ctx) {
346 }
```

Lines 169-179 of that range classified as block comment. Code in the moved span starts at 180. `ageParts` (238-255) sits in the stay span 229-255. The widened edges are comments, which matches the plan's "comments map no bytes".

`errorJournal.mjs` 35-44 re-exports `ageParts`, `formatRecords`, `groupByOrigin`, `redactPath`, `redactText`, `redactUrl`, `shouldCollapseOnRouteChange`, `summariseRecord` from `../utils/error-journal-format.mjs`. `DebugPanel.vue` 135-141 imports `ageParts`, `formatRecords`, `groupByOrigin`, `shouldCollapseOnRouteChange`, `summariseRecord` from `@/composables/errorJournal.mjs`.

The two unit-test import lines printed:

```
error-journal.test.mjs:15 formatRecords
error-journal.test.mjs:17 groupByOrigin
error-journal.test.mjs:24 shouldCollapseOnRouteChange
error-journal.test.mjs:25 summariseRecord
display-version.test.mjs:8 import { formatRecords } from '../../src/composables/errorJournal.mjs'
```

A search of the four view names on `origin/master` under `csi-spl-wui` printed those two tests, `DebugPanel.vue`, the composable re-export, and the definitions. No third production importer. `IssueHistory.vue` is not among them. It does read `ageParts`:

```
git grep -n ageParts origin/master -- csi-spl-wui
```

Printed, among the other hits:

```
origin/master:csi-spl-wui/src/components/IssueHistory.vue:49:import { ageParts } from '~/composables/errorJournal.mjs'
origin/master:csi-spl-wui/src/components/IssueHistory.vue:153:  const p = ageParts(at, now.value) as { value: number, unit: string } | null
```

The path is `src/components/IssueHistory.vue`, not under `common/`. The plan names the file and does not give it a wrong path. Keeping `ageParts` in the entry is still required.

New paths are absent, so they are still new:

```
fatal: path 'csi-spl-wui/src/utils/error-journal-view.mjs' does not exist in 'origin/master'
fatal: path 'csi-spl-wui/tests/unit/error-journal-view-lazy.test.mjs' does not exist in 'origin/master'
```

The same existence check printed no absent line for `initial-js-trims.test.mjs`.

Client pins on the same `origin/master` (`git show` with line numbers): `LAZY_METHODS` at line 22; `sendMethods` at 946 and `async sendMessage` at 955, inside the plan's `944-999` (close of that function is 998, the block closes at 999); `async topicSelect` at 1016 and its `return conn.request(frame)` at 1022; `async multicastCheck` at 1029 and its return at 1035. `lazySpoolMethods` is at `spool-client-lazy.mjs:2638`. A slice of lines 22-120 contains none of `sendMessage`, `topicSelect`, `multicastCheck` (`NONE_IN_22_120`).

Python on the plan's byte deltas printed `d1 575`, `d2 419`, `kib1 0.56`, `kib2 0.41` (raw 0.5615234375 and 0.4091796875). That matches "about -0.56 KB" and "about -0.41 KB".

`node --version` printed `v20.20.2`. One read of the already-built bundle (`perf-budget.py bundle`, n=1, not a fresh generate) printed `PASS ci_initial_gzip_kb 154.3 <= 155` and `PASS ci_home_gzip_kb 343.7 <= 352.1`, exit 0. The 97,796 B control itself was not re-compressed this session (NOT RUN). The plan already labels both gains computed, and section 4 tells the lane to measure both arms and drop a row with no gain.

The two rows name disjoint files, claude / simple_coding, a red control each, and no mistral seat. Row 01 stays batch 2. Row 02 is batch 1.

## 3. Notes

N1. Rulebook 3.1's action-table parenthetical says file:line sites at most 5 (`rounds-rulebook.md:196`). Row 02 lists 7 files because the v0.1 FAIL required the two unit tests in the sites cell and in batch 1. Dropping them would restore W1. Not a defect.

N2. On `origin/master`, `topicSelect` is lines 1016-1023 and `multicastCheck` is 1029-1036. The plan's `:1015-1022` starts on the closing brace of `canTopicSelect` (1015) and stops before `topicSelect`'s own closing brace (1023). `:1027-1035` starts on the closing brace of `canMulticastCheck` (1027). The practice sentence still names the three functions and says the `can*` helpers stay eager. A lane should move 1016-1023 and 1029-1036, not the `can*` closers.

N3. Since the plan's line-hold sentence (it names `748c86ffc` as trunk), `origin/master` is `e2a4d9aa7`. `git diff --name-only 748c86ffc54434c6876f59554a6dc960efe45017 origin/master` on the eight existing row files printed only the two client files. The one commit is `9b246c4f8 feat(wui, SPL-5028): show the six readiness steps on the operator row`. The cited client lines above still match. `git merge-base --is-ancestor e5c44c418f153587c4a1fb8f207c9b8059ae8fd2 origin/master` printed `V2_NOT_ANCESTOR`. `git diff --stat $(git merge-base origin/master e5c44c418f153587c4a1fb8f207c9b8059ae8fd2) e5c44c418f153587c4a1fb8f207c9b8059ae8fd2` on the two client files printed 1 insertion and 10 insertions, the same stat the plan quotes. `git log --oneline origin/master..e5c44c418f153587c4a1fb8f207c9b8059ae8fd2` on those files printed `85a9a6196`. Batch 2's wait is still real. The pins did not move.

N4. `lane-map.sh --check` of the row paths, and again of this seat file, exited 4: eight live lanes record no files, so the scope is unknown, not free. No live lane lists the row paths. The plan already records that exit. The briefs of those lanes were not re-read this session (NOT RUN).

## 4. Not run

The 97,796 B gzip of the entry was not repeated. No fresh generate. No phone probe. No package install.
