# Disk upkeep of a box

> Generated from qto doc `91ba2dd8-ac7d-437e-a569-43620745721d`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Run every action below from the **repository root** (`./run -a <action>`): the root dispatcher hands it to `csi-spl-orc` or `csi-spl-utl` automatically. Every sweep and installer is a dry run unless `DRY_RUN=0`. **Every new disk action goes into `csi-spl-utl`** (see the [developer guide](../developer-guide.md#ws-doc-c01f7fd2-30bb-4e7b-b4f5-d7dfa1d6d2b9)); existing actions stay where they are.

<a id="ws-doc-05424f15-3db8-467c-ab90-2a3217bd7636"></a>
## 1. Cron lines (one installer and one owner per line)

`<OWNER_USER>` is the box user (it owns the fleet's checkout and tmux server); `<AGENT_USER>` is the user the agents run as. On an empty box, run each installer once (`DRY_RUN=0`) as its owning user:

| Cron tag (`# csi-spl:<tag>`) | Installer (`./run -a ...`) | Owning user | Schedule / role |
|---|---|---|---|
| `box-disk-sweep` | `do_box_disk_sweep_install_cron` | `<OWNER_USER>` | Every 15 min (gated: every 4 h while space is not low) |
| `disk-headroom` | `do_check_disk_headroom_install_cron` | `<OWNER_USER>` | Every 15 min |
| `disk-growth` | `do_box_disk_guard_install` | `<OWNER_USER>` | Daily 03:23 UTC |
| `docker-prune` | `do_prune_docker_images_install_cron` | `<OWNER_USER>` | Weekly (Sun 04:23) |
| `box-cron:rel-docker-prune` | `do_install_box_crons` | `<OWNER_USER>` | Hourly at :29, runs `do_docker_test_container_prune`; a row of `box-crons.manifest`: `BOX_CRONS_ONLY=rel-docker-prune` installs this row alone |
| `go-cache-prune` | `do_setup_go_cache_prune_cron` | `<OWNER_USER>` | Every 5 min (gated: hourly while the cache's disk is under 85% used) |
| `tmp-scratch-sweep` | `do_tmp_scratch_sweep_install_cron` | `<AGENT_USER>` | Hourly at :17 |

<a id="ws-doc-13ef2c75-865c-49a5-8963-5b2ef151342c"></a>
## 2. Duties and actions

**Runs** names the cron line that starts the action; `box-disk-sweep` runs it as one of its steps (that line also switches on the two scratch steps, which a sweep by hand skips without `BOX_SWEEP_SEAT_SCRATCH=1` and `BOX_SWEEP_HOME_SCRATCH=1`). **Manual** means that no cron line and no sweep step runs it: it happens only when a person or an agent types it. Ages are the defaults; "idle" means nothing in it changed for that long.

| Duty | Action (`./run -a ...`) | Runs | What it does with `DRY_RUN=0` |
|---|---|---|---|
| Full guarded disk sweep | `do_box_disk_sweep` | `box-disk-sweep` | Runs the steps marked below, and four with no action of their own: trims the journal to 500 MB; removes idle CI runners' `_work/_temp` files and `_diag` logs over 2 days old; removes `./run` logs over 72 h old (24 h / 6 h when space is low / critical); and, only when space is low (under 15% free, or a fast drop), rotates system logs over 256 MB and empties the apt cache |
| Headroom check and alerts | `do_check_disk_headroom` | `disk-headroom` | Deletes nothing: notes the orchestrator when a mount reaches 85% of its blocks or 80% of its inodes |
| Disk inventory and top growers | `do_box_disk_inventory` | `disk-growth` | Deletes nothing: prints what fills the disk outside the repos, appends `growth.tsv` |
| Crossing directory sizes | `DISK_CROSSING_MOUNT=<mount> ./run -a do_disk_crossing_sizes` | `disk-headroom`, at a new crossing | Deletes nothing: records the sizes of the mount's top directories; stops without the variable |
| Cap systemd journal | `do_disk_journal_cap` | Manual | Writes `60-disk-hygiene.conf` (500 MB) and restarts journald, which then keeps to the cap; root or `sudo -n` |
| Fleet log rotation and ageing | `do_fleet_logrotate_install` | Manual, as root | Writes the logrotate config, **and `/etc/tmpfiles.d/csi-spl.conf`, which makes the system delete `/mnt/data/tmp` entries older than 3 days (where `/mnt/data` exists) and dated `csi-spl-orc` logs after 14 days** |
| Sweep retired lane workdirs | `do_sweep_workdirs` | `box-disk-sweep` | Removes the directories listed in `workdirs.tsv` 24 h after the lane finished (6 h at 8% free or less, or for a pushed worktree on a disk over 75% used); a worktree only when clean |
| Sweep dead worktrees | `do_wt_dead_sweep` | `box-disk-sweep` | Removes dead lanes' worktrees idle 72 h: a clean one whose work is on master, **and a retired lane's dirty one, removed with `--force`** on a pass after its work was saved to a local git bundle and archive; also a moved-aside `<agent id>.stale-<UTC>` directory |
| Sweep review worktrees | `do_sweep_review_worktrees` | Manual | Removes clean `review/*` worktrees of no live agent whose commits are on origin, at any age |
| Sweep `/tmp` worktrees | `do_sweep_tmp_worktrees` | Manual | Removes `/tmp` worktrees proven to be a retired agent's, idle 2 h; a dirty one only when it is a red or parent copy. `TMP_WT_MODE=unproven` takes the ones with no such proof instead, idle 24 h |
| Sweep `/tmp` build leftovers | `do_tmp_stale_sweep` | `box-disk-sweep` | Removes `go-build*`, `tmp.*`, `Test*`, `*-gocache` and dead lanes' directories in `/tmp`, idle 24 h. For `/var/tmp` give both `TMP_STALE_ROOT=/var/tmp TMP_STALE_ANY=1`: `TMP_STALE_ANY=1` takes any name and leaves the root at `/tmp`. The sweep does `/var/tmp` only when space is low (idle 72 h, critical 24 h) |
| Sweep `/tmp` agent scratch | `do_tmp_scratch_sweep` | `tmp-scratch-sweep` | Removes the agent user's `/tmp/claude-<uid>` directories of dead sessions, idle 2 h (30 min when inodes run out) |
| Sweep seat scratch (`/mnt/data/tmp`) | `do_sweep_seat_scratch` | `box-disk-sweep`, where `/mnt/data/tmp` exists | Removes `<agent id>-*` directories of agents live on no box, idle 24 h |
| Sweep home review scratch | `do_sweep_home_review_scratch` | `box-disk-sweep`, about daily | Removes review copies whose git work is on origin, and their Go caches, in the users' homes, idle 24 h |
| Prune dead session transcripts | `do_spl_session_prune` | `box-disk-sweep` | Removes Claude Code transcripts of dead sessions no agent record names, idle 3 days |
| Prune old agent stores | `OLD_STORE_TARGET=grok ./run -a do_prune_old_stores` (or `retired`, `transcripts`) | Manual | Removes that one store's entries idle 7 days; stops without the variable; `transcripts` also needs `OLD_TRANSCRIPT_SET` and the owner's yes |
| Prune Go build cache | `do_prune_go_build_cache` | `go-cache-prune`, `box-disk-sweep` | Removes entries older than 24 h, then the oldest down to 8 GB per user (less when space is low), and dead lanes' `go-build-<lane>` caches |
| Sweep unused Go module cache | `do_sweep_go_modcache` | Manual | Removes module versions no `go.mod` or `go.sum` on the box names, idle 7 days |
| Prune Docker images and cache | `do_prune_docker_images` | `docker-prune`, `box-disk-sweep` | Removes unused images and build cache older than 7 days (in the sweep 72 h, low 12 h, critical 2 h), then build cache of any age over 10% of the disk |
| Prune test containers | `do_docker_test_container_prune` | `box-cron:rel-docker-prune` | Removes, **running or not**, containers over 120 min old whose `csi-spl.lane` label names a lane that is gone, with their anonymous volumes; one without the label is only reported |
| Prune Docker volumes | `do_docker_volume_prune` | Manual | Removes anonymous (64 hex) volumes no container uses, over 60 min old; never a named volume. `DOCKER_VOLUME_PRUNE_BUILD_CACHE=1` also removes build cache over 60 min old |
| Sweep deregistered GH runners | `do_gh_runner_dirs_sweep` | Manual | Removes install directories of deregistered runners, idle 14 days |
| Sweep Playwright artifacts | `do_sweep_playwright_artifacts` | Manual | Removes `/tmp/playwright-artifacts-*` directories, idle 24 h |
