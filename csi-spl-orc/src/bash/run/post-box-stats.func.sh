#!/bin/bash
#------------------------------------------------------------------------------
# @description Post ONE hardware sample of this box to the hub's history (rdb
# @description 0117, owner t1 8c4fcc46), then refresh the du cache (spec 071
# @description 8.4.1 step 3, SPL-6318 row T12b). Step A: `spool box-stats
# @description sample` (the Go collector: load, cpus, memory, swap, per mount
# @description disks, the htop header and the cached top-dirs.json) with the
# @description agents that have a live pane, sent with `spool box-stats put`
# @description from this machine's desk box. A binary or hub that refuses a
# @description field gets the sample again without it: the legacy v1 object,
# @description then without used_kb. A spool binary without `sample` falls
# @description back to the bash collector (spl_lane_box_sample). Step B, after
# @description the put, so du never loads or delays the sample: `nice -n 19
# @description ionice -c 3 spool box-stats du-cache --lock-nonblock --max-age
# @description 900s` into $SPL_VAR_APP_DIR/box-stats; a cache younger than
# @description BOX_DU_EVERY_S or a held du.lock walks nothing. It also keeps
# @description this box's BOX-0 load row fresh (spl_lane_box_refresh: one lane
# @description read, a write at most once per LANE_BOX_ROW_S), so a box that
# @description spawns nothing still reads live on the others, and compares the
# @description box's agent windows, processes and lanes (spl_lane_compare_tick,
# @description SPL-9721). The box-stats cron runs it every
# @description 5 min (do_setup_box_stats_cron); do_report_box_stats reads the
# @description history. The hub, fleet, env and tenant are the lane map's
# @description (spl_lane_init: env, then lease.conf). Before the BOX-0 row, with
# @description cnf env.box.hwload on, a fresh `hwload` reading goes to the cache
# @description the row's hw= carries (spl_box_hwload_refresh, SPL-9075); a
# @description THROTTLE by cpu pressure alone waits 30 s for a second one (SPL-9377). The
# @description sample's snapshot carries this box's agent logins per kind and OS
# @description user (snapshot.vendors, SPL-9190: token expiry, weekly % and reset,
# @description limited, read time; spl_box_vendor_facts), which the hub answers on
# @description GET /v1/vendor-limits; a binary or hub that refuses them gets the
# @description sample again without them first. The sample also carries what each
# @description lane of the box used since the previous tick (lane_usage, spec 199
# @description row B3: cores, memory, swap per agent; spl_box_lane_panes); a binary
# @description or hub that refuses that field gets the sample without it before
# @description anything else is stripped.
# @param LANE_FLEET / LANE_ENV / LANE_TENANT / LANE_DESK_BOX (optional) - as do_spl_lane_map
# @param LANE_BOX_ROW_S (optional) - as do_spl_lane_map: the BOX-0 row is rewritten when it is this old, default 300 s
# @param BOX_STATS_CPU_STATE (optional) - the previous tick's CPU read, default $SPL_VAR_APP_DIR/box-stats/cpu-state.json; the dev cron line sets its own. The lanes' previous sample lies beside it, <that name>.lanes.json
# @param BOX_DU_EVERY_S (optional) - a top-dirs.json younger than this many seconds is not walked again, default 900
# @param LANE_LOADAVG / LANE_MEMINFO / LANE_NPROC / LANE_DF_CMD / LANE_PANES_CMD / LANE_HUB_CMD (optional, tests) - replace the reads and the hub call
# @param LANE_BOX_SPOOL_CMD (optional, tests) - replaces the local spool binary of `sample` and `du-cache`
# @param LANE_PANE_PIDS_CMD / LANE_PROC_ROOT (optional, tests) - the "<pane pid> <window name>" lines, and /proc, of the lanes' usage
# @param LANE_VENDOR_FACTS_CMD (optional, tests) - replaces spl_box_vendor_facts: prints the JSON array of login rows
# @param HWLOAD_SLEEP_CMD (optional, tests) - replaces `sleep` before that second hwload reading
# @example ./run -a do_post_box_stats
#------------------------------------------------------------------------------

declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
declare -F spl_lane_compare_tick >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-compare.func.sh"
declare -F spl_var_app_subdir >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
declare -F spl_box_hwload_refresh >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-hwload.func.sh"
declare -F spl_box_quota_keep_file >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-quota.func.sh"
declare -F spl_box_vendor_facts >/dev/null ||
  source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-box-vendor-facts.func.sh"

do_post_box_stats() {
  local live sample out rc dir=""
  spl_lane_init || return 1
  [[ "$LANE_MODE" == hub ]] || { do_log "FATAL the box stats live on the hub: set LANE_FLEET (or LEASE_FLEET in lease.conf)"; return 1; }
  live="$(spl_lane_live_here)"
  spl_box_hwload_refresh
  spl_lane_box_refresh "$live"
  spl_lane_compare_tick "${LANE_REFRESH_ROWS:-}" "$live"
  [[ "$live" == null ]] && live='[]'
  spl_var_app_subdir dir box-stats || do_log "INFO no \$SPL_VAR_APP_DIR: the sample goes without top dirs, no du this tick"
  sample="$(spl_box_stats_sample "$(jq 'length' <<<"$live")" "$dir")" || {
    do_log "INFO spool box-stats sample failed: the bash collector sends the v1 sample"
    sample="$(spl_lane_box_sample "$live")" ||
      { do_log "FATAL cannot read this box's load, cpus or memory (/proc/loadavg, nproc, /proc/meminfo)"; return 1; }
  }
  sample="$(spl_box_stats_vendors "$sample")"
  out="$(spl_box_stats_put "$sample")"; rc=$?
  spl_box_du_cache "$dir"
  (( rc == 0 )) || { do_log "FATAL the hub did not record the sample of $LANE_BOX: $(tail -1 <<<"$out")"; return 1; }
  do_log "OK box stats of $LANE_BOX recorded: $out"
}

# The local spool binary for the verbs that need no hub (`sample`, `du-cache`)
# into BOX_SPOOL (the caller's array): LANE_BOX_SPOOL_CMD in the tests, else
# SPL_SPOOL (spl_host_spool) under a timeout of TIMEOUT s.
spl_box_spool_argv() {  # TIMEOUT
  if [[ -n "${LANE_BOX_SPOOL_CMD:-}" ]]; then BOX_SPOOL=("$LANE_BOX_SPOOL_CMD"); return 0; fi
  BOX_SPOOL=(timeout -k 1 "$1" "${SPL_SPOOL:-spool}")
}

# Step A's sample from the Go collector (BoxSampler.Collect), with the cached
# top dirs of DIR when there is one, and DIR/cpu-state.json as
# $SPL_BOX_CPU_STATE: the previous tick's /proc/stat read, so cpu_pct is the
# CPU busy share since that tick, not a 250 ms window (SPL-8700; a binary
# from before it ignores the variable). BOX_STATS_CPU_STATE replaces the path:
# a second line on the box (box-stats-dev) must not cut this window short. The collector's stderr (the line
# saying where cpu_pct came from, or why the window) goes to the log, on
# stderr: stdout is the sample. Fails when `sample` fails or prints no JSON
# object (a binary from before row T12a). The lanes' panes and previous sample
# go the same way, as variables: a binary from before them (SPL-7152) ignores
# them. That state is named after the CPU state, so the dev line has its own.
spl_box_stats_sample() {  # AGENTS_LIVE DIR
  local out err rc line panes="" cpu="${BOX_STATS_CPU_STATE:-${2:+$2/cpu-state.json}}"
  local -a BOX_SPOOL
  spl_box_spool_argv 20
  [[ -z "$cpu" ]] || panes="$(spl_box_lane_panes)"
  err="$(mktemp 2>/dev/null)" || err=/dev/null
  out="$(SPL_BOX_CPU_STATE="$cpu" SPL_BOX_LANE_PANES="$panes" SPL_BOX_LANE_STATE="${panes:+${cpu%.json}.lanes.json}" \
    SPL_BOX_LANE_PROC="${LANE_PROC_ROOT:-}" "${BOX_SPOOL[@]}" box-stats sample --box "$LANE_BOX" --agents-live "${1:-0}" \
    ${2:+--top-dirs "$2/top-dirs.json"} 2>"$err")"; rc=$?
  if [[ "$err" != /dev/null ]]; then
    while IFS= read -r line; do [[ -n "$line" ]] && do_log "INFO $line" >&2; done < <(head -5 "$err")
    rm -f "$err"
  fi
  [[ -z "$panes" ]] || rm -f "$panes"
  (( rc == 0 )) || return 1
  jq -e -c 'select(type == "object")' <<<"$out" 2>/dev/null
}

# A temp file of this box's "<pane pid> <window name>" lines, its path printed:
# tmux as spl_lane_live_here reads it (the same server and user), or
# LANE_PANE_PIDS_CMD. Nothing, and one log line, when tmux cannot be read: the
# sample then goes without lane_usage. A stubbed tmux (LANE_PANES_CMD) with no
# LANE_PANE_PIDS_CMD reads no real one.
spl_box_lane_panes() {
  local f
  local -a cmd
  if [[ -n "${LANE_PANE_PIDS_CMD:-}" ]]; then read -r -a cmd <<<"$LANE_PANE_PIDS_CMD"
  elif [[ -n "${LANE_PANES_CMD:-}" ]]; then return 0
  else spl_lane_tm; cmd=(timeout 10 "${LANE_TM[@]}" list-panes -a -F '#{pane_pid} #{window_name}'); fi
  f="$(mktemp 2>/dev/null)" && "${cmd[@]}" >"$f" 2>/dev/null && { printf '%s\n' "$f"; return 0; }
  [[ -z "$f" ]] || rm -f "$f"
  do_log "INFO box lanes: tmux cannot be read: the sample goes without lane_usage" >&2
}

# The box's agent logins (SPL-9190) into SAMPLE's snapshot: LANE_VENDOR_FACTS_CMD
# in the tests, else spl_box_vendor_facts. A sample with no snapshot (the bash
# collector's v1), no row, or rows that are not a JSON array goes as it is.
spl_box_stats_vendors() {  # SAMPLE
  local v
  if [[ -n "${LANE_VENDOR_FACTS_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    v="$($LANE_VENDOR_FACTS_CMD 2>/dev/null)"
  else
    v="$(spl_box_vendor_facts 2>/dev/null)"
  fi
  jq -e -c --argjson v "${v:-[]}" 'if (.snapshot | type) == "object" and ($v | type) == "array" and ($v | length) > 0
    then .snapshot.vendors = $v else . end' <<<"$1" 2>/dev/null || printf '%s\n' "$1"
}

# Put SAMPLE; a refused field (a binary's `unknown field`, an older hub's `one
# box stat object`) sends it again stripped: first without the lanes' usage
# (SPL-7152), then without the vendor logins (SPL-9190), then the legacy v1
# object (no snapshot, htop scalars or fstype), then also without used_kb
# (c-542). Prints the sample the hub took, else the last error; any other failure is not
# retried.
spl_box_stats_put() {  # SAMPLE
  local s="$1" next out rc line i=0
  local -a strip=(
    'del(.lane_usage)'
    'del(.snapshot.vendors)'
    '{box, load1, load5, load15, cpus, mem_total_kb, mem_avail_kb, swap_used_kb, agents_live,
      disks: [(.disks // [])[] | {mount, total_kb, avail_kb} + (if has("used_kb") then {used_kb} else {} end)]}'
    'del(.disks[]?.used_kb)')
  while :; do
    out="$(spl_lane_spool box-stats put --json - <<<"$s" 2>&1)"; rc=$?
    if (( rc == 0 )); then
      line="$(tail -1 <<<"$out" | jq -r '.lane_usage.refused? // empty' 2>/dev/null)"
      [[ -z "$line" ]] || do_log "WARN the hub kept the sample of $LANE_BOX but not its lane_usage: $line" >&2
      printf '%s\n' "$s"; return 0
    fi
    [[ "$out" == *'unknown field'* || "$out" == *'one box stat object'* ]] || break
    next="$s"
    while (( i < ${#strip[@]} )) && [[ "$next" == "$s" ]]; do
      next="$(jq -c "${strip[i]}" <<<"$s")" || next="$s"
      i=$((i + 1))
    done
    [[ "$next" != "$s" ]] || break
    s="$next"
  done
  printf '%s\n' "$out"
  return "$rc"
}

# Step B: the throttled du walk into DIR (top-dirs.json, du-cursor.json,
# du.lock), at the lowest CPU and IO priority (ionice left out where the box
# refuses it). It prints walked, fresh or locked; a failure is logged and the
# tick still counts: the sample is already posted. Best effort, always 0.
spl_box_du_cache() {  # DIR
  [[ -n "${1:-}" ]] || return 0
  local out rc every="${BOX_DU_EVERY_S:-900}"
  local -a pre=(nice -n 19) BOX_SPOOL
  [[ "$every" =~ ^[1-9][0-9]*$ ]] || every=900
  ionice -c 3 true 2>/dev/null && pre+=(ionice -c 3)
  mkdir -p "$1" 2>/dev/null
  spl_box_spool_argv 45
  out="$("${pre[@]}" "${BOX_SPOOL[@]}" box-stats du-cache --lock-nonblock --lock "$1/du.lock" --out "$1/top-dirs.json" \
    --cursor "$1/du-cursor.json" --max-age "${every}s" --timeout 30s --bucket-timeout 5s 2>&1)"; rc=$?
  if (( rc == 0 )); then do_log "OK du cache of $LANE_BOX: $(tail -1 <<<"$out")"
  else do_log "WARN du cache of $LANE_BOX failed (rc=$rc): $(tail -1 <<<"$out")"; fi
  return 0
}
