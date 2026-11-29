# Spec 173 build plan, grok seat

## v0.3, sha aa2902c96def6ea0a4366c6eb84d96d9dbcb6b99

Verdict: **PASS**

Sha read: `aa2902c96def6ea0a4366c6eb84d96d9dbcb6b99` (`origin/review/c-612-spec173-build-plan`). Parent `f963fe18ec66df3b196ab05b01b7d6bfe8c1714e` is an ancestor (`git merge-base --is-ancestor` printed `ANC_RC:0`). `git diff --stat` of that parent against this sha printed one file, `csi-spl-doc/doc/md/spec-173-build-plan.md`, 18 insertions, 10 deletions. `origin/master` at this read: `1c16483c6cba27cbf12fcc7c07b87528fd9e861e`. `git-fetch-fresh.sh -C /opt/csi/csi-spl-wt/g-732 --force` printed `FETCH_RC:0`. The one commit on master since `bfb21fdfcaa61103eb0ca2a0c83282c7882b7b72` is `1c16483c6`; `git diff --name-only` of that range does not include spec 173, spec 143, or this plan.

### Checks

1. Coverage. Plan line 70 says spec 143 B-7 is built (`e8005826a`) and G9 shrinks to 143 B-9. `git merge-base --is-ancestor e8005826afa1998233cec872aab05eb9f7ede96a origin/master` printed `B7_RC:0`. Plan lines 174-176: 23 rows (round 1: 9, round 2: 7, round 3: 7), and G9 has no row of this epic. Plan line 150 is A00, batch 1 / 1.1, depends `-`, and it folds the owner's answers into spec 173. `git grep` for a poll fence on this sha printed nothing (`POLL_RC:1`).

2. Order. Plan lines 181-184: 1.1 A00; 1.2-1.3 order 1; 1.4-1.5 order 2; 1.6 the pilot; 2.1-2.3 order 3; 2.4 order 4; 3.1-3.2 order 5; 3.3-3.4 order 6. No batch mixes two orders. Spec 173 on `origin/master`, lines 312-317, names the same six orders. Line 318 still says `G9 = spec 143 B-2..B-9 | Already in build, not this epic's`. Gate cells: B02 line 160 `gate: B01`; B04 line 162 `gate: B03`; C05 line 170 `gate: B01`; C06 line 172 `gate: C05`.

3. R1. `sort | uniq -d` on `/tmp/g732-r1/batch-1.1.txt` through `batch-3.4.txt` printed an empty dup list for all 14. `wc -l` printed 1, 10, 2, 6, 11, 1, 3, 8, 2, 12, 6, 8, 6, 1.

4. Citations on `origin/master` `1c16483c6`. Spec 173 lines 312-318 printed as in check 2. `releases-projects.md` line 3 still says B-1..B-6 and B-6b are built and the rest is not. Line 270 is `### 7.4 Built (B-7, SPL-5853)`. Line 275 says the language review is B-8. Line 291 still says B-7 is not landed until B-8 passes. Line 292 is B-8. Line 293 is B-9. The plan routes those two stale status lines to the holder (H5) and does not make them a row. A00 edits spec 173 only (plan line 150). `git grep -c b4765768` on spec 173 at `origin/master` printed `GREP_RC:1`, so A00's red control still exits 1 today.

5. Each action-table row has a red control, a kind, a vendor, and a batch. A00's red is `grep -c 'b4765768' spec.md` -> 0. C03 (plan line 167) is `simple_coding`, vendor `claude` (backup `agy`), review vendor `agy`. B04 (line 162) and C06 (line 172) say `claude` (never `mistral`). B04 names `do_spl_lang_review_gct`. No row assigns coding or a review to mistral.

6. R3. `lane-map.sh --check` of the existing row paths, `--agent g-732`, `LANE_CHECK_TIMEOUT=180`, printed five owned paths and exit 3: `openapi.json` by `c-743@sat` (`c-743-c002-s162-operator-events-sa-read`); `spl-spawn-place.func.sh` and `spl-spawn-place-argmax.tst.sh` by `c-765@sat` (`c-765-c001-bug-placer-panel-seat-overflow`); `spool-client.mjs` and `spool-client-lazy.mjs` by `c-709@sat` (`c-709-c002-p21-01-wui-entry-spool-client-send-select-lazy`). `do_spl_spawn_queue` printed header `1/84` and `INFO 84 queued, 0 placing (fleet main)`. Grep of that listing hit `c002-948dae2e-ws-lanes-same-as-operator` at 45/84 and `c002-s177-b1-reporting-task-kind-store` at 80/84. No queued subject is this plan. The five live paths meet rows A01, A06, B01, B03, B04, C02 and C05. That overlap is N2, not a defect in the plan text.

7. No poll block (`POLL_RC:1`). Check 7 has nothing to parse. N1.

8. `./run -a do_check_dist_hygiene` before this section printed `HYGIENE_RC:0`. Hygiene with this section in the worktree printed HYGIENE_RC:0.

### Judgment

A00 alone in batch 1.1, with the code rows after it, is the fold of the seven answers into the spec before any building row. This seat does not edit spec 173. The v0.2 defect (B-7 claimed unbuilt) is closed by plan line 70 and plan line 417.

### Notes

N1. No poll fence. The plan's section 6 already records the seven answers.

N2. The plan's section 4 snapshot names other owners and a queue of 91. This run's lane-map names `c-743@sat`, `c-765@sat` and `c-709@sat`, and the queue listing is 84. A dated snapshot is not a defect.

N3. A00's parenthetical says B-1..B-8 and omits B-6b. Plan line 70 names B-6b and points that parenthetical at section 1.1.

## v0.2, sha f963fe18ec66df3b196ab05b01b7d6bfe8c1714e

Verdict: **FAIL**

Sha read: `f963fe18ec66df3b196ab05b01b7d6bfe8c1714e` (`origin/review/c-612-spec173-build-plan`, one file `csi-spl-doc/doc/md/spec-173-build-plan.md`). Parent `fb50440b6e7a4025c29e94f037871bd027fc8a64` is an ancestor (`git merge-base --is-ancestor` rc 0). `origin/master` at this read: `1dfd685d4858d110a9b44b1eabf8ea2fcaab3e64`. Merge-base of that master and the plan sha: `e0035eada5da71ff4ee2fa901d3e537a3db992d5`. `git diff --name-only` of that base against the plan sha printed only the plan file.

### Open defect

W8. `spec-173-build-plan.md:70`. The G9 cell says spec 143 `releases-projects.md:3` (same sentence on the base and on `origin/master`) lists B-1..B-6 and B-6b as built and "the rest is not", so B-7, B-8 and B-9 are not built, and G9 shrinks to 143 B-7, B-8, B-9. That conclusion is false for B-7, and for the B-8 review the B-7 commit records.

Measured on `origin/master` `1dfd685d4858d110a9b44b1eabf8ea2fcaab3e64`:

- `git merge-base --is-ancestor e8005826afa1998233cec872aab05eb9f7ede96a` against that master printed rc 0.
- `git log -1` of `e8005826afa1998233cec872aab05eb9f7ede96a` (2026-11-18 06:27:52 +0200) subject: `feat(wui, SPL-5853): Releases project drop box, repo pills, URL picks and the Unreleased card (spec 143 B-7)`. The body records `B-8 agy review a-547 ec897a01` and `Lang-review: a-547 ec897a01`.
- `git ls-tree -r --name-only` of that master lists `csi-spl-wui/src/components/reporting/ReleasesFilterBar.vue`, `csi-spl-wui/src/utils/reporting-releases.ts`, `csi-spl-wui/tests/e2e/releases-project-picker.test.mjs` and `csi-spl-wui/tests/unit/reporting-releases.test.mjs`.

`releases-projects.md` line 3 is the stale status sentence the plan quotes. Heading line 270 is `### 7.4 Built (B-7, SPL-5853)`. Order-table line 291 still says B-7 is **not landed** until B-8 passes. Row A00 would write the same false range (plan line 150: `G9 = 143 B-7..B-9`). Section 8 repeats it (plan line 409: `143 B-7 is not built, G9 = B-7..B-9`). Plan lines 175-176 correctly give G9 no row of this epic. B-9's live-verify row is separate: `git log --oneline --grep='spec 143 B-9'` printed only `5385187c7 chore(cnf, SPL-5858): dev tenant host +csi-rel, the spec 143 B-9 workspace`.

Harm: A00 would write into spec 173 that landed B-7 work, and the B-8 review that commit records, is still open. Spec line 318 on both shas (blob `19ac33d54abea05ff531123e4b6ae52fedd34c60`) still says `G9 = spec 143 B-2..B-9`. `git grep -c b4765768` on that spec exited 1, so A00's red control still fails on today's spec.

### Re-measured on this sha

Order and file uniqueness. `python3 /tmp/g732-r1.py` printed `R1_RC:0`, 14 batches, `dups -` in every batch, 23 table rows: A00 A01 A02 A03 A04 A06 A05 A07 A08 B01 B02 B03 B04 B05 B06 B07 C01 C03 C02 C04 C05 C07 C06. Path counts: 1.1 n 1; 1.2 n 10; 1.3 n 2; 1.4 n 6; 1.5 n 11; 1.6 n 1; 2.1 n 3; 2.2 n 9; 2.3 n 3; 2.4 n 11; 3.1 n 6; 3.2 n 7; 3.3 n 8; 3.4 n 1. Those batches follow spec orders 1 through 6 (spec lines 312-317) with no batch mixing two orders. Batch 1.1 is A00 alone (plan line 150, depends `-`). A01 and A02 depend on A00 (lines 151-152).

Migration gate. Plan lines 104-116: a reader with `gate:` in section 3.1 is placed only after `SHA=<writer sha> ENV=dev ./run -a do_check_deploy_lag` and the same with `ENV=prd` both exit 0. Writers named there: B01 read by B02 and C05, B03 read by B04, C05 read by C06. Gate cells: B02 line 160 `gate: B01`; B04 line 162 `gate: B03`; C05 line 170 `gate: B01`; C06 line 172 `gate: C05`. C07 line 171 depends on C02 and C04. Lines 115-116 leave C07's own migration conditional.

Cnf and the docs table. Plan line 409 gives the cnf keys and the `qto-docs.tsv` count on both `e0035eada` and `1dfd685d4`.

A08 red control. Plan line 158 is a `pre-push` command whose red is the trampoline's `exit 0` at `pre-push-trampoline:27`. `git show` of `csi-spl-orc/src/bash/features/spawn-agents/hooks/pre-push-trampoline` lines 17-27 on the base and on master ends at `exit 0` on line 27. `hooks/pre-push` lines 88-99 on both shas call `git merge-base --is-ancestor` at line 92.

Lane snapshot. `lane-map.sh --check` printed `LANE_MAP_RC:3`: `openapi.json` owned by `c-743@sat` (`c-743-c002-s162-operator-events-sa-read`). `do_spl_spawn_queue` printed `QUEUE_RC:0`, header `1/84`; no row subject is this plan's ask `d788a371`. `c002-e3ea5f2a-lanes-queue-one-view` is RELEASED, landed 2026-11-29T18:15Z (`/tmp/g732-queue-v02.txt` line 124). `do_check_dist_hygiene` before this section, and again with this section in the worktree, printed `HYGIENE_RC:0`. `git grep -n poll` on the plan hits the prose that records the seven answers. There is no poll block.

### Notes, not defects

N1. No poll block, so check 7 has nothing to parse.

N2. The plan's section 4 snapshot (2026-11-29T13:20Z) names other lane owners and a queue of 91. This run's lane-map and the 84-row queue are a later snapshot. A dated snapshot is not a defect in the plan text.

N3. G9 having no row of this epic (plan lines 175-176) matches spec line 318. The open defect is the unbuilt claim for B-7 and the B-8 review, which would point G9 at work already on master.

## v0.1, sha fb50440b6e7a4025c29e94f037871bd027fc8a64

Verdict: **FAIL**

Sha read: `fb50440b6e7a4025c29e94f037871bd027fc8a64` (plan v0.1, `csi-spl-doc/doc/md/spec-173-build-plan.md`).

`git rev-parse origin/review/c-612-spec173-build-plan` printed that sha. `git cat-file -t` on it printed `commit`. `origin/master` is `286d832e0cee46388bbb646e5d5f87b8e4d2bb10`. Measurement base named by the plan: `e0035eada5da71ff4ee2fa901d3e537a3db992d5`. `git merge-base --is-ancestor` of that base against `origin/master` printed `ancestor_rc=0`. `git merge-base origin/master <plan sha>` printed the same base. `git diff --name-only` of that base against the plan sha printed only `csi-spl-doc/doc/md/spec-173-build-plan.md`.

Spec 173 blob on the base and on `origin/master`: `19ac33d54abea05ff531123e4b6ae52fedd34c60` (both `git rev-parse <sha>:csi-spl-doc/specs/173-multi-project-lifecycle/spec.md`).

Worktree HEAD at review time was `origin/master`. This file is the only write.

## Check 1. Coverage

Command: `git show fb50440b6e7a4025c29e94f037871bd027fc8a64:csi-spl-doc/doc/md/spec-173-build-plan.md | nl -ba | sed -n '124,148p'` and the spec order table `sed -n '308,318p'` on `origin/master`.

Action table lines 124-146, 23 rows (plan line 148: round 1 has 9, round 2 has 7, round 3 has 7). Rulebook line 21 caps a round at 10. Each round is inside that cap.

| gap | rows in the plan | disposition |
|---|---|---|
| G1 | A01, A02, A03, and the pilot A08 | rows |
| G2 | B03, B04 | rows |
| G3 | B05 | row |
| G4 | A06, A07, A08 | rows |
| G5 | B01, B02 | rows |
| G6 | A04, A05, A08 | rows |
| G7 | C01, C02 | rows |
| G8 | C03, C04 | box-side rows; plan line 65 says the hub half is already built |
| G9 | no row | deferred; spec line 318 says parallel, spec 143 B-2..B-9, not this epic. Plan lines 62 and 148. See W8 for the false line-3 citation |
| G10 | B06 | row |
| G11 | C05, C06 | rows |
| G12 | C07 | row |
| G13 | B07 | row |

The seven section-7 questions are in section 6, lines 332-338, each with the rows it decides. There is no poll block (check 7). Plan lines 340-341: rows that need none of the answers are A01, A02, A03 (and A00 once the answers exist).

Out of scope (spec lines 51-60, shown with `nl -ba | sed -n '51,60p'`): specs 143, 171, 074, 108 and 113 are not re-specified; 172 is evaluation only; spec line 59 leaves docs-per-project and the export into a project repo as G12, which is row C07. Plan lines 276-277 reuse the spec 143 B-6b sync path for C02. No row re-opens those specs.

Coverage of the gaps is present. The order of those rows is not (check 2), and one citation used for G9 is false (W8).

## Check 2. Order

Command: the same `nl -ba` extracts, spec lines 312-317 and plan lines 124-146, 155, 190, 195, 238, 315-322.

Spec section 5:

| order | spec line | gaps |
|---|---|---|
| 1 | 312 | G1 |
| 2 | 313 | G4 and G6; one pilot can start |
| 3 | 314 | G5 and G2 |
| 4 | 315 | G3, G10, G13 |
| 5 | 316 | G7 and G8 |
| 6 | 317 | G11 and G12, last |

Plan batches from the action table:

| batch | plan lines | rows | depends |
|---|---|---|---|
| 1.1 | 124-127 | A00, A01 (G1), A02 (G1), A04 (G6) | `-` |
| 1.2 | 128-131 | A03 (G1), A05 (G6), A06 (G4), A07 (G4) | after 1.1 (A03 also A01 and A02) |
| 1.3 | 132, 190 | A08 | after 1.2 |
| 2.1 | 133-136, 195 | B01 (G5), B05 (G3), B06 (G10), B07 (G13) | round 1 |
| 2.2 | 137-138, 209-210 | B02 (G5), B03 (G2) | after 2.1; B02 also B01 and B05 |
| 2.3 | 139 | B04 (G2) | B03 |
| 3.1 | 140-142 | C01 (G7), C03 (G8), C05 (G11) | round 2 |
| 3.2 | 143-145 | C02 (G7), C04 (G8), C07 (G12) | after 3.1 |
| 3.3 | 146 | C06 (G11) | C05 and B04 |

Round 2 waits until A08 has run (plan line 195). That is stricter than the spec and is not a defect.

Migrations: `git grep -n -i -E 'dev and prd|migration'` on the plan sha printed lines 92-93 (`do_rdb_migration_next`, claim the number at work time) and line 238 (C07's conditional column claims a migration and touches `api:store/workspace_repo_put.go`). No line says the migration is on dev and prd before a reader row. Reader depends-on cells: B02 on B01 (line 137), B04 on B03 (line 139), C06 on C05 and B04 (line 146). Plan line 155: a later batch starts when the earlier one has landed. Rulebook lines 94-97: a WUI change is done after deploy-lag on dev then prd; a unit test passes without a deploy; bash, CI and tooling are done when landed on `origin/master`. The brief's check 2 is stricter than that for schema. See W7.

Order fails. Defects W1-W7.

## Check 3. R1, one batch shares no file

Command, run on the named-path lists: `sort /tmp/g732-r1/<batch>.txt | uniq -d` for batches 1.1, 1.2, 1.3, 2.1, 2.2, 2.3, 3.1, 3.2, 3.3.

Printed:

```
batch 1.1 n=14 uniq-d=
batch 1.2 n=14 uniq-d=
batch 1.3 n=1 uniq-d=
batch 2.1 n=12 uniq-d=
batch 2.2 n=6 uniq-d=
batch 2.3 n=1 uniq-d=
batch 3.1 n=7 uniq-d=
batch 3.2 n=8 uniq-d=
batch 3.3 n=1 uniq-d=
```

Named paths (new `NNNN_*.sql` files included; they are not on `origin/master`):

- 1.1: `spec.md`, `operator_repos.go`, `operator_repos_test.go`, `workspace_repo_put.go`, `openapi.json`, `openapi_routes_test.go`, `rls_test.go`, `workspace-repo.inc.sh`, `test-workspace-repo-map.sh`, `test-lane-issue.sh`, `spl-lane-issue.tst.sh`, `spl-repo-profile.func.sh`, `spl-repo-profile.tst.sh`, `project-gate-profile.md`
- 1.2: `workspace-repo-sync.func.sh`, `workspace-repo-sync.tst.sh`, `pre-push-trampoline`, `pre-push`, `pre-push-project.inc.sh`, `test-pre-push-hook.sh`, `test-pre-push-project.sh`, `test-pre-push-non-ff.sh`, `test-pre-push-dev-guide.sh`, `spl-spawn-place.func.sh`, `test-spawn-placement.sh`, `spawn-core.inc.sh`, `test-seed-project-repo.sh`, `test-spawn-seed-size.sh`
- 1.3: `spec-173-pilot.md`
- 2.1: `NNNN_issues_project.sql`, `issues.go`, `openapi.json`, `spl-issue-create.func.sh`, `lane-issue.inc.sh`, `spl-lane-issue.tst.sh`, `test-lane-issue.sh`, `pre-push-project.inc.sh`, `spl-commit-links-check.func.sh`, `spl-commit-links-check.tst.sh`, `test-pre-push-project.sh`, `fleet-rules-index.md`
- 2.2: `spl-issue-create.func.sh`, `lane-issue.inc.sh`, `spl-lane-issue.tst.sh`, `test-lane-issue.sh`, `NNNN_topic_projects.sql`, `openapi.json`
- 2.3: `spool-client.mjs`
- 3.1: `project-ci-scaffold.func.sh`, `project-ci-scaffold.tst.sh`, `project-gate-profile.md`, `spl-deploy-record.func.sh`, `spl-deploy-record.tst.sh`, `NNNN_fleet_lanes_project.sql`, `openapi.json`
- 3.2: `NNNN_repo_ci_runs.sql`, `repo_sync.go`, `openapi.json`, `check-deploy-lag.func.sh`, `check-deploy-lag.tst.sh`, `all.env.yaml`, `spl-doctree-export-md.func.sh`, `doctree-export-private-repo.tst.sh`
- 3.3: `reporting-tabs.mjs`

`uniq -d` is empty inside each batch. Paths shared across batches (openapi.json, the issue-create pair, the pre-push project hook) are different batches, which R1 allows. Plan lines 209-210 state the 2.1/2.2 share. See N2 for paths the lists do not expand.

## Check 4. Cited file:line on the base and on origin/master

Command: `bash /tmp/g732-check4.sh`. Exit `check4_rc=0`. `grep -c 'DRIFT: yes'` printed 0. `grep -c 'DRIFT: no'` printed 44. Header printed `MASTER=286d832e0cee46388bbb646e5d5f87b8e4d2bb10` and `BASE=e0035eada5da71ff4ee2fa901d3e537a3db992d5`.

Re-shown with `git show <sha>:<file> | nl -ba | sed -n`:

- `releases-projects.md:3` is the same status sentence on the base and on `origin/master`: B-1 through B-6 and B-6b are built, then "the rest is not". B-7 is not in that sentence. `DRIFT: no`.
- `releases-projects.md:126` G1 sentence is the same on both shas. `DRIFT: no`.
- `releases-projects.md:270` is `### 7.4 Built (B-7, SPL-5853)` on `origin/master`.
- `releases-projects.md:291` is the B-7 order row, "not landed until B-8 passes", on `origin/master`.
- `all.env.yaml` lines 1017-1024 match on the base and on `286d832e`. Line 1019 is `docs:`. Line 1022 is `private_repos:` on those two shas. On `2fd88c1d` those four cited lines are not the keys (W9).
- Schema directory tail on both shas: `0335_messages_fwd_of.sql`.
- `qto-docs.tsv` line count: base `wc -l` printed 306; `origin/master` `wc -l` printed 307. See N3. The check4 file:line compares did not drift.

The first compare, against `286d832e`, printed `DRIFT: YES` 0 times and `DRIFT: no` 44 times. A re-run of `bash /tmp/g732-check4.sh` against `origin/master` `2fd88c1d3d960948b8897427a1389823b5bfcfb8` printed `check4_rc=0`, `DRIFT: YES` 4 and `DRIFT: no` 40. The four are `all.env.yaml` lines 1022, 1860, 1903 and 1906 (W9). Every other cited line in that script still printed `DRIFT: no`. The plan's reading of line 3 is still false (W8).

## Check 5. Red control, tests, vendor, kind, batch, R7

Command: action table `sed -n '124,146p'` and `grep -n mistral` on that range. Printed two lines, both the phrase "never mistral": plan line 139 (B04) and plan line 146 (C06). No row's vendor is mistral. No row's kind is secret.

Kind table on `origin/master`, `20-spawn-an-agent.md` lines 11-19: specs_and_docs agy/claude; tests claude/agy; simple_coding claude/agy; complex_coding claude/agy; i18n agy/claude. Plan lines 103-109 match that table and name `do_spl_lang_review_gct` for kind i18n. B04 and C06 are `complex_coding`, vendor claude, R7 agy, and they name `do_spl_lang_review_gct`. There is no kind-i18n row.

Every row in lines 124-146 has a kind, a vendor, an R7 reviewer, a red-control cell, and a batch. Coding rows are vendor claude and R7 agy. A00 is specs_and_docs, vendor agy, R7 claude. C03 is simple_coding, vendor claude (backup agy), R7 agy. R7 is never mistral.

A00's red control is `grep -c 'b4765768' spec.md` -> 0. `git grep -c b4765768 origin/master -- csi-spl-doc/specs/173-multi-project-lifecycle/spec.md` printed `grep_rc=1` (no match). That control is red today.

The other red controls are prose of the form "-> test fails", the same shape as the spec 192 plan. A08's control is an ops "seen RED, then GREEN" observation (plan line 132), not a command that fails on this tree today (N4).

## Check 6. R3 live lanes and the queue

Command: `LANE_CHECK_TIMEOUT=180 bash /opt/csi/csi-spl-desk-cron/csi-spl-orc/src/bash/features/spawn-agents/scripts/lane-map.sh --check <35 existing row paths, comma-separated> --agent g-732`. The path list is 35 lines (`wc -l` printed 35), including `openapi.json` (line 1), `spool-client.mjs` (line 34) and `en.json` (line 35). New `NNNN_*.sql` files and other paths that are not blobs on `origin/master` were not in that list.

Printed `lane_map_rc=3`. The only owned line:

`csi-spl-wui/src/utils/spool-client.mjs owned by c-709 c-709-c002-p21-01-wui-entry-spool-client-send-select-lazy (changed in its worktree; no files recorded)`

then `WARN 1 path(s) overlap another live lane` and `FATAL Command 'do_spl_lane_map' failed at line 185 with status 3.` `grep -c 'owned by'` on that stdout printed 1. `openapi.json` and `en.json` were in the list and did not print as owned. The tool also printed a warning that the desk-cron spool binary is older than its sources and was not used. It was not rebuilt.

Queue command: `cd csi-spl-orc && ./run -a do_spl_spawn_queue`. Printed `queue_rc=0` and `INFO 85 queued, 0 placing (fleet main)`. `grep -c -E 'openapi|en.json|spool-client|spec-173|spec173'` on that stdout printed 0.

Ask ids named in plan lines 297-309, count of each in that stdout: `5642e559` 0, `b72f6126` 2, `dea62f8d` 3, `f32876de` 3, `95c7ec7d` 3, `722c2645` 3, `8ccf6c03` 1, `7a371df2` 2, `80c6b45c` 0, `b7d5064d` 1, `4a4e4f2d` 1, `68d1b50b` 0.

One live overlap: `spool-client.mjs`, row B04 (plan line 218). No queued subject in that stdout names a spec 173 row. The plan's own R3 (section 4, lines 279-309, read 2026-11-29T13:20-13:23Z, queue 91) is a different snapshot (N5). Raw lane-map and queue stdout name boxes; those tags are omitted here.

## Check 7. Poll

Command: `git grep -n '^\`\`\`poll'` on `origin/master:csi-spl-doc/doc/md/spec-192-build-plan.md` printed `fence_rc=1`. Spec 192 section 6 title, line 940: `Owner decisions (nothing open)`. Plan lines 18-19: section 6 records the answers and the plan carries no poll. Plan line 324 is the same heading.

`how-to-post.md` line 432: a key is 1 to 8 letters or digits. `poll.mjs` line 50: `const KEY = '[A-Za-z0-9]{1,8}'`. The brief's 3-character cap does not apply: there is no poll block to parse. The seven questions and the rows each decides are in the section 6 table. This check is "no poll block", not a parse failure (N1).

## Check 8. Distribution hygiene

Before this file existed: `cd csi-spl-iac && ./run -a do_check_dist_hygiene` printed `hygiene_rc=0` and `INFO distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/g-732`.

Index sweep, this file in the index: `cd csi-spl-iac && ./run -a do_check_dist_hygiene` printed `hygiene_rc=0` and `INFO distribution-hygiene: clean over the tracked tree of /opt/csi/csi-spl-wt/g-732`.

## Defects

W1. `spec-173-build-plan.md:127` and `:128`. A04 (G6, spec order 2, spec line 313) is batch 1.1 and depends `-`, in parallel with A01 and A02 (the start of G1, spec order 1, spec line 312). A03, the rest of G1, is batch 1.2 (plan line 128) and shares that batch with A05 (G6), A06 (G4) and A07 (G4). G4 and G6 start before G1's last row lands.

W2. `spec-173-build-plan.md:133` through `:136`. B05 (G3), B06 (G10) and B07 (G13) share batch 2.1 with B01 (G5) and depend only on round 1, before G2 (B03, plan line 138, batch 2.2). Spec line 314 is order 3 (G5 and G2). Spec line 315 is order 4 (G3, G10, G13).

W3. `spec-173-build-plan.md:137`. B02 (G5, spec order 3, spec line 314) depends on B05 (G3, spec order 4, spec line 315).

W4. `spec-173-build-plan.md:142`. C05 (G11, spec order 6, spec line 317) is batch 3.1 with C01 (G7) and C03 (G8) and depends on round 2. Spec line 316 is order 5 (G7 and G8), then order 6 last.

W5. `spec-173-build-plan.md:145`. C07 (G12, spec order 6, spec line 317) is batch 3.2 with C02 (the rest of G7) and C04 (the rest of G8). G12 starts before G7 and G8 finish. C06 (plan line 146, batch 3.3) is after that, so the WUI half of G11 is last and the API half C05 is not.

W6. `spec-173-build-plan.md:315` through `:320`. H2 says row A00, batch 1.1, makes the spec carry the owner's answers before any code row lands. The action table lines 124-127 put A01, A02 and A04 in that same batch with depends `-`. H3 says A00, A02 and A04 start anyway, and A03 is the only row that waits on A01. That does not serve "fold them into the spec first".

W7. `spec-173-build-plan.md:92`, `:93`, `:155` and `:238`. The brief's check 2 requires migrations on dev and prd before the rows that read them. The plan claims a migration number at work time and starts the next batch when the earlier one has landed. Reader rows name the writer row (lines 137, 139, 146) and do not name a dev-and-prd gate. Rulebook lines 94-97 do not add that gate for a unit-tested schema change. The brief does. A08's prd registration (plan lines 321-322) is an owner-go note, not this gate.

W8. `spec-173-build-plan.md:62`. The cell says `releases-projects.md:3` shows B-1..B-7 and B-6b built. Line 3 on the base and on `origin/master` lists B-1..B-6 and B-6b, then "the rest is not". B-7 is not in that sentence (`DRIFT: no`, check 4). Heading line 270 says Built (B-7). Order-table line 291 says not landed until B-8. G9 staying out of this epic is what spec line 318 says. The defect is the false citation, not a missing row.

W9. `spec-173-build-plan.md:85` and `:87`. The plan cites `cnf:1903` (`repo_web_url`), `cnf:1906` (`repo_help_path`), `cnf:1860` (`landed_repos`) and `cnf:1022` (`docs.private_repos`). Those lines match the base and `286d832e`. On `2fd88c1d`, `git grep -n` puts the same keys at lines 1911, 1914, 1868 and 1030. The keys moved by eight lines. The line numbers the plan cites are not those keys on current `origin/master`.

## Notes

N1. No poll block, so nothing fails to parse, and the 3-character key cap is moot. how-to-post.md line 432 and poll.mjs line 50 allow keys of 1 to 8. Section 6 already records the seven answers. Re-asking them is outside this seat.

N2. The R1 lists do not expand every path the rows name. B01 (plan line 133) names a project filter on the issue list and does not name that handler file; batch 2.1 lists `issues.go` and `openapi.json`. Batch 2.3 lists only `spool-client.mjs`; plan line 139 names 19 locales and plan line 218 names `wui:utils/spool-client*.mjs`. C07 (plan line 238) may touch `api:store/workspace_repo_put.go`, which is not in the batch 3.2 list. Cross-batch shares are allowed. The empty `uniq -d` covers the named lists only.

N3. Plan line 87 says `qto-docs.tsv` is 306 lines and `cnf:1022` is `docs.private_repos`. Base `wc -l` printed 306. `286d832e` and `2fd88c1d` each printed 307. Line 1022 is `private_repos:` under `docs:` (line 1019) on the base and on `286d832e`. On `2fd88c1d` the key is line 1030 (W9). The whole-file count grew by one line and did not grow again.

N4. A08 (plan line 132) red control is an observation in the pilot repo (seen red, then green), not a command that fails on this tree today.

N5. This seat's R3 does not reproduce the plan's section 4 snapshot. Plan lines 285-291 say `openapi.json` is held by c-593 and `en.json` by g-392, and line 297 says the queue had 91 rows at 13:22Z. This run: 35 existing paths, status 3, only `spool-client.mjs` held by c-709 (`c-709-c002-p21-01-wui-entry-spool-client-send-select-lazy`); queue 85, and no subject names spec 173. Three ask ids from lines 297-309 printed 0 times (`5642e559`, `80c6b45c`, `68d1b50b`). A dated snapshot going stale is not a defect in the plan text. Placement still re-checks.

N6. Spec line 344 recommends "operator only until a pilot has run". The recorded answer (plan line 337) is operator and dispatcher only. The plan follows the recorded answer.

N7. Consensus lines 343-348 still name seat `c002-spec173-build-claude-panel-seat`, vendor "per placement", sha v0.1 pending. This seat replaces that slug.

N8. Plan lines 313-314 say epic SPL-5152 reads done and should be reopened before the row issues are filed. This seat did not read the hub. The holder checks that. It is not a defect in the plan text.

N9. `lane-map.sh --check` of this path printed status 4 before the first write, and again before this correction (`lane_rc=4`, `grep -c 'owned by'` printed 0). No live lane lists the path. The second run names eleven lanes that record no files (c-086, c-370, c-375, c-385, c-401, c-413, c-448, c-936, g-270, g-415, g-437), so the tool does not call the path free. None of those slugs is this plan. The brief names this path as the one write.
