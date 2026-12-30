# Plan: Disk Upkeep Gets One Home (`csi-spl-utl`)

**Spec**: `csi-spl-doc/specs/011-spool-project-refactor` · **Epic**: `SPL-2380` · **Issue**: `SPL-10009`
**Baseline**: `origin/master` at `8b6bd642cd` (2026-12-30) · **Scope**: Plan only (no code, cron, or test changes here)

---

## 1. Inventory on `origin/master`

### 1.1 Commands Used to Find Files and Callers

```bash
git grep -nE "box-disk-sweep|box_disk_sweep|check-disk-headroom|check_disk_headroom|ci-disk-guard|disk-top-writers"
git grep -nE "tmp-stale-sweep|tmp_stale_sweep|tmp-scratch-sweep|tmp_scratch_sweep|wt-dead-sweep|wt_dead_sweep|wt-dirty-salvage|journal-sweep|log-sweep|run-log-sweep|runner-sweep"
git grep -nE "do_sweep_|do_box_disk_|do_disk_|do_prune_old_stores|do_prune_go_build_cache|do_prune_docker_images|do_spl_session_prune"
git grep -nE "^(do_prune_|do_spl_session_prune|do_gh_runner_dirs_sweep|do_box_disk_|do_disk_|do_sweep_|do_check_disk_headroom|do_tmp_|do_wt_dead_sweep)" -- 'csi-spl-orc/src/bash/run/' 'csi-spl-utl/src/bash/run/'
git grep -nE 'do_(box_disk_sweep|check_disk_headroom|tmp_stale_sweep|tmp_scratch_sweep|wt_dead_sweep|gh_runner_dirs_sweep|prune_docker_images|prune_go_build_cache|setup_go_cache_prune_cron)' -- 'csi-spl-doc/doc/md/guides'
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
| Box disk sweep orchestrator | `run/box-disk-sweep.func.sh` (50), `run/box-disk-sweep-install-cron.func.sh` (59), `scripts/box-disk-sweep.sh` (360), `scripts/disk-top-writers.sh` (77), `tests/box-disk-sweep.tst.sh` (521) | `# csi-spl:box-disk-sweep` cron (via `box-disk-guard-install.func.sh` and `box-disk-sweep-install-cron.func.sh`); `cron-tagged-line.tst.sh:129,142,147,152,256`; `orc-shard-weights.txt:49`; docs (`devops-guide.md:896`, `incident-runbook.md:225,361`, `operations-and-maintenance-guide.md:125,132`, `system-guide.md`, `developer-guide.md`, `runbook-orchestrator.md`, `runbook-dispatcher.md`) |
| Disk headroom alert | `run/check-disk-headroom.func.sh` (26), `run/check-disk-headroom-install-cron.func.sh` (62), `scripts/check-disk-headroom.sh` (194), `tests/check-disk-headroom.tst.sh` (230) | `# csi-spl:disk-headroom` cron (via `box-disk-guard-install.func.sh` and `check-disk-headroom-install-cron.func.sh`); `csi-spl-cnf/csi-spl/all.env.yaml:1467-1470` (`exec_allow.disk-headroom`, rendered in `dev.env.json:950` and `prd.env.json:929`); `box-name-from-cnf.tst.sh:76`; `box-stats-cron.tst.sh:581,592`; `orc-shard-weights.txt:86`; docs (`incident-runbook.md:197`, `installation-and-configuration-guide.md:454`) |
| Box log/journal/runner sweeps | `scripts/journal-sweep.sh` (104), `tests/journal-sweep.tst.sh` (117), `scripts/log-sweep.sh` (77), `scripts/run-log-sweep.sh` (65), `tests/run-log-sweep.tst.sh` (165), `scripts/runner-sweep.sh` (211), `tests/runner-sweep.tst.sh` (177) | Called by `box-disk-sweep.sh` steps `journal`, `logs`, `runlogs`, `runners`; `disk-journal-cap.func.sh` references `journal-sweep.sh` |
| `/tmp` & `/var/tmp` sweeps | `run/tmp-stale-sweep.func.sh` (21), `scripts/tmp-stale-sweep.sh` (169), `run/tmp-scratch-sweep.func.sh` (37), `run/tmp-scratch-sweep-install-cron.func.sh` (50), `scripts/tmp-scratch-sweep.sh` (217), `tests/tmp-scratch-sweep.tst.sh` (277) | `tmp-stale-sweep.sh` called by `box-disk-sweep.sh` (`tmp`, `vartmp`); `do_tmp_scratch_sweep_install_cron` called by `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml:72` and tested by `csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh:451-491`; `cron-tagged-line.tst.sh:131,162`; `orc-shard-weights.txt:857`; docs (`incident-runbook.md:259,280,288`, `installation-and-configuration-guide.md:453`, `operations-and-maintenance-guide.md:83,90,97,104`) |
| Dead worktree & workdir tests | `run/wt-dead-sweep.func.sh` (21), `scripts/wt-dead-sweep.sh` (212), `scripts/wt-dirty-salvage.inc.sh` (162), `tests/wt-dead-sweep-landed-by-patch.tst.sh` (97), `tests/wt-dead-sweep-stale-dirs.tst.sh` (88), `tests/wt-dirty-salvage.tst.sh` (144), `tests/workdir-sweep.tst.sh` (492) | `wt-dead-sweep.sh` called by `box-disk-sweep.sh` (`worktrees`); `workdir-sweep.tst.sh` tests `csi-spl-utl/src/bash/scripts/workdir-sweep.sh`; docs (`incident-runbook.md:304,314`, `operations-and-maintenance-guide.md:111,118`) |
| Docker prune | `run/prune-docker-images.func.sh` (20), `run/prune-docker-images-install-cron.func.sh` (47), `scripts/prune-docker-images.sh` (318), `tests/prune-docker-images.tst.sh` (299) | `# csi-spl:docker-prune` weekly cron; `box-disk-sweep.sh` (`docker` step); `cron-tagged-line.tst.sh:130,157`; `orc-shard-weights.txt:363`; docs (`incident-runbook.md:322`) |
| Go build-cache prune | `run/prune-go-build-cache.func.sh` (718), `run/setup-go-cache-prune-cron.func.sh` (61), `scripts/prune-go-build-cache-cron.sh` (49), `tests/prune-go-build-cache.tst.sh` (789) | `# csi-spl:go-cache-prune` 5-min cron (also invokes `do_spl_box_programs_build` in `csi-spl-orc`, SPL-9839); `box-disk-sweep.sh` (`go` step); `box-stats-cron.tst.sh:582,591`; `orc-shard-weights.txt:364` |
| Deregistered runner dir sweep | `run/gh-runner-dirs-sweep.func.sh` (155), `tests/gh-runner-dirs-sweep.tst.sh` (143) | Manual box disk cleanup (`do_gh_runner_dirs_sweep`); `orc-shard-weights.txt:240`; docs (`devops-guide.md:814,817`) |

#### Stays in `csi-spl-orc` (and why)

| Component | Files | Why it stays |
|---|---|---|
| CI runner pre-flight guard | `scripts/ci-disk-guard.sh` (67), `tests/ci-disk-guard.tst.sh` (163) | CI workflow gate called directly by `.github/workflows/10_ci-quality.yml` (6 lines: 405, 572, 593, 1070, 1420, 1708) before cache restore; not host upkeep. |
| Session transcript prune | `run/spl-session-prune.func.sh` (19), `scripts/spl-session-prune.sh` (250), `tests/spl-session-prune.tst.sh` (153) | Reads `spawn-agents` agent records and `~/.claude/sessions/*.json` to avoid pruning restorable agent sessions; tightly coupled to `spawn-agents`. `box-disk-sweep.sh` invokes it via `$orc/src/bash/scripts/spl-session-prune.sh`. |
| Box program build on cron tick | `run/spl-box-programs-build.func.sh` (`do_spl_box_programs_build`, SPL-9839) | Builds `csi-spl-orc` checkout binaries on the 5-min `prune-go-build-cache-cron.sh` tick; `prune-go-build-cache-cron.sh` keeps `cd "$ORC"` for this call. |
| Shared `orc` lib helpers | `lib/bash/funcs/{cron-tagged-line,spl-run-paths,spl-desk-cron-lock,spl-desk-cron-checkout,spl-desk-box,spl-box-disk}.func.sh`, `run/{setup-box-stats-cron,spl-desk-install-service,spl-lane-wip-push}.func.sh`, `features/spawn-agents/lib/{spool-env,spool-fleet}.inc.sh`, `features/spawn-agents/scripts/spool-send.sh` | Shared across `orc`, `iac`, and `utl` (`do_spl_box_pick` reads `spl-box-disk.func.sh`; `box-stats` uses `setup-box-stats-cron.func.sh`). `utl` sources them from `csi-spl-orc`. |
| Non-disk `*-sweep` actions | `spl-issue-stale-sweep`, `spl-lane-landed-sweep`, `spl-owner-ask-sweep-enqueue`, `spl-registry-dead-sweep`, `spl-responder-sweep`, `spl-unanswered-sweep*`, `tf-sweep-steps` | Spool issue, topic, registry, and Terraform sweeps — not disk upkeep. |
| `box-crons.manifest` | `cnf/box-crons/box-crons.manifest` | Contains no disk upkeep rows; disk crons live in `do_box_disk_guard_install` and the dedicated `*_install_cron` actions. |

---

## 2. Migration Jobs (~200 Changed Lines Each)

**The one rule for every job**: after job N lands and before job N+1 lands, every installed cron line, every caller (`box-disk-sweep.sh`, `box-exec`, `satellite`), every other action of both modules, and every guide's command still works. Every moved script leaves a **thin script shim** in `csi-spl-orc/src/bash/scripts/` (`exec bash "$orc/../csi-spl-utl/src/bash/scripts/<name>.sh" "$@"`) AND every moved action leaves a **forwarding action** in `csi-spl-orc/src/bash/run/` (`( cd "$PROJ_PATH/../csi-spl-utl" && ./run -a <action> "$@" )`), both removed only in **Job 9**. Every job also checks that a plain `csi-spl-utl` action (`./run -a do_box_disk_inventory`) still starts. Every moved test in `csi-spl-utl/src/bash/tests/` is picked up by `csi-spl-iac/src/bash/tests/utl-suite.tst.sh`.

### Job 1: Move `workdir-sweep.tst.sh`, `wt-dead-sweep`, and `wt-dirty-salvage.inc.sh` into `csi-spl-utl` (~65 changed lines)
- **Waits for**: nothing (first job).
- **Files & `source` updates**:
  - `git mv csi-spl-orc/src/bash/tests/workdir-sweep.tst.sh csi-spl-utl/src/bash/tests/workdir-sweep.tst.sh` (update `UTL` / `PROJ_ROOT`)
  - `git mv` `wt-dead-sweep.{func,}.sh`, `scripts/wt-dirty-salvage.inc.sh`, `wt-dead-sweep-{landed-by-patch,stale-dirs}.tst.sh`, `wt-dirty-salvage.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/scripts/wt-dead-sweep.sh`: derive `utl_dir="$(cd "$self_dir/../../.." && pwd)"` and `orc_dir="$utl_dir/../csi-spl-orc"`; repoint `:82` (`$orc_dir/src/bash/features/spawn-agents/lib/spool-env.inc.sh`), `:99` (`$orc_dir/lib/bash/funcs/spl-run-paths.func.sh`), and keep `:136` (`$self_dir/wt-dirty-salvage.inc.sh`)
  - `csi-spl-utl/src/bash/scripts/wt-dirty-salvage.inc.sh:36`: repoint to `$self_dir/../../../csi-spl-orc/src/bash/run/spl-lane-wip-push.func.sh` (or `$orc_dir/src/bash/run/spl-lane-wip-push.func.sh`)
  - Compat shim at `csi-spl-orc/src/bash/scripts/wt-dead-sweep.sh` + forwarding action `do_wt_dead_sweep` at `csi-spl-orc/src/bash/run/wt-dead-sweep.func.sh`
  - Update `orc-shard-weights.txt` (drop moved tests if listed)
- **Red test (red on `origin/master`)**: Add test assertions in `csi-spl-utl/src/bash/tests/wt-dead-sweep-stale-dirs.tst.sh` that `cd csi-spl-utl && ./run -a do_wt_dead_sweep` starts (loads `wt-dirty-salvage.inc.sh` and `spl-lane-wip-push.func.sh`), `csi-spl-orc/src/bash/scripts/wt-dead-sweep.sh` forwards args/env/exit-code, and `cd csi-spl-orc && ./run -a do_wt_dead_sweep` still works — red on `origin/master` (`do_wt_dead_sweep` absent from `csi-spl-utl`), green after Job 1.
- **Cron impact & rollback**: `box-disk-sweep.sh` (`worktrees` step) calls `orc`'s shim. Rollback: `git revert <sha>`.

### Job 2: Move `journal-sweep`, `log-sweep`, `run-log-sweep`, `runner-sweep`, `gh-runner-dirs-sweep` (~60 changed lines)
- **Waits for**: Job 1.
- **Files & `source` updates**:
  - `git mv` `journal-sweep.sh`, `log-sweep.sh`, `run-log-sweep.sh`, `runner-sweep.sh` and their `.tst.sh` files to `csi-spl-utl/src/bash/{scripts,tests}/` (none of the 4 scripts source from `orc`)
  - `git mv` `gh-runner-dirs-sweep.func.sh` + `.tst.sh` to `csi-spl-utl/src/bash/{run,tests}/`
  - Compat shims in `csi-spl-orc/src/bash/scripts/{journal,log,run-log,runner}-sweep.sh` + forwarding action `do_gh_runner_dirs_sweep` in `csi-spl-orc/src/bash/run/gh-runner-dirs-sweep.func.sh`
  - Update `orc-shard-weights.txt:240` and `csi-spl-utl/src/bash/run/disk-journal-cap.func.sh` comment
- **Red test (red on `origin/master`)**: Add test assertions in `csi-spl-utl/src/bash/tests/gh-runner-dirs-sweep.tst.sh` and `journal-sweep.tst.sh` that `cd csi-spl-utl && ./run -a do_gh_runner_dirs_sweep` starts and `csi-spl-orc/src/bash/scripts/{journal,log,run-log,runner}-sweep.sh` forward args/env/exit-code — red on `origin/master` (missing in `csi-spl-utl`), green after Job 2.
- **Cron impact & rollback**: `box-disk-sweep.sh` reaches the 4 scripts via `orc` shims. Rollback: `git revert <sha>`.

### Job 3: Move `tmp-stale-sweep` and `tmp-scratch-sweep` + satellite caller (~95 changed lines)
- **Waits for**: Job 2.
- **Files & `source` updates**:
  - `git mv` `tmp-stale-sweep.{func,}.sh` and `tmp-scratch-sweep{.func,-install-cron.func,}.sh` + `tmp-scratch-sweep.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/run/tmp-scratch-sweep-install-cron.func.sh`: source `cron-tagged-line.func.sh` and `spl-run-paths.func.sh` from `$PROJ_PATH/../csi-spl-orc/lib/bash/funcs/`
  - Compat shims at `csi-spl-orc/src/bash/scripts/{tmp-stale-sweep,tmp-scratch-sweep}.sh` + forwarding actions `do_tmp_stale_sweep`, `do_tmp_scratch_sweep`, `do_tmp_scratch_sweep_install_cron` in `csi-spl-orc/src/bash/run/`
  - Update `csi-spl-iac/src/terraform/060-gcp-vm-satellite/roles/10_rotation_cron/tasks/main.yml:72` (`csi-spl-utl`) and `csi-spl-iac/src/bash/tests/satellite-ansible.tst.sh:451-491`
  - Update `csi-spl-orc/src/bash/tests/cron-tagged-line.tst.sh:131,162` to load `tmp-scratch-sweep-install-cron.func.sh` from `csi-spl-utl` + `orc-shard-weights.txt:857`
- **Red test (red on `origin/master`)**: Assert in `satellite-ansible.tst.sh` that `10_rotation_cron/tasks/main.yml` targets `csi-spl-utl`, and in `tmp-scratch-sweep.tst.sh` that `cd csi-spl-utl && ./run -a do_tmp_scratch_sweep_install_cron` starts and `orc` shims forward args/env/exit-code — red on `origin/master`, green after Job 3.
- **Cron impact & rollback**: Installed `# csi-spl:tmp-scratch-sweep` lines on boxes keep running via the `orc` shim. Rollback: `git revert <sha>`.

### Job 4: Move `prune-docker-images` into `csi-spl-utl` (~75 changed lines)
- **Waits for**: Job 3.
- **Files & `source` updates**:
  - `git mv` `prune-docker-images{.func,-install-cron.func,}.sh` + `prune-docker-images.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/scripts/prune-docker-images.sh`: derive `UTL="$(cd "$DIR/../../.." && pwd)"` and `ORC="${PRUNE_ORC:-$UTL/../csi-spl-orc}"`; repoint `:59` (`$ORC/src/bash/features/spawn-agents/lib/spool-env.inc.sh`), `:64` (`$ORC/lib/bash/funcs/spl-desk-box.func.sh`), `:73` (`SEND="${PRUNE_SEND:-$ORC/src/bash/features/spawn-agents/scripts/spool-send.sh}"`), `:147` (`$ORC/../csi-spl-iac/src/bash/run/pull-test-images.func.sh`)
  - `csi-spl-utl/src/bash/run/prune-docker-images-install-cron.func.sh`: source `cron-tagged-line.func.sh` and `spl-run-paths.func.sh` from `$PROJ_PATH/../csi-spl-orc/lib/bash/funcs/`
  - Compat shim at `csi-spl-orc/src/bash/scripts/prune-docker-images.sh` + forwarding actions `do_prune_docker_images` and `do_prune_docker_images_install_cron` in `csi-spl-orc/src/bash/run/`
  - Update `csi-spl-orc/src/bash/tests/cron-tagged-line.tst.sh:130,157` and `orc-shard-weights.txt:363`
- **Red test (red on `origin/master`)**: Assert in `prune-docker-images.tst.sh` that `cd csi-spl-utl && ./run -a do_prune_docker_images` and `do_prune_docker_images_install_cron` start cleanly and `orc`'s `prune-docker-images.sh` forwards args/env/exit-code — red on `origin/master`, green after Job 4.
- **Cron impact & rollback**: Installed `# csi-spl:docker-prune` lines keep running via the `orc` shim. Rollback: `git revert <sha>`.

### Job 5: Move `prune-go-build-cache` and `setup-go-cache-prune-cron` into `csi-spl-utl` (~100 changed lines)
- **Waits for**: Job 4.
- **Files & `source` updates**:
  - `git mv` `prune-go-build-cache.func.sh`, `setup-go-cache-prune-cron.func.sh`, `prune-go-build-cache-cron.sh`, `prune-go-build-cache.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/run/prune-go-build-cache.func.sh`: repoint `:117` (`../../../../csi-spl-orc/lib/bash/funcs/spl-box-disk.func.sh`) and `:254` (`../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh`)
  - `csi-spl-utl/src/bash/run/setup-go-cache-prune-cron.func.sh`: repoint `:25-29` (`spl-desk-cron-lock.func.sh`, `spl-desk-install-service.func.sh`, `spl-desk-cron-checkout.func.sh` in `../../../../csi-spl-orc/...`), `:39` (`${SPL_ORG_APP%-utl}`), `:45` (`$src/$SPL_ORG_APP-utl/src/bash/scripts/prune-go-build-cache-cron.sh`), `:48` (`spl-run-paths.func.sh` in `orc`), `:55` (`spl_cron_no_stack_pre "$src/$SPL_ORG_APP-orc" ...`), `:58` (`../../../../csi-spl-orc/src/bash/run/setup-box-stats-cron.func.sh`)
  - `csi-spl-utl/src/bash/scripts/prune-go-build-cache-cron.sh`: set `UTL="$(cd "$SELF/../../.." && pwd)"` and `ORC="${GO_CACHE_ORC:-$UTL/../csi-spl-orc}"`; source `$ORC/lib/bash/funcs/spl-run-paths.func.sh`; run `do_prune_go_build_cache` in `cd "$UTL"`, and **keep `cd "$ORC"` for `do_spl_box_programs_build`** (SPL-9839)
  - Compat shim at `csi-spl-orc/src/bash/scripts/prune-go-build-cache-cron.sh` + forwarding actions `do_prune_go_build_cache` and `do_setup_go_cache_prune_cron` in `csi-spl-orc/src/bash/run/` (keeps `box-disk-sweep.sh:333` working until Job 7)
  - Update `csi-spl-orc/src/bash/tests/box-stats-cron.tst.sh:582,591` and `orc-shard-weights.txt:364`
- **Red test (red on `origin/master`)**: Assert in `prune-go-build-cache.tst.sh` that `cd csi-spl-utl && ./run -a do_prune_go_build_cache` and `do_setup_go_cache_prune_cron` start cleanly, that `prune-go-build-cache-cron.sh` calls `do_prune_go_build_cache` in `$UTL` and `do_spl_box_programs_build` in `$ORC`, and that `orc`'s `prune-go-build-cache-cron.sh` forwards to `csi-spl-utl` — red on `origin/master`, green after Job 5.
- **Cron impact & rollback**: Installed `# csi-spl:go-cache-prune` 5-min cron lines keep working via the `orc` shim; `box-disk-sweep.sh:333` keeps working via the forwarding action. Rollback: `git revert <sha>`.

### Job 6: Move `check-disk-headroom` into `csi-spl-utl` (+ `exec_allow` and hostname allow-list) (~100 changed lines)
- **Waits for**: Jobs 1–5.
- **Files & `source` updates**:
  - `git mv` `check-disk-headroom{.func,-install-cron.func,}.sh` + `check-disk-headroom.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/scripts/check-disk-headroom.sh`: set `UTL="$(cd "$SELF/../../.." && pwd)"`, `app="$(basename "$UTL")"; app="${app%-utl}"`, `ORC="${DISK_HEADROOM_ORC:-$UTL/../$app-orc}"`; repoint `:64` (`$ORC/src/bash/features/spawn-agents/lib/spool-env.inc.sh`), `:67` (`$ORC/lib/bash/funcs/spl-box-disk.func.sh`), `:89-90` (`$UTL/src/bash/scripts/{disk-growers,disk-crossing-sizes}.sh`), `:93` (`$ORC/src/bash/features/spawn-agents/lib/spool-fleet.inc.sh`)
  - `csi-spl-utl/src/bash/run/check-disk-headroom-install-cron.func.sh`: repoint `:25-29` (`spl-desk-cron-lock.func.sh`, `spl-desk-install-service.func.sh`, `spl-desk-cron-checkout.func.sh` in `../../../../csi-spl-orc/...`), `:39` (`${SPL_ORG_APP%-utl}`), `:45` (`$src/$SPL_ORG_APP-utl/src/bash/scripts/check-disk-headroom.sh`), `:48` (`spl-run-paths.func.sh` in `orc`), `:55` (`spl_cron_no_stack_pre "$src/$SPL_ORG_APP-orc" ...`), `:58` (`../../../../csi-spl-orc/src/bash/run/setup-box-stats-cron.func.sh`)
  - Compat shim at `csi-spl-orc/src/bash/scripts/check-disk-headroom.sh` + forwarding actions `do_check_disk_headroom` and `do_check_disk_headroom_install_cron` in `csi-spl-orc/src/bash/run/`
  - Update `csi-spl-cnf/csi-spl/all.env.yaml:1468` (`exec_allow.disk-headroom.module: utl`) and regenerate `dev.env.json:950` / `prd.env.json:929` via `do_tpl_gen`
  - Update `csi-spl-orc/src/bash/tests/box-name-from-cnf.tst.sh:76` (`csi-spl-utl/src/bash/scripts/check-disk-headroom.sh`), `box-stats-cron.tst.sh:581,592`, and `orc-shard-weights.txt:86`
- **Red test (red on `origin/master`)**: Assert in `check-disk-headroom.tst.sh` that `cd csi-spl-utl && ./run -a do_check_disk_headroom` and `do_check_disk_headroom_install_cron` start cleanly, in `box-name-from-cnf.tst.sh:76` that the allow-list names `csi-spl-utl`, and in `test-box-exec.sh` / `all.env.yaml` that `disk-headroom` uses `module: utl` — red on `origin/master`, green after Job 6.
- **Cron impact & rollback**: Installed `# csi-spl:disk-headroom` 15-min cron lines keep working via the `orc` shim. Rollback: `git revert <sha>`.

### Job 7: Move `box-disk-sweep` and `disk-top-writers` into `csi-spl-utl` (~95 changed lines)
- **Waits for**: Jobs 1–6.
- **Files & `source` updates**:
  - `git mv` `box-disk-sweep{.func,-install-cron.func,}.sh`, `disk-top-writers.sh`, `box-disk-sweep.tst.sh` to `csi-spl-utl/src/bash/{run,scripts,tests}/`
  - `csi-spl-utl/src/bash/scripts/box-disk-sweep.sh`: set `utl="${BOX_SWEEP_UTL:-$(cd "$self_dir/../../.." && pwd)}"`, `orc="${BOX_SWEEP_ORC:-$utl/../csi-spl-orc}"`; repoint `:145` (`$orc/src/bash/features/spawn-agents/lib/spool-env.inc.sh`), `:147` (`$orc/lib/bash/funcs/spl-desk-box.func.sh`), `:166` (`send` in `$orc`), `:328` (`$orc/src/bash/scripts/spl-session-prune.sh`), `:333` (`cd "$utl" && ... ./run -a do_prune_go_build_cache`)
  - `csi-spl-utl/src/bash/run/box-disk-sweep-install-cron.func.sh`: repoint `:35` (`../../../../csi-spl-orc/lib/bash/funcs/spl-run-paths.func.sh`) and load `cron-tagged-line.func.sh` from `orc`
  - Compat shim at `csi-spl-orc/src/bash/scripts/box-disk-sweep.sh` + forwarding actions `do_box_disk_sweep` and `do_box_disk_sweep_install_cron` in `csi-spl-orc/src/bash/run/`
  - Update `csi-spl-orc/src/bash/tests/cron-tagged-line.tst.sh:129,142,147,152,256` to load `box-disk-sweep-install-cron.func.sh` from `csi-spl-utl` + `orc-shard-weights.txt:49`
- **Red test (red on `origin/master`)**: Add an unstubbed wiring case in `box-disk-sweep.tst.sh` (without overriding `BOX_SWEEP_SCRIPTS`/`BOX_SWEEP_ORC`/`BOX_SWEEP_UTL`) verifying `DRY_RUN=1` resolves `do_prune_go_build_cache` in `$utl`, `spl-session-prune.sh` in `$orc`, and all other step scripts in `$utl`, plus `orc`'s `box-disk-sweep.sh` forwards args/env/exit-code — red on `origin/master`, green after Job 7.
- **Cron impact & rollback**: Installed `# csi-spl:box-disk-sweep` 15-min cron lines keep working via the `orc` shim. Rollback: `git revert <sha>`.

### Job 8: Switch `box-disk-guard-install` to `csi-spl-utl` + preserve sweep flags + update all guides (~90 changed lines)
- **Waits for**: Jobs 6 and 7.
- **Files**:
  - `csi-spl-utl/src/bash/run/box-disk-guard-install.func.sh`:
    - Point `disk-headroom` and `box-disk-sweep` in `disk_guard_lines()` and the pre-flight `-x` check to `csi-spl-utl/src/bash/scripts/`
    - Preserve `BOX_SWEEP_RUNLOG_APPLY=[01]` and `BOX_SWEEP_SEAT_SCRATCH=[01]` (alongside `BOX_SWEEP_JOURNAL_MAX`) on `# <app>:box-disk-sweep` so `BOX_SWEEP_RUNLOG_APPLY=0` on live boxes is not silently dropped
  - `csi-spl-utl/src/bash/tests/box-disk-guard.tst.sh`: update expected lines, fixture paths, and add test for preserving `BOX_SWEEP_RUNLOG_APPLY=0` and `BOX_SWEEP_SEAT_SCRATCH=1`
  - Update all guide commands from `csi-spl-orc` to `csi-spl-utl`:
    - `csi-spl-doc/doc/md/guides/devops-guide.md:817,896`
    - `csi-spl-doc/doc/md/guides/incident-runbook.md:197,225,259,288,314,322,361`
    - `csi-spl-doc/doc/md/guides/operations-and-maintenance-guide.md:83,90,97,104,111,118,125,132`
    - `csi-spl-doc/doc/md/guides/installation-and-configuration-guide.md:453-454`
    - `csi-spl-doc/doc/md/guides/system-guide.md`, `csi-spl-doc/doc/md/cron-no-stack.md`, `csi-spl-doc/doc/md/developer-guide.md` (via Qto export where applicable)
- **Red test (red on `origin/master`)**: `bash csi-spl-utl/src/bash/tests/box-disk-guard.tst.sh` with `csi-spl-utl` expected paths and preserved `BOX_SWEEP_RUNLOG_APPLY=0` / `BOX_SWEEP_SEAT_SCRATCH=1` — red on `origin/master`, green after Job 8.
- **Rollout by crontab owner on each of the 3 boxes**:
  - Box user: `cd csi-spl-utl && DRY_RUN=0 ./run -a do_box_disk_sweep_install_cron` (or `do_box_disk_guard_install` for `# csi-spl:box-disk-sweep` + `# csi-spl:disk-growth`) and `do_prune_docker_images_install_cron` where installed. (Do **not** install a duplicate `# csi-spl:disk-headroom` in the box user's crontab on boxes where the agent user owns it.)
  - Agent user: `cd csi-spl-utl && DRY_RUN=0 ./run -a do_check_disk_headroom_install_cron`, `DRY_RUN=0 ./run -a do_setup_go_cache_prune_cron`, `DRY_RUN=0 ./run -a do_tmp_scratch_sweep_install_cron`.
  - Rollback: `git revert <sha>` and re-run the same installer per user.

### Job 9: Remove `csi-spl-orc` compat shims and forwarding actions (~160 changed lines)
- **Waits for**: Job 8 landed AND per-tag, per-user verification green on all 3 boxes:
  - For both the box user and the agent user on each of the 3 boxes, verify no installed disk-upkeep cron line still names `csi-spl-orc`:
    ```bash
    crontab -l | grep -E 'csi-spl:(disk-headroom|box-disk-sweep|disk-growth|tmp-scratch-sweep|docker-prune|go-cache-prune)$' | grep -c 'csi-spl-orc/src/bash/scripts/'  # must be 0
    ```
  - Run `DISK_HEADROOM_CRON_ACTION=check ./run -a do_check_disk_headroom_install_cron` and `GO_CACHE_CRON_ACTION=check ./run -a do_setup_go_cache_prune_cron` as the agent user (each exits 0).
- **Files**:
  - `git rm` the 11 compat script shims in `csi-spl-orc/src/bash/scripts/{box-disk-sweep,check-disk-headroom,journal-sweep,log-sweep,run-log-sweep,runner-sweep,tmp-stale-sweep,tmp-scratch-sweep,wt-dead-sweep,prune-docker-images,prune-go-build-cache-cron}.sh`
  - `git rm` the 13 forwarding actions in `csi-spl-orc/src/bash/run/{box-disk-sweep,box-disk-sweep-install-cron,check-disk-headroom,check-disk-headroom-install-cron,tmp-stale-sweep,tmp-scratch-sweep,tmp-scratch-sweep-install-cron,wt-dead-sweep,prune-docker-images,prune-docker-images-install-cron,prune-go-build-cache,setup-go-cache-prune-cron,gh-runner-dirs-sweep}.func.sh`
  - Update `csi-spl-iac/src/bash/run/check-pre-push-cross.func.sh:25` example comment
- **Red test (red on `origin/master`)**: Add a check in `csi-spl-utl/src/bash/tests/box-disk-guard.tst.sh` (or `utl-suite.tst.sh`) asserting that none of the 11 scripts or 13 actions remain in `csi-spl-orc/src/bash/{scripts,run}/` and no guide in `csi-spl-doc/doc/md/guides/` invokes them from `csi-spl-orc` — red on `origin/master`, green after Job 9.
- **Cron impact & rollback**: Safe only after all 3 boxes' crontabs point to `csi-spl-utl`. Rollback: `git revert <sha>`.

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

- `lane-map.sh --check csi-spl-doc/specs/011-spool-project-refactor/disk-upkeep-one-home-plan.md --agent a-592` exited `4`: **no live lane lists this file**; 3 live lanes on `sat` (`a-737`, `c-732`, `c-739`) recorded no files (none of their branch slugs name disk upkeep).
