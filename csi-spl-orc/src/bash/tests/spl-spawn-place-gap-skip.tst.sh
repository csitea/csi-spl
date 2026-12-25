#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9093 (owner HUM-10, poll 3f3c2b53 = B, msg d05420ec; poll
#          bd638d0e = A, msg 942d1a7f): a priority 1, review, land or takeover
#          row skips the gap after a launch when the picked box is >= 50 % idle.
#          Real spl_spawn_place_tick, _no_room, _gap_hold and _band; the other
#          holds, the launch and the box readings are stubs.
#   1. a launch 1 min ago, no progress, the picked box 60 % idle: the second
#      priority 1 row, a P2 -reviewer, -land-<sha>, -takeover and -takeover-r2
#      row, and a ci row are taken; the same on this box, read live
#   2. CONTROLS that wait: 40 % idle (49.9 too), an ordinary P2 author row, a
#      near slug, a panel slug that is no seat, a flagged author row ahead of
#      the review row (the order does not change), no reading, no cpu_pct
#   3. every other rule stays: window ceiling, load hold, a failed last launch,
#      a pin read on its own box, a launcher HOLD tries no second row
#   4. THE BURST GUARD: a reading from before the last start is not used, on
#      another box and on this one; 5 waiting rows, one tick after another on
#      one sample -> 1 start, a new sample -> 1 more; this box's state file
#      unreadable or corrupt, or a collector that says it measured 250 ms
#      only -> no reading, the gap holds
#   5. the mark: env, cnf, default 50, 0 = off, a bad value = no skip + WARN
#   6. the launch arms this box's next reading (spl_spawn_place_launch)
#   7. SPL-9352: an ordinary P2..P5 row skips too, on a reading at least
#      SPAWN_PLACE_GAP_OPEN_S (90 s) past the last start, on another box and on
#      this one; under it, under the mark, or on a sample that is old, missing,
#      0 or dated in the future -> waits; one start per sample
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh, copied into
# src/bash/run so its siblings load>.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
PLACE_FUNC="${PLACE_FUNC:-$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1
A="$T/asks"; mkdir -p "$A" "$T/spool" "$T/briefs"
# this box's collector: keeps the read's time as the real one does, prints CPU.
# With a previous read it cannot use (no file, unreadable, not JSON) it measures
# 250 ms, says so on stderr, saves a new read and exits 0 (box_cpu_state.go);
# CPU_SAID = its stderr line for any other case
cat >"$T/collector" <<'STUB'
#!/usr/bin/env bash
[ "$1 $2" = "box-stats sample" ] || exit 2
jq -e . "$SPL_BOX_CPU_STATE" >/dev/null 2>&1 || CPU_SAID="over a 250 ms window (unreadable previous sample)"
[ -z "${CPU_SAID:-}" ] || echo "box sample: cpu_pct ${CPU_HERE:-null} $CPU_SAID, over all 8 cores" >&2
rm -f "$SPL_BOX_CPU_STATE"
mkdir -p "$(dirname "$SPL_BOX_CPU_STATE")"; echo '{}' >"$SPL_BOX_CPU_STATE"
echo "{\"box\": \"box-a\", \"cpu_pct\": ${CPU_HERE:-null}}"
STUB
chmod +x "$T/collector"

row() {  # ID PRIO [CLASS] [PLACEMENT]
  jq -n -c --arg i "$1" --argjson p "$2" --arg c "${3:-bug}" --arg pl "${4:-claude:lane-$1}" \
    '{ask_id: $i, state: "queued", class: $c, priority: $p, placement: $pl, position: 0, queue_len: 0}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})'; }
ago() { touch -d "@$(( $(date +%s) - $1 ))" "$2"; }
launched() { echo "c-900@box-b" >"$A/.place.agent"; ago "$1" "$A/.place.last"; ago "$1" "$A/.place.agent"; }  # S_AGO
sample() {  # IDLE S_AGO: box-b's latest hub sample (an older one of 99 % idle before it)
  jq -n --argjson c "$(jq -n "100 - $1")" --arg t "$(date -u -d "@$(( $(date +%s) - $2 ))" +%FT%T.5Z)" \
    '{rows: [{box: "box-b", at: "2020-01-01T00:00:00Z", cpu_pct: 1}, {box: "box-b", at: $t, cpu_pct: $c}, {box: "box-c", at: $t, cpu_pct: 99}]}' >"$T/stats.json"
}

# the load pick: PICK, or PICK_FULL when the placer leaves its full box out (BOX_PICK_FULL, SPL-9352)
printf '%s\n' '#!/usr/bin/env bash' 'if [ -n "${BOX_PICK_FULL:-}" ]; then echo "pick=$PICK_FULL"; else echo "pick=$PICK"; fi' >"$T/pick"
chmod +x "$T/pick"

# tick ROWS [env...]: one real tick; $T/took = the asks launched
tick() {
  printf '%s' "$1" >"$T/q.json"; : >"$T/took"; shift
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@box-a \
    RHYTHM_NOW=2026-01-15T12:00Z PLACE_FUNC="$PLACE_FUNC" SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" A="$A" ASKS_BOX=box-a LANE_BOX=box-a \
    LANE_BOX_SPOOL_CMD="$T/collector" SPAWN_PLACE_WINDOWS_CMD="echo ${WINDOWS:-12}" \
    PICK="${PICK:-box-b reason=idle}" PICK_FULL="${PICK_FULL:-hold reason=no box but the full one}" SPAWN_PLACE_PICK_CMD="$T/pick" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-queue.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$PLACE_FUNC"
    spl_spawn_share() { return 1; }
    spl_lane_spool() { [[ "$1 $2" == "box-stats list" ]] && cat "$T/stats.json"; }
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in p1_hold paused_hold work_window_hold home_hold review_vendor agy_hold away_hold pin_hold agy_box_hold dark_hold after_hold; do
      [[ $f == p1_hold ]] && n=2 || n=1; eval "spl_spawn_place_$f() { printf %s \"\$$n\"; }"; done
    spl_spawn_place_band_sample() { :; }; spl_spawn_place_burn_hub() { :; }
    spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }
    spl_spawn_place_take() {  # a launch as spl_spawn_place_launch leaves it
      jq -r .ask_id <<<"$2" >>"$T/took"; [[ -z "${HOLD:-}" ]] || return 10
      touch "$A/.place.last"; echo c-901@box-b >"$A/.place.agent"
      ! declare -F spl_spawn_place_gap_arm >/dev/null || spl_spawn_place_gap_arm; }
    spl_spawn_place_tick c-001@box-a' _ "$PROJ_ROOT" >"$T/out" 2>&1
}
took() { paste -sd' ' "$T/took" 2>/dev/null; }
why() { tail -c 500 "$T/out"; }
waits() { [[ -z "$(took)" ]] && grep -q "INFO hold: the last placement started under " "$T/out"; }
takes() { [[ "$(took)" == "$1" ]]; }
P2="$(row a2 2)"

# 1. the rows that skip ----------------------------------------------------------
P1Q="$(q "$(row p1b 1)")"
launched 60; sample 60 20; tick "$P1Q"
takes p1b && grep -q "INFO gap skip: ask p1b (claude:lane-p1b, priority 1) starts now: box-b is 60% idle >= 50%" "$T/out" &&
  pass "1 the second priority 1 row, 1 min after the first's launch, box 60 % idle -> taken" || fail "1 p1: took '$(took)' $(why)"
for s in grok:c003-spl1-reviewer claude:c003-spl1-land-fe236be4 claude:c003-spl1-takeover claude:c003-spl1-r3-takeover claude:c003-spl1-takeover-r2; do
  launched 60; sample 60 20; tick "$(q "$P2" "$(row R 2 bug "$s")")"
  takes R && pass "1 a P2 $s row behind an author row -> taken" || fail "1 $s: took '$(took)' $(why)"
done
launched 60; sample 60 20; tick "$(q "$(row C 3 ci)")"
takes C && pass "1 a ci row (priority 1) -> taken" || fail "1 ci: took '$(took)' $(why)"
launched 60; sample 50 20; tick "$P1Q"
takes p1b && pass "1 exactly 50 % idle -> taken" || fail "1 at 50: took '$(took)' $(why)"
here() { echo '{"rows": []}' >"$T/stats.json"; mkdir -p "$A/.place.cpu"; echo '{}' >"$A/.place.cpu/cpu-state.json"; ago "$1" "$A/.place.cpu/cpu-state.json"; }  # S_AGO
launched 60; here 59; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=35.2
takes p1b && grep -q "box-a is 64% idle" "$T/out" && pass "1 the picked box is this one: read live, 64 % -> taken" || fail "1 here: took '$(took)' $(why)"

# 2. controls: the gap holds -------------------------------------------------------
launched 60; sample 40 20; tick "$P1Q"
waits && grep -q "INFO no gap skip for ask p1b: box-b is 40% idle, under 50%" "$T/out" && pass "2 CONTROL 40 % idle -> waits" || fail "2 40: took '$(took)' $(why)"
launched 60; sample 49.9 20; tick "$P1Q"
waits && pass "2 CONTROL 49.9 % idle -> waits" || fail "2 49.9: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$(q "$P2" "$(row a2b 2)")"
waits && pass "2 CONTROL an ordinary P2 author row, a sample 40 s past the last start -> waits" || fail "2 author: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$(q "$P2" "$(row n1 2 bug claude:c003-takeover-redo)" "$(row n2 2 bug claude:c003-landing)" "$(row n3 2 bug claude:c003-panel-seat-no-ui-swap)")"
waits && pass "2 CONTROL near slugs (-takeover-redo, -landing, -panel-seat-no-ui-swap) are ordinary rows, a sample 40 s past the last start -> wait" || fail "2 near: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$(q "$(row F 2 feature | jq -c '.flag = "urgent"')" "$(row R 2 bug grok:c003-spl1-reviewer)")"
waits && pass "2 CONTROL a flagged author row the band takes first -> the gap holds, the order does not change" || fail "2 flag: took '$(took)' $(why)"
launched 60; echo '{"rows": []}' >"$T/stats.json"; tick "$P1Q"
waits && pass "2 CONTROL no sample of the box -> waits" || fail "2 no sample: took '$(took)' $(why)"
launched 60; sample 90 20; jq '.rows[1].cpu_pct = null' "$T/stats.json" >"$T/s" && mv "$T/s" "$T/stats.json"; tick "$P1Q"
waits && pass "2 CONTROL a sample with no cpu_pct -> waits" || fail "2 null cpu: took '$(took)' $(why)"

# 3. every other rule stays --------------------------------------------------------
launched 60; sample 90 20; WINDOWS=40 tick "$P1Q"
[[ -z "$(took)" ]] && grep -q "hold: agent windows 40 >= the ceiling 40" "$T/out" && pass "3 the window ceiling holds while no other box takes the row" || fail "3 windows: took '$(took)' $(why)"
launched 60; sample 90 20; PICK="hold reason=every box CORDONED" tick "$P1Q"
[[ -z "$(took)" ]] && pass "3 the load pick's hold (load, cordon) holds" || fail "3 pick: took '$(took)' $(why)"
launched 60; ago 300 "$A/.place.agent"; sample 90 20; tick "$P1Q"
waits && pass "3 the last launch failed (no lane named) -> waits, no retry every tick" || fail "3 failed launch: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$(q "$(row p1c 1 bug claude:hand-box-c-x)")" SPAWN_PLACE_BOXES=box-c
waits && grep -q "box-c is 1% idle" "$T/out" && pass "3 a row pinned to box-c is judged on box-c (1 % idle), not on the picked box" || fail "3 pin: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$(q "$(row p1b 1)" "$(row p1c 1)")" HOLD=1
takes p1b && pass "3 the launcher holds the row -> no second row is tried in the gap" || fail "3 HOLD: took '$(took)' $(why)"

# 4. the burst guard ---------------------------------------------------------------
launched 60; sample 90 90; tick "$P1Q"
waits && pass "4 box-b's sample is from before the last start -> waits" || fail "4 stale: took '$(took)' $(why)"
launched 60; here 90; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5
waits && pass "4 this box: the read is from before the last start -> waits" || fail "4 stale here: took '$(took)' $(why)"
launched 5; here 5; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5
waits && pass "4 this box: measured over 5 s only -> waits for the next tick" || fail "4 short here: took '$(took)' $(why)"
many=(); for i in 1 2 3 4 5; do many+=("$(row "r$i" 2 bug "grok:c003-spl$i-reviewer")"); done
launched 60; sample 90 20; n=0
for i in 1 2 3 4 5; do tick "$(q "${many[@]:$n}")"; [[ -z "$(took)" ]] || n=$((n + 1)); done
[[ $n == 1 ]] && pass "4 five review rows, five ticks on one sample -> 1 start" || fail "4 burst: $n starts $(why)"
ago 30 "$A/.place.last"; ago 30 "$A/.place.agent"; sample 90 10; tick "$(q "${many[@]:1}")"
takes r2 && pass "4 a new sample after that start -> the next row" || fail "4 fresh: took '$(took)' $(why)"
launched 60; here 50; n=0
for i in 1 2 3; do PICK="box-a reason=idle" tick "$(q "${many[@]:$n}")" CPU_HERE=5; [[ -z "$(took)" ]] || n=$((n + 1)); done
[[ $n == 1 ]] && pass "4 this box: three ticks at once -> 1 start" || fail "4 burst here: $n starts $(why)"
launched 60; here 50; chmod 000 "$A/.place.cpu/cpu-state.json"
if [[ -r "$A/.place.cpu/cpu-state.json" ]]; then echo "SKIP: 4 unreadable state file (this user reads mode 000)"
else
  PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5
  waits && pass "4 this box: the state file is unreadable (mode 000) -> waits" || fail "4 unreadable: took '$(took)' $(why)"
fi
rm -f "$A/.place.cpu/cpu-state.json"
launched 60; here 50; echo '{not json' >"$A/.place.cpu/cpu-state.json"; ago 50 "$A/.place.cpu/cpu-state.json"
PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5
waits && pass "4 this box: the state file is corrupt -> waits" || fail "4 corrupt: took '$(took)' $(why)"
ago 30 "$A/.place.cpu/cpu-state.json"; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5
takes p1b && pass "4 this box: the read that replaced the corrupt one, 30 s on -> taken" || fail "4 after corrupt: took '$(took)' $(why)"
launched 60; here 50; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5 CPU_SAID="over a 250 ms window (previous sample from another boot)"
waits && pass "4 this box: the collector says it measured a 250 ms window -> waits" || fail "4 window: took '$(took)' $(why)"
launched 60; here 50; PICK="box-a reason=idle" tick "$P1Q" CPU_HERE=5 CPU_SAID="since the previous sample (50s)"
takes p1b && pass "4 this box: the collector says since the previous sample -> taken" || fail "4 since: took '$(took)' $(why)"

# 5. the mark ----------------------------------------------------------------------
launched 60; sample 40 20; tick "$P1Q" SPAWN_PLACE_GAP_SKIP_IDLE_PCT=40
takes p1b && pass "5 SPAWN_PLACE_GAP_SKIP_IDLE_PCT=40, 40 % idle -> taken" || fail "5 env: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$P1Q" SPAWN_PLACE_GAP_SKIP_IDLE_PCT=0
waits && ! grep -q WARN "$T/out" && pass "5 0 = no skip" || fail "5 off: took '$(took)' $(why)"
launched 60; sample 90 20; tick "$P1Q" SPAWN_PLACE_GAP_SKIP_IDLE_PCT=5o
waits && grep -q "WARN the gap skip's idle mark '5o'" "$T/out" && pass "5 a bad mark -> no skip, one WARN" || fail "5 bad: took '$(took)' $(why)"
if command -v yq >/dev/null; then
  printf 'env:\n  box:\n    fleet_load:\n      gap_skip_idle_pct: 70\n' >"$T/cnf.yaml"
  launched 60; sample 60 20; tick "$P1Q" SPAWN_PLACE_CNF="$T/cnf.yaml"
  waits && grep -q "60% idle, under 70%" "$T/out" && pass "5 the mark from cnf env.box.fleet_load.gap_skip_idle_pct (70)" || fail "5 cnf: took '$(took)' $(why)"
else echo "SKIP: 5 cnf (no yq)"; fi

# 6. the launch path arms the reading ------------------------------------------------
n="$(sed -n '/^spl_spawn_place_launch()/,/^}/p' "$PLACE_FUNC" | grep -A1 '>"$(spool_asks_dir)/.place.agent"' | grep -c '^ *spl_spawn_place_gap_arm;')"
[[ "$n" == 1 ]] && pass "6 spl_spawn_place_launch arms this box's reading right after it names the lane" || fail "6 arm: $n"

# 7. SPL-9352: an ordinary row on a reading 90 s or more past the last start --------
AQ="$(q "$P2")"
want() {  # take|wait NAME [env...]: one tick of the ordinary row, on box-b or (PICK) this box
  local w="$1" n="$2"; shift 2; tick "$AQ" "$@"
  if [[ "$w" == take ]]; then takes a2; else waits; fi && pass "7 $n -> $w" || fail "7 $n -> $w: took '$(took)' $(why)"
}
launched 120; sample 60 20; want take "a P2 author row, box-b's sample 100 s past the last start, 60 % idle"
grep -q "INFO gap skip: ask a2 (claude:lane-a2, priority 2) starts now: box-b is 60% idle >= 50%, read since the last start and at least 90 s past it" "$T/out" &&
  pass "7 the log line names the 90 s" || fail "7 log: $(why)"
launched 120; sample 60 20; tick "$(q "$(row a5 5 feature)")"
takes a5 && pass "7 a P5 author row the same -> take" || fail "7 p5: took '$(took)' $(why)"
launched 120; sample 60 40; want wait "CONTROL box-b's sample 80 s past the last start"
launched 120; sample 40 20; want wait "CONTROL box-b 40 % idle"
grep -q "box-b is 40% idle, under 50%" "$T/out" && pass "7 the 40 % was read, not missing" || fail "7 40 log: $(why)"
launched 120; sample 90 150; want wait "CONTROL an old sample, from before the last start"
launched 120; echo '{"rows": []}' >"$T/stats.json"; want wait "CONTROL no sample of box-b"
launched 120; sample 90 20; jq '.rows |= [.[1] | .at = "0"]' "$T/stats.json" >"$T/s" && mv "$T/s" "$T/stats.json"; want wait "CONTROL a sample dated 0"
launched 120; sample 100 20; want wait "CONTROL a sample with cpu_pct 0"
launched 120; sample 90 -300; want wait "CONTROL a sample dated 5 min in the future"
launched 60; sample 90 -300; tick "$P1Q"
waits && pass "7 CONTROL the same for a priority 1 row -> wait" || fail "7 p1 future: took '$(took)' $(why)"
export PICK="box-a reason=idle"
launched 120; here 100; want take "this box, read over 100 s" CPU_HERE=5
launched 120; here 80; want wait "CONTROL this box, read over 80 s" CPU_HERE=5
launched 120; here 130; want wait "CONTROL this box, an old read, from before the last start" CPU_HERE=5
launched 120; here 100; rm -f "$A/.place.cpu/cpu-state.json"; want wait "CONTROL this box, no read" CPU_HERE=5
launched 120; here 100; want wait "CONTROL this box, cpu_pct 0" CPU_HERE=0
launched 120; here -300; want wait "CONTROL this box, a read dated 5 min in the future" CPU_HERE=5
unset PICK
launched 60; sample 90 20; want take "SPAWN_PLACE_GAP_OPEN_S=30, a sample 40 s past the last start" SPAWN_PLACE_GAP_OPEN_S=30
launched 120; sample 90 20; want wait "a bad SPAWN_PLACE_GAP_OPEN_S" SPAWN_PLACE_GAP_OPEN_S=9o
grep -q "WARN SPAWN_PLACE_GAP_OPEN_S '9o'" "$T/out" && pass "7 and one WARN" || fail "7 bad WARN: $(why)"
launched 120; sample 90 20; n=0; two=("$P2" "$(row a3 2)")
for i in 1 2; do tick "$(q "${two[@]:$n}")"; [[ -z "$(took)" ]] || n=$((n + 1)); done
[[ $n == 1 ]] && pass "7 two ordinary rows, two ticks on one sample -> 1 start" || fail "7 burst: $n starts $(why)"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
