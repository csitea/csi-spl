#!/usr/bin/env bash
# test-restore-lane-tree.sh — SPL-8366: a restore into the live spool root is
# refused when the restore scripts run from a lane worktree (<repo>-wt/<id>);
# c-001 was restored from c-002's worktree and its seat kept SPOOL_NOTIFY_CMD
# pointing there. Rendered with RESTORE_PRINT=1 so nothing is launched.
# RESTORE_TREE_DIR stands in for the scripts' tree, SPOOL_LIVE_ROOT for the
# live root (a test never aims at the real one).
#
#   1. a lane tree + the live root -> refused, rc 1, one ERROR naming the tree
#   2. a lane tree + a sandbox spool root (a test, a drill) -> not refused
#   3. the box checkout + the live root -> not refused by this guard
#   4. RESTORE_ALLOW_LANE_TREE=1 -> not refused
#   5. every restore adapter takes the guard (it sits in restore-core)
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
unset TMUX TMUX_PANE
export RESTORE_PRINT=1 CLAUDE_BIN=claude
LIVE="$T_TMP/live"; mkdir -p "$LIVE" "$T_TMP/plain"
LANE="$T_TMP/repo-wt/c-002/csi-spl-orc/src/bash/features/spawn-agents/scripts"
MAIN="$T_TMP/repo/csi-spl-orc/src/bash/features/spawn-agents/scripts"
r() { env SPOOL_LIVE_ROOT="$LIVE" "$@" bash "$T_SCRIPTS/restore-claude.sh" c-001 "$T_TMP/plain" sid-1 2>&1; }

out="$(r SPOOL_ROOT="$LIVE" RESTORE_TREE_DIR="$LANE")"; rc=$?
eq "1. a lane tree restoring into the live root: rc 1" 1 "$rc"
has "1. ...one ERROR naming the lane tree" "ERROR: restore refused: $LANE is in a lane worktree; restore a seat of the live spool root from the box checkout's restore-claude.sh (SPL-8366)" "$out"
hasnt "1. ...and no command planned" "spool-harness.sh" "$out"

out="$(r RESTORE_TREE_DIR="$LANE")"; rc=$?
eq "2. a lane tree with a sandbox spool root: rc 0" 0 "$rc"
hasnt "2. ...not refused" "restore refused" "$out"
has "2. ...the restore is planned" "spool-harness.sh' --as 'c-001'" "$out"

out="$(r SPOOL_ROOT="$LIVE" RESTORE_TREE_DIR="$MAIN")"
hasnt "3. the box checkout restoring into the live root: not refused by this guard" "restore refused" "$out"

out="$(r SPOOL_ROOT="$LIVE" RESTORE_TREE_DIR="$LANE" RESTORE_ALLOW_LANE_TREE=1)"
hasnt "4. RESTORE_ALLOW_LANE_TREE=1 lets it through" "restore refused" "$out"

for a in "$T_SCRIPTS"/restore-*.sh; do
  case "$a" in *restore-core.inc.sh) continue ;; esac
  out="$(env SPOOL_LIVE_ROOT="$LIVE" SPOOL_ROOT="$LIVE" RESTORE_TREE_DIR="$LANE" bash "$a" c-001 "$T_TMP/plain" sid-1 2>&1)"
  has "5. $(basename "$a") takes the guard" "restore refused" "$out"
done

t_done
