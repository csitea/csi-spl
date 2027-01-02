#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9542 (spec 157 section 4.14): a start that failed does not hold
#          the queue. Real do_spl_spawn_place, _tick, _take, _launch, _landed,
#          _gap_hold, the fill and the gap skip; the hub, the slow holds, the
#          box pick and the launcher are stubs.
#   1. a launch that certainly started nothing: the row goes to the other box
#      with room, at once or on the next run, the log names ask, box and exit
#   2. SPL-9730: a launch whose result is not known (killed, a broken send, a
#      window that opened) holds its own row (claimed) and its box until that
#      box answers; every other row goes on
#   3. which exit is which (spl_spawn_place_failed_kind)
#   4. edges: a silent box, three failures on three boxes, a failure here, only
#      the failed box has room, a claim still held, a fault of every box
#   5. the same with a box under its band (the fill) and with a start in flight
#   6. SPL-10341: this box is closed to new jobs. Draining (box.leave): the
#      launcher refuses every start, also one for another box, so nothing is
#      claimed or launched and no box is blamed; cordoned right before the
#      launch: no start here. Also with a hub that says nothing. A launch that
#      names no box on a cordoned one: test-spawn-placement.sh case 16
#   7. SPL-10288, the cost: the wait for a launcher naps 0.01 s first, rising to
#      0.2 s; counted in naps (processes), never in seconds
# RED control: copy this file into another tree's csi-spl-orc/src/bash/tests.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1: sent '$(sent)' $(tail -c 900 "$T/out" 2>/dev/null)"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
export SPOOL_TEST=1 SPAWN_PLACE_P1_OPEN='{"discussions":0,"issues":0,"topics":[],"keys":[]}'
A="$T/asks"
reset() { rm -rf "${A:?}" "$T/spool" "$T/how"; mkdir -p "$A" "$T/spool/dispatch/cordon" "$T/briefs" "$T/how"; : >"$T/sent"; : >"$T/told"; echo 100 >"$T/n"; }
row() {  # ID PRIO [PLACEMENT]
  local pl="${3:-claude:lane-$1}"; echo "# Lane brief: $1" >"$T/briefs/${pl#*:}.md"
  jq -n -c --arg i "$1" --argjson p "$2" --arg pl "$pl" '{ask_id: $i, state: "queued", class: "bug", priority: $p, placement: $pl, enqueued_at: $i}'
}
q() { printf '%s\n' "$@" | jq -s -c 'to_entries | map(.value + {position: (.key + 1), queue_len: length})' >"$T/q.json"; }
state() { jq -r --arg i "$1" '.[] | select(.ask_id == $i) | .state' "$T/q.json"; }
ago() { touch -d "@$(( $(date +%s) - $1 ))" "$2"; }
# every row of the ledger FILE failed SECONDS ago: by its column (the 3rd of 6), never by a guess of its digits (SPL-10244); no row, or another shape, is a FAIL of its own
age() {  # SECONDS FILE
  awk -F'\t' -v OFS='\t' -v t="$(( $(date +%s) - $1 ))" 'NF != 6 || $3 !~ /^[0-9]+$/ { bad = 1 } { $3 = t; print } END { exit (bad || !NR) }' "$2" >"$T/aged" && mv "$T/aged" "$2"
}
# the boxes in the pick's order, each in its band (75 %) or, UNDER, below it
boxes() { printf '%s\n' "$@" >"$T/boxes"; }
cat >"$T/pick" <<'E2'
[[ "${SPAWN_PLACE_PICK_FRESH:-}" != 1 || ! -e "$T/how/at-look" ]] || . "$T/how/at-look"
[[ -z "${SILENT:-}" ]] || { echo "WARN hub unreachable"; exit 1; }
p=""; while read -r b; do m=""; [[ " ${BOX_PICK_FULL:-} " != *" $b "* ]] || m="  WINDOWS at the ceiling 40 on this box: not picked"
  l=19; [[ " ${OVER:-} " != *" $b "* ]] || l=30; [[ " ${UNDER:-} " != *" $b "* ]] || l=2
  echo "BOX $b  load5 $l  cpus 25  $((l * 4))%  x  band 70..85 (box)$m  idle 60% mem 40 GB"; [[ -n "$m" || -n "$p" ]] || p="$b"; done <"$T/boxes"
echo "pick=${p:-hold reason=every box is at its mark}"
E2
# the launcher: $T/how/<ask>@<box>, else $T/how/@<box>, else a lane
cat >"$T/launch" <<'E2'
b="${SPAWN_BOX:-$(sed -n 1p "$T/boxes")}"; echo "$SPAWN_ASK_ID@$b" >>"$T/sent"
[[ ! -e "$SPOOL_ROOT/dispatch/box.leave" ]] || { echo "spawn-window: this machine is draining (x): spawn on another box" >&2; exit 6; }
[[ "$b" == box-a ]] || echo "spawn-window: placing auto on $b (SPAWN_BOX), not on box-a" >&2
for f in "$T/how/$SPAWN_ASK_ID@$b" "$T/how/@$b"; do [[ ! -e "$f" ]] || . "$f"; done
n="$(cat "$T/n")"; echo $((n + 1)) >"$T/n"; s=""; [[ "$b" == box-a ]] || s="@$b"; echo "c-$n$s %1"
E2
how() { printf '%s\n' "$2" >"$T/how/$1"; }  # <ask>@<box>|@<box> SHELL
far() { printf 'echo "spawn-remote: refused by %s: spawn-window rc=%s: spawn-window: REFUSED x" >&2; echo "spawn-window: the spawn on SPAWN_BOX=%s did not start (spawn-remote exit 4)" >&2; exit 8' "$1" "$2" "$1"; }  # BOX RC
run() {  # [env...]: one run of the placer; $T/sent = "<ask>@<box>" per launch since reset
  env SPOOL_ROOT="$T/spool" SPOOL_ASKS_DIR="$A" PROJ_PATH="$PROJ_ROOT" APP_PATH="$T" SPAWN_SHARE_DISPATCH=c-002@box-a RHYTHM_NOW=2026-01-15T12:00Z \
    SPAWN_PLACE_BRIEF_DIR="$T/briefs" T="$T" A="$A" ASKS_BOX=box-a LANE_BOX=box-a SPAWN_PLACE_BOXES="box-a box-b box-c" SPAWN_PLACE_FILL_IN_FLIGHT_PER_BOX="${FLY:-0}" \
    SPAWN_PLACE_WINDOWS_CMD="echo 12" SPAWN_PLACE_PICK_CMD="bash $T/pick" SPAWN_PLACE_LAUNCH_CMD="bash $T/launch" "$@" bash -c '
    do_log() { printf "%s\n" "$*"; }
    source "$1/src/bash/features/spawn-agents/lib/spool-env.inc.sh"
    source "$1/src/bash/features/spawn-agents/lib/spool-asks.inc.sh"
    source "$1/src/bash/run/spl-spawn-queue.func.sh"
    source "$1/src/bash/run/spl-spawn-share.func.sh"
    source "$1/src/bash/run/spl-box-cordon.func.sh"
    source "$1/src/bash/run/spl-spawn-place.func.sh"
    spl_asks_init() { LANE_MODE=hub; }; spl_asks_holder() { echo c-001@box-a; }; spl_box_cordon_publish() { :; }
    spl_spawn_q_send() { printf "%s|%s\n" "$3" "$5" >>"$T/told"; }
    spl_spawn_share() { return 1; }; spl_ww_state() { :; }; spl_spawn_group_feed() { :; }; spl_spawn_q_rows() { cat "$T/q.json"; }
    spl_lane_spool() {
      [[ "$1" != box-beat ]] || { jq -n -c --arg b "${BEAT:-}" "{rows: [{box: \$b, beat_at: (now + 60 | todate)}]}"; return; }
      echo "{\"rows\": [{\"box\": \"box-b\", \"at\": \"2026-01-01T00:00:00Z\", \"agents_live\": 5}, {\"box\": \"box-c\", \"at\": \"2026-01-01T00:00:00Z\", \"agents_live\": 5}]}"; }
    set_q() { jq -c --arg i "$1" "map($2)" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }
    spl_spawn_q_op() {  # the hub: ack, queue; STUCK = asks whose claim it does not give back
      [[ "$1" != ack ]] || set_q "$2" "if .ask_id == \$i then . + {state: \"acked\", acked_by: \"c-001@box-a\", quiet_s: 0} else . end"
      [[ "$1" != queue || " ${STUCK:-} " == *" $2 "* ]] || set_q "$2" "if .ask_id == \$i then .state = \"queued\" else . end"; }
    spl_asks_hub() { jq "{asks: .}" "$T/q.json"; }
    spl_spawn_placed_close() { jq -c --arg i "$1" "map(select(.ask_id != \$i))" "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; }
    spl_spawn_brief_fetch() { :; }; spl_spawn_brief_missing_warn() { :; }; spl_spawn_place_replied_close() { return 1; }; spl_spawn_place_replied() { :; }
    spl_spawn_place_acked_free() { return 1; }; spl_spawn_place_holds_send() { :; }; spl_spawn_place_stalled() { return 1; }; spl_spawn_place_supply() { :; }
    spl_spawn_place_seat_alarm() { :; }; spl_spawn_after_alarm() { :; }; spl_spawn_place_dark_alarm() { :; }; spl_spawn_place_seats() { echo "[]"; }
    for f in work_window_hold home_hold review_vendor agy_hold away_hold pin_hold agy_box_hold after_hold paused_hold; do eval "spl_spawn_place_$f() { printf %s \"\$1\"; }"; done
    spl_spawn_place_drop_archived() { return 1; }; spl_spawn_q_issue_reuse() { :; }; spl_spawn_place_epic_closed() { :; }; spl_spawn_place_origin_closed() { :; }
    spl_spawn_place_no_links() { :; }; spl_spawn_place_vendor() { echo "$1"; }; spl_spawn_place_category() { :; }; spl_spawn_place_ask_topic() { :; }
    spl_spawn_place_asker() { :; }; spl_spawn_place_review_next() { return 1; }; spl_review_notify_placed() { :; }; spl_spawn_after_launched() { :; }
    spl_box_hwload_note() { :; }; spl_spawn_place_band_sample() { :; }; spl_spawn_place_burn_hub() { :; }; spl_spawn_place_gap_sample() { return 1; }
    spl_spawn_place_seat_take() { return 1; }; spl_spawn_place_preempt_take() { return 1; }
    do_spl_spawn_place' _ "$PROJ_ROOT" >"$T/out" 2>&1
}
sent() { paste -sd, "$T/sent" 2>/dev/null; }
is() { if [[ "$(sent)" == "$2" ]]; then pass "$1"; else fail "$1 (want '$2')"; fi; }  # NAME WANT
said() { if grep -qE -- "$2" "$T/${3:-out}"; then pass "$1"; else fail "$1 (no '$2')"; fi; }  # NAME REGEX [FILE]
in_gap() { local s="$1"; shift; run "$@"; [[ "$(sent)" == "$s" ]]; }  # SENT [env...]: one more run starts nothing

# 1. nothing was started ------------------------------------------------------------
reset; boxes box-b box-a; q "$(row r1 1)"; how r1@box-b 'exit 8'; run; run
is "1 exit 8 on the first box, a second one has room: by the second run the row is on it" "r1@box-b,r1@box-a"
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-b "$(far box-b 12)"; run
is "1 the failed row goes to the other box before the row behind it" "r1@box-b,r1@box-a"
said "1 the log names the ask, the box and both exits" '^WARN ask r1: the launch of claude:lane-r1 failed \(exit 8\): back in line; on box-b \(exit 8, there exit 12\): nothing was started'
said "1 the holder is told once, with what happens next" '^blocker\|.*launch of ask r1 .*exit 8\) on box-b; it is back at position 1: nothing was started; it goes to another box with room' told
[[ -z "$(state r1)" && "$(grep -c . "$T/told")" == 1 && -z "$(cat "$A/.place.wait")" ]] && pass "1 its row is closed as placed, no wait line is left" || fail "1 close $(cat "$A/.place.wait")"
run SPAWN_PLACE_GAP_MIN=0
is "1 the row behind it may go to that box: only the failed row stays off it" "r1@box-b,r1@box-a,r2@box-b"
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)" "$(row r3 1)"; how @box-b "$(far box-b 14)"; run; run SPAWN_PLACE_GAP_MIN=0; run SPAWN_PLACE_GAP_MIN=0
is "1 no DNS there (exit 14): every row stays off that box, one try, not one per row" "r1@box-b,r1@box-a,r2@box-a,r3@box-a"

reset; boxes box-b box-a; q "$(row r1 1)"; how r1@box-b "$(far box-b 10)"; run
is "1 that box was cordoned in between (exit 10 there): the claim is given back at once, the row goes to the other box" "r1@box-b,r1@box-a"
reset; boxes box-b box-a; q "$(row r1 1)"; how r1@box-b "$(far box-b 14)"; run OVER=box-a; run OVER=box-a
[[ "$(sent)" == r1@box-b && "$(state r1)" == queued ]] && pass "1 the only other box is at 120 %, over its high mark: no fall-back there (SPL-9730), the row is back in line" || fail "1 over $(state r1)"
run; is "1 CONTROL the same box in its band: it goes there" "r1@box-b,r1@box-a"

# 2. the result is not known (SPL-9730) ------------------------------------------------
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-b 'kill -9 $PPID; exit 8'; run
said "2 a killed launcher: the row stays claimed, the log names box, exit and what follows" '^WARN ask r1: .*: it stays claimed; on box-b \(exit 1\): its result is not known: the row starts again only when no lane of it is seen for 10 min; the other rows go on, none to box-b until it answers'
said "2 the holder is told the same" '^blocker\|.*launch of ask r1 .*on box-b; its row stays claimed: its result is not known' told
run
is "2 the next run starts the next row on the other box, no gap; the unknown one is not started again" "r1@box-b,r2@box-a"
[[ "$(state r1)" == acked ]] && pass "2 its row is claimed, not back in line" || fail "2 state $(state r1)"
! grep -q 'the last placement started' "$T/out" && pass "2 no line speaks of a gap" || fail "2 gap line"
LOW=SPAWN_PLACE_FILL_LOAD_PER_START=0.1  # the coming start alone must not reach the high mark here
for c in "a timeout|exit 124" "a session stopped on a dialog|exit 11" "the same on the far box|$(far box-b 11)" "a far launcher that says nothing|$(far box-b 1)" "an exit 0 that names no lane|exit 0" \
  "a request that may have left|{ echo 'spawn-remote: the request did not leave (rc=11): x'; echo 'spawn-window: the spawn on SPAWN_BOX=box-b did not start (spawn-remote exit 3)'; } >&2; exit 8"; do
  reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-b "${c#*|}"; run BEAT=box-b "$LOW"; run BEAT=box-b "$LOW" SPAWN_PLACE_GAP_MIN=0
  [[ "$(sent)" == r1@box-b,r2@box-* && "$(state r1)" == acked ]] && pass "2 ${c%%|*}: it holds its own row only" || fail "2 ${c%%|*}"
done
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1 claude:hand-box-b-y)" "$(row r3 1)"; how r1@box-b 'exit 124'; run; run
is "2 its box has not answered: a row pinned to it waits, the row behind goes to the other box" "r1@box-b,r3@box-a"
said "2 and the pinned row's wait line says why" $'^r2\t.*it goes to box-b, which has not answered since a start there whose result is not known' asks/.place.wait
run BEAT=box-b "$LOW" SPAWN_PLACE_GAP_MIN=0
is "2 a beat after that start: the box takes rows again" "r1@box-b,r3@box-a,r2@box-b"
reset; boxes box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-a 'exit 11'; run "$LOW"; run "$LOW"
is "2 on this box: it answers by itself, the next row goes on the next run" "r1@box-a,r2@box-a"
reset; boxes box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-a 'exit 11'; run; run
is "2 CONTROL at 76 % with 2 cores coming one more would pass its high mark: the next row waits, on this box only" "r1@box-a"
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)" "$(row r3 1)" "$(row r4 1)" "$(row r5 1)" "$(row r6 1)"; how @box-a 'exit 11'; how @box-b 'exit 11'; for _ in 1 2 3 4 5 6; do run BEAT=box-b "$LOW"; done
is "2 five in a row with none that worked: then the gap holds, as for any fault of the whole fleet" "r1@box-b,r2@box-b,r3@box-b,r4@box-b,r5@box-b"

# 3. which exit is which ---------------------------------------------------------------
kinds() {  # ERR RC...
  T="$T" bash -c 'source "$1"; printf "%s\n" "$2" >"$T/err"; shift 2; for r; do k="$(spl_spawn_place_failed_kind "$r" "$T/err")"; printf "%s:%s " "$r" "${k%%$'"'\t'"'*}"; done' _ "$PROJ_ROOT/src/bash/run/spl-spawn-place-failed.func.sh" "$@" 2>&1
}
eq() { [[ "$2" == "$3" ]] && pass "$1" || { echo "FAIL: $1: want '$3' got '$2'"; fails=$((fails + 1)); }; }
rem() { printf '%s\nspawn-window: the spawn on SPAWN_BOX=box-b did not start (spawn-remote exit %s)\nspawn-window: ask r1 is back in line (the spawn did not start)' "$2" "$1"; }
eq "3 the launcher's own exits" "$(kinds "" 2 3 7 9 12 13 15 18 8 5 6 14 1 4 11 17 19 124 137 143)" \
  "2:row 3:row 7:row 9:row 12:row 13:row 15:row 18:row 8:row 5:box 6:box 14:box 1:unknown 4:unknown 11:unknown 17:unknown 19:unknown 124:unknown 137:unknown 143:unknown "
eq "3 the far box is not the orch holder's to command: it takes no row" "$(kinds "$(rem 4 'spawn-remote: refused by box-b: only the fleet orch lease holder (nobody) may spawn here')" 8)" "8:box "
eq "3 the request expired before the far box read it" "$(kinds "$(rem 4 'spawn-remote: refused by box-b: expired at 1 before this box could start it')" 8)" "8:box "
eq "3 the far box refused the arguments" "$(kinds "$(rem 4 'spawn-remote: refused by box-b: bad slug')" 8)" "8:row "
eq "3 a far exit 0 with no id read" "$(kinds "$(rem 4 'spawn-remote: refused by box-b: spawn-window rc=0: x')" 8)" "8:unknown "
eq "3 the send was refused, or made no request" "$(kinds "$(rem 3 'spawn-remote: the request did not leave (rc=13): x')" 8)$(kinds "$(rem 3 x)" 8)" "8:row 8:row "
eq "3 the send broke off, its cause on more lines than the log keeps" "$(kinds "$(rem 3 $'spawn-remote: the request did not leave (rc=11): a\nb\nc\nd')" 8)" "8:unknown "
eq "3 spawn-remote was killed" "$(kinds "$(rem 137 x)" 8)" "8:unknown "
W="$PROJ_ROOT/src/bash/features/spawn-agents/scripts"
grep -qF 'echo "spawn-window: the spawn on SPAWN_BOX=${TARGET} did not start (spawn-remote exit ${rc})"' "$W/spawn-window.sh" && grep -qF 'say "refused by $1: $w"' "$W/spawn-remote.sh" &&
  grep -qF '"reason: spawn-window rc=$rc: ' "$W/spawn-remote.sh" && grep -qF 'say "the request did not leave (rc=$rc): $out"' "$W/spawn-remote.sh" &&
  pass "3 these are the lines the launcher writes" || fail "3 the launcher's lines changed"

# 4. edges --------------------------------------------------------------------------------
reset; boxes box-b box-a; q "$(row r1 1 claude:hand-box-b-x)" "$(row r2 1 claude:hand-box-a-y)"; how r1@box-b 'echo "spawn-window: the spawn on SPAWN_BOX=box-b did not start (spawn-remote exit 5)" >&2; exit 8'; run; run SPAWN_PLACE_GAP_MIN=0
[[ "$(sent)" == "r1@box-b,r2@box-a" && ! -s "$A/.place.failed" ]] && pass "4 the box is offline (no reply): as before, the next row goes, the silent box is not tried again" || fail "4 offline"
reset; boxes box-b box-c box-a; q "$(row r1 1)" "$(row r2 2)"; for b in a b c; do how r1@box-$b 'exit 12'; done; run
is "4 three failures on three boxes: each box is tried once" "r1@box-b,r1@box-c,r1@box-a"
said "4 then it waits, and says why" $'^r1\t[0-9]+\tits start failed on box-b \\(exit 12\\), box-c \\(exit 12\\), box-a \\(exit 12\\) and no other box has room: tried there again 10 min after' ../"${T##*/}"/asks/.place.wait
jq -c 'map(if .ask_id == "r1" then .hold_reason = "its start failed on box-b" else . end)' "$T/q.json" >"$T/q2" && mv "$T/q2" "$T/q.json"; run  # as the hub has it by the next tick
is "4 a priority 1 row no box takes holds no lower row" "r1@box-b,r1@box-c,r1@box-a,r2@box-b"
age 601 "$A/.place.failed" || fail "4 the ledger could not be aged: $(cat -A "$A/.place.failed")"; rm -f "$T"/how/*; run SPAWN_PLACE_GAP_MIN=0
[[ "$(sent)" == *,r1@box-b ]] && pass "4 after 10 min it is tried again" || fail "4 again"
# SPL-10244: rows written on both sides of a multiple of 10,000 s, digits in the exit text
now="$(date +%s)"; led() { printf 'r1\tbox-%s\t%s\texit 8, there exit %s\trow\t1\n' b "$1" "$now" c "$2" 12; }
led "$now" "$((now - 10000))" >"$T/led"; age 601 "$T/led"; t="$(cut -f3 "$T/led" | sort -u)"
[[ "$t" =~ ^[0-9]+$ ]] && (( t >= now - 601 && t <= now - 541 )) && [[ "$(cat "$T/led")" == "$(led "$t" "$t")" ]] && pass "4 the ageing finds every row by its column" || fail "4 ageing $(cat -A "$T/led")"
: >"$T/led"; ! age 601 "$T/led" && pass "4 an ageing that finds no row says so" || fail "4 ageing of nothing"
reset; boxes box-a box-b; q "$(row r1 1)"; how r1@box-a 'exit 12'; run
is "4 a failure on this box: the other one is next" "r1@box-a,r1@box-b"
reset; boxes box-b box-a box-c; q "$(row r1 1)"; how r1@box-b 'echo "spawn-window: WARN the spawn on box-b did not start (spawn-remote exit 4: x): starting here instead" >&2; exit 5'; run
is "4 the launcher's own pick refused it, then this box did: the third one is next" "r1@box-b,r1@box-c"
reset; boxes box-b; q "$(row r1 1)" "$(row r2 1)"; how r1@box-b 'exit 12'; run
is "4 only the failed box has room: the next row starts there, the failed one waits" "r1@box-b,r2@box-b"
in_gap "r1@box-b,r2@box-b" SPAWN_PLACE_GAP_MIN=0 && pass "4 and is not sent there again at once" || fail "4 only box"
reset; boxes box-b box-a; q "$(row r1 1 claude:hand-box-b-x)" "$(row r2 1)"; how r1@box-b 'exit 12'; run
is "4 a pinned row goes nowhere else, the next row goes" "r1@box-b,r2@box-b"
said "4 its wait line says so" $'^r1\t.*its start failed on box-b \\(exit 12\\), the box it goes to' asks/.place.wait
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)"; how r1@box-b 'exit 12'; run STUCK=r1; run STUCK=r1 SPAWN_PLACE_GAP_MIN=0
[[ "$(sent)" == "r1@box-b,r2@box-b" && "$(state r1)" == acked ]] && pass "4 its claim is still held at the hub: it is not started a second time, the next row goes" || fail "4 claim"
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)" "$(row r3 1)" "$(row r4 1)"; how @box-b 'exit 12'; how @box-a 'exit 12'; run; run
is "4 every start fails everywhere: 5 tries, then the gap holds" "r1@box-b,r1@box-a,r2@box-b,r2@box-a,r3@box-b"
said "4 and the hold line names the last one" '^INFO hold: the last placement started under .*its launch failed: ask r3 on box-b \(exit 12\)'

# 5. the fill, and a start in flight ---------------------------------------------------------
reset; boxes box-b box-a; q "$(row r1 1)" "$(row r2 1)" "$(row r3 1)"; how r1@box-b 'exit 12'; run UNDER="box-a box-b"
is "5 both boxes under their band: the failed row goes to the other one in the same run" "r1@box-b,r1@box-a,r2@box-b,r3@box-b"
source "$TEST_DIR/wait-event.inc.sh"
reset; boxes box-b box-a; q "$(row r1 1)"; how r1@box-b "for i in {1..400}; do [[ ! -e \$T/go ]] || break; sleep 0.05; done; $(far box-b 12)"; rm -f "$T/go"
FLY=3 run UNDER="box-a box-b"; [[ "$(sent)" == r1@box-b && "$(state r1)" == acked ]] && pass "5 in flight: nothing is known yet, the row is not sent twice" || fail "5 flight"
: >"$T/go"; wait_event 10 test -s "$A/.place.flight/r1/rc"; FLY=3 run UNDER="box-a box-b"
is "5 the answer is a refusal: the run that lands it starts the row on the other box" "r1@box-b,r1@box-a"

# 6. this box is closed to new jobs (SPL-10341) ------------------------------------------------
LEAVE="$T/spool/dispatch/box.leave" CORDON="$T/spool/dispatch/cordon/box-a"
cordon() { echo "until=$(( $(date +%s) + 900 )) at=x by=t min=15" >"$CORDON"; }
shut() {  # NAME: nothing launched or claimed, r1 waits with the drain as its reason, no box is blamed
  [[ -z "$(sent)" && "$(state r1)" == queued && ! -s "$A/.place.failed" ]] && grep -q $'^r1\t.*no room: box-a is draining' "$A/.place.wait" && pass "$1" || fail "$1 ($(state r1); wait '$(cat "$A/.place.wait" 2>/dev/null)'; failed '$(cat "$A/.place.failed" 2>/dev/null)')"
}
for c in "no cordon|" "a cordon too|cordon"; do for s in "" 1; do for b in "box-a box-b" "box-b box-a"; do
  reset; boxes $b; q "$(row r1 2)"; echo x >"$LEAVE"; ${c#*|}; run SILENT=$s
  shut "6 draining, ${c%%|*}, the pick $([[ -n "$s" ]] && echo "says nothing" || echo "names ${b%% *}"): no start, the row stays in line"
done; done; done
reset; boxes box-b box-a; q "$(row r1 2)"; echo x >"$LEAVE"; run UNDER="box-a box-b"; shut "6 draining, both boxes under their band: the fill starts nothing either"
rm -f "$LEAVE"; run; is "6 CONTROL the drain ended: the row starts" "r1@box-b"
[[ ! -s "$A/.place.wait" ]] && pass "6 and its wait line is gone" || fail "6 wait $(cat "$A/.place.wait")"
reset; boxes box-a box-b; q "$(row r1 2 claude:hand-box-b-x)"; how at-look 'echo x >"$SPOOL_ROOT/dispatch/box.leave"'; run
shut "6 the drain begins while the launch is prepared (2027-01-01): the claim is given back, box-b is not blamed"
reset; boxes box-a box-b; q "$(row r1 2 claude:hand-box-a-y)"; cordon; run SILENT=1
[[ -z "$(sent)" && "$(state r1)" == queued ]] && pass "6 cordoned, pinned here, the hub silent: it waits, as before" || fail "6 pinned"
for w in "" 1; do
  reset; boxes box-a box-b; q "$(row r1 2 claude:hand-box-a-y)"; how at-look 'echo "until=$(( $(date +%s) + 900 )) at=x by=t min=15" >"$SPOOL_ROOT/dispatch/cordon/box-a"'; [[ -z "$w" ]] || how at-look 'echo "until=5 at=x by=t min=15" >"$SPOOL_ROOT/dispatch/cordon/box-a"'; run
  if [[ -z "$w" ]]; then
    [[ -z "$(sent)" && "$(state r1)" == queued ]] && grep -q 'box-a is CORDONED' "$A/.place.wait" && pass "6 cordoned after the last look read its load: no start here" || fail "6 cordon late $(cat "$A/.place.wait" 2>/dev/null)"
  else is "6 CONTROL a cordon that ended: it starts here as before" "r1@box-a"; fi
done
reset; boxes box-a; q "$(row r1 2)"; run SILENT=1; is "6 CONTROL this box open, the hub silent: the row starts here as before" "r1@box-a"

# 7. the wait for a launcher (SPL-10288) ------------------------------------------------------
naps() {  # ENDS_AFTER: the launcher ends during nap N; prints every nap taken
  T="$T" bash -c 'source "$1"; spool_asks_dir() { echo "$T"; }; n=0 e="$2"
    sleep() { n=$((n + 1)); printf "%s " "$1"; ((n < e)) || echo 0 >"$T/fl/rc"; }
    rm -rf "$T/fl"; mkdir -p "$T/fl"; echo $$ >"$T/fl/pid"; : >"$T/fl/err"; spl_spawn_place_flight_left "$T/fl" r1' _ "$PROJ_ROOT/src/bash/run/spl-spawn-place-flight.func.sh" "$1"
}
eq "7 a launcher that ends at once costs one short nap, not a whole 0.2 s" "$(naps 1)" "0.01 "
eq "7 CONTROL a slow one: the naps rise to 0.2 s and stay there" "$(naps 7)" "0.01 0.02 0.05 0.1 0.2 0.2 0.2 "

echo
(( fails == 0 )) && { echo "PASS: all"; exit 0; }
echo "FAIL: $fails"; exit 1
