#!/bin/bash
#------------------------------------------------------------------------------
# Spawn admission by the box's hardware load (spec 122 section 15.6, SPL-9075,
# owner HUM-10 t1 e9310604 msgs c2b3516e, c4a92b80 and e02fe93a). The governor
# of slice 1 (`hwload`, csi-spl-api cmd/hwload) answers one action per box:
#   SCALE_UP  smoothed load < 70: admit (the other pick rules still apply)
#   HOLD      70..85: no lane beyond the running count, so no NEW lane;
#             a logged review seat (BOX_PICK_REVIEW_SEAT=1) still passes, as it
#             does the lane caps, and a rotation or restore never asks the pick
#   THROTTLE  > 85 or a PSI stall: no new spawn on that box, review seats too
# The pick (do_spl_box_pick) folds the action into its `held` reasons, so a
# held box's BOX line says "HW THROTTLE (...): not picked" and every box held
# -> pick=hold. This box reads `hwload -n N -every Ss` (one governor across the
# readings) into <spool root>/.hwload/hwload.json; every other box by the
# hw= of its BOX-0 row, which its own box-stats cron writes from that cache
# (spl_box_hwload_scope).
# A THROTTLE DOES NOT END ON ONE GOOD READING (SPL-9529, spl_box_hwload_settle):
# the cpu PSI avg10 moves within seconds (sat 2026-12-25: 18.4 at 05:58:51Z,
# 51.2 at 06:07Z, two seats started in between), so the hold ends with two
# readings in a row that are no THROTTLE, at least HWLOAD_SETTLE_S (60) apart.
# No reading (no binary, a failing one, no or an old hw=): one WARN line with
# the reason and that box is judged by today's rule, never a silent fallback
# and never a blind admit.
# cnf env.box.hwload: {enabled, n, every_s, max_age_s, remote_max_age_s,
# psi_mem_max (5.0), psi_cpu_max (15.0)}; HWLOAD_ENABLED (1|0) overrides
# enabled. Off or no key: the pick is today's, byte for byte.
#------------------------------------------------------------------------------

# spl_box_hwload_cnf CNF -> "null" (off) or the settings object. A bad value is
# FATAL, never read as a default.
spl_box_hwload_cnf() {
  local r on="${HWLOAD_ENABLED-}"
  r="$(yq -o=json -I=0 '.env.box.hwload // {}' "$1" 2>/dev/null)" && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$r" ||
    { do_log "FATAL cnf env.box.hwload must be a map" >&2; return 1; }
  [[ -n "$on" ]] || on="$(jq -r 'if .enabled == true then 1 else 0 end' <<<"$r")"
  [[ "$on" =~ ^[01]$ ]] || { do_log "FATAL HWLOAD_ENABLED must be 1 or 0, got '$on'" >&2; return 1; }
  [[ "$on" == 1 ]] || { echo null; return 0; }
  jq -c '{n: (.n // 3), every_s: (.every_s // 2), max_age_s: (.max_age_s // 60), remote_max_age_s: (.remote_max_age_s // 900),
      psi_mem_max: (.psi_mem_max // 5), psi_cpu_max: (.psi_cpu_max // 15)}
    | if (.n | type == "number" and . >= 1 and . == floor) and (.every_s | type == "number" and . >= 1 and . == floor)
         and ([.max_age_s, .remote_max_age_s, .psi_mem_max, .psi_cpu_max] | all(type == "number" and . >= 0))
      then . else error("bad") end' <<<"$r" 2>/dev/null ||
    { do_log "FATAL cnf env.box.hwload: n and every_s must be whole numbers >= 1, the ages and PSI marks non-negative numbers" >&2; return 1; }
}

# spl_box_hwload_cnf_file -> the cnf the pick reads (BOX_PICK_CNF, else this
# checkout's all.env.yaml).
spl_box_hwload_cnf_file() {
  [[ "$(basename "${PROJ_PATH:-}")" =~ ^([a-z]+-[a-z]+)-orc$ ]] || return 1
  printf '%s\n' "${BOX_PICK_CNF:-$APP_PATH/${BASH_REMATCH[1]}-cnf/${BASH_REMATCH[1]}/all.env.yaml}"
}

# spl_host_hwload -> SPL_HWLOAD: HWLOAD_BIN when set (a test, an operator),
# else $SPL_STATE_DIR/bin/hwload, kept or built from this checkout the way the
# spool binary is (spl_host_spool_verdict / _build: only a commit on
# origin/master, built from source, never a snapshot; SPL-9023). 1 with the
# reason in SPL_HWLOAD_WHY when there is none to run.
spl_host_hwload() {
  local build verdict rc=0
  SPL_HWLOAD_WHY=""
  if [[ -n "${HWLOAD_BIN:-}" ]]; then
    SPL_HWLOAD="$HWLOAD_BIN"
    [[ -x "$SPL_HWLOAD" ]] || { SPL_HWLOAD_WHY="HWLOAD_BIN $SPL_HWLOAD is not executable"; return 1; }
    return 0
  fi
  [[ -n "${SPL_STATE_DIR:-}" ]] || { SPL_HWLOAD_WHY="no SPL_STATE_DIR to install hwload in"; return 1; }
  SPL_HWLOAD="$SPL_STATE_DIR/bin/hwload"
  declare -F spl_host_spool_verdict >/dev/null || { SPL_HWLOAD_WHY="spl_host_spool_verdict is not loaded"; return 1; }
  verdict="$(spl_host_spool_verdict "$SPL_HWLOAD")"
  if [[ "$verdict" == build\ * ]]; then
    build="$APP_PATH/${SPL_ORG_APP:-$(basename "${PROJ_PATH%-orc}")}-api/src/bash/build.sh"
    if [[ -f "$build" ]] && mkdir -p "$SPL_STATE_DIR/bin"; then
      SPOOL_BUILD_PKG=./cmd/hwload spl_host_spool_build "$build" "$SPL_HWLOAD" || rc=$?
    else rc=127; fi
  fi
  [[ -x "$SPL_HWLOAD" ]] || { SPL_HWLOAD_WHY="no hwload at $SPL_HWLOAD (${verdict#* }; build rc $rc)"; return 1; }
}

# spl_box_hwload_cache -> the file this box's last reading is kept in:
# HWLOAD_CACHE, else <spool root>/.hwload/hwload.json (beside the cpu-guard's
# .cpu-guard), so a test on its own SPOOL_ROOT never reads the box's.
spl_box_hwload_cache() {
  printf '%s\n' "${HWLOAD_CACHE:-${SPOOL_ROOT:-/var/spool-hub}/.hwload/hwload.json}"
}

# spl_box_hwload_measure HW -> a fresh reading: `hwload -n N -every Ss` with
# the cnf's PSI marks, its LAST line (the governor across the readings) plus
#   at        when it was taken
#   by        the PSI marks a THROTTLE is over, "cpu:15.4>15" (none: left out)
#   cpu_only  true when the cpu PSI mark is the only reason of a THROTTLE: the
#             memory PSI is under its mark and the smoothed load under 70. The
#             last line hides that load (a stall lifts hw_load_pct to 86), so
#             it is folded again from every line (alpha 0.3, spec 122 15.2).
# A memory stall that is only lanes at their own memory limit (own_limit_lanes,
# SPL-10455) is no mark of the box: one INFO line names them (stderr), and a
# lane scope that could not be read (lane_err) gets one WARN line.
# Not cached. Fails with one WARN line naming the reason (stderr).
spl_box_hwload_measure() {
  local hw="$1" line out rc now
  now="$(date +%s)"
  spl_host_hwload || { do_log "WARN hwload: $SPL_HWLOAD_WHY: box ${LANE_BOX:-?} is judged by today's rule" >&2; return 1; }
  out="$(timeout -k 1 "$(jq -r '.n * .every_s + 30' <<<"$hw")" "$SPL_HWLOAD" -n "$(jq -r .n <<<"$hw")" -every "$(jq -r .every_s <<<"$hw")s" \
    -psi-mem-max "$(jq -r .psi_mem_max <<<"$hw")" -psi-cpu-max "$(jq -r .psi_cpu_max <<<"$hw")" 2>&1)"; rc=$?
  if (( rc != 0 )) || ! line="$(jq -Rsec --argjson at "$now" --argjson hw "$hw" '
      split("\n") | map(select(. != "")) | (.[-1] | fromjson) as $s
      | [.[] | fromjson? | objects | [.cpu_pct // 0, .ram_pct // 0] | max] as $raw
      | (reduce $raw[1:][] as $v ($raw[0]; 0.3 * $v + 0.7 * .)) as $ema
      | (if $s.own_limit_lanes then 0 else $s.psi_mem_avg10 // 0 end) as $m | ($s.psi_cpu_avg10 // 0) as $c
      | ([if $m > $hw.psi_mem_max then "mem:\($m)>\($hw.psi_mem_max)" else empty end,
          if $c > $hw.psi_cpu_max then "cpu:\($c)>\($hw.psi_cpu_max)" else empty end] | join(",")) as $by
      | $s | select(.action | IN("SCALE_UP", "HOLD", "THROTTLE")) + {at: $at}
      | if .action == "THROTTLE" and $by != "" then .by = $by else . end
      | if .action == "THROTTLE" and $m < $hw.psi_mem_max and $ema < 70 then .cpu_only = true else . end' <<<"$out" 2>/dev/null)"; then
    out="$(tail -1 <<<"$out")"
    do_log "WARN hwload: $SPL_HWLOAD failed (rc $rc): ${out:0:200}: box ${LANE_BOX:-?} is judged by today's rule" >&2
    return 1
  fi
  out="$(jq -r 'if .own_limit_lanes then "INFO hwload: lane \(.own_limit_lanes | join(", ")) stands at its own memory limit (memory pressure \(.psi_mem_avg10)): not a stall of the box"
    elif .lane_err then "WARN hwload: no lane can be named for memory pressure \(.psi_mem_avg10), it counts as the box\u0027s: \(.lane_err)" else empty end' <<<"$line")"
  [[ -z "$out" ]] || do_log "$out" >&2
  printf '%s\n' "$line"
}

# spl_box_hwload_settle LINE HW -> LINE, or LINE still held as a THROTTLE when
# the reading kept before it was one (younger than remote_max_age_s) and LINE is
# the first good reading since, or a good one less than HWLOAD_SETTLE_S (60)
# after that first. Such a line has by "settling", raw (the action it read) and
# good_at (when the first good reading was taken). No kept reading: LINE.
spl_box_hwload_settle() {
  local prev
  prev="$(jq -c 'select(.at | type == "number")' "$(spl_box_hwload_cache)" 2>/dev/null)"
  jq -c --argjson p "${prev:-null}" --argjson hw "$2" --argjson s "${HWLOAD_SETTLE_S:-60}" '
    if .action == "THROTTLE" or $p.action != "THROTTLE" or .at - $p.at >= $hw.remote_max_age_s then .
    elif $p.good_at != null and .at - $p.good_at >= $s then .
    else . + {raw: .action, action: "THROTTLE", by: "settling", good_at: ($p.good_at // .at)} end' <<<"$1"
}

# spl_box_hwload_note -> this box's kept reading in words, for a log line; no run.
spl_box_hwload_note() {
  jq -r 'select(.at | type == "number") | "hw \(.action)\(if .raw then " (settling, reads \(.raw))" else "" end) \(.hw_load_pct // "?")%, cpu pressure \(.psi_cpu_avg10 // "?"), memory pressure \(.psi_mem_avg10 // "?")\(if .own_limit_lanes then " (lane \(.own_limit_lanes | join(", ")) stands at its own memory limit)" else "" end), read \((now - .at) | floor) s ago"' \
    "$(spl_box_hwload_cache)" 2>/dev/null | grep . || echo "no hwload reading"
}

# spl_box_hwload_keep LINE -> LINE into the cache. Best effort.
spl_box_hwload_keep() {
  local cache
  cache="$(spl_box_hwload_cache)" && [[ -n "$cache" ]] && mkdir -p "${cache%/*}" 2>/dev/null || return 0
  printf '%s\n' "$1" >"$cache.$$" 2>/dev/null && mv -f "$cache.$$" "$cache" 2>/dev/null || rm -f "$cache.$$" 2>/dev/null
}

# spl_box_hwload_read HW -> this box's reading, {action, hw_load_pct, ..., at}:
# the cache when younger than max_age_s, else a fresh one, settled
# (spl_box_hwload_settle) and kept in the cache.
spl_box_hwload_read() {
  local hw="$1" cache line age
  cache="$(spl_box_hwload_cache)" || cache=""
  if [[ -n "$cache" && -s "$cache" ]] && line="$(jq -ec 'select(.at | type == "number")' "$cache" 2>/dev/null)"; then
    age=$(( $(date +%s) - $(jq -r '.at | floor' <<<"$line") ))
    (( age >= 0 && age < $(jq -r '.max_age_s | floor' <<<"$hw") )) && { printf '%s\n' "$line"; return 0; }
  fi
  line="$(spl_box_hwload_measure "$hw")" && line="$(spl_box_hwload_settle "$line" "$hw")" || return 1
  spl_box_hwload_keep "$line"
  printf '%s\n' "$line"
}

# spl_box_hwload_scope -> " hw=<ACTION>:<pct>@<at>[ hwby=<mark>:<n>><max>,...|settling]"
# from the cache (no run), for this box's BOX-0 row; "" with no reading.
spl_box_hwload_scope() {
  local cache
  cache="$(spl_box_hwload_cache)" && [[ -s "$cache" ]] || return 0
  jq -r 'select((.action | IN("SCALE_UP", "HOLD", "THROTTLE")) and (.at | type == "number"))
    | " hw=\(.action):\(.hw_load_pct // 0)@\(.at | floor)\(if .by then " hwby=\(.by)" else "" end)"' "$cache" 2>/dev/null || true
}

# spl_box_hwload_fleet ROWS HERE HW -> {"<box>": {action, pct, at, by}}: this box
# its reading HERE (null = none), another box the hw= of its latest BOX-0 row,
# when that reading is younger than remote_max_age_s.
spl_box_hwload_fleet() {
  jq -c --arg id "$LANE_BOX_ROW_ID" --arg here "$LANE_BOX" --argjson me "${2:-null}" --argjson hw "$3" --argjson now "$(date +%s)" '
    [(.lanes // [])[] | select(.agent_id == $id and .state == "live" and (.age_s // -1) >= 0 and .agent_box != $here)]
    | group_by(.agent_box) | map(min_by(.age_s))
    | map(((.scope // "") | capture("(^| )hw=(?<a>SCALE_UP|HOLD|THROTTLE):(?<p>[0-9.]+)@(?<t>[0-9]{1,12})")) as $m
          | ((.scope // "") | [capture("(^| )hwby=(?<b>[a-z0-9.:>,]+)")][0].b) as $by
          | select($m != null) | {key: .agent_box, value: {action: $m.a, pct: ($m.p | tonumber), at: ($m.t | tonumber), by: $by}})
    | from_entries | with_entries(select($now - .value.at < $hw.remote_max_age_s))
    | if $me == null then . else .[$here] = {action: $me.action, pct: $me.hw_load_pct, at: $me.at, by: $me.by,
        psi_mem: $me.psi_mem_avg10, psi_cpu: $me.psi_cpu_avg10} end' <<<"${1:-{\}}" 2>/dev/null || echo '{}'
}

# spl_box_hwload_held FLEET STATS -> {"<box>": why} for the boxes the governor
# keeps out: THROTTLE always, with the PSI mark it is over ("cpu pressure 15.4 >
# 15"), HOLD unless BOX_PICK_REVIEW_SEAT=1. A box with a
# sample and no reading in FLEET gets one WARN line (stderr) and no entry.
spl_box_hwload_held() {
  local seat=false b
  [[ "${BOX_PICK_REVIEW_SEAT:-0}" == 1 ]] && seat=true
  for b in $(jq -r --argjson f "$1" '[.rows[].box] | unique | map(select($f[.] == null)) | .[]' <<<"$2" 2>/dev/null); do
    [[ "$b" == "${LANE_BOX:-}" ]] && continue  # spl_box_hwload_read said why
    do_log "WARN hwload: box $b has no hw= reading in its BOX-0 row younger than the cnf's remote_max_age_s: judged by today's rule" >&2
  done
  jq -c --argjson seat "$seat" '
    def psi: if .psi_mem != null then ", psi mem \(.psi_mem) cpu \(.psi_cpu)" else "" end;
    def by: if .by != null then (.by | gsub("mem:"; "memory pressure ") | gsub("cpu:"; "cpu pressure ") | gsub(">"; " > ") | gsub(","; ", ") | gsub("settling"; "one good reading since its last stall, two needed")) + ", " else "" end;
    with_entries(select(.value.action == "THROTTLE" or (.value.action == "HOLD" and ($seat | not)))
      | .value |= "HW \(.action) (\(by)hw_load \(.pct)%\(psi))\(if .action == "HOLD" then ", no lane beyond the running count" else "" end)")' <<<"$1"
}

# spl_box_hwload_pick_held CNF STATS ROWS HELD -> HELD with the governor's
# reasons added (a box's own reason first), or HELD as is when hwload is off.
spl_box_hwload_pick_held() {
  local hw here
  hw="$(spl_box_hwload_cnf "$1")" || return 1
  [[ "$hw" != null ]] || { printf '%s\n' "$4"; return 0; }
  here="$(spl_box_hwload_read "$hw")" || here=null
  jq -c --argjson add "$(spl_box_hwload_held "$(spl_box_hwload_fleet "$3" "$here" "$hw")" "$2")" '$add + (. | with_entries(select(.value != null)))' <<<"$4"
}

# spl_box_hwload_refresh -> the box-stats cron's read: a fresh reading into
# the cache, so this box's BOX-0 row carries it. The other boxes believe that
# row for minutes, and a cpu PSI avg10 spike lasts seconds, so a THROTTLE by
# the cpu PSI mark alone is read again 30 s later and that second reading is
# the one kept (SPL-9377); the first never reaches the cache, unless the
# second fails. What is kept is settled (spl_box_hwload_settle). A memory stall or a high load is kept at once. Best effort.
spl_box_hwload_refresh() {
  local cnf hw line again
  cnf="$(spl_box_hwload_cnf_file)" && [[ -r "$cnf" ]] || return 0
  hw="$(spl_box_hwload_cnf "$cnf")" && [[ "$hw" != null ]] || return 0
  line="$(spl_box_hwload_measure "$hw")" || return 0
  if jq -e '.cpu_only == true' >/dev/null 2>&1 <<<"$line"; then
    do_log "INFO hwload: THROTTLE by cpu pressure alone ($(jq -r '.by // "at the mark"' <<<"$line")): a second reading in 30 s decides"
    "${HWLOAD_SLEEP_CMD:-sleep}" 30
    again="$(spl_box_hwload_measure "$hw")" && line="$again"
  fi
  spl_box_hwload_keep "$(spl_box_hwload_settle "$line" "$hw")"
}
