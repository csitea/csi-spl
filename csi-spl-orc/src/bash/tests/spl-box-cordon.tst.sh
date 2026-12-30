#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_box_cordon (sat alone panel row 01, SPL-2629) writes,
#          shows and lifts <spool root>/dispatch/cordon/<box>:
#          1. show with no marker; on is a dry run unless DRY_RUN=0;
#          2. on writes until=<epoch> CORDON_MIN ahead, show says CORDONED;
#          3. spl_box_cordon_active lists only the live cordons (an expired
#             or malformed marker is none);
#          4. off lifts it (dry run first); off with nothing is no error;
#          5. bad input FATALs (CORDON_CMD, BOX, CORDON_MIN, DRY_RUN);
#          6. the placer's pinned-row check holds a row pinned to a box
#             whose BOX line says CORDONED (RED CONTROL: the same line
#             without CORDONED is not held).
#          7. CORDON_REASON (SPL-9542): written last, none without it, a
#             spawn-wait never replaces another live cordon.
#          The pick side (a cordoned box is never picked): spl-box-pick.tst.sh 17.
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
C="$T/spool/dispatch/cordon"

cordon() {
  env SPOOL_ROOT="$T/spool" SPOOL_AGENT_ID=c-000 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-box-cordon.func.sh"
    do_spl_box_cordon'
}
active() { SPOOL_ROOT="$T/spool" bash -c 'source "'"$PROJ_ROOT"'/src/bash/run/spl-box-cordon.func.sh"; spl_box_cordon_active'; }

# 1. nothing cordoned; on without DRY_RUN=0 writes nothing
out="$(cordon)"
[[ "$out" == "box-cordon: no cordon ($C)" ]] && pass "1. show, no marker -> no cordon" || fail "1. show: $out"
out="$(cordon BOX=box-a CORDON_CMD=on)"
[[ ! -e "$C/box-a" ]] && grep -q '^box-cordon: WOULD cordon box-a for 240 min, until ' <<<"$out" &&
  pass "1. on is a dry run by default (WOULD, no file)" || fail "1. dry on: $out"

# 2. on, for real
t0=$(date +%s)
out="$(cordon BOX=box-a CORDON_CMD=on CORDON_MIN=30 DRY_RUN=0)"
u="$(sed -n '1s/^until=\([0-9]*\) .*/\1/p' "$C/box-a" 2>/dev/null)"
[[ -n "$u" ]] && (( u >= t0 + 1800 && u <= $(date +%s) + 1800 )) && grep -q ' by=c-000 min=30$' "$C/box-a" &&
  pass "2. on writes until=<now + 30 min> by=c-000 min=30" || fail "2. on: $out / $(cat "$C/box-a" 2>&1)"
out="$(cordon)"
grep -q "^CORDONED box-a until 20[0-9-]*T[0-9:]*Z (until=$u " <<<"$out" && pass "2. show says CORDONED box-a until <UTC>" || fail "2. show: $out"

# 3. the reader: live only
printf 'until=%s\n' $(( $(date +%s) - 5 )) >"$C/box-b"
printf 'garbage\n' >"$C/box-c"
[[ "$(active)" == "{\"box-a\":$u}" ]] && pass "3. active cordons: box-a only (box-b expired, box-c malformed)" || fail "3. active: $(active)"
out="$(cordon BOX=box-b)"
grep -q '^expired box-b (until=.*): not a cordon$' <<<"$out" && [[ $(wc -l <<<"$out") == 1 ]] &&
  pass "3. show BOX=box-b -> expired, not a cordon" || fail "3. show expired: $out"

# 4. off
out="$(cordon BOX=box-a CORDON_CMD=off)"
[[ -e "$C/box-a" ]] && grep -q '^box-cordon: WOULD lift the cordon on box-a' <<<"$out" && pass "4. off is a dry run by default" || fail "4. dry off: $out"
cordon BOX=box-a CORDON_CMD=off DRY_RUN=0 >/dev/null
[[ ! -e "$C/box-a" && "$(active)" == "{}" ]] && pass "4. off DRY_RUN=0 removes the marker" || fail "4. off: $(ls "$C")"
out="$(cordon BOX=box-a CORDON_CMD=off DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$out" == *"not cordoned"* ]] && pass "4. off with nothing to lift -> rc 0" || fail "4. off twice: rc=$rc $out"

# 5. bad input
for bad in "CORDON_CMD=drain BOX=box-a" "CORDON_CMD=on" "CORDON_CMD=on BOX=Box_A" "CORDON_CMD=on BOX=box-a CORDON_MIN=0" \
           "CORDON_CMD=on BOX=box-a CORDON_MIN=10081" "CORDON_CMD=on BOX=box-a DRY_RUN=yes" "CORDON_CMD=on BOX=box-a CORDON_REASON=Spawn_Wait"; do
  # shellcheck disable=SC2086 # the case's VAR=value words, split on purpose
  out="$(cordon $bad)"; rc=$?
  [[ $rc != 0 && "$out" == FATAL* ]] && pass "5. $bad -> FATAL" || fail "5. $bad: rc=$rc $out"
done
[[ ! -e "$C/box-a" ]] && pass "5. no bad input wrote a marker" || fail "5. a marker was written"

# 6. the placer's pinned-row check (spl_spawn_place_pin_full)
pin() {
  printf '%s\n' "$1" >"$T/pick.out"
  SPOOL_ROOT="$T/spool" SPAWN_PLACE_RUN_DIR="${2:-}" LANE_BOX=box-m SPAWN_PLACE_PICK_CMD="cat $T/pick.out" bash -c '
    do_log() { echo "$*"; }
    source "'"$PROJ_ROOT"'/src/bash/run/spl-spawn-place.func.sh"
    '"${3:-spl_spawn_place_pin_full box-a}" 2>"$T/pin.err"
}
line='BOX box-a  load5 1  cpus 8  12%  under  band 50..75 (fleet)'
out="$(pin "$line  CORDONED (until 2026-10-20T04:00:00Z)")"; rc=$?
[[ $rc == 0 && "$out" == "box box-a is CORDONED (do_spl_box_cordon)" ]] &&
  pass "6. a row pinned to a CORDONED box is held: $out" || fail "6. pinned cordoned: rc=$rc $out"
out="$(pin "$line")"; rc=$?
[[ $rc == 1 && -z "$out" ]] && pass "6. RED CONTROL the same line without CORDONED is not held" || fail "6. control: rc=$rc $out"
# SPL-10063: box-a sent no load sample, so the pick has no BOX line for it
says="box box-a is CORDONED (do_spl_box_cordon)"; other="${line//box-a/box-b}"
mark() { printf 'until=%s at=x by=c-000 min=240%s\n' $(( $(date +%s) + $1 )) "${2:-}" >"$C/box-a"; }  # SECONDS [REASON]
held() { out="$(pin "$2" "${3:-}")"; rc=$?; [[ $rc == 0 && "$out" == "$says" ]] && pass "6. $1" || fail "6. $1: rc=$rc $out"; }
free() { out="$(pin "$2" "${3:-}")"; rc=$?; [[ $rc == 1 && -z "$out" ]] && pass "6. $1" || fail "6. $1: rc=$rc $out"; }
rm -f "$C/box-a"; free "CONTROL no line and no marker: not held, no text" "$other"
mark 600; held "a silent box with a live marker is held" "$other"
held "the same with an empty pick output" ""
mark 600 " reason=heat"; held "the same with a reason in the marker" "$other"
mark -5; free "an expired marker is none" "$other"
rm -f "$C/box-a"; mkdir -p "$T/rd/reads"
jq -n --argjson u $(( $(date +%s) + 600 )) '{lanes: [{agent_id: "BOX-0", agent_box: "box-c", state: "live", age_s: 9, scope: "x cordon=box-a:\($u)"}]}' >"$T/rd/reads/rows"
held "a cordon another box published, in the rows the pick already read" "$other" "$T/rd"
[[ ! -s "$T/pin.err" ]] && pass "6. with those rows no log line" || fail "6. log: $(cat "$T/pin.err")"
free "CONTROL without those rows it is not seen" "$other"
grep -q '^INFO box box-a has no BOX line and the hub rows were not read: only the cordons of this box are judged' "$T/pin.err" && pass "6. and one line says so" || fail "6. log: $(cat "$T/pin.err")"
# the last look: the cordon came after the pick, right before the launch
look='spl_spawn_q_op() { echo "op $1 $2"; }; spl_spawn_place_wait() { echo "wait $2"; }; spl_spawn_place_reading() { :; }; spl_spawn_place_home_over() { return 1; }
  spl_spawn_place_last_look c-001@box-m abcdefgh1 claude 0 200 box-a'
out="$(pin "$other" "" "$look")"; rc=$?
[[ $rc == 1 && -z "$out" ]] && pass "6. CONTROL the last look, no cordon: go" || fail "6. look control: rc=$rc $out"
mark 600; out="$(pin "$other" "" "$look")"; rc=$?
[[ $rc == 0 && "$out" == *"wait pinned to box-a: $says"* ]] && pass "6. the last look puts the row back in line with that reason" || fail "6. look: rc=$rc $out"
rm -f "$C/box-a"

# 7. SPL-9542: CORDON_REASON, the marker's last field; a cordon without it has none
cordon BOX=box-a CORDON_CMD=on CORDON_MIN=2 CORDON_REASON=spawn-wait DRY_RUN=0 >/dev/null
grep -q '^until=[0-9]* at=[^ ]* by=c-000 min=2 reason=spawn-wait$' "$C/box-a" && jq -e 'has("box-a")' >/dev/null <<<"$(active)" &&
  pass "7. on with CORDON_REASON writes reason=spawn-wait last, and it is a live cordon" || fail "7. reason: $(cat "$C/box-a")"
cordon BOX=box-a CORDON_CMD=on CORDON_MIN=240 DRY_RUN=0 >/dev/null
grep -q ' min=240$' "$C/box-a" && pass "7. a cordon without a reason replaces a spawn-wait and carries no reason field" || fail "7. none: $(cat "$C/box-a")"
out="$(cordon BOX=box-a CORDON_CMD=on CORDON_MIN=2 CORDON_REASON=spawn-wait DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$out" == *"kept, no spawn-wait"* ]] && grep -q ' min=240$' "$C/box-a" &&
  pass "7. a spawn-wait never replaces a live cordon without that reason" || fail "7. keep: rc=$rc $out / $(cat "$C/box-a")"
printf 'until=%s at=x by=c-000 min=240\n' $(( $(date +%s) - 5 )) >"$C/box-a"
cordon BOX=box-a CORDON_CMD=on CORDON_MIN=2 CORDON_REASON=spawn-wait DRY_RUN=0 >/dev/null
grep -q ' reason=spawn-wait$' "$C/box-a" && pass "7. it does replace an expired one" || fail "7. expired: $(cat "$C/box-a")"

echo "spl-box-cordon: $fails failure(s)"
[ "$fails" -eq 0 ]
