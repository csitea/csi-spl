#!/bin/bash
#------------------------------------------------------------------------------
# LANE_ISSUE_OP=seat of do_spl_lane_issue (SPL-8490): a lane the hub refused
# as its issue's assignee at the placement (bad_assignee: the hub takes only an
# agent its roster announces, and a box announces only the agents its desk of
# that workspace scans) is seated on this box's desk, so the hub announces it
# and the pending assignee is set. spawn-window.sh runs it once the lane's
# window is up, on every path: the queue placer, a hand spawn, and the far box
# of a spawn-remote request (SPAWN_BOX=<box>, spawn-remote.sh --serve).
# Before it, only a desk role, a lane's own spool_reply (spool-mcp.sh --seat)
# or a hand do_spl_desk_up seated a lane; a placed lane on a box whose desk
# scans its own <desk>/spool stayed off the roster and its issue stayed with
# the placeholder (c-371, c-349, c-366 on one box, 2026-12-18).
#   - nothing pending (lifetime/issue-assignee-pending), or pending in another
#     workspace / env: one OK line, nothing run
#   - the desk is not pinned on this box: a WARN naming the command, nothing
#     run; a lane start never mints a desk key
#   - the desk scans the fleet spool root itself (<desk>/spool is the same
#     dir as SPOOL_ROOT): the lane is announced by the next sidecar rescan, so
#     only the assign is retried (LANE_ISSUE_SEAT_TRIES x LANE_ISSUE_SEAT_WAIT);
#     no desk is started
#   - else do_spl_desk_up seats the lane (idempotent: the pinned box key and
#     the one sidecar are reused), and its seat step assigns the pending key
# Never fails the spawn: a seat that did not happen is a WARN line, rc 0.
#------------------------------------------------------------------------------

# spl_lane_issue_seat ROOT ID DRY: the steps above.
spl_lane_issue_seat() {
  local root="$1" id="$2" p="$SLI_LIFE/issue-assignee-pending" key ten env box d how
  [[ -s "$p" ]] || { do_log "OK $id needs no seat: no pending assignee"; return 0; }
  IFS=$'\t' read -r key ten env _ <"$p"
  [[ "$ten" == "$TENANT_ID" && "$env" == "$ENV" ]] ||
    { do_log "OK $key of $id is in $ten ($env), not $TENANT_ID ($ENV): no seat here"; return 0; }
  box="${DESK_BOX:-$(spl_desk_box_default)}"
  how="cd csi-spl-orc && ENV=$ENV TENANT_ID=$TENANT_ID DESK_BOX=$box DESK_AGENT=$id DRY_RUN=0 ./run -a do_spl_desk_up"
  d="$(spl_desk_dir "$TENANT_ID" "$box" 2>/dev/null)" || d=""
  if [[ -z "$d" || ! -s "$d/pinned" ]]; then
    do_log "WARN $id is not seated: the $TENANT_ID desk $box ($ENV) is not pinned on this box (${d:-no desk dir}) and a lane start mints no desk key; $key stays with its holder. Pin the desk, then: $how"
    return 0
  fi
  if spl_lane_issue_seat_scanned "$d" "$root"; then
    spl_lane_issue_seat_retry "$root" "$id" "$3" "$key" "$p"; return 0
  fi
  if (( $3 )); then do_log "INFO DRY_RUN would: seat $id on $box in $TENANT_ID ($ENV): $how"; return 0; fi
  ( SPOOL_FLEET_ROOT="$root" DESK_AGENT="$id" DESK_BOX="$box" DRY_RUN=0 do_spl_desk_up ) ||
    { do_log "WARN $id is not seated: do_spl_desk_up failed (above); $key stays with its holder. Again: $how"; return 0; }
  if [[ -s "$p" ]]; then
    do_log "WARN $id is seated on $box in $TENANT_ID ($ENV), but $key is still pending: AGENT_ID=$id LANE_ISSUE_OP=assign DRY_RUN=0 ./run -a do_spl_lane_issue"
  else
    do_log "OK $id is seated on $box in $TENANT_ID ($ENV): its pending assignee of $key is settled (above)"
  fi
}

# spl_lane_issue_seat_scanned DESK ROOT: rc 0 when the desk's spool dir is the
# fleet spool root itself (a symlink or the same path): every lane dir there is
# already on the desk's scan.
spl_lane_issue_seat_scanned() {
  local a b
  a="$(readlink -f "$1/spool" 2>/dev/null)" b="$(readlink -f "$2" 2>/dev/null)"
  [[ -n "$a" && "$a" == "$b" ]]
}

# spl_lane_issue_seat_retry ROOT ID DRY KEY PENDING: the assign, again until the
# sidecar's rescan (every ~10 s) announces the lane or the tries run out.
spl_lane_issue_seat_retry() {
  local n="${LANE_ISSUE_SEAT_TRIES:-4}" w="${LANE_ISSUE_SEAT_WAIT:-8}" i
  [[ "$n" =~ ^[0-9]+$ && "$w" =~ ^[0-9]+$ ]] || { do_log "WARN LANE_ISSUE_SEAT_TRIES / _WAIT must be whole numbers: $n / $w"; n=4 w=8; }
  for (( i = 1; i <= n; i++ )); do
    spl_lane_issue_assign_pending "$1" "$2" "$3" || return 0
    (( $3 )) && return 0
    [[ -s "$5" ]] || { do_log "OK $2 is on the desk's scan already (<desk>/spool is $1): its pending assignee of $4 is settled (above)"; return 0; }
    (( i < n )) && sleep "$w"
  done
  do_log "WARN $2 is on the desk's scan (<desk>/spool is $1) but the hub does not announce it after $n tries: $4 stays pending; AGENT_ID=$2 LANE_ISSUE_OP=assign DRY_RUN=0 ./run -a do_spl_lane_issue"
}
