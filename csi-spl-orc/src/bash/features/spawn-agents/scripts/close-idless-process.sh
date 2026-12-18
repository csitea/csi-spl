#!/usr/bin/env bash
# close-idless-process.sh — end a process that runs in no tmux window and
# carries no agent id, by pid AND start time, on an approval (SPL-8449).
# The guard and the log: lib/idless-process.inc.sh. An agent WITH an id is
# closed by tmux-close-window.sh --agent <ID> --retire (SPL-8341) instead.
#
# Usage:
#   close-idless-process.sh --pid PID --start TICKS --approval MSG_ID           # dry run
#   close-idless-process.sh --pid PID --start TICKS --approval MSG_ID --apply   # ends it
# TICKS: /proc/<pid>/stat field 22, as printed by agent-id-reap.sh or
#   awk '{ sub(/.*\) /, ""); print $20 }' /proc/<pid>/stat
#
# Exit: 0 ended (or dry run), 1 still runs, 2 usage, 3 refused.
set -uo pipefail
_cip_lib="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../lib" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_cip_lib/spool-env.inc.sh" || { echo "close-idless-process: cannot load spool-env.inc.sh" >&2; exit 2; }
SPOOL_ENV_NO_BINS=1 spool_env_resolve
# shellcheck source=../lib/idless-process.inc.sh
. "$_cip_lib/idless-process.inc.sh" || { echo "close-idless-process: cannot load idless-process.inc.sh" >&2; exit 2; }

usage() { sed -n '7,14p' "$(readlink -f "${BASH_SOURCE[0]}")" | sed 's/^# \{0,1\}//'; }

PID="" START="" REF="" DRY=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --pid) PID="${2:-}"; shift 2 || shift ;;
    --start) START="${2:-}"; shift 2 || shift ;;
    --approval) REF="${2:-}"; shift 2 || shift ;;
    --apply) DRY=0; shift ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "close-idless-process: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# tmux as the server's owner; the caller's own server too.
# shellcheck disable=SC2034 # ILP_TM: idless-process.inc.sh reads it
ILP_TM=(tmux -u)
# shellcheck disable=SC2034
[[ "$(id -un)" == "$SPOOL_BOX_USER" ]] || ILP_TM=(sudo -n -u "$SPOOL_BOX_USER" tmux -u)
ILP_SOCK="${TMUX:-}"; ILP_SOCK="${ILP_SOCK%%,*}"
ilp_close "$PID" "$START" "$REF" "$DRY"
