#!/bin/bash
#------------------------------------------------------------------------------
# @description The list of every running agent on every box of the fleet, built
# @description by code, never by hand (SPL-9519; owner HUM-10, t1 587aedf5,
# @description msgs ef587468 "How they can miss 17 on deb" and 6769a975 "Codify
# @description this list creation"). On 2026-12-25 a pause order to all agents
# @description missed 17 on deb: the sender read the short lane map, which hid 24
# @description of deb's 29 rows behind its footer, as the whole fleet.
# @description One row per agent (<id>@<box>), the UNION of three sources:
# @description   windows  the agent windows of the box's tmux server (this box: its
# @description            panes; another box: the live= of its BOX-0 row)
# @description   procs    the running vendor CLI processes with an agent id (this
# @description            box: /proc; another box: pn= / px= / pw= of its BOX-0 row)
# @description   lanes    the lane map rows in state live or paused, of every age
# @description Each row: vendor, issue key, the lane's priority and where it came
# @description from (issue, topic or default; the hub's fleet-lanes view), the
# @description issue's own priority, branch, paused or not, and which of the
# @description three sources saw it. An agent one source only saw is flagged,
# @description never dropped. It never looks complete when it is not: a box
# @description whose reading is missing, too old or cut, a hub that did not
# @description answer, or a priority read that failed is named in an
# @description `INCOMPLETE:` line (json: complete false, failed [...]) and the
# @description exit is 2. A box with no reading and no lane row at all (a box
# @description name of the lease.conf rankings that runs nothing) is `absent`.
# @description Read only: it writes no row, sends nothing. An order to all
# @description agents takes its recipients from this list: do_spl_live_order.
# @param LIVE_AGENTS_FORMAT (optional) - table (default) or json; `--json` is the same as json
# @param LIVE_AGENTS_BOX_MAX_S (optional) - another box's BOX-0 row older than this did not answer, default 900 s (three box-stats ticks)
# @param LIVE_AGENTS_PRIO (optional) - 1 (default) reads the priorities from the hub's fleet-lanes view; 0 reads none (prio "-", not counted as a failure)
# @param LIVE_AGENTS_LANES_FILE (optional, tests) - a fleet-lanes answer ({"lanes":[...]}) read in place of the hub
# @param LANE_FLEET (optional) - the fleet, as do_spl_lane_map (default the dispatch lease.conf, as LANE_ENV, LANE_TENANT and LANE_DESK_BOX)
# @example ./run -a do_spl_live_agents
# @example ./run -a do_spl_live_agents --json
# @example LIVE_AGENTS_PRIO=0 LIVE_AGENTS_FORMAT=json ./run -a do_spl_live_agents
#------------------------------------------------------------------------------

do_spl_live_agents() {
  local fmt="${LIVE_AGENTS_FORMAT:-table}" out
  [[ " $* " == *" --json "* ]] && fmt=json
  [[ "$fmt" =~ ^(table|json)$ ]] || { do_log "FATAL LIVE_AGENTS_FORMAT must be table or json"; return 1; }
  out="$(spl_live_agents_doc)" || return 1
  if [[ "$fmt" == json ]]; then printf '%s\n' "$out"; else spl_live_agents_table "$out"; fi
  [[ "$(jq -r .complete <<<"$out")" == true ]] || return 2
}

# The whole list as one JSON document: {fleet, here, hub, complete, failed,
# boxes, agents}. Fails only when nothing could be read (no init, a merge or
# jq error); a missing source is in failed, never a failure here.
spl_live_agents_doc() {
  local rows hub_json="" win proc boxes agents
  # sourced on the first call, never at load time: no eager file (run-eager-files.tst.sh)
  declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
  spl_lane_init || return 1
  if [[ "$LANE_MODE" == hub ]]; then
    if spl_lane_hub_read; then LANE_HUB_STATE=ok hub_json="$LANE_HUB_JSON"; else LANE_HUB_STATE=unreachable; fi
  fi
  win="$(spl_lane_live_here)"
  proc="$(spl_lane_procs_here)"
  rows="$(spl_lane_merge "${hub_json:-{\"lanes\":[]\}}" "$(spl_lane_local_rows)" "$win")" || { do_log "FATAL cannot merge the lane rows"; return 1; }
  boxes="$(spl_live_agents_boxes "$rows" "$win" "$proc")" || return 1
  spl_live_agents_prio
  agents="$(spl_live_agents_join "$rows" "$boxes" "$LIVE_PRIO_JSON")" || return 1
  jq -c -n --arg f "${LANE_FLEET:-}" --arg here "$LANE_BOX" --arg h "$LANE_HUB_STATE" --arg hw "${LANE_HUB_WHY:-}" \
    --arg pw "$LIVE_PRIO_WHY" --argjson boxes "$boxes" --argjson agents "$agents" '
    ([$boxes[] | . as $b | ("windows", "procs") as $s | select($b[$s] == "unread" or $b[$s] == "cut")
       | "\($b.box): \($s) \($b[$s]) (\($b.why))"]
     + (if $h == "unreachable" then ["hub: lanes unread, the hub did not answer (\($hw)); only this box worktrees are in"] else [] end)
     + (if $pw != "" and $pw != "off" then ["priorities: \($pw)"] else [] end)) as $failed
    | {fleet: $f, here: $here, hub: $h, complete: ($failed | length == 0), failed: $failed,
       boxes: [$boxes[] | del(.win_ids, .proc_ids)], agents: $agents}'
}

# Each box's window and process reading, as a JSON array of {box, here, age_s,
# windows, procs, win_ids, proc_ids, why}; windows / procs: ok, unread, cut or
# absent. The boxes: this one, the lease.conf rankings, every box with a BOX-0
# row and every box an open lane row names.
spl_live_agents_boxes() {  # ROWS WIN_HERE PROC_HERE (JSON arrays or null)
  local f="${SPOOL_ROOT:-/var/spool-hub}/dispatch/lease.conf" conf="" max="${LIVE_AGENTS_BOX_MAX_S:-900}"
  [[ "$max" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL LIVE_AGENTS_BOX_MAX_S must be whole seconds, got '$max'"; return 1; }
  [[ -r "$f" ]] && conf="$(sed -n 's/^LEASE_PRIORITY[A-Z_]*=\([a-z0-9,-]*\)$/\1/p' "$f" | tr ',' '\n')"
  jq -c --arg here "$LANE_BOX" --argjson win "${2:-null}" --argjson proc "${3:-null}" --arg conf "$conf" \
    --arg brid "$LANE_BOX_ROW_ID" --argjson max "$max" "$(spl_live_agents_boxes_jq)" <<<"$1"
}

spl_live_agents_boxes_jq() {
  printf '%s' '
    def field($k): [capture("(^| )" + $k + "=(?<v>[^ ]*)")][0].v;
    def ids($s; $k): $s | (field($k) // "") | split(",") | map(select(length > 0));
    def unread($b; $age; $why): {box: $b, here: false, age_s: $age, windows: "unread", procs: "unread", win_ids: [], proc_ids: [], why: $why};
    [.[] | select(.agent_id == $brid and .state == "live")] as $reps
    | [.[] | select(.agent_id != $brid and (.state == "live" or .state == "paused")) | .agent_box] as $lanebox
    | ([$here] + ($conf | split("\n")) + [$reps[].agent_box] + $lanebox | map(select(test("^[a-z0-9][a-z0-9-]{0,31}$")))) as $all
    | reduce $all[] as $b ([]; if index($b) then . else . + [$b] end)
    | map(. as $b
      | if $b == $here then
          {box: $b, here: true, age_s: 0,
           windows: (if $win == null then "unread" else "ok" end), win_ids: ($win // []),
           procs: (if $proc == null then "unread" else "ok" end), proc_ids: ($proc // []),
           why: ([if $win == null then "tmux not readable" else empty end,
                  if $proc == null then "the process table was not read" else empty end] | join("; "))}
        else
          ([$reps[] | select(.agent_box == $b and .age_s >= 0)] | sort_by(.age_s) | first) as $rep
          | if $rep == null and ($lanebox | index($b)) == null then
              unread($b; -1; "no box reading and no lane row: no agent box") | .windows = "absent" | .procs = "absent"
            elif $rep == null then unread($b; -1; "no BOX-0 row: the box never reported its windows")
            elif $rep.age_s >= $max then unread($b; $rep.age_s; "its BOX-0 row is \($rep.age_s) s old, limit \($max) s: the box did not answer")
            else
              ($rep.scope // "") as $s | ids($s; "live") as $w | ($s | field("pn")) as $pn
              | ((($w - ids($s; "pw")) + ids($s; "px")) | unique) as $p | ($s | length >= 500) as $cut
              | {box: $b, here: false, age_s: $rep.age_s,
                 windows: (if $cut then "cut" else "ok" end), win_ids: $w,
                 procs: (if $pn == null then "unread" elif $cut or (($pn | tonumber? // -1) != ($p | length)) then "cut" else "ok" end),
                 proc_ids: (if $pn == null then [] else $p end),
                 why: ([if $cut then "its BOX-0 row is at the 500-char cut: ids may be missing" else empty end,
                        if $pn == null then "its BOX-0 row has no pn=: the box runs code from before SPL-9519" else empty end] | join("; "))}
            end
        end)'
}

# The priorities from the hub's fleet-lanes view (spec 153 3.14: the lane's
# priority and its source; each issue's own) into LIVE_PRIO_JSON (the view's
# lanes, or null), and LIVE_PRIO_WHY: "" read, "off" not asked, else why not.
spl_live_agents_prio() {
  LIVE_PRIO_JSON=null LIVE_PRIO_WHY=""
  if [[ "${LIVE_AGENTS_PRIO:-1}" == 0 ]]; then LIVE_PRIO_WHY=off; return 0; fi
  if [[ -n "${LIVE_AGENTS_LANES_FILE:-}" ]]; then
    LIVE_PRIO_JSON="$(jq -c '.lanes | if type == "array" then . else null end' "$LIVE_AGENTS_LANES_FILE" 2>/dev/null)"
    [[ -n "$LIVE_PRIO_JSON" && "$LIVE_PRIO_JSON" != null ]] || { LIVE_PRIO_JSON=null LIVE_PRIO_WHY="no lane list in $LIVE_AGENTS_LANES_FILE"; }
    return 0
  fi
  local env="${LANE_ENV:-}"
  [[ "$env" =~ ^(dev|prd)$ ]] || { LIVE_PRIO_WHY="no hub env (LANE_ENV '$env'): the fleet-lanes view was not read"; return 0; }
  if ! { ENV="$env" do_spl_cloud_cnf && spl_hub_operator_url && do_gcp_pin_account "$SPL_CNF"; } >&2; then
    LIVE_PRIO_WHY="the $env hub's operator door could not be set up"; return 0
  fi
  if ! spl_hub_operator_call GET /v1/operator/fleet-lanes >&2 || [[ "${SPL_HUB_OP_STATUS:-}" != 200 ]]; then
    LIVE_PRIO_WHY="GET /v1/operator/fleet-lanes answered ${SPL_HUB_OP_STATUS:-no HTTP response}"; return 0
  fi
  LIVE_PRIO_JSON="$(jq -c '.lanes | if type == "array" then . else null end' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"
  [[ -n "$LIVE_PRIO_JSON" && "$LIVE_PRIO_JSON" != null ]] || { LIVE_PRIO_JSON=null LIVE_PRIO_WHY="the fleet-lanes answer has no lane list"; }
}

# One row per <id>@<box> seen by any source of BOXES or an open lane row of
# ROWS (live or paused, any age), joined with its lane row and its fleet-lanes
# row (PRIO, or null).
spl_live_agents_join() {  # ROWS BOXES PRIO
  declare -F spl_is_role_seat >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../features/spawn-agents/lib/spool-env.inc.sh"
  jq -c --argjson boxes "$2" --argjson prio "${3:-null}" --arg brid "$LANE_BOX_ROW_ID" \
    --arg idrx "^${SPOOL_AGENT_ID_NEW_RX}$" --arg seat "^${SPL_ROLE_SEAT_RX}$" "$(spl_live_agents_join_jq)" <<<"$1"
}

spl_live_agents_join_jq() {
  printf '%s' '
    def key: "\(.agent_id)@\(.agent_box)";
    def vendor: {c: "claude", g: "grok", a: "agy", q: "qwen", m: "mistral", o: "codex", u: "cursor"}[.[0:1]] // "?";
    ([.[] | select(.agent_id != $brid and (.state == "live" or .state == "paused") and (.agent_id | test($idrx)))]
      | group_by(key) | map(sort_by(if .age_s < 0 then 1e12 else .age_s end) | first)) as $lanes
    | ($lanes | map({key: key, value: .}) | from_entries) as $lk
    | (($prio // []) | map(select(.agent_id != null and .agent_box != null) | {key: key, value: .}) | from_entries) as $pk
    | ($boxes | map({key: .box, value: .}) | from_entries) as $bk
    | [ ($boxes[] | .box as $b | (.win_ids[] | {k: "\(.)@\($b)", s: "windows"}), (.proc_ids[] | {k: "\(.)@\($b)", s: "procs"})),
        ($lanes[] | {k: key, s: "lanes"}) ]
    | group_by(.k)
    | map(.[0].k as $k | [.[].s] as $s | ($k | split("@")) as [$id, $box] | ($lk[$k] // {}) as $r | ($pk[$k] // {}) as $v
        | (["windows", "procs", "lanes"] | map(. as $x | select($s | index($x) != null))) as $seen
        | ([("windows", "procs") | select(($bk[$box][.] // "unread") != "ok")]) as $blind
        | {agent: $k, agent_id: $id, box: $box, vendor: ($id | vendor), role_seat: ($id | test($seat)),
           issue: ($r.issue_key // ""), topic: ($r.topic // ""), branch: ($r.branch // ""),
           state: ($r.state // $v.state // "-"), paused: (($r.state // $v.state // "") == "paused"),
           prio: ($v.priority // null), prio_src: ($v.priority_source // ""),
           issue_prio: ([($v.issues // [])[] | .priority // empty] | min),
           seen: $seen,
           flag: (if ($seen | length) > 1 then ""
                  else "\($seen[0]) only" + (if ($blind | length) > 0 then " (\($blind | join(", ")) of \($box) unread)" else "" end) end)})
    | sort_by(.box, .agent_id)'
}

# The table: one BOX line per box, one row per agent, then the count, and the
# INCOMPLETE line (to stderr too) when any box or source is missing.
spl_live_agents_table() {  # DOC
  jq -r '.boxes[] | "BOX \(.box)\(if .here then " (here)" else "" end): windows \(.windows), procs \(.procs)\(
    if .age_s > 0 then ", read \(.age_s) s ago" else "" end)\(if .why != "" then " - \(.why)" else "" end)"' <<<"$1"
  jq -r '
    (["AGENT@BOX", "VENDOR", "ISSUE", "PRIO", "ISSUE_PRIO", "STATE", "BRANCH", "SEEN", "FLAG"] | @tsv),
    (.agents[] | [.agent, .vendor, (if .issue == "" then "-" else .issue end),
       (if .prio == null then "-" else "\(.prio) \(.prio_src)" end), (.issue_prio // "-" | tostring),
       (.state + (if .paused then " PAUSED" else "" end)), (if .branch == "" then "-" else .branch[0:40] end),
       (.seen | join("+")), (if .flag == "" then "-" else .flag end)] | @tsv)' <<<"$1" | column -t -s $'\t'
  jq -r '"\(.agents | length) agents on \([.boxes[] | select(.windows != "absent")] | length) boxes, \([.agents[] | select(.flag != "")] | length) seen by one source only"' <<<"$1"
  jq -r 'if .complete then empty else "INCOMPLETE: \(.failed | join("; "))" end' <<<"$1"
}
