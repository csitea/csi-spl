# H4: what breaks under /proc hidepid=2 on a fleet box (measured)

SPL-7328, epic SPL-2364, spec 071. Owner HUM-10, t1 fc2df9b5 (poll ce02b0d0,
msg 124c121d): "H4 hidepid: measure lane first". Read only: no mount, sysctl,
file or process was changed on any box. Measured 2026-12-05 on the satellite
box (kernel 6.12, util-linux 2.41.5), tree `91a605888`. The second box was
NOT measured from here (no shell to it); section 5 gives its read-only check.

## 1. Result

**GO**, on three conditions:

1. Mount `/proc` with `hidepid=invisible,gid=<gid of spool-agents>` (section 4).
2. `spool-agents` holds exactly the fleet's box user and agent user (both
   are members today) plus `polkitd`. No workspace OS user and not the CI
   runner user `ghrunner` ever join it.
3. On each box, before the remount, the census of section 2.2 reads `out=0`.

No consumer in csi-spl-orc, csi-spl-utl or csi-spl-iac needs a code change.

## 2. How it was measured

### 2.1 The semantics, in a private namespace

Unprivileged user namespaces are allowed on the box
(`/proc/sys/kernel/unprivileged_userns_clone` -> 1). Inside
`unshare --user --map-auto --map-root-user --mount --pid --fork`, a private
proc was mounted `hidepid=<0|2>,gid=50`, a target `sleep` ran as ns uid 1001,
and each reader ran through `setpriv` as another ns uid. The probes are the
read-only forms the consumers use:

| reader | hidepid | `[ -d /proc/P ]` | comm, cmdline, stat | environ | `ps -u`, `pgrep -u`, `ps -p` | `ls /proc` lists P | `kill -0 P` |
|---|---|---|---|---|---|---|---|
| same uid | 0 and 2 | yes | yes | yes | yes | yes | ok |
| other uid, no group | 0 | yes | yes | no | yes | yes | EPERM |
| other uid, no group | **2** | **no** | **no** | no | **no** | **no** | EPERM |
| other uid, supplementary gid=50 | 2 | yes | yes | no | yes | yes | EPERM |
| other uid, primary gid=50 | 2 | yes | yes | no | yes | yes | EPERM |
| ns root (CAP_SYS_PTRACE) | 2 | yes | yes | yes | yes | yes | ok |

What it shows (n = 1 run per row; these are deterministic kernel checks):

- A reader in the `gid=` group sees exactly what it sees today.
- Another uid's `environ` is unreadable today already (ptrace rule), so
  hidepid changes nothing for the environ readers.
- hidepid does not touch `kill -0`: EPERM before and after.
- Root (the `as_root` and `sudo -n` paths) sees everything.
- Only a reader outside the group loses: `[ -d /proc/P ]` reads "gone", and
  `ps` / `pgrep` / a `/proc/[0-9]*` scan list nothing of the other users.

### 2.2 The live group census

The exemption is checked against the reader's groups at the moment it reads,
and a process keeps the groups it started with. So the question is whether
every fleet process already carries `spool-agents`:

- `getent group spool-agents` -> members: the box user and the agent user.
- Every process of those two uids in the host pid namespace, `(sd-pam)` left
  out, checked for gid 988 on the `Groups:` line of `/proc/<pid>/status`:
  `host-pidns fleet procs: in=344 out=0`.
- The 6 processes of the box uid without the group all run in containers
  (`containerd-shim` parents, pid namespaces other than init's): they have
  their own proc and the host mount does not reach them.
- `docker inspect` of every running container: none uses `--pid=host` or
  bind-mounts `/proc`.
- cron (`initgroups`), `sudo -u`, `su -` and `runuser -u` set the target's
  groups; no code path in the three modules drops them
  (`git grep -nE 'setpriv|clear-groups|newgrp|capsh'` -> only
  `setpriv --pdeathsig` in tests).

### 2.3 Users outside the group

| user | processes | reads other users' /proc? | under hidepid=2 |
|---|---|---|---|
| root (cron.d, systemd, dockerd, guest agents) | 303 | yes | sees all (capability) |
| `ghrunner` (self-hosted CI runners, rootless docker) | 7 | its own jobs only; the tests read their own processes (`pgrep -u "$(id -u)"`, own `environ`) | no break; CI jobs stop seeing fleet command lines, a gain |
| `polkitd` | 1 | yes: the subject's `/proc/<pid>/stat` | **breaks** polkit checks for non-root callers unless in the group: add it (section 4) |
| `messagebus`, `systemd-network`, `systemd-resolve`, `systemd-timesync`, `Debian-exim` | 1 each | peer credentials come from the socket | no break expected; reasoned, not probed |
| postgres container uid 70 | 6 | its own container pid ns | not reached |

## 3. The consumers

### 3.1 Inventory

`git grep -nE 'pgrep|pkill|ps -|/proc/|kill -0|pidof|fuser|lsof' -- csi-spl-orc csi-spl-utl csi-spl-iac`,
tests and docs left out -> 406 lines in 155 files. Leaving out
`docker (compose) ps`, `/proc/self`, `/proc/$$`, `/proc/$BASHPID`, comment
lines and the global files (`/proc/meminfo`, `/proc/sys/...`,
`/proc/mounts`, `/proc/swaps`, ...), which hidepid does not touch, leaves
236 lines; each was read. Crontabs, read only: the box user 60 entries, the
agent user 22, root none, `/etc/cron.d` sysstat and e2scrub only (root).

"box" = the box user (its crontab, `sudo -u <box user>` actions, the git
hooks). "agent" = the agent user (seats, the agent crontab). "root" = an
`as_root` / `sudo -n` read. Box and agent are both in `spool-agents`, so the
"breaks" column is for that group; the last column says what happens to a
reader outside it.

### 3.2 The table

| consumer (file:line) | runs as | needs to see | breaks | fix | if the reader lacked the group |
|---|---|---|---|---|---|
| gate-slot holder `csi-spl-iac/lib/bash/funcs/gate-slot.func.sh:44` | box, agent | the holder's `/proc/<pid>/stat`, either user | no | nothing | holder read as gone: slot stolen |
| pre-push part tree, pipe holders `csi-spl-iac/src/bash/run/check-pre-push.func.sh:1013,1048,1251,1265-1279,1464` | box (hook) | its own runs; a `/proc/[0-9]*/fd` scan | no | nothing | other user's holders missed |
| pre-push stop `csi-spl-iac/src/bash/run/stop-pre-push.func.sh:26,62,65` | box | its own run tree | no | nothing | none |
| own-child waits `check-pre-push-lint.func.sh:626`, `*/src/bash/run/run.sh:468`, `sec-headers.func.sh:81`, `gate-fail-fast.sh:87-101`, `wui-e2e-mock-serve.sh:60`, `spool-mcp.sh:272,285` | caller | its own child | no | nothing | none |
| own ancestry `gcp-billing-invoices-browser.func.sh:105`, `spool-agent-hook.sh:429`, `spool-mcp.sh:173`, `spl-agent-boot-restore-install-cron.func.sh:146` | caller | its own parents | no | nothing | none |
| CI runner reads `orc/lib/bash/funcs/spl-box-ci.func.sh:40`, `apply-gh-runner-cpu-budget.func.sh:307`, `gh-runner-add.func.sh:275`, `setup-ghrunner-go-cache.func.sh:54`, `gh-runner-dirs-sweep.func.sh:49`, `runner-sweep.sh:43-46` | box | `ghrunner`'s `Runner.Worker` | no (the reader is in the group; `ghrunner` need not be) | nothing | runners read as idle |
| proxy pid files `orc/lib/bash/funcs/spl-cloud-cnf.func.sh:516,725` | box, agent | pid of either user | no | nothing | live pid file removed |
| session save `box-sessions/scripts/save-sessions.sh:106` | box (cron) | panes of both users | no | nothing | panes saved as exited |
| laptop box user removal `laptop-box/laptop-box-ctl.sh:70-71` | root | the removed user | no | nothing | none |
| mcp-bot `mcp-bot/lib/id-from-ancestry.inc.sh:11-34`, `mcp-start-chrome.sh:83-280`, `mcp-start.sh:142`, `reap-profiles.sh:261-362` | agent | its own ancestors and Chromes; profile scan of `/proc/[0-9]*` | no | nothing | another user's live profile reaped |
| post-checkout hook `spawn-agents/hooks/post-checkout:36-38` | box (git) | ancestors across a `sudo -u` hop; environ falls back to `sudo -n cat` | no | nothing | ancestor id lost |
| seat state, notify, poke `spool-notify.inc.sh:738` (`ps -t <pane tty>`), `spool-poke-queue.inc.sh:49`, `spool-env.inc.sh:409,1021`, `agent-state.inc.sh` | box, agent | pane processes of the other user | no | nothing | seat read as idle / gone |
| kill guard `spawn-agents/lib/kill-target-guard.inc.sh`, `spool-install/assets/kill-guard/kill-guard.sh` | agent | parses commands | no | nothing | none |
| seat views `agent-top.sh:98-149`, `agent-watch.sh:39-40`, `agent-user-check.sh:21` (`ps -u <box user>`, the CLAUDE.md seat check), `spl-role-id-switch.func.sh:58` | agent, box | every seat, both users | no | nothing | the global seat-owner check would print nothing falsely |
| lane test-server reap `lane-test-server-reap.sh:255-352` | box | `/proc/[0-9]*` of both users; environ via `as_owner` | no | nothing | servers missed |
| root holder scans `lane-scratch-reap.sh:117`, `tmp-wt-reap.sh:197`, `tmp-stale-sweep.sh:86`, `wt-dead-sweep.sh:105`, utl `workdir-sweep.sh:132`, `review-worktree-sweep.sh:71`, `playwright-artifacts-sweep.sh:50`, `home-review-scratch-sweep.sh:159`, `sweep-seat-scratch.func.sh:121-126` | root (unprivileged fallback where `sudo -n` fails) | every holder | no | nothing | the fallback misses holders: live dir removed |
| cmdline scans `tmp-scratch-sweep.sh:120-122`, `spl-session-prune.sh:175,193`, utl `old-stores-prune.sh:56,94,108`, `run-log-sweep.sh:43` | agent cron, box | sessions and stores of both users | no | nothing | **live session read as dead: its scratch or store deleted** |
| spawn chain liveness `spawn-chain-core.inc.sh:42` (`pgrep -f`) | agent, box | the new seat, either user | no | nothing | double spawn |
| hub-run desk readers `spool-harness.sh:165-170`, `spool-mcp.sh:114-253`, `spool-topic-kind.sh:79-94`, `topic-text.sh:98-104`, `spool-mirror.py:729`, `spl-desk-move.func.sh:193`, `spl-desk-up.func.sh:374-585`, `spl-desk-up-boxes.func.sh:101`, `spl-desk-check.func.sh:178`, `spl-desk-mirror-check.func.sh:41`, `spl-latency-probe.func.sh:119`, `spl-agent-identity-restore.func.sh:402-405` | agent, box | the desk's `hub-run` (cmdline, exe); environ only of its own uid, as today | no | nothing | desk read as down: a second desk started |
| tmux window close `tmux-close-window.sh:708-963` | agent, box | the pane's agent, `pgrep -P` | no | nothing | agent missed on close |
| tmux status bar `spawn-agents/assets/tmux-agent-status.conf` | box (tmux server, carries the group) | panes of both users | no | nothing; a server started before its user joined the group needs a restart (census: none) | blank badges |
| watchdog `watchdog/situations/lib.inc.sh`, `spl-watchdog.func.sh:304,355,2123`, `spl-wd-inst-start.func.sh:102`, `spl-wd-peers.func.sh:110,159`, `spl-wd-self-update.func.sh:252` | box (cron) | seats and peers of both users | no | nothing | peers read as dead: restarts |
| login check `spl-agent-login-check.func.sh:409-464` | box | the agent user's claude | no | nothing | wrong kill decision |
| handoff, restart pid files `spl-agent-handoff.func.sh:57`, `spl-agent-restart.func.sh:998`, `agent-identity.py:213` | box | pids of either user | no | nothing | live claim dropped |
| MCP install scan `spl-agent-mcp-install.func.sh:338-428` | caller | its own uid only (skips `st_uid != me`) | no | nothing | none |
| dispatch lease, rotation `spl-dispatch-lease.func.sh:814,3050`, `spl-rotate-lib.func.sh:703-729,975-977`, `spl-rotate-status.func.sh`, `desk-reconcile-cron.sh:234,251` | box, agent | the rotation / holder pid of either user | no | nothing | holder read as gone |
| lane map `spl-lane-map.func.sh:860` | agent | its own jobs | no | nothing | none |
| box-wide `ps -e` `spl-box-restart-prepare.func.sh:136`, `spl-box-link-watch.func.sh:91`, `box-link-watch.py:331`, `spl-push-orphan-check.func.sh:99`, `prune-docker-images.sh:139`, `check-ysg-box-deps.func.sh:197` | box | every fleet process | no | nothing | other user's runs missed |
| reverse tunnel `setup-reverse-tunnel.func.sh:113-114`, `clear-reverse-tunnel-listener.func.sh:48` | box | the ssh pid and its owner | no | nothing | listener owner unknown |
| per-user `ps -u` `spl-dormant-user-revoke.func.sh:103`, `prune-go-build-cache.func.sh:322`, utl `go-modcache-sweep.sh:171` | box | processes of a named user | no | nothing | **a busy user read as idle: its cache pruned or the user revoked** |
| registry dead sweep `spl-registry-dead-sweep.func.sh:54` | box (`sudo -n`, fallback own) | environ of all | no | nothing | none beyond today |
| local hub harden check `spl-local-hub-harden-check.func.sh:186` | box | the hub pid's uid | no | nothing | check unreadable |
| agy handover `spl-lane-handover-agy.func.sh:193-195` | the seat's own user | its own uid | no | nothing | none |
| pool, push, paused seats, channel move, asks tick, mail, tax, incomes, doc-tree timing `spl-pool-ctl.func.sh:147-325`, `spl-push-master.func.sh`, `spl-paused-sigstop.func.sh`, `spl-channel-move.func.sh`, `spl-asks-tick.func.sh`, `spl-mail-send.func.sh`, `spl-tax-sync.func.sh`, `spl-incomes-import.func.sh`, `spl-doc-tree-timing.func.sh` | box, agent | pid files of fleet runs | no | nothing | run read as gone |
| cron snitch utl `cron-heartbeat-snitch.func.sh:349` | box | root's `cron` | no | nothing | cron read as down |
| box stats, proc sample `post-box-stats.func.sh`, utl `box-proc-sample.func.sh` | box (cron) | every process | no | nothing | counts too low |
| orphan reaper utl `orphan-process-reap.func.sh` | box (cron) | every process | no | nothing | orphans missed |
| local hub vault `src/docker/local-hub-pg-vault/vault-entrypoint.sh:42-65` | container | its own pid ns | no | nothing | none |
| seat check, desk start checks `spl-box-seat-check.func.sh:88-92`, `spl-desk-start-checks.func.sh:88-97` | box, desk | `/proc/mounts` options | no; the desk check refuses a `gid=` group that holds the desk's user, so a workspace user must never be in `spool-agents` | nothing | none |

A pre-existing point, unchanged by hidepid: several readers treat a failed
`kill -0` on another user's pid as "gone" (e.g. `spl-rotate-lib.func.sh:719`,
`spl-wd-peers.func.sh:110`, `desk-reconcile-cron.sh:234`). `kill -0` fails
with EPERM across users today already (2.1); whether those reads ever cross
users is not measured here.

## 4. Proposed mount and group

Per box the gid is that box's `spool-agents` number
(`getent group spool-agents | cut -d: -f3`; 988 on the measured box). The
mount option takes a number, not a name.

```
proc /proc proc defaults,nosuid,nodev,noexec,hidepid=invisible,gid=<spool-agents gid> 0 0
```

Live, without a reboot, with the owner's go per box:
`mount -o remount,hidepid=invisible,gid=<gid> /proc`.

Group:

- `spool-agents` = the box user + the agent user (members today) + `polkitd`
  (`usermod -aG spool-agents polkitd`, then restart polkit so it carries the
  group).
- Never `ghrunner`, never a workspace OS user (`<workspace_user_prefix>*`).

Where it lives: the box OS baseline (H1: `csi-spl-iac/cnf/box-os/`,
`do_box_os_apply`). That is the H1 lane's code; this report changes none of
it.

## 5. Risk and what is not proved

- **Low for the fleet**: every consumer's reader is in the group or root,
  and every live fleet process in the host pid namespace carries the group
  (`out=0`).
- **The failure mode is silent and destructive**: a fleet process that
  lacks the group sees no other user's process and reads them as gone. The
  cmdline scans and `ps -u` readers then delete live scratch, stores or
  caches (rows marked bold above). That happens to a seat or cron started by
  a path that skips `initgroups`, or a long-lived process that predates its
  user joining `spool-agents`. Run the census before the remount, and after
  any fleet user is added.
- **polkit**: not probed; the fix is the group (section 4). The fleet uses
  `sudo`, not polkit, for root work.
- **The other box was not measured.** Its read-only check, as either fleet
  user: `getent group spool-agents` names both fleet users, and the census
  loop of 2.2 reads `out=0`.
- **What hidepid adds**: users outside the group (CI jobs, future workspace
  users) stop reading fleet command lines. It adds nothing between the two
  fleet users or against root; `kernel.yama.ptrace_scope` (0 today) is a
  separate check.
