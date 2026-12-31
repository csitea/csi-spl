#!/usr/bin/env bash
# auth-replicator-cron.sh - run do_spl_auth_replicator (the Auth Replicator, SPL-7854, spec 058
# "Auth Replicator") from the desk user's crontab, every 5 minutes. Installed
# by do_install_box_crons as the row of cnf/box-crons/box-crons.manifest that
# names this script. A cron job reads no profile: the PATH is set here.
# AUTH_REPLICA_CRON_DRY_RUN=1 makes the tick a plan only.
# An optional first argument names the kind (AUTH_REPLICA_KIND, SPL-10220); a
# line without one runs the one kind the registry switches on.
#
# The log keeps the lines that say what the tick did and why it stopped
# (SPL-8513): the replicator's own (auth-replicator: ...), the sync's
# (cred-sync[...]: REFUSED|FAILED|INFO ..., which carry the reason of a
# refusal) and FATAL. The framework's START/STOP/ERROR lines are dropped.
# Every kept line is masked first: an e-mail address, a Claude token
# (sk-ant-...) and any 32+ character run of key material read <redacted>.
#
# Then do_spl_auth_replica_github (SPL-9953), the owner's GitHub token file on
# the owner's own machines, under its own 45 s (240 + 45 stays inside the 5 min
# tick). Its lines go to the same log; its exit code is never this script's.
#
# A run the login check starts (AUTH_REPLICA_DEAD_SHA set, SPL-10026) is the
# Claude login's tick alone; so is a line that names a kind.
#
# Exit: the Claude action's own code: 0 done or nothing to do, 1 it failed,
# 2 a refusal, 124 the 240 s timeout; 2 also when this script refuses.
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

# tick <seconds> <action>: one action, its kept lines masked and dated; the action's code.
tick() {
  ( cd "$ORC" && env SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" DRY_RUN="${AUTH_REPLICA_CRON_DRY_RUN:-0}" timeout "$1" ./run -a "$2" 2>&1 ) |
    grep -E '^(auth-replicator: |auth-replica-github: |cred-sync\[[^]]*\]: |FATAL )' |
    sed -E -e 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/<redacted>/g' \
      -e 's/sk-ant-[[:alnum:]_-]+/<redacted>/g' -e 's/[[:alnum:]_+=]{32,}/<redacted>/g' \
      -e "s/^/$(date -u +%Y-%m-%dT%H:%M:%SZ) /"
  return "${PIPESTATUS[0]}"
}
tick 240 do_spl_auth_replicator; rc=$?
[ -n "${AUTH_REPLICA_DEAD_SHA:-}${1:-}" ] || tick 45 do_spl_auth_replica_github || true
exit "$rc"
