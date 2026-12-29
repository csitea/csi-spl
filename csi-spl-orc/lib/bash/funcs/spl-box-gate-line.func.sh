#!/bin/bash
#------------------------------------------------------------------------------
# A new lane goes first to a box where few gates wait (SPL-9951, spec 157
# section 4.24). 2026-12-27T11:30Z to 12-29T04:19Z (n = 363 picks) one box was
# picked 179 times, 89 of them while 1 or more gate runs waited there for a
# slot, 51 while 2 or more did: the pick did not read that line.
#   - the box knows: spl_box_gate_line counts its live gate tickets;
#   - it tells the fleet: spl_lane_box_report puts gw=<n> in its BOX-0 row;
#   - do_spl_box_pick puts a box with cnf env.box.gate_line_max or more waiting
#     gates (no key or 0 = off) after the boxes with fewer. An ORDER, never a
#     hold: when no box with fewer can take the lane, the pick is as without
#     this rule. A box with no count (an older row) is not put back.
#------------------------------------------------------------------------------

# spl_box_gate_line: the gate runs waiting for a slot on THIS box, one number;
# "" when it cannot be read. A ticket (q-<seq>*, gate-slot.func.sh) whose owner
# is gone is not counted, and not removed: the next waiter does that. Under a
# test script the box's real slot dir is not read ("").
spl_box_gate_line() (
  real="${SPL_GATE_SLOT_REAL_DIR:-/var/tmp/csi-spl-gate-slots}" n=0
  dir="${SPL_GATE_SLOT_DIR:-$real}"
  # shellcheck source=../../../../csi-spl-iac/lib/bash/funcs/gate-slot.func.sh
  source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/gate-slot.func.sh" 2>/dev/null || return 0
  [[ "${dir%/}" == "${real%/}" || "$dir" -ef "$real" ]] && _gs_in_test && return 0
  [[ -e "$dir" ]] || { echo 0; return 0; } # no gate has run here yet
  [[ -r "$dir" && -x "$dir" ]] || return 0
  for f in "$dir"/q-[0-9]*; do
    _gs_holder_live "$(cat "$f" 2>/dev/null)" && n=$((n + 1))
  done
  echo "$n"
)

# spl_box_gate_line_from_rows CNF ROWS ROW_ID MAX_AGE_S HERE -> {"max": N, "n":
# {"<box>": waiting}}: each box's freshest BOX-0 row younger than MAX_AGE_S,
# HERE by its own live count. BOX_PICK_GATE_LINE_MAX overrides the cnf's max.
spl_box_gate_line_from_rows() {
  local max="${BOX_PICK_GATE_LINE_MAX-}" here=""
  [[ -n "$max" ]] || max="$(yq -r '.env.box.gate_line_max // 0' "$1" 2>/dev/null)"
  [[ "$max" =~ ^(0|[1-9][0-9]{0,3})$ ]] || { do_log "FATAL BOX_PICK_GATE_LINE_MAX / env.box.gate_line_max must be a whole number 0..9999, got '$max'" >&2; return 1; }
  [[ "$max" == 0 ]] || here="$(spl_box_gate_line)"
  jq -c --argjson max "$max" --arg id "$3" --argjson age "$4" --arg here "$5" --arg n "$here" '
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0 and .age_s < $age)]
    | group_by(.agent_box) | map(min_by(.age_s) | {key: .agent_box, value: ((.scope // "") | [capture("(^| )gw=(?<n>[0-9]{1,6})( |$)")][0].n)}
        | select(.value != null) | .value |= tonumber)
    | from_entries | if $here != "" and $n != "" then .[$here] = ($n | tonumber) else . end
    | {max: $max, n: .}' <<<"${2:-{\}}" 2>/dev/null || echo "{\"max\":0,\"n\":{}}"
}

# spl_box_gate_line_jq -> the jq defs do_spl_box_pick's decide uses; $g is
# spl_box_gate_line_from_rows' object, null = off.
#   gate_n($g; $b)   the box's waiting gates when at or over max, else null
#   gate_first($g; f)  f, the pick from a list of boxes, asked on the ones with
#                    a short line; when it finds none there, on all of them
#   gate_seg($g)     its BOX line's part
#   gate_after($g; $c)  the end of the pick line: the boxes of $c put back
spl_box_gate_line_jq() {
  printf '%s' '
    def gate_n($g; $b): if ($g.max // 0) > 0 and ($g.n[$b] // 0) >= $g.max then $g.n[$b] else null end;
    def gate_first($g; f): (map(select(gate_n($g; .box) == null)) | f) // f;
    def gate_seg($g): gate_n($g; .box) as $n | if $n == null then "" else "  gate line \($n) >= \($g.max): after the boxes with fewer" end;
    def gate_after($g; $c): if . == null or gate_n($g; .box) != null then "" else
      [$c[] | gate_n($g; .box) as $n | select($n != null) | "\(.box) gate line \($n)"] | if length == 0 then "" else "; put after it: \(join(", "))" end end;'
}
