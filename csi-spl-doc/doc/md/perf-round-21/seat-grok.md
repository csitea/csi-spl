# Perf round 21 grok seat

Verdict: **FAIL** on `ea91beb289391f5578694574097d7b3a64f3452e` (plan v0.1). One defect, W1. Notes N1 to N5 do not by themselves change the verdict. Issue SPL-6813. Epic SPL-2402. Spec `csi-spl-doc/specs/027-spool-performance`. Panel seat g-270, grok. This file signs only that sha.

The named ref `review/c002-perf-round-21-planner` resolved to that sha in the same moment as this verdict line. The seat ref `review/c002-perf-round-21-grok-seat` was absent. `origin/master` was `748c86ffc54434c6876f59554a6dc960efe45017`.

## 1. Slug p21 unused since the window

Window W is the newest `docs(p20-plan` commit on `origin/master`, `92caf63c21b0879420993d452431986c7ccc19e3`, `2026-11-24 21:21:34 +0200`. This session's recheck printed that same line as both the window commit and the newest `docs(p20-plan` commit.

```
W=2026-11-24T21:21:34+02:00
git log origin/master --since="$W" --oneline -E --grep='\(p21-' | wc -l
```

Printed:

```
0
```

Named refs at the verdict:

```
git ls-remote origin refs/heads/review/c002-perf-round-21-planner refs/heads/review/c002-perf-round-21-grok-seat refs/heads/master
```

Printed:

```
748c86ffc54434c6876f59554a6dc960efe45017	refs/heads/master
ea91beb289391f5578694574097d7b3a64f3452e	refs/heads/review/c002-perf-round-21-planner
```

The grok-seat ref printed nothing. An earlier `git ls-remote origin` filter for `p21-[0-9]{2}|perf-round-21` in this session printed only the planner ref above. Plan commit date `2026-11-29 13:57:11 +0100`. Its tree is the plan file plus `csi-spl-doc/doc/md/perf-round-21/editor.md`.

## 2. File lines exist on the plan base and on origin/master

`git diff --name-only fa3c8c6d6f45121f2d35b6a4053b8fbbea394546 origin/master` and the same from `e55f43e7eb5104362e6b09055af78fd5c1661824`, limited to the eight existing files (`spool-client.mjs`, `spool-client-lazy.mjs`, `error-journal-format.mjs`, `errorJournal.mjs`, `csi-spl-wui/src/components/common/DebugPanel.vue`, `IssueHistory.vue`, `error-journal.test.mjs`, `display-version.test.mjs`), printed nothing (`DRIFT_FA3C_DONE`, `DRIFT_E55_DONE`). `git diff --stat 17b28196710d8dfd55926026e6b3cdac3e5a124d e55f43e7eb5104362e6b09055af78fd5c1661824 -- csi-spl-wui` printed nothing (`STAT_17B_DONE`).

New paths are absent on `origin/master`:

```
fatal: path 'csi-spl-wui/src/utils/error-journal-view.mjs' does not exist in 'origin/master'
fatal: path 'csi-spl-wui/tests/unit/error-journal-view-lazy.test.mjs' does not exist in 'origin/master'
```

Range md5 on `origin/master` (`git show` of the range piped to `md5sum`):

```
csi-spl-wui/src/utils/spool-client.mjs 22-22 e5ac3d7ca034884e7160d4f5365356e1
csi-spl-wui/src/utils/spool-client.mjs 944-999 e5a9d29e9d124c14acf560802460b86c
csi-spl-wui/src/utils/spool-client.mjs 1015-1022 31104e02073c89a3fe892521a59cb1d7
csi-spl-wui/src/utils/spool-client.mjs 1027-1035 a2edcccffd0dd81a2a1dc9dbfaa33936
csi-spl-wui/src/utils/error-journal-format.mjs 180-237 ef7cfbe8df03329eeeec54da3226e584
csi-spl-wui/src/utils/error-journal-format.mjs 278-346 8cc596d00d09a653d020e45d387838f1
csi-spl-wui/src/composables/errorJournal.mjs 35-44 78027831be1944e021303d410793aa6a
csi-spl-wui/src/components/common/DebugPanel.vue 135-141 20c2556637672d6cfaae98db163dd054
```

The plan's DebugPanel site is `wui/src/components/common/DebugPanel.vue`. That path exists. Line pins on `origin/master` (`git grep -n`):

```
error-journal-format.mjs:180 const RECENT_ERROR_MS = 15000
error-journal-format.mjs:219 export function groupByOrigin
error-journal-format.mjs:238 export function ageParts
error-journal-format.mjs:278 export function shouldCollapseOnRouteChange
error-journal-format.mjs:298 export function summariseRecord
error-journal-format.mjs:329 export function formatRecords
spool-client.mjs:575 setSender(fn)
spool-client.mjs:579 setRequester(fn)
spool-client.mjs:603 function installLazy(api, ctx)
spool-client.mjs:945 function sendMethods
spool-client.mjs:954 async sendMessage
spool-client.mjs:1012 canTopicSelect()
spool-client.mjs:1015 async topicSelect
spool-client.mjs:1024 canMulticastCheck()
spool-client.mjs:1027 comment, multicast_check
spool-client.mjs:1028 async multicastCheck
spool-client.mjs:1035 closing of multicastCheck
spool-client-lazy.mjs:2631 export const lazySpoolMethods
```

`sed -n '22,120p'` of `spool-client.mjs` contains none of `sendMessage`, `topicSelect`, `multicastCheck` (`NONE_IN_22_120`). `IssueHistory.vue:49` imports `ageParts` only; the call is line 153. `git grep` of `util-docs.test.mjs` for `errorJournal|error-journal-format|formatRecords` printed `UTIL_DOCS_NO_HIT`.

## 3. Measurements

Rulebook 4.4, the awk of `git log origin/master --since='14 days ago'` (the fetch step of that recipe was not repeated; master was already the sha above), printed on this run:

```
perf 28 refactor 120 perf-share 18.9% under-20
```

The same line was printed earlier in this session for both `origin/master` and `e55f43e7eb5104362e6b09055af78fd5c1661824`.

Cheap bundle re-measure of the CI mock bundle already on disk. `/usr/bin/node` is v20.20.2, so the script uses node `zlib.gzipSync`. n=1.

```
python3 csi-spl-orc/src/bash/scripts/perf-budget.py bundle --pub /tmp/g270-bundle --budgets csi-spl-doc/specs/027-spool-performance/contracts/perf-budgets.json
```

Printed:

```
DOC 200.html 3 chunk(s) gzip 154.3 KB
DOC index.html 101 chunk(s) gzip 343.7 KB
PASS ci_initial_gzip_kb 154.3 <= 155
PASS ci_home_gzip_kb 343.7 <= 352.1
perf-budget bundle env=- tree=- n=1 hub=- wui=- PASS ci_costs_route_gzip_kb=11.5 ci_home_gzip_kb=343.7 ci_initial_gzip_kb=154.3 ci_marketing_handover_gzip_kb=3.5 ci_marketing_handover_raw_kb=9.0 ci_roadmap_route_gzip_kb=2.7
BUNDLE_RC:0
```

That matches the plan's baseline cell (154.3 of 155.0, and 343.7 of 352.1). Editor line 45 names the entry chunks `CtTrtbun.js` 97,705 B, `CYZme6x6.js` 40,921 B, `CAqfdXUJ.js` 18,905 B. The p20 left-out A/B (phone 390, CPU 4x, n=12) is NOT RUN: it is a browser probe, and this seat did not install packages or generate a bundle.

## 4. Controls

Both rows name a red control, a test, vendor claude, kind simple_coding, and a batch. No mistral row. Row 01 is batch 2 and waits for SPL-5028 V2. Row 02 is batch 1. Plan lines 107-108: the two rows share no file, and neither edits the budget files, `IssueHistory.vue`, `nuxt.config.ts`, or a locale file.

Row 01 keeps stubs on the eager client (`installLazy` at line 603). `canTopicSelect` (1012), `canMulticastCheck` (1024), `setSender` (575) and `setRequester` (579) stay outside the moved ranges. The also-run tests call the public API. That is not a second file-list hole.

### W1. Row 02's file list omits two unit tests that import the names it removes

Plan line 92 says the sites are 5 files. The batch-1 bullet, lines 98-100, names only `error-journal-format.mjs`, `error-journal-view.mjs` (new), `errorJournal.mjs`, `DebugPanel.vue`, and `error-journal-view-lazy.test.mjs` (new). The practice stops `errorJournal.mjs` re-exporting `groupByOrigin`, `shouldCollapseOnRouteChange`, `summariseRecord`, and `formatRecords`. The new test requires those re-exports to be gone.

`git show origin/master:csi-spl-wui/tests/unit/error-journal.test.mjs | sed -n '10,28p'` shows those four names imported from `../../src/composables/errorJournal.mjs` at lines 15, 17, 24, and 25. `git show origin/master:csi-spl-wui/tests/unit/display-version.test.mjs | sed -n '1,12p'` shows `formatRecords` imported from the same composable at line 8.

The "also run" cell names importers and does not add these two files to the list a lane edits. A lane that edits only the five named files leaves both tests unable to import the moved helpers, while the new test fails if the re-exports stay. The two files are not in batch 2, so adding them to batch 1 does not break R1. `util-docs.test.mjs` is named in "also run" and does not import these modules (`UTIL_DOCS_NO_HIT`).

## 5. Lane map

`lane-map.sh --check` as this seat. Box tags are stripped from the quotes below. A spool-env warning on stderr is omitted.

Plan docs only. Exit 3.

```
csi-spl-doc/doc/md/perf-round-21/editor.md owned by c-222 c-222-c002-perf-round-21-planner (changed in its worktree; no files recorded)
csi-spl-doc/doc/md/perf-round-21-plan.md owned by c-222 c-222-c002-perf-round-21-planner (changed in its worktree; no files recorded)
WARN 2 path(s) overlap another live lane: keep the new scope disjoint, or talk to that agent first
FATAL Command 'do_spl_lane_map' failed at line 185 with status 3.
```

This seat does not edit those two files.

The two omitted tests only. Exit 4. Eight live lanes record no files:

```
unknown: c-553 c-553-c003-spl5023-s158-s2-desk-fleet-seat has no files recorded; ask it or read its brief
unknown: c-591 c-591-c001-bug-sweep-mnt-data-tmp-seat-caches has no files recorded; ask it or read its brief
unknown: c-593 c-593-c002-s190-b1-h2-media-signer-url-issue has no files recorded; ask it or read its brief
unknown: c-612 c-612-c002-spec173-build-planner has no files recorded; ask it or read its brief
unknown: c-622 c-622-c002-e3ea5f2a-lanes-queue-one-view has no files recorded; ask it or read its brief
unknown: g-388 g-388-rotate-2 has no files recorded; ask it or read its brief
unknown: g-392 g-392-c003-spl5028-s158-v2-operator-readiness-row-grok has no files recorded; ask it or read its brief
unknown: g-397 g-397-rotate-2 has no files recorded; ask it or read its brief
WARN no live lane lists the two test paths, but 8 live lane(s) record no files: their scope is unknown, not free
FATAL Command 'do_spl_lane_map' failed at line 185 with status 4.
```

The eight existing row files, the two omitted tests, and this seat file, with the plan docs excluded. Exit 4. The same eight unknown lanes. No path was reported owned.

SPL-5028 V2 ref `e5c44c418f153587c4a1fb8f207c9b8059ae8fd2`. `git merge-base origin/master` that sha printed `6f2336b3c081618cbdc5c8e3acc0a0fdd75be702`. `git diff --stat` of the two client files printed:

```
 csi-spl-wui/src/utils/spool-client-lazy.mjs | 10 +++++++++-
 csi-spl-wui/src/utils/spool-client.mjs      |  1 +
 2 files changed, 10 insertions(+), 1 deletion(-)
```

That matches the plan's "1 and 10 lines added". The other seven unknown-lane briefs were NOT RUN (not re-read). g-392 is the lane the plan names, and its diff matches.

## 6. Inputs the plan does not serve

Section 6 of the plan accounts for the p20-01 and p20-04 no-gain results, the TransitionGroup no-gain, the rest of the spool client, notification and layout closure, hub reads, `/build.json` twice, and field p75. There is no `perf-round-20-retro.md`: `git ls-tree --name-only origin/master csi-spl-doc/doc/md/ | grep perf-round-20` printed only `perf-round-20-plan.md` and `perf-round-20`.

Spec 027 open rows on `origin/master` `tasks.md` lines 15-21 are owner decisions T050 (D1), T070 (D2), T080 (D3), T090 (D4), T100 (D5), T110 (D6), plus T060 already dropped with numbers. They are not unserved perf rows.

N4 below names the p20 left-outs this plan neither serves nor restates. That is not an automatic FAIL.

## 7. Hygiene

The sweep reads tracked files, so this file was staged first.

```
cd csi-spl-iac && ./run -a do_check_dist_hygiene
```

Printed:

```
ok - non-Csitea org or bank reference
allowed - personal name: 9 line(s) = the owner-approved gcp_account_owner_email key in csi-spl-cnf
ok - personal name
allowed - literal OS user / box / AD id: 4 line(s) = the owner-approved box_owner_user / box_agent_user keys in csi-spl-cnf
ok - literal OS user / box / AD id
ok - personal home directory
allowed - owner mail address or domain: 6 line(s) = the owner-approved gcp_account_owner_email key in csi-spl-cnf
ok - owner mail address or domain
ok - hidden workspace or private literal (SPL-1874)
ok - retired relay estate (SPL-1910)
ok - no tracked .vibe/ dir
INFO distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/g-270
```

## Defects

W1. `csi-spl-doc/doc/md/perf-round-21-plan.md:92` and batch-1 lines 98-100. The five-file list drops the re-exports of `formatRecords`, `groupByOrigin`, `shouldCollapseOnRouteChange`, and `summariseRecord`, and does not name `csi-spl-wui/tests/unit/error-journal.test.mjs:15,17,24,25` or `csi-spl-wui/tests/unit/display-version.test.mjs:8`, which still import those names from `errorJournal.mjs`.

## Notes

N1. The expected cells use 97,796 B. The same row and editor.md line 45 cite the CI entry as 97,705 B (91 B lower). 97,705 minus 575 is 97,130, not 97,221. 575/1000 is 0.575 and 419/1000 is 0.419, which is where "about -0.58 KB" and "about -0.42 KB" come from. `perf-budget.py` prints one decimal of bytes/1024 and prefers node `zlib.gzipSync`. The re-measure confirms the baseline cell and does not make the expected cell the budget unit. The plan labels both expected cells "computed, not measured".

N2. Literal range 180-237 starts at `const RECENT_ERROR_MS` (the const's JSDoc is lines 176-179, outside) and includes the `ageParts` JSDoc (lines 229-237). `ageParts` itself starts at line 238, just after the window. `shouldCollapseOnRouteChange` starts at line 278; its JSDoc (lines 256-277) is in neither cited range. The practice column says the move is without `ageParts`.

N3. The subject of `ea91beb289391f5578694574097d7b3a64f3452e` says the rows were measured on `17b281967`. The body says the expected gains are computed, not measured. The WUI tree of `17b281967` equals `e55f43e7e` (`STAT_17B_DONE`).

N4. p20 left-outs this plan does not restate: first-load longest task and vendor/entry self time; the search/operators read before the rail; scrolling a long topic; the search probe marker; posting, which was not run. The layout remainder, view/channels once, field p75, and the Flow/Event log bug are accounted for.

N5. Row 02 does not repeat row 01's note that a new `utils/` module is auto-imported. The four display names are imported by path from the format module, the composable re-export, DebugPanel, and the two unit tests in W1. Not a second defect.
