#!/usr/bin/env bash
# agy-cred-sync-cron.sh - push this box's agy login to each of its login peers
# (spl_login_peers: box.env SPOOL_LOGIN_PEERS, else the cnf's) with do_spl_agent_cred_sync,
# every minute (SPL-7877, owner HUM-10 2026-12-13: "make sure you have the
# script which automatically updates the same auth to the sat box").
# Installed by do_install_box_crons as the row agy-cred-sync of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:agy-cred-sync`). The
# action's guards hold: newer only, temp + mv 600 with a .bak-cred, the
# `agy -p` proof on the peer, a roll back when it fails. A box with no peers
# (only the refresher box names them) does nothing and logs nothing. A cron
# job reads no profile: the PATH is set here. AGY_SYNC_CRON_DRY_RUN=1 makes
# the tick a plan only. Test seam: AGY_SYNC_RUN_CMD, the command run in
# place of `./run -a do_spl_agent_cred_sync` (it sees the CRED_* env).
#
# Exit: 0 done or nothing to do, 1 a sync failed or was refused.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${AGY_SYNC_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"
here="$(sed -n 's/^SPOOL_BOX_TAG=//p' "$BOX_ENV" 2>/dev/null | tail -1 | tr -d "\"' ")"
# shellcheck source=../../../lib/bash/funcs/spl-box-config.func.sh
. "$ORC/lib/bash/funcs/spl-box-config.func.sh" || { say "FATAL no box config reader in $ORC"; exit 2; }
peers="$(unset LOGIN_PEERS; SPOOL_BOX_ENV="$BOX_ENV" spl_login_peers)"
[ -n "$peers" ] || exit 0
[ -n "$here" ] || { say "FATAL no SPOOL_BOX_TAG in $BOX_ENV"; exit 2; }

rc=0
for p in ${peers//,/ }; do
  tag="${p%%=*}"
  # shellcheck disable=SC2086  # AGY_SYNC_RUN_CMD is a command line
  ( cd "$ORC" && env SPOOL_ROOT="$SPOOL_ROOT" CRED_VENDOR=agy CRED_SRC_BOX="$here" CRED_DST_BOX="$tag" \
      DRY_RUN="${AGY_SYNC_CRON_DRY_RUN:-0}" timeout 300 ${AGY_SYNC_RUN_CMD:-./run -a do_spl_agent_cred_sync} 2>&1 ) |
    grep -E '^(cred-sync|FATAL)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
  [ "${PIPESTATUS[0]}" = 0 ] || rc=1
done
exit "$rc"
