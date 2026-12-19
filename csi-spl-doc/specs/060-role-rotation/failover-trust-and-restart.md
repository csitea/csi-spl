# 060 add-on: the failover start is trusted, and a failed failover keeps a session (SPL-8486)

Status: **built** (issue SPL-8486, epic SPL-2398, topic b777af75).
This is an add-on to [spec 060](spec.md) and to the vendor failover of
[SPEC-spool-fleet-roles.md](../../doc/md/SPEC-spool-fleet-roles.md) (the
`do_spl_role_failover` row, SPL-2544). It adds FR-013b.

## 1. What happened

On one box, 2026-12-18 04:50..05:02Z (`<spool root>/dispatch/role-failover.log`,
n=1): `do_spl_role_failover` ended the agy session of seat a-003 (SPL-4015: the
old session ends before the new start), then started claude2 (claude with
`CLAUDE_CONFIG_DIR=<agent home>/.claude-2`, SPL-2943) in the seat as c-003.
Pane `%10923` sat on Claude's folder-trust prompt for the c-003 worktree, the
start failed, and the seat had no session; later ticks only backed off.

## 2. FR-013b

**FR-013b** A start under a Claude config folder is trusted in that folder,
and a vendor failover never leaves its seat with no session. Two causes, two
fixes:

1. **The trust went to the wrong store.** A claude under a config folder reads
   `<folder>/.claude.json`: claude 2.1.346, run with `CLAUDE_CONFIG_DIR` set to
   an empty folder, wrote its `.claude.json` there (measured on one box, n=1).
   `trust-workdir.sh` wrote only `<home>/.claude.json`, so a plain spawn was
   trusted and a claude2 start was not.
   - `trust-workdir.sh` takes the folder in `TRUST_CLAUDE_CONFIG_DIR` (empty =
     `<home>/.claude.json`, as before) and writes and verifies the claude
     entry there. The hop to the agent user (a login shell, which drops the
     caller's env) carries it in the command.
   - spawn-core resolves `SPAWN_CLAUDE_CONFIG_DIR` (`_spawn_claude_cfg`: the
     caller's own, a rotation's or failover's claude2, else the box's backup
     login mode, SPL-5695) BEFORE its trust step and passes it. So the
     rotation, the failover and a plain spawn trust the folder they start
     under. The dry run shows it:
     `PLAN trust TRUST_CLAUDE_CONFIG_DIR=<folder> trust-workdir.sh --settle <dir> <user> claude`.
   - Test: `csi-spl-orc/src/bash/features/spawn-agents/tests/test-trust-claude-config-dir.sh`
     (red on the tree before SPL-8486: 6 of 13 checks fail).
2. **A failed switch left the seat empty.** The old session ends before the
   new start (SPL-4015, one seat, one session, unchanged). When no vendor
   then takes the seat, `spl_role_failover_restart` starts the vendor the seat
   ran before (its CLAUDE_CONFIG_DIR again for a claude2 seat) under the
   seat's own id: `SPAWN_REUSE_ID=1`, in the old window's tmux session, with
   the seat's own `lifetime/prompt.txt` plus a restart note as its first
   prompt. The prompt file is put back after the start and `lease.conf` is
   not touched. Logged `SWITCH WAIT no vendor took seat <id> ...`, then
   `SWITCH OK <id> (<vendor>, pid <pid>, pane <pane>) restarted in the seat`.
   A restart that fails too is `SWITCH FAIL the restart of <vendor> <id>
   failed (...): the <role> seat has NO session`, and the role's alert.
   No restart when a later vendor took the seat, and none when nothing was
   ended (an old pid that survived SIGKILL, a refused switch).
   - Test: `csi-spl-orc/src/bash/tests/role-failover.tst.sh` case 17 (red on
     the tree before SPL-8486: its 4 checks fail).
