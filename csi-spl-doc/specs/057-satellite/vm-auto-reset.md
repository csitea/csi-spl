# Auto-reset of a benched GCP VM box (SPL-8043)

Owner, t1 382888cb, poll ac068a2a answer ca44ba1d, item 3: "Auto-reset of a
benched GCP VM (GCP mutation)". On 2026-12-14 23:53Z the satellite froze
(journald wedged), was benched at 23:55Z and stayed down about 10 h. A hand
reset (`gcloud compute instances reset`, 09:52Z) brought it back in 1 min
with the data disk untouched. This page says what now does that reset.

## 1. The action

`cd csi-spl-iac && ./run -a do_gcp_vm_reset_if_benched`
(`csi-spl-iac/src/bash/run/gcp-vm-reset-if-benched.func.sh`).

It reads the bench state with `spl_box_benched`
(`csi-spl-orc/lib/bash/funcs/spl-box-bench.func.sh`, the one bench detection,
shared with the owner page of SPL-8042), and resets a box's VM only when all
four hold:

1. the box is a GCP VM: a key of cnf `env.box.vm_reset.boxes`
   (`csi-spl-cnf/csi-spl/prd.env.yaml`). A PC box is never reset.
2. it has been benched for `bench_min` minutes or more (20).
3. this machine has not reset it in the last `cooldown_min` minutes (60).
   The stamp is `<state dir>/<box>.reset`, under
   `$XDG_STATE_HOME/csi-spl/vm-reset`. It is written as `<box>.reset.next`
   before the reset is asked for: if that write fails (full disk, wrong
   owner), there is no reset, one FATAL line and a non-zero exit (SPL-8108).
   A reset that worked renames it to `<box>.reset`; a refused one removes it,
   so no cooldown starts and an earlier stamp is kept. A `.next` left behind
   by a killed run or a failed rename counts for the cooldown too.
4. its ssh probe fails (`ssh <ssh_dest> true` with BatchMode and
   `ssh_timeout_s`). A box that answers is busy, not frozen; this also keeps
   a hub stall, which benches boxes that are fine, from resetting anything.

The reset runs as the VM project's service account (`do_gcp_pin_account`
with `PROJ_ID` = the step's `gcp_project`, the key in a throwaway
`CLOUDSDK_CONFIG`). It never uses the owner account or `~/.config/gcloud`.
Each reset, and each failed reset, is one log line and one alert
(`VM_RESET_ALERT_CMD` gets the text on stdin). A reset refused for a missing
permission names the role it needs, `roles/compute.instanceAdmin.v1`
(`compute.instances.reset`). The IAM change itself needs the owner's go.

Measured 2026-12-15 (read-only, `testIamPermissions` on the instance as the
`csi-spl-all` service account): it holds `compute.instances.reset` and
`compute.instances.get`, so no IAM change is needed for the satellite.

It is a dry run unless `DRY_RUN=0`. While `env.box.vm_reset.enabled` is not
`true`, a `DRY_RUN=0` run is a dry run too.

## 2. The cron and the switch

The box-crons row `gcp-vm-reset` (`csi-spl-orc/cnf/box-crons/box-crons.manifest`,
every 5 min, role `home`: the box that holds the VM project's key) runs
`csi-spl-orc/src/bash/scripts/gcp-vm-reset-cron.sh`. While
`env.box.vm_reset.enabled` is false (the default), it writes one SKIP line and
does nothing. When it is true, it runs the action with `DRY_RUN=0`. Its alerts
go to `#alerts` through `cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_alerts_note`
(kind note, authored by the orch seat).

To turn it on (the owner's go): set `env.box.vm_reset.enabled: true` in
`prd.env.yaml`, land it, pull it into the home box's main checkout, then
install the row: `cd csi-spl-orc && BOX_CRONS_ONLY=gcp-vm-reset DRY_RUN=0 ./run -a do_install_box_crons`.

It is on since the owner's go 35c69c1f (t1 1dfda844, 2026-12-31, SPL-9639:
"at most once an hour"), for sat only, from the home box. To switch it off
again: set `enabled: false`, land it and pull it into the home box's main
checkout; the next tick writes the SKIP line.

## 3. Tests

- `csi-spl-iac/src/bash/tests/gcp-vm-reset-if-benched.tst.sh` covers these
  cases: benched for less than 20 min, no reset; benched for 30 min and the
  ssh probe fails, one reset as the service account, with a stamp and an
  alert; within 60 min of a reset, none; after 61 min, a reset again; ssh
  answers, none; a box that is not a VM, none; the default dry run prints the
  command only, and so does `enabled: false`; a permission refusal names the
  role; the prd cnf ships with the switch on; a stamp that cannot be written, no
  reset; a refusal, no cooldown. Its red control: without the
  ssh probe, the busy box is reset.
- `csi-spl-orc/src/bash/tests/gcp-vm-reset-cron.tst.sh` covers the cron
  script: the switch is off, the switch is on, a failure, a worktree, the
  manifest row, and `do_spl_alerts_note`. Its red control: without the switch
  check, the action runs while the switch is off.
