#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: the work windows (spec 166 rows B9 and B10, SPL-7147; owner HUM-10,
#          t1 e4b7878a msgs 2a349537 and 7f37902a; t1 b15f4059 "add this new
#          rule fo rthe perf round as well", "the bug fixes must run
#          constantly"; poll 4f78f5f4 answer A: a held lane "Is closed at the
#          hold start (handoff and worktree kept) and restored when its window
#          opens"). Default table: refactor and perf held Mon-Fri 08:00 to
#          20:00 Europe/Berlin, bug never, every other class always open.
#   1. the verdict per class (do_spl_work_windows WORK_CLASS=...) at each
#      edge, winter (CET) Tue 2026-12-01 and summer (CEST) Tue 2026-07-14:
#      refactor and perf 07:59 open, 08:00 held, 19:59 held, 20:00 open; Sat
#      open; bug and feature open at every one; the read action's table
#      names the next edge (Tue 08:00 -> opens 20:00; Fri 20:00 -> held Mon
#      08:00); a cnf that holds bug is refused; cnf days [6] reads "Sat" and
#      holds on Saturday only; cnf days [] is refused; the old
#      do_spl_refactor_hold answers as WORK_CLASS=refactor
#   2. the placer's line (spl_spawn_place_work_window_hold, then
#      spl_spawn_place_line) on [refactor, perf (a resume brief: "perf round"
#      in its nested second heading),
#      bug (brief heading "perf round", Class: bug), feature]: 07:59 all
#      placed; 08:00 the refactor and perf rows held in place with their WAIT
#      lines, one "hold reason=" line per class naming that class's rows
#      only; 20:00 placed, WAIT lines
#      gone; per class: a cnf perf window 06-22 holds the perf row at 07:30
#      CET while the refactor row is placed; cnf refactor enabled: false;
#      cnf holding bug: refused, one WARN, rows placed as before; the seam
#      WORK_WINDOW_FORCE; an R7 seat row (feature + bypass) of a refactor and
#      of a perf lane held, a Class: bug seat placed
#   3. the supply: the hourly refactor blocker silent inside the window, the
#      lead says until when the rows wait
#   4. running lanes (do_spl_work_window_lanes, its seams): Tue 08:00 the
#      refactor and the perf lane are closed (handoff, record, pane
#      respawned), the bug and feature lanes and a role seat are not; a push
#      under a lane defers its close; inside the window a second tick closes
#      nothing more and restores nothing; the hourly rotation and the
#      watchdog (spl_wd_skip: situations, takeover, restart) skip a held
#      lane: 0 rotations and 0 restarts inside the window; 20:00 (CET) and
#      20:00 CEST (18:00Z) restore both, the records gone; per class (perf
#      06-22): refactor restored at 20:00, perf at 22:00; a failed restore
#      keeps the record, the 3rd failure sends ONE blocker; an unreadable
#      table restores the held lanes (fail-open); DRY_RUN=1 changes nothing;
#      boot restore skips a held lane; the REAL restart (do_spl_agent_restart
#      and its gate spl_ars_gate, only spl_ars_run stubbed) of a held lane
#      a reboot left with no window and no process: restored (WD_BOOT_ID);
#      a held lane retired during its hold: rc 3, the record dropped (GONE),
#      no blocker, no retry; a restart refused "this box has no agy CLI"
#      (rc 1, SPL-8025) is tried once, the record dropped (NOT-HERE), ONE
#      blocker naming the box; a held lane whose brief says "Box: box2
#      ONLY" is not restarted on box1 (dropped, ONE blocker), restored on
#      box2 (control); a lane whose topic the owner paused (spec 179,
#      spl_paused_lane_why through TOPIC_PAUSED_CMD): not closed at 08:00,
#      and a held one paused later is not restored at 20:00, its record
#      dropped; a lane under two names (<id> -> <id>@<box>, CLE-111 ->
#      c-111; SPL-7535) restored ONCE under its id, the restart stub
#      refusing a second start (start grace, rc 4): no FAIL or WARN, no record
#      left; a record with no class restarts nothing, dropped with one WARN
#   5. RED CONTROLS (code variants): the window read with a fixed UTC+1
#      offset -> the summer 08:00 CEST rows / lanes are not held; the perf
#      heading not read -> the perf row and lane run inside a perf-only
#      window; the held check dropped from the rotation and the watchdog ->
#      the held lane is rotated and not skipped; the restart without
#      WD_BOOT_ID -> the rebooted held lane is not restored; rc 3 read as a
#      failure -> the retired lane's record stays and is retried; the
#      pause check dropped -> the paused lane is closed; each name of a
#      symlinked spool dir listed -> the second name logs a WARN / FAIL
#   6. a new session's seed (rotation and restart) of a lane of a held class
#      carries the held note; none at 20:00, on Sat or for bug / feature; an
#      unreadable table: none and ONE WARN; RED CONTROL: the hook dropped
#   7. blockers (SPL-7709; owner HUM-10, csitea 50e26cfe, msgs bef455a4,
#      6ab8dfbf "The rule should be for non-blockers only", ae03e77c "it gets
#      prioritized"): at Tue 08:00 a refactor lane whose brief says
#      `Blocker: <why>` stays open ("OPEN blocker" in lanes.log), the same
#      lane without it is closed (control); a held lane marked a blocker
#      later is restored inside the window; the placer's line keeps a
#      queued Blocker: refactor row at 08:00 while the plain refactor row
#      holds; the band pick takes the Blocker: refactor row (queue
#      position 3) first, Sat and Tue 08:00, one bypass log line (WHY
#      blocker); without the line the band takes the bug row (control); a
#      blocker lane's new session gets no held note
#   8. PRIO-01 first and the work windows (SPL-9271; measured 2026-12-23
#      15:53Z: a priority 1 refactor row held by its window held 91 lower
#      rows): at Tue 08:00, with no WAIT line yet (the first tick), such a
#      row holds no lower row, its WAIT line says so, and at 20:00 it holds
#      them again and is taken first; its brief's Class: and an R7 seat's
#      count as in 2; CONTROLS that still hold the lower rows: a priority 1
#      bug row, the refactor row outside the window, a refactor row with a
#      Blocker: line (it stays in line, alone); the claim path
#      (spl_spawn_claim_p1) answers as the placer in each; RED CONTROL: the
#      window not read in spl_spawn_q_p1_stuck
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
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'  # SPL-9515: no priority-1 discussion left
mkdir -p "$T/asks" "$T/spool" "$T/briefs"
LR="work window refactor (08-20 Mon-Fri Europe/Berlin)"
LP="work window perf (08-20 Mon-Fri Europe/Berlin)"

# VARIANT swaps code for a red control: fixed (a UTC+1 window read),
# noperf (the perf heading not read), nocheck (the held check dropped).
VARIANTS='
    case "$VARIANT" in
      fixed) spl_ww_in() { local d h k="$1"; [[ -n "${SPL_WW_ON[$k]+x}" ]] && ((SPL_WW_ON[$k])) || return 1
               read -r d h < <(TZ=UTC-1 date -d "@$2" "+%u %H"); [[ " ${SPL_WW_DAYS[$k]} " == *" $d "* ]] &&
               ((10#$h >= SPL_WW_START[$k] && 10#$h < SPL_WW_END[$k])); } ;;
      noperf) eval "$(declare -f spl_ww_class_r | sed "s/perf\[-\\\\ \]round/NO-SUCH-HEADING/")" ;;
      nocheck) spl_work_window_lane_why() { return 1; } ;;
      noboot) eval "$(declare -f spl_wwl_restart | sed "s/ WD_BOOT_ID=\"\$1\"//")" ;;
      norc3) eval "$(declare -f spl_wwl_restore | sed "s/rc == 3/rc == 99/")" ;;
      nopause) spl_wwl_paused() { return 1; } ;;
      nop1) spl_ww_ask_held_r() { REPLY=""; return 1; } ;;
      nodedupe) spl_wwl_records() { local f; for f in "$SPOOL_ROOT"/*/lifetime/work-window-held; do [[ -f "$f" ]] || continue
                  f="${f%/lifetime/work-window-held}"; printf "%s\n" "${f##*/}"; done; } ;;
    esac'

# One placer shell; the body runs after the sources. Sends go to $T/send.log.
run() {  # NOW BODY [ENV...]
  local now="$1" body="$2"; shift 2
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$T/asks" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@sat \
    RHYTHM_NOW="$now" SHARE="$T/share.json" SEND_LOG="$T/send.log" ROWS="$T/rows.json" VARIANT="${VARIANT:-none}" \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" VARIANTS="$VARIANTS" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    spl_spawn_group_feed() { :; }
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    SPOOL_PARTICIPANT_RX="[a-z]-[0-9]{3}"
    eval "$VARIANTS"
    spl_spawn_share() { cat "$SHARE"; }
    spl_spawn_q_send() { printf "%s|%s|%s|%s|%s\n" "$@" >>"$SEND_LOG"; [[ -z "${SEND_FAIL:-}" ]]; }
    eval "$2"' _ "$PROJ_ROOT" "$body" 2>&1
}
verdict() { run "$1" 'WORK_CLASS='"$2"' do_spl_work_windows' "${@:3}" | grep -xE 'held|open'; }
line() { run "$1" 'r="$(spl_spawn_place_work_window_hold "$(cat "$ROWS")" 2>"$SPOOL_ASKS_DIR/log")"; spl_spawn_place_line "$r" | jq -r "[.[].ask_id] | join(\" \")"' "${@:2}"; }
waitline() { awk -F'\t' -v i="$1" '$1 == i { print $3 }' "$T/asks/.place.wait" 2>/dev/null; }
printf '# Lane brief: resume rotate-2-resume-202612030944 (lane a-169)\n\n# Lane brief: R7 REVIEW of SPL-7100 (perf round 24 row 02), agy\nClass: refactor\n' >"$T/briefs/c002-perf-round-24-p24-02.md"
printf '# Lane brief: bug in perf round 24 counters\nClass: bug\n' >"$T/briefs/c002-bug-perf-round-counters.md"
jq -n -c '[{ask_id: "r1", state: "queued", class: "refactor", position: 1, _l: true},
           {ask_id: "p1", state: "queued", class: "refactor", placement: "claude:c002-perf-round-24-p24-02", position: 2, _l: true},
           {ask_id: "b1", state: "queued", class: "bug", placement: "claude:c002-bug-perf-round-counters", position: 3, _l: true},
           {ask_id: "f1", state: "queued", class: "feature", position: 4, _l: true}]' >"$T/rows.json"
cnf() { printf 'env:\n  rhythm:\n    timezone: Europe/Berlin\n    work_windows:\n%s\n' "$2" >"$T/$1.yaml"; }
cnf perfwide '      refactor: {start: 8, end: 20}
      perf: {start: 6, end: 22}
      bug: {enabled: false}'
cnf perfonly '      perf: {start: 8, end: 20}'
cnf refoff '      refactor: {enabled: false}
      perf: {start: 8, end: 20}'
cnf bugon '      refactor: {start: 8, end: 20}
      bug: {start: 8, end: 20}'

# 1. the verdict per class at the edges ----------------------------------------------------
for c in "2026-12-01T06:59Z open Tue 07:59 CET" "2026-12-01T07:00Z held Tue 08:00 CET" "2026-12-01T18:59Z held Tue 19:59 CET" \
         "2026-12-01T19:00Z open Tue 20:00 CET" "2026-12-05T11:00Z open Sat 12:00 CET" \
         "2026-07-14T05:59Z open Tue 07:59 CEST" "2026-07-14T06:00Z held Tue 08:00 CEST" \
         "2026-07-14T17:59Z held Tue 19:59 CEST" "2026-07-14T18:00Z open Tue 20:00 CEST"; do
  read -r now want what <<<"$c"
  got="$(verdict "$now" refactor) $(verdict "$now" perf) $(verdict "$now" bug) $(verdict "$now" feature)"
  [[ "$got" == "$want $want open open" ]] && pass "1 $what ($now): refactor $want, perf $want, bug open, feature open" ||
    fail "1 $what ($now): got '$got', want '$want $want open open'"
done
got="$(run 2026-12-01T07:00Z do_spl_work_windows)"
grep -qP '^refactor\theld\t08-20 Mon-Fri Europe/Berlin\topens Tue 2026-12-01 20:00 CET \(19:00Z\)$' <<<"$got" &&
  grep -qP '^perf\theld\t' <<<"$got" && grep -qP '^bug\topen\tnever held\t-$' <<<"$got" &&
  pass "1 the read action at Tue 08:00 CET: refactor and perf held, next edge 'opens Tue 20:00 CET (19:00Z)'; bug never held" || fail "1 read action: $got"
got="$(run 2026-12-04T19:00Z do_spl_work_windows)"
grep -qP '^perf\topen\t.*\theld Mon 2026-12-07 08:00 CET \(07:00Z\)$' <<<"$got" &&
  pass "1 the read action at Fri 20:00 CET: perf open, next edge 'held Mon 2026-12-07 08:00 CET (07:00Z)'" || fail "1 read action Fri: $got"
got="$(run 2026-07-14T06:00Z do_spl_work_windows)"
grep -qP '^refactor\theld\t.*opens Tue 2026-07-14 20:00 CEST \(18:00Z\)$' <<<"$got" && pass "1 summer: the next edge reads 20:00 CEST (18:00Z)" || fail "1 summer read: $got"
got="$(run 2026-12-01T07:00Z do_spl_work_windows RHYTHM_CNF="$T/bugon.yaml")"
grep -q 'FATAL cnf env.rhythm.work_windows.bug holds bug fixes' <<<"$got" && pass "1 a cnf that holds bug fixes is refused" || fail "1 bug window: $got"
cnf sat '      refactor: {start: 8, end: 20, days: [6]}'
got="$(run 2026-12-05T11:00Z do_spl_work_windows RHYTHM_CNF="$T/sat.yaml")"; a="$(verdict 2026-12-01T11:00Z refactor RHYTHM_CNF="$T/sat.yaml")"
grep -qP '^refactor	held	08-20 Sat Europe/Berlin	' <<<"$got" && [[ "$a" == open ]] &&
  pass "1 cnf days [6]: the window reads '08-20 Sat', held on Sat noon, open on Tue noon" || fail "1 days [6]: Sat '$got', Tue '$a'"
cnf nodays '      refactor: {start: 8, end: 20, days: []}'
got="$(run 2026-12-01T07:00Z do_spl_work_windows RHYTHM_CNF="$T/nodays.yaml")"
grep -q 'FATAL cnf env.rhythm.work_windows.refactor.days must name at least one ISO day' <<<"$got" && pass "1 cnf days [] is refused" || fail "1 days []: $got"
a="$(run 2026-12-01T07:00Z 'source "$1/src/bash/run/spl-refactor-hold.func.sh"; do_spl_refactor_hold' | grep -xE 'held|open')"
b="$(run 2026-12-01T19:00Z 'source "$1/src/bash/run/spl-refactor-hold.func.sh"; do_spl_refactor_hold' | grep -xE 'held|open')"
[[ "$a $b" == "held open" ]] && pass "1 the old do_spl_refactor_hold answers as WORK_CLASS=refactor: held Tue 08:00, open 20:00" || fail "1 do_spl_refactor_hold: '$a' '$b'"

# 2. the placer's line ---------------------------------------------------------------------
got="$(line 2026-12-01T06:59Z)"
[[ "$got" == "r1 p1 b1 f1" ]] && pass "2 Tue 07:59: every row placed in order" || fail "2 07:59: line '$got'"
got="$(line 2026-12-01T07:00Z)"
if [[ "$got" == "b1 f1" ]] && [[ "$(waitline r1)" == "$LR: placed from Tue 2026-12-01 20:00 CET (19:00Z)" ]] &&
   [[ "$(waitline p1)" == "$LP: placed from Tue 2026-12-01 20:00 CET (19:00Z)" ]] && [[ -z "$(waitline b1)" ]] &&
   [[ "$(grep -c "hold reason=$LR" "$T/asks/log")" == 1 && "$(grep -c "hold reason=$LP" "$T/asks/log")" == 1 ]] &&
   grep -q "hold reason=$LR: .*(spec 166 row B10; held: r1)$" "$T/asks/log" && grep -q "hold reason=$LP: .*(spec 166 row B10; held: p1)$" "$T/asks/log"; then
  pass "2 Tue 08:00: the refactor and the perf row held in place (WAIT names the window and 20:00), the bug row with a perf heading and the feature row placed, one hold line per class naming its own rows"
else fail "2 08:00: line '$got', wait r1 '$(waitline r1)' p1 '$(waitline p1)', log $(cat "$T/asks/log")"; fi
got="$(line 2026-12-01T18:59Z)"
[[ "$got" == "b1 f1" ]] && pass "2 Tue 19:59: held" || fail "2 19:59: line '$got'"
got="$(line 2026-12-01T19:00Z)"
[[ "$got" == "r1 p1 b1 f1" && -z "$(waitline r1)$(waitline p1)" ]] && pass "2 Tue 20:00: placed, the WAIT lines gone" || fail "2 20:00: line '$got'"
got="$(line 2026-07-14T06:00Z)"; g2="$(line 2026-07-14T05:59Z)"
[[ "$got" == "b1 f1" && "$g2" == "r1 p1 b1 f1" ]] && pass "2 summer: 08:00 CEST (06:00Z) held, 07:59 CEST placed" || fail "2 summer: 06:00Z '$got', 05:59Z '$g2'"
got="$(line 2026-12-01T06:30Z RHYTHM_CNF="$T/perfwide.yaml")"; g2="$(line 2026-12-01T19:30Z RHYTHM_CNF="$T/perfwide.yaml")"
[[ "$got" == "r1 b1 f1" && "$g2" == "r1 b1 f1" ]] &&
  pass "2 per class (cnf perf 06-22): at 07:30 and 20:30 CET the perf row is held, the refactor row placed" || fail "2 per class: 07:30 '$got', 20:30 '$g2'"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/refoff.yaml")"
[[ "$got" == "r1 b1 f1" ]] && pass "2 cnf refactor enabled: false: the refactor row placed, the perf row still held" || fail "2 refoff: '$got'"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/bugon.yaml")"
[[ "$got" == "r1 p1 b1 f1" ]] && grep -q "WARN the work windows (cnf env.rhythm.work_windows) could not be read" "$T/asks/log" &&
  pass "2 cnf holding bug: refused, one WARN, rows placed as before" || fail "2 bugon: '$got', log $(cat "$T/asks/log")"
got="$(line 2026-12-01T07:00Z WORK_WINDOW_FORCE=open)"; g2="$(line 2026-12-05T11:00Z WORK_WINDOW_FORCE=held)"
[[ "$got" == "r1 p1 b1 f1" && "$g2" == "b1 f1" ]] && pass "2 seam WORK_WINDOW_FORCE: open places at Tue 08:00, held holds at Sat 12:00" || fail "2 FORCE: '$got' '$g2'"
# a review seat is queued as feature + bypass (SPL-5638); its brief decides, as the share does
GO=994f2257-8ad1-4010-88c8-4f0a16230937
printf '# R7 review\nClass: refactor\n' >"$T/briefs/c002-x-refactor-reviewer.md"
printf '# Lane brief: R7 REVIEW of SPL-7100 (perf round 24 row 02)\nClass: refactor\n' >"$T/briefs/c002-z-perf-reviewer.md"
printf '# R7 review\nClass: bug\n' >"$T/briefs/c002-y-bug-reviewer.md"
printf '2026-12-01T06:00Z\ts1\t%s\tc-002\tx\n2026-12-01T06:00Z\ts2\t%s\tc-002\ty\n2026-12-01T06:00Z\ts3\t%s\tc-002\tz\n' "$GO" "$GO" "$GO" >"$T/asks/bypass.tsv"
cp "$T/rows.json" "$T/rows4.json"
jq -n -c '[{ask_id: "s1", state: "queued", class: "feature", placement: "claude:c002-x-refactor-reviewer", position: 1, _l: true},
           {ask_id: "s2", state: "queued", class: "feature", placement: "claude:c002-y-bug-reviewer", position: 2, _l: true},
           {ask_id: "s3", state: "queued", class: "feature", placement: "claude:c002-z-perf-reviewer", position: 3, _l: true},
           {ask_id: "b1", state: "queued", class: "bug", position: 4, _l: true}]' >"$T/rows.json"
got="$(line 2026-12-01T07:00Z)"; w3="$(waitline s3)"; g2="$(line 2026-12-01T19:00Z)"
[[ "$got" == "s2 b1" && "$g2" == "s1 s2 s3 b1" && "$w3" == "$LP: placed from Tue 2026-12-01 20:00 CET (19:00Z)" ]] &&
  pass "2 Tue 08:00: the R7 seat rows of a refactor and of a perf lane (feature + bypass) held, the perf one under the perf window; a Class: bug seat placed; 20:00 all placed" ||
  fail "2 seat rows: 08:00 '$got', 20:00 '$g2', s3 wait '$w3'"
mv "$T/rows4.json" "$T/rows.json"; rm -f "$T/asks/bypass.tsv"

# 3. the supply blocker ------------------------------------------------------------------
jq -n -c '{known: 10, unknown: 0, lanes: [], bypasses: [], h24: {by: {refactor: {lo: 20, hi: 30}, bug: {lo: 20, hi: 30}}},
  by: {refactor: {n: 1, pct: 10, lo: 10, hi: 20}, bug: {n: 1, pct: 10, lo: 15, hi: 20}, feature: {n: 8, pct: 80, lo: 60, hi: 100}}}' >"$T/share.json"
jq -n -c '[{ask_id: "f0", state: "queued", class: "feature", position: 1}]' >"$T/rows-s.json"
supply() { rm -f "$T/asks"/.share.*; : >"$T/send.log"; run "$1" 'spl_ww_state; spl_spawn_place_supply c-001@sat "$(cat "$T/rows-s.json")"' T="$T" "${@:2}" >"$T/out"; }
supply 2026-12-01T11:00Z SPAWN_SUPPLY_LEAD_MIN=0
! grep -q "SPAWN SHARE: refactor share" "$T/send.log" && grep -q "SPAWN SHARE: bug share 10% < 20%" "$T/send.log" &&
  pass "3 Tue noon: no hourly refactor blocker while refactor is held, the bug one still goes" || fail "3 Tue noon: $(cat "$T/send.log")"
supply 2026-12-05T11:00Z SPAWN_SUPPLY_LEAD_MIN=0
grep -q "SPAWN SHARE: refactor share 10% < 20%" "$T/send.log" && pass "3 Sat noon: the hourly refactor blocker goes" || fail "3 Sat noon: $(cat "$T/send.log")"
supply 2026-12-01T17:30Z
grep -q "SPAWN SUPPLY LEAD: the night of 2026-12-01" "$T/send.log" && grep -q "Until Tue 2026-12-01 20:00 CET (19:00Z) they wait in the queue ($LR)" "$T/send.log" &&
  pass "3 Tue 18:30: the supply lead says the rows wait until 20:00 CET" || fail "3 lead: $(cat "$T/send.log")"

# 4. running lanes ---------------------------------------------------------------------------
L="$T/lanes"; mkdir -p "$L/bin"
lane() {  # ID BRIEF_HEADING CLASS
  mkdir -p "$L/spool/$1/lifetime"; printf '# Lane brief: %s\nClass: %s\n' "$2" "$3" >"$L/spool/$1/lifetime/brief.md"
}
lane c-100 "refactor the queue view" refactor
lane c-101 "perf round 24 row 02 (p24-02)" refactor
lane c-102 "bug in the perf round counters" bug
lane c-103 "a feature" feature
lane c-001 "the orchestrator seat" refactor
printf 'c-100 claude 1100 4000 %%100\nc-101 claude 1101 4000 %%101\nc-102 claude 1102 4000 %%102\nc-103 claude 1103 4000 %%103\nc-001 claude 1001 4000 %%1\n' >"$L/scan"
printf '#!/bin/bash\necho "$1" >>"%s/handoff.log"\n' "$L" >"$L/bin/handoff"
printf '#!/bin/bash\necho "$*" >>"%s/stop.log"\n' "$L" >"$L/bin/stop"
printf '#!/bin/bash\necho "$1" >>"%s/restore.log"\n[ ! -e "%s/restore.fail" ]\n' "$L" "$L" >"$L/bin/restore"
printf '#!/bin/bash\n[ "$1" = "$(cat "%s/gate.pid" 2>/dev/null)" ] && echo "running '"'"'git push origin HEAD:master'"'"' for 2 min"\nexit 0\n' "$L" >"$L/bin/gate"
printf '#!/bin/bash\necho "$*" >>"%s/send.log"\n' "$L" >"$L/bin/send"
chmod +x "$L/bin/"*
tick() {  # NOW [ENV...]
  local now="$1"; shift
  env -i PATH="$PATH" HOME="$T" SPOOL_ROOT="$L/spool" SPOOL_TEST=1 PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" RHYTHM_NOW="$now" DRY_RUN=0 \
    WORK_WINDOW_LANES_SCAN_CMD="cat $L/scan" WORK_WINDOW_LANES_HANDOFF_CMD="$L/bin/handoff" WORK_WINDOW_LANES_STOP_CMD="$L/bin/stop" \
    WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore" WORK_WINDOW_LANES_GATE_CMD="$L/bin/gate" WORK_WINDOW_LANES_SEND="$L/bin/send" \
    VARIANT="${VARIANT:-none}" VARIANTS="$VARIANTS" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/run/spl-work-window-lanes.func.sh"
    source "$1/src/bash/run/spl-work-windows.func.sh"
    eval "$VARIANTS"
    do_spl_work_window_lanes' _ "$PROJ_ROOT" 2>&1
}
held() { local i o=""; for i in "$@"; do [[ -f "$L/spool/$i/lifetime/work-window-held" ]] && o+="$i "; done; printf '%s' "${o% }"; }
reset_l() { rm -f "$L"/*.log "$L/gate.pid" "$L/restore.fail" "$L"/spool/*/lifetime/work-window-held; rm -rf "$L/spool/dispatch"; }
ALL="c-100 c-101 c-102 c-103 c-001"

reset_l
out="$(tick 2026-12-01T07:00Z DRY_RUN=1)"
[[ -z "$(held $ALL)" && ! -e "$L/stop.log" ]] && grep -q "c-100 PLAN close: class refactor" <<<"$out" && grep -q "c-101 PLAN close: class perf" <<<"$out" &&
  pass "4 DRY_RUN=1 at Tue 08:00: the plan names c-100 (refactor) and c-101 (perf), nothing closed" || fail "4 dry run: held '$(held $ALL)': $out"
out="$(tick 2026-12-01T07:00Z)"
rec="$L/spool/c-101/lifetime/work-window-held"
if [[ "$(held $ALL)" == "c-100 c-101" && "$(sort "$L/handoff.log" | paste -sd' ')" == "c-100 c-101" ]] &&
   grep -q '^c-100 1100 %100 c-100 is held by its work window refactor .*restored from its handoff at Tue 2026-12-01 20:00 CET (19:00Z)' "$L/stop.log" &&
   grep -qx 'class=perf' "$rec" && grep -qx "opens_at=$(date -d 2026-12-01T19:00Z +%s)" "$rec" && grep -qx "label=$LP" "$rec" &&
   [[ "$(grep -c ' CLOSED ' "$L/spool/dispatch/work-window/lanes.log")" == 2 ]]; then
  pass "4 Tue 08:00 CET: the refactor and the perf lane closed (handoff first, record, pane respawned with the notice); bug, feature and the role seat run on"
else fail "4 close: held '$(held $ALL)', handoffs '$(cat "$L/handoff.log" 2>/dev/null)', stops '$(cat "$L/stop.log" 2>/dev/null)': $out"; fi
out="$(tick 2026-12-01T13:00Z)"
[[ "$(held $ALL)" == "c-100 c-101" && "$(wc -l <"$L/stop.log")" == 2 && ! -e "$L/restore.log" ]] &&
  pass "4 Tue 14:00 CET, inside the window: no second close, no restore" || fail "4 inside: held '$(held $ALL)', $(cat "$L/restore.log" 2>/dev/null): $out"
# the held lane against the rotation and the watchdog, inside its window
rot() {  # ID: the rotation's decision for a lane due for its hourly rotation
  env -i PATH="$PATH" HOME="$T" SPOOL_ROOT="$L/spool" SPOOL_TEST=1 VARIANT="${VARIANT:-none}" VARIANTS="$VARIANTS" bash -c '
    do_log() { :; }
    source "$1/src/bash/run/spl-rotate-lib.func.sh"; source "$1/src/bash/run/spl-lane-rotate.func.sh"
    eval "$VARIANTS"
    spl_lane_rotate_say() { echo "SAY $2"; }; spl_lane_rotate_start() { echo "START $1"; }
    spl_lane_rotate_ctx_open() { return 1; }; spl_lane_rotate_paused() { return 1; }; spl_lane_rotate_limit() { :; }
    spl_lane_rotate_warn() { :; }; spl_lane_rotate_recent() { :; }; spl_lane_rotate_accepted() { return 1; }
    spl_rotate_stalled() { :; }; spl_lane_rotate_busy() { :; }; spl_lane_rotate_workdir() { :; }; spl_lane_rotate_login_ok() { return 0; }
    spl_rotate_human_hold() { :; }
    LR_ROLE_ROT="" LR_ROLES=" " LR_INFLIGHT=" " LR_SLOTS=1 LR_K=0 ROTATE_LANE_WARN_AGE=2700 ROTATE_LANE_MAX_AGE=3600 ROTATE_LANE_CAP=3 ROTATE_LANE_SLOT=300
    spl_lane_rotate_consider "$2" claude 4242 4000 %9 1' _ "$PROJ_ROOT" "$1" 2>&1
}
wdskip() {  # ID: why the watchdog leaves it out this tick
  env -i PATH="$PATH" HOME="$T" SPOOL_ROOT="$L/spool" SPOOL_TEST=1 LEASE_DIR="$T/lease" WD_DIR="$T/wd" VARIANT="${VARIANT:-none}" VARIANTS="$VARIANTS" bash -c '
    do_log() { :; }
    source "$1/src/bash/run/spl-watchdog.func.sh"
    eval "$VARIANTS"
    WD_START_GRACE=60 ROTATE_LOG="$LEASE_DIR/rotate.log" WD_SFX=""
    mkdir -p "$LEASE_DIR" "$WD_DIR" "$WD_DIR/ctx"
    spl_wd_skip "$2" 4242 "$(date +%s)" "$WD_DIR" "$WD_DIR/ctx"' _ "$PROJ_ROOT" "$1" 2>&1
}
a="$(rot c-100)"; b="$(rot c-103)"; c="$(wdskip c-101)"; d="$(wdskip c-103)"
if [[ "$(grep -c '^START' <<<"$a")" == 0 ]] && grep -q "^SAY SKIP held by its $LR since 2026-12-01T07:00Z, restored at 2026-12-01T19:00Z" <<<"$a" &&
   [[ "$(grep -c '^START' <<<"$b")" == 1 ]] && grep -q "^work window: held by its $LP" <<<"$c" && [[ -z "$d" ]]; then
  pass "4 inside the window the held lanes get 0 rotations (the rotation SKIPs c-100) and 0 restarts (spl_wd_skip, the gate of the watchdog's situations, takeover and restart, leaves c-101 out); an open feature lane is rotated and checked"
else fail "4 held vs rotation/watchdog: rot c-100 '$a' | rot c-103 '$b' | wd c-101 '$c' | wd c-103 '$d'"; fi
for g in spl_wdt_gate spl_ars_gate; do
  f="$(grep -l "^$g()" "$PROJ_ROOT"/src/bash/run/*.func.sh)"
  awk -v g="$g" '$0 ~ "^"g"\\(\\)" {i = 1} i && /spl_wd_skip/ {f = 1} i && /^}/ {exit} END {exit !f}' "$f" &&
    pass "4 $g (${f##*/}) runs spl_wd_skip, so a held lane is refused there too" || fail "4 $g does not run spl_wd_skip"
done
a="$(VARIANT=nocheck rot c-100)"; c="$(VARIANT=nocheck wdskip c-101)"
[[ "$(grep -c '^START' <<<"$a")" == 1 && -z "$c" ]] && pass "5 RED CONTROL the held check dropped: the held lane is rotated and the watchdog checks it (the 0-rotation case goes red)" ||
  fail "5 RED CONTROL nocheck not seen: rot '$a', wd '$c'"
out="$(tick 2026-12-01T19:00Z)"
[[ -z "$(held $ALL)" && "$(sort "$L/restore.log" | paste -sd' ')" == "c-100 c-101" ]] && [[ "$(grep -c ' RESTORED ' "$L/spool/dispatch/work-window/lanes.log")" == 2 ]] &&
  pass "4 Tue 20:00 CET: both restored from their handoff (do_spl_agent_restart CAUSE=work-window), the records gone" || fail "4 restore: held '$(held $ALL)', $(cat "$L/restore.log" 2>/dev/null): $out"
# a push under c-100 at the hold start defers its close until it ends
reset_l; echo 1100 >"$L/gate.pid"
out="$(tick 2026-12-01T07:00Z)"
[[ "$(held $ALL)" == "c-101" ]] && grep -q "c-100 DEFER gate: running 'git push" <<<"$out" || fail "4 gate: held '$(held $ALL)': $out"
rm -f "$L/gate.pid"; out="$(tick 2026-12-01T07:03Z)"
[[ "$(held $ALL)" == "c-100 c-101" ]] && pass "4 a push under c-100 at 08:00: its close is deferred, it is closed on the first tick after the push" || fail "4 gate end: held '$(held $ALL)': $out"
# summer edges
reset_l; tick 2026-07-14T05:59Z >/dev/null; a="$(held $ALL)"; tick 2026-07-14T06:00Z >/dev/null; b="$(held $ALL)"
tick 2026-07-14T17:59Z >/dev/null; c="$(held $ALL)"; tick 2026-07-14T18:00Z >/dev/null; d="$(held $ALL)"
[[ -z "$a" && "$b" == "c-100 c-101" && "$c" == "$b" && -z "$d" ]] &&
  pass "4 summer (CEST): 07:59 none closed, 08:00 (06:00Z) closed, 19:59 still held, 20:00 (18:00Z) restored" || fail "4 summer: '$a' '$b' '$c' '$d'"
reset_l; VARIANT=fixed tick 2026-07-14T06:00Z >/dev/null; a="$(held $ALL)"
[[ -z "$a" ]] && pass "5 RED CONTROL a fixed UTC+1 window: no lane closed at 08:00 CEST (the summer case goes red)" || fail "5 RED CONTROL fixed not seen: '$a'"
# per class: perf 06-22, refactor 08-20
reset_l; tick 2026-12-01T05:30Z RHYTHM_CNF="$T/perfwide.yaml" >/dev/null; a="$(held $ALL)"
tick 2026-12-01T07:00Z RHYTHM_CNF="$T/perfwide.yaml" >/dev/null; b="$(held $ALL)"
tick 2026-12-01T19:00Z RHYTHM_CNF="$T/perfwide.yaml" >/dev/null; c="$(held $ALL)"
tick 2026-12-01T21:00Z RHYTHM_CNF="$T/perfwide.yaml" >/dev/null; d="$(held $ALL)"
[[ "$a" == "c-101" && "$b" == "c-100 c-101" && "$c" == "c-101" && -z "$d" ]] &&
  pass "4 per class (cnf perf 06-22): 06:30 the perf lane closed alone, 08:00 refactor too, 20:00 refactor restored, 22:00 perf restored" || fail "4 per class: '$a' '$b' '$c' '$d'"
reset_l; VARIANT=noperf tick 2026-12-01T07:00Z RHYTHM_CNF="$T/perfonly.yaml" >/dev/null; a="$(held $ALL)"
VARIANT=noperf; got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/perfonly.yaml")"; VARIANT=none
[[ -z "$a" && "$got" == "r1 p1 b1 f1" ]] && pass "5 RED CONTROL the perf heading not read: under a perf-only window the perf lane runs and its row is placed (the perf cases go red)" ||
  fail "5 RED CONTROL noperf not seen: held '$a', line '$got'"
got="$(line 2026-12-01T07:00Z RHYTHM_CNF="$T/perfonly.yaml")"
[[ "$got" == "r1 b1 f1" ]] && pass "2 a perf-only window holds the perf row alone" || fail "2 perf-only: '$got'"
# a failed restore: kept, tries counted, ONE blocker at the 3rd
reset_l; tick 2026-12-01T07:00Z >/dev/null; touch "$L/restore.fail"
for m in 00 01 02 03; do tick "2026-12-01T19:${m}Z" >/dev/null; done
[[ "$(held $ALL)" == "c-100 c-101" ]] && grep -qx 'tries=4' "$L/spool/c-100/lifetime/work-window-held" &&
  [[ "$(grep -c -- '--to orchestrator --kind blocker --task work-window-c-100' "$L/send.log")" == 1 ]] && grep -q "WORK WINDOW RESTORE FAILED: c-100@" "$L/send.log" &&
  pass "4 a restore that fails: the record stays (tries=4 after 4 ticks), ONE blocker per lane to the orchestrator at the 3rd" ||
  fail "4 failed restore: held '$(held $ALL)', $(cat "$L/spool/c-100/lifetime/work-window-held"), sends $(cat "$L/send.log" 2>/dev/null)"
rm -f "$L/restore.fail"; tick 2026-12-01T19:05Z >/dev/null
[[ -z "$(held $ALL)" ]] && pass "4 the restore works on a later tick: the records gone" || fail "4 later restore: '$(held $ALL)'"
# a refusal that never changes on this box (SPL-8025): the restart refuses
# with the real spawn-window line and rc 1, as a-687 got 395 times on
# 2026-12-14/15: dropped on the first try, ONE blocker naming the box
printf '#!/bin/bash\necho "$1" >>"%s/restore.log"\necho "2026-12-15T01:48:30Z 20261215T0148Z-rs-$1 RS-SPAWN FAIL spawn printed no pane: spawn-window: REFUSED $1 (agy) on box1: the lane would start here and this box has no agy CLI for the agent user (measured there: claude,grok); nothing was spawned"\nexit 1\n' "$L" >"$L/bin/restore-nocli"
chmod +x "$L/bin/restore-nocli"
reset_l; tick 2026-12-01T07:00Z >/dev/null
for m in 00 01 02 03 04 05; do tick "2026-12-01T19:${m}Z" WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-nocli" SPOOL_DESK_BOX=box1 >/dev/null; done
if [[ -z "$(held $ALL)" && "$(grep -c '^c-100$' "$L/restore.log")" == 1 ]] &&
   [[ "$(grep -c -- '--to orchestrator --kind blocker --task work-window-c-100' "$L/send.log")" == 1 ]] && grep -q "WORK WINDOW RESTORE NOT ON THIS BOX: c-100@box1" "$L/send.log" &&
   grep -q "c-100 NOT-HERE .*this box has no agy CLI" "$L/spool/dispatch/work-window/lanes.log"; then
  pass "4 a restart refused for a vendor CLI this box lacks (rc 1): tried once, the record dropped (NOT-HERE), ONE blocker naming the box, not retried on the next 5 ticks"
else fail "4 no CLI: held '$(held $ALL)', restores $(grep -c '^c-100$' "$L/restore.log" 2>/dev/null), sends $(cat "$L/send.log" 2>/dev/null)"; fi
# negative controls (R7 W1): a refusal line that is not this lane's own
# "spawn-window: REFUSED <id> (<kind>) ... no <same kind> CLI" is retried
printf '#!/bin/bash\necho "$1" >>"%s/restore.log"\nsed "s/ID/$1/" "%s/refusal.txt"\nexit 1\n' "$L" "$L" >"$L/bin/restore-line"
chmod +x "$L/bin/restore-line"
for v in "wrong id|RS-SPAWN FAIL: spawn-window: REFUSED a-999 (agy) on box1: this box has no agy CLI; nothing was spawned" \
         "two kinds|RS-SPAWN FAIL: spawn-window: REFUSED ID (claude) on box1: this box has no agy CLI; nothing was spawned" \
         "no prefix|some log line: REFUSED ID (agy) on box1: this box has no agy CLI"; do
  printf '%s\n' "${v#*|}" >"$L/refusal.txt"
  reset_l; tick 2026-12-01T07:00Z >/dev/null; tick 2026-12-01T19:00Z WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-line" SPOOL_DESK_BOX=box1 >/dev/null
  if grep -qx 'tries=1' "$L/spool/c-100/lifetime/work-window-held" 2>/dev/null && ! grep -q "NOT-HERE" "$L/spool/dispatch/work-window/lanes.log" && [[ ! -e "$L/send.log" ]]; then
    pass "4 RED CONTROL ${v%%|*}: '${v#*|}' is not this lane's no-CLI refusal: the record stays (tries=1), no NOT-HERE, no blocker"
  else fail "4 ${v%%|*}: held '$(held $ALL)', $(cat "$L/spool/c-100/lifetime/work-window-held" 2>/dev/null | tr '\n' ' '), sends $(cat "$L/send.log" 2>/dev/null)"; fi
done
rm -f "$L/refusal.txt"
# a held lane whose brief pins another box is never restarted here
pin() { lane c-104 "a lane for the other box" refactor; printf 'Box: box2 ONLY\n' >>"$L/spool/c-104/lifetime/brief.md"
  printf 'class=refactor\nlabel=%s\nheld_at=1\nopens_at=2\npane=%%104\npid=1104\ntries=0\n' "$LR" >"$L/spool/c-104/lifetime/work-window-held"; }
reset_l; pin; out="$(tick 2026-12-01T19:00Z SPOOL_DESK_BOX=box1)"; tick 2026-12-01T19:01Z SPOOL_DESK_BOX=box1 >/dev/null
a="$(held c-104)"; b="$(cat "$L/restore.log" 2>/dev/null)"; c="$(grep -c -- '--kind blocker --task work-window-c-104' "$L/send.log" 2>/dev/null)"
reset_l; pin; tick 2026-12-01T19:00Z SPOOL_DESK_BOX=box2 >/dev/null; d="$(held c-104)"; e="$(cat "$L/restore.log" 2>/dev/null)"
rm -rf "$L/spool/c-104"
if [[ -z "$a" && -z "$b" && "$c" == 1 && -z "$d" && "$e" == c-104 ]] && grep -q 'c-104 NOT-HERE its brief says "Box: box2 ONLY"' <<<"$out"; then
  pass "4 a held lane whose brief says Box: box2 ONLY: on box1 never restarted, the record dropped, ONE blocker; on box2 restored (control)"
else fail "4 pinned: box1 held '$a' restores '$b' blockers '$c' | box2 held '$d' restores '$e': $out"; fi
# N1: "Box: box2 ONLY" mid-line pins nothing; a box with no name (no
# SPOOL_DESK_BOX, no hostname) fails open: both restored as before
mkdir -p "$L/nohost"; printf '#!/bin/bash\nexit 1\n' >"$L/nohost/hostname"; chmod +x "$L/nohost/hostname"
reset_l; pin; sed -i 's/^Box: box2 ONLY$/See the note: Box: box2 ONLY/' "$L/spool/c-104/lifetime/brief.md"
tick 2026-12-01T19:00Z SPOOL_DESK_BOX=box1 >/dev/null; a="$(cat "$L/restore.log" 2>/dev/null)"
reset_l; pin; tick 2026-12-01T19:00Z PATH="$L/nohost:$PATH" >/dev/null; b="$(cat "$L/restore.log" 2>/dev/null)"
rm -rf "$L/spool/c-104"
[[ "$a" == c-104 && "$b" == c-104 ]] &&
  pass "4 a mid-line 'Box: box2 ONLY' pins nothing, and a box with no name fails open: restored in both" ||
  fail "4 pin fail-open: mid-line restores '$a', no box name restores '$b'"
# one lane under two names (SPL-7535): the real dir <id>@<box> and the
# symlink <id> -> <id>@<box>, as on one box; a role alias CLE-111 -> c-111, as
# on another. The restart stub refuses a lane restarted seconds ago (the start
# grace, rc 4), as do_spl_agent_restart did on 2026-12-07 19:00Z.
printf '#!/bin/bash\ni="${1%%%%@*}"; grep -qx "$i" "%s/restore.log" 2>/dev/null && { echo "$1" >>"%s/restore.log"; echo "REFUSED $1: start grace: session 15s old"; exit 4; }\necho "$i" >>"%s/restore.log"\n' "$L" "$L" "$L" >"$L/bin/restore-grace"
chmod +x "$L/bin/restore-grace"
dupl() {  # make c-110@box1 + c-110 -> c-110@box1 and c-111 + CLE-111 -> c-111, both held (refactor)
  local d
  rm -rf "$L/spool/c-110" "$L/spool/c-110@box1" "$L/spool/c-111" "$L/spool/CLE-111"
  mkdir -p "$L/spool/c-110@box1/lifetime" "$L/spool/c-111/lifetime"
  ln -s c-110@box1 "$L/spool/c-110"; ln -s c-111 "$L/spool/CLE-111"
  for d in c-110@box1 c-111; do printf 'class=refactor\nlabel=%s\ntries=0\n' "$LR" >"$L/spool/$d/lifetime/work-window-held"; done
}
dupdrop() { rm -rf "$L/spool/c-110" "$L/spool/c-110@box1" "$L/spool/c-111" "$L/spool/CLE-111"; }
for n in 1 2; do
  reset_l; dupl
  out="$(tick 2026-12-01T19:00Z WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-grace")"; a="$(sort "$L/restore.log" | paste -sd' ')"
  tick 2026-12-01T19:01Z WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-grace" >/dev/null; b="$(sort "$L/restore.log" | paste -sd' ')"
  left="$(ls "$L"/spool/c-11[01]*/lifetime/work-window-held 2>/dev/null)"
  if [[ "$a" == "c-110 c-111" && "$b" == "$a" && -z "$left" ]] && ! grep -qE ' (FAIL|WARN) ' "$L/spool/dispatch/work-window/lanes.log" &&
     [[ "$(grep -c ' RESTORED ' "$L/spool/dispatch/work-window/lanes.log")" == 2 ]] && grep -q 'held=0' <<<"$out"; then
    pass "4 run $n: a lane under two names (c-110 -> c-110@box1, CLE-111 -> c-111) is restored ONCE per edge under its id, no FAIL or WARN, no record left, none on the next tick"
  else fail "4 run $n two names: restores '$a' then '$b', left '$left': $(cat "$L/spool/dispatch/work-window/lanes.log")"; fi
done
reset_l; dupl; VARIANT=nodedupe tick 2026-12-01T19:00Z WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-grace" >/dev/null
[[ "$(grep -cE ' (FAIL|WARN) ' "$L/spool/dispatch/work-window/lanes.log")" -ge 1 ]] &&
  pass "5 RED CONTROL each name listed (the glob, no dedupe): the second name of each lane logs a WARN or FAIL (the two-names case goes red)" ||
  fail "5 RED CONTROL nodedupe not seen: $(cat "$L/spool/dispatch/work-window/lanes.log" 2>/dev/null)"
# a record with no class (left by the double count before the fix) restarts nothing: dropped, one WARN
reset_l; dupl; printf 'tries=1\n' >"$L/spool/c-110@box1/lifetime/work-window-held"; rm -f "$L/spool/c-111/lifetime/work-window-held"
out="$(tick 2026-12-01T19:00Z WORK_WINDOW_LANES_RESTORE_CMD="$L/bin/restore-grace")"
[[ ! -e "$L/restore.log" && ! -e "$L/spool/c-110@box1/lifetime/work-window-held" ]] && grep -q 'c-110 WARN .*no class' "$L/spool/dispatch/work-window/lanes.log" &&
  pass "4 a held record with no class: no restart (it would replace a live session), the record dropped, one WARN" ||
  fail "4 no-class record: restores '$(cat "$L/restore.log" 2>/dev/null)': $(cat "$L/spool/dispatch/work-window/lanes.log" 2>/dev/null)"
dupdrop
# an unreadable table: no close, the held lanes restored (fail-open)
reset_l; tick 2026-12-01T07:00Z >/dev/null; out="$(tick 2026-12-01T08:00Z RHYTHM_CNF="$T/bugon.yaml")"
[[ -z "$(held $ALL)" ]] && grep -q "could not be read: no lane is closed, the held ones are restored" <<<"$out" &&
  pass "4 a table that cannot be read: nothing closed, the held lanes restored (fail-open), one WARN" || fail "4 unread: '$(held $ALL)': $out"
# boot restore skips a held lane
reset_l; tick 2026-12-01T07:00Z >/dev/null
mkdir -p "$L/spool/agents" "$T/proc"
printf '{"id":"c-100","alive":true,"session_id":"s1","worktree":"%s","kind":"claude","user":"x"}\n' "$T" >"$L/spool/agents/c-100.json"
printf '{"id":"c-103","alive":true,"session_id":"s3","worktree":"%s","kind":"claude","user":"x"}\n' "$T" >"$L/spool/agents/c-103.json"
out="$(python3 "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/agent-identity.py" --dir "$L/spool/agents" --proc-root "$T/proc" restore-plan --ids "c-100 c-103" </dev/null 2>&1)"
grep -qP '^SKIP\tc-100\theld by its work window' <<<"$out" && ! grep -qP '^SKIP\tc-103\theld' <<<"$out" &&
  pass "4 a reboot restore skips the held lane (its open edge restores it), not an open one" || fail "4 boot restore: $out"
# a lane a priority 1 ask paused (spec 150 3.4.1, row B16b; R7 c-286 W1): its resume restores it, never a reboot
mkdir -p "$L/spool/c-103/lifetime"; echo '{"paused_at":"2026-12-01T06:50:00Z"}' >"$L/spool/c-103/lifetime/paused.json"
out="$(python3 "$PROJ_ROOT/src/bash/features/spawn-agents/scripts/agent-identity.py" --dir "$L/spool/agents" --proc-root "$T/proc" restore-plan --ids "c-100 c-103" </dev/null 2>&1)"
grep -qP '^SKIP\tc-103\tpaused for a priority 1 ask \('"$L/spool/c-103/lifetime/paused.json"'\)' <<<"$out" &&
  pass "4 a reboot restore skips a lane a priority 1 ask paused (lifetime/paused.json); CONTROL above: the same c-103 without it is not skipped" || fail "4 boot restore paused: $out"
rm -f "$L/spool/c-103/lifetime/paused.json"
reset_l

# the REAL restart (do_spl_agent_restart, its gate spl_ars_gate; spl_ars_run
# stubbed) of a held lane after a reboot: no window, no process carries it
R="$T/real"
rbox() {  # (re)make the rebooted box: c-100 held, an open registry row, nothing running
  rm -rf "$R"; mkdir -p "$R/bin" "$R/proc" "$R/sit" "$R/wt/c-100" "$R/spool/c-100/lifetime" "$R/spool/c-100/inbox"
  printf 'SPOOL_AGENT_USER=%s\nSPOOL_BOX_USER=%s\nSPOOL_BOX_TAG=box1\nSPOOL_DESK_BOX=box1\n' "$(id -un)" "$(id -un)" >"$R/spool/box.env"
  printf '#!/usr/bin/env bash\nexit 0\n' >"$R/bin/ps"; cp "$R/bin/ps" "$R/bin/tmux"
  printf '#!/usr/bin/env bash\necho "$*" >>"%s/send.log"\n' "$R" >"$R/bin/send"
  printf '#!/usr/bin/env bash\ncase "${1:-}" in --norm|--scrub) cat ;; esac\nexit 0\n' >"$R/sit/s3.sh"
  chmod +x "$R/bin/"* "$R/sit/"*
  printf 'cpu  1 2 3\nbtime %s\nprocesses 1\n' "$(date -d 2026-12-01T12:00Z +%s)" >"$R/proc/stat"
  printf 'c-100\tclaude\t%%9\t%s\t20261201T0600Z\n' "$R/wt/c-100" >"$R/spool/registry.tsv"
  printf '# Lane brief: refactor the queue view\nClass: refactor\n' >"$R/spool/c-100/lifetime/brief.md"
  printf 'class=refactor\nlabel=%s\nheld_at=1\nopens_at=2\npane=%%100\npid=1100\ntries=0\n' "$LR" >"$R/spool/c-100/lifetime/work-window-held"
}
rtick() {  # NOW [ENV...]: one tick, the restore through the real do_spl_agent_restart
  local now="$1"; shift
  env -i PATH="$PATH" HOME="$R" SPOOL_ROOT="$R/spool" SPOOL_TEST=1 PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" RHYTHM_NOW="$now" DRY_RUN=0 \
    SPOOL_BOX_ENV="$R/spool/box.env" LEASE_PROC_ROOT="$R/proc" WD_PS_CMD="$R/bin/ps" ROTATE_TMUX="$R/bin/tmux" WD_SITUATIONS="$R/sit" \
    LEASE_TRANSCRIPT_CMD=true WORK_WINDOW_LANES_SCAN_CMD=true WORK_WINDOW_LANES_STOP_CMD=true WORK_WINDOW_LANES_SEND="$R/bin/send" \
    RUNLOG="$R/run.log" VARIANT="${VARIANT:-none}" VARIANTS="$VARIANTS" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/run/spl-agent-restart.func.sh"
    spl_ars_run() { echo "RUN $1" >>"$RUNLOG"; }
    source "$1/src/bash/run/spl-work-window-lanes.func.sh"
    source "$1/src/bash/run/spl-work-windows.func.sh"
    eval "$VARIANTS"
    do_spl_work_window_lanes' _ "$PROJ_ROOT" 2>&1
}
RREC="$R/spool/c-100/lifetime/work-window-held"
rbox; out="$(rtick 2026-12-01T18:59Z)"; a="$([[ -f "$RREC" ]] && echo kept)"
out="$(rtick 2026-12-01T19:00Z)"
[[ "$a" == kept && ! -f "$RREC" && "$(cat "$R/run.log" 2>/dev/null)" == "RUN c-100" ]] && grep -q "c-100 RESTORED" <<<"$out" &&
  pass "4 a reboot inside the hold (no window, no process): at 19:59 still held, at 20:00 the real restart gate takes c-100 (WD_BOOT_ID) and restores it" ||
  fail "4 reboot restore: 19:59 '$a', record $([[ -f "$RREC" ]] && cat "$RREC"), runs '$(cat "$R/run.log" 2>/dev/null)': $out"
rbox; out="$(VARIANT=noboot rtick 2026-12-01T19:00Z)"
[[ ! -e "$R/run.log" ]] && grep -q "REFUSED c-100: registered on this box, but it has no window" <<<"$out" &&
  pass "5 RED CONTROL the restart without WD_BOOT_ID: the gate refuses c-100 as registered with no window, nothing restored (the reboot case goes red)" ||
  fail "5 RED CONTROL noboot not seen: runs '$(cat "$R/run.log" 2>/dev/null)': $out"
# retired during its hold: rc 3, the record goes, no blocker, no retry
rbox; : >"$R/spool/registry.tsv"; printf 'c-100\tclaude\t%%9\t%s\t20261201T0600Z\n' "$R/wt/c-100" >"$R/spool/registry.retired.tsv"
for m in 00 01 02 03; do rtick "2026-12-01T19:${m}Z" >"$R/out.$m"; done
[[ ! -f "$RREC" && ! -e "$R/run.log" && ! -e "$R/send.log" ]] && grep -q "c-100 GONE nothing to restore (rc 3): REFUSED c-100: retired" "$R/out.00" &&
  ! grep -q "c-100 " "$R/out.01" &&
  pass "4 a held lane retired during its hold: at 20:00 the real gate refuses it (rc 3), the record dropped (GONE), no blocker, nothing tried on the next 3 ticks" ||
  fail "4 retired: record $([[ -f "$RREC" ]] && cat "$RREC"), sends '$(cat "$R/send.log" 2>/dev/null)': $(cat "$R/out.00")"
rbox; : >"$R/spool/registry.tsv"; printf 'c-100\tclaude\t%%9\t%s\t20261201T0600Z\n' "$R/wt/c-100" >"$R/spool/registry.retired.tsv"
for m in 00 01 02; do VARIANT=norc3 rtick "2026-12-01T19:${m}Z" >/dev/null; done
grep -qx 'tries=3' "$RREC" 2>/dev/null && grep -q "WORK WINDOW RESTORE FAILED" "$R/send.log" 2>/dev/null &&
  pass "5 RED CONTROL rc 3 read as a failure: the retired lane's record stays (tries=3) and a false blocker goes (the retired case goes red)" ||
  fail "5 RED CONTROL norc3 not seen: record $(cat "$RREC" 2>/dev/null), sends '$(cat "$R/send.log" 2>/dev/null)'"
# an owner-paused topic (spec 179): the pause owns the lane
PT=5a1d0c3e-0000-4000-8000-000000000001
printf '#!/bin/bash\n[ "${1:0:8}" = "%s" ] && [ -e "%s/paused" ] && { echo "{\\"lanes\\": [], \\"topic_paused_at\\": \\"2026-12-01T06:30:00Z\\", \\"topic_paused_by\\": \\"HUM-10\\"}"; exit 0; }\necho "{\\"lanes\\": []}"\n' "${PT:0:8}" "$L" >"$L/bin/paused"
chmod +x "$L/bin/paused"
printf 'Topic: %s\n' "$PT" >>"$L/spool/c-100/lifetime/brief.md"
reset_l; touch "$L/paused"; out="$(tick 2026-12-01T07:00Z TOPIC_PAUSED_CMD="$L/bin/paused")"
[[ "$(held $ALL)" == "c-101" && "$(grep -c '^c-100 ' "$L/stop.log")" == 0 ]] && grep -q "c-100 SKIP topic ${PT:0:8} paused by HUM-10 since 2026-12-01T06:30:00Z: the pause (spec 179) owns it, not closed" <<<"$out" &&
  pass "4 Tue 08:00, c-100's topic paused by the owner: c-100 not closed (the pause owns it), c-101 closed" || fail "4 paused close: held '$(held $ALL)': $out"
reset_l; touch "$L/paused"; VARIANT=nopause tick 2026-12-01T07:00Z TOPIC_PAUSED_CMD="$L/bin/paused" >/dev/null
[[ "$(held $ALL)" == "c-100 c-101" ]] && pass "5 RED CONTROL the pause check dropped: the paused lane is closed (the paused case goes red)" || fail "5 RED CONTROL nopause not seen: '$(held $ALL)'"
reset_l; rm -f "$L/paused"; tick 2026-12-01T07:00Z TOPIC_PAUSED_CMD="$L/bin/paused" >/dev/null; a="$(held $ALL)"
touch "$L/paused"; out="$(tick 2026-12-01T19:00Z TOPIC_PAUSED_CMD="$L/bin/paused")"
[[ "$a" == "c-100 c-101" && -z "$(held $ALL)" && "$(cat "$L/restore.log")" == "c-101" ]] && grep -q "c-100 SKIP topic ${PT:0:8} paused .*not restored, its record dropped" <<<"$out" &&
  pass "4 a held lane whose topic is paused during the hold: at 20:00 not restored, its record dropped; c-101 restored" ||
  fail "4 paused restore: before '$a', held '$(held $ALL)', restores '$(cat "$L/restore.log" 2>/dev/null)': $out"
sed -i '/^Topic: /d' "$L/spool/c-100/lifetime/brief.md"; rm -f "$L/paused"
reset_l

# 6. a new session's seed -------------------------------------------------------------------
seed() {  # KIND(rotate|restart) NOW HEADING CLASS [VARIANT]
  local kind="$1" now="$2" head="$3" cls="$4" variant="${5:-none}"
  rm -rf "$T/sd"; mkdir -p "$T/sd/spool/c-950/lifetime" "$T/sd/home"
  printf '# Lane brief: %s\nClass: %s\nKind: simple_coding\n' "$head" "$cls" >"$T/sd/spool/c-950/lifetime/brief.md"
  echo handoff >"$T/sd/hand.md"
  env -i PATH="$PATH" HOME="$T/sd/home" SPOOL_ROOT="$T/sd/spool" SPOOL_TEST=1 PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" \
    RHYTHM_NOW="$now" RHYTHM_CNF="${SEED_CNF:-}" KIND="$kind" VARIANT="$variant" D="$T/sd" bash -c '
    do_log() { echo "LOG $*" >&2; }
    source "$1/src/bash/run/spl-rotate-lib.func.sh"
    source "$1/src/bash/run/spl-lane-rotate.func.sh"
    source "$1/src/bash/run/spl-agent-restart.func.sh"
    [[ "$VARIANT" == nohook ]] && spl_work_window_seed_line() { :; }
    ROTATE_BOX=box ROTATE_RID=20261201T1447Z-c-950 ROTATE_HANDOFF="$D/hand.md" ROTATE_ACK_TIMEOUT=900
    if [[ "$KIND" == rotate ]]; then spl_lane_rotate_seed c-950 "$D/seed.md"; cat "$D/seed.md"
    else ARS_CAUSE=planned ARS_EV=x ARS_N=2 REBIRTH_MAX=3 TASK_RESTART_MAX=3 \
      spl_ars_seed_text c-950 rid1 20261201T1447Z "$D/hand.md" "$SPOOL_ROOT/c-950/lifetime/brief.md" 0 1; fi' _ "$PROJ_ROOT" 2>"$T/sd/err"
}
noted() { grep -c '\*\*WORK WINDOW: HELD\.\*\*' <<<"$1"; }
s="$(seed rotate 2026-12-01T13:47Z "refactor x" refactor)"
a="$(grep -n "^## Work window: your class is held now" <<<"$s" | cut -d: -f1)"; b="$(grep -n "^4\. Then continue the task" <<<"$s" | cut -d: -f1)"
[[ "$(noted "$s")" == 1 && -n "$a" && -n "$b" ]] && ((a < b)) && grep -q "restores it from its handoff at Tue 2026-12-01 20:00 CET (19:00Z)" <<<"$s" &&
  pass "6 Tue 14:47 CET: the rotation seed of a refactor lane carries the held note once, before its step 4, naming the restore at 20:00" ||
  fail "6 rotation seed: $(noted "$s") note(s), at '$a' step 4 '$b': $s"
s="$(seed restart 2026-12-01T13:47Z "perf round 24 row 01" refactor)"
[[ "$(noted "$s")" == 1 ]] && grep -q "class (perf)" <<<"$s" && grep -q "## A. Your brief" <<<"$s" &&
  pass "6 Tue 14:47 CET: the watchdog restart seed of a perf-round lane carries the held note (class perf)" || fail "6 restart seed perf: $s"
a="$(noted "$(seed rotate 2026-12-01T19:00Z "x" refactor)")"; b="$(noted "$(seed restart 2026-12-05T11:00Z "x" refactor)")"
c="$(noted "$(seed rotate 2026-12-01T13:47Z "perf round bug" bug)")"; d="$(noted "$(seed restart 2026-12-01T13:47Z "x" feature)")"
[[ "$a$b$c$d" == 0000 ]] && pass "6 no held note at 20:00, on Sat, for a Class: bug lane with a perf heading or a feature lane" || fail "6 notes: $a $b $c $d"
s="$(seed rotate 2026-12-01T13:47Z "x" refactor nohook)"
[[ "$(noted "$s")" == 0 ]] && pass "6 RED CONTROL the seed hook dropped: no held note (the 6 rotation case goes red)" || fail "6 RED CONTROL nohook not seen"
cnf bad '      refactor: {start: 20, end: 8}'
for k in rotate restart; do
  s="$(SEED_CNF="$T/bad.yaml" seed "$k" 2026-12-01T13:47Z "x" refactor)"
  w="$(grep -c "WARN the work windows could not be read: c-950's new session starts with no hold note" "$T/sd/err")"
  [[ "$(noted "$s")" == 0 && "$w" == 1 ]] && pass "6 $k seed, a table that cannot be read: no note (fail-open) and ONE WARN" ||
    fail "6 $k seed unreadable: $(noted "$s") note(s), $w WARN(s): $(cat "$T/sd/err")"
done

# 7. blockers (SPL-7709) ---------------------------------------------------------------------
reset_l
lane c-110 "the lane cap (SPL-7641)" refactor; printf 'Blocker: SPL-7641 lane cap holds every lane\n\n## Do\n' >>"$L/spool/c-110/lifetime/brief.md"
lane c-111 "the lane cap (SPL-7641)" refactor
printf 'c-110 claude 1110 4000 %%110\nc-111 claude 1111 4000 %%111\n' >"$L/scan-b"
out="$(tick 2026-12-01T07:00Z WORK_WINDOW_LANES_SCAN_CMD="cat $L/scan-b")"
if [[ "$(held c-110 c-111)" == c-111 ]] && ! grep -q '^c-110 ' "$L/stop.log" &&
   grep -q "c-110 OPEN blocker: class refactor held by the $LR, not closed: its brief says Blocker: SPL-7641 lane cap holds every lane (SPL-7709)" "$L/spool/dispatch/work-window/lanes.log"; then
  pass "7 Tue 08:00: the refactor lane with Blocker: stays open (OPEN blocker logged), the same lane without it is closed (control)"
else fail "7 blocker lane: held '$(held c-110 c-111)', stops '$(cat "$L/stop.log" 2>/dev/null)': $out"; fi
printf 'Blocker: marked by the owner after the close\n' >>"$L/spool/c-111/lifetime/brief.md"
out="$(tick 2026-12-01T08:00Z WORK_WINDOW_LANES_SCAN_CMD="cat $L/scan-b")"
[[ -z "$(held c-110 c-111)" && "$(cat "$L/restore.log" 2>/dev/null)" == c-111 ]] &&
  pass "7 Tue 09:00: the held lane marked a blocker later is restored inside its window" || fail "7 restore marked: held '$(held c-110 c-111)', restores '$(cat "$L/restore.log" 2>/dev/null)': $out"
a="$(noted "$(seed rotate 2026-12-01T13:47Z "x" $'refactor\nBlocker: SPL-7641 lane cap')")"
b="$(noted "$(seed restart 2026-12-01T13:47Z "x" $'refactor\nBlocker: SPL-7641 lane cap')")"
[[ "$a$b" == 00 ]] && pass "7 Tue 14:47 CET: a blocker lane's rotation and restart seeds carry no held note" || fail "7 blocker seeds: $a $b note(s)"
printf '# Lane brief: lane cap\nClass: refactor\nBlocker: SPL-7641 lane cap holds every lane\n' >"$T/briefs/c002-blk-refactor.md"
printf '# Lane brief: lane cap\nClass: refactor\n' >"$T/briefs/c002-plain-refactor.md"
jq -n -c '[{ask_id: "f1", state: "queued", class: "feature", position: 1, queue_len: 3},
           {ask_id: "r1", state: "queued", class: "bug", placement: "claude:c002-bug-perf-round-counters", position: 2, queue_len: 3},
           {ask_id: "k1", state: "queued", class: "refactor", placement: "claude:c002-blk-refactor", position: 3, queue_len: 3}]' >"$T/rows-k.json"
# priority 4: since spec 150 B15b (Q6 = A) the bands pick only within priority 4 or 5
jq -c 'map(.priority = 4)' "$T/rows-k.json" >"$T/rows-k4.json" && mv "$T/rows-k4.json" "$T/rows-k.json"
jq '.[2].placement = "claude:c002-plain-refactor"' "$T/rows-k.json" >"$T/rows-p.json"
jq -n -c '[{ask_id: "r0", state: "queued", class: "refactor", placement: "claude:c002-plain-refactor", position: 1},
           {ask_id: "k1", state: "queued", class: "refactor", placement: "claude:c002-blk-refactor", position: 2},
           {ask_id: "b1", state: "queued", class: "bug", position: 3}]' >"$T/rows-h.json"
got="$(line 2026-12-01T07:00Z ROWS="$T/rows-h.json")"
[[ "$got" == "k1 b1" && -z "$(waitline k1)" && -n "$(waitline r0)" ]] && grep -q "OPEN blocker: ask k1 (refactor) is not held by the $LR" "$T/asks/log" &&
  pass "7 Tue 08:00: the placer keeps the queued Blocker: refactor row in line (OPEN blocker), the plain refactor row holds" || fail "7 hold: line '$got', log $(cat "$T/asks/log")"
band() { run "$1" 'r="$(spl_spawn_place_mark "$(cat "$ROWS")" 2>/dev/null)"; r="$(spl_spawn_place_work_window_hold "$r" 2>/dev/null)"
  spl_spawn_place_band "$(jq -c ".[0]" <<<"$r")" "$r" c-002@sat 2>"$SPOOL_ASKS_DIR/log" | jq -r .ask_id' "${@:2}"; }
rm -f "$T/asks/bypass.tsv"
a="$(band 2026-12-05T11:00Z ROWS="$T/rows-k.json")"; b="$(band 2026-12-01T07:00Z ROWS="$T/rows-k.json")"; c="$(band 2026-12-05T11:00Z ROWS="$T/rows-p.json")"
if [[ "$a $b $c" == "k1 k1 r1" ]] && [[ "$(awk -F'\t' '$2 == "k1" && $3 == "blocker"' "$T/asks/bypass.tsv" | wc -l)" == 1 ]]; then
  pass "7 the band pick takes the Blocker: refactor row (position 3) first on Sat and at Tue 08:00, one bypass log line (blocker); without the line the band takes the bug row (control)"
else fail "7 band: Sat '$a', Tue 08:00 '$b', control '$c', bypass $(cat "$T/asks/bypass.tsv" 2>/dev/null)"; fi

# 8. PRIO-01 first and the work windows (SPL-9271) ---------------------------------------------
# p1line: the ask ids left after the PRIO-01 hold, then the work window hold,
# as the tick runs them, then the band's pick, then the claim of b1 (ok | refused).
p1line() {  # NOW ROWS_JSON [ENV...]
  rm -f "$T/asks/.place.wait"; printf '%s' "$2" >"$T/rows-1.json"
  run "$1" 'for f in queue claim; do source "$PROJ_PATH/src/bash/run/spl-spawn-$f.func.sh"; done; eval "$VARIANTS"; all="$(cat "$ROWS")"; spl_ww_state
    r="$(spl_spawn_place_p1_hold "$all" "$all" 2>"$SPOOL_ASKS_DIR/log")"; r="$(spl_spawn_place_work_window_hold "$r" 2>>"$SPOOL_ASKS_DIR/log")"
    h="$(spl_spawn_place_band "$(jq -c ".[0]" <<<"$r")" "$r" c-002@sat 2>/dev/null | jq -r .ask_id)"
    SPL_WW_HELD=""; c=ok; spl_spawn_claim_p1 "$all" "$(jq -c ".[] | select(.ask_id == \"b1\")" <<<"$all")" >/dev/null 2>&1 || c=refused
    printf "%s|%s|%s\n" "$(jq -r "[.[].ask_id] | join(\" \")" <<<"$r")" "$h" "$c"' ROWS="$T/rows-1.json" "${@:3}" | tail -n 1
}
p1rows() {  # CLASS SLUG [FLAG FLAG_MSG]: a priority 1 row p1 and a priority 2 bug row b1 ahead of it in time
  jq -n -c --arg c "$1" --arg s "$2" --arg f "${3:-}" --arg m "${4:-}" '[
    {ask_id: "p1", state: "queued", priority: 1, class: $c, flag: $f, flag_msg: $m, placement: ("claude:" + $s), enqueued_at: "2026-12-01T06:00:00Z", position: 1, queue_len: 2, _l: true},
    {ask_id: "b1", state: "queued", priority: 2, class: "bug", placement: "claude:c002-bug-perf-round-counters", enqueued_at: "2026-12-01T05:00:00Z", position: 2, queue_len: 2, _l: true}]'
}
eq8() { [[ "$2" == "$3" ]] && pass "8 $1" || fail "8 $1: got '$2', want '$3', log $(cat "$T/asks/log")"; }
R1="$(p1rows refactor c002-plain-refactor)"
eq8 "Tue 08:00, first tick: a priority 1 refactor row held by its window holds no lower row; the claim agrees" "$(p1line 2026-12-01T07:00Z "$R1")" "b1|b1|ok"
[[ "$(waitline p1)" == "$LR: placed from Tue 2026-12-01 20:00 CET (19:00Z); priority 1: does not hold the queue (SPL-8402)" && -z "$(waitline b1)" ]] &&
  grep -q "INFO PRIO-01 first (SPL-8402): priority-1 row(s) that cannot start hold no row: p1 (claude:c002-plain-refactor): $LR: placed from Tue 2026-12-01 20:00 CET (19:00Z)" "$T/asks/log" &&
  pass "8 ... its WAIT line and the INFO line say it does not hold the queue" || fail "8 WAIT: p1 '$(waitline p1)' b1 '$(waitline b1)', log $(cat "$T/asks/log")"
eq8 "Tue 20:00: the window opens: the row holds the lower row again and is taken first" "$(p1line 2026-12-01T19:00Z "$R1")" "p1|p1|refused"
eq8 "CONTROL Tue 07:59 (outside the window): a priority 1 refactor row holds the lower row" "$(p1line 2026-12-01T06:59Z "$R1")" "p1|p1|refused"
eq8 "CONTROL Tue 08:00: a priority 1 bug row holds the lower row" "$(p1line 2026-12-01T07:00Z "$(p1rows bug c002-bug-perf-round-counters)")" "p1|p1|refused"
eq8 "CONTROL Tue 08:00: a priority 1 refactor row with a Blocker: line stays in line and holds the lower row" "$(p1line 2026-12-01T07:00Z "$(p1rows refactor c002-blk-refactor)")" "p1|p1|refused"
eq8 "Tue 08:00: a priority 1 refactor row whose brief is a perf round is held by the perf window" "$(p1line 2026-12-01T07:00Z "$(p1rows refactor c002-perf-round-24-p24-02)" RHYTHM_CNF="$T/perfonly.yaml")" "b1|b1|ok"
eq8 "Tue 08:00: a priority 1 R7 seat row (feature + bypass) of a refactor lane holds no lower row" "$(p1line 2026-12-01T07:00Z "$(p1rows feature c002-x-refactor-reviewer bypass "$GO")")" "b1|b1|ok"
VARIANT=nop1; got="$(p1line 2026-12-01T07:00Z "$R1")"; VARIANT=none
eq8 "RED CONTROL: the window not read in spl_spawn_q_p1_stuck: nothing is placed and the claim is refused" "$got" "|null|refused"

echo
((fails == 0)) && { echo "spl-work-windows: all passed"; exit 0; }
echo "spl-work-windows: $fails failure(s)"; exit 1
