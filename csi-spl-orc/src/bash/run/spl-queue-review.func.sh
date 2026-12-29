#!/bin/bash
#------------------------------------------------------------------------------
# @description The review of the job queue as a program (SPL-9998, spec 157
# @description J4.1), read-only: it prints a report and the text of ONE poll
# @description form, one K/S/X question per job that cannot start by itself. It
# @description sends nothing and changes no row; the 2-hourly tick is J4.2.
# @description A queued row older than QUEUE_REVIEW_HOURS is followed along its
# @description After: chain to the first job that is stuck: its discussion is
# @description paused, its issue is on hold, it names no launcher, no machine may
# @description run it, its vendor is switched off with no end date (a review seat
# @description moves to the next vendor by itself), a circle, or it waits on work
# @description that no agent and no queued row does. That job gets the question,
# @description once, with the number of old rows behind it. A row that waits its
# @description turn, for room, for a time or for a running job is only counted.
# @description Nothing stuck: stdout stays empty, one INFO line on stderr says
# @description why. A read that fails: one FATAL line, exit 1, no half review.
# @param QUEUE_REVIEW_HOURS (optional) - rows longer in line than this, default 4
# @param QUEUE_REVIEW_KINDS_CMD SPAWN_AFTER_LANES_CMD SPAWN_FILL_ISSUES_CMD (optional, tests) - print the vendor switches / the lane map / the issue list JSON
# @param ASKS_FLEET ASKS_ENV ASKS_TENANT ASKS_DESK_BOX ASKS_HUB_CMD (optional) - as do_spl_asks_open
# @example ./run -a do_spl_queue_review
# @example QUEUE_REVIEW_HOURS=8 ./run -a do_spl_queue_review
#------------------------------------------------------------------------------
do_spl_queue_review() {
  # shellcheck disable=SC2034 # SPAWN_AFTER_READONLY is read by the After: helpers
  local h="${QUEUE_REVIEW_HOURS:-4}" d i old nb out="" rc=0 bad="" SPAWN_AFTER_READONLY=1
  local -a pids=() what=("the lane map" "the issues" "the vendor switches")
  [[ "$h" =~ ^(0|[1-9][0-9]{0,3})$ ]] || { do_log "FATAL QUEUE_REVIEW_HOURS must be a number of hours, got '$h'" >&2; return 1; }
  spl_spawn_q_init >&2 || return 1
  spl_spawn_q_place_load
  declare -F spl_spawn_after_lanes >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  declare -F spl_spawn_fill_issues >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-fill.func.sh"
  declare -F spl_ww_ask_held_r >/dev/null || source "$PROJ_PATH/src/bash/run/spl-work-windows.func.sh"
  declare -F spl_spawn_qg_waits >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-queue-graph.func.sh"
  spl_spawn_after_li
  d="$(mktemp -d)" || return 1
  spl_spawn_q_rows >"$d/q" 2>/dev/null || { rm -rf "$d"; do_log "FATAL queue-review: no answer from the queue: no review" >&2; return 1; }
  old="$(jq --argjson h "$h" '[.[] | select(.state == "queued" and (.wait_s // 0) > $h * 3600)] | length' "$d/q")"
  if [[ "$old" == 0 ]]; then
    rm -rf "$d"; do_log "INFO queue-review: no job is in line longer than $h h, nothing to ask" >&2; return 0
  fi
  SPAWN_AFTER_LANES_MIN=0 spl_spawn_after_lanes >"$d/0" 2>/dev/null & pids+=($!)
  SPAWN_FILL_STATUS=eval,todo,wip,blocked,onhold,qas spl_spawn_fill_issues >"$d/1" 2>/dev/null & pids+=($!)
  _spl_qr_kinds >"$d/2" 2>/dev/null & pids+=($!)
  # in this shell: a pause read that failed leaves its mark in SPL_SPAWN_PAUSED_MEMO (the graph counts it as live)
  spl_spawn_qg_waits "$(cat "$d/q")" >"$d/3" 2>/dev/null || bad="the After: lines"
  [[ -z "${SPL_SPAWN_PAUSED_MEMO[@down]+x}${SPL_SPAWN_PAUSED_MEMO[@batch]+x}" ]] || bad+="${bad:+, }the paused discussions"
  for i in 0 1 2; do
    wait "${pids[i]}" && jq -e '(.lanes // .result.issues // .agent_kinds_off) | type == "array"' "$d/$i" >/dev/null 2>&1 || bad+="${bad:+, }${what[i]}"
  done
  if [[ -z "$bad" ]]; then
    nb="$(jq -n --argjson h "$h" --rawfile waits "$d/3" --slurpfile q "$d/q" '[$waits | split("\n")[] | split("\u001f") | select(.[5] == "brief not on this box") | .[0]] as $n | [$q[0][] | select(.state == "queued" and (.wait_s // 0) > $h * 3600) | .ask_id as $a | select(any($n[]; . == $a))] | length')" || rc=1
    out="$(jq -n -r --argjson h "$h" --argjson now "$(date +%s)" --rawfile waits "$d/3" --arg secret "$(_spl_qr_secret "$d/q")" --slurpfile q "$d/q" --slurpfile l "$d/0" --slurpfile s "$d/1" --slurpfile k "$d/2" \
      "$(spl_spawn_place_review_row_jq) $(_spl_qr_stuck_jq) $(_spl_qr_text_jq)")" || rc=1
  fi
  rm -rf "$d"
  [[ -z "$bad" ]] || { do_log "FATAL queue-review: no answer from $bad: no review" >&2; return 1; }
  (( rc == 0 )) || { do_log "FATAL queue-review: the rows read could not be reviewed" >&2; return 1; }
  [[ -n "$out" ]] || { do_log "INFO queue-review: $old job(s) in line longer than $h h, $([[ "$nb" == 0 ]] && echo "each one starts" || echo "$nb with no brief on this box could not be checked, the others each start") by itself, nothing to ask" >&2; return 0; }
  printf '%s\n' "$out"
}

# The hub's vendor switches and pauses (`spool fleet-load get`).
_spl_qr_kinds() {
  # shellcheck disable=SC2086 # a command line, split on purpose
  if [[ -n "${QUEUE_REVIEW_KINDS_CMD:-}" ]]; then $QUEUE_REVIEW_KINDS_CMD; else spl_lane_spool fleet-load get; fi
}

# The ask ids of the rows in FILE whose brief is secret-class work, one a line:
# agy is never proposed for them (the data rule).
_spl_qr_secret() {  # FILE
  local id slug REPLY
  while IFS=$'\t' read -r id slug; do
    spl_spawn_place_brief_r "$slug"
    [[ -z "$REPLY" ]] || ! grep -qE '^Kind: *(secret|orchestration)' "$REPLY" || echo "$id"
  done < <(jq -r '.[] | [.ask_id, (.placement // "" | sub("^[^:]*:"; ""))] | @tsv' "$1")
}

# jq: root = {h: the stuck row's ask id, why}, or null for a row that moves.
_spl_qr_stuck_jq() {
  cat <<'JQ'
  ($s[0].result.issues | map({key: .key, value: .}) | from_entries) as $I
  | ($waits | split("\n") | map(select(. != "") | split("\u001f") | {key: .[0], value: .}) | from_entries) as $W
  | $k[0].agent_kinds_off as $off
  | ($off + ($k[0].agent_kinds_paused // {} | keys) + [$k[0].agent_kind_box_pauses // {} | to_entries[] | select(.value != {}) | .key]) as $out
  | [$l[0].lanes[] | select(.state == "live")] as $L
  | [$q[0][] | $W[.ask_id] as $w | {id: .ask_id, key: (.issue_key // ""), slug: $w[1], tk: $w[2], ts: $w[3], rk: $w[4], why: $w[5],
      pos: (.position // 0), age: (.wait_s // 0), place: (.placement // "-"), hold: (.hold_reason // "" | gsub("[|\\s]+"; " ") | .[0:160]),
      until: ((.hold_reason // "" | capture("until (?<u>[0-9-]+T[0-9:]+Z)") | .u) // ""),
      v: (.placement // "" | split(":")[0]), seat: seatrow, moving: (.state != "queued")}] as $R
  | def own: if .why == "its discussion is paused" then "Its discussion is paused"
      elif $I[.key].status == "onhold" then "Its issue is on hold"
      elif .why | startswith("has no launcher name") then "It names no launcher, so no machine can start it"
      elif .why == "held by the placer, workspace box rule" then "The machine it is tied to may not run it"
      elif .why == "held by the placer, silent box" then "The machine it is held for does not answer"
      elif .why == "held by the placer, disk" then "The machine it is held for is over its disk mark"
      elif .why == "held by the placer, box cordoned" and (.until == "" or (try (.until | fromdateiso8601) catch 1e18) > $now + 14400) then "The machine it is held for is cordoned \(if .until == "" then "with no end" else "until \(.until)" end)"
      elif (.v as $v | $off | index($v)) and (.seat | not) then "Its vendor \(.v) is switched off" else null end;
  def target: if .tk != "" then .tk else .rk end;
  def dead: target as $t | "It waits on \(if $t != "" then $t else .ts end), "
    + (if $t == "" or $I[$t] == null then "which has not landed and is no open issue" elif $I[$t].status == "onhold" then "which is on hold"
       else "which has not landed, and no agent works on it" end);
  # who does the work a row waits on: "live", or the rows that do it ([] = nobody)
  def nexts: . as $r | target as $t | [$R[] | select(.id != $r.id and $r.ts != "" and .slug == $r.ts)] as $named
    | if $named != [] then $named
      elif any($L[]; ($t != "" and .issue_key == $t) or ($r.ts != "" and (.branch // "" | endswith("-" + $r.ts)))) then "live"
      else [$R[] | select(.id != $r.id and $t != "" and .key == $t and .tk + .ts != $r.tk + $r.ts)] end;
  def root($seen): .id as $id | if .moving then null
    elif own then {h: $id, why: own}
    elif .tk + .ts == "" then null
    elif $seen | index($id) then $seen[($seen | index($id)):] as $ring | [$R[] | select(.id as $i | $ring | index($i))]
      | {h: .[0].id, why: "It waits in a circle with \(.[1:] | map(if .key != "" then .key else .slug end) | join(", "))"}
    else dead as $dead | nexts | if . == "live" then null elif . == [] then {h: $id, why: $dead}
      else map([root($seen + [$id])]) | if any(.[]; . == [null]) then null else .[0][0] end end end;
JQ
}

# jq: the report and the form; nothing when no old row is stuck.
_spl_qr_text_jq() {
  cat <<'JQ'
  def dur: if . < 172800 then "\(. / 3600 | floor) h" else "\(. / 86400 | floor) days" end;
  def title: $I[.key].title // .slug // "" | sub("^(Lane|Seat) brief: *"; "") | gsub("[`\\s]+"; " ") | if length > 90 then .[0:87] + "..." else . end;
  [$R[] | select((.moving | not) and .age > $h * 3600)] as $old
  | [$old[] | .id as $r | root([]) | values | . + {r: $r}] | group_by(.h)
  | map(.[0] as $g | ($R[] | select(.id == $g.h)) + {stuck: $g.why, behind: (map(select(.r != $g.h)) | length)}) | sort_by(.pos) | select(. != [])
  | ([$old[] | select(.why == "brief not on this box" and root([]) == null)] | length) as $nb
  | "In line longer than \($h) h: \($old | length). Stuck, one question each: \(length).\(if $nb > 0 then " Not checked, their brief is not on this box: \($nb)." else "" end) The others wait their turn or wait behind one of these.", "",
    "| ask | in line | placement | behind it | why it is stuck | last reading |", "|---|---|---|---|---|---|",
    (.[] | "| \(.id[0:8]) | \(.age | dur) | \(.place) | \(.behind) | \(.stuck) | \(if .hold == "" then "-" else .hold end) |"), "", "```poll",
    (.[] | .id as $r | "\(if .key != "" then .key else .slug end) (\($r[0:8])), \(title): in line \(.age | dur)\(if .behind > 0 then ", \(.behind) more behind it" else "" end). \(.stuck).", "(K) Keep waiting",
      (if .stuck | endswith("is switched off") then ["agy", "grok", "claude"] - $out - (if ($secret | split("\n") | index($r)) then ["agy"] else [] end)
         | if . == [] then empty else "(S) Start now with \(.[0])" end else "(S) Start now" end),
      "(X) Drop the job"), "```"
JQ
}
