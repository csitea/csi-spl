#!/usr/bin/env bash
# desk-fleet-seat-cron.sh - the fleet seat alone, for a box whose desk
# connections a service holds and that runs no desk reconcile (spec 158 10.7,
# SPL-5030). It runs ONLY do_spl_desk_fleet_seat, with DESK_SIDECAR=service: a
# new workspace's desk is made, enrolled, pinned and its role seats announced;
# the service (csi-spl-iac/cnf/box-os/hub-ws.sh) connects it. The row
# desk-fleet-seat of cnf/box-crons/box-crons.manifest, role fleet-seat: never on
# a box whose desk-reconcile cron runs DESK_FLEET_SEAT=1. ENV and TENANT_ID are
# the box config's SPOOL_FLEET_ENV and SPOOL_FLEET_TENANT.
#
# Exit: 0 ran (or another run held the lock), 1 the action failed (e.g. the hub
# does not answer), 2 a refusal (worktree, no ./run, no fleet env or tenant).
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${DESK_FLEET_SEAT_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }
# shellcheck source=../../../lib/bash/funcs/spl-cloud-cnf.func.sh
. "$ORC/lib/bash/funcs/spl-cloud-cnf.func.sh" || exit 2
env_name="$(spl_box_key SPOOL_FLEET_ENV)" tenant="$(spl_box_key SPOOL_FLEET_TENANT)"
[ -n "$env_name" ] && [ -n "$tenant" ] || { say "FATAL the box config names no SPOOL_FLEET_ENV or no SPOOL_FLEET_TENANT"; exit 2; }

lock="${DESK_FLEET_SEAT_LOCK:-${XDG_STATE_HOME:-$HOME/.local/state}/csi-spl/desk-fleet-seat.lock}"
mkdir -p "$(dirname "$lock")" && exec 9>"$lock" || { say "FATAL cannot open $lock"; exit 2; }
flock -n 9 || { say "OK another desk-fleet-seat run holds $lock"; exit 0; }
( cd "$ORC" && ENV="$env_name" TENANT_ID="$tenant" DESK_SIDECAR=service DRY_RUN=0 timeout 900 ./run -a do_spl_desk_fleet_seat 9>&- ); rc=$?
say "STOP desk-fleet-seat rc=$rc"
[ "$rc" = 0 ] || exit 1
