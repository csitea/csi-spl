# One tree, one owner: who writes what

Owner HUM-10, t1 fe1786b9, msgs bf688d6c and c35f964c (2026-12-14): every
file permission error on a box where the agents run as their own OS user is
self-inflicted, and the agent user, which has sudo, sets the right owners.
A refusal for another owner ("dubious ownership") is our bug, never a test to
relax. Issue: SPL-7955.

## 1. The rule

A tree that one party writes has one OS owner, and every writer of it runs as
that owner. Two users writing the same tree is the bug, not the git check
that notices it.

| tree | its one owner | who writes it |
|---|---|---|
| a lane's worktree `<repo>-wt/<id>`, its `.git` file and its gitdir `.git/worktrees/<id>` | the agent user (`SPOOL_AGENT_USER`) | the lane's CLI (edits, tests, git), and the spawner, which runs its git writes into the tree as the agent user (`_sp_tree_git`) |
| the main checkout's work tree | the box user (`SPOOL_BOX_USER`) | fetch and fast-forward only |
| the main checkout's common `.git` (objects, refs, logs) | shared: group-writable, setgid group | every git writer; git checks the owner only of a work tree, its `.git` file and its gitdir, never of the common dir |
| the spool root and its mailboxes | shared: group `spool-agents`, group-writable | the box user (spawn files) and the agent user (messages); not a git tree |

On a box where the two users are the same, every row is one user and nothing
hops.

## 2. The writers, measured on the first split box (2026-12-14)

`find <dir> -printf '%u\n' | sort | uniq -c` over each tree:

- 50 of 60 lane trees held two owners (box user and agent user); the main
  work tree held one.
- The spawner (`spawn-core.inc.sh`, `_spawn_worktree`) ran `git worktree add`
  as the box user, so each lane tree was born the box user's; the lane's CLI
  then wrote as the agent user into it.
- The seed told the lane to run its git and `./run` lines as the box user
  (`sudo -u <box user>`), which wrote the box user back into a tree the agent
  user had made.

## 3. What holds it

- `_sp_tree_git` in
  `csi-spl-orc/src/bash/features/spawn-agents/scripts/spawn-core.inc.sh`:
  the lane tree's `worktree add` and the reuse `switch` run as
  `sudo -n -H -u <agent user>`, with the `-C` dir as that one command's
  `safe.directory` on the command line (never a wildcard, never in a config
  file). A refused hop fails the spawn; no box-user tree is left for another
  user's agent.
- Test: `csi-spl-orc/src/bash/features/spawn-agents/tests/test-spawn-tree-owner.sh`.

- The one-time repair of trees made before that:
  `cd csi-spl-utl && ./run -a do_box_lane_tree_owner` (dry run; `DRY_RUN=0`
  chowns), run by the agent user with its sudo. It gives each lane tree and
  its gitdir the caller as owner; only a linked worktree whose `.git` file
  and gitdir name each other, never the main checkout, the common `.git` or a
  symlink. `LANE_OWNER_SKIP=<id>,...` leaves named trees alone. No cron runs
  it. Test: `csi-spl-utl/src/bash/tests/lane-tree-owner.tst.sh`.

Never the fix: `chmod 777`, `safe.directory = *` in a real config, a test
that accepts another owner, or a cron that chowns after the fact.
