#!/usr/bin/env bash
# lane-self-check-cron.sh - the standing run of do_spl_lane_self_check (spec
# 179 lane-self-check.md, SPL-7331; owner HUM-10: "an agent which is running
# should check whether or not it does have a lane within every 2 minutes ...
# Whenever it doesn't have a lane, it should just wrap up and commit and try
# to stay still. Then, within the next 5 minutes, the orchestrator should
# simply Ctrl+Z it."). Every 2 min from the box user's crontab; installed by
# do_install_box_crons as the row lane-self-check of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:lane-self-check`), on
# every box. Each agent with a window here whose hub lane row is done gets one
# WRAP-UP note, and is frozen 5 min later: the freeze is ON in this cron run
# since the owner's go (t1 8ed88c16, msg d76783b9, SPL-7339). Kill switch:
# LANE_SELF_CHECK_FREEZE=0 in the crontab's environment turns the freeze back
# into a WOULD line. The action run by hand keeps its own default (off).
# LANE_SELF_CHECK_DRY_RUN=1 makes the whole run a plan. A cron job reads no
# profile: the PATH is set here.
#
# Exit: 0 ran (or another run held the lock), 1 the action failed, 2 a refusal
# (worktree, no ./run).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${LANE_SELF_CHECK_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

lock="${LANE_SELF_CHECK_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/lane-self-check.lock}"
mkdir -p "$(dirname "$lock")"
exec 9>"$lock"
flock -n 9 || { say "OK another lane-self-check run holds $lock"; exit 0; }
say "START lane-self-check"
( cd "$ORC" && SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${LANE_SELF_CHECK_DRY_RUN:-0}" \
  LANE_SELF_CHECK_FREEZE="${LANE_SELF_CHECK_FREEZE:-1}" timeout 100 ./run -a do_spl_lane_self_check 9>&- ); rc=$?
say "STOP lane-self-check rc=$rc"
[ "$rc" = 0 ] || exit 1
