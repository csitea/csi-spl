#!/usr/bin/env bash
# grok-cred-sync-cron.sh - push this box's grok login to each of its login peers
# (spl_login_peers: box.env SPOOL_LOGIN_PEERS, else the cnf's) with do_spl_agent_cred_sync,
# every minute (SPL-8611).
# Installed by do_install_box_crons as the row grok-cred-sync of
# cnf/box-crons/box-crons.manifest (`# csi-spl:box-cron:grok-cred-sync`). The
# action's guards hold: newer only, temp + mv 600 with a .bak-cred, the
# `grok -p` proof on the peer, a roll back when it fails. A box with no peers
# does nothing and logs nothing. A cron job reads no profile: the PATH is set
# here. GROK_SYNC_CRON_DRY_RUN=1 makes the tick a plan only. Test seams:
# GROK_SYNC_RUN_CMD replaces `./run -a do_spl_agent_cred_sync` (it sees the
# CRED_* env); GROK_SYNC_TIMEOUT_CMD replaces `timeout`. Tests stub the
# action, so the grok program is never started.
#
# Exit: 0 done or nothing to do, 1 a sync failed or was refused, 2 a setup
# refusal (worktree, missing run, missing box tag).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${GROK_SYNC_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"
BOX_ENV="${SPOOL_BOX_ENV:-$SPOOL_ROOT/box.env}"
# fail-open: a missing box.env is no peers (exit 0 below) or no tag (FATAL below)
here="$(sed -n 's/^SPOOL_BOX_TAG=//p' "$BOX_ENV" 2>/dev/null | tail -1 | tr -d "\"' ")"
# shellcheck source=../../../lib/bash/funcs/spl-box-config.func.sh
. "$ORC/lib/bash/funcs/spl-box-config.func.sh" || { say "FATAL no box config reader in $ORC"; exit 2; }
peers="$(unset LOGIN_PEERS; SPOOL_BOX_ENV="$BOX_ENV" spl_login_peers)"
[ -n "$peers" ] || exit 0
[ -n "$here" ] || { say "FATAL no SPOOL_BOX_TAG in $BOX_ENV"; exit 2; }

rc=0
tout="${GROK_SYNC_TIMEOUT_CMD:-timeout}"
for p in ${peers//,/ }; do
  tag="${p%%=*}"
  # shellcheck disable=SC2086  # GROK_SYNC_RUN_CMD is a command line
  ( cd "$ORC" && env SPOOL_ROOT="$SPOOL_ROOT" CRED_VENDOR=grok CRED_SRC_BOX="$here" CRED_DST_BOX="$tag" \
      DRY_RUN="${GROK_SYNC_CRON_DRY_RUN:-0}" "$tout" 300 ${GROK_SYNC_RUN_CMD:-./run -a do_spl_agent_cred_sync} 2>&1 ) |
    grep -E '^(cred-sync|FATAL)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
  [ "${PIPESTATUS[0]}" = 0 ] || rc=1
done
exit "$rc"
