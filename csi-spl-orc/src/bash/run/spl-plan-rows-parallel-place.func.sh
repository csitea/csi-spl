#!/bin/bash
#------------------------------------------------------------------------------
# @description Spec 193 4.7 O1 (row B7): place every row of a build plan that
# @description can run now, in one sweep. Run it when a plan gets its GO and
# @description again each time one of its rows lands. Reads the plan's rows
# @description (PLAN_ROWS_FILE, one row per line, tab-separated:
# @description `row  vendor:slug  class  ask_id  after  paths`, where after is
# @description an issue key, a row name or slug of the plan, or `-`, and paths
# @description is a comma-separated list of the files and dirs the row owns),
# @description then for each row in file order:
# @description   LANDED  its own work is on origin/master (its review/<slug>
# @description           branch, as spl-spawn-after.func.sh judges it): skipped
# @description   HELD    its paths overlap an earlier row of the plan (a path
# @description           equal to, or under, another), its after has not
# @description           landed, or lane-map.sh --check finds them owned by a
# @description           live lane (exit 3) or cannot say (exit 4 unknown
# @description           lanes, exit 5 LOCAL-ONLY): never treated as free.
# @description           The line names the row or lane it waits on.
# @description   PLACE   all clear: DRY_RUN=1 (the default) prints the
# @description           do_spl_spawn_enqueue call; DRY_RUN=0 runs it.
# @description Then one TOTAL line. Companion of the read-only
# @description do_spl_spec_rows_unqueued. rc 1 on a malformed rows file or a
# @description failed enqueue (the other rows still run).
# @param PLAN_ROWS_FILE (required) - the plan's rows, tab-separated: row, vendor:slug, class, ask_id, after (or -), paths (comma-separated)
# @param DRY_RUN (optional) - 1 (default) prints what it would enqueue; 0 enqueues
# @param PLAN_AGENT (optional) - the agent id lane-map.sh --check runs as, default AGENT_ID, else orchestrator
# @param PLAN_LANE_MAP_CMD (optional, tests) - the lane-map command, default csi-spl-orc's spawn-agents/scripts/lane-map.sh
# @param PLAN_LANDED_CMD (optional, tests) - <cmd> <key or slug>: rc 0 when it has landed on origin/master
# @param PLAN_ENQUEUE_CMD (optional, tests) - <cmd> <ask_id> <class> <vendor:slug>: the enqueue, default ./run -a do_spl_spawn_enqueue
# @example PLAN_ROWS_FILE=/var/spool-hub/dispatch/plans/spec193.tsv ./run -a do_spl_plan_rows_parallel_place
# @example PLAN_ROWS_FILE=/var/spool-hub/dispatch/plans/spec193.tsv DRY_RUN=0 ./run -a do_spl_plan_rows_parallel_place
#------------------------------------------------------------------------------

do_spl_plan_rows_parallel_place() {
  local -a name=() place=() class=() ask=() after=() paths=()
  local i j why out rc=0 placed=0 held=0 landed=0 dry="${DRY_RUN:-1}"
  [[ "$dry" =~ ^[01]$ ]] || { do_log "FATAL DRY_RUN must be 0 or 1, got '$dry'"; return 1; }
  spl_plan_rows_read || return 1
  for (( i = 0; i < ${#name[@]}; i++ )); do
    if spl_plan_rows_landed "${place[$i]#*:}"; then
      printf 'LANDED\t%s\t%s\n' "${name[$i]}" "${place[$i]}"; landed=$((landed + 1)); paths[$i]=""; continue
    fi
    why=""
    for (( j = 0; j < i; j++ )); do
      out="$(spl_plan_rows_overlap "${paths[$i]}" "${paths[$j]}")" && { why="waits on row ${name[$j]} (shares $out)"; break; }
    done
    [[ -n "$why" ]] || why="$(spl_plan_rows_after "${after[$i]}")"
    [[ -n "$why" ]] || why="$(spl_plan_rows_lanes "${paths[$i]}")"
    if [[ -n "$why" ]]; then
      printf 'HELD\t%s\t%s\t%s\n' "${name[$i]}" "${place[$i]}" "$why"; held=$((held + 1)); continue
    fi
    if [[ "$dry" == 1 ]]; then
      printf 'PLACE\t%s\t%s\tDRY_RUN=1: ASK_ID=%s SPAWN_CLASS=%s SPAWN_PLACE=%s ./run -a do_spl_spawn_enqueue\n' \
        "${name[$i]}" "${place[$i]}" "${ask[$i]}" "${class[$i]}" "${place[$i]}"
    elif "${PLAN_ENQUEUE_CMD:-spl_plan_rows_enqueue}" "${ask[$i]}" "${class[$i]}" "${place[$i]}" >&2; then
      printf 'PLACE\t%s\t%s\tqueued (ask %s)\n' "${name[$i]}" "${place[$i]}" "${ask[$i]:0:8}"
    else
      printf 'FAILED\t%s\t%s\tthe enqueue refused it (its FATAL above)\n' "${name[$i]}" "${place[$i]}"; rc=1; continue
    fi
    placed=$((placed + 1))
  done
  printf 'TOTAL\trows=%d\tplace=%d\theld=%d\tlanded=%d\tdry_run=%s\n' "${#name[@]}" "$placed" "$held" "$landed" "$dry"
  return "$rc"
}

# Fills the caller's arrays from PLAN_ROWS_FILE; rc 1 (one FATAL line) on the
# first malformed row: a half-read plan is never placed.
spl_plan_rows_read() {
  local n=0 r p c a f s rest
  [[ -r "${PLAN_ROWS_FILE:-}" ]] || { do_log "FATAL PLAN_ROWS_FILE is not a readable file: '${PLAN_ROWS_FILE:-}'"; return 1; }
  while IFS=$'\t' read -r r p c a f s rest || [[ -n "$r" ]]; do
    n=$((n + 1))
    [[ -n "$r" && "$r" != \#* ]] || continue
    [[ -z "$rest" && -n "$s" ]] || { do_log "FATAL $PLAN_ROWS_FILE line $n: want 6 tab-separated fields (row, vendor:slug, class, ask_id, after, paths)"; return 1; }
    [[ "$p" =~ ^[a-z]{2,16}:[a-z0-9][a-z0-9._-]{0,63}$ ]] || { do_log "FATAL $PLAN_ROWS_FILE line $n: placement must be <vendor>:<slug>, got '$p'"; return 1; }
    [[ "$c" =~ ^(ci|refactor|bug|feature)$ ]] || { do_log "FATAL $PLAN_ROWS_FILE line $n: class must be ci, refactor, bug or feature, got '$c'"; return 1; }
    [[ "$a" =~ ^[0-9a-f]{8}([0-9a-f-]{28})?$ ]] || { do_log "FATAL $PLAN_ROWS_FILE line $n: ask_id must be a uuid or its 8 hex, got '$a'"; return 1; }
    name+=("$r"); place+=("$p"); class+=("$c"); ask+=("$a"); after+=("${f:--}"); paths+=("$s")
  done <"$PLAN_ROWS_FILE"
  (( ${#name[@]} )) || { do_log "FATAL $PLAN_ROWS_FILE holds no rows"; return 1; }
}

# The first path of list A that equals, or lies under, or holds a path of
# list B (comma-separated); rc 1 when the two are disjoint.
spl_plan_rows_overlap() {  # A B
  local x y
  local -a xs ys
  IFS=, read -ra xs <<<"$1"; IFS=, read -ra ys <<<"$2"
  for x in "${xs[@]}"; do
    x="${x%/}"; [[ -n "$x" ]] || continue
    for y in "${ys[@]}"; do
      y="${y%/}"; [[ -n "$y" ]] || continue
      [[ "$x" == "$y" || "$x" == "$y"/* || "$y" == "$x"/* ]] && { printf '%s\n' "$x"; return 0; }
    done
  done
  return 1
}

# Why the row waits on its after (a row of this plan, its slug or a key), or
# nothing when it is "-" or has landed. Reads the caller's arrays.
spl_plan_rows_after() {  # AFTER
  local k t="$1"
  [[ -n "$t" && "$t" != - ]] || return 0
  for (( k = 0; k < ${#name[@]}; k++ )); do
    [[ "$t" == "${name[$k]}" ]] && { t="${place[$k]#*:}"; break; }
  done
  spl_plan_rows_landed "$t" || echo "waits on $1 (not landed on origin/master)"
}

# rc 0 when KEY (an issue key) or SLUG (a row's review/<slug>) has landed.
spl_plan_rows_landed() {  # KEY|SLUG
  if [[ -n "${PLAN_LANDED_CMD:-}" ]]; then "$PLAN_LANDED_CMD" "$1" >/dev/null 2>&1; return; fi
  declare -F spl_spawn_after_landed >/dev/null || source "$PROJ_PATH/src/bash/run/spl-spawn-after.func.sh"
  if spl_spawn_after_is_key "$1"; then spl_spawn_after_landed "$1" >/dev/null 2>&1; else spl_spawn_after_row_landed "$1" >/dev/null 2>&1; fi
}

# Why live lanes hold the paths (lane-map.sh --check), or nothing when free.
spl_plan_rows_lanes() {  # PATHS
  local out rc=0 cmd="${PLAN_LANE_MAP_CMD:-bash $PROJ_PATH/src/bash/features/spawn-agents/scripts/lane-map.sh}"
  out="$($cmd --check "$1" --agent "${PLAN_AGENT:-${AGENT_ID:-orchestrator}}" 2>&1)" || rc=$?
  case "$rc" in
    0) return 0 ;;
    3) echo "waits on lane $(grep -m1 -vE '^(spool-env:|WARN|FATAL|INFO)' <<<"$out" | cut -c1-160)" ;;
    4) echo "lane map exit 4: lanes with no recorded files may own it, ask them first: $(grep -oE '^unknown: [^ ]+' <<<"$out" | cut -d' ' -f2 | paste -sd' ' | cut -c1-200)" ;;
    5) echo "lane map exit 5: LOCAL-ONLY, the hub did not answer: not free, ask the orchestrator" ;;
    *) echo "lane map exit $rc: not checked, not free" ;;
  esac
}

# DRY_RUN=0: the one enqueue path (do_spl_spawn_enqueue), its log on stderr.
spl_plan_rows_enqueue() {  # ASK CLASS PLACE
  (cd "$PROJ_PATH" && ASK_ID="$1" SPAWN_CLASS="$2" SPAWN_PLACE="$3" ./run -a do_spl_spawn_enqueue)
}
