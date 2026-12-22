#!/bin/bash
#------------------------------------------------------------------------------
# @description Read-only report of where the fleet's open lanes wait (SPL-8958,
# @description spec 206 F4; csi-spl-doc/specs/206-delivery-throughput/lane-phase-waits.md):
# @description per phase of the fleet lane map (build, wait-gate, wait-review,
# @description wait-go, wait-land, landed), the count of open lanes and the
# @description p50 and max time in that phase (the hub's phase_age_s, rdb 0412).
# @description The holder and the orchestrator read it for the hourly
# @description measurement. Counts lane rows only: a box's load row (BOX-<n>),
# @description a role seat (<letter>-001..003) and a role-rotation row ("role "
# @description scope) are left out. A row from a hub before rdb 0412 has no
# @description phase_age_s: it is counted, and its time reads "-" when no row of
# @description that phase has one. Writes nothing.
# @description Exit: 0 printed (or no fleet: nothing to read); 1 bad input;
# @description 2 the hub did not answer.
# @param LANE_REPORT_FORMAT (optional) - table (default) or json
# @param LANE_FLEET LANE_ENV LANE_TENANT LANE_DESK_BOX LANE_HUB_CMD (optional) - as do_spl_lane_map
# @example ./run -a do_spl_lane_phase_report
# @example LANE_REPORT_FORMAT=json ./run -a do_spl_lane_phase_report
#------------------------------------------------------------------------------

declare -F spl_lane_init >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"

do_spl_lane_phase_report() {
  local fmt="${LANE_REPORT_FORMAT:-table}" rows rep out rc=0
  [[ "$fmt" =~ ^(table|json)$ ]] || { do_log "FATAL LANE_REPORT_FORMAT must be table or json, got '$fmt'"; return 1; }
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "INFO no fleet (LANE_FLEET / LEASE_FLEET in lease.conf): no lane map to report"; return 0; }
  rows="$(spl_lane_hub --fleet "$LANE_FLEET" --state live 2>&1)" || rc=$?
  jq -e '.lanes | type == "array"' >/dev/null 2>&1 <<<"$rows" ||
    { out="$(tail -1 <<<"$rows")"; do_log "WARN the hub did not answer the lane read (rc $rc): ${out:0:200}"; return 2; }
  rep="$(spl_lane_phase_report_json <<<"$rows")" || { do_log "FATAL cannot read the hub's lane rows"; return 2; }
  if [[ "$fmt" == json ]]; then echo "$rep"; return 0; fi
  spl_lane_phase_report_table "$rep"
}

# spl_lane_phase_report_json: the hub's lane list on stdin -> {fleet, lanes,
# phases: [{phase, count, timed, p50_s, max_s}]}, every phase listed (count
# 0 too), in the order of the delivery flow, then any phase the hub sent
# that this list does not know. p50 is the lower median of the timed rows.
spl_lane_phase_report_json() {
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  jq -c --arg fleet "${LANE_FLEET:-}" --arg seat "^${SPL_ROLE_SEAT_RX}$" '
    def order: ["build", "wait-gate", "wait-review", "wait-go", "wait-land", "landed"];
    def lane: (.agent_id | test("^BOX-") | not)
      and (.agent_id | test($seat) | not)
      and ((.scope // "") | startswith("role ") | not);
    [.lanes[] | select((.state // "live") != "done" and lane) | {phase: (.phase // "build"), age: .phase_age_s}] as $ls
    | ([$ls[].phase] | unique) as $seen
    | (order + ($seen - order)) as $ph
    | {fleet: $fleet, lanes: ($ls | length),
       phases: [$ph[] as $p
         | [$ls[] | select(.phase == $p)] as $r
         | ([$r[].age | select(type == "number")] | sort) as $t
         | {phase: $p, count: ($r | length), timed: ($t | length),
            p50_s: (if ($t | length) > 0 then $t[(($t | length) - 1) / 2 | floor] else null end),
            max_s: (if ($t | length) > 0 then $t[-1] else null end)}]}'
}

# spl_lane_phase_report_table <report json>: one line per phase, times in
# minutes ("-": no row of that phase carries its time).
spl_lane_phase_report_table() {
  jq -r '
    def m: if . == null then "-" else ((. / 60 | floor | tostring) + "m") end;
    "lane phases, fleet \(.fleet): \(.lanes) open lane(s)",
    (["phase", "count", "p50", "max"] | @tsv),
    (.phases[] | [.phase, (.count | tostring), (.p50_s | m), (.max_s | m)] | @tsv)' <<<"$1" | column -t -s $'\t'
}
