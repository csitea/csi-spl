# Box checks: agent runbook

> Generated from qto doc `a75c180a-8293-4f6b-b732-43f3af20e5e9`; edit it there. Workspace `t1`. This file is its export: `cd csi-spl-orc && ./run -a do_spl_doctree_export_md` rewrites it.

For agents. The technical sequence of a box OS review: the checks, the exact
commands, the go / no-go rules and a ready prompt for the next review lane.
People read "How the agents keep the boxes healthy" in this folder instead.
This doc is exported 1:1 to md with `do_spl_doctree_export_md`; a dispatcher
copies section 6 into a lane brief.

Source: the box review of t1 topic `fc2df9b5` (SPL-7317), the baseline
SPL-7323, the hidepid measure SPL-7328, the daily check SPL-7330
(spec `csi-spl-doc/specs/071-box-runtime`).

<a id="ws-doc-de3d40c2-eb96-4344-a8c7-5c2d8a1c7809"></a>
## 1 Rules

1. **Read only, unless the owner said go for that file on that box.** Every
   check below changes nothing. `do_box_os_apply` is a dry run unless
   `DRY_RUN=0`, and `DRY_RUN=0` needs the owner's go naming the file and the
   box (poll answer msg id in the brief).
2. **Every OS setting lives in git.** A setting found on a box and not in
   `csi-spl-iac/cnf/box-os/` is a finding: add it to the baseline (a coding
   lane), never fix it by hand.
3. **Measure before you harden.** A change that can blind or stop the fleet's
   own tools (hidepid, firewall, sshd `AllowUsers`, cgroup shares) gets a
   read-only measure lane with a go / no-go first (SPL-7328 is the pattern).
4. **Both boxes, same baseline.** Compare every box of the class; a setting on
   one box only is drift.
5. **Hygiene.** No key, token, password, host key, credential path, user
   name, box name or host in a doc, a commit or a post meant for the repo:
   placeholders (`<box>`, `<class>`, `<DESK_USER>`).

<a id="ws-doc-817a0cad-b8f9-4c39-9f96-0c27e7b897b4"></a>
## 2 The check sequence

Run on each box, from the main checkout of that box (`<repo>`), as the box
user. `<class>` is `pc` or `satellite` (`BOX_CLASS=` in the box config).

<a id="ws-doc-5230d320-c207-4c1d-881b-60e3b1559146"></a>
### 2.1 Seat start checks

```bash
cd csi-spl-orc && ./run -a do_spl_box_seat_check
```

Six rows `box=local check=<c> verdict=pass|fail`: `hidepid`, `ptrace`,
`suid_dumpable`, `core_pattern`, `swap`, `tmpfs`. Exit 1 when one fails.

<a id="ws-doc-85500f4b-d949-443e-bac7-f8070396f41a"></a>
### 2.2 OS baseline drift

```bash
cd csi-spl-iac && BOX_CLASS=<class> ./run -a do_box_os_drift
```

One line per setting: `ok` / `drift` / `missing` / `n/a`. Exit 0 clean, 3 on
any drift, 1 when it could not run (no `BOX_CLASS`: a finding, the box is not
classed).

<a id="ws-doc-fde33aa5-4c33-467a-b723-7734aa12375e"></a>
### 2.3 Both at once, as the daily cron does

```bash
cd csi-spl-utl && ./run -a do_box_os_daily_check
```

Prints `box-os OK|DRIFT|ERROR drift=<n> seat_fail=<n> errors=<n> shallow=<n>`
and one line per finding; with `DRY_RUN=0` it sends one note to the orchestrator per
new set of findings. Box cron `rel-box-os` (`23 5 * * *`, reliability round
row 13) runs it daily.

`shallow=<n>` (SPL-8481) counts the box's git trees that are shallow clones:
the shared checkout, its `-desk-cron` sibling and every self-updating
checkout in the running user's crontab (`BOX_OS_CHECK_GIT_TREES` replaces
the list). On a shallow clone every `merge-base --is-ancestor`, "landed?"
and `rev-list --count` read past its boundary is wrong, so each one is a
`WARN shallow <path>` finding and the state is DRIFT. The fix,
`git -C <path> fetch --unshallow origin`, waits for the orchestrator's go.
The install-cron actions unshallow a shallow clone themselves before they
add a new self-updating checkout to it (`spl_git_unshallow`,
`csi-spl-orc/lib/bash/funcs/spl-desk-cron-checkout.func.sh`).

Install the row once per box:

```bash
cd csi-spl-orc && DRY_RUN=0 BOX_CRONS_ONLY=rel-box-os ./run -a do_install_box_crons
```

<a id="ws-doc-f601ae86-90de-41ed-a6e0-fc12f4d9cbcd"></a>
### 2.4 Package drift

```bash
cd csi-spl-iac && BOX_CLASS=<class> ./run -a do_box_pkg_drift
```

<a id="ws-doc-b85772ac-dddc-4162-a01d-d948fbc0285e"></a>
### 2.5 The reliability round rows

Read their logs under `<var>/rel/` or run them by hand (dry run):
`cd csi-spl-utl && ./run -a <action>` for `do_os_reboot_required_check`,
`do_os_systemd_unit_check`, `do_os_clock_sync_check`,
`do_net_cert_expiry_check`, `do_cron_heartbeat_snitch`,
`do_box_disk_inventory`. The schedule:
`csi-spl-doc/specs/146-reliability-round/tasks.md` section 4.

<a id="ws-doc-66385183-5bdb-4290-b4f2-25467f535154"></a>
## 3 The review checklist

The inventory areas of the SPL-7317 review. Each row: measure, then record
"in baseline / box only / missing / fine".

| area | measure | baseline file or action |
|---|---|---|
| security updates | pending count, `unattended-upgrades` installed and on | `apt-auto-upgrades.conf`, `apt-unattended-origins.conf` |
| kernel and reboot | reboot pending, services on old libraries | `do_os_reboot_required_check` |
| sysctl | `kernel.yama.ptrace_scope=2`, `fs.suid_dumpable=0`, `vm.swappiness` | `sysctl-hardening.conf`, `sysctl-vm.conf` |
| core dumps | hard core limit 0, `Storage=none` where systemd-coredump is installed | `limits-core.conf`, `coredump.conf` |
| /proc hidepid | `hidepid=invisible` + `gid=<spool-agents gid>` | in flight (H4 lane), lands in `csi-spl-iac/cnf/box-os/` |
| swap | none, or encrypted / zram only | `do_box_swap_encrypted` |
| runtime dir | `/run/user/<uid>` on tmpfs | seat check `tmpfs` |
| clock | NTP synced, offset under 1 s | `do_os_clock_sync_check` |
| journald | size capped | review |
| AppArmor, failed units | enabled; no failed unit | `do_os_systemd_unit_check` |
| listening ports | only ssh outside localhost | review |
| sshd | keys only, no root login, no X11, `MaxAuthTries 3`, `AllowUsers` | review (H9, not picked) |
| firewall | default drop on a box that moves between networks | review (H9, not picked) |
| docker | anonymous volume prune, log caps, `live-restore` | review (H6, H7, not picked) |
| disk writers | every growing log or cache has a sweep or logrotate rule | `logrotate-pre-push.conf`, the disk guard |
| file modes | gate-slot dir `2770` group `spool-agents`, key files `600` | `file-modes.tsv` |
| pre-push share | CPU / IO share of the gates under load | review (H8, not picked) |
| backups, disk health | backups of the data disk, NVMe SMART | not measured yet |

<a id="ws-doc-8fa65496-0c12-4ced-a97b-14c8a10cf37f"></a>
## 4 Go / no-go

| finding | go | no-go |
|---|---|---|
| `drift` / `missing` of a baseline file | dry run `do_box_os_apply`, post the diff, apply on the owner's go | applying without the go, or editing the box by hand |
| a setting on a box and not in git | a coding lane adds it to `csi-spl-iac/cnf/box-os/` | leaving it on the box only |
| a change that can blind the fleet's tools | a read-only measure lane first | applying on a guess |
| `ERROR` of the daily check | fix the cause (box config `BOX_CLASS`, a check's rc) | reading ERROR as clean |
| a seat check `fail` | the baseline file that covers it, then apply per box with the go | turning the check off |

Apply, given the go for `<file>` on `<box>`:

```bash
cd csi-spl-iac && BOX_CLASS=<class> ./run -a do_box_os_apply
```

```bash
cd csi-spl-iac && sudo env BOX_CLASS=<class> BOX_OS_FILES=<file> DRY_RUN=0 ./run -a do_box_os_apply
```

Then 2.2 again: only `ok` / `n/a`.

<a id="ws-doc-c2e782bd-5a3c-4c04-b17d-9e8d04548427"></a>
## 5 Output of a review

One post for the owner (`csi-spl-doc/doc/help/how-to-post.md`): what was
measured and how, the lessons, a table of changes (id, box, what, why, risk)
and a poll of the changes to pick. Root changes never run in the review
lane. The full inventory goes to a report file named in the post.

<a id="ws-doc-f5fa33ec-8335-4d61-835a-cb456b4e1731"></a>
## 6 Prompt for the next review lane

Paste into the brief of the next box OS review lane, replacing `<...>`:

```text
Box OS review of <boxes>, READ ONLY: change nothing on any box. Follow the Qto
doc "Box checks: agent runbook" (t1, guides/DevOps), sections 1-5.
1. On each box run 2.1 (seat check), 2.2 (baseline drift), 2.4 (package drift)
   and read the reliability round logs (2.5). Keep the raw output.
2. Walk the checklist of section 3 on each box; one row per area: in baseline /
   box only / missing / fine, with the command that measured it.
3. Every setting found on a box and not in csi-spl-iac/cnf/box-os/ is a finding.
4. Compare the boxes of a class: a setting on one only is drift.
5. Write the owner post of section 5: lessons, a table of changes (id, box, what,
   why, risk), a poll to pick. A change that can blind the fleet's tools is
   proposed as a measure lane first (section 4).
6. No key, user name, box name or host in a repo file; the report file stays on
   the box.
Issue: <SPL-n>. Epic: SPL-2364. Spec: csi-spl-doc/specs/071-box-runtime.
```
