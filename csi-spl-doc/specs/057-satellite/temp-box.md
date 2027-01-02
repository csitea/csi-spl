# The temporary second work box (SPL-10415)

Terraform step `063-gcp-vm-temp-box`, action `do_temp_box` (csi-spl-iac), cnf
`steps.063-gcp-vm-temp-box` of `csi-spl-cnf/csi-spl/prd.env.yaml`. A stronger
machine set up like the satellite, for a short time. It has its own terraform
state, names, network, service account and budget. The step reads no state and
no resource of 060, so its plan, apply and removal cannot change the satellite.

`<BOX>` is its box tag (cnf `box_tag`), `<GO>` the message id of the human's go.
Run the commands in `csi-spl-iac` of the checkout that the tf-runner mounts, as
the user whose home it mounts. Each one is a dry run without `DRY_RUN=0`.

## 1. From the go to the first agent

The minutes are estimates. None was measured: this box has never been built.

| # | step | command | minutes |
|---|---|---|---|
| 1 | the ssh key pair, once, on this box | `TEMP_BOX_CMD=keygen ./run -a do_temp_box` | 1 |
| 2 | the plan: creates only, 0 to change, 0 to destroy | `TEMP_BOX_CMD=plan ./run -a do_temp_box` | 2 |
| 3 | the apply, then the playbook in the same run | `TEMP_BOX_CMD=provision DRY_RUN=0 TEMP_BOX_GO=<GO> ./run -a do_temp_box` | 5 + 30 |
| 4 | the box is quiet | `TEMP_BOX_CMD=check ./run -a do_temp_box` | 1 |
| 5 | on `<BOX>`: pin it, seat it, install its server side | [installation guide](../../doc/md/guides/installation-and-configuration-guide.md) 18.3 | 10 |
| 6 | the agent CLI login on `<BOX>` (the owner's sign-in) | the same guide, 7.5 | 5 |
| 7 | the fleet file, then the first lane | the same guide, 18.4 steps 1 and 4 | 5 |

A playbook that failed half way: `TEMP_BOX_CMD=playbook ./run -a do_temp_box`
runs it again. A second `provision` with nothing changed plans no change.

It stays a worker box. Do not run 18.4 step 2 (the role ranking): that is the
one join step that writes on the other boxes.

## 2. What is on it

060's own `box-playbook.yaml` and roles, against this host only. Roles
`10_rotation_cron` and `11_boot_restore` are skipped. No agent, timer or desk
runs after the first start; `check` proves it and exits 3 when it finds one. An
empty tmux session `main` does run (role 08). The system disk is a fresh Debian,
never a copy of the satellite's: a copy would start its agents a second time.

Role `06_secrets` grants, exactly as on the satellite, to BOTH box users (the
owner user and the agent user), each file 0600 in a 0700 directory:

| what | reach |
|---|---|
| the service account key of the dev project | what that account may do in dev |
| the service account key of the prd project | what that account may do in prd |
| the GitHub token of the box that runs the playbook | git and gh as that token, until the box gets its own |

Not granted: the key of the project the machine lives in, a workspace root key,
any AI CLI login. Both box users also have sudo without a password (role 05).
The machine's own cloud identity may only write logs and metrics.

After the removal the machine's copies are gone with its disks. The keys
themselves stay valid; whether to rotate them is the owner's decision.

## 3. The end date

Cnf `end_time` (UTC). Compute Engine stops the machine then, by itself, also
while an agent works: push work before it. The disks stay and still cost.

To move it, earlier or later: change `end_time`, render (`ENV=prd ./run -a
do_tpl_gen`), then

```bash
TEMP_BOX_CMD=extend DRY_RUN=0 TEMP_BOX_GO=<GO> ./run -a do_temp_box
```

It stops the machine, sets the new end and starts it: running agents end. The
machine and its disks stay. It also starts a box that has already stopped.
Terraform alone would replace the machine for a new end time, so `provision`
refuses such a plan. After the end time has passed, `plan` and `provision` fail
with that reason; `remove` still works.

## 4. The way back

Take it out of the fleet first, on `<BOX>`: `./run -a do_spl_box_leave` (orc).

```bash
TEMP_BOX_CMD=remove ./run -a do_temp_box
TEMP_BOX_CMD=remove DRY_RUN=0 TEMP_BOX_GO=<GO> ./run -a do_temp_box
```

The first prints what would go. The second destroys all of step 063 and nothing
else: machine, both disks, NAT with its address, network, service account and
budget. Then it lists machines, disks, addresses, routers, snapshots and images
of this box, and fails when one is left or a list cannot be read. Nothing
removes the box by itself.

## 5. Cost

USD list price without tax, Finland, read 2027-01-02. Traffic is extra.

| part | per hour | per 24 hours |
|---|---|---|
| n4-standard-32 (32 vCPU, 128 GB) | 1.5979 | 38.35 |
| disks: 230 GB, 10000 IOPS, 400 MB/s | 0.1010 | 2.42 |
| NAT gateway and its address | 0.0064 | 0.15 |
| **running** | **1.7053** | **40.93** |
| stopped, disks kept | 0.1010, up to 0.1074 | 2.42, up to 2.58 |

Sources: <https://cloud.google.com/products/compute/pricing/general-purpose>,
<https://cloud.google.com/compute/disks-image-pricing>,
<https://cloud.google.com/nat/pricing> (no price per region there).

Why this type: 32 vCPU are 16 real cores. Of the newer families only N4 has
quota for 32 vCPU in the region (200; C4, C4A, C4D and C3 have 24). N4 takes
Hyperdisk only.
