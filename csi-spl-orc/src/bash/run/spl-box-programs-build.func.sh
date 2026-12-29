#!/bin/bash
#------------------------------------------------------------------------------
# @description Keep the two git-ignored programs of THIS checkout built from
# @description its own sources (SPL-9839). A self-updating desk checkout is
# @description moved by git alone (spl_desk_cron_update_pre), so they stayed
# @description old or missing and every call took a slower way:
# @description   spool         <org>-<app>-api/src/go/spool-hub-api/bin/spool,
# @description                 by the api's build.sh (spool-env.inc.sh reads it)
# @description   spl-run-path  bin/spl-run-path, by do_build_spl_run_path
# @description                 (every module's ./run reads it)
# @description A program is due when it is missing or its <bin>.src stamp is not
# @description the git ids of its sources at HEAD. Each is built once, at nice 19,
# @description into a temporary file that is renamed over the old one, so a call
# @description meanwhile runs the old file or the new one. One build at a time per
# @description box (flock on build.lock); a second start leaves at once. No build
# @description while the box is over its load band (the high mark of
# @description `spool fleet-load get`, load5 / cpus as do_spl_box_pick judges it) or
# @description shed by the CPU guard: the next run tries again. A failed build
# @description keeps the old program, prints ONE FAIL line and leaves
# @description <program>.<checkout>.failed, which do_box_os_daily_check reports;
# @description the same sources are tried again after BOX_PROGRAMS_RETRY_S. A box
# @description with SPOOL_SHARED_BIN never reads the checkout's spool: not built.
# @description Run every 5 min by prune-go-build-cache-cron.sh. Exit 0 also when a
# @description build failed (it must never stop its caller); 1 on a bad setting.
# @description DRY RUN BY DEFAULT: DRY_RUN=0 builds.
# @param DRY_RUN (optional) - 1 prints what is due (default), 0 builds
# @param BOX_PROGRAMS_DIR (optional) - lock and failure marks, default $SPL_VAR_APP_DIR/box-programs
# @param BOX_PROGRAMS_RETRY_S (optional) - seconds before a failed build of the same sources is tried again, default 3600
# @param BOX_PROGRAMS_TIMEOUT_S (optional) - seconds one build may take, default 800 (two of them stay under the 1800 s stuck alarm of cron-no-stack.sh)
# @param BOX_PROGRAMS_HIGH_PCT (optional) - the high mark, % of cores; default the hub's for this box, else 75
# @param LANE_LOADAVG / LANE_NPROC / LANE_HUB_CMD (optional, tests) - replace the load, the cpu count and the hub call
# @example ./run -a do_spl_box_programs_build
# @example DRY_RUN=0 ./run -a do_spl_box_programs_build
#------------------------------------------------------------------------------
do_spl_box_programs_build() {
  local dry="${DRY_RUN:-1}" dir="${BOX_PROGRAMS_DIR:-}" retry="${BOX_PROGRAMS_RETRY_S:-3600}" p busy lk
  local -a due=()
  [[ "$dry" == 0 || "$dry" == 1 ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got: '$dry'"; return 1; }
  [[ "$retry" =~ ^[0-9]{1,7}$ ]] || { do_log "FATAL BOX_PROGRAMS_RETRY_S must be whole seconds, got: '$retry'"; return 1; }
  declare -F spl_var_app_subdir >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/../../../lib/bash/funcs/spl-run-paths.func.sh"
  [[ -n "$dir" ]] || spl_var_app_subdir dir box-programs || { do_log "FATAL no \$SPL_VAR_APP_DIR: set BOX_PROGRAMS_DIR"; return 1; }
  for p in spool spl-run-path; do _sbp_due "$p" "$dir" "$retry" && due+=("$p"); done
  ((${#due[@]})) || return 0
  if [[ "$dry" == 1 ]]; then do_log "OK DRY_RUN would build in $APP_PATH: ${due[*]}. Re-run with DRY_RUN=0."; return 0; fi
  busy="$(_sbp_over_band)" && { do_log "WAIT build of ${due[*]}: $busy; the next run tries again"; return 0; }
  mkdir -p "$dir" && exec {lk}>>"$dir/build.lock" || { do_log "FATAL cannot open $dir/build.lock"; return 1; }
  if flock -n "$lk"; then
    # due again, under the lock: the run that held it may have built them
    for p in "${due[@]}"; do _sbp_due "$p" "$dir" "$retry" && _sbp_build "$p" "$dir"; done
  else
    do_log "SKIP another build runs on this box ($dir/build.lock)"
  fi
  exec {lk}>&-
  return 0
}

# _sbp_bin <program>: its path in this checkout
_sbp_bin() {
  local app="${PROJ_PATH##*/}"
  if [[ "$1" == spool ]]; then echo "$APP_PATH/${app%-orc}-api/src/go/spool-hub-api/bin/spool"
  else echo "$APP_PATH/bin/$1"; fi
}

# _sbp_key <program>: the git ids of its sources at HEAD, on one line
_sbp_key() {
  local app="${PROJ_PATH##*/}" api ids
  api="${app%-orc}-api/src"
  if [[ "$1" == spool ]]; then
    ids="$(git -C "$APP_PATH" rev-parse "HEAD:$api/go/spool-hub-api/cmd" "HEAD:$api/go/spool-hub-api/internal" \
      "HEAD:$api/go/spool-hub-api/go.mod" "HEAD:$api/go/spool-hub-api/go.sum" "HEAD:$api/bash/build.sh" 2>/dev/null)" || return 1
  else
    ids="$(git -C "$APP_PATH" rev-parse "HEAD:$app/src/rust/$1" 2>/dev/null)" || return 1
  fi
  echo "${ids//$'\n'/ }"
}

# _sbp_due <program> <dir> <retry s>: 0 when it is to be built now
_sbp_due() {
  local bin key shared at=0 failed="" mark
  key="$(_sbp_key "$1")" || return 1 # not a git checkout of these sources
  bin="$(_sbp_bin "$1")"
  if [[ "$1" == spool ]]; then
    shared="$(spl_path_key SPOOL_SHARED_BIN 2>/dev/null)"
    [[ -z "$shared" || ! -x "$shared" ]] || return 1
  fi
  [[ ! -x "$bin" || "$(cat "$bin.src" 2>/dev/null)" != "$key" ]] || return 1
  mark="$2/$1.${APP_PATH##*/}.failed"
  [[ -f "$mark" ]] && { read -r at; read -r failed; } <"$mark"
  [[ "$failed" != "$key" || ! "$at" =~ ^[0-9]+$ ]] || ((EPOCHSECONDS - at >= $3))
}

# _sbp_over_band: 0 and why when the box is over its band or shed
_sbp_over_band() {
  local high="${BOX_PROGRAMS_HIGH_PCT:-}" shed="${CRON_NO_STACK_SHED_FILE:-${SPOOL_ROOT:-/var/spool-hub}/.cpu-guard/shed}" l5 n
  [[ ! -e "$shed" ]] || { echo "the CPU guard sheds load ($shed)"; return 0; }
  [[ -n "$high" ]] || high="$(_sbp_hub_high)"
  [[ "$high" =~ ^[0-9]{1,3}$ ]] || high=75
  read -r _ l5 _ <"${LANE_LOADAVG:-/proc/loadavg}"
  n="${LANE_NPROC:-$(nproc)}"
  awk -v l="$l5" -v n="$n" -v h="$high" 'BEGIN {
    p = 100 * l / n; if (p < h) exit 1
    printf "load5 %s on %s cpus is %d %%, the high mark is %d %%\n", l, n, p, h }'
}

# _sbp_hub_high: this box's high mark on the hub, nothing when it does not answer
_sbp_hub_high() {
  declare -F spl_lane_init >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/spl-lane-map.func.sh"
  ( spl_lane_init >/dev/null 2>&1 && [[ "$LANE_MODE" == hub ]] || exit 0
    LANE_TIMEOUT="${LANE_TIMEOUT:-15}" spl_lane_spool fleet-load get 2>/dev/null |
      jq -r --arg b "$LANE_BOX" '(.boxes // {})[$b].high // .high // empty | floor' 2>/dev/null )
}

# _sbp_build <program> <dir>: build it, stamp it; a failure keeps the
# old program and leaves the mark. The build does not inherit the lock (lk, the caller's). HEAD
# moves every minute: sources that changed meanwhile leave no stamp.
_sbp_build() {
  local bin key mark="$2/$1.${APP_PATH##*/}.failed" log="$2/$1.log" t0=$EPOCHSECONDS why
  bin="$(_sbp_bin "$1")"; key="$(_sbp_key "$1")" || return 0
  if ( _sbp_make "$1" "$bin" ) {lk}>&- >"$log" 2>&1; then
    rm -f "$mark"
    if [[ "$(_sbp_key "$1")" != "$key" ]]; then
      do_log "INFO $1: its sources moved during the build; the next run builds it again"; return 0
    fi
    printf '%s\n' "$key" >"$bin.src"
    do_log "OK built $bin in $((EPOCHSECONDS - t0)) s"
    return 0
  fi
  why="$(grep -m 1 -E '(FATAL|FAIL|error)[: ]' "$log" || grep . "$log" | tail -n 1)"
  why="the build of $1 failed in $APP_PATH, the old state is kept (${why:0:200}; log $log)"
  printf '%s\n%s\n%s\n' "$EPOCHSECONDS" "$key" "$why" >"$mark"
  do_log "FAIL $why"
}

# _sbp_make <program> <bin>: the repository's own build of it, nice 19
_sbp_make() {
  local app="${PROJ_PATH##*/}" tmp="$2.build.$BASHPID"
  local -a low=(nice -n 19 timeout -k 10 "${BOX_PROGRAMS_TIMEOUT_S:-800}")
  command -v ionice >/dev/null 2>&1 && low=(ionice -c 3 "${low[@]}")
  if [[ "$1" != spool ]]; then
    DRY_RUN=0 CARGO_BUILD_JOBS=2 PATH="$PATH:$HOME/.cargo/bin" "${low[@]}" "$PROJ_PATH/run" -a do_build_spl_run_path
    return
  fi
  trap 'rm -f "$tmp"' EXIT
  rm -f "$2".build.* # of a killed build: this one holds the lock
  GOMAXPROCS=2 "${low[@]}" bash "$APP_PATH/${app%-orc}-api/src/bash/build.sh" "$tmp" &&
    "$tmp" version && mv -f "$tmp" "$2"
}
