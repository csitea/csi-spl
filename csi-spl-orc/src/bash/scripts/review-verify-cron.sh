#!/usr/bin/env bash
# review-verify-cron.sh - the standing run of do_spl_review_verify (spec 206
# F2, row R05, SPL-7812): on a box that does not hold the dispatch lease, the
# R7 PASS lines whose reviewer or author is on this box are verified here and
# one `review-verified:` note per line goes to the lease holder, from this
# box's role seat 1. Every 5 min from the box user's crontab; installed by
# do_install_box_crons as the row review-verify of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:review-verify`).
# On the lease box the action does nothing (review-go reads that box itself).
# A cron job reads no profile: the PATH is set here. Undo: remove the row
# (do_install_box_crons drops its line).
#
# Exit: 0 ran (or another run held the lock), 1 the action failed, 2 a refusal
# (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${REVIEW_VERIFY_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

lock="${REVIEW_VERIFY_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/review-verify.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another review-verify run holds $lock"; exit 0; }
say "START review-verify"
( cd "$ORC" && DRY_RUN=0 timeout 300 ./run -a do_spl_review_verify ); rc=$?
say "STOP review-verify rc=$rc"
[ "$rc" = 0 ] || exit 1
