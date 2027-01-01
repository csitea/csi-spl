# Box OS baseline: the non-default OS settings of a fleet box, in git

SPL-7323, [spec 071](../../specs/071-box-runtime/spec.md), the owner's H1
(HUM-10, t1 topic `fc2df9b5`, poll answer msg `124c121d`): "Anything which
is non-default operating system settings, etc., must be, in one way or
another, saved in the source code of this spool hub." / "And there should be
a provisioning script on how to apply it to a bare operating system."

Every OS setting a fleet box needs beyond the Debian default lives in
`csi-spl-iac/cnf/box-os/`, one file per setting area. Two actions use it:

| action | what it does |
|---|---|
| `do_box_os_apply` | a **dry run** by default: per file, OK or DRIFT / MISSING, the diff and the exact commands. `DRY_RUN=0 BOX_OS_FILES=<file,...>` writes only the files named (one owner GO per file) |
| `do_box_os_drift` | read-only, one line per setting (`ok` / `drift` / `missing` / `n/a`), exit 3 on any drift: for the daily box check |

The daily box check runs it by itself (SPL-7330): box cron `rel-box-os`
(`23 5 * * *`, reliability round row 13) runs `cd csi-spl-utl && DRY_RUN=0
./run -a do_box_os_daily_check`, which runs `do_box_os_drift` and
`do_spl_box_seat_check` on this box, read-only, and sends the orchestrator
one note per new set of findings (again after 7 days). It never applies;
install it once per box with
`cd csi-spl-orc && DRY_RUN=0 BOX_CRONS_ONLY=rel-box-os ./run -a do_install_box_crons`.

Root changes on a fleet box still need the owner's GO, one per file; the
dry run output is what the GO is given on.

## 1. Provision a bare box

The one sequence, from the repo checkout on the box. `<class>` is `pc` or
`satellite` (also read from `BOX_CLASS=` in the box config,
`/var/spool-hub/box.env`).

### 1.1 Packages the baseline needs

```bash
cd csi-spl-iac && BOX_PKG=unattended-upgrades BOX_PKG_REASON="box OS baseline H2" AGENT_ID=<id> ./run -a do_box_pkg_install
```

### 1.2 Box-local values

The files that name a user or a home carry `${BOX_OS_<NAME>}` tokens; set
them in the box config (never in git). Today: `BOX_OS_DESK_USER` and
`BOX_OS_DESK_HOME` (the desk user and its home, for `logrotate-pre-push.conf`),
`BOX_OS_BOX_USER` and `BOX_OS_AGENT_USER` (the fleet's box user and agent
user, for `group-spool-agents.tsv` and the hub units). The hub units (1.9) also
read `BOX_OS_HUB_TENANT`, `BOX_OS_HUB_SKIP` and `BOX_OS_REPO_DIR`. An unset token refuses that file, and
the drift check reports it. `${GID:<group>}` is not set by hand: it is the
group's number on the box, read at apply time.

### 1.3 See what would change

```bash
cd csi-spl-iac && BOX_CLASS=<class> ./run -a do_box_os_apply
```

### 1.4 Apply the files given a GO

```bash
cd csi-spl-iac && sudo env BOX_CLASS=<class> BOX_OS_FILES=<file,...> DRY_RUN=0 ./run -a do_box_os_apply
```

It refuses, and writes nothing, when a named file does not target the
class, needs a package the box lacks, has an unset token or fails its check.
Each write backs the old file up under
`/var/lib/csi-spl/box-os/backup/<ts>/` (undo: copy it back) and appends a
line to `/var/lib/csi-spl/box-os/journal.tsv`. A second run prints OK.

### 1.5 Prove it

```bash
cd csi-spl-iac && BOX_CLASS=<class> ./run -a do_box_os_drift
```

Exit 0 and only `ok` / `n/a` lines: the box matches the baseline.

### 1.6 /proc hidepid (H4): the group first, then the mount

H4 (owner, t1 `fc2df9b5` msg `43f9fe03`: "add the mount line + group to the
H1 baseline, dry run by default; you apply per box"; measured GO in
[hidepid-h4-measure.md](../../specs/071-box-runtime/hidepid-h4-measure.md)).
Two files, one GO per box: `group-spool-agents.tsv` (the box user, the agent
user and `polkitd` in `spool-agents`) and `fstab-proc-hidepid.conf` (`/proc`
mounted `hidepid=invisible,gid=<spool-agents gid>`, in `/etc/fstab` and live
by `mount -o remount`). Whatever order they are named in, the groups file
runs first: a fleet reader outside the group would read the other user's
live processes as gone and delete their files. The fstab file is refused
while a required member lacks the group, and while a workspace OS user
(cnf `env.box.workspace_user_prefix`) or the CI runner user is in it.
It is also refused while the census of the measure report (section 2.2)
reads `out` or `unknown` above 0: a process of a member (by effective uid,
in the host pid namespace, `(sd-pam)` left out) lacks the gid on its `Gid:`
/ `Groups:` line. A process keeps the groups it started with, so a run whose
groups file adds a member stops before the remount: restart that user's
sessions, then apply the fstab file alone. As a non-root user the census
cannot read other users' pid namespaces and counts them `unknown`: run the
dry run as root.

1. The census reads `out=0 unknown=0` (the dry run below prints
   `REFUSED group spool-agents: census ...` otherwise).
2. Dry run: `cd csi-spl-iac && sudo env BOX_CLASS=<class> BOX_OS_FILES=group-spool-agents.tsv,fstab-proc-hidepid.conf ./run -a do_box_os_apply`
3. Given the GO: `cd csi-spl-iac && sudo env BOX_CLASS=<class> BOX_OS_BOX_USER=<box user> BOX_OS_AGENT_USER=<agent user> BOX_OS_FILES=group-spool-agents.tsv,fstab-proc-hidepid.conf DRY_RUN=0 ./run -a do_box_os_apply`
4. Prove it: `do_box_os_drift` reads `ok mount /proc ...`, and
   `cd csi-spl-orc && ./run -a do_spl_box_seat_check` passes its `hidepid`
   row.

A process keeps the groups it started with: a seat or tmux server started
before its user joined the group needs a restart (the gate's census finds
it and refuses the remount until then).

### 1.7 How far back the log reaches

The journal is capped at 2 GB on every box (`do_disk_journal_cap`,
`SystemMaxUse=2G`; the disk sweep's `BOX_SWEEP_JOURNAL_MAX` has the same
default). At the rate of 2026-12-31 that is about 52 hours on the satellite box
(523 MB held 13.2 h) and 57 on the pc box (496 MB held 13.7 h): read the log of
a hang within two days. On a full disk journald keeps less by itself
(`SystemKeepFree`). An older drop-in on a box keeps its value until the action
runs there with `DRY_RUN=0`.

### 1.8 A box that hangs restarts by itself (SPL-8055)

The owner's pick (msg `bf4ceab7`). Read-only readings of 2026-12-31, one per
box: the pc box since its boot on 28 December, the satellite box since 27
December.

| switch | decision | why |
|---|---|---|
| `kernel.panic=10` | on | at 0 (the pc box) a panic stops the box for good; the satellite box had 10 from its image |
| `kernel.softlockup_panic=1` | on, at 60 s (`watchdog_thresh=30`) | a CPU that runs no other task for 60 s is dead, not busy. `/proc/sys/kernel/tainted` is 0 on both: no soft lockup since boot, at the default 20 s |
| `kernel.hardlockup_panic=1` | on, at 30 s | a CPU that takes no interrupt. The detector is off on the satellite box (`kernel.nmi_watchdog=0`), so there it does nothing |
| `kernel.panic_on_oops=1` | on | the killed task may leave kernel locks held, a hang later. `tainted=0`: no oops on either since boot |
| `kernel.hung_task_panic=1` | on, at 20 min, in its own file so it can be left out | ONE task blocked on I/O that long restarts the box. `kernel.hung_task_warnings` falls by one per report and is still 10 on both: no task was blocked even 120 s in 3 and 4.5 days, a tenth of the limit. One boot per box, not proof for a worse disk day |
| `RuntimeWatchdogSec=5min` | on where `/dev/watchdog0` exists | systemd feeds the hardware timer; when it cannot, the hardware resets the box. The satellite box has no such device: n/a |

Dry run, then one file per GO (`systemd-watchdog.conf` for the pc box only):

```bash
cd csi-spl-iac && sudo env BOX_CLASS=<class> BOX_OS_FILES=sysctl-hang-restart.conf,sysctl-hung-task.conf,systemd-watchdog.conf ./run -a do_box_os_apply
```

After the watchdog file, `systemctl show -p RuntimeWatchdogUSec` reads `5min`.
Copying a backup back is an undo for a file that existed; for a new one, remove
it, then set its keys back with `sysctl -w` (or `systemctl daemon-reload`).

**What these switches do not catch.** They run inside the kernel, so a kernel
that is frozen as a whole, or a VM its host has stopped or starved, never gets
to them. The pc box still has its hardware timer for that; the satellite box
has nothing inside it. They can also miss a box that thrashes: with swap full
and the disk throttled, each task may still run a little now and then, so no
CPU is locked up and no task counts as hung, yet nobody can log in. The hang of
the satellite box on 22 December (07:09Z to 10:35Z) was noted as "swap full, IO
blocked"; its log is gone, so whether a switch would have fired is not known. For the satellite box both cases need
someone outside it: `do_gcp_vm_reset_if_benched`
([vm-auto-reset.md](../../specs/057-satellite/vm-auto-reset.md)) resets it from
another box. It is on (`env.box.vm_reset.enabled: true`, the owner's go
35c69c1f, 2026-12-31, SPL-9639): the home box resets the satellite at most once
an hour.

### 1.9 The hub connections of a pc box (SPL-7885)

Two system units keep a box connected to the hub, from boot, with nobody logged
in. Only a box whose config names its own workspace has them, others read `n/a`:

```bash
BOX_OS_HUB_TENANT=<the box's own workspace>
BOX_OS_HUB_SKIP=<workspaces never to connect to, one space between two, no quotes; none when there is none>
BOX_OS_REPO_DIR=<the main checkout>
```

Apply `hub-own.sh`, `hub-ws.sh`, `hub-own.service`, `hub-ws.service`, in that
order. The apply starts a stopped unit and never restarts a running one: a
changed file counts from its next start. The drift check compares files only, not
whether a unit runs. The scripts read the agent user's `~/.spool/env`. A
`hub-run.pid` counts only when that live process is a hub-run with this desk's own `SPOOL_ROOT` (SPL-10354).

## 2. The files

| file | classes | why | target |
|---|---|---|---|
| `sysctl-hardening.conf` | pc, satellite | H3: `kernel.yama.ptrace_scope=2`, `fs.suid_dumpable=0` (the seat check's ptrace and suid_dumpable) | `/etc/sysctl.d/60-spl-hardening.conf` |
| `sysctl-vm.conf` | pc | R2: `vm.swappiness=10` | `/etc/sysctl.d/60-swappiness.conf` (the file R2 wrote by hand) |
| `sysctl-hang-restart.conf` | pc, satellite | SPL-8055 (1.8): a lockup or an oops panics, a panic restarts after 10 s | `/etc/sysctl.d/60-spl-hang-restart.conf` |
| `sysctl-hung-task.conf` | pc, satellite | SPL-8055 (1.8): a task blocked for 20 min panics | `/etc/sysctl.d/61-spl-hung-task.conf` |
| `systemd-watchdog.conf` | pc, satellite, only where `/dev/watchdog0` exists | SPL-8055 (1.8): the hardware watchdog, 5 min | `/etc/systemd/system.conf.d/60-spl-watchdog.conf` |
| `limits-core.conf` | pc, satellite | H3: hard core limit 0 | `/etc/security/limits.d/60-spl-core.conf` |
| `coredump.conf` | pc, satellite, only where `systemd-coredump` is installed | H3: `Storage=none` | `/etc/systemd/coredump.conf.d/60-spl-nocore.conf` |
| `apt-auto-upgrades.conf` | pc, satellite | H2: unattended upgrades on | `/etc/apt/apt.conf.d/20auto-upgrades` |
| `apt-unattended-origins.conf` | pc, satellite | H2: Debian point updates + security, the satellite box's origins | `/etc/apt/apt.conf.d/52spl-unattended-upgrades` |
| `logrotate-pre-push.conf` | pc | H10: rotate the desk user's `pre-push.log` | `/etc/logrotate.d/spl-pre-push` |
| `file-modes.tsv` | pc | H10: the gate-slot dir `2770`, group `spool-agents` | modes only, no file |
| `group-spool-agents.tsv` | pc, satellite | H4: the box user, the agent user and `polkitd` in `spool-agents` | memberships in `/etc/group` (`usermod -aG`) |
| `fstab-proc-hidepid.conf` | pc, satellite | H4: `/proc` `hidepid=invisible,gid=<spool-agents gid>` | the `/proc` line of `/etc/fstab`, then `mount -o remount` |
| `hub-own.service`, `hub-own.sh` | pc, only with `BOX_OS_HUB_TENANT` | SPL-7885 (1.9): the hub connection to the box's own workspace | `/etc/systemd/system/spool-<workspace>-hub.service`, `/usr/local/bin/spool-<workspace>-hub` |
| `hub-ws.service`, `hub-ws.sh` | pc, only with `BOX_OS_HUB_TENANT` | SPL-7885 (1.9): the hub connections to every other pinned workspace | `/etc/systemd/system/spool-ws-hubs.service`, `/usr/local/bin/spool-ws-hubs` |

Encrypted swap (R3, H5) is its own lane; it adds its file here when it
lands.

## 3. The file format

A baseline file is installed verbatim (its header comments included), so
the box copy says where it comes from. Its header carries the directives,
one per line, behind the file's own comment prefix (`#`, or `//` for apt):

| directive | meaning |
|---|---|
| `@box-os-classes <class...>` | the box classes it targets; any other box refuses it |
| `@box-os-target <abs path>` | where it is installed |
| `@box-os-mode <octal>`, `@box-os-owner <user:group>` | the installed file's mode and owner |
| `@box-os-after <command>` | run after the install (e.g. `sysctl -p <target>`) |
| `@box-os-check <command>` | run on the rendered copy (its target path replaced) before the install; a failure refuses |
| `@box-os-requires-pkg <pkg>` | refused while the package is not installed; drift says `missing pkg` |
| `@box-os-if-pkg <pkg>` | `n/a` while the package is not installed |
| `@box-os-if-path <abs path>` | `n/a` while the path does not exist (a device the box lacks) |
| `@box-os-if-box-env <NAME>` | `n/a` while neither the env nor the box config sets NAME; read before the tokens |
| `@box-os-sysctl <key>=<value>` | the drift check also reads the live value under `/proc/sys`; `-<key>=<value>`: `n/a`, not missing, on a kernel without the key |
| `@box-os-kind modes` | a modes table instead of a file: rows of classes, path, octal mode, `user:group` (`-` = not checked), why |
| `@box-os-kind groups` | a membership table: rows of classes, group, member, need (`required`, or `if-user` = only where that user exists), why. It only adds members; groups kind files run first in an apply |
| `@box-os-forbid-user <user>`, `@box-os-forbid-prefix-cnf <key>` | (groups) a member that is this user, or starts with the cnf's `env.box.<key>`, refuses the file and every file that requires the group; counted, never named |
| `@box-os-kind fstab` | fstab lines: each replaces the box's `/etc/fstab` line of its mount point (the rest of the file stays); drift also reads the live options in `/proc/mounts`. The after-commands run when the live mount lacks an option. Fstab kind files run last |
| `@box-os-requires-group <group>` | (fstab) refused while a required member of the groups files lacks the group, or a forbidden user is in it |
| `${GID:<group>}` | in any line: the group's number on this box; a missing group refuses the file |

Tests: `csi-spl-iac/src/bash/tests/box-os.tst.sh` (a fake root, no real
`/etc` or `/proc`). The code: `csi-spl-iac/src/bash/run/box-os-apply.func.sh`,
`box-os-drift.func.sh`, `csi-spl-iac/lib/bash/funcs/box-os.func.sh` and
`box-os-kinds.func.sh` (the groups and fstab kinds).
