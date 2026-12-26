#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-9481 -- a priority 1 lane's check goes to the front of the box's
#          gate-slot line, after the land turns
#          (lib/bash/funcs/gate-slot.func.sh, "Priority 1 next").
#   1. 1 slot held, waiters a, b (ordinary), P (a lane whose brief says
#      Priority: 1), L (a land turn) queue in that order: served L P a b
#   2. two priority 1 waiters keep arrival order: a, P1, P2 -> P1 P2 a
#   3. a forged mark queues as an ordinary waiter: variables naming the class,
#      the priority or a priority 1 lane's id, from an ordinary lane's tree;
#      on the box's real slot dir the record root and the age are no variable
#   4. the record: which first `Priority:` line reads as 1; no brief, no such
#      line, or a tree that is no lane's = ordinary
#   5. N=3, R=1, 2 ordinary holders, a landing released (a held push lock): a
#      priority 1 waiter leaves the reserved slot free, a land waiter after it
#      takes that slot at once
#   6. ageing: an ordinary ticket past the age cut goes ahead of a priority 1
#      ticket that joined after it, behind an older one, and behind land;
#      CONTROL: age 0 (off), the later priority 1 waiter goes first
#   7. a copy of the lib from before SPL-9481 reads the new ticket as an
#      ordinary one: arrival order, and its land turn still goes first
#   8. the age cut's source: SPL_GATE_SLOT_AGE_SEC, else cnf
#      env.prepush.gate_slot_age_sec, else 1800; a bad value WARNs
#   RED CONTROL: GATE_SLOT_LIB=<the lib before SPL-9481> -> 1, 2, 5's mark,
#   6 and 8 FAIL (the priority 1 waiter is served in arrival order).
#------------------------------------------------------------------------------
# test-timeout: 180
set -uo pipefail
unset SPL_GATE_SLOT_HELD SPL_GATE_SLOTS GITHUB_ACTIONS SPL_GATE_SLOT_CNF SPL_GATE_SLOT_WAIT_MAX \
  SPL_GATE_SLOT_PRIO SPL_PUSH_MASTER_TOKEN SPL_PUSH_MASTER_STATE SPL_GATE_SLOT_LAND_RESERVE \
  SPL_GATE_SLOT_AGE_SEC SPL_GATE_SLOT_REAL_DIR AGENT_ID SPOOL_AGENT_ID
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
source "$APP_ROOT/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
LIB="${GATE_SLOT_LIB:-$PROJ_ROOT/lib/bash/funcs/gate-slot.func.sh}"
fails=0
pids=()
tmp_dir
# every process this test starts is stopped by its recorded pid, never a pattern
trap 'kill "${pids[@]}" 2>/dev/null; rm -rf "$T"' EXIT
export SPL_GATE_SLOT_POLL=0.1 SPL_GATE_SLOTS=1 SPL_GATE_SLOT_LANE_ROOT="$T/fleet"
printf 'env:\n  prepush:\n    gate_slots: 1\n' >"$T/cnf.yaml"
export SPL_GATE_SLOT_CNF="$T/cnf.yaml"
mkdir -p "$T/push"; echo tok-1 >"$T/push/push.token"
LAND=(SPL_GATE_SLOT_PRIO=land SPL_PUSH_MASTER_TOKEN=tok-1 SPL_PUSH_MASTER_STATE="$T/push")

# lane <tree name> [brief line]...: a worktree with its own copy of the lib,
# and, with lines, the brief its spawn wrote
lane() {
  local id="$1" d="$T/wt/$1/csi-spl-iac/lib/bash/funcs"; shift
  mkdir -p "$d"; cp "$LIB" "$d/gate-slot.func.sh"
  (( $# )) || return 0
  mkdir -p "$T/fleet/$id/lifetime"; printf '%s\n' "$@" >"$T/fleet/$id/lifetime/brief.md"
}
lib_of() { echo "$T/wt/$1/csi-spl-iac/lib/bash/funcs/gate-slot.func.sh"; }
lane c-101 '# an ordinary lane' 'Priority: 3'
lane c-102 '# an urgent lane' 'Kind: tests' 'Priority: 1' 'Issue: SPL-1'

has() { [[ -e "$T/$1" ]]; }
logs() { grep -qF -- "$2" "$T/$1.log" 2>/dev/null; }
order() { paste -sd' ' "$T/order-$1" 2>/dev/null; }
count() { [[ "$(cat "$T/order-$1" 2>/dev/null | wc -l)" == "$2" ]]; }

# run <case> <name> <tree> [VAR=value]...: a gate from that lane's tree. On the
# slot it appends its name to order-<case>, then holds until <case>-<name>.go
# when that name starts with h, else releases at once
run() {
  local c="$1" name="$2" tree="$3"; shift 3
  env "$@" LIB="$(lib_of "$tree")" D="$T" N="$name" C="$c" bash -c '
    . "$LIB"
    [[ -n "${OLD_FN:-}" ]] && eval "$OLD_FN"
    gate_slot_acquire "fake $N"
    if [[ "$N" == h* ]]; then
      touch "$D/$C-$N.in"; while [[ ! -e "$D/$C-$N.go" ]]; do sleep 0.1; done
    else echo "$N" >>"$D/order-$C"; fi
    gate_slot_release' >"$T/$c-$name.log" 2>&1 &
  pids+=("$!")
}
holder() { run "$1" "$2" c-101; wait_event 20 has "$1-$2.in" || fail "$1: holder $2 never got a free slot"; }
waiter() { run "$@"; wait_event 20 logs "$1-$2" busy || fail "$1: waiter $2 never queued: $(cat "$T/$1-$2.log")"; }
# served <case> <want> <what>: let holder h go, then compare the order served
served() {
  local n; n="$(wc -w <<<"$2")"
  touch "$T/$1-h.go"
  wait_event 30 count "$1" "$n" || fail "$1: not every waiter got the slot: $(order "$1")"
  [[ "$(order "$1")" == "$2" ]] && pass "$1: $3 ($2)" || fail "$1: served '$(order "$1")', want '$2': $3"
}
slots() { export SPL_GATE_SLOT_DIR="$T/slots-$1"; }

# 1. land, then priority 1, then the rest in arrival order
slots 1; holder 1 h
waiter 1 a c-101; waiter 1 b c-101; waiter 1 P c-102; waiter 1 L c-101 "${LAND[@]}"
logs 1-P 'place 1 of 3 in line' && pass "1: the priority 1 waiter joined 3rd and its line says place 1 of 3" || fail "1: P's line: $(grep busy "$T/1-P.log")"
logs 1-P '[priority 1]' && pass "1: its wait line names the class" || fail "1: no [priority 1] in: $(grep busy "$T/1-P.log")"
served 1 'L P a b' "land first, then priority 1, then the others in arrival order"

# 2. first come, first served inside the class
slots 2; holder 2 h
waiter 2 a c-101; waiter 2 P1 c-102; waiter 2 P2 c-102
served 2 'P1 P2 a' "two priority 1 waiters keep arrival order"

# 3. a forged mark
slots 3; holder 3 h
waiter 3 a c-101
waiter 3 F c-101 SPL_GATE_SLOT_PRIO=p1 SPL_GATE_SLOT_P1=1 PRIORITY=1 p1=1 AGENT_ID=c-102 SPOOL_AGENT_ID=c-102
served 3 'a F' "variables naming the class or a priority 1 lane's id queue as an ordinary waiter"
# the box's real slot dir as gate_slot_acquire defaults it: only named, never opened
REAL="$(sed -n 's/.*{SPL_GATE_SLOT_REAL_DIR:-\([^}]*\)}.*/\1/p' "$LIB")"
[[ "$REAL" == /*gate-slots ]] || fail "3: the lib's real slot dir reads '$REAL'"
real_of() { SPL_GATE_SLOT_AGE_SEC=1 SPL_GATE_SLOT_REAL_DIR="$T/x" bash -c '. "$1"; "$2" "$3"' _ "$LIB" "$1" "$2" 2>/dev/null; }
[[ "$(real_of _gs_lane_root "$REAL")" == /var/spool-hub ]] && pass "3: on the box's real slot dir the record root is the live one, whatever the variable says" \
  || fail "3: the real slot dir reads its records from '$(real_of _gs_lane_root "$REAL")'"
[[ "$(real_of _gs_lane_root "$T/slots-3")" == "$T/fleet" ]] && pass "3: control: a test's own slot dir takes the variable" || fail "3: a fixture dir reads '$(real_of _gs_lane_root "$T/slots-3")'"
[[ "$(real_of _gs_age_sec "$REAL")" == 1800 ]] && pass "3: on the real slot dir a variable does not age a ticket early" || fail "3: the real slot dir's age is '$(real_of _gs_age_sec "$REAL")'"

# 4. the record. is_p1 <tree>: 1 or 0, with a control that the reader exists
is_p1() { bash -c '. "$1"; declare -F _gs_is_p1 >/dev/null || { echo none; exit; }; _gs_is_p1 "$2" && echo 1 || echo 0' _ "$(lib_of "$1")" "$T/slots-4"; }
i=200
while IFS='|' read -r want line; do
  i=$((i + 1)); lane "c-$i" '# x' "$line"
  [[ "$(is_p1 "c-$i")" == "$want" ]] && pass "4: '$line' reads $want" || fail "4: '$line' reads $(is_p1 "c-$i"), want $want"
done <<'ROWS'
1|Priority: 1
1|Priority:1
1|Priority: PRIO-01
1|Priority: PRIO-01 (owner order)
1|Priority: PRIO-01. Owner order
1|Priority: 1 (owner order)
0|Priority: 2
0|Priority: 10
0|Priority: 1..5
0|Priority: 11
0|Priority: PRIO-010
0|Priority: PRIO-02 (was 1)
0|Priority:
0|Priority: "1"
0|xPriority: 1
0|Type & Priority: Bug, prio 1
ROWS
lane c-301 'Priority: 2' 'a quoted brief:' 'Priority: 1'
[[ "$(is_p1 c-301)" == 0 ]] && pass "4: the first Priority: line decides" || fail "4: a later Priority: 1 line won"
lane c-302 '# x'; printf 'Priority: 1\r\n' >"$T/fleet/c-302/lifetime/brief.md"
[[ "$(is_p1 c-302)" == 1 ]] && pass "4: a CRLF line reads 1" || fail "4: a CRLF line reads $(is_p1 c-302)"
lane c-303 '# x'; printf 'Priority: 1' >"$T/fleet/c-303/lifetime/brief.md"
[[ "$(is_p1 c-303)" == 1 ]] && pass "4: a last line with no newline reads 1" || fail "4: no newline reads $(is_p1 c-303)"
lane c-304
[[ "$(is_p1 c-304)" == 0 ]] && pass "4: a lane with no brief is ordinary" || fail "4: no brief reads $(is_p1 c-304)"
lane my-tree 'Priority: 1'; lane c-1022 'Priority: 1'
[[ "$(is_p1 my-tree)$(is_p1 c-1022)" == 00 ]] && pass "4: a tree that is not named for a lane is ordinary" || fail "4: my-tree/c-1022 read $(is_p1 my-tree)$(is_p1 c-1022)"

# 5. the land reserve holds against priority 1, while a landing is released
# (a live push worker's lock, SPL-9526)
mkdir -p "$T/fleet/c-101/lifetime/push-master"
flock "$T/fleet/c-101/lifetime/push-master/lock" bash -c 'while [[ ! -e "$0" ]]; do sleep 0.1; done' "$T/5-push.go" &
pids+=("$!")
wait_event 20 bash -c '! flock -n "$0" true' "$T/fleet/c-101/lifetime/push-master/lock" || fail "5: the push lock was never held"
slots 5; export SPL_GATE_SLOTS=3 SPL_GATE_SLOT_LAND_RESERVE=1
holder 5 h; holder 5 h2
waiter 5 P c-102
logs 5-P '1 kept for land turns' && logs 5-P '[priority 1]' && pass "5: the priority 1 waiter leaves the reserved slot free" || fail "5: P's line: $(cat "$T/5-P.log")"
run 5 L c-101 "${LAND[@]}"
wait_event 20 count 5 1 || fail "5: the land waiter never got the reserved slot: $(cat "$T/5-L.log")"
logs 5-L busy && fail "5: the land waiter waited" || pass "5: a land waiter after it took the reserved slot at once"
served 5 'L P' "the priority 1 waiter got a slot once an ordinary holder ended"
touch "$T/5-h2.go" "$T/5-push.go"; export SPL_GATE_SLOTS=1; unset SPL_GATE_SLOT_LAND_RESERVE

# 6. ageing. P0 is older than a; a ages; P and L join after that
aged() { compgen -G "$SPL_GATE_SLOT_DIR/q-*2-p1" >/dev/null; }
slots 6; holder 6 h
waiter 6 P0 c-102
waiter 6 a c-101 SPL_GATE_SLOT_AGE_SEC=1
wait_event 20 aged && pass "6: the ordinary ticket is raised once past the age cut" || fail "6: a was never raised: $(ls "$SPL_GATE_SLOT_DIR")"
waiter 6 P c-102; waiter 6 L c-101 "${LAND[@]}"
served 6 'L P0 a P' "an aged ordinary ticket goes ahead of a later priority 1 one, never of an older one or a land turn"
slots 6c; holder 6c h
waiter 6c a c-101 SPL_GATE_SLOT_AGE_SEC=0
t0="$SECONDS"; past() { (( SECONDS - t0 >= 3 )); }
wait_event 20 past || true
waiter 6c P c-102
served 6c 'P a' "control: with ageing off the later priority 1 waiter goes first"

# 7. the line functions as they were before SPL-9481, verbatim: they know
# ordinary and land tickets only
OLD_FN="$(cat <<'OLD'
_gs_is_p1() { return 1; }
_gs_q_place() {
  local f ahead=0 total=0 mine=0 land="${3:-0}"
  for f in "$1"/q-[0-9]*; do
    [[ -e "$f" ]] || continue
    if [[ "$f" != "$2" ]] && ! _gs_holder_live "$(cat "$f" 2>/dev/null)"; then rm -f "$f"; continue; fi
    total=$((total + 1))
    if [[ "$f" == "$2" ]]; then mine=1; continue; fi
    if [[ "$f" == *-land ]]; then
      (( land && mine )) || ahead=$((ahead + 1))
    elif (( !land && !mine )); then
      ahead=$((ahead + 1))
    fi
  done
  echo "$ahead $total"
}
OLD
)"
slots 7; holder 7 h
waiter 7 P c-102
waiter 7 O c-101 OLD_FN="$OLD_FN"
waiter 7 OL c-101 OLD_FN="$OLD_FN" "${LAND[@]}"
compgen -G "$SPL_GATE_SLOT_DIR/q-*-p1" >/dev/null && pass "7: P's ticket carries the new name" || fail "7: no -p1 ticket: $(ls "$SPL_GATE_SLOT_DIR")"
logs 7-O 'place 2 of 2 in line' && pass "7: an old copy counts the new ticket as one ordinary ticket ahead" || fail "7: O's line: $(grep busy "$T/7-O.log")"
logs 7-OL 'place 1 of 3 in line' && pass "7: an old copy's land turn passes the new ticket" || fail "7: OL's line: $(grep busy "$T/7-OL.log")"
served 7 'OL P O' "old and new copies share one line, nobody is stuck"

# 8. the age cut's source
age_of() { env "$@" bash -c '. "$1"; _gs_age_sec "$2"' _ "$LIB" "$T/slots-8" 2>"$T/8.err"; }
printf 'env:\n  prepush:\n    gate_slot_age_sec: 600 # ten minutes\n' >"$T/age.yaml"
[[ "$(age_of)" == 1800 ]] && pass "8: a cnf without the key reads 1800 s" || fail "8: no key reads '$(age_of)'"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml")" == 600 ]] && pass "8: a cnf row of 600 reads 600" || fail "8: the cnf row reads '$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml")'"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_AGE_SEC=0)" == 0 ]] && pass "8: 0 (off) wins over the cnf" || fail "8: the env 0 did not win"
[[ "$(age_of SPL_GATE_SLOT_CNF="$T/age.yaml" SPL_GATE_SLOT_AGE_SEC=x)" == 600 ]] && grep -q WARN "$T/8.err" \
  && pass "8: a bad value is ignored with a WARN" || fail "8: a bad value: $(cat "$T/8.err")"

[[ "$fails" -eq 0 ]] || { echo "gate-slot-p1-prio: $fails failure(s)"; exit 1; }
echo "gate-slot-p1-prio: all passed"
