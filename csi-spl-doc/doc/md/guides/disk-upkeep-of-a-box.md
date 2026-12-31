# Disk upkeep of a box

Run every action below from the **repository root** (`./run -a <action>`): the root dispatcher hands it to `csi-spl-orc` or `csi-spl-utl` automatically. Every sweep and installer is a dry run unless `DRY_RUN=0`. **Every new disk action goes into `csi-spl-utl`** (see the [developer guide](../developer-guide.md#ws-doc-c01f7fd2-30bb-4e7b-b4f5-d7dfa1d6d2b9)); existing actions stay where they are.

## 1. Cron lines (one installer and one owner per line)

On an empty box, run each installer once (`DRY_RUN=0`) as its owning user:

| Cron tag (`# csi-spl:<tag>`) | Installer (`./run -a ...`) | Owning user | Schedule / role |
|---|---|---|---|
| `box-disk-sweep` | `do_box_disk_sweep_install_cron` | `<OWNER_USER>` | Every 15 min (gated) |
| `disk-headroom` | `do_check_disk_headroom_install_cron` | `<OWNER_USER>` | Every 15 min |
| `disk-growth` | `do_box_disk_guard_install` | `<OWNER_USER>` | Daily 03:23 UTC |
| `docker-prune` | `do_prune_docker_images_install_cron` | `<OWNER_USER>` | Weekly (Sun 04:23) |
| `go-cache-prune` | `do_setup_go_cache_prune_cron` | `<OWNER_USER>` | Every 5 min (gated) |
| `tmp-scratch-sweep` | `do_tmp_scratch_sweep_install_cron` | `<AGENT_USER>` | Hourly at :17 |

## 2. Duties and actions

| Duty | Action (`./run -a ...`) | Notes |
|---|---|---|
| Full guarded disk sweep | `do_box_disk_sweep` | Runs the scheduled sweep steps; `DRY_RUN=0` to delete |
| Headroom check and alerts | `do_check_disk_headroom` | Checks mount free % against thresholds |
| Disk inventory and top growers | `do_box_disk_inventory` | Prints non-repo usage; `DRY_RUN=0` appends `growth.tsv` |
| Crossing directory sizes | `do_disk_crossing_sizes` | Records directory sizes when a mount crosses headroom |
| Cap systemd journal | `do_disk_journal_cap` | Writes `60-disk-hygiene.conf` (`DRY_RUN=0` as root) |
| Fleet cron logrotate | `do_fleet_logrotate_install` | Installs logrotate config (`DRY_RUN=0` as root) |
| Sweep retired lane workdirs | `do_sweep_workdirs` | Removes `workdirs.tsv` rows after 24 h (6 h under pressure) |
| Sweep dead landed worktrees | `do_wt_dead_sweep` | Removes unheld dead worktrees (`git worktree remove`) |
| Sweep review worktrees | `do_sweep_review_worktrees` | Manual: removes unheld `review/*` linked worktrees |
| Sweep `/tmp` worktrees | `do_sweep_tmp_worktrees` | Manual: removes `/tmp` worktrees |
| Sweep `/tmp` build leftovers | `do_tmp_stale_sweep` | Removes idle `/tmp` build dirs (`TMP_STALE_ANY=1` for `/var/tmp`) |
| Sweep `/tmp` agent scratch | `do_tmp_scratch_sweep` | Removes idle `/tmp` scratch dirs of agent users |
| Sweep seat scratch (`/mnt/data/tmp`) | `do_sweep_seat_scratch` | Removes scratch and Go cache of non-live agents |
| Sweep home review scratch | `do_sweep_home_review_scratch` | Removes old review copies in agent users' homes |
| Prune dead session transcripts | `do_spl_session_prune` | Removes old dead Claude Code session transcripts |
| Prune old agent stores | `do_prune_old_stores` | Removes retired/grok/transcript stores |
| Prune Go build cache | `do_prune_go_build_cache` | Prunes `GOCACHE` |
| Sweep unused Go module cache | `do_sweep_go_modcache` | Manual: removes unused `GOMODCACHE` versions |
| Prune Docker images and cache | `do_prune_docker_images` | Removes unused Docker images and build cache |
| Prune test containers | `do_docker_test_container_prune` | Removes exited/stale test containers |
| Prune Docker volumes | `do_docker_volume_prune` | Removes unused Docker volumes |
| Sweep deregistered GH runners | `do_gh_runner_dirs_sweep` | Removes old deregistered runner install dirs |
| Sweep Playwright artifacts | `do_sweep_playwright_artifacts` | Manual: removes `test-results/` and `playwright-report/` |
