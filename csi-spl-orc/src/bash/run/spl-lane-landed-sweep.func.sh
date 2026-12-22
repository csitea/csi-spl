#!/bin/bash
#------------------------------------------------------------------------------
# @description The seats still waiting on a change that is already on master
# @description (spec 157 row B5b, SPL-8307; the remainder of SPL-8240). A
# @description read-only sweep: for the newest PASS row of each task and
# @description author in $SPOOL_ROOT/dispatch/automation.log that has no
# @description `accepted-close <msg> action=accepted` line (the rows
# @description do_spl_accepted_close would judge), whose author is a LIVE lane
# @description of the fleet lane map (LANE_FORMAT=json do_spl_lane_map), it
# @description prints one `WAITING` line when the reviewed sha is already on
# @description <remote>/<branch>: an ancestor (`git merge-base --is-ancestor`),
# @description or a commit of the same patch-id (`git cherry`, a rebased
# @description land). Such a seat sits idle on an ACCEPTED that row B5 has
# @description not sent; the line says so, and nothing else is judged here
# @description (B5 keeps its checks). A reviewed sha this repo does not hold
# @description is an INFO line, never a WAITING. Dry run unless DRY_RUN=0:
# @description then the dispatch lease holder gets one note per lane (kind
# @description note, the row's task), recorded as one `landed-sweep <msg>
# @description action=noted` line in automation.log, so a later run is quiet.
# @description The lane map or the fetch failing stops the run (rc 1): an
# @description unread fleet is not an empty one.
# @param LANDED_LANES_FILE (optional) - a lane map JSON file to read instead of running do_spl_lane_map (tests)
# @param LANDED_REPO (optional) - the git repo whose trunk is read, default the repo holding this tree
# @param LANDED_REMOTE / LANDED_BRANCH (optional) - the trunk, default origin / master
# @param LANDED_FETCH_SCRIPT (optional) - default spawn-agents/scripts/git-fetch-fresh.sh; none skips the fetch (tests)
# @param LANDED_TO (optional) - the note's recipient, default the dispatch lease holder (LEASE_CMD=show)
# @param LANDED_SEND (optional) - the sender script, default spawn-agents/scripts/spool-send.sh (tests)
# @param DRY_RUN (optional) - 1 (default) report only, or 0 to note the holder once per lane
# @example ./run -a do_spl_lane_landed_sweep
# @example DRY_RUN=0 ./run -a do_spl_lane_landed_sweep
#------------------------------------------------------------------------------

declare -F _spl_accepted_close_rows >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-accepted-close.func.sh"

do_spl_lane_landed_sweep() {
  do_require_bin git || return 1
  do_require_bin jq || return 1
  local dry="${DRY_RUN:-1}" remote="${LANDED_REMOTE:-origin}" branch="${LANDED_BRANCH:-master}"
  local repo lanes rows log msg task author reviewer sha ts box how n=0 w=0
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1"; return 1; }
  spl_lease_init ro || return 1
  spl_lease_conf
  log="$LEASE_DIR/automation.log"
  repo="${LANDED_REPO:-$(git -C "$PROJ_PATH" rev-parse --show-toplevel 2>/dev/null)}"
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { do_log "FATAL no git repo at '$repo'"; return 1; }
  lanes="$(_spl_landed_sweep_lanes)" || return 1
  _spl_landed_sweep_fetch "$repo" "$remote" "$branch" || return 1
  rows="$(_spl_accepted_close_rows "$log" "" "")"
  while IFS=$'\t' read -r msg task author reviewer sha ts; do
    [[ -n "$msg" ]] || continue
    n=$((n + 1))
    box="$(awk -F'\t' -v a="$author" '$1 == a { print $2; exit }' <<<"$lanes")"
    [[ -n "$box" ]] || continue
    how="$(_spl_landed_sweep_on "$repo" "$sha" "$remote/$branch")" || continue
    w=$((w + 1))
    echo "WAITING $author@$box task $task: reviewed ${sha:0:12} is on $remote/$branch ($how) since PASS $ts, no accepted-close (msg $msg, reviewer $reviewer)"
    _spl_landed_sweep_note "$log" "$dry" "$msg" "$task" "$author@$box" "$sha" "$how"
  done <<<"$rows"
  do_log "OK landed sweep: $w live lane(s) waiting on a change already on $remote/$branch ($n open PASS row(s) read)$([[ "$dry" == 1 ]] && echo ' (DRY_RUN: nothing sent)')"
}

# _spl_landed_sweep_lanes: `<bare id>\t<box>` per live lane of the fleet map;
# rc 1 when the map cannot be read.
_spl_landed_sweep_lanes() {
  local json
  if [[ -n "${LANDED_LANES_FILE:-}" ]]; then json="$(cat "$LANDED_LANES_FILE" 2>/dev/null)"
  else
    declare -F do_spl_lane_map >/dev/null || source "$PROJ_PATH/src/bash/run/spl-lane-map.func.sh"
    json="$(LANE_FORMAT=json LANE_CHECK='' do_spl_lane_map 2>/dev/null)"
  fi
  jq -er '.lanes[] | select(.state == "live") | "\(.agent_id | sub("@.*"; ""))\t\(.agent_box)"' <<<"$json" 2>/dev/null ||
    jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$json" ||
    { do_log "FATAL the lane map cannot be read: no lane judged" >&2; return 1; }
}

# _spl_landed_sweep_fetch <repo> <remote> <branch>: refresh the trunk ref.
_spl_landed_sweep_fetch() {
  local fetch_sh="${LANDED_FETCH_SCRIPT:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/git-fetch-fresh.sh}" out
  [[ "$fetch_sh" == none ]] && return 0
  out="$(bash "$fetch_sh" -C "$1" --remote "$2" --branch "$3" 2>&1)" ||
    { do_log "FATAL the fetch of $2/$3 in $1 failed: $(tail -n 1 <<<"$out")"; return 1; }
}

# _spl_landed_sweep_on <repo> <sha> <trunk>: prints how <sha> is on <trunk>
# (`ancestor` or `patch-id`), rc 1 when it is not or the repo lacks it.
_spl_landed_sweep_on() {
  git -C "$1" cat-file -e "$2^{commit}" 2>/dev/null ||
    { do_log "INFO reviewed sha $2 is no commit in $1: not judged" >&2; return 1; }
  git -C "$1" merge-base --is-ancestor "$2" "$3" 2>/dev/null && { echo ancestor; return 0; }
  git -C "$1" rev-parse -q --verify "$2^" >/dev/null || return 1
  grep -qx -- "- $2" <<<"$(git -C "$1" cherry "$3" "$2" "$2^" 2>/dev/null)" && { echo patch-id; return 0; }
  return 1
}

# _spl_landed_sweep_note <log> <dry> <msg> <task> <lane> <sha> <how>: the
# holder's note, once per msg (its automation.log line).
_spl_landed_sweep_note() {
  local log="$1" dry="$2" msg="$3" task="$4" lane="$5" sha="$6" how="$7" to send src
  grep -q " landed-sweep $msg action=noted " "$log" 2>/dev/null && return 0
  to="${LANDED_TO:-$(LEASE_CMD=show do_spl_dispatch_lease 2>/dev/null | awk '{ print $1 }')}"
  [[ -n "$to" && "$to" != none ]] || { do_log "INFO no dispatch lease holder to note about $lane" >&2; return 0; }
  [[ "$dry" == 1 ]] && { echo "PLAN note $to about $lane (task $task, msg $msg)"; return 0; }
  send="${LANDED_SEND:-$PROJ_PATH/src/bash/features/spawn-agents/scripts/spool-send.sh}"
  SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}" bash "$send" --from "${LEASE_ORCH:-$(spl_role_seat 1)}" --to "$to" --kind note --task "$task" \
    --body "landed-sweep (spec 157 row B5b): $lane still waits on task $task, but its reviewed ${sha:0:12} is already on master ($how) and automation.log has no accepted-close for review msg $msg. Run ACCEPT_AUTHOR=${lane%@*} ./run -a do_spl_accepted_close to see why." \
    >/dev/null 2>&1 7>&- 8>&- 9>&-; src=$?
  printf '%s landed-sweep %s action=noted to=%s lane=%s task=%s sha=%s how=%s send_rc=%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$msg" "$to" "$lane" "$task" "$sha" "$how" "$src" >>"$log"
}
