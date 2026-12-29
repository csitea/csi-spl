#!/usr/bin/env bash
# lane-map.sh — the fleet-wide lane map from anywhere: who owns what on EVERY
# machine of the fleet (CLE-77920, specs/058 G4 / N2). A thin front for the
# orc actions do_spl_lane_map / do_spl_lane_put, so the spawn path, the seed
# prompt and exit-clean name one command instead of `git worktree list`,
# which sees this machine's lanes only.
#
# Usage:
#   lane-map.sh [list] [--check <path,...>] [--agent <ID>] [--json] [--done|--all]
#       print every live lane, however old (<ID>@<box>, state, age, repo,
#       branch, topic, files, scope, src); --done: the done ones too; --all:
#       every row, gone ones and leftover worktrees too. NOT the list of all
#       running agents: that is `./run -a do_spl_live_agents` (SPL-9519);
#       --check prints ONLY `free` (exit 0), or `<path> owned by <ID>@<box>
#       <branch>` per overlap (exit 3; an empty row's worktree edits count),
#       or `unknown: <ID>@<box> <branch> has no files recorded; ask it or read
#       its brief` per live lane, no files, no clean worktree (exit 4, NOT free);
#       the hub silent 3 tries: `LOCAL-ONLY: ...` first, exit 5 for free;
#       no answer in LANE_CHECK_TIMEOUT s (default 60): `LOCAL-ONLY: ...`, exit 5
#       (--agent: the caller, never its own)
#   lane-map.sh put --agent <ID> [--repo R] [--branch B] [--scope S] [--files P,...] [--topic T] [--issue K] [--origin-issue K]
#       write that agent's row, state live (the spawn path); K is its issue key, e.g. SPL-12
#   lane-map.sh done --agent <ID>
#       set it done, keeping its other fields (exit-clean); a role seat
#       (c-001..c-003, or an id in the dispatch lease.conf) is a no-op: the
#       rotation successor carries the same id, so its lane never ends. An id
#       its seat has left (a vendor failover, or its end) that runs no more is
#       set done (SPL-9721)
#   lane-map.sh archived --topics <id,...>
#       the hub's archive state of each discussion, one `<id> TAB <rc> TAB <at>`
#       line per id, the placer's read (spl_spawn_topic_archived): rc 0
#       archived at <at>, 1 live, 2 no readable answer, 3 a too-old binary
#       or hub (SPL-8774: the spawn's lane-row topic fallback)
#
# The action runs as the desk user, spool_desk_user (SPOOL_DESK_USER, else
# $SPOOL_BOX_USER; spec 069 section 8.3): the desk keys that sign the hub call
# are theirs. Exit codes: the action's own (0 ok, 1 refused, 2 hub did not take a
# write, 3 collision, 4 a live lane with no files: scope unknown, 5 nothing
# owned on THIS machine but the hub did not answer, or --check did not finish
# in LANE_CHECK_TIMEOUT s: other machines unread, NOT free, 6 done: the hub
# answered and holds no row of the id on this box, nothing to close); 64 usage, or a box setting that is not ONE box id.
#
# LANE_MAP_ORC (tests): the csi-spl-orc dir whose ./run is called.
set -uo pipefail
_here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$_here/../lib/spool-env.inc.sh"
SPOOL_ENV_NO_BINS=1 spool_env_resolve

usage() { sed -n '9,34p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 64; }

verb=list
case "${1:-}" in list|put|done|archived) verb="$1"; shift ;; -h|--help) usage ;; esac
vars=()
quiet=()
while [ $# -gt 0 ]; do
  case "$1" in
    --check)  vars+=("LANE_CHECK=${2:-}"); quiet=(--quiet); shift 2 ;;
    --agent)  vars+=("LANE_AGENT=${2:-}"); shift 2 ;;
    --repo)   vars+=("LANE_REPO=${2:-}"); shift 2 ;;
    --branch) vars+=("LANE_BRANCH=${2:-}"); shift 2 ;;
    --scope)  vars+=("LANE_SCOPE=${2:-}"); shift 2 ;;
    --files)  vars+=("LANE_FILES=${2:-}"); shift 2 ;;
    --topic)  vars+=("LANE_TOPIC=${2:-}"); shift 2 ;;
    --issue)  vars+=("LANE_ISSUE=${2:-}"); shift 2 ;;
    --origin-issue) vars+=("LANE_ORIGIN_ISSUE=${2:-}"); shift 2 ;;
    --topics) vars+=("LANE_ARCHIVED_TOPICS=${2:-}"); shift 2 ;;
    --json)   vars+=("LANE_FORMAT=json"); shift ;;
    --done)   vars+=("LANE_DONE=1"); shift ;;
    --all)    vars+=("LANE_ALL=1"); shift ;;
    *) echo "lane-map.sh: unknown argument '$1'" >&2; usage ;;
  esac
done
action=do_spl_lane_map
case "$verb" in
  put)  action=do_spl_lane_put; vars+=("LANE_STATE=live") ;;
  done) action=do_spl_lane_put; vars+=("LANE_STATE=done") ;;
esac
_lane_agent=""
for _v in "${vars[@]}"; do case "$_v" in LANE_AGENT=*) _lane_agent="${_v#LANE_AGENT=}" ;; esac; done
_lane_topics=""
for _v in "${vars[@]}"; do case "$_v" in LANE_ARCHIVED_TOPICS=*) _lane_topics="${_v#LANE_ARCHIVED_TOPICS=}" ;; esac; done
if [ "$verb" = archived ] && [ -z "$_lane_topics" ]; then
  echo "lane-map.sh: archived needs --topics <id,...>" >&2; exit 64
fi
if [ "$verb" != list ] && [ "$verb" != archived ] && ! spl_is_agent_id "$_lane_agent"; then
  echo "lane-map.sh: $verb needs --agent <ID>" >&2; exit 64
fi

# A role seat's lane outlives the seat: the hourly rotation (spec 060) hands
# the same id to the successor, so marking it done would hide a live lane.
# The ids (001-003 in any vendor letter, and whatever lease.conf names):
# send_role_seat of spool-caller.inc.sh, their one copy.
# shellcheck source=../lib/spool-caller.inc.sh
. "$_here/../lib/spool-caller.inc.sh"
# The one exception (SPL-9721): an id its seat has left, when a vendor failover
# or its end moved the seat to another letter, and that runs nowhere here (no
# window, no process; one that cannot be read keeps the row).
_seat_runs() {
  # shellcheck source=../../../run/spl-lane-map.func.sh
  ( do_log() { :; }; . "$_here/../../../run/spl-lane-map.func.sh"
    _w="$(spl_lane_live_here)" _p="$(spl_lane_procs_here)"
    ! jq -en --arg a "$_lane_agent" --argjson w "${_w:-null}" --argjson p "${_p:-null}" \
      '$w != null and $p != null and ($w + $p | index($a)) == null' >/dev/null 2>&1 )
}
if [ "$verb" = "done" ] && send_role_seat "$_lane_agent" && { ! send_role_seat_left "$_lane_agent" || _seat_runs; }; then
  echo "INFO lane-map.sh: $_lane_agent is a role seat; its successor keeps the lane, nothing to mark done"
  exit 0
fi
# One box id per setting: a value such as "sat box-desk" is refused here, not
# by the hub's "box must be the agent's desk box id".
for k in LANE_DESK_BOX LANE_BOX SPOOL_DESK_BOX; do
  [ -z "${!k:-}" ] || [[ "${!k}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] ||
    { echo "lane-map.sh: $k must be ONE box id ([a-z0-9-], up to 32), got '${!k}'" >&2; exit 64; }
done

orc="${LANE_MAP_ORC:-$(cd "$_here/../../../../.." && pwd)}"
[ -x "$orc/run" ] || { echo "lane-map.sh: no orc ./run at $orc" >&2; exit 1; }
# The caller's fleet settings, passed through the user hop.
for k in LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX LANE_BOX LANE_REPO_DIRS SPOOL_DESK_BOX SPOOL_BOX_ENV; do
  [ -n "${!k:-}" ] && vars+=("$k=${!k}")
done
vars+=("SPOOL_ROOT=$SPOOL_ROOT")
# --check answers within LANE_CHECK_TIMEOUT s (default 60), or says LOCAL-ONLY
# and exits 5: a stalled action (SPL-5519: the worktree scan waited on run.sh's
# log tees, forever) must never block the lane that asked; not free, ask c-001.
# timeout signals its whole process group, so the action's jobs go with it.
check_limit=()
if [ ${#quiet[@]} -gt 0 ]; then
  lim="${LANE_CHECK_TIMEOUT:-60}"
  [[ "$lim" =~ ^[1-9][0-9]*$ ]] || { echo "lane-map.sh: LANE_CHECK_TIMEOUT must be whole seconds, got '$lim'" >&2; exit 64; }
  check_limit=(timeout -k 5 "$lim")
fi
# --check answers one question, so stdout carries only the verdict: --quiet
# moves ./run's framework lines to stderr, and of those only a WARN / FATAL
# (the hub did not answer, a refusal) is passed on.
if [ ${#quiet[@]} -gt 0 ]; then exec 2> >(grep --line-buffered -E 'WARN|FATAL|NOK' >&2); fi
run_action() {  # CMD...
  [ ${#check_limit[@]} -gt 0 ] || exec "$@"
  local rc
  "${check_limit[@]}" "$@"; rc=$?
  if [ "$rc" -eq 124 ] || [ "$rc" -eq 137 ]; then
    echo "LOCAL-ONLY: lane-map --check did not finish in $lim s (LANE_CHECK_TIMEOUT); no lane was read: not free, ask c-001"
    exit 5
  fi
  exit "$rc"
}
desk_user="$(spool_desk_user)"
if [ "$(id -un)" != "$desk_user" ] && [ -z "${LANE_MAP_ORC:-}" ]; then
  home="$(_spool_home_of "$desk_user")"
  cd "$orc" && run_action sudo -n -u "$desk_user" env HOME="$home" "${vars[@]}" ./run -a "$action" "${quiet[@]}"
fi
cd "$orc" && run_action env "${vars[@]}" ./run -a "$action" "${quiet[@]}"
