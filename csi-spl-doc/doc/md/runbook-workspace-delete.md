# Runbook: delete a workspace for good

The action is `do_spl_workspace_delete` in `csi-spl-orc` (spec
[203](../../specs/203-workspace-full-delete/spec.md), row B7). It removes ONE
workspace from every store of one environment and counts every store again. No
archive is made, and there is no undo: what is left afterwards is in section 6.

`<W>` is the workspace slug, `<env>` is `dev` or `prd`. The names of real
workspaces do not belong in this file, an issue or a test.

## 1. Before you start

- The owner's go. On `prd` the live run needs its message id (`OWNER_GO`). On
  `dev` it is optional.
- An issue key for the cnf commit that takes the web address away (`TH_ISSUE`).
  Every live run asks for it.
- The checkout is on the trunk, clean, and the terraform runner of this box is
  up: phases 3 and 6 plan and apply through it.
- `gh` is logged in with the `delete_repo` scope. If it is not, the dry run
  says so and names the command that adds it.
- This box made the workspace's private machine, if it has one: only its map can
  destroy it. Elsewhere the action refuses.
- ssh from this box to every desk box of the fleet. A box that needs another
  ssh name gets `BOX_SSH_<BOX>=<ssh name>`.
- A box that is only the workspace's own (a dedicated one) is not in the
  fleet's list: name it in `WDEL_BOXES`. A member's own computer is never
  cleaned by us.
- No agent works for the workspace or in its repository. The action counts the
  live lanes the hub knows and refuses while there is one. A lane that wrote
  neither the workspace nor the repository in its row is not seen: look at the
  lanes yourself too.

## 2. The dry run

From `csi-spl-orc`:

```bash
ENV=<env> TENANT_ID=<W> ./run -a do_spl_workspace_delete
```

It runs phases 0 and 1, changes nothing and prints:

- the hub's tables that have rows, table and count. `RETAINED` rows stay by
  decision (paid invoices);
- how many accounts go (they are in no other workspace) and how many stay;
- one line for each other store, `INFO inventory <store>=<count>`;
- `WARN a live run is refused: <why>` for everything to settle first;
- `OK DRY_RUN nothing was changed`.

| store | what is counted |
|---|---|
| `050_files`, `050_tmp` | uploaded files, unfinished uploads |
| `051_edits` | texts of its doc edits |
| `052_live`, `052_noncurrent`, `052_bucket` | its docs bucket: files, old versions, the bucket |
| `053_public`, `053_staging`, `053_latest` | public dataset exports that contain it |
| `062_vm` | its private machine |
| `025_dns`, `cnf_host` | records of its web address, its lines in the cnf |
| `021_sites` | sites of its releases |
| `repo` | its GitHub repository (1 or 0) |
| `box_<box>` | things to remove on that box |

`not counted as 0: <stores>` means those could not be read. Exit 1 then: the
inventory is not complete, and a live run is refused. Repair the access and run
it again. Never read a missing count as "nothing there".

Show the owner this output when you ask for the go.

## 3. The live run

```bash
ENV=<env> TENANT_ID=<W> CONFIRM_TENANT_ID=<W> OWNER_GO=<message id> TH_ISSUE=<issue key> DRY_RUN=0 ./run -a do_spl_workspace_delete
```

It repeats the inventory and stops there if anything is refused or unread.
Then:

| phase | does |
|---|---|
| 2 | freezes the workspace, writes down what is needed later, takes it off the boxes |
| 3 | destroys its private machine |
| 4 | erases its files, old versions included |
| 5 | erases its rows in the hub in one transaction, ends its sessions |
| 6 | removes its docs bucket, web address, cnf lines and sites |
| 7 | erases its own GitHub repository |
| 8 | counts every store again |

The commit of phase 6 that takes the address out of the cnf names the commit
that added it (`Undoes: <sha>`), so the push gate's `stale-tree` part lets the
deletion of a young workspace land. `WARN CNF push: no commit found that added`
means it has no such line, and the gate may refuse it.

`DELETE_REPO=0` keeps the repository and its clones, `BOX_CLEANUP=0` leaves the
boxes alone. What you skip stays, and phase 8 does not count skipped boxes.

The repository goes only when no other workspace of `dev` or `prd` lists it.
Both hubs are read; when one cannot be read, or its database shows no
repository rows at all, that is a refusal, not a "no". Use `DELETE_REPO=0` to
go on without it.

## 4. Exit codes

| exit | means | do |
|---|---|---|
| 0 | done; or the dry run is complete | section 5 |
| 1 | refused, a store not readable, or a phase failed | read the last `FATAL` line, fix it, run the same command again |
| 2 | the workspace is protected (`t1`, `csitea`, `system`, the apex, the operator's own) | stop: it is never deleted |
| 3 | something is left; the line names the store or table and its count | section 4.1 |

### 4.1 Resume after a stop

Run **the same command again, from the same box**. `FATAL stopped in phase
<n>` says how far it came; the finished phases find nothing and pass. The box
matters: the hub's rows are gone after phase 5, and what is still needed (keys
of doc edits, the repository's name, the sites) is in
`<SPL_VAR_APP_DIR>/workspace-delete/<env>-<W>.*` there, readable by the owner
of the run only. Do not delete those files by hand before exit 0.

A frozen workspace stays frozen after a stop: its members cannot sign in. If
the deletion is called off after phase 2, tell the owner; phases 3 to 7 cannot
be undone.

## 5. After exit 0

1. If the run printed `the 021 site removal is UNCOMMITTED`, **you, who ran it,
   commit and push that cnf change** with the same issue key. Until then the
   next render from the trunk brings the site back.
2. The last line of `<SPL_VAR_APP_DIR>/workspace-delete/journal.jsonl` has
   `status` `verified_zero`. It holds counts only. Keep the file: whoever
   restores an old backup must delete these workspaces again.
3. Tell the owner: the counts before, `verified_zero`, and section 6.

## 6. What is still there afterwards

Exit 0 means every **counted** store reads 0. Not counted:

- Backups of the database. They age out by themselves.
- The off-site copy of the files. `do_spl_workspace_offsite_scrub` erases it 30
  days after the deletion (`offsite_scrub_due_at` in the hub's journal), section
  6.1. Google can still restore an erased copy for 30 more days (soft delete).
- Names lists of public dataset candidates that do not export the workspace.
  They may hold its name until the candidate is published or the staging
  bucket's lifecycle rule removes it.
- Push channels at Google of a cut calendar connection. The run says how many;
  they end by their own expiry.
- The records of the workspace kept by decision, printed as `RETAINED`.
- Members' own computers.

### 6.1 The off-site copy, 30 days later

```bash
ENV=<env> ./run -a do_spl_workspace_offsite_scrub
```

This counts what is due and changes nothing; `DRY_RUN=0` erases every version
of the files, counts again, and sets `offsite_scrubbed_at` only at 0. It takes
every deletion that is due, so it asks for no workspace. The box needs the
service account keys of the environment and of the backup project.

The daily run is the row `workspace-offsite-scrub` of the box cron manifest. It
runs for **`dev` only**, the owner's go of 2026-12-29 (msg `0ca3eea3`). `prd`
waits for a new go, asked after the first real erase, which is due on `dev` on
or after 2027-01-27. Until then run the command by hand for `prd`.

- **Which environments**: the line `SCRUB_ENVS=(dev)` of
  `csi-spl-orc/src/bash/scripts/workspace-offsite-scrub-cron.sh`. No variable,
  argument or `box.env` key changes it; `prd` is added there by a reviewed
  commit. An empty list or an unknown name runs nothing (exit 2).
- **Which box**: one takes the row once its `box.env` `BOX_CRONS_ROLES` names
  `offsite-scrub` and `do_install_box_crons` ran there. Until a box has it,
  nothing runs daily and `dev` is by hand too. The user whose crontab gets the
  row must be able to read the key of `dev` and of the backup project.

A live run that did not finish posts one note in #alerts with the
`deletion_id`, never the workspace's name:

| the note says | do |
|---|---|
| versions are left | nothing: the bucket keeps a file 30 days, the next run tries again. The same note for days: read the log |
| a workspace with the same id exists now | ask the owner: the old and the new files are in one place. The old ones age out by themselves |
| the id is empty, malformed or protected | look at that journal row; it is never erased by the action |
| the bucket cannot be read | check the backup project's key on that box |

## 7. The drill on dev

Before the first run on `prd`, delete a throwaway workspace on `dev` (spec 203
section 4.1). `<D>` is `e2e-del-<8 hex>`, a new one each time. Making and
deleting it applies terraform on `dev`, so the owner's go comes first. From
`csi-spl-orc` of the main checkout, one after the other:

```bash
(umask 077; ENV=dev TENANT_ID=<D> TH_ISSUE=<issue key> DRY_RUN=0 ./run -a do_spl_tenant_create --json >"$HOME/<D>.json")
```

```bash
ENV=dev TENANT_ID=<D> ROOT_KEY_JSON="$HOME/<D>.json" DRY_RUN=0 ./run -a do_spl_workspace_delete_drill_seed
```

```bash
ENV=dev TENANT_ID=<D> DELETE_REPO=0 ./run -a do_spl_workspace_delete
```

```bash
ENV=dev TENANT_ID=<D> CONFIRM_TENANT_ID=<D> TH_ISSUE=<issue key> DELETE_REPO=0 DRY_RUN=0 ./run -a do_spl_workspace_delete
```

The seeder writes one of everything, all of it made up, counts it with the
deletion's own counters and fails when a store reads 0. It takes no other
workspace name and refuses `ENV=prd`, always. It does not make a private
machine, a hosted site, a public dataset export or a GitHub repository. It
writes only the repository's row, which is why the drill keeps
`DELETE_REPO=0`: a repository that does not exist is a refusal.

The desk is on the box that ran the seeder. If that box is not one of the
fleet's desk boxes, add `WDEL_BOXES=local` to both deletion commands.

Also check: the dry-run counts of another `dev` workspace are the same before
and after, and `t1`, `csitea` and `system` are refused with exit 2. Remove
`$HOME/<D>.json` at the end.

## 8. Tests

`csi-spl-orc/src/bash/tests/spl-workspace-delete.tst.sh` runs the action end to
end with stubs; `spl-workspace-delete-facts-pg.tst.sh` runs its database read
on a real Postgres. The seeder has the same pair:
`spl-workspace-delete-drill-seed.tst.sh` and
`spl-workspace-delete-drill-seed-pg.tst.sh`. So has the off-site scrub:
`spl-workspace-offsite-scrub.tst.sh` and `spl-workspace-offsite-scrub-pg.tst.sh`.
