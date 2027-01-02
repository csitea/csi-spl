#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9542 (owner HUM-10, t1 159bec58): while a box is under its load
#          band one run of the placer starts several lanes, with no gap, until
#          the load that is coming reaches the band (spec 157 section 4.11).
#          Real do_spl_spawn_place (the holder's run), _tick, _p1_hold, _no_room,
#          _gap_hold, _band and the fill; the other holds, the launch and the
#          box pick are stubs, the queue is a file. Sandbox SPOOL_ROOT only.
#   1. an idle box gets N starts in one run, each row once; the next run waits
#   2. it stops when the coming load reaches the band; starts by hand count
#   3. a box in its band, throttled, held, degraded: no fill, one start a run
#   4. the window ceiling (here and on a far box) and PRIO-01 hold in one run
#   5. the cordon: spawn-wait is lifted, heat / a person / no reason is obeyed
#   6. a row the launcher holds is tried once; a failed launch keeps its gap
#   7. the 10 min line: which rule held the box, once per hour
#   8. the settings: cnf, 0 = off, a bad value
#   9. one read, several starts: the slow reads once a run; what changed since
#      (a priority 1 row, a row that left or moved, the box) counts at each start
#  10. an acked row holds only itself, and counts as load that is coming
#  11. SPL-9674: the second and later starts of a run keep the strict priority
#      order, reviews, takeovers and landings included
#  13. SPL-9730: a start whose result is not known holds only its own row, counts
#      as coming on its box, and its ask never gets a second lane; the slow round
#      line; the measured load of one start
#  12. starts on another box go side by side (4.13): a stub launcher ends when told
#  14. SPL-9730: so do starts on the placer's own box, under every limit
# RED control: PLACE_FUNC=<origin/master's spl-spawn-place.func.sh, copied into
# src/bash/run so its siblings load>.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
PLACE_FUNC="${PLACE_FUNC:-$PROJ_ROOT/src/bash/run/spl-spawn-place.func.sh}"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1: took '$(took)' $(tail -c 700 "$T/out" 2>/dev/null)"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
A="$T/asks"; C="$T/spool/dispatch/cordon"
reset() { rm -rf "${A:?}" "$T/spool"; mkdir -p "$A" "$C" "$T/briefs"; : >"$T/sent"; LIVE=5; }

row() {  # ID PRIO [PLACEMENT]
  jq -n -c --arg i "$1" --argjson p "$2" --arg pl "${3:-claude:lane-$1}" \
    '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: $pl, enqueued_at: $i}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})' >"$T/q.json"; }
five() { q "$(row r1 2)" "$(row r2 2)" "$(row r3 2)" "$(row r4 2)" "$(row r5 2)"; }
box() { printf 'BOX %s  load5 %s  cpus %s  0%%  x  band %s (box)%s  idle 60%% mem 40 GB\n' "$1" "$2" "$3" "$4" "${5:-}"; }  # NAME LOAD5 CPUS BAND [MARK]
picks() { printf '%s\n' "$@" "pick=box-a reason=idle" >"$T/pick"; }  # BOX lines
ago() { touch -d "@$(( $(date +%s) - $1 ))" "$2"; }
launched() { echo "c-900@box-a" >"$A/.place.agent"; ago "$1" "$A/.place.last"; ago "$1" "$A/.place.agent"; }

run() {  # [env...]: one run of the placer; $T/took = "<ask> <box>" per launch
  : >"$T/took"; : >"$T/calls"
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@box-a \
    RHYTHM_NOW=2026-01-15T12:00Z PLACE_FUNC="$PLACE_FUNC" SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" A="$A" ASKS_BOX=box-a LANE_BOX=box-a \
    LIVE="$LIVE" WIN="${WIN:-12}" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-queue.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$1/src/bash/run/spl-box-cordon.func.sh"
    source "$PLACE_FUNC"
    spl_asks_init() { LANE_MODE=hub; }; spl_asks_holder() { echo c-001@box-a; }
    spl_box_cordon_publish() { :; }
    spl_spawn_q_send() { printf "%s|%s|%s\n" "$2" "$3" "$5" >>"$T/sent"; }
    spl_spawn_share() { return 1; }
    spl_lane_spool() {
      [[ "$1" != box-beat ]] || { jq -n -c --arg b "${BEAT:-}" "{rows: [{box: \$b, beat_at: (now + 60 | todate)}]}"; return; }
      [[ "$1 $2" != "box-stats list" ]] || jq -n --argjson l "$LIVE" "{rows: [{box: \"box-b\", at: \"2026-01-01T00:00:00Z\", agents_live: \$l}]}"; }
    [[ -n "${REAL_WIN:-}" ]] || spl_spawn_place_windows() { echo $(( WIN + $(wc -l <"$T/took") )); }
    [[ -n "${REAL_PICK:-}" ]] || spl_spawn_place_pick_out() {  # the cordons are read live, as the real pick does
      local l u; while IFS= read -r l; do
        set -- $l; u="$(spl_box_cordon_active | jq -r --arg b "${2:-}" ".[\$b] // empty | todate")"
        [[ "$1" != BOX || -z "$u" ]] || l="${l/ (box)/ (box)  CORDONED (until $u)}"; printf "%s\n" "$l"; done <"$T/pick"; }
    spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }
    [[ -n "${REAL_FREE:-}" ]] || spl_spawn_place_acked_free() { return 1; }; spl_spawn_place_holds_send() { :; }
    spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_mark() { jq -c "[.[] | . + {_l: true, _h: false, _k: false}]" <<<"$1"; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }
    for f in paused_hold work_window_hold home_hold review_vendor agy_hold away_hold pin_hold agy_box_hold dark_hold after_hold; do
      eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    for f in spl_spawn_group_feed spl_spawn_brief_fetch spl_spawn_place_acked_free spl_spawn_after_alarm spl_spawn_place_pin_hold spl_spawn_place_agy_hold spl_spawn_place_after_hold; do
      eval "_n_$(declare -f $f)"; eval "$f() { echo $f >>\"\$T/calls\"; _n_$f \"\$@\"; }"; done
    spl_spawn_place_band_sample() { :; }; spl_spawn_place_burn_hub() { :; }; spl_spawn_place_gap_sample() { return 1; }
    spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }
    [[ -n "${REAL_LAUNCH:-}" ]] || spl_spawn_place_take() {  # a launch as spl_spawn_place_launch leaves it
      local id b n; id="$(jq -r .ask_id <<<"$2")"; b="$(jq -r "._b // \"box-a\"" <<<"$2")"
      [[ " ${HOLD:-} " != *" $id "* ]] || { echo "$id" >>"$T/held"; return 10; }
      echo "$id $b" >>"$T/took"; touch "$A/.place.last"
      [[ " ${BREAK:-} " != *" $id "* ]] || { touch -d "1 hour ago" "$A/.place.agent"; return 0; }
      jq -c --arg i "$id" "[.[] | select(.ask_id != \$i)]" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"
      [[ -z "${THEN:-}" ]] || { jq -c "$THEN" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }  # the queue changes during the start
      n="$(cat "$T/n" 2>/dev/null || echo 100)"; echo $((n + 1)) >"$T/n"
      echo "c-$n@$b" >"$A/.place.agent"; spl_spawn_place_gap_arm; }
    [[ -z "${REAL_LAUNCH:-}" ]] || eval "$REAL_LAUNCH"
    do_spl_spawn_place' _ "$PROJ_ROOT" >"$T/out" 2>&1
}
took() { paste -sd, "$T/took" 2>/dev/null; }
is() { if [[ "$(took)" == "$2" ]]; then pass "$1"; else fail "$1 (want '$2')"; fi; }  # NAME WANT

# 1. an idle box ------------------------------------------------------------------
reset; five; picks "$(box box-a 2 25 70..85)"; run
is "1 box-a at 8 % of 25 cores, band 70..85: three starts in one run, each row once" "r1 box-a,r2 box-a,r3 box-a"
run; is "1 the next run, right after: two more, no gap" "r4 box-a,r5 box-a"
reset; five; picks "$(box box-a 2 25 70..85)"; launched 20; run
is "1 a launch 20 s ago does not hold it: no gap" "r1 box-a,r2 box-a,r3 box-a"
reset; five; launched 20; picks "$(box box-a 19 25 70..85)" "$(box box-b 2 16 70..90)"; run
is "1 the picked box is in its band, another one under it: the starts go there" "r1 box-b,r2 box-b,r3 box-b"
reset; q "$(row r1 2 claude:hand-box-b-x)" "$(row r2 2)"; launched 20; picks "$(box box-a 2 25 70..85)" "$(box box-b 15 16 70..90)"; run SPAWN_PLACE_BOXES=box-b
is "1 the first row is pinned to a box in its band: the order does not change, the gap holds" ""

# 2. the coming load --------------------------------------------------------------
reset; five; picks "$(box box-a 14 25 70..85)"; run
is "2 56 % + 2 starts of 8 % = 72 %: two starts, not three" "r1 box-a,r2 box-a"
run; is "2 the next run: the band is reached by what is coming, the gap holds" ""
ago 700 "$A/.place.last"; ago 700 "$A/.place.agent"; run
is "2 the gap is over, 72 % is in its band, 80 % too: the ordinary single start" "r3 box-a"
ago 700 "$A/.place.last"; ago 700 "$A/.place.agent"; run
is "2 one more would be 88 %, over its high mark: none, though the gap is over" ""
grep -q "INFO hold: box-a was filled: load5 56.0% of its cores, 88.0% with 3 start(s) coming and one more, over its band 70..85" "$T/out" && pass "2 and the hold line says so" || fail "2 hold line"
reset; five; launched 20; picks "$(box box-a 10.6 16 70..80)"; run
is "2 66 % + 12.5 % = 78.7 %: one start" "r1 box-a"
reset; five; launched 20; picks "$(box box-a 11 16 70..80)"; run
is "2 68.7 % + 12.5 % = 81 % is over the high mark: none" ""
reset; five; launched 20; picks "$(box box-a 14 25 70..85)"
for i in 1 2; do jq -n --arg i "$i" --arg t "$(date -u +%FT%TZ)" '{ask_id: $i, state: "done", updated_at: $t, reason: "placed: c-80\($i)@box-a"}' >"$A/h$i.json"; done; run
is "2 two starts by hand (the journal's asks closed placed:) count as coming" ""
sed -i "s/T..:..:..Z/T00:00:00Z/; s/\"20..-/\"2020-/" "$A"/h?.json; run
is "2 CONTROL the same two from long ago do not" "r1 box-a,r2 box-a"

# 3. boxes the fill leaves alone ---------------------------------------------------
for m in "  HW THROTTLE (cpu pressure 26.7 > 15, hw_load 86%): not picked" "  HW HOLD (hw_load 72.3%), no lane beyond the running count: not picked" \
  "  DEGRADED (last beat 300 s)" "  RECOVERING (healthy for 60s < hold 900s)" "  DISK / 91% >= 85%: not picked" "  claude weekly 95% >= 90%: not picked"; do
  reset; five; launched 20; picks "$(box box-a 2 25 70..85 "$m")"; run
  is "3 '${m:2:32}': none" ""
done
reset; five; picks "$(box box-a 19 25 70..85)"; run
is "3 a box in its band: one start a run, as before" "r1 box-a"
reset; five; launched 20; picks "WARN box box-a: no load sample in the last 15m, skipped"; run
is "3 no load sample: none" ""

# 4. the ceiling and PRIO-01 inside one run -----------------------------------------
reset; five; picks "$(box box-a 2 25 70..85)"; WIN=38 run
is "4 38 windows, ceiling 40: two starts" "r1 box-a,r2 box-a"
reset; five; launched 20; picks "$(box box-a 19 25 70..85)" "$(box box-b 2 25 70..85)"; LIVE=39; run
is "4 a far box with 39 agents in its sample: one start, the coming one counts" "r1 box-b"
reset; q "$(row p1 1)" "$(row p2 1)" "$(row r1 2)" "$(row r2 2)"; picks "$(box box-a 2 25 70..85)"; run
is "4 two priority 1 rows go first, then a lower one" "p1 box-a,p2 box-a,r1 box-a"
reset; q "$(row p1 1)" "$(row r1 2)" "$(row r2 2)"; picks "$(box box-a 2 25 70..85)"; : >"$T/held"; run HOLD=p1
is "4 a priority 1 row the launcher holds: no lower row starts past it" ""

# 5. the cordon --------------------------------------------------------------------
cordon() { SPOOL_ROOT="$T/spool" USER=t AGENT_ID=c-001 BOX=box-a CORDON_CMD=on CORDON_MIN="$1" CORDON_REASON="$2" DRY_RUN=0 bash -c '
  do_log() { echo "$*"; }; source "$1/src/bash/run/spl-box-cordon.func.sh"; spl_box_cordon_publish() { :; }; do_spl_box_cordon' _ "$PROJ_ROOT"; }
reset; five; launched 20; picks "$(box box-a 2 25 70..85)"; cordon 2 spawn-wait >/dev/null; run
is "5 a spawn-wait cordon on a box under its band: lifted, three starts" "r1 box-a,r2 box-a,r3 box-a"
[[ ! -e "$C/box-a" ]] && pass "5 and its marker is gone" || fail "5 marker"
for w in heat ""; do
  reset; five; launched 20; picks "$(box box-a 2 25 70..85)"; cordon 240 "$w" >/dev/null; run
  [[ -z "$(took)" && -e "$C/box-a" ]] && pass "5 a cordon with reason '$w' is obeyed and stays" || fail "5 reason '$w'"
done
grep -q "kept, no spawn-wait" <<<"$(cordon 2 spawn-wait)" && ! grep -q spawn-wait "$C/box-a" && pass "5 a spawn-wait never replaces a live cordon of another reason" || fail "5 replace"
reset; five; launched 20; picks "$(box box-a 19 25 70..85)"; cordon 2 spawn-wait >/dev/null; run
[[ -z "$(took)" && -e "$C/box-a" ]] && pass "5 a spawn-wait on a box in its band stays" || fail "5 in band"

# 6. holds and failures -------------------------------------------------------------
reset; five; launched 20; picks "$(box box-a 2 25 70..85)"; : >"$T/held"; run HOLD=r1
is "6 the launcher holds the first row: the next three start" "r2 box-a,r3 box-a,r4 box-a"
[[ "$(cat "$T/held")" == r1 ]] && pass "6 the held row was tried once" || fail "6 held: $(paste -sd, "$T/held")"
reset; five; launched 20; picks "$(box box-a 2 25 70..85)"; run BREAK=r1
is "6 a launch that failed ends the run, its row is not launched again" "r1 box-a"
run; is "6 and keeps its gap in the next run" ""

# 7. the 10 min line ----------------------------------------------------------------
under() { printf 'box-a\t%s\t%s\n' "$(( $(date +%s) - $1 * 60 ))" "$2" >"$A/.place.under"; }  # MIN TOLD
M="  HW THROTTLE (cpu pressure 26.7 > 15, hw_load 86%): not picked"
reset; five; launched 20; picks "$(box box-a 2 25 70..85 "$M")"; run
[[ ! -s "$T/sent" ]] && grep -q "^box-a	[1-9]" "$A/.place.under" && pass "7 first seen under its band: noted, nothing sent" || fail "7 first"
under 11 0; run
grep -q "^c-002@box-a|note|SPAWN QUEUE: box box-a is under its load band for 11 min while a startable row waits; held by: HW THROTTLE (cpu pressure" "$T/sent" &&
  grep -q "WARN box box-a is under its load band" "$T/out" && pass "7 after 10 min: one line, the rule named, in the log and to the dispatch holder" || fail "7 line: $(cat "$T/sent")"
run; [[ "$(wc -l <"$T/sent")" == 1 ]] && pass "7 the next run says nothing (once per hour)" || fail "7 repeat"
under 90 "$(( $(date +%s) - 3700 ))"; run; [[ "$(wc -l <"$T/sent")" == 2 ]] && pass "7 an hour later it says it again" || fail "7 hour"
under 11 0; q "$(row r1 2)"; echo '[]' >"$T/q.json"; run
[[ "$(wc -l <"$T/sent")" == 2 ]] && grep -q "^box-a	0" "$A/.place.under" && pass "7 CONTROL no row waits: nothing sent, the clock starts anew" || fail "7 empty"
under 11 0; five; picks "$(box box-a 19 25 70..85 "$M")"; run
[[ "$(wc -l <"$T/sent")" == 2 ]] && pass "7 CONTROL the box is in its band: nothing sent" || fail "7 in band"

# 8. the settings --------------------------------------------------------------------
reset; five; launched 20; picks "$(box box-a 2 25 70..85)"; run SPAWN_PLACE_FILL_STARTS_PER_TICK=0
is "8 0 = off: the gap holds as before" ""
run SPAWN_PLACE_FILL_STARTS_PER_TICK=x
[[ -z "$(took)" ]] && grep -q "WARN the fill's starts_per_tick 'x' is not a number: no fill" "$T/out" && pass "8 a bad value: no fill, one WARN" || fail "8 bad"
if command -v yq >/dev/null; then
  printf 'env:\n  box:\n    fleet_load:\n      fill: {starts_per_tick: 2, load_per_start: 2.5}\n' >"$T/cnf.yaml"; run SPAWN_PLACE_CNF="$T/cnf.yaml"
  is "8 starts_per_tick 2 from the cnf" "r1 box-a,r2 box-a"
  c="$(yq -o=json -I=0 '.env.box.fleet_load.fill' "$PROJ_ROOT/../csi-spl-cnf/csi-spl/all.env.yaml")"
  [[ "$c" == '{"starts_per_tick":3,"load_per_start":2,"coming_min":10,"alarm_min":10,"alarm_gap_min":60,"in_flight_per_box":3}' ]] && pass "8 the repo's cnf carries the six settings" || fail "8 cnf $c"
else echo "SKIP: 8 cnf (no yq)"; fi

# 9. one read, several starts ----------------------------------------------------------
printf '#!/usr/bin/env bash\necho pick >>"%s/calls"; cat "%s/pick"\n' "$T" "$T" >"$T/pickcmd"; chmod +x "$T/pickcmd"
reset; five; picks "$(box box-a 2 25 70..85)"; run REAL_PICK=1 SPAWN_PLACE_PICK_CMD="$T/pickcmd"
is "9 three starts in one run" "r1 box-a,r2 box-a,r3 box-a"
n="$(sort "$T/calls" | uniq -c | awk '{ printf "%s%s", (NR > 1 ? " " : ""), $1 }')"
[[ "$n" == "2 1 1 1 1 1 1 1" ]] && pass "9 and the slow reads ran once, not once per start (the box pick once with and once without a vendor)" || fail "9 slow reads: $(sort "$T/calls" | uniq -c | tr '\n' ' ')"
reset; five; picks "$(box box-a 2 25 70..85)"; run THEN='[{ask_id: "p9", state: "queued", class: "bug", priority: 1, placement: "claude:lane-p9", enqueued_at: "p9", position: 1, queue_len: 5}] + map(select(.ask_id != "p9"))'
is "9 a priority 1 row comes during the first start: no lower row starts after it" "r1 box-a"
run; [[ "$(took)" == "p9 box-a,"* ]] && pass "9 and it goes first in the next run" || fail "9 next run"
reset; five; picks "$(box box-a 2 25 70..85)"; run THEN='map(select(.ask_id != "r2") | if .ask_id == "r3" then .placement = "claude:hand-box-b-x" else . end)'
is "9 a row that left the queue or was placed anew since the read is not started" "r1 box-a,r4 box-a,r5 box-a"
reset; five; picks "$(box box-a 2 25 70..85)"; run THEN='map(if .ask_id == "r5" then .priority = 1 else . end)'
is "9 a waiting row raised to priority 1 meanwhile goes next" "r1 box-a,r5 box-a,r2 box-a"
look() {  # FILL_NOW: the last look on box-a, with the run's old pick kept
  mkdir -p "$T/run"; printf 'BOX old\npick=box-a\n' >"$T/run/pick:claude:0::"
  env SPOOL_ASKS_DIR="$A" T="$T" ASKS_BOX=box-a SPAWN_PLACE_RUN_DIR="$T/run" SPAWN_PLACE_PICK_CMD="$T/pickcmd" SPAWN_PLACE_FILL_NOW="$1" PLACE_FUNC="$PLACE_FUNC" bash -c '
    do_log() { printf "%s\n" "$*"; }; source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"; source "$PLACE_FUNC"
    spl_spawn_q_op() { echo "op $1"; }; spl_spawn_place_reading() { echo load; }; spl_spawn_place_fill_cnf
    spl_spawn_place_last_look c-001@box-a r1 claude 0 "" box-a' _ "$PROJ_ROOT" >"$T/out" 2>&1; }
reset; : >"$T/took"; picks "$(box box-a 19 25 70..85)"; look box-a
[[ $? == 0 ]] && grep -q "not under its load band any more" "$T/out" && grep -q "BOX box-a" "$T/run/pick:claude:0::" && pass "9 the last look reads the box anew: in its band by now, the filled start holds" || fail "9 last look"
look ""; [[ $? == 1 ]] && pass "9 CONTROL a start that is not the fill's goes on" || fail "9 last look control"

# 10. acked rows -----------------------------------------------------------------------
acked() { jq -n -c --arg p "$1" --arg by "$2" --argjson q "${3:-60}" '{ask_id: "k1", state: "acked", class: "bug", priority: 2, placement: $p, enqueued_at: "k1", acked_by: $by, quiet_s: $q}'; }
reset; q "$(acked claude:lane-k c-009@box-b)" "$(row r1 2)" "$(row r2 2)"; picks "$(box box-a 2 25 70..85)"; run
is "10 a row another box is starting holds only itself: the others start, it does not" "r1 box-a,r2 box-a"
grep -q "INFO placing k1 (acked by c-009@box-b 1 min ago): each holds only itself, 2 queued" "$T/out" && pass "10 the log names it" || fail "10 log"
reset; q "$(acked claude:lane-k c-009@box-a)" "$(row r1 2)" "$(row r2 2)"; picks "$(box box-a 14 25 70..85)"; run
is "10 a start by hand here still in progress counts as coming: one start, not two" "r1 box-a"
reset; q "$(acked claude:lane-k c-009@box-a 700)" "$(row r1 2)" "$(row r2 2)"; picks "$(box box-a 14 25 70..85)"; run
is "10 CONTROL the same row acked 11 min ago does not" "r1 box-a,r2 box-a"

# 11. strict priority over the starts of one run (SPL-9674) -----------------------------
land="$(row r5 5 claude:x-land-r1)" seat="$(row r4 4 claude:x-tests-r7)" over="$(row r3 3 claude:x-takeover-r1)"
reset; q "$land" "$seat" "$over" "$(row r2 2)"; picks "$(box box-a 2 25 70..85)"; run SPAWN_PLACE_FILL_STARTS_PER_TICK=4
is "11 a P5 land, a P4 review, a P3 takeover, a P2 author row: 2, 3, 4, 5 in one run" "r2 box-a,r3 box-a,r4 box-a,r5 box-a"
reset; q "$over" "$(row r2 2)" "$(row r6 2)" "$(row r8 2)"; picks "$(box box-a 2 25 70..85)"; run
is "11 a P3 takeover waits while startable P2 author rows are left" "r2 box-a,r6 box-a,r8 box-a"
reset; q "$over" "$(row r2 2)" "$(row p1 1)" "$(row p2 1)"; picks "$(box box-a 2 25 70..85)"; run SPAWN_PLACE_FILL_STARTS_PER_TICK=2
is "11 a second startable P1 goes before the P2 and the P3 takeover" "p1 box-a,p2 box-a"
reset; printf "# Lane brief: lane-r9\n" >"$T/briefs/lane-r9.md"; q "$over" "$(row r2 2)"; picks "$(box box-a 2 25 70..85)"; run THEN='map(select(.ask_id != "r9")) + [{ask_id: "r9", state: "queued", class: "bug", priority: 2, placement: "claude:lane-r9", enqueued_at: "r9", position: 9, queue_len: 9}]'
is "11 a P2 row that came during the first start holds the P3 takeover" "r2 box-a"
# 12. starts in flight -------------------------------------------------------------------
source "$TEST_DIR/wait-event.inc.sh"
L='spl_spawn_place_take() { jq -c --arg i "$(jq -r .ask_id <<<"$2")" "map(if .ask_id == \$i then . + {state: \"acked\", acked_by: \"c-001@box-a\", quiet_s: 0} else . end)" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"
    local prev; prev="$(stat -c %Y "$A/.place.last" 2>/dev/null)"; touch "$A/.place.last"; spl_spawn_place_launch "$1" "$2" claude "lane-$(jq -r .ask_id <<<"$2")" /dev/null "$(jq -r "._b // \"\"" <<<"$2")" && return 0 || local rc=$?
    [[ $rc != 1[01] ]] || touch -d "@${prev:-0}" "$A/.place.last"; return $rc; }
  spl_spawn_place_seats() { echo "[]"; }; spl_spawn_place_ask_topic() { eval "${MARK:-:}"; }; spl_spawn_place_asker() { :; }; spl_spawn_place_review_next() { return 1; }
  spl_spawn_place_last_look() { return 1; }; spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }
  spl_spawn_placed_close() { echo "placed $1 $3" >>"$T/ops"; jq -c --arg i "$1" "map(select(.ask_id != \$i))" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }
  spl_spawn_q_op() { echo "$1 $2" >>"$T/ops"; jq -c --arg i "$2" "map(if .ask_id == \$i then .state = \"queued\" else . end)" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }'
cat >"$T/far" <<'E2'
echo "$SPAWN_ASK_ID $SPAWN_BOX" >>"$T/took"; [[ "$SPAWN_BOX" == box-a ]] || echo "spawn-window: placing auto on $SPAWN_BOX (SPAWN_BOX), not on box-a" >&2
for ((i = 0; i < ${FAR_TRIES:-1200}; i++)); do [[ ! -e "$T/ans/$SPAWN_ASK_ID" && -d "$T/ans" ]] || break; sleep 0.05; done  # RED control: FAR_TRIES=5
. "$T/ans/$SPAWN_ASK_ID"
E2
far() { launched 20; picks "$(box box-a 19 25 70..85)" "$(box box-b 2 25 70..85)"; rm -rf "$T/ans"; mkdir "$T/ans"; : >"$T/ops"; }
fly() { run REAL_LAUNCH="$L" SPAWN_PLACE_LAUNCH_CMD="bash $T/far" "$@"; }
ans() { echo "$2" >"$T/ans.tmp"; mv "$T/ans.tmp" "$T/ans/$1"; wait_event 10 test -s "$A/.place.flight/$1/rc"; }  # ASK SHELL
ops() { paste -sd, "$T/ops"; }
has() { if [[ "$(ops)" == "$2" ]]; then pass "$1"; else fail "$1 (want '$2', got '$(ops)')"; fi; }
reset; q "$(row p1 1)" "$(row p2 1)" "$(row p3 1)" "$(row p4 1)" "$(row r1 2)"; far; fly
is "12 three priority 1 starts for a box that has answered none: all sent in one run" "p1 box-b,p2 box-b,p3 box-b"
[[ -z "$(ops)" ]] && grep -q "INFO ask p2 is in flight to box-b since .*Z, 2 there now" "$T/out" && pass "12 none is closed yet, the log names each in flight" || fail "12 log"
fly; is "12 the next run: three in flight there, the limit holds the fourth" ""
ans p2 'echo "c-802@box-b %2"'; ans p1 'echo "spawn-window: the spawn on SPAWN_BOX=box-b did not start (spawn-remote exit 5)" >&2; exit 8'; fly SPAWN_PLACE_DARK_RETRY_MIN=30
has "12 a reply after the run ended closes its row; no reply puts the other back in line, once" "queue p1,placed p2 c-802@box-b"
[[ "$(took)" == "p4 box-b" ]] && grep -q "INFO ask p2: its start in flight to box-b ended at .*Z, exit 0" "$T/out" && pass "12 its end is logged, the fourth goes, the row with no reply is not tried again in that run, no priority 2 row passes" || fail "12 fourth"
reset; q "$(row p1 1)" "$(row r1 2)"; far; fly
is "12 the last priority 1 start is not answered: the priority 2 row waits (SPL-8310)" "p1 box-b"
ans p1 'echo "spawn-window: REFUSED x: box-b holds it; nothing was spawned" >&2; exit 16'; fly
[[ "$(ops)" == "" ]] && grep -q "INFO ask p1: not launched, box-b holds it" "$T/out" && pass "12 a claim refused there is not retried or put back" || fail "12 refusal $(ops)"
reset; five; far; fly; ans r1 'echo broken >&2; exit 4'; fly
[[ "$(ops)" == "" && -z "$(took)" ]] && grep -q "WARN ask r1: .* it stays claimed; on box-b (exit 4): its result is not known" "$T/out" && pass "12 an answer that proves nothing: the row stays claimed, no more starts on that box while it is silent (SPL-9730)" || fail "12 failed $(ops)"
reset; five; far; fly; kill -9 "$(cat "$A/.place.flight/r1/pid")"; wait_event 10 pid_gone "$(cat "$A/.place.flight/r1/pid")"; fly BEAT=box-b
[[ -z "$(ops)" && "$(took)" == "r4 box-b" && ! -d "$A/.place.flight/r1" ]] && pass "12 a launcher that was killed: its row stays acked, never started twice by this" || fail "12 killed $(ops)"
reset; five; far; picks "$(box box-a 19 25 70..85)" "$(box box-b 14 25 70..85)"; fly; fly
[[ -z "$(took)" && "$(ls "$A/.place.flight" | wc -l)" == 2 ]] && pass "12 56 % + 2 in flight of 8 %: the band counts them, no third" || fail "12 band"
reset; five; far; for i in r1 r2 r3; do echo "echo c-90${i#r}@box-b %1" >"$T/ans/$i"; done; fly SPAWN_PLACE_FILL_IN_FLIGHT_PER_BOX=0
has "12 in_flight_per_box 0: each answer is waited for, as before" "placed r1 c-901@box-b,placed r2 c-902@box-b,placed r3 c-903@box-b"
flock -n "$T/lk" bash -c 'source "$1"; ( spl_spawn_place_flight_fds; exec sleep 20 ) >/dev/null 2>&1 &' _ "${PLACE_FUNC%.func.sh}-flight.func.sh"
wait_event 10 flock -n "$T/lk" true && pass "12 a launcher that outlives its run does not keep the cron line's lock" || fail "12 lock"
# SPL-10063: box-a in its band, a lane there that works since its start 4 min ago; r1 and
# r2 go to the silent box-b at once, neither gets an answer
nor='echo "spawn-window: the spawn on SPAWN_BOX=box-b did not start (spawn-remote exit 5)" >&2; exit 8'
to() { row "$2" 2 | jq -c --arg b "$1" '._b = $b'; }  # BOX ID: the hold before chose the box
quiet() { reset; q "$(to box-b r1)" "$(to box-b r2)" "$(to box-a r3)"; far; launched 240; mkdir -p "$T/spool/c-900"
  jq -n --arg t "$(date -u -d '-1 min' +%FT%TZ)" '{progress_ts: $t}' >"$T/spool/c-900/heartbeat.json"
  fly; picks "$(box box-a 19 25 70..85)"; }
quiet; is "12 two starts for a silent box, both sent" "r1 box-b,r2 box-b"; fly
[[ -z "$(took)" && "$(ls "$A/.place.flight" | wc -l)" == 2 ]] && pass "12 while the tries wait for their answer the gap holds" || fail "12 silent, waiting"
ans r1 "$nor"; fly; is "12 one of the two ended with no reply, the other still waits: the gap holds" ""
ans r2 "$nor"; fly; is "12 both ended with no reply, nothing started: the next row starts at the next tick" "r3 box-a"
rm -rf "$T/ans"

# 13. SPL-9730 -----------------------------------------------------------------------------
# box-b, the pick's box, answers with an exit that proves nothing; waited for (no flight)
unk() { launched 20; rm -rf "$T/ans"; mkdir "$T/ans"; : >"$T/ops"; echo 'exit 4' >"$T/ans/r1"; for i in r2 r3 r4 r5; do echo "echo 'c-90${i#r}@'\$SPAWN_BOX %1" >"$T/ans/$i"; done
  printf '%s\n' "$(box box-a "$1" 25 70..85)" "$(box box-b "$2" 25 70..85)" "pick=box-b reason=idle" >"$T/pick"; }
slow() { fly SPAWN_PLACE_FILL_IN_FLIGHT_PER_BOX=0 "$@"; }
reset; five; unk 2 2; slow
is "13 two boxes under their band, the start on box-b has an unknown result: the next rows start on box-a in the same run" "r1 box-b,r2 box-a,r3 box-a"
has "13 its row is not put back in line, the others are closed as placed" "placed r2 c-902@box-a,placed r3 c-903@box-a"
free() { jq -c 'map(if .ask_id == "r1" then .quiet_s = 700 else . end)' "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; : >"$T/ops"; printf '#!/usr/bin/env bash\necho %s\n' "'{\"fleet\":\"main\",\"hub\":\"ok\",\"lanes\":[$1]}'" >"$T/map"
  slow REAL_FREE=1 SPAWN_PLACE_MAP_CMD="bash $T/map" SPAWN_PLACE_CLAIM_MIN=10; }
free '{"agent_id":"c-950","agent_box":"box-b","branch":"c-950-lane-r1","state":"live"}'
[[ "$(ops)" == "placed r1 c-950@box-b"* && "$(took)" != *r1* && ! "$(grep -c unknown "$A/.place.failed")" -gt 0 ]] && pass "13 it did work: its row is closed with that lane, one lane for its ask" || fail "13 worked $(ops)"
reset; five; unk 2 2; slow; echo "echo c-901@box-a %1" >"$T/ans/r1"; free ""; [[ "$(ops)" == "queue r1"* ]] || fail "13 free $(ops)"
slow; [[ "$(cat "$A/.place.starts" | grep -c c-901)" == 1 ]] && pass "13 it did not: after 10 quiet min with no lane its row is back in line and starts once" || fail "13 not worked"
reset; five; unk 19 14; slow BEAT=box-b
is "13 56 % and the unknown start counted there: one more on box-b, not two" "r1 box-b,r2 box-b"
sed -i 's/unknown/row/' "$A/.place.failed"; [[ "$(grep -c box-b "$A/.place.filled")" == 2 ]] && pass "13 box-b is noted as filled by both" || fail "13 filled"
rm -rf "$T/ans"
clock() { bash -c 'do_log() { echo "$*"; }; source "$1"; spl_spawn_place_clock_start; SPAWN_PLACE_FILL_STARTS=1 SPAWN_PLACE_ROUND_AT=$((SPAWN_PLACE_ROUND_AT - ($2 + $3) * 1000000))
  spl_spawn_place_clock "the After: lines"; SPAWN_PLACE_STEP_AT=$((SPAWN_PLACE_STEP_AT - $2 * 1000000)); spl_spawn_place_clock "the launch"; SPAWN_PLACE_STEP_AT=$((SPAWN_PLACE_STEP_AT - $3 * 1000000)); spl_spawn_place_clock_end' _ "${PLACE_FUNC%.func.sh}-round.func.sh" "$1" "$2" 2>&1; }
[[ "$(clock 90 30)" == "WARN slow round: this run of the placer took 120 s, over 60 s, with 1 start(s); slowest step: the After: lines 90 s; then the launch 30 s; at "* ]] && pass "13 a run of 120 s: one line, the slowest step first" || fail "13 clock $(clock 90 30)"
[[ -z "$(clock 30 25)" ]] && pass "13 CONTROL a run of 55 s says nothing" || fail "13 clock control"
reset; five; picks "$(box box-a 2 25 70..85)"; run SPAWN_PLACE_SLOW_S=0
[[ "$(grep -c '^WARN slow round: .* with 3 start(s); slowest step: the ' "$T/out")" == 1 ]] && pass "13 a real run past its limit (0 s here): one line for the whole run" || fail "13 slow run"
per() { reset; five; launched 20; picks "$(box box-a 14 25 70..85)"; printf 'box-a\t%s\t%s\t%s\n' "$@" >"$A/.place.per-start"; run; }
per 1.0 0.2 200; is "13 one start measured at 1.0 +- 0.2 cores counts 1.4: three starts at 56 %, not two" "r1 box-a,r2 box-a,r3 box-a"
per 1.0 0.2 49; is "13 CONTROL measured on 49 starts only: 2 cores each, as set" "r1 box-a,r2 box-a"
per 3.0 0.5 200; is "13 a measurement over the setting never raises it" "r1 box-a,r2 box-a"
per 1.0 0.2 200; ago 90000 "$A/.place.per-start"; q "$(row r7 2)" "$(row r8 2)" "$(row r9 2)"; : >"$A/.place.starts"; rm -f "$A/.place.filled"; run; is "13 a measurement over a day old is not used" "r7 box-a,r8 box-a"
fit="$(jq -n -r 'def iso: todate; [range(0; 100) as $i | "box-a\t\(1767225600 + $i * 300 | iso)\t\(5 + 1.5 * (($i / 7 | floor) + 0))"] + [range(0; 14) as $k | "box-a\t\(1767225600 + ($k * 7 + 7) * 300 - 5 | iso)\ts"] | .[]' |
  bash -c 'source "$1"; spl_spawn_place_learn_fit' _ "${PLACE_FUNC%.func.sh}-round.func.sh")"
[[ "$fit" == $'box-a\t1.5\t0\t14' ]] && pass "13 the fit reads 1.5 cores a start out of samples made with 1.5" || fail "13 fit '$fit'"
learn() { D="$A" bash -c 'spool_asks_dir() { echo "$D"; }; spl_lane_spool() { return 1; }; spl_asks_hub_list() { return 1; }
  source "$1"; spl_spawn_place_learn; spl_spawn_place_learn_due && echo due; stat -c %Y "$2/.place.per-start"; cat "$2/.place.per-start"' _ "${PLACE_FUNC%.func.sh}-round.func.sh" "$A"; }
printf 'box-a\t1\t0.2\t200\n' >"$A/.place.per-start"; touch -d @1767225600 "$A/.place.per-start"
[[ "$(learn)" == $'1767225600\nbox-a\t1\t0.2\t200' ]] && pass "13 a measurement whose reads failed keeps the old figures and their age, and is not tried again at once" || fail "13 learn $(learn)"

# 14. SPL-9730: starts on this box go side by side ------------------------------------------
# the same stub, on box-a: it never says it places on another box, and ends when told
near() { reset; q "$@"; launched 20; rm -rf "$T/ans"; mkdir "$T/ans"; : >"$T/ops"; picks "$(box box-a "${L5:-2}" 25 70..85)"; }
p5() { near "$(row r1 2)" "$(row r2 2)" "$(row r3 2)" "$(row r4 2)" "$(row r5 2)"; }
flying() { ls "$A/.place.flight" 2>/dev/null | paste -sd,; }
p5; fly
[[ "$(took)" == "r1 box-a,r2 box-a,r3 box-a" && "$(flying)" == r1,r2,r3 && -z "$(ops)" ]] && grep -q "INFO ask r3 is in flight to box-a since .*Z, 3 there now" "$T/out" &&
  pass "14 the own box under its mark: three starts in one run, all begun before the first ends" || fail "14 side by side, in flight '$(flying)' $(ops)"
fly; is "14 three in flight here, the limit holds the fourth" ""
ans r1 'echo "c-901 %1"'; ans r2 'echo "spawn-window: HOLD x: no room. Queue it; nothing was spawned." >&2; exit 10'; ans r3 'echo broken >&2; exit 4'; fly
[[ "$(took)" == "r4 box-a,r5 box-a" ]] && pass "14 a start that worked, one held, one that failed: each holds only its own row, the next two go" || fail "14 next run"
has "14 the next run lands them: closed as placed, back in line, still claimed" "placed r1 c-901@box-a,queue r2"
grep -q "INFO ask r1: its start in flight to box-a ended at .*Z, exit 0" "$T/out" && pass "14 and logs each end" || fail "14 end line"
ans r4 'echo no id'; fly
[[ "$(took)" == "r2 box-a" && "$(ops)" != *r4* ]] && grep -q "WARN ask r4: .* printed no agent id" "$T/out" && pass "14 a launch that names no lane keeps its claim, the next row goes" || fail "14 no lane $(ops)"
p5; for i in r1 r2 r3; do echo "echo c-90${i#r} %1" >"$T/ans/$i"; done; fly SPAWN_PLACE_FILL_IN_FLIGHT_PER_BOX=0
has "14 in_flight_per_box 0: each start here is waited for, as before" "placed r1 c-901@box-a,placed r2 c-902@box-a,placed r3 c-903@box-a"
p5; fly REAL_WIN=1 SPAWN_PLACE_WINDOWS_CMD="echo 38"
is "14 38 windows open and two starts going: the ceiling of 40 stops the third" "r1 box-a,r2 box-a"
L5=14 p5; fly; is "14 56 % and two in flight of 8 %: the band counts them, no third" "r1 box-a,r2 box-a"
# a mark that arrives while r1 is launched, after its own last look
for m in 'mkdir -p "$SPOOL_ROOT/dispatch"; echo x >"$SPOOL_ROOT/dispatch/box.leave"' 'BOX=box-a CORDON_CMD=on CORDON_MIN=240 CORDON_REASON=heat DRY_RUN=0 USER=t AGENT_ID=c-001 do_spl_box_cordon' \
  'sed -i "s/  idle/  HW THROTTLE (hw_load 86%): not picked  idle/" "$T/pick"' 'sed -i "s/load5 2 /load5 19 /" "$T/pick"'; do
  p5; fly MARK="$m"; is "14 it arrives between two starts, the next one stops: ${m:0:44}" "r1 box-a"
done
near "$(row p1 1)" "$(row r1 2)"; fly; is "14 the last priority 1 start is in flight here: the priority 2 row waits (SPL-8310)" "p1 box-a"
ans p1 'echo "c-901 %1"'; fly; is "14 and goes once it is answered" "r1 box-a"
near "$(row r1 2)"; fly; jq -c 'map(.quiet_s = 700)' "$T/q.json" >"$T/q2"; mv "$T/q2" "$T/q.json"
printf 'echo %s\n' "'{\"hub\":\"ok\",\"lanes\":[]}'" >"$T/map"; hung() { fly REAL_FREE=1 SPAWN_PLACE_MAP_CMD="bash $T/map"; }
hung; [[ -z "$(ops)$(took)" ]] && pass "14 a launcher that hangs past the claim limit keeps its row: never a second lane" || fail "14 hang $(ops)"
pid="$(cat "$A/.place.flight/r1/pid")"; kill -9 "$pid"; wait_event 10 pid_gone "$pid"; hung
has "14 CONTROL its launcher gone, the row is back in line" "queue r1"
rm -rf "$T/ans"
# the picking step for real: both wait for the lock next-agent-id.sh takes, then it opens
ids() { mkdir -p "$T/ids"; exec 7>>"$T/ids/agent-id.cursor"; flock 7
  for i in 1 2; do SPOOL_ROOT="$T/ids" SPOOL_TMUX_SOCKET="$T/no-tmux" bash "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/next-agent-id.sh" --kind claude >"$T/id$i" 2>&1 7>&- & done
  wait_event 20 eval '[[ "$(grep -c -- "-> FLOCK.*:$(stat -c %i "$T/ids/agent-id.cursor") " /proc/locks)" == 2 ]]' || echo "no two waiters"
  cat "$T"/id[12]; exec 7>&-; wait; sort "$T"/id[12] | paste -sd,; }
[[ "$(ids)" == "c-004,c-005" ]] && pass "14 two launchers that pick an id at once wait for one lock and get two: id, worktree and window are named by it" || fail "14 ids $(cat "$T"/id[12])"

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"
exit 1
