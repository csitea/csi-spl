# Plan: Disk Upkeep Gets One Home (`csi-spl-utl`)

**Spec**: `csi-spl-doc/specs/011-spool-project-refactor` · **Epic**: `SPL-2380` · **Issue**: `SPL-10009`
**Baseline**: `origin/master` at `d3457e49cd` (2026-12-30) · **Scope**: Plan only (no code, cron, or test changes here)

---

## 1. Inventory on `origin/master`

### 1.1 Commands Used to Find Files and Callers

```bash
git grep -nE "box-disk-sweep|box_disk_sweep|check-disk-headroom|check_disk_headroom|ci-disk-guard|disk-top-writers"
git grep -nE "tmp-stale-sweep|tmp_stale_sweep|tmp-scratch-sweep|tmp_scratch_sweep|wt-dead-sweep|wt_dead_sweep|journal-sweep|log-sweep|run-log-sweep|runner-sweep"
git grep -nE "do_sweep_|do_box_disk_|do_disk_|do_prune_old_stores|do_prune_go_build_cache|do_prune_docker_images|do_spl_session_prune"
git grep -nE "^(do_prune_|do_spl_session_prune|do_gh_runner_dirs_sweep|do_box_disk_|do_disk_|do_sweep_|do_check_disk_headroom|do_tmp_|do_wt_dead_sweep)" -- 'csi-spl-orc/src/bash/run/' 'csi-spl-utl/src/bash/run/'
git grep -nE "csi-spl-utl|utl/" -- 'csi-spl-orc/' 'csi-spl-iac/' '.github/'
```

### 1.2 Already in `csi-spl-utl`

| Area | Files in `csi-spl-utl` | Callers |
|---|---|---|
| Box disk guard cron | `run/box-disk-guard-install.func.sh` (`do_box_disk_guard_install`), `tests/box-disk-guard.tst.sh` | Operator / box setup; installs `# csi-spl:disk-headroom`, `# csi-spl:box-disk-sweep`, `# csi-spl:disk-growth` |
| Disk growth & sizes | `run/box-disk-inventory.func.sh`, `scripts/box-disk-inventory.sh`, `run/disk-crossing-sizes.func.sh`, `scripts/disk-crossing-sizes.sh`, `tests/disk-crossing-sizes.tst.sh`, `scripts/disk-growers.sh` | `do_box_disk_guard_install` (`disk-growth` daily cron); `csi-spl-orc/src/bash/scripts/check-disk-headroom.sh` calls `disk-growers.sh` and `disk-crossing-sizes.sh` |
| Journald & logrotate | `run/disk-journal-cap.func.sh`, `tests/disk-journal-cap.tst.sh`, `run/fleet-logrotate-install.func.sh`, `tests/fleet-logrotate.tst.sh` | Box setup; `fleet-logrotate-install.func.sh` rotates `.cache/csi-spl/tmp-scratch-sweep.log` and `box-disk-sweep/box-disk-sweep.log` |
| Docker volumes | `run/docker-volume-prune.func.sh`, `tests/docker-volume-prune.tst.sh`, `run/docker-test-container-prune.func.sh`, `tests/docker-test-container-prune.tst.sh` | Reliability checks / `prune-docker-images.sh` |
| Workdirs & scratch sweeps | `run/sweep-workdirs.func.sh`, `scripts/workdir-sweep.sh`, `run/sweep-seat-scratch.func.sh`, `tests/seat-scratch-sweep.tst.sh`, `run/sweep-go-modcache.func.sh`, `scripts/go-modcache-sweep.sh`, `tests/go-modcache-sweep.tst.sh`, `run/sweep-home-review-scratch.func.sh`, `scripts/home-review-scratch-sweep.sh`, `tests/home-review-scratch-sweep.tst.sh`, `run/sweep-playwright-artifacts.func.sh`, `scripts/playwright-artifacts-sweep.sh`, `tests/playwright-artifacts-sweep.tst.sh`, `run/sweep-review-worktrees.func.sh`, `scripts/review-worktree-sweep.sh`, `tests/review-worktree-sweep.tst.sh`, `run/sweep-tmp-worktrees.func.sh`, `run/prune-old-stores.func.sh`, `scripts/old-stores-prune.sh`, `tests/old-stores-prune.tst.sh` | `box-disk-sweep.sh` calls `do_sweep_workdirs` and `do_sweep_seat_scratch`; `spawn-agents` tests (`test-agent-id-retire-worktree.sh`, `test-lane-scratch-reap.sh`, `test-tmp-unproven-reap.sh`, `lane-wt-root.tst.sh`); `workdir-sweep.tst.sh` is still in `csi-spl-orc/src/bash/tests/` |

### 1.3 In `csi-spl-orc` — What Moves vs What Stays

#### Moves to `csi-spl-utl`

| Group | `csi-spl-orc/src/bash/` files (LOC) | Callers & cross-module links |
|---|---|---|
| Box disk sweep orchestrator | `run/box-disk-sweep.func.sh` (50), `run/box-disk-sweep-install-cron.func.sh` (59), `scripts/box-disk-sweep.sh` (360), `scripts/disk-top-writers.sh` (77), `tests/box-disk-sweep.tst.sh` (521) | `# csi-spl:box-disk-sweep` cron (via `box-disk-guard-install.func.sh` and `box-disk-sweep-install-cron.func.sh`); `orc-shard-weights.txt:49`; docs (`devops-guide.md`, `system-guide.md`, `incident-runbook.md`, `developer-guide.md`, `runbook-orchestrator.md`, `runbook-dispatcher.md`) |
| Disk headroom alert | `run/check-disk-headroom.func.sh` (26), `run/check-disk-headroom-install-cron.func.sh` (62), `scripts/check-disk-headroom.sh` (194), `tests/check-disk-headroom.tst.sh` (230) | `# csi-spl:disk-headroom` cron (via `box-disk-guard-install.func.sh` and `check-disk-headroom-install-cron.func.sh`); calls `csi-spl-utl/src/bash/scripts/{disk-growers,disk-crossing-sizes}.sh`; `orc-shard-weights.txt:86`; `box-stats-cron.tst.sh:592` |
| Box log/journal/runner sweeps | `scripts/journal-sweep.sh` (104), `tests/journal-sweep.tst.sh` (117), `scripts/log-sweep.sh` (77), `scripts/run-log-sweep.sh` (65), `tests/run-log-sweep.tst.sh` (165), `scripts/runner-sweep.sh` (211), `tests/runner-sweep.tst.sh` (177) | Called by `box-disk-sweep.sh` steps `journal`, `logs`, `runlogs`, `runners`; `disk-journal-cap.func.sh` references `journal-sweep.sh` |
| `/tmp` & `/var/tmp` sweeps | `run/tmp-stale-sweep.func.sh` (21), `scripts/tmp-stale-sweep.sh` (169), `run/tmp-scratch-sweep.func.sh` (37), `run/tmp-scratch-sweep-install-cron.func.sh` (50), `scripts/tmp-scratch-sweep.sh` (217), `tests/tmp-scratch-sweep.tst.sh` (277) | `tmp-stale-sweep.sh` called by `box-disk-sweep.sh` (`tmp`, `vartmp`); `do_tmp_scratch_sweep_install_cron` called by `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml:72` and tested by `csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh:451-491`; `orc-shard-weights.txt:857` |
| Dead worktree & workdir tests | `run/wt-dead-sweep.func.sh` (21), `scripts/wt-dead-sweep.sh` (212), `tests/wt-dead-sweep-landed-by-patch.tst.sh` (97), `tests/wt-dead-sweep-stale-dirs.tst.sh` (88), `tests/wt-dirty-salvage.tst.sh` (144), `tests/workdir-sweep.tst.sh` (492) | `wt-dead-sweep.sh` called by `box-disk-sweep.sh` (`worktrees`); `workdir-sweep.tst.sh` tests `csi-spl-utl/src/bash/scripts/workdir-sweep.sh` |
| Docker prune | `run/prune-docker-images.func.sh` (20), `run/prune-docker-images-install-cron.func.sh` (47), `scripts/prune-docker-images.sh` (318), `tests/prune-docker-images.tst.sh` (299) | `# csi-spl:docker-prune` weekly cron; `box-disk-sweep.sh` (`docker` step); `cron-tagged-line.tst.sh:130,157`; `orc-shard-weights.txt:363` |
| Go build-cache prune | `run/prune-go-build-cache.func.sh` (718), `run/setup-go-cache-prune-cron.func.sh` (61), `scripts/prune-go-build-cache-cron.sh` (49), `tests/prune-go-build-cache.tst.sh` (789) | `# csi-spl:go-cache-prune` 5-min cron; `box-disk-sweep.sh` (`go` step); `box-stats-cron.tst.sh:591`; `orc-shard-weights.txt:364` |
| Deregistered runner dir sweep | `run/gh-runner-dirs-sweep.func.sh` (155), `tests/gh-runner-dirs-sweep.tst.sh` (143) | Manual box disk cleanup (`do_gh_runner_dirs_sweep`); `orc-shard-weights.txt:240` |

#### Stays in `csi-spl-orc` (and why)

| Component | Files | Why it stays |
|---|---|---|
| CI runner pre-flight guard | `scripts/ci-disk-guard.sh` (67), `tests/ci-disk-guard.tst.sh` (163) | CI workflow gate called directly by `.github/workflows/10_ci-quality.yml` (6 lines: 405, 572, 593, 1070, 1420, 1708) before cache restore; not host upkeep. |
| Session transcript prune | `run/spl-session-prune.func.sh` (19), `scripts/spl-session-prune.sh` (250), `tests/spl-session-prune.tst.sh` (153) | Reads `spawn-agents` agent records and `~/.claude/sessions/*.json` to avoid pruning restorable agent sessions; tightly coupled to `spawn-agents`. `box-disk-sweep.sh` invokes it via `$orc/src/bash/scripts/spl-session-prune.sh`. |
| Shared `orc` lib helpers | `lib/bash/funcs/{cron-tagged-line,spl-run-paths,spl-desk-cron-lock,spl-desk-cron-checkout,spl-desk-box,spl-box-disk}.func.sh`, `run/setup-box-stats-cron.func.sh` | Shared across `orc`, `iac`, and `utl` (`do_spl_box_pick` also reads `spl-box-disk.func.sh`). `utl` already sources `orc/lib/bash/funcs/` where needed. |
| Non-disk `*-sweep` actions | `spl-issue-stale-sweep`, `spl-lane-landed-sweep`, `spl-owner-ask-sweep-enqueue`, `spl-registry-dead-sweep`, `spl-responder-sweep`, `spl-unanswered-sweep*`, `tf-sweep-steps` | Spool issue, topic, registry, and Terraform sweeps — not disk upkeep. |
| `box-crons.manifest` | `cnf/box-crons/box-crons.manifest` | Contains no disk upkeep rows; disk crons live in `do_box_disk_guard_install` and the dedicated `*_install_cron` actions. |

---

## 2. Migration Jobs (~200 Changed Lines Each)

Note on line counts: `git mv` preserves history with ~0 diff lines; the ~200-line budget per job measures **changed/added/deleted lines** in callers, shims, path lookups, tests, shard weights, and docs. Every moved test in `csi-spl-utl/src/bash/tests/` is automatically picked up by `csi-spl-iac/src/bash/tests/utl-suite.tst.sh`.

### Job 1: Move `workdir-sweep.tst.sh` and `wt-dead-sweep` into `csi-spl-utl`
- **Waits for**: nothing (first job).
- **Files**:
  - `git mv csi-spl-orc/src/bash/tests/workdir-sweep.tst.sh csi-spl-utl/src/bash/tests/workdir-sweep.tst.sh` (update `UTL` path)
  - `git mv` `wt-dead-sweep.{func,}.sh` + `wt-dead-sweep-{landed-by-patch,stale-dirs}.tst.sh` + `wt-dirty-salvage.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Thin shim at `csi-spl-orc/src/bash/scripts/wt-dead-sweep.sh` (`exec bash "$orc/../csi-spl-utl/src/bash/scripts/wt-dead-sweep.sh" "$@"`)
  - Update `orc-shard-weights.txt` (remove `workdir-sweep.tst.sh` if listed)
- **Red test**: Run `bash csi-spl-iac/src/bash/tests/utl-suite.tst.sh` — fails before the `UTL` / `PROJ_ROOT` path updates inside the moved tests, passes after.
- **Cron impact & rollback**: No cron calls `wt-dead-sweep.sh` directly (`box-disk-sweep.sh` calls it via the shim). Rollback: `git revert <sha>`.

### Job 2: Move `journal-sweep`, `log-sweep`, `run-log-sweep`, `runner-sweep`, `gh-runner-dirs-sweep`
- **Waits for**: Job 1 (establishes `utl` sweep test pattern).
- **Files**:
  - `git mv` `journal-sweep.sh`, `log-sweep.sh`, `run-log-sweep.sh`, `runner-sweep.sh` and their `.tst.sh` files to `csi-spl-utl/src/bash/{scripts,tests}/`
  - `git mv` `gh-runner-dirs-sweep.func.sh` + `.tst.sh` to `csi-spl-utl/src/bash/{run,tests}/`
  - Thin shims in `csi-spl-orc/src/bash/scripts/{journal,log,run-log,runner}-sweep.sh` forwarding to `csi-spl-utl`
  - Update `csi-spl-orc/src/bash/tests/orc-shard-weights.txt` (drop `gh-runner-dirs-sweep.tst.sh`) and `csi-spl-utl/src/bash/run/disk-journal-cap.func.sh` comment
- **Red test**: `bash csi-spl-iac/src/bash/tests/utl-suite.tst.sh` fails if `PROJ_ROOT` or script paths in the 4 moved `.tst.sh` files still point to `orc`, passes once updated.
- **Cron impact & rollback**: `box-disk-sweep.sh` on all 3 boxes reaches the scripts through the `orc` shims. Rollback: `git revert <sha>`.

### Job 3: Move `tmp-stale-sweep` and `tmp-scratch-sweep` (+ satellite caller)
- **Waits for**: Job 2.
- **Files**:
  - `git mv` `tmp-stale-sweep.{func,}.sh` and `tmp-scratch-sweep{.func,-install-cron.func,}.sh` + `tmp-scratch-sweep.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Update `tmp-scratch-sweep-install-cron.func.sh` to source `cron-tagged-line.func.sh` / `spl-run-paths.func.sh` from `orc/lib/bash/funcs/`
  - Thin shims at `csi-spl-orc/src/bash/scripts/{tmp-stale-sweep,tmp-scratch-sweep}.sh`
  - Update `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml:72` (`dir: csi-spl-utl`) and `csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh:451-491`
  - Update `orc-shard-weights.txt` (drop `tmp-scratch-sweep.tst.sh`)
- **Red test**: `bash csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh` fails on case 17 while `main.yml` and the test disagree on `csi-spl-orc` vs `csi-spl-utl`; passes when both point to `csi-spl-utl`.
- **Cron impact & rollback**: Installed `# csi-spl:tmp-scratch-sweep` lines on the boxes point to `csi-spl-orc/src/bash/scripts/tmp-scratch-sweep.sh` and keep running via the shim until re-installed from `csi-spl-utl`. Rollback: `git revert <sha>`.

### Job 4: Move `prune-docker-images` into `csi-spl-utl`
- **Waits for**: Job 3.
- **Files**:
  - `git mv` `prune-docker-images{.func,-install-cron.func,}.sh` + `prune-docker-images.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Thin shim at `csi-spl-orc/src/bash/scripts/prune-docker-images.sh`
  - Update `csi-spl-orc/src/bash/tests/cron-tagged-line.tst.sh:130,157` (point to `csi-spl-utl` or test `orc` cron installer) and `orc-shard-weights.txt` (drop `prune-docker-images.tst.sh`)
- **Red test**: `bash csi-spl-orc/src/bash/tests/cron-tagged-line.tst.sh` fails on case 8 if `prune-docker-images-install-cron.func.sh` path is not updated, passes once updated.
- **Cron impact & rollback**: Installed `# csi-spl:docker-prune` weekly cron lines keep working via the `orc` shim until re-installed from `csi-spl-utl`. Rollback: `git revert <sha>`.

### Job 5: Move `prune-go-build-cache` and `setup-go-cache-prune-cron` into `csi-spl-utl`
- **Waits for**: Job 4.
- **Files**:
  - `git mv` `prune-go-build-cache.func.sh`, `setup-go-cache-prune-cron.func.sh`, `prune-go-build-cache-cron.sh`, `prune-go-build-cache.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Update `prune-go-build-cache-cron.sh` (`cd "$UTL_ROOT"`), `setup-go-cache-prune-cron.func.sh` (source `orc` shared libs, emit `$src/$SPL_ORG_APP-utl/src/bash/scripts/prune-go-build-cache-cron.sh`)
  - Thin shim at `csi-spl-orc/src/bash/scripts/prune-go-build-cache-cron.sh`
  - Update `csi-spl-orc/src/bash/tests/box-stats-cron.tst.sh:591` and `orc-shard-weights.txt` (drop `prune-go-build-cache.tst.sh`)
- **Red test**: `bash csi-spl-utl/src/bash/tests/prune-go-build-cache.tst.sh` fails while `prune-go-build-cache-cron.sh` / `setup-go-cache-prune-cron.func.sh` still reference `csi-spl-orc` paths; passes once updated.
- **Cron impact & rollback**: Installed `# csi-spl:go-cache-prune` 5-min cron lines on the 3 boxes call `orc/src/bash/scripts/prune-go-build-cache-cron.sh` and keep working via the shim. Rollback: `git revert <sha>`.

### Job 6: Move `check-disk-headroom` into `csi-spl-utl`
- **Waits for**: Jobs 1–5.
- **Files**:
  - `git mv` `check-disk-headroom{.func,-install-cron.func,}.sh` + `check-disk-headroom.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Update `check-disk-headroom.sh` (`UTL` root, source `spl-box-disk.func.sh` and `spool-env.inc.sh` / `spool-fleet.inc.sh` from `$UTL/../$app-orc`, call `disk-growers.sh` and `disk-crossing-sizes.sh` from `$UTL/src/bash/scripts/`)
  - Update `check-disk-headroom-install-cron.func.sh` (emit `$src/$SPL_ORG_APP-utl/src/bash/scripts/check-disk-headroom.sh`)
  - Thin shim at `csi-spl-orc/src/bash/scripts/check-disk-headroom.sh`
  - Update `orc/src/bash/tests/box-stats-cron.tst.sh:592` and `orc-shard-weights.txt` (drop `check-disk-headroom.tst.sh`)
- **Red test**: `bash csi-spl-utl/src/bash/tests/check-disk-headroom.tst.sh` fails before updating `UTL`/`ORC` path resolution inside `check-disk-headroom.sh`, passes after.
- **Cron impact & rollback**: Installed `# csi-spl:disk-headroom` 15-min cron lines on the 3 boxes call `orc/src/bash/scripts/check-disk-headroom.sh` and keep working via the shim. Rollback: `git revert <sha>`.

### Job 7: Move `box-disk-sweep` and `disk-top-writers` into `csi-spl-utl`
- **Waits for**: Jobs 1–6 (all step scripts now live in `csi-spl-utl` except `spl-session-prune.sh`).
- **Files**:
  - `git mv` `box-disk-sweep{.func,-install-cron.func,}.sh`, `disk-top-writers.sh`, `box-disk-sweep.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - Update `box-disk-sweep.sh` (`utl` as primary root, `orc="${BOX_SWEEP_ORC:-$utl/../csi-spl-orc}"`, call `do_prune_go_build_cache` in `$utl`, `spl-session-prune.sh` in `$orc`, and all other step scripts in `$utl/src/bash/scripts/`)
  - Update `box-disk-sweep-install-cron.func.sh` (emit `csi-spl-utl/src/bash/scripts/box-disk-sweep.sh`)
  - Thin shim at `csi-spl-orc/src/bash/scripts/box-disk-sweep.sh`
  - Update `orc-shard-weights.txt` (drop `box-disk-sweep.tst.sh`)
- **Red test**: `bash csi-spl-utl/src/bash/tests/box-disk-sweep.tst.sh` fails while `box-disk-sweep.sh` invokes `do_prune_go_build_cache` from `$orc` instead of `$utl`; passes after.
- **Cron impact & rollback**: Installed `# csi-spl:box-disk-sweep` 15-min cron lines on the 3 boxes keep working via the `orc` shim. Rollback: `git revert <sha>`.

### Job 8: Switch `box-disk-guard-install` to `csi-spl-utl` paths + update docs
- **Waits for**: Jobs 6 and 7.
- **Files**:
  - `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`: update `disk_guard_lines()` and pre-flight `-x` check to point `disk-headroom` and `box-disk-sweep` at `$desk/$app-utl/src/bash/scripts/check-disk-headroom.sh` and `$src/$app-utl/src/bash/scripts/box-disk-sweep.sh`
  - `csi-spl-utl/src/bash/tests/box-disk-guard.tst.sh`: update expected lines and fixture paths
  - Docs: `csi-spl-doc/doc/md/guides/{devops-guide,incident-runbook,system-guide}.md`, `csi-spl-doc/doc/md/developer-guide.md` (via Qto export where applicable), `csi-spl-doc/doc/md/cron-no-stack.md`
- **Red test**: `bash csi-spl-utl/src/bash/tests/box-disk-guard.tst.sh` fails if `box-disk-guard-install.func.sh` still emits `csi-spl-orc` paths; passes when updated.
- **Rollout & rollback**: Operator runs `cd csi-spl-utl && DRY_RUN=0 ./run -a do_box_disk_guard_install` (and `do_tmp_scratch_sweep_install_cron`, `do_prune_docker_images_install_cron`, `do_setup_go_cache_prune_cron`) on each of the 3 fleet boxes. Until a box is updated, its old crontab line still works via the `orc` shims. Rollback: `git revert <sha>` and re-run `DRY_RUN=0 ./run -a do_box_disk_guard_install`.

### Job 9: Remove `csi-spl-orc` compat shims (after all 3 boxes' crontabs are updated)
- **Waits for**: Job 8 landed AND `cd csi-spl-utl && ./run -a do_box_disk_guard_install --check` green on all 3 boxes (plus `tmp-scratch-sweep`, `docker-prune`, `go-cache-prune` cron lines verified on `csi-spl-utl`).
- **Files**:
  - `git rm` the compat shims in `csi-spl-orc/src/bash/scripts/{box-disk-sweep,check-disk-headroom,journal-sweep,log-sweep,run-log-sweep,runner-sweep,tmp-stale-sweep,tmp-scratch-sweep,wt-dead-sweep,prune-docker-images,prune-go-build-cache-cron}.sh`
  - Update `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh:25` example comment
- **Red test**: Pre-push lint (`do_check_pre_push_lint`) and `bash csi-spl-iac/src/bash/tests/run-all-tests.sh` + `bash csi-spl-orc/src/bash/tests/run-all-tests.sh` pass with zero broken references to the removed shims.
- **Cron impact & rollback**: Safe only after all 3 boxes' crontabs point to `csi-spl-utl`. Rollback: `git revert <sha>` restores all shims immediately.

---

## 3. Open Issues and Live Lanes Touching These Files

### 3.1 Open Issues (`do_spl_issue_list`, `ENV=prd TENANT_ID=t1`, 448 open issues queried)

| Issue | Status | Overlap with disk upkeep files |
|---|---|---|
| `SPL-10009` | `wip` | This planning lane (`csi-spl-doc/specs/011-spool-project-refactor`). |
| `SPL-8009` | `todo` | `[207 T17] utl: name explicit zone on box-disk-guard daily inventory cron` — edits `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh` and `box-disk-guard.tst.sh` (conflicts with Job 8 if concurrent). |
| `SPL-7990` | `todo` | `[207 T13] utl: pin TZ=UTC in playwright-artifacts-sweep test and utl test invocations` — edits `csi-spl-utl/src/bash/tests/playwright-artifacts-sweep.tst.sh`. |
| `SPL-9634` | `todo` | Reports disk growth and which processes use the machine, and restarts on a plan — installs `disk-growth` cron (`do_box_disk_guard_install`) on the target box. |
| `SPL-9826` | `blocked` | Old review copies of the repository take 19.4 GB and nothing removes them — review worktree cleanup (`sweep-review-worktrees.func.sh` / `review-worktree-sweep.sh`). |

### 3.2 Live Lanes (`lane-map.sh --check`)

- `lane-map.sh --check csi-spl-doc/specs/011-spool-project-refactor/disk-upkeep-one-home-plan.md,csi-spl-orc/src/bash/scripts/box-disk-sweep.sh,csi-spl-orc/src/bash/scripts/check-disk-headroom.sh,csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh --agent a-581` exited `4`: **no live lane lists any of these files**.
- Six live lanes on peer boxes recorded no file lists (`c-096`, `c-099`, `c-101`, `c-102`, `c-704`, `c-719`); none of their branch slugs name disk upkeep.
