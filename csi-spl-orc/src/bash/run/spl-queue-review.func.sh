#!/bin/bash
#------------------------------------------------------------------------------
# @description The job queue review (SPL-9998, spec 157 J4.1), read-only: a report and the text of
# @description ONE poll form, one K/S/X question per job that cannot start by itself, printed, never sent.
# @description A queued row older than QUEUE_REVIEW_HOURS is followed along its After: chain to the first
# @description stuck job: paused discussion, issue on hold, no launcher, no machine may run it, its machine
# @description silent, over its disk mark or cordoned > 4 h more (the cordon's own end), vendor off with
# @description no end date, a circle, or work nobody does. Nothing stuck: empty stdout, one INFO line.
# @description A read that fails: one FATAL line, exit 1, no review.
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
  declare -F spl_box_cordon_fleet >/dev/null || source "$PROJ_PATH/src/bash/run/spl-box-cordon.func.sh"
  declare -F _spl_qr_stuck_jq >/dev/null || source "$PROJ_PATH/src/bash/run/spl-queue-review-jq.func.sh"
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
    _spl_qr_cordons "$d/0" >"$d/c" && _spl_qr_hold_boxes "$d/q" >"$d/b" || rc=1
    nb="$(jq -n --argjson h "$h" --rawfile waits "$d/3" --slurpfile q "$d/q" '[$waits | split("\n")[] | split("\u001f") | select(.[5] == "brief not on this box") | .[0]] as $n | [$q[0][] | select(.state == "queued" and (.wait_s // 0) > $h * 3600) | .ask_id as $a | select(any($n[]; . == $a))] | length')" || rc=1
    (( rc == 1 )) || out="$(jq -n -r --argjson h "$h" --argjson now "$(date +%s)" --rawfile waits "$d/3" --arg secret "$(_spl_qr_secret "$d/q")" --slurpfile q "$d/q" --slurpfile l "$d/0" --slurpfile s "$d/1" --slurpfile k "$d/2" \
      --slurpfile C "$d/c" --slurpfile hb "$d/b" "$(spl_spawn_place_review_row_jq) $(_spl_qr_stuck_jq) $(_spl_qr_text_jq)")" || rc=1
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

# The live cordons {"<box>": until_epoch} as the box picker reads them (spl_box_cordon_fleet):
# this box's markers and the cordon= the other boxes published, from the lane map FILE's .load.
_spl_qr_cordons() {  # FILE
  local here rows
  here="$(jq -r '[.load[]? | select(.here) | .box][0] // ""' "$1")" &&
    rows="$(jq -c '{lanes: [.load[]? | select(.here | not) | {agent_id: "BOX-0", state: "live", agent_box: .box, age_s: 0,
      scope: ("cordon=" + (.cordon // {} | to_entries | map("\(.key):\(.value)") | join(",")))}]}' "$1")" || return 1
  spl_box_cordon_fleet "$rows" "${LANE_BOX_ROW_ID:-BOX-0}" "$here"
}

# {"<ask id>": "<box>"} for the rows of FILE whose cordon hold names one box (spl_box_hold_box_r).
_spl_qr_hold_boxes() {  # FILE
  local id hr out="{}" REPLY
  while IFS=$'\x1f' read -r id hr; do
    spl_box_hold_box_r "$hr"
    [[ -z "$REPLY" ]] || out="$(jq -c --arg a "$id" --arg b "$REPLY" '. + {($a): $b}' <<<"$out")" || return 1
  done < <(jq -r '.[] | select(.hold_reason // "" | test("CORDONED")) | [.ask_id, (.hold_reason | gsub("[\u001f\n]"; " "))] | join("\u001f")' "$1")
  printf '%s\n' "$out"
}

# The ask ids of the rows in FILE whose brief is secret-class work: never agy for them (the data rule).
_spl_qr_secret() {  # FILE
  local id slug REPLY
  while IFS=$'\t' read -r id slug; do
    spl_spawn_place_brief_r "$slug"
    [[ -z "$REPLY" ]] || ! grep -qE '^Kind: *(secret|orchestration)' "$REPLY" || echo "$id"
  done < <(jq -r '.[] | [.ask_id, (.placement // "" | sub("^[^:]*:"; ""))] | @tsv' "$1")
}
