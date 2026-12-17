#!/bin/bash
#------------------------------------------------------------------------------
# @description Write the phase of one open lane row on the hub's fleet lane
# @description map (spec 206 section 2.5, F4, row R14a; rdb 0374, row R13):
# @description build (the default of every row), wait-review, wait-go,
# @description wait-land or landed (rdb 0400, SPL-8319: the lane's pushed sha is
# @description on master, it waits for its ACCEPTED). A lane that only waits says so, and the box pick's
# @description per-core lane cap counts only the lanes that build
# @description (spl_box_pick_lane_cap, BOX_PICK_COUNT_PHASE). The state stays
# @description live, so the lane map and its collision check (S7) still see
# @description the lane's files.
# @description A put rewrites the whole row, so this reads the agent's open
# @description row first and puts it back as it is, with --phase: it never
# @description mints a row (none open: exit 6) and never closes one. Its
# @description callers (R14a): do_spl_review_ready on a PASS (wait-review),
# @description review-go's PASS record (wait-go) and its REVIEW FAIL hold
# @description (build); R14b adds wait-land and the train's send-backs;
# @description do_spl_push_master's worker at its PUSHED on master (landed). They
# @description call spl_lane_phase_set, which never fails them.
# @description Exit: 0 written, or already that phase, or no fleet (nothing to
# @description write), or LANE_PHASE_OFF=1; 1 bad input, or several open rows
# @description and no box named; 2 the hub did not answer or refused the put
# @description (a box spool binary built before --phase included); 6 no open row.
# @param LANE_AGENT (required) - the lane's agent id, e.g. c-042
# @param LANE_PHASE (required) - build, wait-review, wait-go, wait-land or landed
# @param LANE_PHASE_BOX (optional) - the lane's box; default the agent's one open row on any box
# @param LANE_PHASE_OFF (optional) - 1 = write nothing (the callers' switch), default 0
# @param LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX LANE_HUB_CMD (optional) - as do_spl_lane_map
# @example LANE_AGENT=c-042 LANE_PHASE=wait-go ./run -a do_spl_lane_phase
# @example LANE_AGENT=c-042 LANE_PHASE=build LANE_PHASE_BOX=box-a ./run -a do_spl_lane_phase
#------------------------------------------------------------------------------

declare -F spl_lane_init >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"

do_spl_lane_phase() {
  local agent="${LANE_AGENT:-}" phase="${LANE_PHASE:-}" box="${LANE_PHASE_BOX:-}" rows row n out rc=0
  [[ "${LANE_PHASE_OFF:-0}" == 1 ]] && { do_log "INFO LANE_PHASE_OFF=1: lane $agent phase $phase not written"; return 0; }
  [[ "$phase" =~ ^(build|wait-review|wait-go|wait-land|landed)$ ]] ||
    { do_log "FATAL LANE_PHASE must be build, wait-review, wait-go, wait-land or landed, got '$phase'"; return 1; }
  [[ "$agent" =~ ^[a-z]-[0-9]{3,}$ ]] || { do_log "FATAL LANE_AGENT must be an agent id like c-042, got '$agent'"; return 1; }
  [[ -z "$box" || "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL LANE_PHASE_BOX must be one box id, got '$box'"; return 1; }
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LANE_FLEET / LEASE_FLEET in lease.conf): no lane map, phase $phase of $agent not written"; return 0; }
  rows="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>&1)" || rc=$?
  jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$rows" ||
    { out="$(tail -1 <<<"$rows")"; do_log "WARN lane $agent: the hub did not answer the lane read (rc $rc): ${out:0:200}"; return 2; }
  row="$(jq -c --arg a "$agent" --arg b "$box" \
    '[.lanes[] | select(.agent_id == $a and (.state == "live" or .state == "paused") and ($b == "" or .agent_box == $b))]' <<<"$rows")"
  n="$(jq 'length' <<<"$row")"
  (( n > 0 )) || { do_log "INFO no open lane row of $agent${box:+@$box}: phase $phase not written"; return 6; }
  (( n == 1 )) || { do_log "WARN $agent has $n open rows ($(jq -r '[.[].agent_box] | join(", ")' <<<"$row")): name LANE_PHASE_BOX"; return 1; }
  row="$(jq -c '.[0]' <<<"$row")"
  [[ "$(jq -r '.phase // "build"' <<<"$row")" == "$phase" ]] &&
    { do_log "OK lane $agent@$(jq -r .agent_box <<<"$row") already $phase"; return 0; }
  out="$(spl_lane_phase_put "$row" "$phase" 2>&1)" ||
    { out="$(tail -1 <<<"$out")"; do_log "WARN lane $agent phase $phase not written: ${out:0:200}"; return 2; }
  do_log "OK lane $agent@$(jq -r .agent_box <<<"$row") phase $phase in fleet $LANE_FLEET"
}

# spl_lane_phase_put <row json> <phase>: the row put back as read, plus its
# phase. The state is live: the hub stores paused again for a paused topic
# (spec 179 3.4), and a box never puts paused itself.
spl_lane_phase_put() {
  local r="$1" k
  local -A v=()
  for k in agent_id agent_box repo branch scope files topic issue_key origin_issue; do
    v[$k]="$(jq -r --arg k "$k" '.[$k] // "" | if type == "array" then join(",") else . end' <<<"$r")"
  done
  local -a a=(--fleet "$LANE_FLEET" --agent "${v[agent_id]}" --box "${v[agent_box]}" --repo "${v[repo]}"
    --branch "${v[branch]}" --scope "${v[scope]}" --files "${v[files]}" --topic "${v[topic]}" --state live --phase "$2")
  [[ -n "${v[issue_key]}" ]] && a+=(--issue "${v[issue_key]}")
  [[ -n "${v[origin_issue]}" ]] && a+=(--origin-issue "${v[origin_issue]}")
  spl_lane_hub "${a[@]}"
}

# spl_lane_phase_set <agent> <phase> [box] [dry]: the callers' one line. Runs
# do_spl_lane_phase in a subshell (its spl_lane_init globals stay there),
# its log on stderr, and ALWAYS returns 0: a phase is a hint to the box
# pick, never a reason to fail a review-ready run or a review-go GO.
# dry=1 prints the PLAN line only.
spl_lane_phase_set() {
  [[ -n "${1:-}" ]] || return 0
  if [[ "${4:-0}" == 1 ]]; then echo "PLAN PHASE $1${3:+@$3} -> $2"; return 0; fi
  ( LANE_AGENT="$1" LANE_PHASE="$2" LANE_PHASE_BOX="${3:-}" LANE_TIMEOUT="${LANE_PHASE_TIMEOUT:-15}" do_spl_lane_phase ) >&2 || true
  return 0
}
