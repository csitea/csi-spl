#!/bin/bash
#------------------------------------------------------------------------------
# @description The spawn placer's launch-gap minutes (SPL-8608, spec 206), read
# @description from its cron log only (nothing written, no hub). The placer
# @description ticks once a minute, and a tick the gap holds logs ONE line
# @description `INFO hold: the last placement started under ...`, so a line
# @description is one held minute. Each is split by kind (floor: under
# @description SPAWN_PLACE_GAP_FLOOR_MIN; cap: past it, the placed lane has
# @description shown no progress yet) and by where the placed lane went
# @description (local: this box; remote: another box; unknown: the line names
# @description no lane). A line since SPL-8608 ends `; at <UTC time>` and is
# @description counted in the window; an older line has no time and is
# @description counted under `untimed` (the log's whole life). Output lines:
# @description   GAP <window|untimed> <floor|cap> <local|remote|unknown> <minutes>
# @description   GAP_VENDOR <window|untimed> cap remote <claude|agy|grok|...> <minutes>
# @description   PLACED <local|remote> <n> (every `OK ask ... placed:` line)
# @param SPAWN_PLACE_GAP_LOG (optional) - the placer's log, default <SPL_VAR_APP_DIR>/spawn-place/cron.out
# @param SPAWN_PLACE_GAP_BOX (optional) - the placing box, default spl_desk_box_default
# @param SPAWN_PLACE_GAP_HOURS (optional) - the window back from now, default 24
# @param SPAWN_PLACE_GAP_NOW (optional, tests) - now, an epoch; default the clock
# @example ./run -a do_spl_spawn_place_gap_report
# @example SPAWN_PLACE_GAP_LOG=/tmp/cron.out SPAWN_PLACE_GAP_BOX=box-a ./run -a do_spl_spawn_place_gap_report
#------------------------------------------------------------------------------

do_spl_spawn_place_gap_report() {
  local log="${SPAWN_PLACE_GAP_LOG:-}" box="${SPAWN_PLACE_GAP_BOX:-}" hours="${SPAWN_PLACE_GAP_HOURS:-24}" now="${SPAWN_PLACE_GAP_NOW:-$EPOCHSECONDS}"
  [[ "$hours" =~ ^[1-9][0-9]*$ ]] || { do_log "FATAL SPAWN_PLACE_GAP_HOURS must be whole hours, got: '$hours'"; return 1; }
  [[ "$now" =~ ^[0-9]+$ ]] || { do_log "FATAL SPAWN_PLACE_GAP_NOW must be an epoch, got: '$now'"; return 1; }
  if [[ -z "$log" ]]; then
    declare -F spl_var_app_subdir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
    spl_var_app_subdir log spawn-place || { do_log "FATAL no SPAWN_PLACE_GAP_LOG and no tree to derive it from"; return 1; }
    log="$log/cron.out"
  fi
  [[ -r "$log" ]] || { do_log "FATAL the placer log $log is not readable"; return 1; }
  if [[ -z "$box" ]]; then
    declare -F spl_desk_box_default >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-desk-box.func.sh"
    box="$(spl_desk_box_default 2>/dev/null)"
  fi
  [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL SPAWN_PLACE_GAP_BOX must be a box id, got: '$box'"; return 1; }
  local from
  from="$(date -u -d "@$((now - hours * 3600))" +%Y-%m-%dT%H:%M:%SZ)" || return 1
  echo "log=$log box=$box window=${hours}h since=$from"
  # an ISO-8601 UTC time compares as text: no fork per line
  LC_ALL=C awk -v box="$box" -v from="$from" -v w="${hours}h" '
    function where(l,   b) {
      if (!match(l, /[acgmoqu]-[0-9][0-9][0-9]@[a-z0-9][a-z0-9-]*/)) return "unknown"
      b = substr(l, RSTART, RLENGTH); sub(/^[^@]*@/, "", b)
      return b == box ? "local" : "remote"
    }
    function vendor(l,   c) {
      if (!match(l, /[acgmoqu]-[0-9][0-9][0-9]@/)) return "unknown"
      c = substr(l, RSTART, 1)
      return c == "c" ? "claude" : c == "a" ? "agy" : c == "g" ? "grok" : c == "m" ? "mistral" : c == "q" ? "qwen" : c == "o" ? "codex" : c == "u" ? "u" : "unknown"
    }
    /^INFO hold: the last placement started under / {
      kind = (index($0, "(the floor)") ? "floor" : "cap"); wh = where($0); scope = "untimed"
      if (match($0, /; at [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/)) {
        if (substr($0, RSTART + 5, 20) < from) next
        scope = w
      }
      n[scope SUBSEP kind SUBSEP wh]++
      if (kind == "cap" && wh == "remote") nv[scope SUBSEP vendor($0)]++
      next
    }
    /^OK ask [0-9a-f]+ placed: / { placed[where($0)]++ }
    END {
      split(w " untimed", sc, " ")
      for (i = 1; i <= 2; i++) {
        s = sc[i]
        for (k = 1; k <= 2; k++) { kd = (k == 1 ? "floor" : "cap")
          split("local remote unknown", ws, " ")
          for (j = 1; j <= 3; j++) printf "GAP %s %s %s %d\n", s, kd, ws[j], n[s SUBSEP kd SUBSEP ws[j]]
        }
        for (x in nv) { split(x, p, SUBSEP); if (p[1] == s) printf "GAP_VENDOR %s cap remote %s %d\n", s, p[2], nv[x] }
      }
      printf "PLACED local %d\nPLACED remote %d\n", placed["local"], placed["remote"]
    }' "$log"
}
