# One tree, one owner: who writes what

Owner HUM-10, t1 fe1786b9, msgs bf688d6c and c35f964c (2026-12-14): every
file permission error on a box where the agents run as their own OS user is
self-inflicted, and the agent user, which has sudo, sets the right owners. A
refusal for another owner is our bug, never a test to relax. The layout to
copy is the one of the box where it works (owner msg 177fbe1b, "replicate
ALREADY WORKING SETUP"; dispatch holder c-002 msg a1d3624b). Issue: SPL-7955.

## 1. The layout

| tree | owner:group, mode | who writes it |
|---|---|---|
| a lane's worktree `<repo>-wt/<id>` and its gitdir `.git/worktrees/<id>` | the box user and its group (the main checkout's owner:group); group-writable; every dir setgid | the spawner as the box user (`git worktree add`), then the lane, through the group: the agent user is a member of the box user's group |
| the main checkout and its common `.git` | the box user and its group, group-writable, setgid | fetch and fast-forward; every git writer |
| the spool root and its mailboxes | group `spool-agents`, group-writable | the box user (spawn files) and the agent user (messages) |

Check a box: `id <agent user>` lists the box user's group, and
`cd csi-spl-utl && ./run -a do_box_lane_tree_owner` prints `OK` for each lane.

## 2. What drifts, measured on the split box (2026-12-14)

- A tree the spawner makes is on the layout (box user, its group, g+w,
  setgid): measured on the newest lanes.
- The lane's CLI runs as the agent user, so the files it writes after the
  spawn are the agent user's, group the box user's (setgid), group-writable.
  This is the one writer left off the layout; the repair below moves them
  back.
- A tree made by hand as the agent user (`git worktree add` run as it) is
  off the layout from the start: owner and group the agent user's, dirs
  without setgid.

## 3. The repair

`cd csi-spl-utl && ./run -a do_box_lane_tree_owner` (dry run; `DRY_RUN=0`
repairs), run by the agent user with its sudo. For each linked worktree of
the repo and its gitdir: `chown -h <owner>:<group>`, `chmod g+rwX`, `g+s` on
every dir. Only a tree whose `.git` file and gitdir name each other; never
the main checkout, the common `.git` or a symlink. A file with more than one
hard link (`node_modules` linked into the shared package store) is kept: its
owner is the store's, and a chown would reach outside the lane tree.
`LANE_OWNER_SKIP=<id>,...` leaves named trees alone. No cron runs it. Test:
`csi-spl-utl/src/bash/tests/lane-tree-owner.tst.sh`.

Never the fix: `chmod 777`, `safe.directory = *` in a real config, a test
that accepts another owner, or a cron that chowns after the fact.
