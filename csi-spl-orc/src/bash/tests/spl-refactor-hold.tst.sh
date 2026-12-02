#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the refactor workday hold (spec 166 row B9; owner HUM-10, t1
#          e4b7878a msgs 2a349537 and 7f37902a, poll 6cd1249f answer B).
#          Default on: Mon-Fri 08:00 to 20:00 Europe/Berlin, no Class:
#          refactor row is placed (it stays queued in place, the rows behind
#          it are placed), the live refactor lanes are paused at the start
#          and resumed at the end, and the hourly refactor supply blocker is
#          silent inside the window.
#   1. do_spl_refactor_hold, winter (CET) Tue 2026-12-01: 07:59 open, 08:00
#      held, 19:59 held, 20:00 open; Sat 12:00 open; summer (CEST) Tue
#      2026-07-14 the same four edges at 06:00Z / 18:00Z
#   2. the placer's line (spl_spawn_place_refactor_hold, then
#      spl_spawn_place_line) on [refactor, bug, feature]: Tue 07:59 -> the
#      refactor row heads; 08:00 -> held: the bug row heads, the refactor
#      row has its .place.wait line, ONE "hold reason=refactor workday hold
#      (08-20 Mon-Fri Europe/Berlin)" log line; 19:59 held; 20:00 placed
#      and its wait line gone; Sat 12:00 placed; summer 08:00 CEST held;
#      cnf enabled: false -> placed; cnf days [6] -> Tue held no more;
#      REFACTOR_HOLD_FORCE (the seam other placer tests pin open) wins
#   3. running lanes: Tue 08:00 -> ONE pause note to the refactor lane only,
#      recorded; a second tick sends none; 20:00 -> ONE resume note, the
#      record gone; a resume note not delivered is tried 3 times in all
#      R7 W1: the orch holder moves to box B inside the window (no record
#      there): B's first open tick resumes every live refactor lane, once;
#      box A holder again the next day drops its old line and re-pauses
#   2b. R7 W2: a refactor lane's R7 seat row (queued feature + bypass, brief
#      Class: refactor) is held like the lane would be paused; a Class: bug
#      seat is placed; cnf days [] is refused (R7 N4)
#   4. the supply: Tue noon, refactor under its band -> no hourly refactor
#      blocker, the bug one still goes; Sat noon -> the refactor one goes
#   5. RED CONTROLS (code variants): the hold dropped (never in the window)
#      -> the 08:00 and 19:59 rows are placed; the window read with a fixed
#      UTC+1 offset -> the summer 08:00 CEST row is placed (the DST row);
#      the open edge read from the box-local record only -> the moved
#      holder sends no resume (the W1 row)
#   6. a new session (SPL-7017): the hourly rotation's and the watchdog
#      restart's seed of a refactor lane carry the pause inside the hold;
#      none at 20:00, on Sat or for a bug / feature lane; the rotation
#      seed's pause comes before its step 4 (R7 N2); RED CONTROL: the seed
#      hook dropped -> the rotated lane starts unpaused. A hold cnf that
#      cannot be read: no pause (fail-open) and ONE WARN on stderr (R7 N4);
#      RED CONTROL: the WARN dropped -> a silent unpaused seed
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
command -v yq >/dev/null || { echo "FAIL: yq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export SPOOL_TEST=1
mkdir -p "$T/asks" "$T/spool"
LABEL="refactor workday hold (08-20 Mon-Fri Europe/Berlin)"

# One placer shell: VARIANT (none|drop|fixed) swaps the window read for a red
# control; the body runs after the sources. Sends go to $T/send.log.
run() {  # NOW BODY [ENV...]
  local now="$1" body="$2"; shift 2
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="${ASKS:-$T/asks}" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@sat \
    RHYTHM_NOW="$now" SHARE="$T/share.json" SEND_LOG="$T/send.log" ROWS="$T/rows.json" VARIANT="${VARIANT:-none}" \
    REFACTOR_HOLD_SCAN_MIN=0 "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_group_feed() { :; }
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    SPOOL_PARTICIPANT_RX="[a-z]-[0-9]{3}"
    case "$VARIANT" in
      drop) spl_refactor_hold_in() { return 1; } ;;
      recordonly) spl_refactor_hold_open_edge() { [[ -s "$2" ]] && spl_refactor_hold_resume "$1" "$2"; return 0; } ;;
      fixed) spl_refactor_hold_in() { local d h; read -r d h < <(TZ=UTC-1 date -d "$1" "+%u %H")
               [[ " $SPL_RHOLD_DAYS " == *" $d "* ]] && ((10#$h >= SPL_RHOLD_START && 10#$h < SPL_RHOLD_END)); } ;;
    esac
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_q_send() { printf "%s|%s|%s|%s|%s\n" "$@" >>"$SEND_LOG"; [[ -z "${SEND_FAIL:-}" ]]; }
    eval "$2"' _ "$PROJ_ROOT" "$body" 2>&1
}
verdict() { run "$1" 'do_spl_refactor_hold' "${@:2}" | grep -xE 'held|open'; }
# the line after the hold: the ask ids in order, then the log
line() { run "$1" 'r="$(spl_spawn_place_refactor_hold "$(cat "$ROWS")" 2>"$SPOOL_ASKS_DIR/log")"; spl_spawn_place_line "$r" | jq -r "[.[].ask_id] | join(\" \")"' "${@:2}"; }
waitline() { awk -F'\t' '$1 == "r1" { print $3 }' "$T/asks/.place.wait" 2>/dev/null; }
jq -n -c '[{ask_id: "r1", state: "queued", class: "refactor", position: 1, _l: true},
           {ask_id: "b1", state: "queued", class: "bug", position: 2, _l: true},
           {ask_id: "f1", state: "queued", class: "feature", position: 3, _l: true}]' >"$T/rows.json"

# 1. the verdict at the edges ------------------------------------------------------
for c in "2026-12-01T06:59Z open Tue 07:59 CET" "2026-12-01T07:00Z held Tue 08:00 CET" "2026-12-01T18:59Z held Tue 19:59 CET" \
         "2026-12-01T19:00Z open Tue 20:00 CET" "2026-12-05T11:00Z open Sat 12:00 CET" \
         "2026-07-14T05:59Z open Tue 07:59 CEST" "2026-07-14T06:00Z held Tue 08:00 CEST" \
         "2026-07-14T17:59Z held Tue 19:59 CEST" "2026-07-14T18:00Z open Tue 20:00 CEST"; do
  read -r now want what <<<"$c"
  got="$(verdict "$now")"
  [[ "$got" == "$want" ]] && pass "1 $what ($now): $want" || fail "1 $what ($now): got '$got', want $want"
done

# 2. the placer's line ---------------------------------------------------------------
got="$(line 2026-12-01T06:59Z)"
[[ "$got" == "r1 b1 f1" ]] && pass "2 Tue 07:59: the refactor row is placed first" || fail "2 07:59: line '$got'"
got="$(line 2026-12-01T07:00Z)"
if [[ "$got" == "b1 f1" ]] && [[ "$(waitline)" == "$LABEL: placed from 20:00 or on a day off" ]] &&
   [[ "$(grep -c "hold reason=$LABEL" "$T/asks/log")" == 1 ]]; then
  pass "2 Tue 08:00: refactor held in place, the bug row behind it heads the line, one 'hold reason=$LABEL' line, its WAIT line"
else fail "2 08:00: line '$got', wait '$(waitline)', log $(cat "$T/asks/log")"; fi
got="$(line 2026-12-01T18:59Z)"
[[ "$got" == "b1 f1" ]] && pass "2 Tue 19:59: held" || fail "2 19:59: line '$got'"
got="$(line 2026-12-01T19:00Z)"
[[ "$got" == "r1 b1 f1" && -z "$(waitline)" ]] && pass "2 Tue 20:00: placed, its WAIT line gone" || fail "2 20:00: line '$got', wait '$(waitline)'"
got="$(line 2026-12-05T11:00Z)"
[[ "$got" == "r1 b1 f1" ]] && pass "2 Sat 12:00: placed" || fail "2 Sat: line '$got'"
got="$(line 2026-07-14T06:00Z)"
[[ "$got" == "b1 f1" ]] && pass "2 summer Tue 08:00 CEST (06:00Z): held" || fail "2 summer 08:00: line '$got'"
got="$(line 2026-07-14T05:59Z)"
[[ "$got" == "r1 b1 f1" ]] && pass "2 summer Tue 07:59 CEST (05:59Z): placed" || fail "2 summer 07:59: line '$got'"
printf 'env:\n  rhythm:\n    timezone: Europe/Berlin\n    refactor_workday_hold:\n      enabled: false\n' >"$T/off.yaml"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/off.yaml")"
[[ "$got" == "r1 b1 f1" ]] && pass "2 cnf enabled: false -> Tue 08:00 placed" || fail "2 enabled false: line '$got'"
printf 'env:\n  rhythm:\n    timezone: Europe/Berlin\n    refactor_workday_hold:\n      days: [6]\n' >"$T/sat.yaml"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/sat.yaml")"
[[ "$got" == "r1 b1 f1" ]] && pass "2 cnf days [6] -> Tue 08:00 placed" || fail "2 days [6] Tue: line '$got'"
got="$(line 2026-12-05T11:00Z RHYTHM_CNF="$T/sat.yaml")"
[[ "$got" == "b1 f1" ]] && grep -q "hold reason=refactor workday hold (08-20 Sat Europe/Berlin)" "$T/asks/log" &&
  pass "2 cnf days [6] -> Sat 12:00 held, the label names Sat" || fail "2 days [6] Sat: line '$got', log $(cat "$T/asks/log")"
got="$(line 2026-12-01T07:00Z REFACTOR_HOLD_FORCE=open)"; g2="$(line 2026-12-05T11:00Z REFACTOR_HOLD_FORCE=held)"
[[ "$got" == "r1 b1 f1" && "$g2" == "b1 f1" ]] && pass "2 test seam REFACTOR_HOLD_FORCE: open at Tue 08:00 places, held at Sat 12:00 holds" ||
  fail "2 REFACTOR_HOLD_FORCE: open '$got', held '$g2'"
printf 'env:\n  rhythm:\n    refactor_workday_hold:\n      start: 20\n      end: 8\n' >"$T/bad.yaml"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/bad.yaml")"
[[ "$got" == "r1 b1 f1" ]] && grep -q "WARN the refactor workday hold could not be read" "$T/asks/log" &&
  pass "2 cnf start 20 end 8: refused, one WARN, rows placed as before" || fail "2 bad cnf: line '$got', log $(cat "$T/asks/log")"

printf 'env:\n  rhythm:\n    refactor_workday_hold:\n      days: []\n' >"$T/nodays.yaml"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/nodays.yaml")"
[[ "$got" == "r1 b1 f1" ]] && grep -q "WARN the refactor workday hold could not be read" "$T/asks/log" &&
  pass "2 cnf days []: refused as the model refuses it, one WARN, rows placed as before (R7 N4)" || fail "2 days []: line '$got', log $(cat "$T/asks/log")"
# R7 W2: a review seat is queued as feature + bypass (SPL-5638); its brief's Class: decides, as the share does
GO=994f2257-8ad1-4010-88c8-4f0a16230937
mkdir -p "$T/briefs"
printf '# R7 review\nClass: refactor\n' >"$T/briefs/c002-x-refactor-reviewer.md"
printf '# R7 review\nClass: bug\n' >"$T/briefs/c002-y-bug-reviewer.md"
printf '2026-12-01T06:00Z\ts1\t%s\tc-002\tx\n2026-12-01T06:00Z\ts2\t%s\tc-002\ty\n' "$GO" "$GO" >"$T/asks/bypass.tsv"
cp "$T/rows.json" "$T/rows3.json"
jq -n -c '[{ask_id: "s1", state: "queued", class: "feature", placement: "claude:c002-x-refactor-reviewer", position: 1, _l: true},
           {ask_id: "s2", state: "queued", class: "feature", placement: "claude:c002-y-bug-reviewer", position: 2, _l: true},
           {ask_id: "b1", state: "queued", class: "bug", position: 3, _l: true}]' >"$T/rows.json"
got="$(line 2026-12-01T07:00Z SPAWN_PLACE_BRIEF_DIR="$T/briefs")"
g2="$(line 2026-12-01T19:00Z SPAWN_PLACE_BRIEF_DIR="$T/briefs")"
[[ "$got" == "s2 b1" && "$g2" == "s1 s2 b1" ]] &&
  pass "2 Tue 08:00: the R7 seat row of a refactor lane (queued feature + bypass, brief Class: refactor) is held, a Class: bug seat is placed; 20:00 both placed (R7 W2)" ||
  fail "2 seat rows: 08:00 '$got', 20:00 '$g2'"
mv "$T/rows3.json" "$T/rows.json"; rm -f "$T/asks/bypass.tsv"

# 3. running lanes: pause at the start, resume at the end ------------------------------
jq -n -c '{known: 2, unknown: 0, lanes: [{id: "c-100@sat", class: "refactor"}, {id: "c-101@box2", class: "feature"}],
  by: {refactor: {n: 1, pct: 50, lo: 10, hi: 20}, bug: {n: 0, pct: 0, lo: 15, hi: 20}, feature: {n: 1, pct: 50, lo: 60, hi: 100}},
  h24: {by: {refactor: {lo: 20, hi: 30}, bug: {lo: 20, hi: 30}}}}' >"$T/share.json"
: >"$T/send.log"
run 2026-12-01T07:00Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
if [[ "$(wc -l <"$T/send.log")" == 1 ]] && grep -q '^c-001@sat|c-100@sat|note|refactor-hold|\*\*REFACTOR WORKDAY HOLD: PAUSE.\*\*' "$T/send.log" &&
   grep -q "Do NOT exit, do NOT run /exit-clean" "$T/send.log" && grep -q "RESUME\*\* on this task at 20:00 Europe/Berlin" "$T/send.log" &&
   [[ "$(cut -f1 "$T/asks/.refactor-hold.paused")" == "c-100@sat" ]]; then
  pass "3 Tue 08:00: ONE pause note, to the refactor lane only (session kept: no exit), recorded"
else fail "3 pause: sends $(cat "$T/send.log") | out $(cat "$T/out")"; fi
: >"$T/send.log"
run 2026-12-01T09:00Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
[[ ! -s "$T/send.log" ]] && pass "3 a second tick inside the hold: no second pause note" || fail "3 second tick: $(cat "$T/send.log")"
: >"$T/send.log"
run 2026-12-01T19:00Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
if [[ "$(wc -l <"$T/send.log")" == 1 ]] && grep -q '^c-001@sat|c-100@sat|note|refactor-hold|\*\*REFACTOR WORKDAY HOLD: RESUME.\*\*' "$T/send.log" &&
   [[ ! -e "$T/asks/.refactor-hold.paused" ]]; then
  pass "3 Tue 20:00: ONE resume note, the record gone"
else fail "3 resume: sends $(cat "$T/send.log") | out $(cat "$T/out")"; fi
: >"$T/send.log"
run 2026-12-01T19:01Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
[[ ! -s "$T/send.log" ]] && pass "3 after the resume: nothing more" || fail "3 after resume: $(cat "$T/send.log")"
printf 'c-100@sat\t1\t0\n' >"$T/asks/.refactor-hold.paused"; : >"$T/send.log"
for _ in 1 2 3; do run 2026-12-01T19:00Z 'spl_refactor_hold_lanes c-001@sat' SEND_FAIL=1 >"$T/out"; done
[[ "$(wc -l <"$T/send.log")" == 3 && ! -e "$T/asks/.refactor-hold.paused" ]] && grep -q "not delivered 3 times" "$T/out" &&
  pass "3 a resume note not delivered: tried 3 times, then dropped with one WARN" || fail "3 retries: $(wc -l <"$T/send.log") sends, out $(cat "$T/out")"

# R7 W1: the orch role moves to box B inside the window. B has no pause record (it is box-local),
# yet its first open tick resumes every live refactor lane, once; box A, holder again on Wednesday,
# drops its Tuesday line and pauses the lane again.
rm -f "$T/asks/.refactor-hold.paused" "$T/asks/.refactor-hold.resumed"; : >"$T/send.log"
run 2026-12-01T07:00Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
mkdir -p "$T/asksB"; : >"$T/send.log"
ASKS="$T/asksB" run 2026-12-01T19:05Z 'spl_refactor_hold_lanes c-001@box2' >"$T/out"
a="$(grep -c '|c-100@sat|note|refactor-hold|\*\*REFACTOR WORKDAY HOLD: RESUME' "$T/send.log")"
: >"$T/send.log"; ASKS="$T/asksB" run 2026-12-01T19:10Z 'spl_refactor_hold_lanes c-001@box2' >"$T/out"
b="$(wc -l <"$T/send.log")"
[[ "$a" == 1 && "$b" == 0 ]] && pass "3 holder moved to box B at noon: B's first open tick at 20:05 resumes the refactor lane box A paused, once (R7 W1)" ||
  fail "3 moved holder: resume notes $a, a second tick sent $b"
: >"$T/send.log"
run 2026-12-02T07:00Z 'spl_refactor_hold_lanes c-001@sat' >"$T/out"
grep -q '|c-100@sat|note|refactor-hold|\*\*REFACTOR WORKDAY HOLD: PAUSE' "$T/send.log" &&
  pass "3 box A holder again Wed 08:00: its Tuesday record line is dropped and the lane is paused again" || fail "3 Wed re-pause: $(cat "$T/send.log")"
grep -q "do not refuse it or forward it" "$T/send.log" && pass "3 the pause note says it is the lane's own rule, not a new task to refuse (R7 N2)" || fail "3 N2 text: $(cat "$T/send.log")"
rm -rf "$T/asksB"; mkdir -p "$T/asksB"; : >"$T/send.log"
VARIANT=recordonly ASKS="$T/asksB" run 2026-12-01T19:05Z 'spl_refactor_hold_lanes c-001@box2' >"$T/out"
[[ ! -s "$T/send.log" ]] && pass "5 RED CONTROL open edge from the box-local record only: the moved holder sends no resume (the W1 case goes red)" ||
  fail "5 RED CONTROL recordonly not seen: $(cat "$T/send.log")"
rm -f "$T/asks/.refactor-hold.paused" "$T/asks/.refactor-hold.resumed"

# 4. the supply blocker ----------------------------------------------------------------
jq -n -c '{known: 10, unknown: 0, lanes: [], bypasses: [], h24: {by: {refactor: {lo: 20, hi: 30}, bug: {lo: 20, hi: 30}}},
  by: {refactor: {n: 1, pct: 10, lo: 10, hi: 20}, bug: {n: 1, pct: 10, lo: 15, hi: 20}, feature: {n: 8, pct: 80, lo: 60, hi: 100}}}' >"$T/share.json"
jq -n -c '[{ask_id: "f0", state: "queued", class: "feature", position: 1}]' >"$T/rows.json"
supply() { rm -f "$T/asks"/.share.*; : >"$T/send.log"; run "$1" 'spl_spawn_place_supply c-001@sat "$(cat "$ROWS")"' SPAWN_SUPPLY_LEAD_MIN=0 >"$T/out"; }
supply 2026-12-01T11:00Z
if ! grep -q "SPAWN SHARE: refactor share" "$T/send.log" && grep -q "SPAWN SHARE: bug share 10% < 20%" "$T/send.log"; then
  pass "4 Tue noon: no hourly refactor blocker inside the hold, the bug one still goes"
else fail "4 Tue noon: $(cat "$T/send.log")"; fi
supply 2026-12-05T11:00Z
grep -q "SPAWN SHARE: refactor share 10% < 20%" "$T/send.log" && pass "4 Sat noon: the hourly refactor blocker goes" || fail "4 Sat noon: $(cat "$T/send.log")"
rm -f "$T/asks"/.share.*; : >"$T/send.log"
run 2026-12-01T17:30Z 'spl_spawn_place_supply c-001@sat "$(cat "$ROWS")"' >"$T/out"
grep -q "SPAWN SUPPLY LEAD: the night of 2026-12-01" "$T/send.log" && grep -q "Until 20:00 they wait in the queue ($LABEL)" "$T/send.log" &&
  pass "4 Tue 18:30: the supply lead still announces the evening and says the rows wait until 20:00" || fail "4 lead: $(cat "$T/send.log")"

# 5. red controls ----------------------------------------------------------------------
jq -n -c '[{ask_id: "r1", state: "queued", class: "refactor", position: 1, _l: true},
           {ask_id: "b1", state: "queued", class: "bug", position: 2, _l: true}]' >"$T/rows.json"
a="$(VARIANT=drop line 2026-12-01T07:00Z)"; b="$(VARIANT=drop line 2026-12-01T18:59Z)"
[[ "$a" == "r1 b1" && "$b" == "r1 b1" ]] && pass "5 RED CONTROL hold dropped: the 08:00 and 19:59 refactor rows are placed (cases 2 08:00 / 19:59 go red)" ||
  fail "5 RED CONTROL drop not seen: 08:00 '$a', 19:59 '$b'"
a="$(VARIANT=fixed line 2026-07-14T06:00Z)"; b="$(VARIANT=fixed line 2026-12-01T07:00Z)"
[[ "$a" == "r1 b1" && "$b" == "b1" ]] && pass "5 RED CONTROL fixed UTC+1: winter 08:00 still held, summer 08:00 CEST placed (the DST case goes red)" ||
  fail "5 RED CONTROL fixed offset not seen: summer '$a', winter '$b'"

# 6. a NEW session of a paused lane starts paused (SPL-6890) ---------------------------
# The pause note goes once per lane per window; an hourly rotation or a watchdog
# restart starts a session that never read it (c-134, 2026-12-01). The new
# session's seed, written on the lane's own box from its brief, carries the pause.
# seed KIND(rotate|restart) NOW CLASS [VARIANT]: the seed text of c-950; its
# stderr in $T/sd/err; SEED_CNF (optional) is the RHYTHM_CNF
seed() {
  local kind="$1" now="$2" cls="$3" variant="${4:-none}"
  rm -rf "$T/sd"; mkdir -p "$T/sd/spool/c-950/lifetime" "$T/sd/home"
  printf '# Lane brief: x\nClass: %s\nKind: simple_coding\n' "$cls" >"$T/sd/spool/c-950/lifetime/brief.md"
  echo handoff >"$T/sd/hand.md"
  env -i PATH="$PATH" HOME="$T/sd/home" SPOOL_ROOT="$T/sd/spool" SPOOL_TEST=1 PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" \
    RHYTHM_NOW="$now" RHYTHM_CNF="${SEED_CNF:-}" KIND="$kind" VARIANT="$variant" D="$T/sd" bash -c '
    do_log() { echo "LOG $*" >&2; }
    source "$1/src/bash/run/spl-rotate-lib.func.sh"
    source "$1/src/bash/run/spl-lane-rotate.func.sh"
    source "$1/src/bash/run/spl-agent-restart.func.sh"
    [[ "$VARIANT" == nohook ]] && spl_refactor_hold_seed_line() { :; }
    [[ "$VARIANT" == nowarn ]] && eval "$(declare -f spl_refactor_hold_seed_line | grep -v "could not be read")"
    ROTATE_BOX=box ROTATE_RID=20261201T1447Z-c-950 ROTATE_HANDOFF="$D/hand.md" ROTATE_ACK_TIMEOUT=900
    if [[ "$KIND" == rotate ]]; then spl_lane_rotate_seed c-950 "$D/seed.md"; cat "$D/seed.md"
    else ARS_CAUSE=planned ARS_EV=x ARS_N=2 REBIRTH_MAX=3 TASK_RESTART_MAX=3 \
      spl_ars_seed_text c-950 rid1 20261201T1447Z "$D/hand.md" "$SPOOL_ROOT/c-950/lifetime/brief.md" 0 1; fi' _ "$PROJ_ROOT" 2>"$T/sd/err"
}
paused() { grep -c '\*\*REFACTOR WORKDAY HOLD: PAUSE\.\*\*' <<<"$1"; }
s="$(seed rotate 2026-12-01T13:47Z refactor)"
[[ "$(paused "$s")" == 1 ]] && grep -q "^## Refactor workday hold: you start PAUSED" <<<"$s" && grep -q "Your task brief, unchanged" <<<"$s" &&
  pass "6 Tue 14:47 CET: the hourly rotation's seed of a refactor lane carries the pause once, its brief steps kept (a new session is paused again)" ||
  fail "6 rotation seed in the hold: $(paused "$s") pause line(s): $s"
a="$(grep -n "^## Refactor workday hold: you start PAUSED" <<<"$s" | cut -d: -f1)"; b="$(grep -n "^4\. Then continue the task" <<<"$s" | cut -d: -f1)"
[[ -n "$a" && -n "$b" ]] && ((a < b)) && pass "6 the rotation seed's pause comes before its step 4 \"continue the task\", as the restart seed's before section A (R7 N2)" ||
  fail "6 rotation seed order: pause at line '$a', step 4 at line '$b'"
s="$(seed restart 2026-12-01T13:47Z refactor)"
[[ "$(paused "$s")" == 1 ]] && grep -q "## A. Your brief" <<<"$s" &&
  pass "6 Tue 14:47 CET: the watchdog restart's seed of a refactor lane carries the pause once" || fail "6 restart seed in the hold: $s"
a="$(paused "$(seed rotate 2026-12-01T19:00Z refactor)")"; b="$(paused "$(seed restart 2026-12-05T11:00Z refactor)")"
c="$(paused "$(seed rotate 2026-12-01T13:47Z bug)")"; d="$(paused "$(seed restart 2026-12-01T13:47Z feature)")"
[[ "$a$b$c$d" == 0000 ]] && pass "6 no pause in the seed at Tue 20:00, on Sat, or of a Class: bug / feature lane inside the hold" ||
  fail "6 pause lines: 20:00 $a, Sat $b, bug $c, feature $d (want 0 each)"
s="$(seed rotate 2026-12-01T13:47Z refactor nohook)"
[[ "$(paused "$s")" == 0 ]] && pass "6 RED CONTROL the seed hook dropped: the rotated refactor lane starts unpaused (the 6 rotation case goes red)" ||
  fail "6 RED CONTROL nohook not seen: $(paused "$s")"
# R7 N4: a hold cnf that cannot be read is open (fail-open), with one WARN
for k in rotate restart; do
  s="$(SEED_CNF="$T/no-such-cnf.yaml" seed "$k" 2026-12-01T13:47Z refactor)"
  w="$(grep -c "WARN the refactor workday hold could not be read: c-950's new session starts with no pause note" "$T/sd/err")"
  [[ "$(paused "$s")" == 0 && "$w" == 1 ]] && pass "6 $k seed, hold cnf unreadable at Tue 14:47 CET: no pause (fail-open) and ONE WARN on stderr (R7 N4)" ||
    fail "6 $k seed, unreadable cnf: $(paused "$s") pause line(s), $w WARN line(s): $(cat "$T/sd/err")"
done
s="$(SEED_CNF="$T/no-such-cnf.yaml" seed rotate 2026-12-01T13:47Z bug)"
[[ ! -s "$T/sd/err" ]] && pass "6 a Class: bug lane's seed reads no hold, so no WARN either" || fail "6 bug lane WARN: $(cat "$T/sd/err")"
s="$(SEED_CNF="$T/no-such-cnf.yaml" seed rotate 2026-12-01T13:47Z refactor nowarn)"
[[ "$(paused "$s")" == 0 ]] && ! grep -q "could not be read" "$T/sd/err" &&
  pass "6 RED CONTROL the WARN dropped: the unreadable hold leaves a silent unpaused seed (the N4 case goes red)" ||
  fail "6 RED CONTROL nowarn not seen: $(cat "$T/sd/err")"

echo
((fails == 0)) && { echo "spl-refactor-hold: all passed"; exit 0; }
echo "spl-refactor-hold: $fails failure(s)"; exit 1
