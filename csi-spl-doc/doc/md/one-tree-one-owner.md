# Lane tree owners: who writes what

Owner HUM-10, t1 fe1786b9, msgs bf688d6c and c35f964c (2026-12-14): every
file permission error on a box where the agents run as their own OS user is
self-inflicted, and the agent user, which has sudo, sets the right owners. A
refusal for another owner is our bug, never a test to relax. The layout to
copy is the one of the box where it works (owner msg 177fbe1b, "replicate
ALREADY WORKING SETUP"; dispatch holder c-002 msgs a1d3624b, bffcff30).
Issue: SPL-7955.

**The rule:** every file of a lane tree is owned by the box user or the
agent user (owner msgs c205d4cb, 714b125e: both own files), its group is the
box user's group, it is group-writable, and every dir is setgid. Anything
else is the defect.

## 1. The layout

| tree | owner:group, mode | who writes it |
|---|---|---|
| a lane's worktree `<repo>-wt/<id>` and its gitdir `.git/worktrees/<id>` | owner the box user or the agent user, group the box user's; group-writable; every dir setgid | the spawner as the box user (`git worktree add`), the lane's git lines as the box user (`sudo -u`), the lane's CLI as the agent user, through the group: the agent user is a member of the box user's group |
| the main checkout and its common `.git` | the box user and its group, group-writable, setgid | fetch and fast-forward; every git writer |
| the spool root and its mailboxes | group `spool-agents`, group-writable | the box user (spawn files) and the agent user (messages) |

Check a box: `id <agent user>` lists the box user's group, and
`cd csi-spl-utl && ./run -a do_box_lane_tree_owner` prints `OK` for each lane.

Git refuses a tree whose owner is not the caller ("dubious ownership")
unless the caller's own config names it in `safe.directory`; the agent user's
config carries it, as on the working box. A test that runs git with a
throwaway `HOME` has no such config: that case is SPL-7925's.
Such a test trusts its own repo through the environment, never through
the caller's config: `GIT_CONFIG_COUNT`, `GIT_CONFIG_KEY_<n>=safe.directory`,
`GIT_CONFIG_VALUE_<n>=<the repo>`, appended after any the caller set
(`csi-spl-orc/src/bash/tests/public-dataset-export.tst.sh`, SPL-8459).

## 2. What was off, measured on the split box (2026-12-14)

- A tree the spawner makes is on the layout: measured on the newest lanes.
- The lane's CLI writes as the agent user with the box user's group (setgid)
  and group-writable: on the layout, not a defect.
- Off the layout: trees made by hand as the agent user (`git worktree add`
  run as it): owner and group the agent user's, dirs without setgid; the box
  user's git refuses such a tree unless its config names it (inferred from
  its `safe.directory` list, not run before the repair); and files not
  group-writable.

## 3. The repair

`cd csi-spl-utl && ./run -a do_box_lane_tree_owner` (dry run; `DRY_RUN=0`
repairs), run by the agent user with its sudo. For each linked worktree of
the repo and its gitdir: `chmod g+rwX`, `g+s` on every dir; a file of
either owner with the right group keeps its owner, a file off the layout
becomes the main checkout's owner:group (`LANE_OWNER_ALSO` names the second
owner, default the caller). Only a tree whose `.git` file and gitdir name
each other; never
the main checkout, the common `.git` or a symlink. A file with more than one
hard link (`node_modules` linked into the shared package store) is kept: its
owner is the store's, and a chown would reach outside the lane tree.
`LANE_OWNER_SKIP=<id>,...` leaves named trees alone. No cron runs it. Test:
`csi-spl-utl/src/bash/tests/lane-tree-owner.tst.sh`.

Never the fix: `chmod 777`, a test that accepts another owner, or a cron
that chowns after the fact.
