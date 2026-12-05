# Box OS baseline

Every non-default OS setting of a fleet box, one file per setting area,
installed by `do_box_os_apply` (dry run by default) and checked by
`do_box_os_drift`. Format, files and the bare-box sequence:
[box-os-baseline.md](../../../csi-spl-doc/doc/md/box-os-baseline.md).
This README is not a baseline file.

Most files are installed whole. Two edit a shared file instead (H4):
`group-spool-agents.tsv` adds members to `spool-agents` in `/etc/group`, and
`fstab-proc-hidepid.conf` sets the `/proc` line of `/etc/fstab` and remounts
it `hidepid=invisible`; the apply runs the group file first.
