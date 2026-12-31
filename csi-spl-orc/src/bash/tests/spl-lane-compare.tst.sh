#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the comparison of a box's agent windows, processes and live lanes
#          (SPL-9721; owner HUM-10, t1 f11c6364, msg 8e3659e2). A fake /proc,
#          stubbed panes, a stubbed alert; no hub, no tmux, no real process.
#   1. all three the same: no alert; an agent with no id counts as a process
#      and a lane; a paused lane counts only while it still runs; other boxes'
#      and done rows never count
#   2. two apart: the first reading raises nothing, the second in a row ONE
#      alert naming each agent and what it lacks, the third no second one;
#      in order again: that post edited to Cleared
#   3. the limits: 1 apart of 3 is no alert, 2 of 20 (10 %) is none, 3 of 20 is
#   4. a live lane with no window and no process: named after 30 min, not before
#   5. tmux or /proc not read, no rows, another hub's tick: no reading, no alert
#   6. two readings over 15 min apart are not "in a row"
# RED CONTROL: on master the file under test does not exist.
#------------------------------------------------------------------------------
set -uo pipefail
PROJ_ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d) || exit 1
trap 'rm -rf "${T:?}"' EXIT
mkdir -p "$T/al"
cat >"$T/alert" <<'STUB'
#!/usr/bin/env bash
echo "$LANE_ALERT_OP ${LANE_ALERT_MSG:--} $(cat)" >>"$ALERTS"; echo post-1
STUB
chmod +x "$T/alert"
# world "<window ids>" "<process ids>" "<id:state ...>": one box's three
# sources; each world has a fake process table of its own
W=0
world() {
  local i n=100 r=""
  W=$((W + 1)) P="$T/procs-$W"
  : >"$T/panes"; : >"$T/pids"; mkdir -p "$P/1"
  for i in $1; do echo "0 $i@box-a" >>"$T/panes"; done
  for i in $2; do
    n=$((n + 1)); mkdir -p "$P/$n"; printf 'PPid:\t1\n' >"$P/$n/status"; printf 'X=1\0' >"$P/$n/environ"
    printf '%s\0' claude --name "$i@box-a" >"$P/$n/cmdline"
    [[ "$i" != ad-hoc ]] || echo "$n shell" >>"$T/pids"
  done
  : >"$P/1/cmdline"
  for i in $3; do r+="${r:+,}{\"agent_id\":\"${i%%:*}\",\"agent_box\":\"${4:-box-a}\",\"state\":\"${i#*:}\"}"; done
  ROWS="[$r]"
}
tick() {
  env SPOOL_ROOT="$T/spool" LANE_BOX=box-a LANE_FLEET=main LANE_ENV=prd LEASE_ENV=prd ROWS="$ROWS" ALERTS="$T/alerts" LANE_ALERT_CMD="$T/alert" LANE_ALERT_DIR="$T/al" \
    LANE_PANES_CMD="cat $T/panes" LANE_PANE_PIDS_CMD="cat $T/pids" LANE_PROC_ROOT="$P" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*" >&2; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-map.func.sh"; source "'"$PROJ_ROOT"'/src/bash/run/spl-lane-compare.func.sh" || exit 9
    spl_lane_compare_tick "$ROWS" "$(spl_lane_live_here)"' 2>"$T/err"
}
ids() { local i; for i in $(seq "$1" "$2"); do printf 'c-%03d%s ' "$i" "${3:-}"; done; }
alerts() { grep -c "^$1 " "$T/alerts" 2>/dev/null || true; }
ST="$T/al/lane-compare.box-a.json"
# each case is a new alarm: its clear's leftover goes too (a return within
# LANE_ALERT_GAP_S of a clear re-opens that post, SPL-10267)
reset() { rm -f "$T/al/lane-compare.box-a" "$T/al/lane-compare.box-a.cleared" "$ST"; : >"$T/alerts"; }

# 1. in order
reset; world "$(ids 101 103)" "$(ids 101 103) ad-hoc" "$(ids 101 102 :live) c-103:paused c-104:paused c-105:done"; tick
jq -e '.windows == 4 and .procs == 4 and .lanes == 4 and .miss == [] and .off == 0' "$ST" >/dev/null 2>&1 && [[ "$(alerts post)" == 0 ]] &&
  pass "1. windows, processes and lanes the same (one agent with no id, one paused lane that runs): no alert" || fail "1. $(cat "$ST" "$T/err" 2>&1)"
world "" "" "$(ids 101 109 :live)" box-b; tick
jq -e '.lanes == 0' "$ST" >/dev/null 2>&1 && pass "1. another box's rows never count" || fail "1. box-b: $(cat "$ST" 2>&1)"

# 2. two apart, twice
reset; world "$(ids 101 105)" "$(ids 101 105)" "$(ids 103 105 :live)"; tick
[[ "$(alerts post)" == 0 ]] && jq -e '.apart and .off == 1' "$ST" >/dev/null 2>&1 && pass "2. one reading apart: no alert yet" || fail "2. first: $(cat "$ST" "$T/alerts" 2>&1)"
tick; tick
[[ "$(alerts post)" == 1 ]] && grep -q 'box-a: 5 windows, 5 processes, 3 lanes; c-101: no lane; c-102: no lane' "$T/alerts" &&
  pass "2. the second in a row: one alert with the numbers and the ids, the third adds none" || fail "2. alert: $(cat "$T/alerts" "$T/err" 2>&1)"
world "$(ids 101 105)" "$(ids 101 105)" "$(ids 101 105 :live)"; tick
[[ "$(alerts clear)" == 1 && "$(alerts post)" == 1 ]] && grep -q '^clear post-1 Cleared ' "$T/alerts" && pass "2. in order again: the same post edited to Cleared" || fail "2. clear: $(cat "$T/alerts")"

# 3. the limits
for c in "3 1 0" "20 2 0" "20 3 1"; do
  read -r n d want <<<"$c"; reset; world "$(ids 101 $((100 + n)))" "$(ids 101 $((100 + n)))" "$(ids 101 $((100 + n - d)) :live)"; tick; tick
  [[ "$(alerts post)" == "$want" ]] && pass "3. $d apart of $n: $want alert(s)" || fail "3. $c: $(cat "$T/alerts" "$ST" 2>&1)"
done

# 4. a live lane that runs nowhere
reset; world "$(ids 101 105)" "$(ids 101 105)" "$(ids 101 106 :live)"; tick; tick
[[ "$(alerts post)" == 0 ]] && jq -e '.gone | keys == ["c-106"]' "$ST" >/dev/null 2>&1 && pass "4. c-106 has no window and no process: under 30 min nothing is raised" || fail "4. young: $(cat "$ST" "$T/alerts" 2>&1)"
jq -c '.gone["c-106"] -= 1801' "$ST" >"$ST.n" && mv "$ST.n" "$ST"; tick; tick
[[ "$(alerts post)" == 1 ]] && grep -q 'no window and no process for 30 min or more: c-106\.' "$T/alerts" && pass "4. past 30 min: one alert names c-106" || fail "4. old: $(cat "$ST" "$T/alerts" 2>&1)"

# 5. nothing read, nothing said
reset; world "$(ids 101 105)" "$(ids 101 105)" ""
tick LANE_PANES_CMD=false; tick LANE_PROC_ROOT="$T/none"; tick LEASE_ENV=dev; ROWS=""; tick
[[ ! -e "$ST" && "$(alerts post)" == 0 ]] && pass "5. tmux or /proc not read, another hub's tick, no rows: no reading, no alert" || fail "5. $(cat "$ST" "$T/alerts" 2>&1)"

# 6. not in a row
reset; world "$(ids 101 105)" "$(ids 101 105)" ""; tick; jq -c '.at -= 901' "$ST" >"$ST.n" && mv "$ST.n" "$ST"; tick
[[ "$(alerts post)" == 0 ]] && jq -e '.off == 1' "$ST" >/dev/null 2>&1 && pass "6. the last reading 15 min old: this one is a first" || fail "6. $(cat "$ST" "$T/alerts" 2>&1)"

echo "---"
if [[ $fails -gt 0 ]]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "OK: all spl-lane-compare checks passed"
