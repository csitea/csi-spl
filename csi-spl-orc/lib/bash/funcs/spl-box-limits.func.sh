#!/bin/bash
#------------------------------------------------------------------------------
# A box's own placement limits (SPL-7875). lanes_per_core is one fleet-wide
# number, so a 32-core box with 30 GB of RAM could take 32 lanes; the load band
# judges CPU only; the disk guard reads one mount. do_spl_box_pick reads here
# what ONE box may take on top of the fleet rules; every key is optional and a
# box without one is judged as before:
#   max_lanes                 whole number: its live task lanes at most (the
#                             tighter of this and the per-core cap; review
#                             seats keep their bypass of both)
#   min_free_gb               its free-memory floor, GiB of its sample's
#                             mem_avail_kb: under it, or with no reading, it
#                             takes nothing, review seats included
#   disk_mounts               the mounts judged, EACH against the disk headroom
#                             mark, in place of the first of BOX_PICK_DISK_MOUNTS
#   review_seat_overflow_pct  its own overflow mark for review seats, % of its
#                             high; 0 = no review seats
#   min_idle_pct              its own CPU idle floor of the free-capacity rule
#                             (spl-box-room.func.sh, SPL-8333), over the room
#                             floors; judged only while that rule is on
# TWO SOURCES, the second wins per key:
#   - the cnf, env.box.pick.per_box.<box>.<key> (disk_mounts: a list);
#   - the private overlay's list section box_pick, for a box id the public repo
#     may not name: one item per box, "<box> <key>=<value> ..." (disk_mounts:
#     comma separated), put there by do_spl_private_overlay_merge.
# A BAD VALUE NEVER READS AS NO LIMIT: that box is {"bad": "<why>"} and is not
# picked. What cannot be tied to a box (per_box not a map, a section that does
# not parse, an item with no box id) is FATAL; no message prints an overlay item.
#------------------------------------------------------------------------------

# spl_box_limits CNF -> {"<box>": {max_lanes, min_free_gb, disk_mounts,
# review_seat_overflow_pct, min_idle_pct} | {bad}}, {} when no box has any.
spl_box_limits() {
  # in here, not at top level: the run loader then stubs this file (run-eager-files.tst.sh)
  declare -F spl_private_cnf_path >/dev/null ||
    source "$(dirname "${BASH_SOURCE[0]}")/../../../../csi-spl-iac/lib/bash/funcs/spl-private-cnf.func.sh"
  local pub items=""
  pub="$(yq -o=json -I=0 '.env.box.pick.per_box // {}' "$1" 2>/dev/null)" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$pub" ||
    { do_log "FATAL cnf env.box.pick.per_box must be a map of box id -> limits" >&2; return 1; }
  if [[ -s "$(spl_private_cnf_path)" ]]; then
    items="$(spl_private_list_strict box_pick)" ||
      { do_log "FATAL the private overlay's box_pick section does not read as a list: the per-box limits are unknown" >&2; return 1; }
  elif [[ "${SPL_PRIVATE_WARN:-1}" != 0 ]]; then
    do_log "WARN no private overlay ($(spl_private_cnf_path)): the per-box limits come from the cnf alone" >&2
  fi
  jq -nc --argjson pub "$pub" --arg items "$items" '
    def whole: type == "number" and . >= 0 and . == floor;
    def val($k): if $k == "disk_mounts" then split(",") else (tonumber? // .) end;
    def why:
      if type != "object" then "not a map"
      elif (keys - ["max_lanes", "min_free_gb", "disk_mounts", "review_seat_overflow_pct", "min_idle_pct"] | length) > 0 then "unknown key"
      elif has("max_lanes") and (.max_lanes | whole | not) then "max_lanes is not a whole number"
      elif has("min_free_gb") and (.min_free_gb | type == "number" and . >= 0 | not) then "min_free_gb is not a number"
      elif has("min_idle_pct") and (.min_idle_pct | type == "number" and . >= 0 and . <= 100 | not) then "min_idle_pct is not a number 0..100"
      elif has("review_seat_overflow_pct") and (.review_seat_overflow_pct | whole | not) then "review_seat_overflow_pct is not a whole number"
      elif has("disk_mounts") and (.disk_mounts | type == "array" and length > 0 and all(.[]; type == "string" and test("^/[^ ]*$")) | not) then "disk_mounts is not a list of mounts"
      else null end;
    [$items | split("\n")[] | select(test("[^ ]")) | [splits(" +") | select(length > 0)]
      | {(.[0]): ([.[1:][] | capture("^(?<k>[^=]*)(=(?<v>.*))?$") | {key: .k, value: ((.v // "") as $v | .k as $k | $v | val($k))}] | from_entries)}] as $priv
    | reduce $priv[] as $p ($pub; . * $p)
    | if all(keys[]; test("^[a-z0-9][a-z0-9-]{0,31}$")) then . else error("box id") end
    | map_values(why as $w | if $w == null then . else {bad: $w} end)' 2>/dev/null ||
    { do_log "FATAL a per-box limit names no valid box id (cnf env.box.pick.per_box, the private overlay's box_pick)" >&2; return 1; }
}
