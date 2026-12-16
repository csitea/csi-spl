#!/usr/bin/env bash
#------------------------------------------------------------------------------
# @description PRIORITY-1 PREEMPTION, THE VICTIM PICKER (spec 150 section 3.4.1
# @description "Priority-1 preemption", row B16a, case C413; owner HUM-10 t1
# @description 45c362c9 msg 1eeb0f9a: "by even pausing prio-04 and prio-05
# @description already running lanes"; poll 5c77d515 A; poll 42eb27c6 Q8 = A,
# @description msg 9b05df65). A queued priority 1 ask that a capacity hold keeps
# @description out names the running lane that would make room for it:
# @description   eligible: a live worker lane of priority 5, 4 or 3 (a lane
# @description     with no priority is 3), on BOX when one is named
# @description   protected, never picked: priority 1 or 2, a role seat, a
# @description     human hold (.human-hold, do_spl_wd_hold), a lane mid-push or
# @description     mid pre-push gate (ROTATE_LANE_GATE_RE), a lane whose work
# @description     was ACCEPTED, and a lane on another box (its hold, gate and
# @description     ACCEPTED are read on its own box only)
# @description   order (Q8 = A): every non-review lane 5 -> 4 -> 3 before any
# @description     review seat (a -reviewer slug, or an R7 review row) 5 -> 4
# @description     -> 3; with no BOX the box with the higher load first; an
# @description     idle pane before a busy one; the youngest first
# @description   none eligible: INFO "prio-1 preemption: no eligible prio 3..5
# @description     victim" and ONE blocker per ask to the dispatch lease holder
# @description B16a is the dry run only: it prints the pick and pauses nothing.
# @description The live pause is row B16b (DRY_RUN=0 is refused here).
# @param PREEMPT_ASK (required) - the priority 1 ask id (8+ hex) that waits
# @param PREEMPT_BOX (optional) - the box of a per-box hold; empty = global
# @param ENV (required) - dev or prd, the hub whose GET /v1/operator/fleet-lanes is read
# @param PREEMPT_LANES_FILE (optional) - a fleet-lanes JSON to read instead of the hub (tests, replays)
# @param PREEMPT_LOADS (optional) - "<box>=<load> ..." for the global tie-break; default this box's load5
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default); 0 is refused until row B16b
# @example ENV=prd PREEMPT_ASK=1a2b3c4d ./run -a do_spl_lane_preempt
#------------------------------------------------------------------------------
do_spl_lane_preempt() {
  local ask="${PREEMPT_ASK:-}" box="${PREEMPT_BOX:-}" lanes facts pick
  [[ "$ask" =~ ^[0-9a-f-]{8,36}$ ]] || { do_log "FATAL PREEMPT_ASK must be an ask id (8..36 hex), got: '$ask'"; return 1; }
  [[ -z "$box" || "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL PREEMPT_BOX must be a box name, got: '$box'"; return 1; }
  [[ "${DRY_RUN:-1}" == 1 ]] || { do_log "FATAL DRY_RUN=0: the live pause is spec 150 row B16b, not built; this action only names the victim"; return 1; }
  : "${SPOOL_ROOT:=/var/spool-hub}"
  lanes="$(spl_lane_preempt_lanes)" || return 1
  facts="$(spl_lane_preempt_facts "$lanes")"
  pick="$(spl_lane_preempt_pick "$lanes" "$facts" "$box" "$(spl_lane_preempt_loads)")"
  if [[ -z "$pick" ]]; then
    do_log "INFO prio-1 preemption: no eligible prio 3..5 victim for ask ${ask:0:8}${box:+ on $box} ($(spl_lane_preempt_why "$lanes" "$facts" "$box"))"
    spl_lane_preempt_none_note "$ask" "$box" "$(spl_lane_preempt_why "$lanes" "$facts" "$box")"
    return 0
  fi
  do_log "INFO prio-1 preemption (DRY_RUN): ask ${ask:0:8} would pause $pick"
  printf 'preempt-victim\t%s\n' "$pick"
}

# The fleet-lanes view: PREEMPT_LANES_FILE, else the env's hub.
spl_lane_preempt_lanes() {
  if [[ -n "${PREEMPT_LANES_FILE:-}" ]]; then jq -c '.lanes // []' "$PREEMPT_LANES_FILE"; return; fi
  do_require_bin jq yq curl gcloud || return 1
  spl_require_cloud_env || return 1
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  spl_hub_operator_call GET /v1/operator/fleet-lanes || return 1
  [[ "$SPL_HUB_OP_STATUS" == 200 ]] || { do_log "FATAL GET /v1/operator/fleet-lanes answered HTTP $SPL_HUB_OP_STATUS"; return 1; }
  jq -c '.lanes // []' <<<"$SPL_HUB_OP_BODY"
}

# This box's name, as the fleet-lanes rows carry it.
spl_lane_preempt_here() { printf '%s' "${ASKS_BOX:-${SPOOL_DESK_BOX:-${SPOOL_BOX_TAG:-}}}"; }

# "<box>=<load> ..." as a JSON object; default this box's load5.
spl_lane_preempt_loads() {
  local l="${PREEMPT_LOADS:-}"
  [[ -n "$l" ]] || l="$(spl_lane_preempt_here)=$(cut -d' ' -f2 /proc/loadavg 2>/dev/null || echo 0)"
  tr ' ' '\n' <<<"$l" | jq -R -s -c 'split("\n") | map(select(test("^[^=]+=[0-9.]+$")) | split("=") | {key: .[0], value: (.[1] | tonumber)}) | from_entries'
}

# The local facts of each live lane of this box, a JSON object keyed by
# agent id: {protect: "<why>" | "", idle: bool}. A lane of another box is not
# in it (spl_lane_preempt_pick protects it).
spl_lane_preempt_facts() {  # LANES
  local id why st here
  here="$(spl_lane_preempt_here)"
  while IFS= read -r id; do
    why="$(spl_rotate_human_hold "$id" 2>/dev/null || true)"
    [[ -n "$why" ]] || why="$(spl_lane_preempt_gate "$id")"
    grep -rlsqE '"body": ?"ACCEPTED' "$SPOOL_ROOT/$id/inbox" "$SPOOL_ROOT/$id/archive" 2>/dev/null && why="${why:-ACCEPTED}"
    st="$(jq -r '.state // ""' "$SPOOL_ROOT/$id/heartbeat.json" 2>/dev/null || true)"
    jq -n -c --arg i "$id" --arg w "$why" --arg s "$st" '{($i): {protect: $w, idle: ($s == "idle")}}'
  done < <(jq -r --arg b "$here" '.[] | select(.state == "live" and .agent_box == $b) | .agent_id' <<<"$1") | jq -s -c 'add // {}'
}

# "mid-push or gate: <cmd>" when a descendant of the lane's CLI runs a gate
# (ROTATE_LANE_GATE_RE), nothing otherwise.
spl_lane_preempt_gate() {  # ID
  local p m re="${ROTATE_LANE_GATE_RE:-do_check_pre_push|git push|do_spl_push_master|terraform (apply|plan)|do_provision}"
  declare -F spl_lane_rotate_child_match >/dev/null || return 0
  for p in $(spl_rotate_pids "$1" 2>/dev/null); do
    m="$(spl_lane_rotate_child_match "$p" "$re" 2>/dev/null)"
    [[ -z "$m" ]] || { printf 'mid-push or gate: %s' "$(cut -d' ' -f2- <<<"$m" | cut -c1-60)"; return 0; }
  done
}

# The jq of the effective priority of a lane (none: 3) and its review flag
# (a -reviewer slug, or an R7 row naming the issue it reviews).
spl_lane_preempt_jq() {
  printf '%s' 'def lprio: (.priority // 3) | if . < 1 or . > 5 then 3 else . end;
  def review: (.agent_id | test("-reviewer$")) or ((.scope // "") | test("-reviewer$")) or any((.issues // [])[]; .review == true);'
}

# The victim: "<agent_id>@<box> (priority P, review|worker, idle|busy, age Ns)",
# nothing when none is eligible. LANES the fleet-lanes rows, FACTS
# spl_lane_preempt_facts, BOX the hold's box ("" = any), LOADS {box: load}.
spl_lane_preempt_pick() {  # LANES FACTS BOX LOADS
  local loads="${4:-}"
  [[ -n "$loads" ]] || loads='{}'
  jq -r --argjson f "$2" --arg b "$3" --argjson l "$loads" "$(spl_lane_preempt_jq)"'
    [.[] | select(.state == "live" and (.role_seat | not) and lprio >= 3)
     | select($b == "" or .agent_box == $b)
     | $f[.agent_id] as $x | select($x != null and ($x.protect // "") == "")
     | . + {_r: (if review then 1 else 0 end), _p: lprio, _l: ($l[.agent_box] // 0), _i: (if $x.idle then 0 else 1 end)}]
    | sort_by(._r, -._p, (if $b == "" then -._l else 0 end), ._i, (.age_s // 0)) | .[0] // empty
    | "\(.agent_id)@\(.agent_box) (priority \(._p), \(if ._r == 1 then "review seat" else "worker" end), \(if ._i == 0 then "idle" else "busy" end), age \(.age_s // 0)s)"' <<<"$1"
}

# Why nothing is eligible, for the INFO line and the note: the count of live
# lanes per reason.
spl_lane_preempt_why() {  # LANES FACTS BOX
  jq -r --argjson f "$2" --arg b "$3" "$(spl_lane_preempt_jq)"'
    [.[] | select(.state == "live") | select($b == "" or .agent_box == $b)
     | if .role_seat then "role seat" elif lprio < 3 then "priority \(lprio)"
       elif $f[.agent_id] == null then "on another box" else $f[.agent_id].protect end]
    | group_by(.) | map("\(length) \(.[0])") | if length == 0 then "no live lane" else join(", ") end' <<<"$1"
}

# ONE blocker per ask to the dispatch lease holder (<spool root>/dispatch/
# .preempt.none holds the asks already told).
spl_lane_preempt_none_note() {  # ASK BOX WHY
  local f="$SPOOL_ROOT/dispatch/.preempt.none" to
  grep -qxF "$1" "$f" 2>/dev/null && return 0
  to="$(spl_spawn_place_dispatch 2>/dev/null)"
  [[ -n "$to" ]] || { do_log "WARN prio-1 preemption: no dispatch holder to tell about ask ${1:0:8}"; return 0; }
  spl_spawn_q_send "${AGENT_ID:-orchestrator}" "$to" blocker spawn-queue "**SPAWN QUEUE: priority 1 ask ${1:0:8} waits on a capacity hold${2:+ on $2} and no running lane can make room** (spec 150 3.4.1, row B16a): no eligible priority 3..5 lane ($3). Free a slot, or lift the hold. The queue: \`./run -a do_spl_spawn_queue\`." || return 0
  printf '%s\n' "$1" >>"$f"
}
