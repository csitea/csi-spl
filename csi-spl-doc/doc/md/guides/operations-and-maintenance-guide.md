> Generated from qto doc `d27e38ca-759a-45dd-8c6f-8a3220748599`; edit it there. Workspace `system`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

Exported from the Qto doc [Operations and Maintenance Guide](https://spool-hub.ai/workspace/docs?doc=aba39883-47d1-44bc-86c1-dbb48ede9e73&view=doc) (`aba39883-47d1-44bc-86c1-dbb48ede9e73`) on 2026-10-11T20:55:36Z; edit in Qto, not here.

<a id="ws-doc-2e48cf69-b990-4ea1-bcd9-4d38d207cdf3"></a>
# 1 Daily routine

This guide covers the daily and weekly routines for operating and maintaining the spool fleet. It assumes the system is already installed and configured: see the Installation and configuration guide. `<CHECKOUT>` is the main checkout, `<OWNER_USER>` the OS user that owns it, `<AGENT_USER>` the OS user every AI CLI runs as.

Run the following checks every morning and after deployments.

<a id="ws-doc-fc538359-34e1-4a50-92af-fdda3617dc0c"></a>
## 1.1 Health checks

<a id="ws-doc-7f0094cd-9cb9-4b75-8635-92a0bb36d344"></a>
### 1.1.1 Database health

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env ENV=prd ./run -a do_spl_db_health
```

<a id="ws-doc-9e9c30ca-e1d2-45f4-9c38-4cc996b5ede8"></a>
### 1.1.2 Deploy lag

Exit 0 means current or pending, exit 3 lagging, exit 1 cannot tell (the function header of `do_check_deploy_lag`).

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env ENV=prd ./run -a do_check_deploy_lag
```

<a id="ws-doc-1367551f-dc2d-4468-a239-895d699ef1c8"></a>
### 1.1.3 CI gate report

Counted per job, not per run.

```bash
cd <CHECKOUT>/csi-spl-iac && sudo -u <OWNER_USER> env CI_GATE_RUNS=100 CI_GATE_SIGNATURES=1 ./run -a do_report_ci_gate
```

<a id="ws-doc-14fa4a3c-2023-4a41-a44d-f281ed5e20cf"></a>
### 1.1.4 GitHub runner check

Exit 1 when any runner fails; a box with no runner unit is OK, exit 0. A runner the CPU budget parked is `PARKED`, not a failure (the function header of `do_check_gh_runner`).

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_check_gh_runner
```

<a id="ws-doc-f095f62d-3ad3-4497-b50a-cc82ba8100bf"></a>
### 1.1.5 Backup verification

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env ENV=prd ./run -a do_spl_db_backup_verify
```

<a id="ws-doc-b1743345-ebde-4fec-a258-ec9726aa0644"></a>
## 1.2 Lease checks

Verify the dispatch lease is held by an active agent.

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env LEASE_CMD=show ./run -a do_spl_dispatch_lease
```

<a id="ws-doc-e7378d2c-9840-4394-86bc-043217216f79"></a>
## 1.3 Unanswered sweep

Check for unanswered spool messages older than 1 hour.

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_spl_unanswered_sweep
```

<a id="ws-doc-9452326f-9413-482f-af7e-9b6b5fcf57bb"></a>
# 2 Weekly routine

Clean temporary files and stale worktrees. Each sweep below is a dry run unless `DRY_RUN=0`: the first block prints the plan, the second one does it.

<a id="ws-doc-0607bae5-0ea3-4811-adcc-2ea37118f078"></a>
## 2.1 Clean /tmp, plan

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_tmp_stale_sweep
```

<a id="ws-doc-627d7196-1c0c-4126-abf6-37b253e83293"></a>
## 2.2 Clean /tmp, apply

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_tmp_stale_sweep
```

<a id="ws-doc-1c4aa46c-880f-4eff-ae1e-0b697107ef9e"></a>
## 2.3 Clean scratch files, plan

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_tmp_scratch_sweep
```

<a id="ws-doc-5eaa56d5-fe7e-4f9e-afb4-8edf73abb575"></a>
## 2.4 Clean scratch files, apply

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_tmp_scratch_sweep
```

<a id="ws-doc-1a457f14-c3b1-45e2-819e-e1fc2edafe37"></a>
## 2.5 Clean dead worktrees, plan

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_wt_dead_sweep
```

<a id="ws-doc-e340df65-98db-494d-8ab9-3771ae1fd030"></a>
## 2.6 Clean dead worktrees, apply

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_wt_dead_sweep
```

<a id="ws-doc-8dfce578-8463-4743-aa2e-feeaa6dec071"></a>
## 2.7 Clean disk, plan

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_box_disk_sweep
```

<a id="ws-doc-d0437801-c564-4929-9b8e-6fa7caf7a4a0"></a>
## 2.8 Clean disk, apply

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_box_disk_sweep
```

<a id="ws-doc-2f1d4764-fd9f-42e4-ad30-85c27e9a4712"></a>
## 2.9 Clean finished lane workdirs, plan

A finished lane keeps its worktree, its `/tmp` scratch and its `/var/tmp` leftovers for 24 hours: the retire lists them in `$SPOOL_ROOT/workdirs.tsv` (path, kind, agent, box, branch, finished_at). The box disk sweep runs this action every time it runs (its `workdirs` step); run it by hand to see what it would remove now. A dry run unless `DRY_RUN=0`.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> ./run -a do_sweep_workdirs
```

One line per row. `PLAN remove` or `REMOVE`: the directory is older than the limit and nothing holds it. `KEEP fresh`: younger than the limit. `KEEP in-use`: a process works in it. `KEEP dirty`: a worktree with uncommitted or untracked files; it stays until someone commits or removes them. `DROP gone`: the directory no longer exists, so the row goes. `DROP reused`: a new lane now holds the worktree, so the row goes and the directory stays.

An `ALERT disk over 75% used` line means the disk that holds the lane worktrees is over cnf `env.box.workdir_sweep.press_used_pct`: a finished worktree goes after `press_age_h` (6) hours instead of 24, oldest first. Before the 24 hours it stays, and is listed, when a commit is on no remote branch (`KEEP unpushed`), a tmux window on the box carries its id (`KEEP live-window`) or it belongs to a role or desk seat, besides the reasons above. Scratch and `/var/tmp` rows keep the 24 hours. The box disk sweep checks this every 15 minutes; at or under the limit nothing changes.

An `ALERT critical disk` line means 8% or less of a disk is free: rows older than 6 hours go, oldest first. Check the disk with `df -h` and read the sweep's other steps in `box-disk-sweep.log`.

Where lane worktrees live (SPL-8353): a new lane's worktree goes to `<main checkout>-wt/<id>`, unless the box has a row in cnf `env.box.lane_wt_root_by_box` (key: the box tag `box-<first 8 hex of sha256(box name)>` or the box name; value: a token form such as `${SPL_VAR_APP_DIR}-wt`, which is `/var/<org>/<app>-wt` on a box whose checkout is under `/opt`). Use it on a box whose `/` fills with lanes while another disk has room. Lanes made before the row stay under `<main checkout>-wt` until this sweep removes them; the untabled-worktree scan (`WORKDIR_SWEEP_ORPHANS=1`), `wt-dead-sweep.sh`, the lane map, `do_spl_box_clean_tree` and `do_spl_review_line_check` read both roots. To roll the row out on a box: create the root first, with the owner, group and ACL of `<main checkout>-wt` (its parent `/var/<org>` is usually root's, so the spawn cannot make it; when it cannot, it prints a `WARN` and uses `<main checkout>-wt`), fast-forward the main checkout, then check the next spawn's `Worktree:` line. Which mount the placement disk hold judges is separate: `env.box.pick.per_box.<box>.disk_mounts` (or the private overlay's `box_pick` item).

<a id="ws-doc-49e00f04-a42c-465e-98ae-7539af69267f"></a>
## 2.10 Clean finished lane workdirs, apply

Removes what the plan above listed as `PLAN remove`. A worktree goes through `git worktree remove`, never `rm -rf`; its branch goes only when it is merged.

A `/tmp` scratch or `/var/tmp` tree goes as its owner (after `chmod -R u+rwX`). When the owner's rm leaves it (files of another agent user, an owner uid with no user), it stays a `WARN could not remove` line, unless cnf `env.box.workdir_sweep.root_rm` is `true` (or `WORKDIR_SWEEP_ROOT_RM=1`; off by default): then root removes it and prints `INFO <path>: the owner's rm left files it cannot remove (owner <user>): removed as root`. Root never removes a tree holding a root-owned entry or one reached through a symlink.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_sweep_workdirs
```

<a id="ws-doc-0733e090-8a67-4124-bb56-f04aeff6bd33"></a>
## 2.11 Clean finished review worktrees, plan

A reviewer checks a `review/*` branch out in its own worktree, often detached, and nothing removes it when the review ends: the workdir table never lists it. This action lists every linked worktree of the repo; run it by hand, it is no cron and no sweep step. A dry run unless `DRY_RUN=0`.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> ./run -a do_sweep_review_worktrees
```

One line per worktree with its size. `PLAN remove` or `REMOVE`: a `review/*` worktree (a local `review/*` branch, or detached at a commit an origin `review/*` branch holds that is not on `origin/master`), clean, every commit on a branch origin has now (`proof=on-origin`) or with a patch-id twin on origin's master (`proof=patch-equal:<n>`), and no live agent owns it. "Now" is one `git ls-remote origin` per run: the local `origin/*` tracking refs are never trusted, since a branch deleted on origin leaves its tracking ref behind. `KEEP not-review`: any other worktree, a lane's or a desk's. `KEEP unpushed <sha>`: a commit that is nowhere on origin. `KEEP dirty`: uncommitted or untracked files. `KEEP locked`, `KEEP in-use` (a process has its cwd or an open file in it), `KEEP live-owner <id>` (the dir is named for a live lane), `KEEP live-branch`, `KEEP registry-row`: an agent still holds it. `KEEP owner-unknown`: the lane map did not answer, so nothing goes. A `REFUSE` line means origin or `/proc` could not be read: nothing is removed.

<a id="ws-doc-37b81fc4-387e-48bc-bafa-c92d815e2495"></a>
## 2.12 Clean finished review worktrees, apply

Removes what the plan above listed as `PLAN remove`, through `git worktree remove` as the worktree's owner after a fresh check that no process uses it, never `--force` and never `rm -rf`; the branch stays.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_sweep_review_worktrees
```

<a id="ws-doc-a4dd580d-e17f-4b44-a4b5-e6f3c4ab3c98"></a>
## 2.13 Clean unused Go module versions, plan

Each box user's Go module cache (`go env GOMODCACHE`) keeps every module version any build ever fetched; the build-cache prune never touches it, and `go clean -modcache` drops all of it. This action lists, per version, what no `go.mod`, `go.sum`, `go.work` or `go.work.sum` on the box names: it reads every one under `/opt`, `/srv`, `/var/tmp`, `/tmp` and the users' homes (`GO_MODCACHE_ROOTS` replaces the first four). A removed version costs a re-download when a build next asks for it. Run it by hand. A dry run unless `DRY_RUN=0`.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> ./run -a do_sweep_go_modcache
```

One line per version with its size, then a `CACHE` line per user. `PLAN remove` or `REMOVE`: no `go.mod` / `go.sum` names it and nothing in it changed for 7 days (`GO_MODCACHE_AGE_D`). `KEEP used`: a `go.sum` or `go.mod` names it, or a `go.mod` asks for that Go toolchain. `KEEP recent`: changed in the last 7 days. `KEEP busy`: the user runs a go build, test, vet or lint now, so the whole cache stays. A `REFUSE` line means the scan could not read a directory or found no `go.mod` at all: nothing is removed.

<a id="ws-doc-f197547e-fd53-4f41-bef1-be5e8b61a895"></a>
## 2.14 Clean unused Go module versions, apply

Removes what the plan above listed as `PLAN remove`, as the cache's owner: the version's read-only files are made writable first, as `go clean -modcache` does, then its directory and its `cache/download` files go.

```bash
cd <CHECKOUT>/csi-spl-utl && sudo -u <OWNER_USER> env DRY_RUN=0 ./run -a do_sweep_go_modcache
```

<a id="ws-doc-d25a9f24-2c98-4999-9f34-87af2537eec7"></a>
## 2.15 A bad deploy: roll back

When a deploy breaks the hub or the WUI:

- A `prd` rollback is the owner's call, per incident.
- Roll `dev` back to the same `TO` first with `do_wui_rollback` / `do_hub_rollback` (DevOps guide, "Rollback"), then check `/version` and `build.json`.
- An older WUI ships the CSP `connect-src` of its own time, so a workspace host added since then fails in it.
- The rollback holds until the next deploy or the wf 21 catch-up; land the fix or a revert on master before that.

<a id="ws-doc-fe7fd6e5-02f7-4d1b-9c8e-b45d2c55015a"></a>
# 3 Role rotation

The dispatch and orchestrator roles rotate hourly, from the crons `do_spl_dispatch_rotate_install_cron` and `do_spl_orch_rotate_install_cron` install. Both actions are a dry run unless `DRY_RUN=0`; run them by hand only to see the plan.

<a id="ws-doc-736d1cb3-73d6-4cb9-b541-434f737ff5c2"></a>
## 3.1 Dispatch rotation

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_spl_dispatch_rotate
```

<a id="ws-doc-10de1047-5f9e-4177-a3b0-47437d6b5871"></a>
## 3.2 Orchestrator rotation

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> ./run -a do_spl_orch_rotate
```

<a id="ws-doc-d2a86996-e12d-4b2d-bef3-d486c1771d53"></a>
# 4 Agent restarts and identity restore

Restore an agent identity after a restart or crash.

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env IDENTITY_RESTORE_IDS=<agent-id> DRY_RUN=0 ./run -a do_spl_agent_identity_restore
```

<a id="ws-doc-4d1d5cd9-1979-47b2-9a10-5aa658a46273"></a>
## 4.1 Restart the tmux server

Every agent window lives in the tmux server, so a restart of the server ends all windows of the box. It is the owner's call.

- Do it with the box restart of section 7: the `@reboot` line then starts the server outside any lane.
- If the server is frozen and a box restart is not wanted, `do_tmux_restart` (in `csi-spl-utl`) ends it and starts a new one, in a scope of its own when the socket's owner lingers. It refuses to run without `TMUX_RESTART=1` and `OWNER_GO=<the id of the owner's go message>`.
- Never start a server by hand from inside an agent's window (Installation and configuration guide, "The tmux session").
- Afterwards check the server's memory group with the command given there.
- An agent's process can outlive its window. Such an agent cannot be seen in tmux or rung, but it still holds its issue. Before you start a replacement, make sure that the old process is gone and that its work is pushed, or two agents work on one issue.

<a id="ws-doc-d6bd7929-e839-4d3b-bfca-6ad92730a982"></a>
# 5 Quota and weekly limit handling

Watch the weekly vendor login quota (claude, grok). When a seat hits its limit:

1. Restart the agent as `<AGENT_USER>` (global CLAUDE.md).
2. Respawn the lane on the backup vendor that `do_spl_lane_mix` names for its task kind.

<a id="ws-doc-d76939b6-20d6-4f52-829f-0b9bb867bfdf"></a>
# 6 Load gate

The fleet runs at most 40 concurrent agent windows. The count below must stay at 40 or below.

```bash
sudo -u <OWNER_USER> tmux -S /tmp/tmux-1000/default list-windows -a -F "#{window_name}" | grep -cE "^([A-Za-z0-9][A-Za-z0-9._-]*: )?([acgmq]-[0-9]{3}|(CLE|GRK|AGY|QWN)-[0-9]+)"
```

<a id="ws-doc-a6110ade-6c65-43dc-a31b-d7f07cd01422"></a>
# 7 Box restart schedule

Restart each box weekly to apply updates and clear stale processes, during low-traffic periods, with the box restart action family. `BOX_RESTART_SLOT` is this box's slot index in cnf `env.box.restart.slots`. The action is a dry run unless `DRY_RUN=0`.

```bash
cd <CHECKOUT>/csi-spl-orc && sudo -u <OWNER_USER> env BOX_RESTART_SLOT=<n> DRY_RUN=0 ./run -a do_spl_box_restart_install_cron
```

<a id="ws-doc-f4cc500c-5338-4541-b604-6be49678133d"></a>
# 8 Incident runbooks

- **CI gate red**: see [CI gate reliability](https://github.com/csitea/csi-spl/blob/master/csi-spl-doc/specs/016-spool-testability/ci-gate-reliability-2026-09-21.md).
- **Deploy lag**: run `do_check_deploy_lag` and watch the GitHub workflow.
- **Agent stuck**: restart it with `do_spl_agent_identity_restore`.
- **Lease conflict**: run `LEASE_CMD=fleet-show ./run -a do_spl_dispatch_lease` and resolve the conflict by hand.

<a id="ws-doc-8246ccf4-79a2-4519-aed5-7fffaead7462"></a>
## 8.1 The box is slow: memory or CPU

A high load does not always mean too much work. Look at the memory pressure first:

```bash
head -2 /proc/pressure/memory
for s in $(find /sys/fs/cgroup -path '*spl-lanes.slice/*' -name '*.scope'); do echo "$(basename "$s") $(head -1 "$s/memory.pressure")"; done | sort -t= -k2 -rn | head -5
```

`some avg60=90` means that for 90% of the last minute at least one process waited for memory. On a healthy box it is near 0.

| what you see | what it means | what to do |
|---|---|---|
| pressure near 0, high user CPU (`us` in `vmstat 2 3`) | real work | fewer gates at once (`SPOOL_BOX_GATE_SLOTS`), no new lanes |
| high pressure, high system CPU (`sy`), and `free -g` shows memory available | one lane's memory limit is full | the second command names the lane. Check that the tmux server is not in its scope |
| high pressure and little memory available | the box itself is full | no new lanes, let the running gates end |

The box cron `rel-tmux-health` (`do_fleet_tmux_health_guard` in `csi-spl-utl`) looks every minute whether the tmux server is in a lane's scope, and reports `LANE_SCOPE` to the orchestrator.

When the tmux server is in a lane's scope, stop placing lanes on the box and ask the owner. The fix of 2026-12-17 moved the server and the other agents' processes into a scope of their own as root, with no agent stopped, and the pressure was gone within a minute. There is no named action for it yet.

Keep your own checks light: a loop that runs `sudo` once per process adds to the load.

<a id="ws-doc-764988da-b58a-4fae-843d-60302ca38bab"></a>
# 9 Purge a listed set of messages

`do_spl_msg_purge` (SPL-1641) deletes an exact list of messages, any sender, and archives their topics, in a cloud env. The list file holds one `<tenant> <msg_id> <task_id>` per line. It deletes the way the hub deletes a message (a hard delete; the revisions, reactions, deliveries and the other `ON DELETE CASCADE` rows go with it) and archives each topic the way the hub does (`archived_at` / `archived_by` on the topic's first remaining opening card and its DM mirrors), so the web UI lists the topic as archived and its link still opens it. An issue's discussion is skipped: it is archived with its issue.

It runs one transaction per tenant under that tenant's row-level security, as the env's project service account, and refuses unless every listed id exists in its task and the file holds `EXPECT_N` rows. Before each delete it writes the full rows to an undo journal, `<state dir>/msg-purge/<env>-<tenant>-<utc>.undo.tsv`. It is a dry run, counts only, unless `DRY_RUN=0`.

<a id="ws-doc-9aab74dd-e14f-4de2-9a5c-199dccc06ad4"></a>
## 9.1 Purge, plan

```bash
cd <CHECKOUT>/csi-spl-orc && ENV=<env> LIST_FILE=<list.tsv> EXPECT_N=<rows> ARCHIVED_BY=<HUM-id> ./run -a do_spl_msg_purge
```

<a id="ws-doc-64f3a91e-09da-45a6-b771-9ff9e2fdcf0c"></a>
## 9.2 Purge, apply

```bash
cd <CHECKOUT>/csi-spl-orc && ENV=<env> LIST_FILE=<list.tsv> EXPECT_N=<rows> ARCHIVED_BY=<HUM-id> DRY_RUN=0 ./run -a do_spl_msg_purge
```

<a id="ws-doc-9c533794-ca52-4d36-b147-045733d44103"></a>
## 9.3 Undo one tenant's purge

Puts the journaled rows back with every column they had and clears the archive stamps that run set where they still hold. Refused when any journaled message exists again.

```bash
cd <CHECKOUT>/csi-spl-orc && ENV=<env> JOURNAL=<file.undo.tsv> DRY_RUN=0 ./run -a do_spl_msg_purge_undo
```

<a id="ws-doc-fe780015-779b-47ea-b98c-a5c2223148f0"></a>
## 9.4 Replace one name in a whole workspace

`do_spl_workspace_name_redact` (SPL-10019) replaces one name in every text of one workspace: messages, issues, queue rows and every other text, list, JSON or byte column of a table with a `tenant_id`, found in the database's own catalog. The name comes from a file (`NAME_FILE`, one line), so it is on no command line and in no log. Matching ignores upper and lower case; the rest of a text stays byte for byte. Message ids in `DELETE_IDS_FILE` are deleted instead, and their topics are not archived.

1. **Dry run** (the default): prints the rows per table and column and writes the row keys to `<state dir>/workspace-name-redact/<env>-<tenant>-<utc>.ids.tsv`. A `BAD` line is a length limit the new text would break: choose a shorter `REPLACE_WITH`. A `CUT` line counts the issue titles that would pass 255 characters: their end is cut and closed with `…`. A lane's branch and repo and a queue row's placement get the text in lower case with hyphens, as they take no spaces. A `LEFT:` column is counted, never changed: a key, an append-only table, a table with no primary key or one the hub may not write.
2. **Real run** with `EXPECT_N`, the dry run's count: refused when the count differs. The scan locks no row, so a sign-in or a new message never waits for it (SPL-10035). The journal of every row is written first; then each `REDACT_BATCH` rows (default 200) are written in their own short transaction, which gives way after 0.5 s waiting for a row lock or 3 s in all. A row changed, deleted or held by someone since the scan is left as it is and counted (`SKIP <table> <rows>`): rc 1, run again. The output says how long the write took and its longest batch. It counts again at the end; rc 1 names each hit that is left.

```bash
cd <CHECKOUT>/csi-spl-orc && ENV=<env> TENANT_ID=<workspace> NAME_FILE=<file> REPLACE_WITH="<text>" DELETE_IDS_FILE=<ids> ./run -a do_spl_workspace_name_redact
cd <CHECKOUT>/csi-spl-orc && ENV=<env> TENANT_ID=<workspace> NAME_FILE=<file> REPLACE_WITH="<text>" DELETE_IDS_FILE=<ids> EXPECT_N=<rows> DRY_RUN=0 ./run -a do_spl_workspace_name_redact
cd <CHECKOUT>/csi-spl-orc && ENV=<env> JOURNAL=<file.undo.tsv> DRY_RUN=0 ./run -a do_spl_workspace_name_redact_undo
```

Nobody is pinged, no message moves, and no edit mark, revision or issue history row is written. A changed message keeps its old signature, which no longer fits its text: the web UI shows it, a box refuses it if the hub sends it again. The undo puts each changed column back where nobody has changed it since. After a run that stopped half way, the rows it never wrote count as back already. A label's tag is made again with a new id.

A lane that is still running writes its own scope, branch and repo again from its machine: run the action once more when such lanes have ended.

**Not reached:** rows the database hides from the hub's own login (each person's private notes and contacts, finance and tax tables, locked documents, the query log), file contents, sealed messages, other spellings of the name, and every copy already on a machine (inbox and archive files, local briefs, transcripts). An open browser tab shows the old text until it is reloaded.

The files in the state directory hold the old text (mode 0600). Delete the directory once the result is accepted; after that there is no undo.

<a id="ws-doc-3984b8de-d619-496a-9815-c998c80c9a32"></a>
## 9.5 Replace the name in the stored briefs of queue rows

`do_spl_workspace_brief_redact` is the second half of 9.4. A queue row's brief is a file of the hub's files bucket, named by its own sha256 in `fleet_asks.brief_sha`, so a changed brief is a new file. The action puts the new file, moves `brief_sha` in one transaction and deletes the old file last, and only when no row and no message names it. A row that is being placed is skipped and printed as `SKIPPED`, rc 1: run it again a few minutes later.

```bash
cd <CHECKOUT>/csi-spl-orc && ENV=<env> TENANT_ID=<workspace> NAME_FILE=<file> REPLACE_WITH="<text>" ./run -a do_spl_workspace_brief_redact
cd <CHECKOUT>/csi-spl-orc && ENV=<env> TENANT_ID=<workspace> NAME_FILE=<file> REPLACE_WITH="<text>" EXPECT_N=<rows> DRY_RUN=0 ./run -a do_spl_workspace_brief_redact
cd <CHECKOUT>/csi-spl-orc && ENV=<env> TENANT_ID=<workspace> BRIEF_UNDO_DIR=<directory of the run> DRY_RUN=0 ./run -a do_spl_workspace_brief_redact
```

The old briefs stay in `<state dir>/workspace-brief-redact/<env>-<tenant>-<utc>/` (mode 0600) for the undo: delete it once the result is accepted. The bucket itself keeps a deleted file for 7 more days (soft delete). A copy of a brief in a machine's own briefs directory is not changed, and queuing that copy again would store the old text again.

<a id="ws-doc-ef327e69-7c29-4904-8f06-25665a12395a"></a>
# 10 Gaps

- No named action for cleaning old spool messages by age or sender beyond `do_spl_session_prune` and `do_spl_topic_archive`; `do_spl_msg_purge` takes an exact list.
- No named action for quota monitoring.
- No named action to pause non-critical workflows.
- Tenant root keys: no action lists the required workspaces or checks for missing keys.
- No named action to move the tmux server out of a lane's memory scope (8.1).
- No close for an agent whose window is gone but whose process still runs: `tmux-close-window.sh` refuses it, `agent-id-reap.sh` keeps it, and `agent-id-retire.sh` does not end the process.
