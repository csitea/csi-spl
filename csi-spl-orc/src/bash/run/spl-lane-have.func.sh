#!/bin/bash
#------------------------------------------------------------------------------
# @description Does this agent still have a lane? One precompiled answer from
# @description the hub's lane table (spec 179 lane-self-check.md, SPL-7331; owner
# @description HUM-10: "an agent which is running should check whether or not
# @description it does have a lane within every 2 minutes, directly from the
# @description database, but via a precompiled shell action"). One hub read
# @description (`spool lane --fleet F`, every row: the lane map's read and its
# @description tries, no new credential) and one line:
# @description `LANE <id> yes|no|unknown <state> <why>`.
# @description yes (exit 0): an open row of <id> on this box whose stored state
# @description is live, or a seat with a standing role (state `exempt`: role
# @description seat 001..003, an id lease.conf names, a desk seat that answers a
# @description whole workspace (not a lane's own one desk mailbox), a brief that
# @description opens `# Seat brief`). no (exit 3): its open row is paused, or
# @description its newest row on this box is done (closed or retired) and the
# @description seat was placed before it. unknown (exit 1): a done row older than the
# @description seat's placement or a placement inside LANE_HAVE_PLACE_GRACE_S
# @description (a reused id whose new row is not written yet, SPL-7695),
# @description no fleet, the hub did not answer, its open or done row is
# @description another box's, or the hub holds no row at all for
# @description <id> (never written, or a refused put: SPL-7331 measured one).
# @description Unknown is never read as no. Usage error: exit 2.
# @param AGENT_ID (required) - the agent id to check, e.g. c-123
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param LANE_FLEET / LANE_BOX / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @param LANE_HAVE_PLACE_GRACE_S (optional) - seconds after a placement (lifetime/brief.md mtime) in which a done row reads unknown, default 300
# @param LANE_SELF_CHECK_NOW (optional, tests) - the clock, epoch seconds
# @param LANE_HUB_CMD (optional, tests) - replaces the hub call, as do_spl_lane_map
# @param ARCHIVED_SEATS_DESKS_CMD (optional, tests) - replaces the desk-seat read: gets `<id>`, prints `<workspace>/<box>` lines
# @example AGENT_ID=c-123 ./run -a do_spl_lane_have
#------------------------------------------------------------------------------
do_spl_lane_have() {
  local id="${AGENT_ID:-}" line rc=0
  [[ "$id" =~ ^[a-z]-[0-9]{3}$ ]] || { do_log "FATAL AGENT_ID must be an agent id (c-123), got '$id'"; return 2; }
  spl_lane_init || return 1
  if [[ "$LANE_MODE" != hub ]]; then
    printf 'LANE %s unknown - no fleet (LEASE_FLEET unset): no hub lane table to read\n' "$id"; return 1
  fi
  if ! spl_lane_have_read; then
    printf 'LANE %s unknown - the hub did not answer: %s\n' "$id" "${LANE_HUB_WHY:-no lanes array}"; return 1
  fi
  line="$(spl_lane_have_eval "${SPOOL_ROOT:-/var/spool-hub}" "$id" "$LANE_HUB_JSON")" || rc=$?
  printf '%s\n' "$line"
  return "$rc"
}

# spl_lane_have_read: every row of the fleet (open and done) into
# LANE_HUB_JSON, the lane map's read with its tries; rc 1 when no try answered
# or the answer holds no lanes array.
spl_lane_have_read() {
  LANE_ALL=1 spl_lane_hub_read || return 1
  jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$LANE_HUB_JSON"
}

# spl_lane_have_eval ROOT ID JSON -> the one LANE line; rc 0 yes, 3 no,
# 1 unknown. JSON is one fleet read (`.lanes[]`, every state; `state` live
# for an open row, `lane_state` the stored live|paused|done).
spl_lane_have_eval() {
  local root="$1" id="$2" json="$3" why open closed st box
  if why="$(spl_lane_have_exempt "$root" "$id")"; then printf 'LANE %s yes exempt %s\n' "$id" "$why"; return 0; fi
  open="$(jq -r --arg a "$id" --arg b "$LANE_BOX" '[.lanes[] | select(.agent_id == $a and .state == "live")]
    | ((map(select(.agent_box == $b)) + .)[0] // empty) | [(.lane_state // "live"), .agent_box] | @tsv' <<<"$json")"
  if [[ -n "$open" ]]; then
    IFS=$'\t' read -r st box <<<"$open"
    if [[ "$box" != "$LANE_BOX" ]]; then printf 'LANE %s unknown - its open row is on box %s, not %s\n' "$id" "$box" "$LANE_BOX"; return 1; fi
    if [[ "$st" == paused ]]; then printf 'LANE %s no paused its discussion is paused (lane state paused)\n' "$id"; return 3; fi
    printf 'LANE %s yes %s an open lane row on %s\n' "$id" "$st" "$box"; return 0
  fi
  # The newest done row ON THIS BOX: ids are per box (rdb 0102 key), so
  # another box's done row is that box's lane, never this seat's (SPL-7695 R7 W1).
  closed="$(jq -r --arg a "$id" --arg b "$LANE_BOX" '[.lanes[] | select(.agent_id == $a and .state == "done" and .agent_box == $b)]
    | sort_by(.updated_at // "") | last // empty | .updated_at // "?"' <<<"$json")"
  if [[ -n "$closed" ]]; then
    why="$(spl_lane_have_placed_after "$root" "$id" "$closed")" && { printf 'LANE %s unknown - %s\n' "$id" "$why"; return 1; }
    printf 'LANE %s no done its lane row was closed (done, %s)\n' "$id" "$closed"; return 3
  fi
  box="$(jq -r --arg a "$id" '[.lanes[] | select(.agent_id == $a and .state == "done")][0].agent_box // empty' <<<"$json")"
  if [[ -n "$box" ]]; then printf 'LANE %s unknown - its only done row is on box %s, not %s\n' "$id" "$box" "$LANE_BOX"; return 1; fi
  printf 'LANE %s unknown - the hub holds no row for it (never written, or a refused put)\n' "$id"; return 1
}

# LANE_HAVE_PLACE_GRACE_S: a seat placed this recently is never read as no
# from a done row (SPL-7695). An id is reused after its 24 h quarantine and
# the hub keeps ONE row per id and box: until the new placement's put lands,
# the row is the id's OLD lane, closed days ago. c-645, placed 20:44:16Z
# 2026-12-10, got a WRAP-UP at 20:44:17Z from its old row (closed 12-08).
# 5 min covers a slow put and a clock skew between the box and the hub.
# The default lives inside the function: a top-level assignment would make
# this file eager in the ./run index (run-eager-files.tst.sh, at most 88).

# spl_lane_have_placed_after ROOT ID CLOSED -> why the done row (updated_at
# CLOSED) is not this seat's verdict, rc 0: the seat's newest placement (the
# mtime of <root>/<id>/lifetime/brief.md, written by every spawn) is younger
# than the grace, or newer than the row (the row is a former lane of the id).
# rc 1 (a real no) when there is no placement stamp or it is older than both.
spl_lane_have_placed_after() {
  local root="$1" id="$2" closed="$3" placed now grace c dflt=300
  placed="$(stat -c %Y "$root/$id/lifetime/brief.md" 2>/dev/null)"
  [[ "$placed" =~ ^[0-9]+$ ]] || return 1
  now="${LANE_SELF_CHECK_NOW:-$(date +%s)}" grace="${LANE_HAVE_PLACE_GRACE_S:-$dflt}"
  [[ "$grace" =~ ^[0-9]+$ ]] || grace="$dflt"
  if (( now - placed < grace )); then
    echo "placed $(( now - placed )) s ago (lifetime/brief.md), inside the ${grace} s grace: its done row (${closed}) may be a former lane of the id"
    return 0
  fi
  c="$(date -u -d "$closed" +%s 2>/dev/null)" || return 1
  (( placed > c )) || return 1
  echo "its only row (done, ${closed}) predates its placement ($(date -u -d "@$placed" +%Y-%m-%dT%H:%M:%SZ)): a former lane of the id, the new row is not written"
}

# spl_lane_have_exempt ROOT ID -> why ID is a seat with a standing role
# (rc 0); nothing and rc 1 for a lane: a role seat (001..003), an id the
# lease.conf names (LEASE_MASTER / FAILOVER / ORCH), a desk seat (it answers
# a whole workspace: mailboxes on the desks of 2+ workspaces or on another
# box's desk, spl_archived_seat_workspace_wide), or a standing seat (its
# brief opens `# Seat brief`). One mailbox on its workspace's desk of this
# box is every plain lane's, never a seat (SPL-7371: it exempted 14 of 21
# live lanes on one box).
spl_lane_have_exempt() {
  local root="$1" id="$2"
  declare -F spl_is_role_seat >/dev/null || source "$PROJ_PATH/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
  if spl_is_role_seat "$id"; then echo "a role seat (001..003)"; return 0; fi
  if grep -qE "^LEASE_(MASTER|FAILOVER|ORCH)=${id}\$" "$root/dispatch/lease.conf" 2>/dev/null; then echo "an id lease.conf names"; return 0; fi
  if spl_archived_seat_workspace_wide "$(spl_archived_seat_desks "$id" 2>/dev/null)"; then echo "a desk seat (it answers a whole workspace)"; return 0; fi
  if grep -qiE '^#+[[:space:]]*seat brief' <<<"$(head -n 1 "$root/$id/lifetime/brief.md" 2>/dev/null)"; then
    echo "a standing seat (# Seat brief)"; return 0
  fi
  return 1
}
