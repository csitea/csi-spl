#!/usr/bin/env bash
# auth-replica-publish-cron.sh - run do_spl_auth_replica_publish (the Auth Replicator, SPL-7854, spec 058
# "Auth Replicator") from the desk user's crontab, every 5 minutes. Installed
# by do_install_box_crons as the row of cnf/box-crons/box-crons.manifest that
# names this script. A cron job reads no profile: the PATH is set here.
# AUTH_REPLICA_CRON_DRY_RUN=1 makes the tick a plan only.
# An optional first argument names the kind (AUTH_REPLICA_KIND, SPL-10220); a
# line without one runs the one kind the registry switches on.
#
# Exit: 0 done or nothing to do, 1 the action failed, 2 a refusal.
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"
export PATH
[ -z "${1:-}" ] || export AUTH_REPLICA_KIND="$1"

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

ORC="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../../.." && pwd)"
case "$ORC" in
  *-wt/*) [ "${AUTH_REPLICA_ALLOW_WORKTREE:-0}" = 1 ] || { say "FATAL $ORC is in an agent worktree - install the cron against the shared checkout"; exit 2; } ;;
esac
[ -x "$ORC/run" ] || { say "FATAL $ORC/run not found or not executable"; exit 2; }

( cd "$ORC" && env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${AUTH_REPLICA_CRON_DRY_RUN:-0}" timeout 240 ./run -a do_spl_auth_replica_publish 2>&1 ) |
  grep -E '^(auth-replica-publish|FATAL)' | sed "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
rc="${PIPESTATUS[0]}"
[ "$rc" = 0 ] || exit 1
