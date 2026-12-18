#!/usr/bin/env bash
# claude-account-moves-cron.sh - run do_spl_claude_account_moves (SPL-8389,
# spec 058 "Claude account moves") from the box user's crontab, every 5
# minutes, 2 minutes after the auth replicator's tick. Installed by
# do_install_box_crons as the row of cnf/box-crons/box-crons.manifest that
# names this script. A cron job reads no profile: the PATH is set here.
# The action writes only when cnf env.box.claude_account_moves.apply is true
# (DRY_RUN=cnf); CLAUDE_MOVES_CRON_DRY_RUN=1 makes the tick a plan anyway.
# A tick that fails names the action's exit in the log (124: the
# CLAUDE_MOVES_CRON_TIMEOUT, default 120 s, ran out), so a tick cut short
# is not read as a clean plan (SPL-8473). Test:
# src/bash/tests/claude-account-moves-cron.tst.sh.
#
# Exit: 0 done or nothing to do, 1 the action failed, 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${CLAUDE_MOVES_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

( cd "$ORC" && env DRY_RUN="${CLAUDE_MOVES_CRON_DRY_RUN:-cnf}" timeout "${CLAUDE_MOVES_CRON_TIMEOUT:-120}" ./run -a do_spl_claude_account_moves 2>&1 ) |
  grep -E '^(claude-account-moves|FATAL)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
rc="${PIPESTATUS[0]}"
[ "$rc" = 0 ] && exit 0
why=""; [ "$rc" = 124 ] && why=" (timed out after ${CLAUDE_MOVES_CRON_TIMEOUT:-120} s)"
say "claude-account-moves: FATAL do_spl_claude_account_moves exit $rc$why"
exit 1
