#!/bin/bash
#------------------------------------------------------------------------------
# @description Relay a person's pause (or resume) of the agents of ONE
# @description discussion (spec 179 3.2 Door B layer B2): the dispatch lease
# @description holder runs it when an authorized human asks for it in words
# @description the hub's own one-line directive does not match. Through the
# @description hub, never SQL: `spool topic-pause --task <id> --as <agent>
# @description --cause <msg> [--resume]` on the desk root sends the box
# @description topic_pause frame. The hub checks that PAUSE_CAUSE_MSG is a
# @description person's (HUM-<n>) post of that topic who may pause it (the
# @description workspace's "Who can archive topics", 3.1); a post of the
# @description workspace owner or an admin may be in ANY topic (SPL-7681), and records that
# @description person as paused_by, never the agent. Prints one JSON line (env,
# @description tenant, box, agent, op, the hub's answer). Dry run unless DRY_RUN=0.
# @param ENV (required) - dev, prd or self
# @param TENANT_ID (required) - the workspace of the topic
# @param DESK_AGENT (required) - the relaying agent (one its desk announced)
# @param TOPIC_ID (required) - the topic's full task uuid (the ?topic= of the WUI URL)
# @param PAUSE_CAUSE_MSG (required) - the msg id of the person's post that asked for it: in the topic, or any topic for the owner or an admin
# @param TOPIC_PAUSE_OP (optional) - pause (default) or resume
# @param DESK_BOX (optional) - default this machine's desk box id
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd TENANT_ID=t1 DESK_AGENT=c-002 TOPIC_ID=<topic uuid> TOPIC_PAUSE_OP=pause PAUSE_CAUSE_MSG=<msg uuid> DRY_RUN=0 ./run -a do_spl_topic_pause
#------------------------------------------------------------------------------
do_spl_topic_pause() {
  do_require_bin jq yq || return 1
  do_spl_desk_cnf || return 1
  local dry=1 uuid='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  local tenant="${TENANT_ID:-}" box="${DESK_BOX:-$(spl_desk_box_default)}" agent="${DESK_AGENT:-}" hop_to
  if hop_to="$(spl_desk_action_hop_to "$tenant" "$box")"; then
    spl_desk_action_hop do_spl_topic_pause "$hop_to" "$tenant" "$box" "$agent" TOPIC_ID TOPIC_PAUSE_OP PAUSE_CAUSE_MSG; return $?
  fi
  local topic="${TOPIC_ID:-}" op="${TOPIC_PAUSE_OP:-pause}" cause="${PAUSE_CAUSE_MSG:-}" d out rc=0
  spl_desk_validate "$tenant" "$box" "$agent" || return 1
  [[ "$topic" =~ $uuid ]] || { do_log "FATAL TOPIC_ID must be the topic's lowercase task UUID, got: '$topic'"; return 1; }
  [[ "$cause" =~ $uuid ]] || { do_log "FATAL PAUSE_CAUSE_MSG must be the msg id of the person's post that asked for it, got: '$cause'"; return 1; }
  [[ "$op" == pause || "$op" == resume ]] || { do_log "FATAL TOPIC_PAUSE_OP must be pause or resume, got: '$op'"; return 1; }
  d="$(spl_desk_dir "$tenant" "$box")" || [[ $? -eq 1 ]] || return 1
  if (( dry )); then
    do_log "INFO DRY_RUN would: $op the agents of topic $topic as $agent on $box in $tenant, for post $cause"
    do_log "OK DRY_RUN nothing was sent. Re-run with DRY_RUN=0 to $op."; return 0
  fi
  [[ -d "$d/spool/$agent" ]] || { do_log "FATAL no desk for $agent on $box in $tenant: run do_spl_desk_up first ($d)"; return 1; }
  spl_host_spool || return 1
  local args=(topic-pause --task "$topic" --as "$agent" --cause "$cause")
  [[ "$op" == resume ]] && args+=(--resume)
  out="$(spl_desk_spool "$d" "$box" "$tenant" "$SPL_HUB_URL" -- "${args[@]}" 2>&1)" || rc=$?
  if (( rc != 0 )); then
    [[ "$out" == *not_allowed* ]] && do_log "FATAL the post $cause is no person's, or its author may not $op this topic (\"Who can archive topics\", spec 179 3.1)"
    [[ "$out" == *not_found* ]] && do_log "FATAL no topic $topic or post $cause that $box reads in $tenant"
    [[ "$out" == *'unknown frame type'* ]] && do_log "FATAL the hub at $SPL_HUB_URL predates topic_pause (spec 179 B2): roll the hub first"
    do_log "FATAL $op $topic as $agent: $out"; return 1
  fi
  jq -cn --arg env "$ENV" --arg tenant "$tenant" --arg box "$box" --arg agent "$agent" --arg op "$op" --arg out "$out" \
    '{env: $env, tenant: $tenant, box: $box, agent: $agent, op: $op, pause: ($out | try fromjson catch $out)}'
  do_log "OK $agent relayed $op of topic $topic on $box in $tenant (post $cause)"
}

# spl_topic_paused <topic>: the topic's pause, read through the fleet lane map's
# desk (`spool lane --paused --topic`, lane_op paused; the operator desk reads
# every workspace, spec 179 7.1). 0 = paused, "<paused_by> <paused_at>" on
# stdout; 1 = not paused; 2 = no answer (no fleet, the hub silent, an older
# hub). Its callers fail open on 2: the hub still refuses the post (5.2 row 1).
# TOPIC_PAUSED_CMD <topic> replaces the read (tests); under SPOOL_TEST=1 with
# neither it nor the lane map's LANE_HUB_CMD it answers 2.
spl_topic_paused() {
  local out
  if [[ -n "${TOPIC_PAUSED_CMD:-}" ]]; then
    out="$($TOPIC_PAUSED_CMD "$1" 2>&1)"
  else
    [[ "${SPOOL_TEST:-}" == 1 && -z "${LANE_HUB_CMD:-}" ]] && return 2
    out="$(spl_lane_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]] && spl_lane_hub --fleet "$LANE_FLEET" --paused --topic "$1" 2>&1)" || return 2
  fi
  jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$out" || return 2
  jq -e '(.topic_paused_at // "") != ""' >/dev/null 2>&1 <<<"$out" || return 1
  jq -r '"\(.topic_paused_by // "?") \(.topic_paused_at)"' <<<"$out"
}
