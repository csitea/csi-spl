# 071: box runtime - one start/stop action, one deploy action

Status: **built; every open row decided** (checked 2026-12-05 on `origin/master` @ `1bc67fb6a`, section 9; owner decisions of msg `db31928b`, section 9.1): sections 4, 5, 7 and 8 are on master; the `pool-serve` row moved to spec 070 L3, the live measurement of rows T8 / T17 is follow-up SPL-7314 and the live 5.3 run is follow-up SPL-7315. History: v0.2 closed the 4.4 gap with the lease pause; v0.3 added section 7 (SPL-6239); section 8 is v0.6 (SPL-6318). Lane A (c-142) writes this spec and builds
`do_spl_pool_ctl` (section 4). Lane B builds `do_spl_box_deploy` (section 5)
on this contract. Draft 2026-10-03, c-142, on tree `origin/master` @
`e69fbb44`.
Related: [070 three-second response](../070-three-second-response/spec.md)
section 5.2 (`spool pool serve`, `do_spl_pool_serve`),
[068 peer seats](../068-peer-seats/spec.md) (the peer crons and poll loops),
[069](../069-ysg-box-out/spec.md) (the box crons manifest),
[SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md) (the lease).

`<cloud box>` and `<pc box>` stand for the two box tags, and `<box user>` for
the OS user that owns the crontab. Box tags and user names are banned
literals in this tree.

## 1. What the owner asked (HUM-10, prd t1 #spool-hub-devel, topic `55c97c00`, 2026-10-03, verbatim)

~19:21Z (msg `26ad0364`):

> "create a new discussion for the actual implementation of having a start and stop script for the whole pool software. The whole thing on the server side should be possible to start with one shell action: start something, run something, start/stop something. This will take care of all the starting and stopping of the runtimes."

~19:23Z (msg `7ec7f5f3`):

> "And then we would need to have some kind of a deployment shell action which, on any Linux box, would deploy, set up the cron, and do the needed installations, which will enable the running of the full server-side software successfully."

The first ask is `do_spl_pool_ctl` (section 4, lane A). The second is
`do_spl_box_deploy` (section 5, lane B).

## 2. The rule both actions follow

They **orchestrate the actions that exist**. Neither one re-implements a
start, a stop or a cron line. Every row below already has an action that owns
it. `do_spl_pool_ctl` calls that action. `do_spl_box_deploy` calls the
installers. A fix to one of those actions is its own narrow commit, never a
copy of its logic.

## 3. Inventory: what runs on a box today

Measured on `<cloud box>`, 2026-10-03 ~19:30Z, n=1 box, with `crontab -l`
(as `<box user>`) and `ps -eo user,pid,etimes,args`. The `<pc box>` figures
are c-001's, from ~19:25Z: its desk binary is built by `spl_host_spool` into
`$SPL_STATE_DIR/bin/spool` with a `.src` stamp. prd runs 1.1.3 with 14 hub-run
sidecars, dev runs 1 sidecar. So the native path holds on both boxes.

### 3.1 Long-lived processes (what `do_spl_pool_ctl` starts and stops)

| row | process | scope | starts with | stops with | checked by | measured on `<cloud box>` |
|---|---|---|---|---|---|---|
| `desk:<tenant>/<box>` | `spool hub-run`, one per (env, tenant, desk box), from `$SPL_STATE_DIR/bin/spool` | env | `do_spl_desk_up` through `do_spl_desk_up_all`, `_tenants` and `_boxes` (the desk-reconcile cron, every tick); `_tenants` skips a test or readiness desk (`spl_desk_test_tenant`: `rdy-<8 hex>`, `e2e-<6+>`, `seed-<name>`), whose run deletes its workspace (SPL-7184) | `ENV=<env> TENANT_ID=<t> DESK_BOX=<box> DESK_ALL=1 DRY_RUN=0 ./run -a do_spl_desk_down` | pid file `$SPL_STATE_DIR/desk/<t>/<box>/spool/.hub/hub-run.pid`, live, cmdline carries `hub-run` (`spl_desk_alive`); deeper: `do_spl_desk_check` | prd: 6 (t1 + 5 tenants), dev: 0 |
| `lease` | the dispatch lease loop: `renew` + `watch`, or `fleet` (with `LEASE_FLEET`); `do_spl_asks_tick` runs as its child | box (env = `LEASE_ENV` in `lease.conf`) | `LEASE_CMD=ensure ./run -a do_spl_dispatch_lease` (the desk-reconcile cron, every tick, unless `peer/crons.applied`) | `LEASE_CMD=stop ./run -a do_spl_dispatch_lease` | `flock` held on `<spool root>/dispatch/<verb>.run` (`spl_lease_running`); `LEASE_CMD=show` | `fleet` loop up 40624 s; `LEASE_ENV=prd` |
| `peer` | `do_spl_peer_poll`, one loop per OD seat (spec 068) | box | `./run -a do_spl_peer_ensure` (the `csi-spl:peer-ensure` cron once spec 068 L10 applies it) | `spl_peer_stop <seat>` (the same function `do_spl_peer_ensure` uses) | `flock` held on `<spool root>/peer/<seat>/poll.run` | none: no `<spool root>/peer/seats` |
| `pool-serve` | `spool pool serve` (spec 070 L3, Go) | env | `ENV=<env> ./run -a do_spl_pool_serve` (spec 070 5.2) | its pid file `<spool root>/pool/serve.pid` | the pid file, live, cmdline carries `pool serve` | not built: `spool pool serve -h` prints `unknown command "pool"` |

### 3.2 Cron lines (what `do_spl_box_deploy` installs)

| tag (`# csi-spl:<tag>`) | schedule | runs | installed by | on `<cloud box>` |
|---|---|---|---|---|
| `desk-reconcile` | `*/3` | `desk-reconcile-cron.sh`, dev | `do_spl_desk_install_service` (`ENV=dev`) | yes |
| `desk-reconcile-prd` | `1-59/5` | `desk-reconcile-cron.sh`, prd | `do_spl_desk_install_service` (`ENV=prd`) | yes |
| `unanswered-sweep` | `2-59/10` | `unanswered-sweep-cron.sh` | `do_spl_unanswered_sweep_install_cron` | yes |
| `agent-id-reap` | `*/15` | `agent-id-reap.sh` (`DRY_RUN=1`) | `do_spl_agent_id_reap_install_cron` | yes |
| `orch-rotate` | `5 * * * *` | `orch-rotate-cron.sh` | `do_spl_orch_rotate_install_cron` | yes |
| `dispatch-rotate` | `15 * * * *` | `dispatch-rotate-cron.sh` | `do_spl_dispatch_rotate_install_cron` | yes |
| `agent-identity-reconcile` | `* * * * *` | `agent-identity-reconcile.sh --apply` | `do_spl_agent_identity_install` | yes |
| `agent-boot-restore` | `@reboot` | `agent-boot-restore-cron.sh` | `do_spl_agent_boot_restore_install_cron` | yes |
| `weekly-full-scan` | `0 * * * *`, acts Fri 21:00 `Europe/Helsinki` | `weekly-full-scan-cron.sh` (iac) | `do_install_weekly_full_scan_cron` (iac) | yes |
| `box-update` | `0 0,12 * * *` UTC, gated on an hourly tick (`BOX_UPDATE_CRON_SCHEDULE`) | `do_spl_box_update` | `do_spl_box_update_install_cron` (`c8ec112d0`) | not measured |
| `box-cron:*` (every manifest row: 61 on 2026-12-16, main-checkout-ff below among them) | per `cnf/box-crons/box-crons.manifest` | box sessions, graft | `do_install_box_crons` (spec 069) | no |
| `box-cron:main-checkout-ff` | `*/5` | `main-checkout-ff-cron.sh`: the main checkout follows trunk, fast-forward only (SPL-8010) | `do_install_box_crons` | not measured |
| `peer-restart`, `peer-distill`, `peer-ensure` | spec 068 6.2 | the peer crons; they replace the two rotations and the sweep | `do_spl_peer_crons` (`APPLY=1`, owner's go) | no |
| `pool-serve` | `* * * * *` | `do_spl_pool_serve` | `do_spl_pool_serve_install_cron` (spec 070 L3) | not built |

Measure it again: `crontab -l | grep -o '# csi-spl:[a-z0-9:-]*$'`.

**Where the crons' code comes from (SPL-8010).** Two checkouts feed the
crontabs. The `<shared checkout>-desk-cron` one moves itself: every line that
runs from it starts with `git fetch` + `git checkout --detach origin/master`
under its lock (`spl_desk_cron_update_pre`). Since SPL-8698 only the first
line of an interval fetches: under the lock a line fetches only when
`<git dir>/desk-cron-fetch.at` (the epoch second of the last fetch) is
`DESK_CRON_FETCH_MIN_S` seconds old or more (default 50, set when the line is
installed; 0 = every line fetches); every line still checks out
`origin/master`. 14 lines in one minute on a fixture: 142 processes before,
63 after (`csi-spl-orc/src/bash/tests/desk-cron-fetch-once.tst.sh`: 1 fetch,
was 14). A line takes the new form when its install action runs again.

**The 1000-char line limit (SPL-8957).** Debian `cron` refuses a command over
1000 characters ("command too long") and with it the whole new crontab. With
the SPL-8698 prefix inlined (~440 chars) after the boot gate, the
`agent-boot-restore` `@reboot` line was 1159 chars and its install failed on
sat (2026-12-22 00:19Z; the old live line was 953). That line now calls the
prefix as a script, `<desk checkout>/csi-spl-orc/src/bash/scripts/desk-cron-update.sh
<checkout> <trunk> <lock wait> <fetch interval>` (`spl_desk_cron_update_call`),
which runs exactly the text `spl_desk_cron_update_pre` prints: same lock,
same fetch-once, same checkout, the job after it runs whatever its exit. 885
chars with the live paths. The boot gate stays inline: it waits for the
mounts that hold any script. The other lines keep the inline prefix.
Every desk-cron install action checks the crontab it would write with
`spl_cron_lines_fit` (`csi-spl-orc/lib/bash/funcs/spl-desk-cron-lock.func.sh`,
`SPL_CRON_LINE_MAX`, default 1000; comment lines not counted) before it prints
a diff or writes: a longer line is refused with one FATAL line and the
crontab is untouched, with `DRY_RUN=1` as well as `DRY_RUN=0`. The check sits
in `spl_desk_cron_diff` and `spl_desk_cron_write` and in the installers with
their own write (`do_spl_peer_crons`, the wd starter, `do_install_box_crons`,
`do_install_weekly_full_scan_cron`, `do_box_disk_guard_install`). Test:
`csi-spl-orc/src/bash/tests/cron-line-length.tst.sh`.

The `weekly-full-scan` rows (SPL-10377): `FAIL` is a finding, `DID NOT RUN` a
missing tool or a failed control, `TIMEOUT` a row or lint part out of time. The
scan looks for go in `/usr/local/go/bin` and for eslint where
`do_install_lint_tools` puts it, never in another user's home. Its gitleaks row
reads the refs of origin only, after a fetch of every branch; a failed fetch is
said in the report and the summary. `SEC_SCAN=secrets ./run -a do_sec_scan` reads
every local ref. Both name a finding's rule, file, line, commit and refs, and
both fail, as a scan that proved nothing, when their options select no commit.

Every other line (the box-cron
rows, the sweeps, the reaps, the identity and login checks)
runs from the MAIN checkout (`$APP_PATH`, on `master`; 26 crontab lines of the two box users on one box, 2026-12-15), which until SPL-8010
moved only as a side effect: a spawn's `_spawn_sync_main`
(`spawn-core.inc.sh`), a lane's closing step (5), or the 12-hourly
`box-update` line where it is installed. On a cordoned or quiet box those
crons ran old code for hours (2026-12-14: 04eb06272 from a 07:54Z cordon on;
`box-update` was not in that box's crontab). The box-cron row
`main-checkout-ff` (`*/5`, `csi-spl-orc/src/bash/scripts/main-checkout-ff-cron.sh`)
now fetches and fast-forwards the main checkout on its own, under
`<git dir>/main-checkout-ff.lock`. It only fast-forwards: a checkout off
`master`, with changed tracked files, or with commits not on trunk is left as
it is, logged every tick and reported once per state to the orchestrator.
Install it on a box from that box's main checkout, as the user that owns it:
`cd csi-spl-orc && BOX_CRONS_ONLY=main-checkout-ff DRY_RUN=0 ./run -a do_install_box_crons`.
Test: `csi-spl-orc/src/bash/tests/main-checkout-ff-cron.tst.sh`.

**The two programs git does not carry (SPL-9839).** The desk-cron checkout is
moved by git alone (the prefix above), so `csi-spl-api/src/go/spool-hub-api/bin/spool`
and `bin/spl-run-path` stayed old or missing there: each call warned "older
than its sources" and `./run` took the Bash path. `do_spl_box_update` does not
help: it builds the installed and the desk's `spool`, never these two. Now the
`go-cache-prune` tick (`*/5`, `prune-go-build-cache-cron.sh`) ends with
`do_spl_box_programs_build`
(`csi-spl-orc/src/bash/run/spl-box-programs-build.func.sh`) in the checkout it
runs from; no crontab line changes. It builds a program that is missing or
whose sources at HEAD differ from its `<bin>.src` stamp, at nice 19, one build
at a time per box (`$SPL_VAR_APP_DIR/box-programs/build.lock`), and renames it
into place. Over the box's load band (the hub's high mark, load5 / cpus), or
while the CPU guard sheds load, it waits for the next tick. A failed build
keeps the old program, writes one `FAIL` line to the line's `cron.out` and a
mark `<program>.<checkout>.failed`, which the daily box check reports as
`WARN program ...` (`build_fail=<n>`); the same sources are tried again after
an hour. A box whose `SPOOL_SHARED_BIN` is executable builds no `spool`: it
never reads the checkout's. It needs Go and, for `spl-run-path`, cargo with the
crate's pinned toolchain. By hand, in that checkout:
`cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_box_programs_build`. Test:
`csi-spl-orc/src/bash/tests/spl-box-programs-build.tst.sh`.

Go build caches are pruned by `do_prune_go_build_cache` on its own `*/5` crontab line (`# csi-spl:go-cache-prune`, installed like the box-stats cron by `do_setup_go_cache_prune_cron`): every hour, and on any tick where the filesystem that holds the cache is at or over 85% full. A cache whose user runs a Go build (a `go`, `compile`, `link`, `vet` or lint process of that user) is a `KEEP busy` line and loses only entries untouched for over `GO_CACHE_BUSY_MIN_AGE_MIN` (default 180 min), by the age step and then the 8G cap, oldest first; an executable entry counts by its directory's mtime and each age is checked again right before its delete (SPL-3110: Go refreshes a used entry's mtime once it is an hour old, so an entry a running build uses is never that old; SPL-2986: 2026-10-23 two pre-push api runs failed with go-build "no such file" when fresh entries were trimmed under them; skipping the whole busy cache let it reach 15G on sat the same day). A build that starts between an idle plan and its delete stops that run. On a critical disk the busy size cap goes deeper (SPL-3912): when the cache is over its cap and its filesystem is at or over the disk headroom guard's critical mark (`spl_box_disk_marks`, `DISK_HEADROOM_CRIT_PCT`, default 92), the cap step takes entries idle over 61 min instead of `GO_CACHE_BUSY_MIN_AGE_MIN`, with a `CRIT` line and `idle_min=` / `crit_pct=` on the cap `PLAN` line; the age step and a cache on a roomier disk keep the 180-min cut-off (sat 2026-10-27: an always-busy user kept 13G against the 8G cap and /mnt/data reached 93%). The busy size cap's cut-off follows the jobs that run (SPL-7353): 60 min + the oldest running go job's age + `GO_CACHE_BUSY_MARGIN_MIN` (default 10), no lower than 61 and no higher than `GO_CACHE_BUSY_MIN_AGE_MIN`, with an `INFO` line naming that job's age; a running job used an entry no earlier than its start, and Go keeps a used entry's mtime within the hour, so nothing it uses is older than that (sat 2026-12-06: some go job always ran, 15.4 GB was written in the 75 min after a reboot, the fixed 180-min cut-off let the cap take 591 MB of 15.9 GB excess and the cache sat at 24 GB against 8). Each run starts with one timestamped `START` line in `cron.out`.

The prune cannot keep up with a write rate, so the writers stay small. The api test scripts (`run-all-tests.sh`, `hub-pg.tst.sh`, `hub-gcs.tst.sh`, `store-pg-groups.tst.sh`, `hub-pg-groups.tst.sh` in `csi-spl-api/src/bash/tests/`) export `GOFLAGS="-mod=mod -trimpath"` (SPL-3171): without `-trimpath` a compile action id holds the package directory, so every lane worktree wrote its own copy of each package it tested. On sat, 2026-10-24, 5.72 GB of the box owner user's cache was born in one hour, ~90% of it compiled in four lane worktrees (the two caught in `ps` were running `hub-pg.tst.sh`); one hub-pg compile in a second worktree of the same sha added 262 MB, 0.45 MB with `-trimpath` (n=1). The flag makes `runtime.Caller` file names module-relative, so a test finds a repo file from its package directory (the `go test` working directory) instead. `go-test-trimpath.tst.sh` holds both. `build.sh` keeps building without `-trimpath`: it would drop `main.commit` from the build info (`build-stripped.tst.sh`).

The write side (SPL-3119): no test or script points go at a throwaway `GOMODCACHE` with the shared build cache. Without `-trimpath` every compile action id holds the package directory, so a build from a fresh module cache writes new third-party entries that no later run reuses: `build-warm-mod-cache.tst.sh` added 575089594 bytes to its caller's cache per run (n=2, go1.26.10, 2026-10-23) and now builds into its own `$T/build`; `go-cache-throwaway.tst.sh` refuses a script that sets one without the other. `build.sh` still builds without `-trimpath` (`build-stripped.tst.sh`: the flag hides `main.commit`), so this rule stays next to the test scripts' flag (SPL-3171).

On both boxes the box Go is go1.26.10 since 2026-10-21 (GO-2026-6809, the stdlib
crypto/x509 fix that reddened wf 15; owner HUM-10, t1 1e709e5c, poll 09f9bcfa and
msg ff5d4b5f; before it go1.26.9 since 2026-10-20, SPL-2717): `/usr/local/go` is a
symlink to `/usr/local/go1.26.10` (the official tarball, sha256 checked against
go.dev), `/etc/profile.d/go.sh` appends `/usr/local/go/bin` to every login PATH,
and the old trees stay as `/usr/local/go1.26.9` (and `/usr/local/go1.25.1` on the
main box). Measure it:
`readlink -f /usr/local/go` and `sudo -u "$SPOOL_AGENT_USER" bash -lc 'go version'`.
The next switch on any box runs through `cd csi-spl-iac && GO_VERSION=<X.Y.Z> GO_SWITCH_REASON=<why> AGENT_ID=<id> ./run -a do_box_go_switch` (SPL-2739, test `box-go-switch.tst.sh`): a dry run unless `DRY_RUN=0`, which needs the owner's go per box.

### 3.3 Not runtimes: never started or stopped by these actions

- **Agent windows and everything in them.** That covers the `claude` and
  other agent processes, their `spawn-*.sh` launchers and the
  `spool-notice-pane.sh` strips in the agent windows. They are interactive.
  The fleet tools own them. `spool_show_notice_pane` starts and respawns
  each strip in the seat's spool dir (`-c`, `SPOOL_NOTICE_PANE_V=9`), and
  `orphan-process-reap.func.sh` spares live seats' strips, live spool-dir
  args, and live tmux panes regardless of cwd (SPL-7818).
- **The hub.** Cloud Run (`20`), not a box process.
- **Another box.** Each box runs its own `do_spl_pool_ctl` from its own
  checkout, state dir and spool root.
- **The home review scratch sweep** (`cd csi-spl-utl && ./run -a
  do_sweep_home_review_scratch`, SPL-7105, SPL-7248, SPL-7288,
  SPL-10161). It runs as the home's user, a dry run unless `DRY_RUN=0`: by
  hand, or once a day from the box disk sweep's `homescratch` step
  (`csi-spl-orc/src/bash/scripts/box-disk-sweep.sh`), once per agent user, never
  as root (by name or uid 0). The agent users are the running user,
  `SPOOL_AGENT_USER` and the members of the spool group, but not a member that is
  a system account (uid under `UID_MIN` of `/etc/login.defs`, else 1000) or has no
  passwd entry: one `SKIP users of group` line per run names each and why
  (SPL-10233). An explicit `BOX_SWEEP_RUNLOG_USERS` is taken as it is. A home of
  `/` is never swept. The `runlogs` step takes the same users. The step starts the action with an empty
  environment (`env -i`) and sets each variable itself: `PATH`, `LC_ALL`, `HOME`
  (from passwd), `USER`, `LOGNAME`, `DRY_RUN`, `HOME_SCRATCH_NOGIT=0` and
  `HOME_SCRATCH_TMP_ROOTS` (plus `/mnt/data/tmp`). So no variable of the caller
  can loosen a KEEP rule or hide a lane worktree root; the spool root and the
  worktree roots are the box's own. Each user gets one log line,
  `HOME-SCRATCH user=<u> rc=<rc> removed=<n> (<MB> MB) kept=<n> dry_run=0
  kept_why=<reason>:<n>,...`; a user that fails stops no other. The step is off
  unless `BOX_SWEEP_HOME_SCRATCH=1`, which `do_box_disk_sweep_install_cron`
  writes on the cron line, so a box starts it at its next install. Off switch:
  that install with `BOX_SWEEP_CRON_HOME_SCRATCH=0`; a later one keeps the 0.
  The sweep keeps a dir that something outside it points into (`KEEP
  host-of:<path>`): a linked worktree's `.git` file or an
  `objects/info/alternates` line found under `HOME_SCRATCH_LINK_ROOTS`. That
  list defaults to the scan roots plus `/tmp`, `/var/tmp`
  (`HOME_SCRATCH_TMP_ROOTS`) and the lane worktree root (`SPL_WT_ROOT`); a
  root that does not exist is skipped, but when this box's lane worktree roots
  cannot be known (a bad or unreadable `box.env`, a missing paths library) or none is
  a dir, the run is refused: exit 2, one `REFUSE` line on stderr, nothing removed. An explicit
  `HOME_SCRATCH_LINK_ROOTS` wins. One `find -xdev` per root, with
  `node_modules` and the objects fan-out and pack dirs pruned; a root nested
  in another is walked once, unless it is on another device (its own mount,
  which the outer `-xdev` find never enters), then it is a find start too. The limit: git
  keeps no back-pointer for alternates, so a borrower outside every link root
  is still not seen, and its lender can be planned for removal.

## 4. `do_spl_pool_ctl` (lane A)

`csi-spl-orc/src/bash/run/spl-pool-ctl.func.sh`.

```
ENV=<dev|prd> POOL_CMD=<start|stop|status|restart|ensure> [DRY_RUN=1] ./run -a do_spl_pool_ctl
```

| param | meaning |
|---|---|
| `ENV` | required: `dev` or `prd` |
| `POOL_CMD` | `status` (default), `start`, `stop`, `restart`, `ensure` |
| `DRY_RUN` | `1` (default) prints what each verb would call and calls nothing. `status` is always read-only |
| `POOL_TENANT` | the tenant `start` seats live agents in. Default: `LEASE_TENANT` in `lease.conf`, else `t1` |
| `SPOOL_ROOT` | default `/var/spool-hub` |

### 4.1 Which rows a run acts on

- **env rows** (`desk:*`, `pool-serve`) belong to `ENV`.
- **box rows** (`lease`, `peer`) belong to the box env: `LEASE_ENV` in
  `<spool root>/dispatch/lease.conf`, default `prd`. A `start`, `stop` or
  `restart` acts on the box rows only when `ENV` is the box env. So
  `ENV=dev` never touches the prd lease. On `<cloud box>` today, `ENV=dev`
  acts on the dev desks and the dev `pool-serve` only.
- `status` prints every row, plus one `cron:<tag>` row for each tagged cron
  line (`running` = installed).

### 4.2 The verbs

| verb | does, in order |
|---|---|
| `start` | Removes the env's reconcile pause marker and, with the box rows, the lease pause. Then the desk rows: `do_spl_desk_up_all` (`TENANT_ID=$POOL_TENANT`), `do_spl_desk_up_tenants` (the other tenants), `do_spl_desk_up_boxes`, the same three steps a reconcile tick runs. Then `LEASE_CMD=ensure`, `do_spl_peer_ensure`, and `do_spl_pool_serve` when it is built. Every step is idempotent, so a second `start` is a no-op |
| `ensure` | The same as `start`, but it keeps a pause marker. While the env is paused (marker no older than `DESK_PAUSE_MAX_SECS`), it touches no row at all. While only the lease pause is fresh, it starts every row except the lease. This is the verb a cron may call |
| `stop` | Writes the pause marker `<spool root>/.desk-reconcile.<env>.pause` (body: `pool-ctl stop <utc> <user>`), so the reconcile does not re-seat what was just stopped. With the box rows, it also writes `<spool root>/dispatch/lease.pause`, so no reconcile tick (dev or prd) re-takes the lease (4.4). Then, in reverse order: stops `pool-serve` by its pid file, `spl_peer_stop` for each seat, `LEASE_CMD=stop`, and `do_spl_desk_down DESK_ALL=1` for each desk whose sidecar is live. A row that is already stopped or missing is skipped, so `stop` twice is a no-op |
| `restart` | `stop`, then `start` |
| `status` | One line per row: `<row> <running|stopped|missing> <detail>`. `missing` means the box has no such runtime: no `lease.conf`, no peer seat, or `pool serve` not built (detail: `not built yet (spec 070 L3)`). Exit 0 |

### 4.3 Safety

- **It kills only by a pid file or a lock that its own action wrote**: the
  desk sidecar's `hub-run.pid` (cmdline checked by `do_spl_desk_down`), the
  lease and peer `.run` locks, and `pool/serve.pid`. It never matches a
  command-line pattern and never runs `tmux kill-*`. Before it kills
  `pool-serve`, it checks that the pid is not a tmux pane's process and that
  its cmdline is `spool pool serve`. A pid file that points anywhere else is
  refused and left alone.
- **It touches this box only**: the local state dir and the local spool root.
- **prd**: `status` is read-only. A prd `start`, `stop` or `restart` needs
  the owner's go. Agents send the exact command to the orchestrator. This is
  a rule that reviews enforce, not code: `do_spl_pool_ctl` has no prd guard
  (owner HUM-10, t1 `c32655b8`, msg `db31928b`, 2026-12-05, answer 4 = A).

### 4.4 The lease pause (closed in v0.2)

`desk-reconcile-cron.sh` used to run `LEASE_CMD=ensure` on every tick, both
dev and prd, *before* it read the pause marker and regardless of it. So
the next tick re-took a lease that a `stop` had just released. The per-env
desk pause cannot hold the lease, because a rebox (spec 058 6.5) pauses the
desks and must keep dispatching.

The fix (c-001's go, 2026-10-03) adds a separate, box-level marker,
`<spool root>/dispatch/lease.pause`. The reconcile skips the lease ensure
while that marker is no older than `DESK_PAUSE_MAX_SECS` (1800 s). A stale
marker is ignored with a WARN, the same rule as the desk pause.
`do_spl_pool_ctl stop` writes it when it stops the box rows, and `start`
removes it. Gates: `desk-cron-trunk.tst.sh` check 10 and
`spl-pool-ctl.tst.sh` checks 3, 8 and 9.

### 4.5 A dirty desk checkout is recovered, never cleaned (SPL-2490)

The crontab line moves the desk checkout with `git checkout --detach
origin/master`. Tracked edits left in that checkout make the checkout fail,
and every tick then runs stale code. From 2026-10-02 the `desk-reconcile`
topic carried 16 such blockers, 11 of them `dirty:` (bug round 1 plan, row
03). When `desk-reconcile-cron.sh` finds HEAD behind trunk and tracked files
dirty, it now:

1. takes `<state dir>/recover.lock` with `flock -n`. When another tick holds
   it, or a git `index.lock` exists, it does nothing and the tick stays
   stale;
2. snapshots the staged and unstaged tracked changes with `git stash create`,
   checks that the snapshot still matches the tree, and stores it as
   `refs/rescue/desk-cron/<YYYYMMDDTHHMMSSZ>` (`-2`, `-3` ... when that
   second is taken);
3. resets the tracked files to HEAD and checks out trunk. It never runs
   `git clean` and never touches an untracked file. When trunk would
   overwrite an untracked file, git refuses the checkout and the tick stays
   stale. The work stays in the ref;
4. tells the orchestrator in a `desk-reconcile` blocker that names the ref.
   `git -C <checkout> stash apply <ref>` restores the work.

It recovers only a HEAD that is an ancestor of trunk. `DESK_DIRTY_RECOVER=0`
turns it off. Gate: `desk-cron-trunk.tst.sh` check 11.

A `stop` still holds for at most `DESK_PAUSE_MAX_SECS`, by design: a box
that was forgotten in the stopped state comes back by itself. A longer stop
removes the crons (`BOX_DEPLOY_CMD=remove`, section 5).

### 4.6 An idle desk tick is cheap (SPL-9452)

Measured on a 16-core box, 2026-12-24 16:25Z..16:58Z, tick code of
`origin/master`, every exited process counted with its CPU time (kernel
taskstats and the process connector, no event lost): a full prd tick used
156 CPU-s and ~23,700 processes (n = 5), a dev tick 37 CPU-s and ~2,900
(n = 11). At `*/5` and `*/3` that is 0.73 of a core together. Two causes took
most of a prd tick, and each is now done once:

- `do_spl_dispatch_subscribe` ran a `grep` or `awk` per channel, box and seat.
  It now reads a workspace's roster and subscriptions once into shell maps;
  the plan it prints and applies is the same.
- `do_spl_desk_up` read the cnf, judged the spool binary and ran `chmod -R`
  over the desk tree again for every seat. `spl_desk_once` runs each once per
  pass of `do_spl_desk_up_all` / `do_spl_desk_up_tenants` (`chmod -R` once per
  desk). The memory ends with the pass and holds successes only.

No step is skipped from one tick to the next, so EVERY tick is still a full
pass: a dead sidecar, a new agent, a retired agent and a changed workspace are
handled on the same tick as before, and a failed step runs again at once.
Gate: `desk-tick-process-count.tst.sh`.

## 5. `do_spl_box_deploy` (lane B)

`csi-spl-orc/src/bash/run/spl-box-deploy.func.sh`. It brings any Linux box
from a fresh checkout to a running server side, and back.

```
ENV=<dev|prd> BOX_DEPLOY_CMD=<install|check|remove> [DRY_RUN=1] ./run -a do_spl_box_deploy
```

`check` is read-only: it prints the plan and each prerequisite's verdict.
`install` and `remove` are dry runs unless `DRY_RUN=0`. Every step is
idempotent. It names no literal host, user, domain or box tag:

- the box tag comes from `spl_desk_box_default`;
- the user is `$USER`;
- the paths come from `$HOME`, `$APP_PATH` and `$SPOOL_ROOT`;
- the hub URL comes from the cnf (`env.dns.api_fqdn`, through `do_spl_desk_cnf`).

### 5.1 Prerequisites (checked first; `install` refuses and names every one that is missing)

| prerequisite | check |
|---|---|
| tools | `python3 yq flock curl setsid tmux git go crontab` resolve on the cron PATH (`desk-reconcile-cron.sh --check-tools`). With `BOX_DEPLOY_PKGS=1` and `DRY_RUN=0`, the missing ones are installed through the box's package manager with `sudo`, listed first. Go comes through `csi-spl-api/src/bash/use-go-toolchain.sh` |
| checkout | `$APP_PATH` is a main checkout on trunk (not a linked worktree: every installer refuses one) |
| self-updating cron checkout | `<shared checkout>-desk-cron` exists. `do_spl_desk_install_service` creates it when it is missing |
| spool root | `$SPOOL_ROOT` exists with the right owner and mode (`do_provision_spool_root`) |
| cnf | `$SPL_STATE_DIR/<env>.env.yaml` resolves (`do_spl_cloud_cnf`) |
| keys | the per-env key `~/.gcp/.csi/key-csi-spl-<env>.json` and, on a desk's first seat, the tenant root key (`ROOT_KEY_JSON`). Both are checked for presence only, never printed and never in git |

### 5.2 Steps of `install`

1. Prerequisites (5.1).
2. **Build the binary** through `spl_host_spool`
   (`csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh`). It writes
   `$SPL_STATE_DIR/bin/spool` plus its `.src` stamp, keeps a current build
   and refuses a downgrade. This is the only build step: `pool serve` is a
   subcommand of the same binary.
3. **Install the crons**: each installer of 3.2, called with `DRY_RUN=0`,
   for this env. That is `do_spl_desk_install_service` (`ENV=<env>`), the
   sweep, reap, identity, boot-restore and box-crons installers, the iac
   weekly scan, and either the two rotations or, once spec 068 L10 has
   applied, `do_spl_peer_crons`. `do_spl_pool_serve_install_cron` joins the
   list once spec 070 L3 lands. A failing installer stops the run and names
   the installer.
4. `ENV=<env> POOL_CMD=start DRY_RUN=0 ./run -a do_spl_pool_ctl`.
5. `POOL_CMD=status`. The run exits non-zero when a row the box should run
   (3.1, minus the `missing` rows) is not `running`.
   A stopped desk row the box does not run is named on one line and does
   not fail it (`box_deploy_drop_retired`): a desk `do_spl_desk_rebox`
   moved away (`rebox-seated.txt`, `rebox-retired/`); a stub whose pinned
   desk lives under another user (`spl_desk_moved_to`, spec 069 8.4: the
   box-update cron runs as the box user, the desks as `SPOOL_DESK_USER`,
   SPL-5847); an unpinned stub with no live sidecar, which nothing starts.

`remove` runs `POOL_CMD=stop`, then each installer's remove action
(`DESK_SERVICE_ACTION=remove`, `*_CRON_ACTION=remove`,
`BOX_CRONS_ACTION=remove`, ...). It keeps the state dir, the keys and the
spool root, which hold the inboxes.

### 5.3 Acceptance (lane B)

Lane B's test uses stub installers and a stub crontab. It shows that:

- `install` twice gives one line per tag;
- a missing tool is refused and named;
- `remove` leaves no `csi-spl:` line;
- a worktree `APP_PATH` is refused.

A run on `<pc box>` with `ENV=dev` then shows `POOL_CMD=status` all
`running`.

### 5.4 OS settings outside the default: encrypted swap (SPL-7324)

Owner HUM-10 (t1 `fc2df9b5`, msgs `b6dfe528`, `95033823`): every OS setting
that is not the default is kept in this repository, with the script that
applies it to a bare operating system. The swap setting is one of them (owner
pick A, msg `7465c43d`): a 4..8 GB swap file under `/mnt/data`, opened as
plain dm-crypt with a fresh random key from `/dev/urandom` on every boot.

```
cd csi-spl-utl && ./run -a do_box_swap_encrypted
cd csi-spl-utl && DRY_RUN=0 BOX_SWAP_GB=8 ./run -a do_box_swap_encrypted
cd csi-spl-utl && BOX_SWAP_CMD=remove DRY_RUN=0 ./run -a do_box_swap_encrypted
```

- It writes the file (mode 0600, root), one `/etc/crypttab` line
  (`<name> <file> /dev/urandom swap,plain,...`) and one `/etc/fstab` line
  on `/dev/mapper/<name>`, then attaches through `systemd-cryptsetup` and
  swaps on. A dry run unless `DRY_RUN=0`; a second run changes nothing.
- It refuses while any active swap is plain, when free space is below the
  file plus `BOX_SWAP_MARGIN_GB` (4), and when a line of the same name
  differs. `do_spl_box_seat_check`'s swap row passes only no swap, zram or
  dm-crypt swap, so plain swap is never the fix.
- Needs the `systemd-cryptsetup` package (the crypttab generator).
- Code `csi-spl-utl/src/bash/run/box-swap-encrypted.func.sh`, test
  `csi-spl-utl/src/bash/tests/box-swap-encrypted.tst.sh` (a fake root; plain
  swap present is its red control).

### 5.5 Box upkeep actions (SPL-7641)

Approved on the daily box report (owner poll `5a4af031`, msg `1078769b`):

- **Per-core lane cap (A)**: `do_spl_box_pick` (`csi-spl-orc/src/bash/run/spl-box-pick.func.sh`)
  holds a NEW lane on a box once its live task lanes in the hub registry
  (excluding `BOX-0`, role seats `001..003`, and standing `Seat brief:` /
  `role` / `seat` scopes) reach `floor(env.box.lanes_per_core * cpus)` (cnf
  `csi-spl-cnf/csi-spl/all.env.yaml`, default `1.0`; `BOX_PICK_LANES_PER_CORE=0`
  disables). The lanes are the ones the box RUNS, however old their rows are
  (its BOX-0 row, as `max_lanes` below; SPL-8101). A BOX-0 scope is cut at 500
  characters: when that cuts its `live=` list, the box's other live rows are
  added, at most up to its latest sample's `agents_live`, which is never cut.
  Every box at cap emits `pick=hold` naming each box's `live/cap`
  count (and any box also past CPU overflow); when a box's own `max_lanes` is
  the cap that binds, the text says `lane cap` and names each box's cap. Logged review seats keep their
  bypass of this cap (`BOX_PICK_REVIEW_SEAT=1`, `spl_spawn_place_seat_past`
  in `spl-spawn-place.func.sh`). Test: `csi-spl-orc/src/bash/tests/spl-box-pick-lanes-per-core.tst.sh`.
- **Per-box limits (SPL-7875)**: what ONE box may take, on top of the fleet
  rules; every key is optional and a box with none is judged as before. Code
  `csi-spl-orc/lib/bash/funcs/spl-box-limits.func.sh`, read by `do_spl_box_pick`:

  | key | the box is not picked when |
  |---|---|
  | `max_lanes` | its RUNNING task lanes reach it, however old they are: the `live=` ids of its BOX-0 row, plus lanes started and minus lanes done since (SPL-8040; a BOX-0 row over 1 h old is not used, then the rows under 2 h count). The per-core cap uses the same count (SPL-8101). The cap with the least room left counts; review seats keep their bypass of both |
  | `min_free_gb` | its latest sample's `mem_avail_kb` is under it, or missing; review seats and the every-box-degraded fallback do not pass it |
  | `disk_mounts` | ANY listed mount is at or over the disk headroom mark (85 %), in place of the first of `/mnt/data`, `/` alone; a listed mount the sample lacks is named on the box's line |
  | `review_seat_overflow_pct` | for a review seat only: its load is at or over this % of its high, in place of the fleet's mark (200 % since SPL-9529); 0 = no review seats |
  | `min_idle_pct` | while the free-capacity rule (`env.box.pick.room`, spec 206 section 2.5.1) is on: its CPU idle is under it, in place of the room floors; a value outside 0..100 holds the box (SPL-8333) |

  Set them in the cnf, `env.box.pick.per_box.<box>`. A box id this public repo
  may not name has them in the private overlay's list section `box_pick`, one
  item per box, which wins per key:

  ```yaml
  box_pick:
    - <box> max_lanes=4 min_free_gb=6 disk_mounts=/,/home review_seat_overflow_pct=100
  ```

  `OVERLAY_SECTION_FILE=<file> DRY_RUN=0 ./run -a do_spl_private_overlay_merge`
  writes it on the overlay's master box; every box that runs the pick needs the
  overlay (`do_spl_private_overlay_pull`), else a WARN says the limits come from
  the cnf alone. A value that does not read holds its box (`LIMITS ...: not
  picked`). A row pinned to a held box waits with the same reason
  (`spl_spawn_place_pin_full`, hold class `box limits`). The sample
  (`do_post_box_stats`) already carried the free memory and every mount. Test:
  `csi-spl-orc/src/bash/tests/spl-box-pick-per-box.tst.sh`.
- **`/mnt/data/tmp` age-out (C)**: `do_fleet_logrotate_install`
  (`csi-spl-utl/src/bash/run/fleet-logrotate-install.func.sh`) appends a
  `tmpfiles.d` rule (`e /mnt/data/tmp - - - 3d`, default `abcmABM` age-by so
  freshly extracted `tar`/`npm`/`corepack` scratch with old archive mtimes is
  spared; age configurable via `FLEET_LOGROTATE_DATA_TMP_AGE_D`) to
  `/etc/tmpfiles.d/csi-spl.conf` only where `/mnt/data` exists. Test:
  `csi-spl-utl/src/bash/tests/fleet-logrotate.tst.sh`.
- **Guarded swap reset (D)**: `cd csi-spl-utl && ./run -a do_box_swap_reset`
  (`csi-spl-utl/src/bash/run/box-swap-reset.func.sh`) runs `swapoff -a && swapon -a`
  only when `available RAM > used swap + BOX_SWAP_RESET_MARGIN_GB` (default 4 GB)
  and `load1 < nproc`. `DRY_RUN=1` by default prints the measured numbers and
  plan; any failed guard refuses (exit 1) with the reason. Preserves encrypted
  dm-crypt swap mappings from `do_box_swap_encrypted` (never stops
  `systemd-cryptsetup`, and refuses if an active `CRYPT-*` swap lacks an auto
  `/etc/fstab` entry). If `swapoff -a` or `swapon -a` fails, runs `swapon -a`
  once to restore swap and prints `FATAL` with the `/proc/swaps` post-state.
  Test: `csi-spl-utl/src/bash/tests/box-swap-reset.tst.sh`.

## 6. Lanes

| lane | owns | done when |
|---|---|---|
| A (c-142) | this spec, `spl-pool-ctl.func.sh`, `tests/spl-pool-ctl.tst.sh` | stub test: start then status = all running, stop then status = all stopped, stop twice = no-op, `pool serve` absent = "not built yet", an interactive pane is never killed. Each check has a failing control |
| B | `spl-box-deploy.func.sh` and its test | 5.3 |

## 7. Refresh now: a box sample within 10 s of a click (SPL-6239)

Status of this section: **draft v0.3, for a cross-vendor spec review**. Docs
only: nothing below is built. Written 2026-11-22 by c-176 on tree
`origin/master` @ `8d7782cc3`; every `file:line` below is on that tree.
Extended by [section 8](#8-actual-box-values-from-one-snapshot-htop-df-and-du-spl-6318) (SPL-6318: actual `htop`, `df -P` per mount and `du` top-10 directories from one timestamped snapshot, superseding the configured/daily display on Monitoring > Boxes).

### 7.1 The ask

The owner (HUM-10, t1 topic `78f0138c`, msg `cfc8ec2b`, 2026-11-22 08:32Z),
verbatim:

> "As the Admin I want to have the means to see the RAM and disk utilization rates on the boxes within 10s of a click on a refresh button"

The dispatcher's plan in that topic (msg `fb111060`): the hub asks each
connected box for a sample over its open connection; the box answers with the
same sample as its 5-minute one; the page shows each box's sample age and
marks a box that did not answer within 10 s as old; only admins may click;
clicks are rate-limited. This section follows that plan. Where it differs or
says more, 7.11 lists it.

### 7.2 What exists (measured on `8d7782cc3`)

| part | where | what it does today |
|---|---|---|
| the 5-minute sample | `csi-spl-orc/src/bash/run/post-box-stats.func.sh:23-42` (`do_post_box_stats`), run by the `*/5` `# csi-spl:box-stats` cron (`box-stats-cron.sh`, `do_setup_box_stats_cron`) | reads `/proc/loadavg`, `nproc`, `/proc/meminfo`, the live panes and `df`, then `spool box-stats put` on a one-shot `role=cli` session |
| the sample's fields | `csi-spl-orc/src/bash/run/spl-lane-map.func.sh:745-760` (`spl_lane_box_sample`), `:769` (`spl_lane_box_disks`: `timeout 10 df -kP -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs`, at most 16 mounts) | `{box, load1, load5, load15, cpus, mem_total_kb, mem_avail_kb, swap_used_kb, agents_live, disks[]}` |
| the box CLI | `csi-spl-api/src/go/spool-hub-api/cmd/spool/box_stats.go:38-74` | `box-stats put` sends lane_op `box_stats_put` |
| the hub, box side | `internal/hub/box_stats.go:144-184` | `box_stats_put`: `At` = the hub's clock, `WriterBox` = the session's box, `AppendBoxStat` |
| the hub, browser side | `internal/hub/box_stats.go:37-40`, `:104-137` | `GET /v1/tenant/box-stats?box=&since=` under `audit.read`, minus the boxes the box-owner lock hides (`lockViewFor`, `box_lock_view.go:133`) |
| the table | rdb `0117_box_stats.sql`, `0121_box_stats_disks.sql`; `internal/store/box_stats.go:22` (`BoxStatsRetention` 30 days), `:25` (`BoxStatsMax` 20000 rows per list) | append-only, pruned by the hub's retention sweep (`box_stats.go:43`) |
| the box's open socket | `internal/hub/ws.go:403-422` (`register`: one `role=box` session per (tenant, box), last hello wins), `:454-458` (`boxSession`); client `internal/hubclient/hubclient.go:593-640` (`readLoop`, a `switch f.Type`) | the desk sidecar `spool hub-run` (`cmd/spool/hub.go:1298`) keeps it; the hub closes it at `SPOOL_HUB_WS_MAX_LIFE` (5 min) and the box redials (`ws_maxlife.go:30`, `rotateGrace` 15 s) |
| hello features | `internal/wire/wire.go:121-147` (`backfill`, `fallback`, `commit`, `live_ack`, `kinds13`) | how the hub knows what a box client understands |
| two hub instances | cnf `env.hub.cloud_run.max_instances` = 2 | a box's socket may sit on the other instance; cross-instance fan-out is Postgres LISTEN/NOTIFY (`internal/store/wake.go:19`, `internal/hub/wake.go:28`) |
| the agent-run report | `internal/hubclient/agent_run.go:41` (`AgentRunReport`), wired at `cmd/spool/hub.go:1234` | which roster agents run, from the dispatch lease's liveness file |
| the pages | `csi-spl-wui/src/pages/monitoring/boxes/index.vue:189-193` (box stats since 1 h, under `audit.read`), `[id].vue:87-92` (NOW: the latest sample and its age), `[id].vue:242-260` (`loadStats`, which already has a quiet re-read) | no refresh button: `grep -niE 'refresh\|reload'` on both pages -> 3 lines, all in `[id].vue`: the `loadStats` comment (`:245`) and the roster refresh (`:322`, `:324`). `[id].vue:328` re-reads quietly every 5 min while the tab is visible |

Two facts differ from the lane brief: the 5-minute sample comes from the
box-stats cron, not the lane-map tick (`post-box-stats.func.sh:11-12`; the
lane-map's `LANE_BOX_ROW_S` only rate-limits the BOX-0 row it refreshes on
the same run); and the disks column is rdb `0121`, while `0118` is
`0118_fleet_load_target.sql`.

### 7.3 The flow and its 10-second budget

1. The admin clicks **Refresh** on Monitoring > Boxes (the list or one box).
2. The browser sends `POST /v1/tenant/box-stats/refresh` (body `{}` for every
   box, or `{"box": "<id>"}`).
3. The hub checks the permission and the limits (7.5), picks the boxes to
   ask (7.6.2), mints one request id per box and announces each on the
   NOTIFY channel `spool_box_sample` (payload `<tenant>|<box>|<req>|<deadline unix ms>`).
4. Every hub instance listens. The one that holds that box's `role=box`
   socket, with the hello feature `box_sample`, writes it a `box_sample`
   frame (`msg_id` = the request id). An instance that holds no such socket
   keeps the request until its deadline: a box that says hello in that time
   gets the frame then (the 5-minute socket roll).
5. The box's `spool hub-run` collects the sample (7.6.3) and writes one
   `box_sample_put` frame on the same socket. No new dial and no new hello.
6. The instance that holds the socket checks the request id, stores the
   sample in `box_stats` exactly as a tick sample (`At` = the hub's clock),
   and drops the request.
7. The requesting instance reads `box_stats` for the asked boxes every 250 ms
   and answers as soon as every asked box has a row newer than the click, or
   at its wait cap, whichever comes first.
8. The page renders each box's row, its age, and the stale mark (7.4).

| step | share of the 10 s | basis |
|---|---|---|
| 1-2 browser to hub | 0.5 s | not measured |
| 3-7 the hub wait, all inside its 7.0 s cap (the sub-rows below are its parts, not added to it): | | |
| 3 checks, box list, NOTIFY | 0.2 s | not measured |
| 4 NOTIFY to the socket's instance, frame written | 0.3 s | not measured (the message wake-up rides the same mechanism) |
| 5 box collects | 3.0 s cap | `df` under a 3 s timeout; the rest is `/proc` reads. Measured: the `spl_lane_box_disks` `df` command took 4, 6, 4, 6, 5 ms on one box, n=5, 2026-11-22 |
| 5-6 frame back, `AppendBoxStat` | 0.3 s | not measured |
| 7 the requester sees the row | 0.25 s | the poll interval |
| hub wait cap (steps 3-7, the sum of the parts above is 4.05 s worst case) | **7.0 s** | `SPOOL_HUB_BOX_REFRESH_WAIT`, cnf `hub.env` |
| 8 answer to render | 1.0 s | not measured |
| slack | 1.5 s | |
| **total** | **10 s** | 0.5 + 7.0 + 1.0 + 1.5 |

The hub never holds the request past the cap: a box that did not answer by
then is stale (7.4). Build row T8 measures the real click-to-render time on
dev before the issue closes.

### 7.4 What the page shows per box

- **Every box keeps a row.** The answer carries each asked box's newest
  sample, fresh or not. A box is never blanked by a refresh, and nothing
  shows a value it did not measure.
- **Its age**: "12 s ago" from the row's `at` (the hub's clock), with the
  exact time as the title, as `[id].vue:92` does today.
- **Its state**, one of:

| state | when | shown as |
|---|---|---|
| `fresh` | the box answered within the wait, row `at` >= the click | the age only |
| `recent` | not asked: its newest sample is younger than the per-box limit (7.5) | the age only; no box is sampled twice inside the limit |
| `stale` | asked, no answer by the cap (socket down, an old binary, a hung box) | its last sample, its real age and a "no answer within the wait" mark (the hub's 7 s cap, 7.3) |
| `never` | asked, no answer by the cap, and no sample at all in the retention (a pinned box whose cron never wrote and whose socket did not answer) | the page's existing "No current sample yet." (`boxes.now_none`, `csi-spl-wui/i18n/locales/en.json:2554`) |

- The Refresh button is disabled while a refresh runs, and shows the time
  the last one ended.

#### 7.4.1 The summary table at the top (owner follow-up)

The owner (HUM-10, t1 topic `78f0138c`, msg `f87c349b`, 09:18:14Z), verbatim;
the post ends mid-sentence:

> "Also, although UI has to be changed, the most essential info per box should be on the top in a single table, in one row, one box, and then the attributes on the table. Then the rest of the info could be as"

So Monitoring > Boxes (`index.vue`) opens with **one table: one row per box,
one column per key attribute**. Today the page is a list of cards, one per
box, each with its facts under it (`index.vue:38-73`, `MonitoringBoxFacts` at `:70`);
there is no table.

| column | value | source (all exist on `8d7782cc3`) |
|---|---|---|
| Box | the box tag and its online dot, a link to `/monitoring/boxes/<id>` | the roster row, as the card's link today |
| RAM used % | `memUsedKB / (memUsedKB + memAvailKB)`, rounded up as `diskUsedPct` rounds (`box-resources.mjs:95`); a new helper beside it, since `currentOf` returns the two numbers, not the percent | `currentOf` (`utils/box-resources.mjs:178`) |
| RAM free | `memAvailKB`, through `formatKB` (KiB, MiB or GiB as it picks) | `currentOf`, `formatKB` (`box-resources.mjs:286`) |
| Fullest disk | its mount and its used %, df's Use% | `lowestDisk` + `diskUsedPct` (`box-resources.mjs:108`, `:95`) |
| Load / CPUs | `load1` / `cpus` | `currentOf` |
| Agents live | `agents_live`, the existing field (a refresh sample's value comes as 7.6.3 says) | `currentOf` |
| Sample age | "12 s ago", the exact time as the title | the row's `at` |
| State | the 7.4 mark: none for `fresh` / `recent`, "stale" for `stale`, `boxes.now_none` for `never` | the refresh answer; before any refresh, none |

Rules:

- **One row per box of this workspace**, in the order the list uses today
  (online, then offline). The filter above the list filters the table too.
  The groups of other workspaces (`index.vue:74`) stay below it as today:
  this workspace's box stats do not cover them.
- **Every number comes from the box's newest sample**, the same row the card
  shows (`latestBoxStat`, `box-resources.mjs:153`), so the table and the
  details below it never disagree. A box with no sample shows the page's
  existing "No current sample yet." (`boxes.now_none`) across its reading
  cells, never a 0, until a refresh fills it (7.6.2).
- **The Refresh button (7.6.4) sits on the table's header**, and a refresh
  updates the table's rows, ages and marks in place.
- **Without `audit.read`** (today's rule for box stats, `index.vue:191`) the
  reading columns are not drawn: the table shows Box only.
- **Narrow screens**: below 640 px the table keeps Box, RAM used %, Fullest
  disk and Sample age; the other columns move into the row's title text.
  The page never scrolls sideways.
- Every header and mark is a translation key (`developer-guide.md` 3.4).

**Below the table** the per-box details stay as they are today (option A).
This waits on the owner's answer to the poll in the same topic (msg
`c9db41d2`): A as today, one section per box; B folded per box, opened by
its row; C on a separate page per box. A different answer changes only
build row T9 and its e2e test, not the hub or the box.

### 7.5 Who may click, and the limits

**Who: `tenant.settings`**, so `biz_owner` and `admin` (`internal/rbac/rbac.go:271-281`).
Seeing box stats stays `audit.read` (adds `product_owner`). Why: a refresh
makes every box do work, so it is an operator action, not a read; the owner
asked it "as the Admin"; and an existing permission needs no rbac migration.
The other choice was a new `boxes.refresh` permission, granted to the same
two roles: cleaner names, at the cost of an rbac change. The reviewer may
pick it; this spec proposes `tenant.settings`. Without the permission the
button is not drawn and the route answers 403.

**Limits** (cnf `hub.env`, the defaults named here):

| limit | default | what happens |
|---|---|---|
| per box, hub side: `SPOOL_HUB_BOX_REFRESH_MIN_S` | 60 s | a box whose newest sample (tick or refresh) is younger is not asked; it answers `recent` |
| per tenant, in flight | 1 | a click while one runs joins it and gets the same answer |
| per tenant, per rolling hour: `SPOOL_HUB_BOX_REFRESH_PER_H` | 12 | the 13th answers 429 with `Retry-After` |
| per box, box side: `SPOOL_BOX_SAMPLE_MIN_S` | 30 s | `spool hub-run` answers at most one `box_sample` per 30 s, whatever the hub sends; a frame inside it is logged and dropped |
| unsolicited answers | refused | the hub stores a `box_sample_put` only for a request id it issued for that (tenant, box) and whose deadline has not passed, so a box cannot write extra samples this way |

So a box samples on demand at most once a minute through the hub, and at
most twice a minute even with a faulty hub.

### 7.6 The build

#### 7.6.1 Wire

`internal/wire/wire.go`, three constants:

- `TBoxSample = "box_sample"`: hub to box, `msg_id` = the request id. No body.
- `TBoxSamplePut = "box_sample_put"`: box to hub, `msg_id` = the request id,
  `lane` = one sample object, the same JSON as `box_stats_put` (no new field).
  Fire and forget: the hub sends no reply; a refused sample is logged on the
  hub with the reason (the `store.CheckBoxStat` text).
- `FeatureBoxSample = "box_sample"`: the hello feature of a box client that
  answers `box_sample`. The hub asks no socket without it, so an old binary
  gets no frame it would mis-route, and its box reads `stale`.

The hub writes both `Box` and `WriterBox` of a refresh sample from the
session (`x.box`); the frame's `box` field is ignored. This is stricter
than `box_stats_put`, which takes `WriterBox` from the session but keeps
`Box` from the frame (`box_stats.go:176`, returned at `:184`; review W1).
The asked unit is a pinned box (7.6.2), the id a `role=box` socket
registers under (`ws.go:403-422`, `x.box`), so the stored row lands under
the id the page matches rows by (`latestBoxStat`).
A box whose 5-minute cron writes another `box` than its desk id
(`LANE_BOX`) already does not match its roster row today; T8 names any
such box on dev.

#### 7.6.2 Hub

New file `internal/hub/box_refresh.go`:

- the route `POST /v1/tenant/box-stats/refresh` (+ `OPTIONS`), beside
  `routeBoxStats`;
- the boxes it asks: **every pinned box the page lists**: `Store.ViewBoxes`
  (`internal/store/store.go:286`; Postgres reads `FROM pins LEFT JOIN roster`,
  `view_postgres.go:53-59`, so a pin whose box announced no agents is still
  a row), the same detail the page builds its rows from (`hub/view.go:348`,
  `index.vue:115`, `box-rows.mjs:76`), minus a revoked pin (`ViewBox.Revoked`),
  minus the browser pseudo-box `box-wui` (`BROWSER_BOX`,
  `csi-spl-wui/src/utils/view-api-core.mjs:180`, which the page skips too),
  minus the ones `lockViewFor` hides from this actor, minus the `recent`
  ones; or the one box named, under the same rules. Not `Store.Roster`
  (`store.go:259`): it holds only boxes that announced agents (Postgres
  `SELECT box_id, agent_id FROM roster`, Memory drops an empty set), so a
  pinned box with a live socket and no agents would be listed and not asked
  (review W1 on `b130fc296`). Whether the box has a sample does not matter:
  a box with a live socket whose 5-minute cron wrote nothing (no sample in
  24 h, or none at all) is asked like any other, and its row fills on the
  answer (review W3 on `3a806f18c`). A pinned box with no socket anywhere
  reads `stale`, or `never` when it has no sample;
- the pending map `req -> {tenant, box, deadline}` on every instance (keyed
  by request id, row T5; review N1 on `aabb27ef2`), fed
  by the NOTIFY listener (a new channel on the listen connection that
  `RunWake` already holds; `store.BoxSampleWaker`, Memory and Postgres, so
  the tests run two hub servers on one Memory store as two instances, as
  `memWake` does for the message wake-up);
- on a NOTIFY: when this instance holds the box's socket with the feature,
  write `box_sample`; on a `role=box` hello: when a pending request for that
  box is still inside its deadline, write it then;
- `case wire.TBoxSamplePut` in the session's frame switch (`ws.go`, beside
  `case wire.TCommit` at `:193`): check the pending request id, decode with
  `DisallowUnknownFields`, `CheckBoxStat`, `AppendBoxStat`;
- the answer: `{asked_at, wait_ms, boxes: [{box, state, row}]}`, `row` the
  same `store.BoxStat` the GET returns, `state` one of 7.4;
- one request per box (row T6, review N1/N2): a click does not ask a box
  that already has a pending request inside its deadline on this instance
  (every instance's announce reaches every instance), it waits on that one.
  Two requests for one box are outstanding only when two instances ask it
  within one NOTIFY's latency; the request-id key then keeps both, each
  gets its own frame and each answer is stored once (`box_sample_put` of an
  id already taken stores nothing). Test: `TestBoxRefreshOneRequestPerBox`;
- the per-tenant limits of 7.5 (one run in flight, `_PER_H` starts per
  rolling hour) are held in each instance's memory, so with two instances a
  workspace can start up to twice `_PER_H` in an hour; the per-box limit
  (`_MIN_S`, read from `box_stats`) and the one-request-per-box rule hold
  across instances. A joined click starts nothing and is not counted, and
  gets the run's answer filtered to its own lock view.

#### 7.6.3 Box

New file `internal/hubclient/box_sample.go`, and `case wire.TBoxSample` in
`readLoop` (`hubclient.go:612`), handled off the read goroutine so a slow
`df` never stalls deliveries:

- `load1/5/15` from `/proc/loadavg`, `cpus` as `nproc` counts it (the
  process's CPU affinity), `mem_total_kb`, `mem_avail_kb`, `swap_used_kb`
  from `/proc/meminfo`: the same sources and the same arithmetic as
  `spl_lane_box_sample`;
- `disks` from the same `df -kP -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs`
  command under a 3 s timeout (the tick allows 10 s), parsed as
  `spl_lane_box_disks` parses it: the same mounts, at most 16, `used_kb`
  when df prints it; a timeout sends `disks: []`, as the tick does on an
  unreadable df;
- `agents_live`: the number of roster agents the `AgentRunReport` says run.
  This is the one field whose source differs: the tick counts live panes
  (`spl_lane_live_here`), which the desk sidecar's user may not be able to
  read. When the box has no fresh report, the hub copies `agents_live` from
  the box's newest tick sample. The owner asked for RAM and disk, so the
  agent count is not part of the ask; T2's parity test names the difference;
- the 30 s box-side guard (7.5);
- `FeatureBoxSample` added to the hello features of `role=box` sessions.

The desk sidecar binary is rebuilt by `spl_host_spool` on the desk-reconcile
tick (section 5.2 step 2; the reconcile cron is section 3.2), so boxes pick it up without a deploy step. Until a box
runs it, the feature is absent and the box reads `stale`.

#### 7.6.4 WUI

- `utils/spool-client-lazy.mjs` (beside `boxStats`, `:966`): `refreshBoxStats(ctx, { box })`;
  its type in `csi-spl-wui/src/types/mjs-shims.d.ts` (beside `:151`).
- A `BoxRefreshButton.vue` on `monitoring/boxes/index.vue` (all boxes) and
  `[id].vue` (this box), drawn only with `tenant.settings`.
- The summary table (7.4.1), a `BoxSummaryTable.vue` at the top of
  `monitoring/boxes/index.vue`, built by row T9 before the button.
- `utils/box-resources.mjs`: merge the answer's rows into the page's rows and
  keep each box's `state`; `[id].vue` re-reads its history quietly
  (`loadStats(true)`, `:242`) after the answer.
- Every new string is a translation key in every locale file
  (`developer-guide.md` 3.4), with the fleet's language check before it
  ships.

#### 7.6.5 Migration and cnf

No migration: the refresh sample is a `box_stats` row like the tick's (7.7)
and the permission exists. The new hub settings
(`SPOOL_HUB_BOX_REFRESH_WAIT`, `_MIN_S`, `_PER_H`) are cnf `hub.env` keys,
rendered by tpl-gen in the same commit.

### 7.7 Stored, and the retention effect

**A refresh sample is stored in `box_stats`, like the tick's.** It has to be:
the instance that holds the socket is often not the instance that holds the
browser's request, and the table is how the answer crosses between them. It
also keeps the page consistent: a reload after a refresh shows the same
sample, not the older tick one.

The effect, with the limits of 7.5:

- **rows**: at most 12 refreshes per hour per tenant, so at most 12 extra
  rows per box per hour, beside the 12 tick rows. At that cap for all 30
  days one box holds (12 + 12) x 24 x 30 = 17280 rows, under `BoxStatsMax`
  (20000, `store/box_stats.go:25`); one click an hour gives 9360. Two boxes
  at the cap over a full 30-day list are 34560, over the cap, as two boxes'
  tick rows alone already fill most of it (8640 each); the pages read 1 h
  (`index.vue:192`) or 24 h (`[id].vue:253`), never the full window.
- **hourly averages**: `BoxStatHours` (`internal/store/box_stats.go:122`) averages every row of an hour, so an
  hour with refreshes weights the minutes someone looked at. Peaks are not
  affected. Telling refresh rows apart would need a column (a migration);
  this spec does not add one. The reviewer may ask for it.
- **retention**: unchanged, 30 days, the same sweep.

### 7.8 Tests

Each test lands with its build row and ships with its red control
(`developer-guide.md` 2.12.1): seen red on the planted defect, then green,
both outputs in the commit body.

| test | where | proves | red control |
|---|---|---|---|
| wire feature (T1) | `internal/wire/wire_test.go` + `internal/hub/box_refresh_test.go` | a hello carrying `box_sample` gives a session whose features hold it; `box_sample` / `box_sample_put` frames round-trip through the strict decoder | drop `FeatureBoxSample` from the hello's features: the session lacks it, the test fails |
| NOTIFY channel (T4) | `internal/store/box_sample_wake_test.go` (Memory) + the Postgres twin under `PRE_PUSH_TIER=full` | a `spool_box_sample` announce from one store handle reaches a second listener with tenant, box, request id and deadline intact; a malformed payload is dropped, never delivered | plant a listener on another channel name: nothing arrives, the test fails |
| two-instance delivery (T5) | `internal/hub/box_refresh_test.go` | an announce on instance A puts one `box_sample` frame on the fake box socket held by instance B; a box that says hello on B inside the deadline gets it then, after it none; an unsolicited `box_sample_put` (unknown request id, or past its deadline) stores nothing | plant a frame write that ignores the feature (asks every socket): the featureless fake box gets a frame, the test fails |
| a never-sampled box (W3) | same file | a pinned box **with no roster row** (it announced no agents) and a live featured socket, and no row in `box_stats` at all, is asked; its answer is stored and the POST answers `fresh` with that row; the same box with no socket answers `never`; a revoked pin and `box-wui` are not asked | two plants, each fails the test: the asked set as "boxes with a sample in 24 h", and the asked set as `Store.Roster` (the box has no roster row, so it is not asked) |
| refresh contract | `internal/hub/box_refresh_test.go` | two hub servers on one Memory store; a fake box client with the feature on instance B; `POST` on instance A answers `fresh` for that box, within the wait cap + 1 s, waited on the answer event, no fixed sleep | the fake box sends its hello without `box_sample`: the answer is `stale`, the test fails |
| silent box is stale | same file | a fake box with the feature that never answers: the answer comes at the cap, `stale`, with its last row and that row's own `at` | plant a hub that labels any box with a row `fresh`: the test fails |
| limits | same file | a second click inside 60 s writes no second frame (frames counted on the fake box); the 13th click in an hour is 429; an unsolicited `box_sample_put` stores nothing; `product_owner` gets 403 | drop each check in turn: its case fails |
| box handler | `internal/hubclient/box_sample_test.go` | fixture `/proc` files and a stub `df`: the sample is the expected object; two frames within 30 s give one answer; a hung `df` gives `disks: []` within 3 s | remove the guard: two answers, the test fails |
| collector parity | `csi-spl-orc/src/bash/tests/box-sample-parity.tst.sh` | the same fixtures through `spl_lane_box_sample` (`LANE_LOADAVG`, `LANE_MEMINFO`, `LANE_NPROC`, `LANE_DF_CMD`) and through the Go collector give the same object, `agents_live` left out and named | change the Go mount filter: the test fails |
| summary table | `csi-spl-wui/tests/e2e/box-summary-table.test.mjs` (Playwright, mocked api) + a unit test of the row builder | one row per box of the workspace, the columns of 7.4.1 in order, the values of the mocked newest sample (RAM used %, the fullest mount's df Use%); a box with no sample reads `boxes.now_none`, never 0; without `audit.read` only the Box column; at 375 px no sideways scroll | build each row from the first sample instead of the newest: the values differ, the test fails |
| click to render | `csi-spl-wui/tests/e2e/box-refresh.test.mjs` (Playwright, mocked api) | click Refresh: the mocked fresh row's age is shown within 10 s of the click; a mocked `stale` box keeps its old row with the stale mark, never blank; without `tenant.settings` no button | remove the stale branch from the page: the stale case fails |

### 7.9 Build rows

Dependency-ordered, smallest first. Each row lands with its test and its
red control, both in 7.8 (the `test` column names the 7.8 rows). T8 is a
measurement on dev, not a gate, so it has no red control: its commit body
carries the numbers.

| row | builds | test | needs |
|---|---|---|---|
| T1 | the wire constants and the hello feature (7.6.1) | wire feature | - |
| T2 | the Go collector, no frame yet (7.6.3, minus the handler) | box handler (fixture part) + collector parity | - |
| T3 | the box handler in `readLoop`, the 30 s guard, the feature in the hello | box handler (frames, guard, hung df) | T1, T2 |
| T4 | `store.BoxSampleWaker`: the NOTIFY channel, Memory and Postgres | NOTIFY channel | - |
| T5 | the hub's pending map, frame send, hello catch-up, `box_sample_put` accept | two-instance delivery | T1, T4 |
| T6 | the route, permission, limits, the asked set (the pinned boxes, `ViewBoxes`), wait, answer; the cnf keys + tpl-gen | refresh contract, silent box, a never-sampled box, limits | T5 |
| T9 | the summary table of 7.4.1 from today's `GET /v1/tenant/box-stats`, the details below as option A; i18n | summary table (e2e + unit) + the i18n gates | - (it reads only what exists; the owner's poll `c9db41d2` decides the part below the table) |
| T7 | the WUI button on the table's header, age, stale mark in its State column, i18n | click to render (e2e) + the i18n gates | T6, T9 |
| T8 | the help text for Monitoring > Boxes; on dev, 10 clicks timed click to render | the measurement in the commit body: n, min, max, the tree sha and binary versions | T3 on the dev boxes, T7 deployed |

T3 can ship before T5: a box that sends the feature to a hub that never asks
changes nothing. T9 needs no other row and can ship first: it is the owner's
"most essential info per box on the top" with the 5-minute samples, and T7
then adds the button and the fresh ones.

### 7.10 Out of scope

A periodic auto-refresh, a faster tick, CPU % (the sample has load, not CPU
use), alerts on a threshold, and a refresh of the daily host facts sheet
(`hostEvery`, 24 h, `internal/hubclient/host.go`).

### 7.11 Where this differs from the dispatcher's plan (msg `fb111060`)

1. "Only admins can click": `tenant.settings`, held by `admin` and
   `biz_owner` (the tenant owner). 7.5 says why and names the alternative.
2. "The same sample it sends every 5 minutes": the same fields and the same
   reads, collected by `spool hub-run` in Go and sent on the open socket, not
   by running the bash cron action. That action needs a fresh hello and a
   lane read on top of its own work, and runs as the box user, while the
   socket belongs to the desk sidecar's user. Only `agents_live` comes from
   another source (7.6.3).
3. The 10 s is split into a 7 s hub wait and 3 s for the browser and render
   (7.3), not 10 s of waiting for the box.
4. A refresh sample is stored like a tick sample (7.7): the two hub instances
   need the table to pass the answer between them.

## 8. Actual box values from one snapshot: `htop`, `df` and `du` (SPL-6318)

Status of this section: **draft v0.6, for cross-vendor spec re-review** (v0.6
folds in owner poll `1a89fe8b` answers D1 = B and D2 = N from msg `cd8860d7`,
on top of v0.5's c-736 review fixes W1–W2 and N1–N6). Docs only: no code, no
migration and no terraform in this change. Written 2026-11-23 by a-729; every
`file:line` citation below is verified on `origin/master` @ `16fbe330e`
(unchanged on `b09bdbeb6`). Builds on section 7 (SPL-6239); section 8.9 lists
every place it extends or changes section 7, and section 8.10 records the
resolved owner decisions (D1 = B, D2 = N).

### 8.1 The ask

The owner (HUM-10, t1 topic `78f0138c`, 2026-11-23 ~16:0xZ), verbatim:

- msg `b27fa22f` (with a screenshot of Monitoring > Boxes):
  > "BUT THOSE are the configured and I want to see the ACTUAL data from the boxes"
- msg `c5acabfa`:
  > "as they would be shown from the htop and du cmds"
- msg `ed55626d`:
  > "at the moment the snaphot of their values where taken"
- Poll `e657ed62`, answer A:
  > "Per mount: used / size / % (as df), plus the 10 biggest directories (as du)"
- Poll `1a89fe8b` (msg `cd8860d7`, 2026-11-23 ~17:5xZ):
  > "Answer 1: B — Measured again when I press Refresh, even if it takes 30-60 s"
  > "Answer 2: N — No, htop header values only: CPU, load, memory, swap, uptime (Recommended: what you asked)"

### 8.2 What exists on `origin/master` (`16fbe330e`)

#### 8.2.1 Section 7 build status (verified via `git log origin/master -E --grep='SPL-6239 row T'`)

- **On `origin/master`**:
  - **T1** (`38da97302`): wire constants `TBoxSample`, `TBoxSamplePut`,
    `FeatureBoxSample` (`internal/wire/wire.go:149-162`).
  - **T2** (`8604ad411`): Go collector `BoxSampler.Collect`
    (`internal/hubclient/box_sample.go:53-236`), plus bash parity test
    (`csi-spl-orc/src/bash/tests/box-sample-parity.tst.sh`).
  - **T4** (`2af5387bf`): `BoxSampleChannel = "spool_box_sample"` and
    `store.BoxSampleWaker` on Memory and Postgres
    (`internal/store/box_sample_wake.go:20-116`).
  - **T9** (`0674db0a5`, test fix `e20037af4`): `BoxSummaryTable.vue:1-90` and
    `utils/box-summary.mjs:1-50`, wired at `pages/monitoring/boxes/index.vue:43`.
- **Not on `origin/master`**: **T3**, **T5**, **T6**, **T7**, **T8**. Section
  8.8 folds them in as explicit prerequisites or extends them.

#### 8.2.2 Configured vs 24-hour daily facts vs 5-minute sampled on Monitoring > Boxes

Inspecting the real WUI code explains why Monitoring > Boxes reads as
configured and stale data instead of live box telemetry:

| page / component | `file:line` (`16fbe330e`) | fields shown | actual source | kind |
|---|---|---|---|---|
| `pages/monitoring/boxes/index.vue` | `:29`, `:193-199`; `MonitoringAllocation.vue:10-49`; `MonitoringAllocRows.vue:15`; `utils/monitoring-allocation.mjs:45-46,59-118` | Fleet band, runner CPU cap, CI overflow, runner CPUs, box order, per-box bands, agent kinds on/off, vendor split — **at the very top of the page**, above every box | `GET /v1/operator/fleet-load`, `GET /v1/tenant/settings`; every row carries `planned: true, measured: null` | **Configured** |
| `components/BoxSummaryTable.vue` | `:13-50`; `utils/box-summary.mjs:23-50`; `index.vue:43,205` | RAM used %, RAM free, fullest disk (`mount pct%` only — no used/size), `load1 / cpus`, live agents, age, State (empty until T7) | `GET /v1/tenant/box-stats?since=1h` (`latestBoxStat`) | **Sampled (5 min)**, incomplete |
| `components/MonitoringBoxFacts.vue` | `:11-13,15-32,40-46,52-68`; `index.vue:76` | OS, CPU model, CPUs, total RAM, hostname, service state, boot uptime, timezone, run-times, network IPs/gateway/DNS | `GET /v1/view/roster` `boxes[]` (`internal/hub/view.go:317-322`), collected at most once per 24 h (`internal/hubclient/host.go:32` `hostEvery`) | **Daily hello facts (24 h)** |
| `components/MonitoringBoxFacts.vue` | `:33-34,47,94,101-107` | **Free memory**, **Swap used**, **Load (1, 5, 15 min)** | **24-hour daily hello facts** (`detail.system.mem_avail_mb`, `swap_free_mb`, `load`), ignoring `props.stat` | **Stale daily facts** (should be live) |
| `components/MonitoringBoxFacts.vue` | `:35,98` | Disk: single fullest mount (`lowestDisk`); other mounts hidden in hover `title` | `props.stat` (`box_stats`, 5 min) | **Sampled (5 min)**, single mount only |
| `components/MonitoringBoxFacts.vue` | `:70-73,99`; `utils/monitoring-allocation.mjs:127-142` | Per-box band, runner CPU cap, box-order place `(planned)` | `GET /v1/operator/fleet-load` | **Configured** |
| `pages/monitoring/boxes/[id].vue` | `:89-110,253`; `utils/box-resources.mjs:178-191` | `Now` block: `load1 on cpus CPUs`, `used, avail` (no total, no %), `swapUsedKB` (no total), single `lowestDisk` line, `agentsLive` | `GET /v1/tenant/box-stats?box=<id>&since=24h` | **Sampled (5 min)**, incomplete |
| `pages/monitoring/boxes/[id].vue` | `:114`; `BoxLoadBand.vue:12-69` | Per-box load band form (`low..high % of cores`), plus one live line (`:24`, `load5` % of cores) | `GET/PATCH /v1/operator/fleet-load` | **Configured** |
| `components/BoxStatsPane.vue` | `:53-59,119-128` | `?r=hardware` opens with 24-hour `sys.memAvailMB` / `swapLine`; `?r=system` shows 24-hour `sys.load` / `bootAt` | `roster.boxes[id].system` (24 h) | **Stale daily facts** |
| `components/BoxStatsPane.vue` | `:99-110` | Per-mount disk table (`Mount`, `Size`, `Used (%)`, `Free`), buried under `?r=hardware`, omits `Used` in GiB/MiB | `latestBoxStat(stats.rows)` | **Sampled (5 min)**, no `Used` size, no `du` |

Not collected anywhere on `16fbe330e`: CPU % (total or per core), `swap_total_kb`
in `box_stats`, `mem_buffers_kb` / `mem_cached_kb`, task/thread counts, live
`uptime_s`, and the 10 biggest directories (`du`).

### 8.3 What one snapshot holds

Every live reading of a box (`htop` header, `df -P` per mount, and `du` top-10
directories) is labelled with explicit snapshot timestamps and never mixed with
24-hour daily facts. The hub stamps the snapshot with `at` when stored (as in
7.2/7.6.1), and the WUI prints both the exact snapshot time (in the reader's
time zone, ISO 8601 UTC on hover) and its relative age (`12 s ago`).

- **On an on-demand Refresh click (owner decision D1 = B, msg `cd8860d7`)**:
  every asked box measures all three parts fresh for that click — `htop` header
  and `df -P` per mount **first** (~0.26 s, so `du` disk I/O never skews `htop`
  CPU or iowait), immediately followed by a fresh time-capped `du` scan
  (`BOX_DU_TIMEOUT_S = 30 s` wall-clock cap, `BOX_DU_BUCKET_TIMEOUT_S = 5 s`
  per depth-2 bucket, under `nice -n 19 ionice -c 3`) — and sends all three
  back together in one `box_sample_put` frame. `top_dirs_at` is the instant
  that fresh `du` scan finished (within `<= 30 s` of the `htop`/`df` readings
  and `at`, taken during the same Refresh click). The hub wait cap is raised to
  **45 s** (click-to-render `<= 47 s`, inside the owner's 30–60 s allowance).
- **On the 300 s background cron tick (between Refresh clicks)**:
  Step A posts live `htop` + `df -P` (~0.26 s) paired with the box's local
  `top-dirs.json` cache (refreshed after Step A at most every
  `BOX_DU_EVERY_S = 900 s` / 15 min, and also refreshed whenever a Refresh
  click runs `du`). Before any Refresh click, `top_dirs_at` can therefore be up
  to ~15–20 min older than `at`, and is always labelled with its own timestamp;
  pressing Refresh measures all three fresh.

#### 8.3.1 Per-mount disk usage (`df -P`)

Each entry in `disks[]` (cap `BoxDisksMax = 16`, `store/box_stats.go:28`,
rdb `0121` CHECK) holds:

| field | type | meaning |
|---|---|---|
| `mount` | `string` | absolute mount point, printable ASCII, `<= 256` bytes, unique per sample |
| `fstype` | `string` (optional) | filesystem type (`ext4`, `xfs`, `vfat`, `tmpfs`, `overlay`, ...), printable `[a-z0-9._-]{1,24}` |
| `total_kb` | `int64` | `df -kP` `1024-blocks` (Size) |
| `used_kb` | `int64` | `df -kP` `Used` |
| `avail_kb` | `int64` | `df -kP` `Available` |

`Use%` is derived on read exactly as POSIX/GNU `df -P` computes `Capacity`:
`ceil(used_kb * 100 / (used_kb + avail_kb))` (`diskUsedPct` at
`box-resources.mjs:95-100`). Never `1 - avail/total`, which includes ext4's
root-reserved blocks and reads higher than `df` (note in `box-resources.mjs:90-91`).

**Which mounts are included (exact rule)**:

1. Run `df -kPT` under the 3 s timeout (`boxSampleDFTimeout`, `box_sample.go:40`),
   ignoring rows whose size/avail are non-numeric (`-`, e.g. unreachable network
   mounts) and deduplicating identical mount paths.
2. Always exclude pseudo/virtual/image filesystems: `devtmpfs`, `squashfs`,
   `efivarfs`, `proc`, `sysfs`, `cgroup`, `cgroup2`, `debugfs`, `tracefs`,
   `fusectl`, `pstore`, `securityfs`, `autofs`, `mqueue`, `hugetlbfs`,
   `rpc_pipefs`, `nsfs`, `ramfs`.
3. Include all real local and network filesystems (`ext4`, `ext3`, `ext2`,
   `xfs`, `btrfs`, `zfs`, `vfat`, `ntfs`, `nfs`, `nfs4`, `cifs`, `virtiofs`,
   `9p`, etc.). GNU `df` already lists each backing block device once (so bind
   mounts backed by a secondary data disk are not duplicated; if two mounts
   still share one `st_dev`, keep the shortest mount path).
4. **`tmpfs` and `overlay` exception rule**: exclude `tmpfs` and `overlay` by
   default, **except** when a box's agents live or write scratch data there:
   resolve `stat(path).st_dev` for `$SPOOL_ROOT`, `$SPL_WT_ROOT`,
   `$SPL_VAR_APP_DIR`, and `/tmp`. If a `tmpfs` or `overlay` mount's `st_dev`
   matches any of those paths — and for `/tmp` only when it is a dedicated mount
   with `total_kb >= 1048576` (1 GiB) — include it with its `fstype`. Every
   other `tmpfs` (`/run`, `/run/user/*`, `/dev/shm`, `/run/credentials/*`) and
   container or worktree `overlay` (e.g. `<data>/containers/overlay2/*/merged`,
   `.../node_modules`) stays excluded.

#### 8.3.2 The 10 biggest directories (`du`)

| rule | value | why |
|---|---|---|
| count | **10** (`BoxTopDirsMax = 10`) | owner poll `e657ed62` answer A |
| roots | every included mount from 8.3.1 with `total_kb >= 262144` (256 MiB) | covers real data/root disks and dedicated `>= 1 GiB` `/tmp`, skips tiny firmware partitions (e.g. `/boot/efi` at 124 MiB) |
| filesystem boundary | stay on one filesystem (`st_dev == mount_dev`, as `du -x`), never follow symlinks (`lstat`), deduplicate hardlinks by `(st_dev, st_ino)` per mount | matches GNU `du -kx`; never double-counts bind mounts or traverses `/proc`/`/sys` |
| size accounting | `st_blocks * 512 / 1024` (allocated 1 KiB blocks, identical to `du -k`) | matches `du`, not apparent `st_size` |
| privilege & unreadable trees | runs unprivileged as `<box user>` (the `# csi-spl:box-stats` crontab user, `setup-box-stats-cron.func.sh:92`), **never as `root`**; unreadable directories (e.g. root-only container storage or `/root`) are skipped and counted in `top_dirs_unreadable` | reported directory sizes can be lower than a `root` `du` would show; the UI notes skipped unreadable dirs whenever `top_dirs_unreadable > 0` |
| depth | **depth 2** below each scanned mount (depth 1 only when a depth-1 dir has no subdirectories); mount root (depth 0) is omitted | gives actionable paths (`/var/log`, `/var/cache`, `<data>/app/worktrees`) without wasting top-10 slots on nested parent/child duplicates; mount totals are already in `df` |
| deterministic scan order & coverage | (1) visit the **known-largest buckets from the previous scan** first (descending by prior `size_kb`), so the likely top-10 are always refreshed first; (2) visit remaining depth-2 buckets **round-robin across mounts** (lexicographical within each mount), resuming from a local cursor file (`du-cursor.json`) across consecutive runs when the previous run hit the total cap | prevents a slow early mount from starving other mounts and guarantees every bucket is covered over consecutive runs |
| time cap | **`BOX_DU_TIMEOUT_S = 30`** s total wall-clock cap, **`BOX_DU_BUCKET_TIMEOUT_S = 5`** s per depth-2 bucket, under `nice -n 19` + `ionice -c 3` | prevents `du` from ever loading a box (measured below) |
| partial / unvisited marking | when a depth-2 bucket hits its 5 s cap, stop descending it, keep the exact KiB summed so far with `partial: true` (rendered `>= X GiB`), and advance to the next bucket; when the 30 s total cap ends the scan before all discovered buckets are visited, count `top_dirs_unvisited > 0` and set **`top_dirs_partial = true`** (never silently claim an incomplete scan is the true top 10, and never mix sizes from different scan runs under one `top_dirs_at`) | makes capped or unvisited buckets explicit rather than misrepresenting an incomplete scan as a complete top 10 |
| timestamp | `top_dirs_at` (RFC 3339 UTC, clamped `<= at` by the hub), `top_dirs_partial` (bool), `top_dirs_unvisited` (int), `top_dirs_unreadable` (int) | makes age, completeness and privilege limits explicit |

**Measured cost on a live 16-core, 64 GiB RAM Linux build box (2026-11-23;
`/` 29 GiB with 661,671 used inodes, secondary data mount `<data>` 196 GiB
with 5,458,578 used inodes, `/tmp` 32 GiB `tmpfs`)**:

| command | measured wall time | notes |
|---|---|---|
| `df -kP -x tmpfs -x devtmpfs -x overlay -x squashfs -x efivarfs` (n=5) | **4.0..5.7 ms** | negligible |
| `/proc` header single pass (`stat`/`meminfo`/`loadavg`/`uptime` + numeric `/proc` count, Python, n=5) | **1.03..2.20 ms** | Go will be faster |
| Two-pass 250 ms `htop` header read (Python, n=1) | **254.1 ms** | 250 ms window + ~4 ms reads |
| `du -kx --max-depth=2 /boot/efi` | **2.5 ms** | 1 dir |
| `du -kx --max-depth=2 /tmp` | **1.90 s** | 1,885 dirs, rc=1 (unreadable entries) |
| `du -kx --max-depth=2 /var` | **1.93 s** | 156 dirs, rc=1 |
| `du -kx --max-depth=2 /` | **6.07 s** | 131 dirs, rc=1 |
| `du -ksx` on `<data>` top-level dirs (1.8 GiB..44 GiB each) | **0.04 s**, **0.18 s**, **2.44 s**, **2.79 s**, **6.30 s** | 5 dirs completed inside 10 s |
| `du -kx --max-depth=2 <data>` (under `nice -n 19 ionice -c 3`) | **> 60 s (timeout)** | 5.46M inodes; a worktree subtree (`<data>/opt`) alone timed out at > 10 s |

This measurement proves two design facts: (1) fresh `du` on Refresh exceeds
section 7's original 10 s budget, which is why the owner approved extending the
Refresh wait budget to 30–60 s (D1 = B, msg `cd8860d7`: hub wait cap **45 s**
for a **30 s** box `du` cap), and (2) an unbounded monolithic `du` on a large
data disk exceeds 60 s and yields nothing when killed, whereas a prioritised,
per-bucket time-capped Go walker returns completed buckets plus `>=` lower
bounds inside 30 s and explicitly sets `top_dirs_partial = true` when any
bucket is capped or unvisited.

#### 8.3.3 `htop` header values

All collected directly from `/proc` in Go (zero subprocesses, zero
`/proc/<pid>/stat` per-process reads):

- **CPU %**: read `/proc/stat` (`cpu` aggregate and `cpu0..cpuN-1`, up to
  `BoxCPUCoresMax = 256`) twice across a **250 ms** window
  (`boxSampleCPUWindow = 250 * time.Millisecond`). For each line, sum
  `user + nice + system + idle + iowait + irq + softirq + steal`; active delta =
  `totalDelta - (idleDelta + iowaitDelta)`. Since SPL-8700 the 5-minute
  box-stats cron (`do_post_box_stats`) passes a state file,
  `$SPL_VAR_APP_DIR/box-stats/cpu-state.json` (`SPL_BOX_CPU_STATE`, `spool
  box-stats sample --cpu-state`): the first read is the previous tick's,
  so the delta is the whole 5 minutes, not the cron's own busiest 250 ms
  (sat: seconds 1-7 of a minute read ~96 % busy, 55-59 ~89 %, c-630
  SPL-8682). No state, one older than 15 min, one from another boot
  (`btime`), one younger than 250 ms or an unreadable one: the 250 ms
  window, and the log line says which (`internal/hubclient/box_cpu_state.go`).
  The dev line (9.1 row 2) keeps its own state file, `box-stats/dev/cpu-state.json`
  (`BOX_STATS_CPU_STATE`), so it never shortens the default line's delta.
  The aggregate counts only the cores in the sampler's `Cpus_allowed_list`
  (`/proc/self/status`), the cores its `cpus` counts; the aggregate line
  when that list names every core, none, or cannot be read. The Refresh-now
  sample (`spool hub-run`) passes no state: its window stays 250 ms. Output:
  - `cpu_pct`: total CPU % (`0.0..100.0`, 1 decimal) on `BoxStat`;
  - `cpu_user_pct`, `cpu_sys_pct`, `cpu_iowait_pct`: breakdown on `BoxSnapshot`;
  - `cpu_cores_pct[]`: per-core CPU % (`0.0..100.0`, length `cpus`) on `BoxSnapshot`.
- **Load average**: `load1`, `load5`, `load15` from `/proc/loadavg` fields 1–3
  (already in `BoxStat`).
- **Memory**: from `/proc/meminfo` (all in KiB):
  - `mem_total_kb`, `mem_avail_kb` (existing on `BoxStat`);
  - `mem_buffers_kb` (`Buffers`), `mem_cached_kb` (`max(0, Cached + SReclaimable - Shmem)`,
    matching `htop` 3.x's green/blue/yellow memory meter calculation).
  - Headline `Used` = `max(0, mem_total_kb - mem_avail_kb)` (consistent with
    `box_stats` history and `memUsedPct` at `box-resources.mjs:199`); `htop`
    bar detail shows Used, Buffers, Cache and Available against Total.
- **Swap**: `swap_used_kb` (existing) + **`swap_total_kb`** (new on `BoxStat`,
  from `SwapTotal`, `0` when the box has no swap).
- **Tasks**: from `/proc/loadavg` field 4 (`<running>/<threads>`) and counting
  numeric entries in `/proc`:
  - `tasks_total` (total PIDs), `tasks_running` (runnable kernel entities) on `BoxStat`;
  - `tasks_threads` (total threads) on `BoxSnapshot`.
- **Uptime**: `uptime_s` (whole seconds from `/proc/uptime` field 1) on `BoxStat`.

Per-process tables (top CPU / top RSS processes) are explicitly **out of scope**
per owner decision D2 = N (msg `cd8860d7`, section 8.10).

#### 8.3.4 Refresh time budget (replaces section 7.3's 10 s target per D1 = B)

Because D1 = B measures `du` fresh on every Refresh click, section 7.3's 10 s
target is replaced by a **<= 45 s hub wait / <= 47 s click-to-render** budget
(inside the owner's 30–60 s allowance, msg `cd8860d7`):

| step | time | basis |
|---|---|---|
| 1–2 browser to hub | ~0.5 s | existing HTTPS path (no client fetch timeout in `hubFetch`, `spool-client.mjs:406`) |
| 3–4 hub checks, NOTIFY, WS `box_sample` frame | ~0.5 s | same wake path as 7.3 |
| 5a box fast `htop` header (250 ms) + `df -kPT` | ~0.26 s (3.0 s `df` cap) | collected **first**, before `du`, so `du` I/O does not skew `htop` |
| 5b box fresh `du` scan (`nice -n 19 ionice -c 3`) | up to **30.0 s** cap | `BOX_DU_TIMEOUT_S = 30 s`, `BOX_DU_BUCKET_TIMEOUT_S = 5 s`; ~6–12 s on a root-only box, capped at 30 s on multi-million-inode data disks |
| 5c–6 `box_sample_put` back, atomic `box_stats` + `box_snapshots` tx | ~0.5 s | one DB tx |
| 7 hub requester poll interval | 0.25 s | 250 ms poll (7.3) |
| **hub wait cap (`SPOOL_HUB_BOX_REFRESH_WAIT`)** | **45.0 s** | covers 3 s fast + 30 s `du` + socket roll / `du.lock` wait + slack; well below Cloud Run hub `timeout_seconds: 600` (`all.env.yaml:485`), and `http.Server` has no `WriteTimeout` (`cmd/spool/hub.go:738`, only `ReadHeaderTimeout: 10s` at `cmd/spool/timeouts.go:10`) |
| 8 browser render + slack | ~1.5 s | |
| **total click-to-render** | **~8–35 s typical, <= 47 s worst case** | inside the owner's 30–60 s budget (D1 = B) |

### 8.4 How it is collected and stored (retention)

#### 8.4.1 Collection split: fresh `du` on Refresh; fast snapshot first on the 300 s cron

1. **One Go collector** (`BoxSampler.Collect` in `internal/hubclient/box_sample.go`):
   collects the fast snapshot (`htop` header, per-core CPU, `df -kPT` mounts)
   **first** (~0.26 s, so `du` disk I/O never skews `htop`), and reads
   `$SPL_VAR_APP_DIR/box-stats/top-dirs.json` (or empty if absent/corrupt).
2. **On-demand Refresh now (D1 = B; `box_sample` WS frame on `spool hub-run`)**:
   runs off `readLoop` (so message delivery never stalls), with at most **1
   in-flight collection per box** and a `SPOOL_BOX_SAMPLE_MIN_S = 60 s` guard:
   - **Step 1**: runs `BoxSampler.Collect` for fresh `htop` header + `df -kPT`
     (~0.26 s).
   - **Step 2**: runs a fresh time-capped `du` scan as a low-priority child
     process (`nice -n 19 ionice -c 3 spool box-stats du-cache --force --out "$SPL_VAR_APP_DIR/box-stats/top-dirs.json" --cursor "$SPL_VAR_APP_DIR/box-stats/du-cursor.json" --lock "$SPL_VAR_APP_DIR/box-stats/du.lock" --timeout 30s --bucket-timeout 5s`, degrading cleanly if `ionice` is unavailable). Running `du-cache` as a child process isolates `nice 19` + `ionice -c 3` to the disk walk without lowering `spool hub-run`'s own WS/delivery priority, and shares the exact same `du.lock` / `top-dirs.json` / `du-cursor.json` code path with the cron. If `du.lock` is already held by an in-flight cron scan, `--force` waits (bounded by `--timeout`); once unlocked, if `top-dirs.json` was written at or after wait start, it reuses that fresh file immediately instead of scanning twice.
   - **Step 3**: attaches the fresh `top_dirs` + `top_dirs_at` from `top-dirs.json`
     and sends `box_sample_put` on whichever active `role=box` socket is
     connected (surviving a 5-minute socket roll, `rotateGrace = 15 s` at
     `ws_maxlife.go:30`; a duplicate `box_sample` frame for the same `req` from
     hello catch-up is ignored while that `req` is already running).
3. **The 300 s box-stats cron (`do_post_box_stats`, `post-box-stats.func.sh:23-42`)**:
   the cron script (`box-stats-cron.sh`) waits until second 30 of the minute
   before it takes the sample, so the box's own cron jobs, which all start in
   the first seconds, do not make it look full (SPL-9595); started later than
   second 30, or run by hand (`do_post_box_stats`), it does not wait.
   - **Step A (sample & post FIRST — never delayed or loaded by `du`)**: runs
     `spool box-stats sample` (invoking `BoxSampler.Collect` with the existing
     `top-dirs.json` cache and `agents_live` from live panes) and posts via
     `spool box-stats put`. If an older hub rejects the new v2 fields
     (`DisallowUnknownFields` at `hub/box_stats.go:172`), `do_post_box_stats`
     strips them and retries the legacy v1 payload, matching the `used_kb`
     fallback at `post-box-stats.func.sh:33-39`.
   - **Step B (throttled `du` AFTER the sample is posted)**: runs
     `nice -n 19 ionice -c 3 spool box-stats du-cache --lock-nonblock --lock "$SPL_VAR_APP_DIR/box-stats/du.lock" --out "$SPL_VAR_APP_DIR/box-stats/top-dirs.json" --cursor "$SPL_VAR_APP_DIR/box-stats/du-cursor.json" --max-age 15m --timeout 30s --bucket-timeout 5s`.
     If `top-dirs.json` is younger than `BOX_DU_EVERY_S` (900 s / 15 min — for
     example because a Refresh click just updated it) or `du.lock` is held, it
     returns immediately without scanning disk; otherwise it walks the mounts
     in prioritised order (8.3.2) and atomically replaces `top-dirs.json`
     (mode `0644`, already home-redacted). Running `du` after Step A ensures the
     5-minute `htop` snapshot never measures CPU/IO generated by `du` itself
     and is never delayed by up to 30 s. (On a fresh boot with no cache yet,
     the first `top-dirs.json` is written at the end of tick 1 and ships on
     tick 2 or on any Refresh click.)

#### 8.4.2 Storage and retention: scalar history + 1-row-per-box latest snapshot

"Answered only (no storage)" does not work with two Cloud Run instances
(`max_instances = 2`, section 7.2/7.7) and blanks the page on reload. Storing
`top_dirs` and `cpu_cores_pct` on every 5-minute `box_stats` row would bloat
30-day history and `GET /v1/tenant/box-stats?since=24h` by ~25x.

So the snapshot is split across two tenant-scoped tables written in **one
transaction** under the same `at` and the session's `x.tenant` (`tenant_id`):

1. **`box_stats`** (existing 30-day append-only time series, `BoxStatsRetention = 30d`):
   adds only small nullable scalar columns (`cpu_pct`, `swap_total_kb`,
   `mem_buffers_kb`, `mem_cached_kb`, `tasks_total`, `tasks_running`, `uptime_s`
   — ~40 bytes/row). Existing rows keep `NULL`; retention (30 days) and
   `BoxStatsMax` (20,000) are unchanged.
2. **`box_snapshots`** (new **1 row per `(tenant_id, box)`**, upserted on every
   tick and every refresh): holds `{at, writer_box, snapshot jsonb}` (`cpu_cores_pct`,
   `cpu_user_pct`, `cpu_sys_pct`, `cpu_iowait_pct`, `tasks_threads`, `top_dirs`,
   `top_dirs_at`, `top_dirs_partial`, `top_dirs_unvisited`, `top_dirs_unreadable`;
   hard cap 16 KiB). O(1) rows per box regardless of refresh rate or retention;
   retired boxes older than `BoxStatsRetention` (30 days) are pruned by the same
   `PruneBoxStats` sweep.
3. **Tenant ownership of `box_snapshots` rows**: each write lands under the
   posting session's `x.tenant` (`LEASE_TENANT` for the 5-minute cron, or the
   `role=box` socket's `x.tenant` for a refresh). If `x.tenant` is NOT the
   operator workspace AND `box` is pinned in multiple workspaces (a shared fleet
   box), the hub strips `top_dirs` **before storing** and sets
   `details_redacted: true`, so host directory paths of a shared box are never
   persisted into a non-operator tenant's row (8.7.2).

### 8.5 What Monitoring > Boxes shows

**Actual live box data leads the page; configured values are demoted and
explicitly labelled `(configured / planned)`.**

1. **Top of Monitoring > Boxes (`pages/monitoring/boxes/index.vue`) — Summary
   table (`BoxSummaryTable.vue`) with Refresh button**:
   - Moves **above** `MonitoringAllocation` (the first block under the filter
     and count).
   - Columns (all from the box's newest snapshot, never from 24-hour facts or
     configured targets):
     - `Box` (tag, online dot, link to `/monitoring/boxes/<id>`)
     - `CPU` (`cpu_pct%` from `htop`, `—` on older boxes)
     - `Load / CPUs` (`load1 / cpus`, hover shows `load1 / load5 / load15`)
     - `RAM` (`used / total (pct%)`, e.g. `16.0 / 62.8 GiB (26%)`)
     - `Swap` (`used / total`, e.g. `0 / 0` or `512 MiB / 4.0 GiB`)
     - `Fullest disk` (`mount used / size (pct%)` per `df -P`)
     - `Snapshot` (local time + relative age, ISO UTC on hover)
     - `State` (section 7.4 mark: none for `fresh`/`recent`, stale mark for
       `stale`, `boxes.now_none` for `never`)
   - Narrow screens (`< 640 px`): keep `Box`, `CPU`, `RAM`, `Fullest disk`,
     `Snapshot`; move the rest to the row title, zero horizontal scroll.
2. **Per-box live snapshot (`components/BoxLiveSnapshot.vue`) — on each box card
   in `index.vue` AND as the upgraded `Now` block on `[id].vue`**:
   - Header: **`Live snapshot · taken <local time> (<age> ago)`** (exact ISO UTC
     on hover; Refresh button on `[id].vue` for `tenant.settings`; while a
     refresh runs, the button is disabled and shows an active progress label
     indicating `htop`, `df` and `du` are being measured — up to 45 s).
   - **`htop` header strip**:
     - CPU total % (`user / sys / iowait` breakdown) + compact per-core bars
       (inline up to 16 cores; summary chip with expand toggle above 16);
     - Memory: `Used / Total (pct%)`, `Avail`, `Buffers`, `Cache`;
     - Swap: `Used / Total`;
     - Load average: `1m  5m  15m`;
     - Tasks: `<total> total, <threads> thr, <running> running` · `Live agents: <n>`;
     - Uptime: `<d>d <hh>:<mm>:<ss>` from `uptime_s`.
   - **Per-mount disks (`df -P`) — always visible as a table (never hidden in hover
     text)**:
     - Columns: `Mount | Type | Used | Size | Avail | Use%`.
     - Replaces the single-line `lowestDisk` summary on `MonitoringBoxFacts.vue:35`
       and adds the missing `Used` size column to `BoxStatsPane.vue:103-105`.
   - **Top 10 biggest directories (`du`)**:
     - Sub-heading carries its own honest time:
       **`Top 10 directories (du · taken <time>, <age> ago)`** (matches the
       snapshot within seconds after a Refresh click; shows the background
       cache time before any Refresh), plus a `partial (time-capped)` badge
       when `top_dirs_partial` is true (hover names `top_dirs_unvisited` if > 0)
       and a subtle note when `top_dirs_unreadable > 0` ("unprivileged scan;
       root-only dirs skipped").
     - Columns: `Directory | Mount | Size` (`>= X GiB` on a time-capped bucket).
     - When `details_redacted` is true (8.7.2), shows a muted note ("Directory
       details are shown to the box's operator or owner admin") rather than an
       empty table that looks broken.
3. **Removing stale 24-hour duplicates & demoting configured values**:
   - `MonitoringBoxFacts.vue:33-34,47` and `BoxStatsPane.vue:57-58,125` **stop
     rendering** `sys.memAvailMB`, `swapLine`, and `sys.load` from the 24-hour
     hello sheet. Static daily facts (OS, CPU model, Hostname, Timezone,
     Run-times, Network) remain in a clearly labelled **`Static host facts
     (daily · reported <age> ago)`** block below the live snapshot.
   - `MonitoringAllocation.vue` (`index.vue:29`) moves **below** the box cards,
     wrapped in a collapsed-by-default `<details>` block titled **`Configured
     targets & allocation (planned, not live)`**, keeping its existing
     `(planned)` markers and Settings links. Per-box `mbf-allocation`
     (`MonitoringBoxFacts.vue:70-73`) keeps its explicit **`Configured (planned)`**
     heading, clearly separate from the live snapshot above it.
   - Every new label, column header and badge is an i18n key across every locale
     with the fleet's GCT language check (`developer-guide.md` 3.4).

### 8.6 Wire, store and RDB changes (named only; no migration written here)

#### 8.6.1 Wire (`internal/wire/wire.go`, `internal/store/box_stats.go`)

- Keep `TBoxSample`, `TBoxSamplePut`, `FeatureBoxSample` (`wire.go:149-162`).
  No new WS frame type is needed: a `FeatureBoxLiveV2` box runs fresh `htop` +
  `df` + `du` on `TBoxSample`, while an older v1 `FeatureBoxSample`-only box
  still answers its legacy `BoxStat` inside the wait.
- Add hello feature `FeatureBoxLiveV2 = "box_live_v2"`.
- Additive optional fields on `store.BoxStat` (`omitempty` so v1 boxes stay valid):
  - `CPUPct *float64` (`cpu_pct`), `SwapTotalKB *int64` (`swap_total_kb`),
    `MemBuffersKB *int64` (`mem_buffers_kb`), `MemCachedKB *int64` (`mem_cached_kb`),
    `TasksTotal *int` (`tasks_total`), `TasksRunning *int` (`tasks_running`),
    `UptimeS *int64` (`uptime_s`), `BoxDisk.FSType string` (`fstype,omitempty`),
    and on the inbound wire struct (`box_stats_put` / `box_sample_put` payload)
    `Snapshot *store.BoxSnapshot` (`snapshot,omitempty`).
- New `store.BoxSnapshot` struct (returned in `GET /v1/tenant/box-stats` as
  top-level `snapshots: { "<box>": BoxSnapshot }` and in
  `POST /v1/tenant/box-stats/refresh` as `boxes[].snapshot`):
  - `At time.Time` (`at`, set by hub = `BoxStat.At`)
  - `CPUCoresPct []float64` (`cpu_cores_pct,omitempty`)
  - `CPUUserPct, CPUSysPct, CPUIOWaitPct float64` (`cpu_user_pct`, `cpu_sys_pct`, `cpu_iowait_pct`)
  - `TasksThreads int` (`tasks_threads`)
  - `TopDirs []BoxDir` (`top_dirs,omitempty`),
    where `BoxDir = {Path string, Mount string, SizeKB int64, Partial bool}`
  - `TopDirsAt *time.Time` (`top_dirs_at,omitempty`),
    `TopDirsPartial bool` (`top_dirs_partial,omitempty`),
    `TopDirsUnvisited int` (`top_dirs_unvisited,omitempty`),
    `TopDirsUnreadable int` (`top_dirs_unreadable,omitempty`)
  - `DetailsRedacted bool` (`details_redacted,omitempty`, hub-set when `top_dirs`
    was stripped per 8.7.2)
- **cnf `hub.env` defaults**: `SPOOL_HUB_BOX_REFRESH_WAIT = 45s` (replaces
  section 7's `7s` per D1 = B), `SPOOL_HUB_BOX_REFRESH_MIN_S = 60`,
  `SPOOL_HUB_BOX_REFRESH_PER_H = 12`; box-side `SPOOL_BOX_SAMPLE_MIN_S = 60`
  (replaces section 7's `30`).
- **Deploy order**: hub deploys with the new fields accepted BEFORE boxes start
  sending them (both `hub/box_stats.go:172` and `cmd/spool/box_stats.go:59` use
  `DisallowUnknownFields()`).

#### 8.6.2 RDB (`csi-spl-rdb/src/sql/postgres/spool-hub/<NNNN>_box_live_snapshot.sql`)

Not written in this spec commit; build row T10 claims the next number with
`do_rdb_migration_next` (head on `16fbe330e` is `0313_cost_splits_vendor.sql`,
so `<NNNN> >= 0314`). Forward-only PostgreSQL 16 DDL:

1. `ALTER TABLE box_stats` adds the 7 nullable scalar columns (`cpu_pct real`,
   `swap_total_kb bigint`, `mem_buffers_kb bigint`, `mem_cached_kb bigint`,
   `tasks_total integer`, `tasks_running integer`, `uptime_s bigint`) with
   range `CHECK` constraints (catalog-only on PG 16, no table rewrite).
2. `CREATE TABLE box_snapshots`:
   - `(tenant_id text NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE, box text NOT NULL CHECK (box ~ '^[a-z0-9][a-z0-9-]{0,31}$'), writer_box text NOT NULL, at timestamptz NOT NULL, snapshot jsonb NOT NULL CHECK (jsonb_typeof(snapshot) = 'object' AND octet_length(snapshot::text) <= 16384), PRIMARY KEY (tenant_id, box))`
   - `CREATE INDEX box_snapshots_at ON box_snapshots (at);`
   - **RLS** (`developer-guide.md` 2.6.4, identical to `0117_box_stats.sql:45-52`):
     `ENABLE ROW LEVEL SECURITY`, `FORCE ROW LEVEL SECURITY`, `tenant_scope`
     (`tenant_id = NULLIF(current_setting('app.tenant_id', true), '')`) and
     `operator_scope` (`current_setting('app.rls_scope', true) = 'operator'`).

#### 8.6.3 Store (`internal/store/box_stats.go`, `box_stats_postgres.go`)

- Extend `CheckBoxStat` for the new scalar fields and add `CheckBoxSnapshot`
  enforcing every limit in 8.7.1.
- Extend `BoxStats` (or add `BoxSnapshots` beside it): write `box_stats` +
  `INSERT INTO box_snapshots ... ON CONFLICT (tenant_id, box) DO UPDATE` inside
  the **same** `inTenant` transaction when `snapshot != nil`, so `at` never
  drifts; `ListBoxSnapshots(ctx, tenantID, box)` reads `box_snapshots` with
  explicit column names (never `SELECT *`, `developer-guide.md` 2.2.3);
  `PruneBoxStats` prunes `box_snapshots WHERE at < $1` too.

Built by row T10 (SPL-6318) as follows; where section 8 named no value, the
choice is recorded here:

- Migration `0317_box_live_snapshot.sql` (claimed with `do_rdb_migration_next`).
  Range CHECKs: `cpu_pct BETWEEN 0 AND 100`; `tasks_total` and
  `tasks_running BETWEEN 0 AND 4194304` (Linux `PID_MAX_LIMIT`); the other
  five `>= 0`. Same limits in `checkBoxStatHeader`, called by `CheckBoxStat`.
- `BoxSnapshots` is a store interface beside `BoxStats`:
  `AppendBoxStatSnapshot(ctx, tenant, b, snap)` (a nil `snap` writes only the
  `box_stats` row and leaves the box's snapshot row as it was) and
  `ListBoxSnapshots(ctx, tenant, box) map[box]BoxSnapshot`. `AppendBoxStat`
  is unchanged for its callers.
- `BoxDir` JSON keys: `path`, `mount`, `size_kb`, `partial`.
- Both drivers store the percentages of a snapshot rounded to 1 decimal, the
  precision 8.3.3 gives them, so the stored JSON stays far below the
  16 KiB CHECK. Without the rounding, a value such as `1e-300` prints 300
  digits in jsonb.
- `BoxDisk.FSType` (8.6.1) is not in T10: no T10 test needs it. Row T11
  adds it with the collector.

Built by row T11 (SPL-6318), `internal/hubclient/box_header.go` and
`box_df.go` on `BoxSampler.Collect`; where 8.3.1 / 8.3.3 named no value, the
choice is recorded here:

- CPU breakdown: `cpu_user_pct` = user + nice, `cpu_sys_pct` = system + irq
  + softirq, `cpu_iowait_pct` = iowait, each a share of the 8-column delta
  at 1 decimal (htop's non-detailed meter groups them so). The guest columns
  are not added: the kernel already counts them in user and nice.
- `cpu_cores_pct`: one value per `cpuN` line present in both reads, in
  `/proc/stat` order, at most 256. Its length is the kernel's online CPUs,
  which can differ from `cpus` (the process's CPU affinity) on a pinned box.
- `tasks_running` and `tasks_threads` are `/proc/loadavg` field 4;
  `tasks_total` counts the numeric entries of `/proc`; `uptime_s` floors
  `/proc/uptime` field 1.
- A part that cannot be read stays nil (NULL in the row) and the sample is
  still sent; without two `/proc/stat` reads there is no `cpu_pct` and no
  snapshot. A context cancelled during the 250 ms window sends nothing.
- `df -kPT` replaces the tick's argv. A df without the Type column (the
  tick's `df -kP`) is parsed as the tick does, so
  `csi-spl-orc/src/bash/tests/box-sample-parity.tst.sh` still compares the
  tick's fields (the Go half writes those only) until row T12b retires the
  bash collector.
- `st_dev` is read only for `tmpfs` / `overlay` rows and for `/dev/*` rows
  (the bind-mount rule of 8.3.1 step 3), never for a network mount, and
  inside the 3 s df cap: a stat stuck on a hung mount gives `disks: []`, as
  a hung df does.
- The agent roots are the collecting process's `$SPOOL_ROOT`,
  `$SPL_WT_ROOT` and `$SPL_VAR_APP_DIR`; an unset one is no root.
- `BoxDisk.FSType` is `fstype,omitempty`, last in the struct;
  `CheckBoxStat` takes `[a-z0-9._-]{1,24}`.
- `wire.FeatureBoxLiveV2` exists; the hello carries it from row T14. The
  row T3 handler sends `Stat` as before, now with the header scalars and
  `fstype`; the hub reads `box_sample_put` only from row T5, which builds on
  a hub that already takes both, so no deploy order is at stake.

Built by row T12a (SPL-6318), `internal/hubclient/box_du.go` (the walk),
`box_du_cache.go` (the files and the lock) and `cmd/spool/box_stats.go`
(`sample`, `du-cache`); where 8.3.2, 8.4.1 and 8.7.2 named no value, the
choice is recorded here:

- A depth-1 directory is a bucket when it has no subdirectory on the
  mount's device, so a depth-1 directory whose only subdirectory is another
  filesystem's mount point is one (du -x skips that subtree, so does the walk).
  Files directly at depth 1 belong to no bucket, as in du's depth-2 listing.
- The scan order and the cursor use the redacted path (the only form on
  disk), so no local file holds a login name. `du-cursor.json` is
  `{mounts: {<mount>: <last bucket walked>}, next: <mount>}`: `next` is the
  mount after the last one the capped round-robin walked, and the next run's
  round-robin starts there. Without it, a cap shorter than one bucket per
  mount would always restart on the first mount and never reach the others.
  A run that visits every bucket removes the cursor.
- The prior-largest part gets at most half of the 30 s total cap: once half
  is spent, the prior buckets not yet walked count as `top_dirs_unvisited`
  and the round-robin starts. Without that bound, six prior buckets at the
  5 s bucket cap fill the run, the next run's prior is the same six, and a
  bucket outside them is never measured (R7 of `5bfad14db`). A skipped prior
  bucket is not in the next run's prior, so the round-robin reaches it.
- A directory is listed in batches of 1024 entries, the caps checked
  between batches, so one huge directory cannot run past them. The
  discovery listings (a mount root and its depth-1 dirs) are not cut: a cut
  there would drop buckets without counting them unvisited.
- `top_dirs_partial` is set by either cap: a bucket that hit its 5 s cap
  (that entry carries `partial: true`) or `top_dirs_unvisited > 0`.
- A bucket whose path `CheckBoxSnapshot` refuses (not printable ASCII, over
  256 bytes) is walked but not listed.
- A mount root that cannot be listed adds 1 to `top_dirs_unreadable` and
  gives no bucket.
- Home redaction (8.7.2 layer 1): the `/etc/passwd` homes are those of
  login accounts only (uid 1000 or more, login.defs' UID_MIN, and not 65534
  nobody), so system homes such as `/var/www` or `/usr/sbin` keep their
  names. `/home/<name>` and `<mount>/home/<name>` are redacted whatever the
  passwd says. The uid is `lstat(<home>).st_uid`, else the passwd uid, else
  `uid-unknown`. The mount path of a `top_dirs` entry is redacted too.
- `du-cache` files default to `$SPL_VAR_APP_DIR/box-stats/` (`top-dirs.json`,
  `du-cursor.json`, `du.lock`); with `$SPL_VAR_APP_DIR` unset, `--out` is
  required. `--mount <m>` (repeatable) replaces the sample's mounts. It
  prints one word: `walked`, `fresh` (younger than `--max-age`, no `--force`),
  `locked` (`--lock-nonblock` on a held `du.lock`) or `reused`.
- The lock wait counts against `--timeout`: the walk gets what is left, so a
  `--force` run behind a cron walk still ends inside 30 s. A wait that
  outlasts `--timeout` fails (exit 1). "Written during the wait" means
  `top-dirs.json` is a new file, a new inode or a new mtime since the wait
  began, not an mtime compared with the clock: the kernel stamps mtime from
  a coarse clock that can read earlier than the caller's `time.Now`.
- `top-dirs.json` and `du-cursor.json` are replaced by a rename, mode 0644.
- `spool box-stats sample [--box <b>] [--top-dirs <f>] [--agents-live <n>]`
  prints the `BoxStat` with `snapshot` (the T11 htop detail plus the cached
  `top_dirs`, `top_dirs_at`, `top_dirs_partial`, `top_dirs_unvisited`,
  `top_dirs_unreadable`); a missing or broken cache gives no `top_dirs`.
  `spool box-stats put` now takes that `snapshot` key and checks it with
  `CheckBoxSnapshot` before sending; the hub stores it from row T13 (until
  then the hub refuses it, which row T12b's legacy strip covers).
- Neither `sample` nor `du-cache` needs hub mode. Neither runs `nice` or
  `ionice`: the caller does (row T12b's cron, row T14's handler).
- Tests: `internal/hubclient/box_du_test.go`, `cmd/spool/box_stats_du_test.go`,
  and the GNU du parity `csi-spl-orc/src/bash/tests/box-du-parity.tst.sh`
  (a hardlink pair, a symlink out of its bucket, a sparse file, nested dirs,
  a depth-1 leaf and an empty dir; green on tmpfs and on ext4).

Built by row T12b (SPL-6318), `csi-spl-orc/src/bash/run/post-box-stats.func.sh`
(`do_post_box_stats`, step 3 of 8.4.1); the choices where 8.4.1 named none:

- Step A runs `spool box-stats sample --box <box> --agents-live <n>
  --top-dirs $SPL_VAR_APP_DIR/box-stats/top-dirs.json` with the host's own
  spool binary (no hub, no desk identity), then `box-stats put` as before.
- A put refused for a field (a binary's `unknown field`, an older hub's
  `lane must be one box stat object`) is sent again without `lane_usage`
  (spec 199 row B3), then without `snapshot.vendors`, then as the legacy v1 object
  (`box`, load, cpus, memory, swap, `agents_live`, `disks` of `mount`,
  `total_kb`, `avail_kb`, `used_kb`: no `snapshot`, htop scalars, `fstype`
  or `at`), then without `used_kb` (c-542). Any other failure is not retried.
- A spool binary without `sample` (older than row T12a) falls back to the
  bash collector `spl_lane_box_sample`, so the tick still sends a v1 sample;
  the bash collector stays for that, and `box-sample-parity.tst.sh` with it.
- Step B runs after the put whatever its result, so a hub outage still
  refreshes the cache for the next tick; the exit code is the put's. A
  failed `du-cache` is a WARN line. `--max-age` is `BOX_DU_EVERY_S`
  (default 900) seconds. `ionice -c 3` is left out where the box refuses it.
  With no `$SPL_VAR_APP_DIR` the sample goes without top dirs and no
  `du-cache` runs.
- Test: `csi-spl-orc/src/bash/tests/box-stats-cron.tst.sh` section 1 (the
  order, the cache, the fallbacks; red control: `du-cache` before the put).

### 8.7 Limits and privacy

#### 8.7.1 Limits

Section 7.5's refresh limits are updated for D1 = B (`SPOOL_HUB_BOX_REFRESH_WAIT`
raised to `45s`; `SPOOL_BOX_SAMPLE_MIN_S` raised to `60s`; `_MIN_S=60` and
`_PER_H=12` stay in force, with v2 `recent` checking both `row.At` and
`snapshot.TopDirsAt` so a recent 5-minute cron tick carrying an older cached
`du` never suppresses an explicit Refresh click):

| limit | value | enforced at |
|---|---|---|
| hub refresh wait cap (`SPOOL_HUB_BOX_REFRESH_WAIT`) | `45 s` (replaces §7 `7 s`; Cloud Run hub timeout is `600 s`, `all.env.yaml:485`) | `hub/box_refresh.go`, cnf `hub.env` |
| per-box hub cooldown (`SPOOL_HUB_BOX_REFRESH_MIN_S`) | `60 s` (v2 `recent` requires BOTH `row.At` AND `snapshot.TopDirsAt` `< 60 s`) | `hub/box_refresh.go`, cnf `hub.env` |
| per-tenant rolling hour (`SPOOL_HUB_BOX_REFRESH_PER_H`) | `12` | `hub/box_refresh.go`, cnf `hub.env` |
| per-box sidecar guard (`SPOOL_BOX_SAMPLE_MIN_S`) | `60 s` + max 1 in-flight collection per box (replaces §7 `30 s`) | `hubclient` `box_sample` handler |
| CPU sampling window | `250 ms` | `BoxSampler.Collect` |
| background cron `du` interval (`BOX_DU_EVERY_S`) | `900 s` (15 min; Refresh bypasses with `--force`) | `spool box-stats du-cache` + `do_post_box_stats` |
| `du` total wall-clock cap (`BOX_DU_TIMEOUT_S`) | `30 s` (under `nice -n 19 ionice -c 3`, serialized by `du.lock`) | `box_du.go` |
| `du` per-bucket cap (`BOX_DU_BUCKET_TIMEOUT_S`) | `5 s` | `box_du.go` |
| `disks[]` cap | `16` mounts (`BoxDisksMax`) | `box_sample.go`, `CheckBoxStat`, rdb `0121` |
| `top_dirs[]` cap | `10` entries (`BoxTopDirsMax`), path printable ASCII `<= 256` bytes, absolute, no `..` | `box_du.go`, `CheckBoxSnapshot` |
| `cpu_cores_pct[]` cap | `256` cores (`BoxCPUCoresMax`), values `0..100` | `box_sample.go`, `CheckBoxSnapshot` |
| `snapshot` JSON size cap | `16384` bytes (`BoxSnapshotMaxBytes`) | `CheckBoxSnapshot`, rdb CHECK (`cmd/spool/box_stats.go:50` stdin cap is 64 KiB) |

#### 8.7.2 Privacy and access control (no user names or cross-tenant paths leak)

A shared fleet box can be seated in multiple workspaces (`index.vue:70-75`),
and host directories may contain OS user home directories or other workspaces'
checkouts. Three layers prevent leaks:

1. **Box-side home-directory redaction (before bytes leave the box)**:
   - Any `du` path matching a user home prefix from `/etc/passwd` (or
     `/home/<seg>` or `<data>/home/<seg>`) has the `<seg>` username replaced
     with `uid-<st_uid>` (rendered as `<data>/home/<uid>/.cache`, where `<uid>`
     is `uid-<st_uid>`). Numeric UID distinguishes heavy accounts for operators
     while never transmitting personal or OS login names.
   - **Scope limit (explicit)**: box-side rewriting covers home-directory
     prefixes only; per-user or workspace-named directories outside homes (for
     example `/tmp/<user>-...` or checkout folders) are not pattern-rewritten
     on the box. Preventing their disclosure to other workspaces relies
     explicitly on the hub's write-time and read-time gates below.
2. **Tenant isolation, write-time stripping, and box-owner lock**:
   - `box_stats` and `box_snapshots` both enforce PostgreSQL RLS (`tenant_scope`).
   - On **write** (`box_stats_put` / `box_sample_put`), if `x.tenant` is NOT the
     operator workspace AND `box` is pinned in more than one workspace, the hub
     strips `top_dirs` before storing in `box_snapshots` and sets
     `details_redacted: true`, so a shared box's host paths are never written
     into a non-operator tenant's row.
   - On **read**, both `GET /v1/tenant/box-stats` and
     `POST /v1/tenant/box-stats/refresh` apply `lockViewFor`
     (`internal/hub/box_lock_view.go:133`) to both `rows` and `snapshots`: a
     box locked to someone else is completely omitted.
3. **Who may see `top_dirs` (`du`) (hub read-time gate)**:
   - **`htop` header + `df` mounts**: readable by any `audit.read` holder in the
     workspace (`biz_owner`, `product_owner`, `admin`), as `box_stats` is today.
   - **`top_dirs`**: returned ONLY when the caller is:
     - (a) an **operator workspace admin** (`operatorActor`,
       `internal/hub/fleet_load.go:124` — sees every non-locked box in the
       operator workspace), **OR**
     - (b) a **`tenant.settings` holder (`admin` or `biz_owner`)** in a
       non-operator workspace AND the box is **dedicated to that workspace**
       (pinned in no other tenant) or **owned by the caller under a box-owner
       lock** (`BoxLock.IsOwner(hum)`).
   - For every other `audit.read` caller (e.g. a customer workspace viewing a
     shared fleet box, or a `product_owner`), the hub strips `top_dirs`,
     `top_dirs_at`, `top_dirs_partial`, `top_dirs_unvisited`,
     `top_dirs_unreadable` from the response and sets `details_redacted: true`.
     Neither host directory layouts nor non-home paths ever cross a workspace
     boundary.

### 8.8 Tests (with red controls) and build rows

Every test lands with its build row and ships with its red control
(`developer-guide.md` 2.12.1: seen RED on the planted defect, then GREEN, both
outputs in the commit body). Store/migration rows run `PRE_PUSH_TIER=full`
(real Postgres + RLS tests, `developer-guide.md` 2.6.4, 2.12.4). Row **T17** is
a live dev verification and measurement row (like section 7's T8), not a code
gate, so it has no red control; its commit body carries the measured numbers.

#### 8.8.1 Tests and red controls

| test | where | proves | red control |
|---|---|---|---|
| store + PG RLS (T10) | `internal/store/box_stats_test.go`, `rls_test.go`, `rls_failclosed_test.go` | new `box_stats` scalar cols + `box_snapshots` upsert/list/prune on Memory and Postgres; `TestRLSCoversEveryTenantTable` covers `box_snapshots`; a statement without a tenant reads 0 rows; `CheckBoxSnapshot` rejects > 10 dirs, `..` paths, > 16 KiB | drop the `box_snapshots` RLS policy or `..` path check: the test fails |
| `htop` header + `df` collector (T11) | `internal/hubclient/box_sample_test.go` | two-pass `/proc/stat` fixture yields exact total + per-core CPU % and user/sys/iowait; `/proc/meminfo` yields buffers/cached/swap_total; `/proc/loadavg` + `/proc/uptime` yield tasks/threads/uptime; `df` rule includes an agent-root `tmpfs` while excluding `/run` `tmpfs` and container `overlay` | drop the agent-root `st_dev` check (so `/tmp` `tmpfs` is dropped) or break `/proc/stat` delta: the test fails |
| Go `du` walker + coverage + redaction + parity (T12a) | `internal/hubclient/box_du_test.go` + `csi-spl-orc/src/bash/tests/box-du-parity.tst.sh` | fixture tree sizes match real GNU `du -kx` (allocated blocks, hardlink dedup, symlinks not followed, `-x` boundary); depth-2 top-10 ordering; prior-largest-first + cursor round-robin order; a bucket hitting its 5 s cap stops with `partial: true`; when total cap ends with buckets unvisited, **`top_dirs_partial: true` and `top_dirs_unvisited > 0`**; unreadable dirs counted in `top_dirs_unreadable` without aborting; `/home/<user>` and `<data>/home/<user>` rewrite to `uid-<n>` before JSON encode; `--force` bypasses `--max-age`, waits on `du.lock` and reuses a file written during the wait | (1) remove hardlink dedup: parity fails; (2) remove `/home/<user>` redaction: privacy assertion fails; (3) drop the unvisited-bucket `top_dirs_partial = true` check: coverage test fails |
| cron order + cache + fallback (T12b) | `csi-spl-orc/src/bash/tests/box-stats-cron.tst.sh` | `do_post_box_stats` posts the sample BEFORE invoking `du-cache`; skips `du` scan while cache is `< BOX_DU_EVERY_S` or `du.lock` is held; strips v2 fields and retries cleanly when a stub legacy hub refuses unknown fields | run `du-cache` before `box-stats put`: ordering assertion fails |
| hub snapshot + v2 `recent` + privacy gate (T13) | `internal/hub/box_stats_test.go`, `box_refresh_test.go` | `box_stats_put` and `box_sample_put` store scalars + upsert `box_snapshots` in one tx (`at` identical, future `top_dirs_at` clamped `<= at`); v2 `recent` asks a box whose `row.At < 60 s` but `top_dirs_at > 60 s`, and skips it only when both are `< 60 s`; write-time strip omits `top_dirs` when storing a shared box under a non-operator tenant; `GET /v1/tenant/box-stats` returns `snapshots`; `POST /refresh` returns `boxes[].snapshot`; `lockViewFor` hides locked boxes' snapshots; non-operator admin on a shared box gets `details_redacted: true` with `top_dirs` stripped, while operator admin and dedicated-box admin see them | (1) bypass the operator/shared-box write or read redaction gate: customer-admin test sees `top_dirs` and fails; (2) check `row.At` alone for v2 `recent`: stale-`du` refresh test fails |
| box handler v2 + fresh `du` on Refresh (T14) | `internal/hubclient/box_sample_test.go` | `spool hub-run` advertises `FeatureBoxLiveV2`; on `box_sample` frame it collects `htop` + `df` FIRST, then runs fresh `du-cache --force` (under `nice`/`ionice` + `du.lock`, bounded by 30 s cap) and sends scalars + fresh `top_dirs` + `top_dirs_at` in `box_sample_put`; reuses freshly written `top-dirs.json` when waiting on an in-flight cron scan; ignores duplicate `box_sample` for same `req` across a socket roll and sends `box_sample_put` on the active socket; enforces 1 in-flight and `SPOOL_BOX_SAMPLE_MIN_S = 60 s` guard; missing/corrupt `top-dirs.json` still sends `htop` + `df` with `top_dirs: []` | serve cached `top-dirs.json` without running `du-cache --force`, or run `du` before `htop`: freshness / ordering assertion fails |
| WUI summary + refresh (T15) | `csi-spl-wui/tests/unit/box-summary.test.mjs`, `tests/e2e/box-summary-table.test.mjs`, `tests/e2e/box-refresh.test.mjs` | summary table shows actual CPU %, Load 1/5/15, RAM `used / total (%)`, Swap `used / total`, fullest mount `used / size (%)`, snapshot time + age, Refresh button (only with `tenant.settings`, disabled with active progress state while waiting up to 45 s); Refresh updates values in place and marks stale boxes; i18n gates + 375 px no sideways scroll | read RAM/load from 24-hour `detail.system` or drop stale branch: test fails |
| WUI `BoxLiveSnapshot` (T16a) | `csi-spl-wui/tests/unit/box-resources.test.mjs`, `tests/e2e/box-live-snapshot.test.mjs` | renders `htop` header + per-core bars, full per-mount `df -P` table (`Mount`, `Type`, `Used`, `Size`, `Avail`, `Use%`), top-10 `du` table with its own `top_dirs_at`, `partial` badge, unreadable note, and redacted notice when `details_redacted`; i18n gates + 375 px no sideways scroll | omit `Used` size column or ignore `details_redacted`: test fails |
| WUI configured demotion & stale removal (T16b) | `csi-spl-wui/tests/e2e/box-live-snapshot.test.mjs`, `tests/unit/monitoring-allocation.test.mjs` | live snapshot and `BoxSummaryTable` appear ABOVE `MonitoringAllocation` on `index.vue`; `MonitoringAllocation` sits below inside collapsed `Configured (planned)` `<details>`; `MonitoringBoxFacts` / `BoxStatsPane` no longer render stale 24-hour `mem_avail_mb`, `swapLine`, or `sys.load`; i18n gates | leave `MonitoringAllocation` at line 29 above `BoxSummaryTable`, or leave `sys.load` in `MonitoringBoxFacts`: DOM order / stale-value check fails |

#### 8.8.2 Build rows (dependency-ordered, smallest first)

Rows **T1** (`38da97302`), **T2** (`8604ad411`), **T4** (`2af5387bf`) and **T9**
(`0674db0a5`) from section 7.9 are already on `origin/master` (`16fbe330e`).
The remaining section-7 rows (**T3, T5, T6**) stay prerequisites below; section
7's **T7** and **T8** are absorbed into **T15** and **T17** so the WUI and live
dev measurement are built once. **T17** is a measurement/verification row with
no red control. Top-process tables (former optional row T18) are dropped per
owner decision D2 = N.

| row | builds | test (8.8.1 / 7.8) | needs |
|---|---|---|---|
| T3 *(§7)* | box `box_sample` handler in `readLoop`, 60 s guard (`SPOOL_BOX_SAMPLE_MIN_S`) + 1 in-flight, `FeatureBoxSample` in hello (`internal/hubclient`) | 7.8 box handler (frames, guard, hung df) | T1, T2 *(done)* |
| T5 *(§7)* | hub pending map, `box_sample` frame send, hello catch-up, `box_sample_put` accept (`internal/hub`) | 7.8 two-instance delivery | T1, T4 *(done)* |
| T6 *(§7, updated for D1 = B)* | `POST /v1/tenant/box-stats/refresh`, `tenant.settings`, limits (`SPOOL_HUB_BOX_REFRESH_WAIT=45s`, `_MIN_S=60`, `_PER_H=12`), `ViewBoxes` asked set, wait, cnf + tpl-gen | 7.8 refresh contract, silent box, never-sampled box, limits | T5 |
| T10 | migration `<NNNN>_box_live_snapshot.sql` (`box_stats` scalar cols + `box_snapshots` with RLS), Go store types, `CheckBoxSnapshot`, Memory + Postgres store | store + PG RLS (`PRE_PUSH_TIER=full`) | — |
| T11 | Go `htop` header + `df` agent-root collector (`BoxSampler` 250 ms `/proc/stat` + `meminfo`/`uptime`/`loadavg` + `df` `st_dev` exception), `FeatureBoxLiveV2` | `htop` header + `df` collector | T2 *(done)*, T10 |
| T12a | Go time-capped `du` walker (`box_du.go`), prior-largest + cursor order, `top_dirs_partial` on capped/unvisited, `uid-<n>` home redaction, `spool box-stats du-cache` (`--max-age`, `--force`, `--lock`, `--lock-nonblock`) / `sample` | Go `du` walker + coverage + redaction + parity | T11 |
| T12b | Bash `do_post_box_stats`: sample/put first, then throttled `du-cache` (`--lock-nonblock --max-age 15m`, `nice -n 19 ionice -c 3`), legacy hub fallback strip | cron order + cache + fallback | T12a |
| T13 | hub `box_stats_put` / `box_sample_put` snapshot upsert + write-time shared-box strip, v2 `recent` check (`row.At` + `top_dirs_at`), `GET /v1/tenant/box-stats` `snapshots`, `POST /refresh` `boxes[].snapshot`, `lockViewFor` + read-time privacy gate | hub snapshot + v2 `recent` + privacy gate | T6, T10 |
| T13b | hub `GET /v1/view/roster`: a box's network facts (IPs, gateway, DNS) pass the same T13 gate (`boxDetailGate`, `box_facts_network.go`); a reader it does not show gets `network_redacted: true` and no `network`; WUI Network block, card and row say "Network details are shown to the box's operator or owner admin." (owner, t1 78f0138c form 5ef46a79: "hide them like the directory paths"; SPL-6990) | `TestRosterNetworkFactsGate`, e2e `box-live-snapshot` L4b | T13 |
| T14 | box `spool hub-run` v2 handler: `FeatureBoxLiveV2`, collects `htop` + `df` first then runs fresh `nice -n 19 ionice -c 3 spool box-stats du-cache --force` (30 s cap, `du.lock` wait/reuse), `SPOOL_BOX_SAMPLE_MIN_S=60`, socket-roll safe | box handler v2 + fresh `du` on Refresh | T3, T11, T12a, T13 *(hub deploys first)* |
| T15 *(absorbs §7 T7)* | WUI client `refreshBoxStats`, snapshot helpers (`box-resources.mjs`, `box-summary.mjs`), `BoxRefreshButton.vue` (with in-progress state up to 45 s), upgraded `BoxSummaryTable.vue` (CPU %, Load, RAM, Swap, Fullest disk, Snapshot time, State), i18n + GCT | WUI summary + refresh + i18n gates | T9 *(done)*, T13 |
| T16a | WUI `BoxLiveSnapshot.vue` (`htop` header + per-core bars, full `df -P` mount table, top-10 `du` with `top_dirs_at`/partial/unreadable/redacted) wired into `index.vue` & `[id].vue`, i18n + GCT | WUI `BoxLiveSnapshot` + i18n gates | T15 |
| T16b | Remove 24-hour volatile duplicates (`mem_avail_mb`, `swap`, `load`) from `MonitoringBoxFacts.vue` & `BoxStatsPane.vue`, label daily facts as static daily facts, demote `MonitoringAllocation.vue` below live boxes as collapsed `Configured (planned)`, i18n + GCT | WUI configured demotion & stale removal + i18n gates | T16a |
| T17 *(absorbs §7 T8)* | Monitoring > Boxes help text; on dev with T14 boxes + T16b WUI live: 10 timed Refresh clicks (proving click-to-render inside 30–60 s / hub wait `<= 45 s` and `top_dirs_at` advancing on every Refresh), live parity check against `df -P`, `htop` and `du`, and shared-box privacy verification | measurement & live proof in commit body (no red control: n, min, max, shas, binary versions) | T14 on dev boxes, T16b deployed |

T10 has no prerequisite and can land in parallel with T3, T5 and T6.

### 8.9 Where this extends or changes section 7

1. **Refresh budget, `du` freshness & guards (7.3, 7.5, 7.6.5)**: per owner
   decision D1 = B (`cd8860d7`), Refresh runs a fresh time-capped `du` scan
   after `htop` + `df -P`; `SPOOL_HUB_BOX_REFRESH_WAIT` rises from `7 s` to
   `45 s` (click-to-render `<= 47 s`, inside the owner's 30–60 s allowance),
   `SPOOL_BOX_SAMPLE_MIN_S` rises from `30 s` to `60 s` (plus 1 in-flight per
   box), and v2 `recent` checks both `row.At` and `snapshot.TopDirsAt` so a
   recent 5-minute cron tick carrying cached `du` does not suppress an explicit
   Refresh click.
2. **Mount filter (7.2, 7.6.3)**: adds the agent-root `st_dev` exception for
   `tmpfs`/`overlay` (including dedicated `>= 1 GiB` `/tmp`) and optional
   `fstype`, while preserving `df -P` `Use%` arithmetic.
3. **Sample payload & collector (7.6.1, 7.6.3)**: extends `BoxSampler.Collect`
   with the 250 ms `/proc` `htop` header; Refresh invokes fresh `du-cache --force`
   (under `nice -n 19 ionice -c 3` + `du.lock`) while the 300 s cron reads the
   cached `top-dirs.json` first and refreshes it at most every 15 min after;
   adds `FeatureBoxLiveV2`; retires the bash `awk` collector on
   `do_post_box_stats` in favour of `spool box-stats sample` (keeping a
   fallback strip for older hubs).
4. **Database & retention (7.6.5, 7.7)**: section 7 needed no migration;
   section 8 adds one forward-only migration (`box_stats` scalar columns +
   1-row-per-box `box_snapshots` with RLS), keeping 30-day history lean.
5. **Page layout (7.4, 7.4.1)**: promotes live actual box data above configured
   `(planned)` allocation, adds per-mount `df -P` and top-10 `du` tables plus
   `htop` header, shows an active progress state during the up-to-45 s Refresh
   scan, and removes 24-hour volatile duplicates from daily facts.
6. **Out of scope (7.10)**: CPU % (total and per core) moves into scope per the
   owner's `htop` ask; per-process tables (top CPU / top RSS) stay **out of
   scope** per owner decision D2 = N (`cd8860d7`), alongside periodic
   auto-refresh, threshold alerts and daily host facts refresh.
7. **Build rows (7.9)**: keeps unbuilt T3, T5, T6 as prerequisites (updating
   T3/T6 defaults for D1 = B) and absorbs T7 and T8 into T15 and T17.

### 8.10 Resolved owner decisions (poll `1a89fe8b`, msg `cd8860d7`)

Both open decisions from v0.5 were answered by the owner (HUM-10, t1 topic
`78f0138c-1877-4538-9d9b-f4b455ca7062`, msg `cd8860d7-147b-4e32-9093-cb30986b762f`)
and folded throughout section 8:

1. **D1 — `du` freshness on Refresh**: **Resolved = B**
   > *"Answer 1: B — Measured again when I press Refresh, even if it takes 30-60 s"*
   - Refresh measures `htop` header + `df -P` first (~0.26 s), then runs a
     fresh time-capped `du` scan (`BOX_DU_TIMEOUT_S = 30 s`,
     `BOX_DU_BUCKET_TIMEOUT_S = 5 s`, under `nice -n 19 ionice -c 3` + `du.lock`)
     and returns all three together. Hub wait cap is `45 s` (click-to-render
     `<= 47 s`, inside 30–60 s), `SPOOL_BOX_SAMPLE_MIN_S = 60 s` + 1 in-flight,
     and v2 `recent` requires both `row.At` and `snapshot.TopDirsAt` `< 60 s`.
     The 300 s background cron continues to post `htop` + `df` + cached
     `top-dirs.json` first and refresh `top-dirs.json` at most every 15 min after.
2. **D2 — Top processes in the `htop` view**: **Resolved = N**
   > *"Answer 2: N — No, htop header values only: CPU, load, memory, swap, uptime (Recommended: what you asked)"*
   - Dropped completely: no process collection, no `top_cpu`/`top_mem` wire or
     store fields, no process tables in WUI, and no row T18.

## 9. Built on origin/master (2026-12-05, `1bc67fb6a`)

Checked by c-056 (SPL-7291, epic SPL-6238) on `origin/master` @ `1bc67fb6a`.
Docs only: nothing was built or changed for this section. Every `file:line`
is on that tree. A sha is the commit that added the item
(`git log --diff-filter=A`) or the commit whose subject names the row
(`git log origin/master -E --grep='SPL-6239|SPL-6318|SPL-6990'`). The test
counts are runs on that tree, 2026-12-05, n=1 run each:

- bash, as the box user, `SPOOL_TEST=1`: `spl-pool-ctl.tst.sh` 25 PASS /
  0 FAIL, `spl-box-deploy.tst.sh` 36 / 0, `desk-cron-trunk.tst.sh` 25 / 0,
  `box-sample-parity.tst.sh` 5 / 0, `box-du-parity.tst.sh` 15 / 0,
  `box-stats-cron.tst.sh` 66 / 0, `prune-go-build-cache.tst.sh` 58 / 0,
  `go-test-trimpath.tst.sh` 5 / 0, `go-cache-throwaway.tst.sh` 2 / 0,
  `box-go-switch.tst.sh` 12 / 0.
- Go, `GOFLAGS="-mod=mod -trimpath" go test -count=1 -run 'Box|RosterNetwork|Feature|Hello'`
  on `internal/wire`, `internal/store`, `internal/hub`, `internal/hubclient`
  and `cmd/spool`: all five `ok`. Memory store only: the Postgres twins
  (`PRE_PUSH_TIER=full`) were not run here.
- WUI unit and e2e tests (rows T9, T15, T16a, T16b): not run here (no
  generated bundle). They are named from the tree only.
- Live, read-only, on one box (n=1): `ENV=dev POOL_CMD=status ./run -a do_spl_pool_ctl`
  and `ENV=dev BOX_DEPLOY_CMD=check ./run -a do_spl_box_deploy` from the
  main checkout at `1bc67fb6a`; `crontab -l` of the box user.

| item | spec section | state | evidence (file:line, sha, test) | gap |
|---|---|---|---|---|
| `do_spl_pool_ctl`, verbs `status` / `start` / `stop` / `restart` / `ensure`, `DRY_RUN=1` default | 4, 4.2 | built | `csi-spl-orc/src/bash/run/spl-pool-ctl.func.sh:62-75` (`44df5bd77`); `spl-pool-ctl.tst.sh` 25/0 | - |
| rows `desk:*`, `lease`, `peer`, `pool-serve`, `cron:<tag>`; `running` / `stopped` / `missing` | 3.1, 4.1, 4.2 | built | `spl-pool-ctl.func.sh:166-212`; live dev status on one box printed every row kind | - |
| box rows only when `ENV` is the box env (`LEASE_ENV`, default `prd`) | 4.1 | built | `spl-pool-ctl.func.sh:84`, `:248`, `:281`; live dev status: `lease running fleet (env prd)` untouched by a dev run | - |
| `stop` writes the env pause marker, `start` removes it; `ensure` honours it | 4.2 | built | `spl-pool-ctl.func.sh:222-244`, `:249-255`, `:282`; `spl-pool-ctl.tst.sh` checks 3 and 9 PASS | - |
| the lease pause `<spool root>/dispatch/lease.pause` | 4.4 | built | `c99f51e41`; `spl-pool-ctl.func.sh:81`, `:262`, `:283`; `desk-reconcile-cron.sh:404-408`; `desk-cron-trunk.tst.sh` check 10 PASS (4 cases with control), `spl-pool-ctl.tst.sh` checks 3, 8, 9 PASS | - |
| kill only by own pid file or lock; tmux-pane and cmdline guard | 4.3 | built | `spl-pool-ctl.func.sh:144-162`, `:306-327`; `spl-pool-ctl.tst.sh` check 6 PASS (a pane `spool pool serve` is refused and lives) | - |
| a prd `start` / `stop` / `restart` needs the owner's go | 4.3 | dropped as code; a rule reviews enforce | rule only: `do_spl_pool_ctl` has no prd guard (`spl-pool-ctl.func.sh:62-75`); `DRY_RUN=1` is the default. I believe, unchecked, that the seeds' prd-go rule is the only control | none: owner msg `db31928b`, answer 4 = A (9.1 row 4) |
| dirty desk checkout recovered into `refs/rescue/desk-cron/<ts>`, never cleaned | 4.5 | built | `8e1895d8d`; `csi-spl-orc/src/bash/scripts/desk-reconcile-cron.sh:286-345`; `desk-cron-trunk.tst.sh` check 11 PASS (6 cases) | - |
| `pool-serve` row: `spool pool serve`, `do_spl_pool_serve`, `do_spl_pool_serve_install_cron`, `# csi-spl:pool-serve` | 3.1, 3.2, 4.2, 5.2 | not built | `git grep` of both action names on master: no definition; no `pool serve` subcommand in `cmd/spool`; live dev status: `pool-serve missing not built yet (spec 070 L3)`. `do_spl_pool_ctl` and `do_spl_box_deploy` already skip it (`spl-pool-ctl.func.sh:132-141`, `spl-box-deploy.func.sh:244`, `:257`) | moved to spec 070 row L3 (owner msg `db31928b`, answer 1 = A; 9.1 row 1) |
| `do_spl_box_deploy`, `check` / `install` / `remove`, dry run by default, idempotent | 5 | built | `csi-spl-orc/src/bash/run/spl-box-deploy.func.sh:57-117` (`d858ff827`); `spl-box-deploy.tst.sh` 36/0 (checks 1, 3, 10, 11) | - |
| no literal host, user or box: box from `spl_desk_box_default`, user `$USER`, fail fast on a missing var | 5 | built | `spl-box-deploy.func.sh:64-69`; check 7 PASS | - |
| prerequisites: tools on the cron PATH, main checkout, cron checkout, spool root, cnf, per-env key, root key | 5.1 | built | `spl-box-deploy.func.sh:131-197` (`--check-tools` at `:193-197`); checks 4, 5, 6 PASS; live dev `check` printed every PREREQ `ok` (root key `todo`, unset) | - |
| `BOX_DEPLOY_PKGS=1` installs missing tools with `sudo` | 5.1 | built | `spl-box-deploy.func.sh:138-140`, `:199-220`; I believe, unchecked, that no test runs the package-manager path | no test names it |
| step 2: the one binary build through `spl_host_spool` | 5.2 | built | `spl-box-deploy.func.sh:222-231`; `spl_host_spool` `csi-spl-orc/lib/bash/funcs/spl-cloud-cnf.func.sh:483`; check 2 PASS (binary built before the crons) | - |
| step 3: the installers of 3.2, peer crons once `peer/crons.applied` | 5.2 | built | `spl-box-deploy.func.sh:236-245`; check 8 PASS (a failing installer stops the run, named) | the list adds `box-update` (`c8ec112d0`, `do_spl_box_update` `spl-box-update.func.sh:43`); the 3.2 table names it since v0.8 |
| steps 4-5: `POOL_CMD=start`, then `status` non-zero on a stopped row; retired and moved desks dropped (`box_deploy_drop_retired`) | 5.2 | built | `spl-box-deploy.func.sh:353-390` (`2577d0e85`, `7e3ef69db`); checks 9 and 15 PASS | - |
| `remove`: `POOL_CMD=stop`, each installer's remove; state dir, keys, spool root kept | 5.2 | built | `spl-box-deploy.func.sh:85-88`; check 10 PASS (no `csi-spl:` line left, binary kept) | - |
| 5.3 stub acceptance: install twice one line per tag; missing tool named; remove leaves no line; worktree refused | 5.3 | built | `spl-box-deploy.tst.sh` checks 2, 3, 4, 5, 10 PASS | - |
| 5.3 live acceptance: a box with `ENV=dev` shows `POOL_CMD=status` all `running` | 5.3 | not built | no commit body on master records it (`git show -s d858ff827` names the stub test only). Live dev `check` on one box: 3 desk rows running, 2 retired and 2 unpinned stubs dropped, 2 pinned desks stopped, so an install there would exit non-zero | the live run was never recorded: follow-up SPL-7315 (9.1 row 3) |
| cron table: desk-reconcile (dev, prd), unanswered-sweep, agent-id-reap, orch-rotate, dispatch-rotate, agent-identity-reconcile, agent-boot-restore, box-cron:*, box-update, peer crons | 3.2 | built | installers: `spl-desk-install-service.func.sh:101`, `spl-unanswered-sweep-install-cron.func.sh:38`, `spl-agent-id-reap-install-cron.func.sh:24`, `spl-orch-rotate-install-cron.func.sh:31`, `spl-dispatch-rotate-install-cron.func.sh:70`, `spl-agent-identity-install.func.sh:23`, `spl-agent-boot-restore-install-cron.func.sh:45`, `install-box-crons.func.sh:52`, `spl-peer-crons.func.sh:43`, `spl-box-update-install-cron.func.sh:26` (all `csi-spl-orc/src/bash/run/`); every tag but the peer ones is in the measured crontab (`box-update` was not checked there; added to this row in v0.8) | the peer crons are not applied on the measured box (`peer missing`): spec 068, not this spec |
| `weekly-full-scan` cron | 3.2 | built | `csi-spl-iac/src/bash/run/install-weekly-full-scan-cron.func.sh:37`; in the deploy list (`spl-box-deploy.func.sh:243`) | the measured box's crontab has no `# csi-spl:weekly-full-scan` line (`crontab -l \| grep -c weekly-full-scan` -> 0, both agent users); I did not check why |
| Go build cache prune, busy-cache rule, critical-disk cap | 3.2 | built | `be8193786` (`prune-go-build-cache.func.sh:622`, `setup-go-cache-prune-cron.func.sh:32`), `b7bcbc7e8` (SPL-2986), `803a87f1d` (SPL-3912); `prune-go-build-cache.tst.sh` 58/0; `# csi-spl:go-cache-prune` in the measured crontab | - |
| api tests run with `-trimpath`; no throwaway `GOMODCACHE` with the shared cache | 3.2 | built | `e692d4ebf` (`go-test-trimpath.tst.sh` 5/0), `369b25d5f` (`go-cache-throwaway.tst.sh` 2/0), `csi-spl-api/src/bash/tests/hub-pg.tst.sh:26` | - |
| box Go go1.26.10, `do_box_go_switch` | 3.2 | built | `01d485a0c` (`csi-spl-iac/src/bash/run/box-go-switch.func.sh:222`, `box-go-switch.tst.sh` 12/0); `readlink -f /usr/local/go` -> `/usr/local/go1.26.10` on the measured box | - |
| T1 wire `box_sample`, `box_sample_put`, feature `box_sample` | 7.6.1, 7.9 | built | `38da97302`; `internal/wire/wire.go:157`, `:162`, `:167` | - |
| T2 Go collector `BoxSampler.Collect`, bash parity | 7.6.3, 7.9 | built | `8604ad411`; `internal/hubclient/box_sample.go`; `box-sample-parity.tst.sh` 5/0 | - |
| T3 box handler in `readLoop`, guard + one in flight, feature in the hello | 7.6.3, 8.8.2 | built | `e23e1bbc6`; `internal/hubclient/hubclient.go:695`, `box_sample_frame.go`; Go `hubclient` ok | - |
| T4 NOTIFY channel `spool_box_sample`, `store.BoxSampleWaker` | 7.6.2, 7.9 | built | `2af5387bf`; `internal/store/box_sample_wake.go:20`; Go `store` ok (Memory) | Postgres twin not run here |
| T5 pending map, frame send, hello catch-up, `box_sample_put` accept | 7.6.2, 7.9 | built | `0ef8bb911`; `internal/hub/ws.go:198`, `box_refresh.go`; Go `hub` ok | - |
| T6 `POST /v1/tenant/box-stats/refresh`, `tenant.settings`, limits, `ViewBoxes` asked set, cnf | 7.5, 7.6.2, 8.7.1 | built | `c5fa1ded8`; `internal/hub/box_refresh.go:343-344`; `internal/config/config.go:701-703` (45s / 60 / 12); cnf `csi-spl-cnf/csi-spl/all.env.yaml:600-602`; `TestBoxRefreshOneRequestPerBox` `box_refresh_test.go:623`; Go `hub` ok | - |
| T7 WUI button, age, stale mark | 7.9 | built (as T15) | absorbed into T15 (8.8.2) | - |
| T8 10 timed clicks on dev, click to render | 7.9 | not built | absorbed into T17 (8.8.2); see T17 | see T17 |
| T9 summary table, one row per box | 7.4.1, 7.9 | built | `0674db0a5`, `e20037af4`; `csi-spl-wui/src/components/BoxSummaryTable.vue`, `src/utils/box-summary.mjs`, `pages/monitoring/boxes/index.vue:56`; tests `tests/unit/box-summary.test.mjs`, `tests/e2e/box-summary-table.test.mjs` (not run here) | - |
| T10 migration `0317_box_live_snapshot.sql`, `box_snapshots` + RLS, store | 8.6.2, 8.6.3 | built | `98ea35ea6`; `csi-spl-rdb/src/sql/postgres/spool-hub/0317_box_live_snapshot.sql`; `internal/store/box_stats.go:302-306` (`BoxTopDirsMax`, `BoxCPUCoresMax`, `BoxSnapshotMaxBytes`); Go `store` ok (Memory) | PG / RLS tests not run here |
| T11 htop header + df agent-root collector, `FeatureBoxLiveV2` | 8.3.1, 8.3.3 | built | `beb97e3d0`; `internal/hubclient/box_header.go`, `box_df.go`; `internal/wire/wire.go:173`; Go `hubclient` ok | - |
| T12a Go `du` walker, `spool box-stats du-cache` / `sample` | 8.3.2, 8.4.1 | built | `43f637b25`, `fd559ee2b` (R7 W1), test fixes `0812a1c10`, `8cdf638b7`, `6477b3390`; `internal/hubclient/box_du.go`, `box_du_cache.go`; `box-du-parity.tst.sh` 15/0 | - |
| T12b `do_post_box_stats`: sample/put first, then throttled `du-cache`, legacy strip | 8.4.1 | built | `d632ad6f6`; `csi-spl-orc/src/bash/run/post-box-stats.func.sh:35`; `box-stats-cron.tst.sh` 66/0 | - |
| T13 hub snapshot upsert, shared-box strip, v2 `recent`, `snapshots` on GET and Refresh, `top_dirs` gate | 8.4.2, 8.7.2 | built | `2cd41248d`; `internal/hub/box_snapshot.go`; Go `hub` ok | - |
| T13b roster network facts behind the T13 gate, `network_redacted` | 8.8.2 | built | `2a7953559`, `4aa20a78b` (SPL-6990); `internal/hub/box_facts_network.go`, `TestRosterNetworkFactsGate` `box_facts_network_test.go:29`; Go `hub` ok | - |
| T14 box v2 `box_sample` handler: htop + df first, fresh `du-cache --force`, put on the current socket | 8.4.1 | built | `37055cd96`; `internal/hubclient/box_sample_v2.go`, `box_sample_v2_test.go`; Go `hubclient` ok; `1678a7670` (SPL-6880) gives the sidecar `SPL_VAR_APP_DIR` and `SPL_WT_ROOT` | - |
| T15 WUI `refreshBoxStats`, `BoxRefreshButton.vue`, upgraded summary table | 7.6.4, 8.5 | built | `b5691c078`, `fc15cf991`; `csi-spl-wui/src/utils/spool-client-lazy.mjs:1006`, `src/types/mjs-shims.d.ts:177`, `index.vue:58`, `[id].vue:95`; `tests/e2e/box-refresh.test.mjs` (not run here) | - |
| T16a `BoxLiveSnapshot.vue` on the cards and `[id].vue` | 8.5 | built | `d776f4709`, `1a1d3df4c`; `index.vue:94`, `[id].vue:99`; `tests/e2e/box-live-snapshot.test.mjs` (not run here) | - |
| T16b allocation below the boxes in a collapsed `<details>`, daily free memory, swap and load dropped | 8.5 | built | `0f48fd039`; `index.vue:113-115` | - |
| T17 help text for Monitoring > Boxes | 8.8.2 | built | `a01aa9b3a`; `csi-spl-doc/doc/help/boxes.md`, `monitoring.md` and the WUI copies | - |
| T17 live proof: 10 timed Refresh clicks on dev, `df` / `htop` / `du` parity | 8.8.2 | not built | `a01aa9b3a` body: "NOT RUN. No dev box reports to dev (rows=0)"; the owner ruled to skip them until a dev box reports (form `b1a8f297`, 2026-12-01). The shared-box privacy look on prd was done (n=1, PASS) | waits on a dev box that reports box stats: follow-up SPL-7314 (9.1 row 2) |
| top-process tables (former T18) | 8.10 D2 | dropped | owner poll `1a89fe8b`, D2 = N | - |

### 9.1 What is left

Decided by the owner on 2026-12-05 (HUM-10, t1 `c32655b8`, msg `db31928b`,
poll `74d5cfa5`, answers 1-4 = A). Rows 1-4 are the poll's rows.

1. **`pool-serve`**: **moved to spec 070**. Spec 070 row L3
   ([070 section 9](../070-three-second-response/spec.md#9-lanes)) owns
   `spool pool serve`, `do_spl_pool_serve` and
   `do_spl_pool_serve_install_cron`, and says so there. Both actions here
   already read "not built yet" and skip it.
2. **T17 / T8 live measurement**: **follow-up SPL-7314** (status todo). It
   waits until a dev box reports box stats to dev, then runs the 10 timed
   Refresh clicks and the `df` / `htop` / `du` parity. A box is set to report
   to dev, beside its default line, with
   `BOX_STATS_CRON_ENV=dev DRY_RUN=0 ./run -a do_setup_box_stats_cron` (the
   line tagged `# csi-spl:box-stats-dev`, SPL-9250); its ticks need a pinned
   dev desk on that box and end in FATAL without one.
3. **5.3 live run**: **recorded in [9.2](#92-53-live-run-2026-12-21)** (SPL-7315, 2026-12-21, `n=3` boxes): 1 pass (no dev desks on the box) and 2 fail (pinned dev desks `stopped`).
4. **4.3 prd go**: **dropped as code; a rule reviews enforce**. The rule is
   written in 4.3 (its `prd` bullet) and in every agent seed; no guard is
   added to `do_spl_pool_ctl`.
5. **Spec drift** (not a poll row): the 3.2 table lists `box-update` since
   v0.8. The measured box's missing `weekly-full-scan` line is box state, not
   a build: the installer is in the deploy list, and the per-box run of
   SPL-7315 records each box.

Every row is now built, dropped, moved or tracked by a follow-up. Epic
SPL-6238 stays open while its follow-ups SPL-7314 and SPL-7315 are open:
a lane brief that names a closed epic is refused
([lane issue and docs](../../doc/md/lane-issue-and-docs.md) section 0.3).

### 9.2 5.3 live run, 2026-12-21

Measured 2026-12-21 (`n=3` live fleet boxes, `n=1` run per box) on
`origin/master` @ `e2a7be9a2b`, read-only (`ENV=dev POOL_CMD=status ./run -a do_spl_pool_ctl`
and `ENV=dev BOX_DEPLOY_CMD=check ./run -a do_spl_box_deploy`, `DRY_RUN=1`;
`sat` and `<pc box> (1)` run by their box orchestrators from the cron
checkout, `<pc box> (2)` run locally from the lane worktree).

| box | `POOL_CMD=status` rows not running (with why) | `BOX_DEPLOY_CMD=check` missing items | verdict |
|---|---|---|---|
| `sat` (`<cloud box>`, 2026-12-21, `n=1`) | 4 `desk` rows `stopped` (`no live hub-run`: 2 unpinned stubs not counted, 2 pinned desks stopped now); `peer` `missing` (`no seat in <spool root>/peer/seats`); `pool-serve` `missing` (`not built yet (spec 070 L3)`) | `PREREQ checkout missing` (cron linked worktree; installers require the main checkout); `PREREQ root-key todo` (`ROOT_KEY_JSON` unset, needed on a desk's first seat only) | **fail** (2 pinned dev desks `stopped`) |
| `<pc box> (1)` (2026-12-21, `n=1`) | 7 `desk` rows `stopped` (`no live hub-run`: 2 unpinned stubs not counted, 2 retired desks left stopped, 3 pinned desks stopped now; 2 other `desk` rows `running`); `peer` `missing` (`no seat in <spool root>/peer/seats`); `pool-serve` `missing` (`not built yet (spec 070 L3)`) | `PREREQ checkout missing` (cron linked worktree; installers require the main checkout); `PREREQ root-key todo` (`ROOT_KEY_JSON` unset, needed on a desk's first seat only) | **fail** (3 pinned dev desks `stopped`) |
| `<pc box> (2)` (2026-12-21, `n=1`) | `desk` `missing` (`no desk under <state dir>/dev/desk`); `peer` `missing` (`no seat in <spool root>/peer/seats`); `pool-serve` `missing` (`not built yet (spec 070 L3)`) | `PREREQ checkout missing` (lane linked worktree; installers require the main checkout); `PREREQ key missing` (dev GCP key not present); `PREREQ root-key todo` (`ROOT_KEY_JSON` unset, needed on a desk's first seat only) | **pass** (`OK pool status: every row the box runs is running`; 0 dev desks configured) |

## 10. Box gate slots: waiters are served in arrival order (SPL-7125, SPL-7338)

The box's gate slots (SPL-7125, `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh`;
the pre-push side: [pre-push gate](../../doc/md/pre-push-gate.md) section 1)
let at most `env.prepush.gate_slots` heavy test runs go at once on a box,
or the box's own count (SPL-7913): `SPOOL_BOX_GATE_SLOTS` in its `box.env`,
else cnf `env.prepush.gate_slots_by_box.<box>` (the full order: pre-push gate
section 1).
The rules for a run that waits:

1. **First come, first served.** A waiter that finds every slot busy, or
   anyone already waiting, takes a ticket `q-<seq>` in the slot dir (`seq`
   from `.seq`, so the names sort in arrival order; the file holds the
   waiter's pid, start time, agent and label). Only the oldest live ticket
   may take a free slot, under the guard flock. A later waiter never passes
   an earlier one while it still waits. Measured before it (n=3 waiters, 2
   boxes, 2026-12-05): one pre-push part waited 3294 s while three later
   runs got slots first (relayed from the other box, not verified there),
   two others about 80 min each (measured with `ps` and the `.who` files).
2. **A dead waiter does not block the line.** A ticket whose pid is gone,
   or whose start time differs (a reused pid), is dropped by the next waiter
   that reads the line.
3. **The wait line says the place.** Every 60 s a waiter prints the holders
   and `place <k> of <m> in line`.
4. **The cap ends the wait, once per run.** A run that waited
   `SPL_GATE_SLOT_WAIT_MAX` seconds (3600) goes on without a slot and
   exports `SPL_GATE_SLOT_HELD=capped`, so a suite it starts (the part's own
   `run-all-tests.sh`) does not queue again inside the part's timeout; its
   release unsets the marker, so the next part queues normally. Before it, a
   capped pre-push part started its suite, which waited again from 0 s and
   hit the part's 1800 s budget without running a test (n=2: one pre-push
   log read on one box; one relayed from the other box, not verified
   there).
5. **The part's budget starts once the slot is held.** The pre-push part
   takes its slot before its timeout starts (`_pp_run` in
   `csi-spl-iac/src/bash/run/check-pre-push.func.sh`); the wait shows as
   `slot-wait=<s>` on its PART line.
6. **A land turn is never refused while it moves up (SPL-8110).** A land
   waiter (the `do_spl_push_master` push to master, SPL-7731) counts
   `SPL_GATE_SLOT_WAIT_MAX` from its last step up the line (a ticket ahead
   of it took a slot or was dropped), not from its arrival: it keeps its
   place while the line moves, and is still refused (`SLOT-BUSY`) when
   nothing moves for the cap, e.g. a stuck holder; the REFUSED line says
   how long it went without moving up. Every other waiter still counts from
   its arrival. Measured before it on one box (2026-12-15, n=1 reading of
   the slot dir): 2 slots, 13 tickets, 11 of them land turns; one was
   refused at place 3 of 14 and its lane's next push joined at the back,
   another was refused 3 times. Test:
   `csi-spl-iac/src/bash/tests/gate-slot-land-prio.tst.sh` cases 6 and 7
   (case 6 FAILs with the lib before this change: REFUSED at the 5 s cap
   while the line moved up every ~2.5 s).

Unchanged: the slot count and its cnf row, the cap's default, the
re-entrancy through `SPL_GATE_SLOT_HELD`, `SPL_GATE_SLOTS=0` and CI (no
slot), the `.who` record. Test: `csi-spl-iac/src/bash/tests/gate-slot.tst.sh`
cases 7 to 10 (order a, b, c kept in 20 of 20 reps; 0 of 20 with the lib
before this change).

## 11. A memory limit per lane (SPL-8044)

Owner HUM-10, poll ac068a2a, msg ca44ba1d: "Memory limit per lane" (after
one box froze for about 10 hours, 2026-12-14 23:53Z to 12-15 09:52Z,
journald wedged). Before it lanes ran with no memory limit: one runaway lane,
or many test gates at once, could take a box's last memory.

### 11.1 Where the limit sits

The agent user hop (`su --pty - <agent>`) opens a logind session: measured
on one box, every lane's CLI sat in its own `user-<uid>.slice/session-cNNNN.scope`
(n=28). A scope made by the box user before the hop would be left at once, so
the limit is set after it, by the agent user's own systemd manager:

- the launch line of a spawn (`spawn-core.inc.sh`) and of a restore
  (`restore-core.inc.sh`) puts `scripts/lane-mem-scope.sh` right after its
  `exec`, before the harness;
- that script runs the harness, and so the CLI and every child it starts
  (its test runs too), as `systemd-run --user --scope --slice=spl-lanes.slice
  --unit=spl-lane-<id>-<pid> -p MemoryHigh -p MemoryMax -p MemorySwapMax`;
  a scope runs it in the same process, so the tmux pane, its tty and its
  resize signals are as before;
- it first sets `MemoryMax` of `spl-lanes.slice`, the parent of every lane
  of that agent user (`fleet_max`), so the lanes together leave the rest of
  the box to sshd, journald and tmux.

A running lane is never touched: the limit applies to new spawns and
restores only.

### 11.2 The values

cnf `env.box.lane_mem` (`csi-spl-cnf/csi-spl/all.env.yaml`): `memory_high`
(reclaim and slow down over it), `memory_max` (the OOM killer over it, in
that lane only), `swap_max`, `fleet_max`, and `by_box.<box>` for any of the
four. First one set wins, key by key: the env (`SPOOL_LANE_MEM_HIGH`,
`_MAX`, `_SWAP_MAX`, `_FLEET_MAX`), the box's `box.env` (the same names; a box
that may not be named in the repo), `by_box`, the default.
`SPOOL_LANE_MEM=off` (env or box.env) or `enabled: false` turns it off. A
value is `<n>K|M|G|T` (n from 1, the unit required: systemd reads a bare
number as bytes, and 0 is a zero cap), `<n>%` of the box's RAM (1-100) or
`infinity`; anything else refuses the spawn or the restore (exit 2 from
`spool_lane_mem_prefix`, no launch line).

The defaults, from the measurement of 2026-12-15 on a 64 GB, 16-CPU box:

| what | measured | how |
|---|---|---|
| an idle lane (claude and its MCP children) | 0.45-0.83 GB anon, page cache 0-11.7 GB (n=28 lanes) | `memory.stat` anon / file of each `session-*.scope` |
| a claude CLI alone | 348 MB RSS on average, 484 MB max (n=28) | `ps -o rss` of every `claude` |
| the csi-spl-api gate (`run-all-tests.sh`, tier full, `go test -race ./...`) | 4.7 GB anon at most, 12.2 GB `memory.peak` with page cache, rc 0 (n=1; anon sampled every 0.5 s from the test phase on, so the build phase's anon is not in it) | the gate in its own `systemd-run --user --scope` |
| the web build (`pnpm run generate` at its 3072 MB heap limit, SPL-9770; measured 2026-12-28 on a 62 GB box) | 4.7 / 4.8 GB anon at most, 5.6 / 6.8 GB `memory.peak` with page cache, no memory stall, rc 0 (n=2); 6.0 / 6.2 GB anon at the old 6144 MB | `memory.stat` every 0.5 s in a lane scope at 8G; [heap note](../016-spool-testability/generate-heap-per-page-2026-12-21.md) section 5 |
| the busiest lane sessions of that day | 3.7-4.4 GB `memory.peak` with page cache | `memory.peak` of each `session-*.scope` |

A changed store or hub package broke that (SPL-9770): each Postgres test group
of `hub-pg.tst.sh` is its own `go test` process, and go does not share a compile
that is still running, so every group compiled the package again. Measured
2026-12-28 at 8G on a 16-CPU, 62 GB box, `-race` with coverage, after a change
to `internal/store`; "groups" is `hub-pg.tst.sh` up to its package suites with
every test filtered out (database set-up, compile and link only):

| what | anon at most | wall | box load (avg) |
|---|---|---|---|
| one compile of `internal/store` tests | 2.2 / 2.1 GB | 66 / 86 s | 8 / 12 at the end |
| one compile of `internal/hub` tests | 4.5 / 4.5 GB | 157 / 231 s | 9 / 17 at the end |
| groups, each compiling for itself (n=1) | 8.1 GB, at the limit: 5 store compiles at once, 7.7 million file refaults | not finished after 14 min, stopped | 43 at the stop |
| groups, each package compiled once first (`pg_compile`) | 4.7 / 4.5 GB, 0 and 0.3 s of memory stall | 479 / 475 s | 16 / 16 |
| the same with the tests running (n=1; a memory result only, its copy of the tree lacked files 11 tests read) | 5.3 GB, 0.6 s of memory stall | 1940 s | 31, highest 63 |

The fast tier needs no such step (n=1 each, same change): `go vet ./...` 2.1 GB
anon, 36 s, load 10; every test package compiled by one `go test ./...` 4.9 GB
anon, 102 s, load 18.
The CI job `hub: Postgres gate` took 991 s with `pg_compile` (n=1, green),
against 684..1292 s, median about 1015 s, for 16 green `master` runs before it.

So `memory_high: 8G` (a lane and a full gate run under it; page cache over
it is reclaimed first), `memory_max: 12G` (only a runaway reaches it),
`swap_max: 2G`, `fleet_max: 85%` (on 64 GB about 9.6 GB stays for the rest
of the box). A whole push gate with the Go and Postgres parts, run at 16G on a
tree with `pg_compile`, held at most 6.3 GB of anon and shared memory together,
with no memory stall (n=1, 2026-12-28, load 27; its store group a ran into go
test's 20 min limit, the other 7 groups passed).

The steps that table lacks, measured 2026-12-29, two runs each, one at a time
([build memory note](../016-spool-testability/build-memory-2026-12-28.md)):

| what | anon at most | CPU | wall | box load (avg) |
|---|---|---|---|---|
| the type check (`pnpm run typecheck`, 4096 MB heap limit) | 3.29 / 3.27 GB | 208 / 145 s | 178 / 117 s | 18.6 / 17.7 |
| one compile of `internal/hub` tests after a change to `hub` | 4.57 / 4.39 GB, nearly all of it the one process that compiles `hub_test` | 253 / 214 s | 192 / 163 s | 10.4 / 12.6 |
| one browser test shard (1 of 8), on a hosted 4-CPU runner | 1.65 / 1.51 GB | 2820 / 3273 s | 1781 / 1950 s | 4.1 / 3.9 |
| two such shards at once, same runner | 2.80 / 2.63 GB | 3737 / 4007 s | 1742 / 1790 s | 6.8 / 6.5 |

None of them needs another limit. On a box the limit does not hold a browser:
Chrome moves itself into a scope of its own unless
`DBUS_SESSION_BUS_ADDRESS=disabled:` is set, so it is neither counted nor
capped in the lane's scope.

### 11.3 No delegation: no limit, with a WARN

Where the agent user has no systemd manager (no logind session, as with
`SPOOL_RUN_AS_AGENT=sudo-i`), the memory controller is not delegated to
`user@<uid>.service`, or `systemd-run` refuses a probe scope, the lane
starts with no limit and a `WARN` on its pane and in
`<spool root>/<id>/lifetime/journal.log`. A lane that does not start is
worse than one with no limit.

### 11.4 Tests and proof

`csi-spl-orc/src/bash/features/spawn-agents/tests/test-lane-mem.sh`: the cnf,
by_box, box.env and env order; off; a bad value refused by the resolver, the
spawn and the restore; the spawn and restore lines; the `systemd-run` line
and the slice limit with a stubbed `systemd-run` / `systemctl`; the three
fallbacks. Live proof: one throwaway lane, `systemctl --user show
spl-lane-<id>-<pid>.scope -p MemoryMax`.

### 11.5 The tmux server is never in a lane's scope (SPL-8342)

Owner HUM-10, poll 4e6066cf answer A, msg 8cc1a6ea: no lane slot ever hosts
the box's tmux server. What happened (one box, 2026-12-16 to 12-17, n=1): a
lane ran `box-sessions/scripts/sessions-boot.sh` by hand through `sudo`
while no server ran. `sudo` changes the user, not the cgroup, and tmux's
daemon fork stays in it, so the fleet's server lived in that lane's scope
for a day. Every pane started from it was charged to the lane's
`memory_high` of 8 GiB and throttled (`memory.current` 8.45 GiB, 387
processes, 71 in D state, load 95 on 25 CPUs): the box read as short of CPU.

**The start.** Every start of the fleet server goes through
`tmux_server_new_session`
(`csi-spl-orc/src/bash/features/spawn-agents/lib/tmux-server-scope.inc.sh`):
`sessions-boot.sh`, `do_spl_agent_boot_restore`,
`do_spl_agent_identity_restore`, the watchdog's boot pass and
`do_tmux_restart`. A call that finds a server is a plain client. Else:

| the caller | a scope can be made | none can be made |
|---|---|---|
| inside a lane's scope | `spl-tmux-<n>.scope` in `spl-tmux.slice` | REFUSED, nothing starts |
| anywhere else (cron, a login) | the same | the plain start, with a WARN in the caller's log |

The scope is made by the systemd manager of the socket's owner, and only
when that user lingers (`loginctl enable-linger <user>`): without it the
manager, and the server in it, ends at the user's last logout.
`do_tmux_restart` asks before it stops the old server, so a refusal leaves
that one running.

**The check.** `do_fleet_tmux_health_guard` (box cron `rel-tmux-health`,
every minute) reads the server's cgroup: in a `spl-lane-*` scope its state is
`LANE_SCOPE` (exit 1, one throttled note to the orchestrator), and a `HUNG`
server found in one says so in the note. By hand, as the socket's owner:

```bash
cat /proc/$(tmux -S <socket> display-message -p '#{pid}')/cgroup
```

A path with `spl-lane-` is wrong. The guard only reports: a running server is
moved or restarted on the owner's go.

Tests: `spawn-agents/tests/test-tmux-server-scope.sh` (stubbed `systemd-run`
and cgroup tree; the library, the four orc callers, and no other direct
start), `csi-spl-utl/src/bash/tests/tmux-restart.tst.sh` case 8,
`tmux-health-guard.tst.sh` cases 16 and 17.

## 12. Git gc on the shared main checkout (SPL-8694)

Every lane worktree of a box shares the main checkout's `.git`. Lanes leave
unreachable objects behind (rebased, amended or dropped work), and git keeps
them loose for `gc.pruneExpire`, by default `2.weeks.ago`. Once the loose
count passes `gc.auto` (6700), every fetch or commit starts another
`git gc --auto` that can neither pack nor prune them: a loop.

Measured, n=1 each:

| box | git | sha | loose | older than 1 day | older than 14 days |
|---|---|---|---|---|---|
| sat (c-300, msg be2983fc, 900 s window, 16 cores) | 2.47.3 | `291798b55` | 7,618 | 4,354 | 0 |
| deb (c-893, 2026-12-22, `count-objects -v`, `find -mmin`) | 2.39.5 | `291798b55` | 72,093 | 61,069 | 0 |

On sat the gc loop took 722 CPU-s in 900 s, 5.01% of the box, more than any
crontab line. On deb `.git/gc.log` held "too many unreachable loose objects",
so git 2.39 backed off; git 2.47's `maintenance run --auto --detach` runs gc
`--no-detach` and does not back off.

**The setting.** `cd csi-spl-utl && DRY_RUN=0 ./run -a do_box_git_gc_tune`
sets `gc.pruneExpire = 1.day.ago` in the main checkout's `.git/config` (the
path from `spl_main_checkout`). It prints the value, `gc.auto`, the loose
count and a `gc.log` before and after, runs no gc, and an equal value is
not written again. `DRY_RUN=1` (default) prints the plan only.
`gc.auto` and `gc.worktreePruneExpire` keep their defaults: the threshold
is not the cause, and the worktree expiry only removes stale
`.git/worktrees/<id>` dirs, not objects.

**Why it is safe.** git-gc(1), NOTES: "Any object with modification time
newer than the --prune date is kept, along with everything reachable from
it", and gc keeps "objects referenced by the index, remote-tracking
branches, reflogs ... and anything else in the refs/* namespace". A day is
far longer than any write in flight. The test proves a linked worktree's
staged blob, a commit only in its HEAD reflog, and a stash, all aged 2 days,
survive the gc.

**Tests:** `csi-spl-utl/src/bash/tests/box-git-gc-tune.tst.sh` (fixture
repos only: 2560 unreachable blobs aged 2 days, `gc.auto=256`; without the
action `gc --auto` leaves 2560 loose, with it 0, for `gc.cruftPacks` false
and true; the failure paths: no git, not a main checkout, a read-only
`.git`, a bad value).

Running it on a box is a separate step, placed after the land.

<!-- version: 0.12.0 · updated: 2026-12-22 -->
