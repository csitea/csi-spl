#!/usr/bin/env bash
# spool-topic-paused-check.sh — lane-side topic pause probe (spec 179, SPL-7068).
# Reads `spool lane --paused --topic <topic>` through spl_topic_paused.
#
# Modes:
#   spool-topic-paused-check.sh --query <topic>
#     Prints "<paused_by> <paused_at>" and exits 0 when paused, 1 when live,
#     2 when the hub did not answer (used by kill-your-self-report.sh --gate).
#   spool-topic-paused-check.sh <agent_id> <topic>
#     Detached helper kicked by spool-agent-hook.sh: writes
#     <spool root>/<agent_id>/lifetime/topic-paused.state atomically:
#       <epoch>\t<topic>\tpaused\t<by>\t<at>   (when paused)
#       <epoch>\t<topic>\tlive\t-\t-          (when live)
#     Leaves any existing state file untouched when the hub did not answer.
#
# Env: SPOOL_ROOT (default /var/spool-hub), TOPIC_PAUSED_CMD (tests),
#      SPOOL_TEST (refuses live root), PAUSED_CHECK_TIMEOUT (default 15 s).
set -uo pipefail
_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve

_query_topic() {
  local topic="$1" orc app out rc=0
  orc="$(cd "$_here/../../../../.." && pwd)"
  app="$(dirname "$orc")"
  out="$(
    export PROJ_PATH="$orc" APP_PATH="$app" SPOOL_ROOT="$SPOOL_ROOT"
    do_log() { :; }
    do_require_bin() { :; }
    # shellcheck disable=SC1091
    source "$orc/lib/bash/funcs/spl-run-paths.func.sh"
    # shellcheck disable=SC1091
    source "$orc/lib/bash/funcs/spl-cloud-cnf.func.sh"
    # shellcheck disable=SC1091
    source "$orc/lib/bash/funcs/spl-desk-box.func.sh"
    # shellcheck disable=SC1091
    source "$orc/src/bash/run/spl-lane-map.func.sh"
    # shellcheck disable=SC1091
    source "$orc/src/bash/run/spl-topic-pause.func.sh"
    spl_topic_paused "$topic"
  )" || rc=$?
  printf '%s' "$out"
  return "$rc"
}

if [[ "${1:-}" == "--query" ]]; then
  [[ -n "${2:-}" ]] || exit 2
  out="$(_query_topic "$2")"; rc=$?
  [[ -n "$out" ]] && printf '%s\n' "$out"
  exit "$rc"
fi

aid="${1:-}" topic="${2:-}"
[[ -n "$aid" && -n "$topic" ]] || exit 2
lt="$SPOOL_ROOT/$aid/lifetime"
[[ -d "$lt" ]] || exit 0
out="$(_query_topic "$topic")"; rc=$?
now="$(date +%s)"
tmp="$(mktemp "$lt/.topic-paused.XXXXXX" 2>/dev/null)" || exit 0
case "$rc" in
  0) printf '%s\t%s\tpaused\t%s\t%s\n' "$now" "$topic" "${out%% *}" "${out#* }" >"$tmp" ;;
  1) printf '%s\t%s\tlive\t-\t-\n' "$now" "$topic" >"$tmp" ;;
  *) rm -f "$tmp"; exit 0 ;;
esac
chmod 0664 "$tmp" 2>/dev/null || true
mv -f "$tmp" "$lt/topic-paused.state" 2>/dev/null || rm -f "$tmp"
exit 0
