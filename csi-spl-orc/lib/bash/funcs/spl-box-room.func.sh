#!/bin/bash
#------------------------------------------------------------------------------
# A box's free capacity decides whether it takes one more lane (SPL-8333, spec
# 206 F4, owner HUM-10 poll f60b3046 answer A, msg 160688ee). 2026-12-16/17:
# one box took 34 of 34 placements in 24 h at CPU idle < 10 % (p50 0.8 %)
# while another sat at 69 % idle; the working limit was a fixed lane count.
# With the switch on, do_spl_box_pick reads each box's latest box_stats sample:
#   min_idle_pct      its CPU idle (100 - cpu_pct) at least this, else NO ROOM
#   min_avail_gb      its MemAvailable (mem_avail_kb) at least this many GiB
#   psi_cpu_some_max  its PSI cpu "some" avg60 at most this (0 = not judged);
#   psi_mem_some_max  the same for memory. Judged only when the sample carries
#                     psi_cpu_some_avg60 / psi_mem_some_avg60 (none does yet)
# The idle is 100 - cpu_pct (SPL-8700). cpu_pct is the CPU busy share since
# the box's previous box-stats sample (hubclient box_cpu_state.go), over the
# cores the sampler may run on, the same cores its cpus counts: on a box whose
# agents are capped to fewer cores (32 capped to 25) the 7 others are not
# counted (deb blocker 174f5e35). Until SPL-8700 the idle was also capped by
# 100 - load5 * 100 / cpus; load5 counts runnable and D-state tasks, not CPU
# time, and read a box with 46-56 % live idle as 0 % (load5 15.93 on 16).
# The CPU figure decides, not the load (SPL-9353, spec 157 section 4.7): a box
# whose idle is at or over its floor is not skipped for its load overflow mark,
# and its line says "LOAD NOT JUDGED". The load still decides for a sample with
# no cpu_pct or one older than cpu_max_age_s (SPL_ROOM_CPU_MAX_S, 900: 3
# sample ticks), which is read as none; for a review seat on a box under its
# idle floor; for a review seat on a box with its own review_seat_overflow_pct;
# and for a box something else holds (HW THROTTLE / HOLD, MEM, LIMITS).
# Of the boxes with room the one with the most CPU idle is picked; for a box
# whose sample has a cpu_pct the per-core lane cap (lanes_per_core) is not the
# limit any more, and its hard cap is room max_lanes (per box, else fleet),
# else pick max_lanes. A sample with no cpu_pct (the bash collector's fallback,
# spl_lane_box_sample) has no idle: that box keeps the old limits, the per-core
# cap and pick max_lanes, and the band order (R7 W1). No mem_avail_kb: the
# memory floor is not judged. Review seats keep their bypass, as they do of the
# lane caps, except on a box that sets its own min_idle_pct (room per_box, or
# its per-box limits): there every room floor holds a review seat too (a box's
# heat limit is absolute; c-003 2594db14, SPL-8333 r4). A box's own min_idle_pct in its per-box limits (cnf
# env.box.pick.per_box, or the private overlay's box_pick section for a box the
# public repo may not name: spl-box-limits.func.sh) wins over the room floors.
# cnf env.box.pick.room: {enabled, min_idle_pct, min_avail_gb,
# psi_cpu_some_max, psi_mem_some_max, max_lanes, per_box: {<box>: {any of the
# five}}};
# BOX_PICK_ROOM (1|0) overrides enabled. Off or no key: the pick is today's,
# byte for byte (spl-box-pick-room.tst.sh proves it).
#------------------------------------------------------------------------------

# spl_box_room CNF -> "null" (off) or {"min_idle_pct", "min_avail_gb",
# "psi_cpu_some_max", "psi_mem_some_max", "max_lanes"?, "per_box": {...}}. A bad value is
# FATAL, never read as no floor.
spl_box_room() {
  local r on="${BOX_PICK_ROOM-}"
  r="$(yq -o=json -I=0 '.env.box.pick.room // {}' "$1" 2>/dev/null)" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$r" ||
    { do_log "FATAL cnf env.box.pick.room must be a map" >&2; return 1; }
  [[ -n "$on" ]] || on="$(jq -r 'if .enabled == true then 1 else 0 end' <<<"$r")"
  [[ "$on" =~ ^[01]$ ]] || { do_log "FATAL BOX_PICK_ROOM must be 1 or 0, got '$on'" >&2; return 1; }
  [[ "$on" == 1 ]] || { echo null; return 0; }
  jq -c --argjson age "${SPL_ROOM_CPU_MAX_S:-900}" '
    def bad: [to_entries[] | select((.key | IN("min_idle_pct", "min_avail_gb", "psi_cpu_some_max", "psi_mem_some_max", "max_lanes") | not)
      or (.value | type == "number" and . >= 0 | not) or (.key == "max_lanes" and (.value | type == "number" and . >= 1 and . == floor | not))) | .key];
    ({min_idle_pct: (.min_idle_pct // 15), min_avail_gb: (.min_avail_gb // 8),
      psi_cpu_some_max: (.psi_cpu_some_max // 0), psi_mem_some_max: (.psi_mem_some_max // 0), per_box: (.per_box // {})}
     + if has("max_lanes") then {max_lanes} else {} end) as $o
    | if ($o.per_box | type) != "object" then error("per_box")
      elif ([($o | del(.per_box) | bad[]), ($o.per_box[] | if type == "object" then bad[] else "per_box" end)] | length) > 0
      then error("floor") else $o + {cpu_max_age_s: $age} end' <<<"$r" 2>/dev/null ||
    { do_log "FATAL cnf env.box.pick.room: a floor is not a non-negative number, max_lanes not a whole number >= 1, or per_box is not a map of box -> floors" >&2; return 1; }
}

# spl_box_room_jq -> the jq defs do_spl_box_pick's decide uses; $rm is
# spl_box_room's object or null (off: room_mark and room_seg change nothing).
#   room_cpu($rm; $r)              the sample's cpu_pct, null when it is missing, old
#                                  or its time does not read
#   room_cap($rm; $lc; $b; $r; $max)  the lane cap of a box row: lane_cap as
#                                  before when off or the sample has no
#                                  cpu_pct, else no per-core cap and room
#                                  max_lanes // $max as the box cap
#   room_mark($rm; $seat; $b; $r; $o)  on a box row ($o its own limits): idle and gb from its sample
#                                  $r, rwhy (the floors it is under), noroom
#                                  (not for a review seat, unless the box sets
#                                  its own min_idle_pct), floor; cpufree: past
#                                  its load mark with free CPU, so not cpuover
#   room_seg($rm)                  its line's "idle N% mem G GB  NO ROOM (...)"
#   room_pick($rm)                 on the pickable rows: the most idle, why "room"
#   room_hold($seen), room_why     the hold line and the pick line
spl_box_room_jq() {
  printf '%s' '
    def gbs: if . == null then "unknown" else "\(. * 10 | floor / 10) GB" end;
    def ipct: if . < 0 then 0 else floor end;
    def room_cpu($rm; $r):
      ($r.at // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null) as $t # TZ=UTC jq
      | if $t == null or now - $t > $rm.cpu_max_age_s then null else $r.cpu_pct end;
    def room_cap($rm; $lc; $b; $r; $max):
      if $rm == null or room_cpu($rm; $r) == null then lane_cap($lc; $b; $r.cpus; $max)
      else lane_cap($lc + {lpc: 0}; $b; $r.cpus; ((($rm.per_box[$b] // {}).max_lanes) // $rm.max_lanes // $max)) end;
    def room_mark($rm; $seat; $b; $r; $o):
      if $rm == null or .miss then . else
        (room_cpu($rm; $r) | if . == null then null else 100 - . end) as $i
        | . + {idle: $i, gb: (if $r.mem_avail_kb == null then null else $r.mem_avail_kb / 1048576 end)}
      | . as $x | ($rm + ($rm.per_box[$b] // {}) + ($o | if type == "object" and has("min_idle_pct") then {min_idle_pct} else {} end)) as $f
      | (if $x.idle != null and $x.idle < $f.min_idle_pct then ["idle \($x.idle | ipct)% < \($f.min_idle_pct)%"] else [] end
        + if $x.gb != null and $x.gb < $f.min_avail_gb then ["mem \($x.gb | gbs) < \($f.min_avail_gb) GB"] else [] end
        + if $f.psi_cpu_some_max > 0 and $r.psi_cpu_some_avg60 != null and $r.psi_cpu_some_avg60 > $f.psi_cpu_some_max then ["psi cpu \($r.psi_cpu_some_avg60) > \($f.psi_cpu_some_max)"] else [] end
        + if $f.psi_mem_some_max > 0 and $r.psi_mem_some_avg60 != null and $r.psi_mem_some_avg60 > $f.psi_mem_some_max then ["psi mem \($r.psi_mem_some_avg60) > \($f.psi_mem_some_max)"] else [] end) as $w
      | ((($rm.per_box[$b] // {}) | has("min_idle_pct")) or ($o | type == "object" and has("min_idle_pct"))) as $own
      | . + {rwhy: $w, noroom: (($w | length) > 0 and (($seat | not) or $own)), floor: $f}
      | if .cpuover and .held == null and .idle != null and .idle >= $f.min_idle_pct
          and (($seat and ($o | type == "object" and has("review_seat_overflow_pct"))) | not)
        then . + {cpuover: false, cpufree: true} else . end end;
    def room_seg($rm):
      if $rm == null then "" else "  idle \(if .idle == null then "unknown" else "\(.idle | ipct)%" end) mem \(.gb | gbs)\(if .noroom then "  NO ROOM (\(.rwhy | join(", "))): not picked" else "" end)\(if .cpufree then "  LOAD NOT JUDGED" else "" end)" end;
    def room_pick($rm):
      if $rm == null then null else [.[] | select(.idle != null and (.cpuover | not))] | sort_by(-.idle) | first | if . == null then null else . + {why: "room"} end end;
    def room_hold($seen):
      "pick=hold reason=no box with a sample has free capacity (\([$seen[] | "\(.box) \(if .noroom then .rwhy | join(", ") elif .lcapped then "lanes \(.lanes)/\(.lcap)" else "\(.pct | floor)% past its overflow mark" end)"] | join("; "))): queue the lane, spawn nothing";
    def room_why:
      "pick=\(.box) reason=\(.box) \(if (.rwhy | length) > 0 then "has the most free CPU of the boxes it may take (review seat, under its floor: \(.rwhy | join(", ")))" else "has the most free CPU of the boxes with room (idle \(.idle | ipct)% >= \(.floor.min_idle_pct)%, mem \(.gb | gbs))" end)";'
}
