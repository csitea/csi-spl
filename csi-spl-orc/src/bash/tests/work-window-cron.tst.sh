#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the work-window tick runs on every box, not only where the hourly
#          rotation runs (SPL-10332, spec 166 row B10). On 2027-01-01 07:00Z a
#          box with lane-rotate in BOX_CRONS_SKIP kept five refactor lanes
#          open: the tick ran only from lane-rotate-cron.sh.
#   1. the manifest has its own row work-window, every minute, desk:any, the
#      script executable
#   2. RED TEST: a box whose BOX_CRONS_SKIP names lane-rotate runs the rows
#      of the real manifest that tick the windows: at Tue 2026-12-01 08:00
#      CET its refactor lane is closed (handoff, record), the bug lane runs
#      on; inside the window nothing more; at 20:00 CET it is restored (the
#      restore called once, the record gone). A Saturday closes nothing
#   3. a box off at the opening edge (no tick at 19:00Z) restores at its
#      first tick when it is back (21:30Z)
#   4. BOX_CRONS_SKIP naming work-window (environment, or box.env when the
#      environment has none) skips the tick; lane-rotate in it does not
#   5. the action's own lock: while another tick holds lanes.lock the cron
#      tick closes nothing; after it, the next tick closes
#   6. lane-rotate-cron.sh (copied into a tree with a stub ./run) runs the
#      tick through work-window-cron.sh before the rotation, and when the
#      other row's tick holds the lock it waits for it: the rotation starts
#      after that tick ends. RED CONTROL: without the wait the rotation
#      starts while the tick runs. work-window in BOX_CRONS_SKIP: no tick
#      from lane-rotate either, the rotation still runs
# Usage: bash csi-spl-orc/src/bash/tests/work-window-cron.tst.sh
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../../.." && pwd)"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
M="$PROJ_ROOT/cnf/box-crons/box-crons.manifest"
W="$PROJ_ROOT/src/bash/scripts/work-window-cron.sh"

# --- 1. the row -----------------------------------------------------------------------------
check "1. manifest row work-window, every minute, desk:any" \
  'grep -qE "^work-window +\| \* \* \* \* \* +\| src/bash/scripts/work-window-cron.sh +\| work-window/cron.log +\| +\| desk:any *$" "$M"'
check "1. the cron script is executable" '[ -x "$W" ]'

# --- the box: its spool, its lanes, the seams of do_spl_work_window_lanes ---------------------
L="$T/box"; mkdir -p "$L/bin"
lane() { mkdir -p "$L/spool/$1/lifetime"; printf '# Lane brief: %s\nClass: %s\n' "$2" "$3" >"$L/spool/$1/lifetime/brief.md"; }
lane c-100 "refactor the queue view" refactor
lane c-102 "a bug" bug
printf 'c-100 claude 1100 4000 %%100\nc-102 claude 1102 4000 %%102\n' >"$L/scan"
for f in handoff stop restore send; do printf '#!/bin/bash\necho "$1" >>"%s/%s.log"\n' "$L" "$f" >"$L/bin/$f"; done
printf '#!/bin/bash\nexit 0\n' >"$L/bin/gate"
chmod +x "$L/bin/"*
reset_l() { rm -rf "$L"/*.log "$L"/spool/*/lifetime/work-window-held "$L/spool/dispatch" "$L/crons.out"; }
held() { [[ -f "$L/spool/$1/lifetime/work-window-held" ]]; }
n() { [[ -f "$1" ]] && grep -c "${2:-.}" "$1" || echo 0; }
# box_env NOW [ENV...]: the environment of a cron job of this box
box_env() {
  local now="$1"; shift
  env -i PATH="$PATH" HOME="$T" SPOOL_ROOT="$L/spool" SPOOL_TEST=1 RHYTHM_NOW="$now" WORK_WINDOW_ALLOW_WORKTREE=1 \
    WORK_WINDOW_LANES_SCAN_CMD="cat $L/scan" WORK_WINDOW_LANES_HANDOFF_CMD="$L/bin/handoff" WORK_WINDOW_LANES_STOP_CMD="$L/bin/stop" \
    WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore" WORK_WINDOW_LANES_GATE_CMD="$L/bin/gate" WORK_WINDOW_LANES_SEND="$L/bin/send" "$@"
}
# crons SKIP NOW: one minute of the box - every row of the real manifest whose script ticks the work
# windows, minus the rows SKIP names, as do_install_box_crons selects them (roles empty on both)
crons() {
  local skip="$1" now="$2" name script
  while IFS='|' read -r name _ script _; do
    [[ "$name" =~ ^[[:space:]]*(#|$) ]] && continue
    name="${name//[[:space:]]/}"; script="${script//[[:space:]]/}"
    [[ "$script" == src/bash/scripts/work-window-cron.sh ]] || continue
    [[ " ${skip//,/ } " == *" $name "* ]] && continue
    box_env "$now" BOX_CRONS_SKIP="$skip" bash "$PROJ_ROOT/$script" >>"$L/crons.out" 2>&1
  done <"$M"
}

# --- 2. the red test --------------------------------------------------------------------------
reset_l
crons "lane-rotate" 2026-12-01T07:00Z
check "2. lane-rotate skipped, Tue 08:00 CET: the refactor lane closed (handoff, record), the bug lane runs on" \
  'held c-100 && ! held c-102 && [ "$(n "$L/handoff.log" c-100)" = 1 ] && [ "$(n "$L/stop.log")" = 1 ]'
check "2. one CLOSED line in lanes.log" '[ "$(n "$L/spool/dispatch/work-window/lanes.log" " CLOSED ")" = 1 ]'
crons "lane-rotate" 2026-12-01T13:00Z
check "2. inside the window: no second close, no restore" '[ "$(n "$L/stop.log")" = 1 ] && [ ! -e "$L/restore.log" ] && held c-100'
crons "lane-rotate" 2026-12-01T19:00Z
check "2. Tue 20:00 CET: restored once, the record gone" '[ "$(n "$L/restore.log" c-100)" = 1 ] && ! held c-100'
crons "lane-rotate" 2026-12-01T19:01Z
check "2. the next minute restores nothing more" '[ "$(n "$L/restore.log")" = 1 ]'
reset_l; crons "lane-rotate" 2026-12-05T07:00Z
check "2. a Saturday 08:00: nothing closed" '! held c-100 && [ ! -e "$L/stop.log" ]'

# --- 3. off at the opening edge -------------------------------------------------------------
reset_l; crons "" 2026-12-01T07:00Z; a=0; held c-100 && a=1
crons "" 2026-12-01T21:30Z
check "3. off at 20:00 CET, back at 22:30: its first tick restores the lane" '[ "$a" = 1 ] && [ "$(n "$L/restore.log" c-100)" = 1 ] && ! held c-100'

# --- 4. skip by its own name ------------------------------------------------------------------
reset_l; box_env 2026-12-01T07:00Z BOX_CRONS_SKIP="gc,work-window" bash "$W" >/dev/null 2>&1
rc=$?; export rc  # read by check's eval
check "4. BOX_CRONS_SKIP names work-window: rc 0, nothing closed" '[ "$rc" = 0 ] && ! held c-100 && [ ! -e "$L/spool/dispatch/work-window/lanes.log" ]'
printf 'BOX_CRONS_SKIP="lane-rotate work-window"\n' >"$T/skip-both.env"; printf 'BOX_CRONS_SKIP="lane-rotate"\n' >"$T/skip-rot.env"
reset_l; box_env 2026-12-01T07:00Z SPOOL_BOX_ENV="$T/skip-both.env" bash "$W" >/dev/null 2>&1
export a=0; held c-100 && a=1
box_env 2026-12-01T07:00Z SPOOL_BOX_ENV="$T/skip-rot.env" bash "$W" >/dev/null 2>&1
check "4. read from box.env: work-window in it skips, lane-rotate alone does not" '[ "$a" = 0 ] && held c-100'

# --- 5. the action's lock ---------------------------------------------------------------------
reset_l; mkdir -p "$L/spool/dispatch/work-window"
( exec 9>>"$L/spool/dispatch/work-window/lanes.lock"; flock 9; box_env 2026-12-01T07:00Z bash "$W" >"$T/locked.out" 2>&1; echo $? >"$T/locked.rc" )
check "5. another tick holds the lock: rc 0, nothing closed" '[ "$(cat "$T/locked.rc")" = 0 ] && ! held c-100 && [ ! -e "$L/stop.log" ]'
box_env 2026-12-01T07:00Z bash "$W" >/dev/null 2>&1
check "5. the lock free: the next tick closes" 'held c-100 && [ "$(n "$L/stop.log")" = 1 ]'

# --- 6. lane-rotate-cron.sh: the tick first, then the rotation ----------------------------
O="$T/orc"; mkdir -p "$O/src/bash/scripts" "$O/lib/bash/funcs" "$T/rs/dispatch/work-window"
cp "$PROJ_ROOT/src/bash/scripts/lane-rotate-cron.sh" "$W" "$O/src/bash/scripts/"
cp "$PROJ_ROOT/lib/bash/funcs/spl-cloud-cnf.func.sh" "$O/lib/bash/funcs/"
cat >"$O/run" <<'RUN'
#!/bin/bash
case "$2" in
  do_spl_work_window_lanes) exec 9>>"$SPOOL_ROOT/dispatch/work-window/lanes.lock"
    flock -n 9 || { echo skip >>"$SPOOL_ROOT/order.log"; exit 0; }; echo tick >>"$SPOOL_ROOT/order.log" ;;
  do_spl_lane_rotate) echo rotate >>"$SPOOL_ROOT/order.log" ;;
esac
RUN
chmod +x "$O/run"
LCK="$T/rs/dispatch/work-window/lanes.lock"
# blocked: lane-rotate-cron.sh waits in flock on the lock (an event, never a nap)
blocked() { local p; for p in /proc/[0-9]*/cmdline; do { tr '\0' ' ' <"$p"; } 2>/dev/null | grep "^flock -w [0-9]* $LCK true" >/dev/null && return 0; done; return 1; }
# order SCRIPT: the other row's tick holds the lock; it ends once lane-rotate-cron.sh waits or rotated
order() {
  rm -f "$T/rs/order.log"
  ( exec 9>>"$LCK"; flock 9; echo hold >>"$T/rs/order.log"
    for _ in $(seq 300); do grep -q rotate "$T/rs/order.log" 2>/dev/null && break; blocked && break; sleep 0.1; done
    echo tick-end >>"$T/rs/order.log" ) &
  local h=$!
  for _ in $(seq 100); do grep -q hold "$T/rs/order.log" 2>/dev/null && break; sleep 0.1; done
  env -i PATH="$PATH" SPOOL_ROOT="$T/rs" BOX_CRONS_SKIP="${SKIP:-}" LANE_ROTATE_WW_WAIT_S=30 bash "$1" >/dev/null 2>&1
  wait "$h"; paste -sd' ' "$T/rs/order.log"
}
got="$(order "$O/src/bash/scripts/lane-rotate-cron.sh")"
check "6. the other row's tick runs: lane-rotate's tick skips, the rotation starts after it ends (got '$got')" '[ "$got" = "hold skip tick-end rotate" ]'
sed '/flock -w /d; /say "WARN the work-window tick still runs/d' "$O/src/bash/scripts/lane-rotate-cron.sh" >"$O/src/bash/scripts/lane-rotate-nowait.sh"
got="$(order "$O/src/bash/scripts/lane-rotate-nowait.sh")"
check "6. RED CONTROL: without the wait the rotation starts while the tick runs (got '$got')" '[ "$got" = "hold skip rotate tick-end" ]'
rm -f "$T/rs/order.log"; env -i PATH="$PATH" SPOOL_ROOT="$T/rs" bash "$O/src/bash/scripts/lane-rotate-cron.sh" >/dev/null 2>&1
got="$(paste -sd' ' "$T/rs/order.log")"
check "6. alone: the tick, then the rotation (got '$got')" '[ "$got" = "tick rotate" ]'
rm -f "$T/rs/order.log"; env -i PATH="$PATH" SPOOL_ROOT="$T/rs" BOX_CRONS_SKIP=work-window bash "$O/src/bash/scripts/lane-rotate-cron.sh" >/dev/null 2>&1
got="$(paste -sd' ' "$T/rs/order.log")"
check "6. work-window in BOX_CRONS_SKIP: no tick from lane-rotate either, the rotation runs (got '$got')" '[ "$got" = "rotate" ]'

echo "work-window-cron: $fails failure(s)"
[ "$fails" = 0 ]
