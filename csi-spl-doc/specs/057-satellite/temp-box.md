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

## 5. Place and cost

The machine stands in Stockholm, `europe-north2-a` (cnf `gcp_region` and
`gcp_zone` of this step; the other steps keep the shared region). The first
apply, in `europe-north1-a` on 2027-01-02, found no free n4-standard-32.

USD list price without tax, Stockholm, read 2027-01-02. Traffic is extra.

| part | per hour | per 24 hours |
|---|---|---|
| n4-standard-32 (32 vCPU, 128 GB) | 1.524 | 36.58 |
| disks: 230 GB, 10000 IOPS, 400 MB/s | about 0.087 | 2.09 |
| NAT gateway and its address | 0.0064 | 0.15 |
| **running** | **about 1.617** | **38.82** |
| stopped, disks kept | 0.087, up to 0.093 | 2.09, up to 2.24 |

The machine costs the same in `europe-west4` (Netherlands).

Sources: <https://cloud.google.com/products/compute/pricing/general-purpose>,
<https://cloud.google.com/compute/disks-image-pricing>,
<https://cloud.google.com/nat/pricing> (no price per region there).

Why this type: 32 vCPU are 16 real cores. N4 takes Hyperdisk only. Free quota
in vCPU, read 2027-01-02:

| region | N4 | C4 |
|---|---|---|
| `europe-north2` | 72 | 72 |
| `europe-west4` | 200 | 24 |

### 5.1 When a zone is full

`provision` then ends with "does not have enough resources available". Try the
places in this order:

| # | `machine_type` | `gcp_region` | `gcp_zone`, one after the other |
|---|---|---|---|
| 1 | n4-standard-32 | `europe-north2` | `europe-north2-a`, `-b`, `-c` |
| 2 | n4-standard-32 | `europe-west4` | `europe-west4-a`, `-b`, `-c` |
| 3 | c4-standard-32 | `europe-north2` | `europe-north2-a`, `-b`, `-c` |

Both regions offer n4-standard-32 and its disk type in all three zones (read
2027-01-02). That was not read for c4-standard-32. `europe-west4` is not in row
3: its C4 quota is under 32.

For each next place:

1. `TEMP_BOX_CMD=remove` first (section 4). A failed apply leaves the data disk
   and the network, and `provision` refuses a plan that replaces them.
2. Change the two cnf lines `gcp_region` and `gcp_zone` (row 3: `machine_type`
   too), render (`ENV=prd ./run -a do_tpl_gen`) and land it.
3. `plan`, then `provision` (section 1).
