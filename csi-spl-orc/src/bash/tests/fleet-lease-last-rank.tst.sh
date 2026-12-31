#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: SPL-7873, a last-rank fallback box (owner HUM-10, t1 1ae1ecaf, msg
#          1928a0bf: the third box runs the fleet lease loop ONLY as the final
#          fallback, after the two boxes ranked before it). Before SPL-7873 the
#          vendor tier outranked the box rank (SPL-2521), so an able claude
#          seat on the last box took a role from a grok holder on the first
#          box after LEASE_HOLDDOWN, and took a stale role first. Three stubbed
#          machines, sat, pc and deb (LEASE_PRIORITY=sat,pc,deb), deb listed
#          in LEASE_FALLBACK_BOXES:
#   1. sat's seats run grok and renew, pc has no able seat, deb's claude is
#      able: sat keeps both roles for 480 s (4 x LEASE_HOLDDOWN), deb logs
#      LAST-RANK once (RED before: deb took both after LEASE_HOLDDOWN)
#   2. CONTROL: the same without LEASE_FALLBACK_BOXES: deb's claude takes both
#      from sat's grok after LEASE_HOLDDOWN (the vendor tier, unchanged)
#   3. a box NOT listed keeps the vendor tier with deb listed: pc's claude
#      takes both from sat's grok after LEASE_HOLDDOWN
#   4. sat and pc both without an able seat: deb takes both, but only past
#      every vendor step of every other box (LEASE_STALE + (vendors + 1) x
#      LEASE_FALLBACK_WAIT = 480 s silent; RED before: at 181..240 s)
#   5. sat silent, pc's grok able, deb's claude able: pc takes both, deb
#      never does (RED before: deb's claude took both at 181 s)
#   6. sat comes back on grok while deb's claude holds: both roles return to
#      sat after LEASE_HOLDDOWN, not before (RED before: never, the claude
#      holder outranked the grok box)
#  SPL-9617, a role pinned to the last-rank box (do_spl_role_move):
#   7. sat healthy, orch pinned to deb: deb takes orch after LEASE_HOLDDOWN and
#      keeps it, dispatch stays on sat (RED before: LAST-RANK, deb took nothing)
#   8. the pin written to none: sat takes orch back after LEASE_HOLDDOWN
#   9. the pin older than LEASE_PIN_TTL: the same
#  10. the pinned deb goes silent: sat takes orch once stale, at 181..240 s
#  11. CONTROL: LEASE_PIN=0 with the pin row there = no pin, sat keeps both
#  12. deb pinned with only a worse vendor able: sat's claude keeps orch
#  13. pc listed too: it takes nothing from the pinned deb
#  n: 1 replay per case, 3 machines, 60 s ticks; the stub hub is the one of
#  fleet-lease.tst.sh. Fixtures only in a mktemp root.
#------------------------------------------------------------------------------
set -uo pipefail
export SPOOL_TEST=1  # SPL-10288: off, as in the suite: the real ./run jobs the lease starts beside its tick
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
SRC="${LEASE_SRC:-$PROJ_ROOT/src/bash/run/spl-dispatch-lease.func.sh}"
FX="$TEST_DIR/fixtures/fleet-lease"
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
command -v jq >/dev/null || { echo "FAIL: jq is required"; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
case "$(readlink -f "$T")" in /var/spool-hub|/var/spool-hub/*) echo "FAIL: refusing to run inside the live spool root ($T)"; exit 1 ;; esac
mkdir -p "$T/bin"

cat >"$T/bin/send" <<'STUB'
#!/bin/sh
to="" body=""
while [ $# -gt 0 ]; do case "$1" in --to) to="$2"; shift 2 ;; --body) body="$2"; shift 2 ;; *) shift ;; esac; done
echo "$to :: $body" >>"$SENT"
STUB
# the hub stub of fleet-lease.tst.sh: "holder gen at" per fleet+role, HUB_NOW its clock
cat >"$T/bin/hub" <<'STUB'
#!/bin/sh
shift
fleet="" role="" holder="" ifgen=""
while [ $# -gt 0 ]; do case "$1" in --fleet) fleet="$2";; --role) role="$2";; --holder) holder="$2";; --if-gen) ifgen="$2";; esac; shift 2; done
f="$HUB_DIR/$fleet.$role"; h="" g=0 at=0
[ -s "$f" ] && read -r h g at <"$f"
won=false
if [ -n "$holder" ] && [ "$ifgen" = "$g" ]; then g=$((g + 1)); h="$holder"; at="$HUB_NOW"; echo "$h $g $at" >"$f"; won=true; fi
age=-1; [ "$g" -gt 0 ] && age=$((HUB_NOW - at))
printf '{"fleet":"%s","role":"%s","holder":"%s","box":"b","gen":%s,"age_s":%s,"won":%s}\n' "$fleet" "$role" "$h" "$g" "$age" "$won"
STUB
printf '#!/bin/sh\nf="$PANE_DIR/$1"; [ -e "$f" ] || exit 1; exec cat "$f"\n' >"$T/bin/pane"
printf '#!/bin/sh\nf="$TR_DIR/$1"; [ -e "$f" ] || exit 1; exec cat "$f"\n' >"$T/bin/tr"
printf '#!/bin/sh\ncat >>"%s/owner-dm"\n' "$T" >"$T/bin/dm"
printf '#!/bin/sh\nexit 0\n' >"$T/bin/switch"
chmod +x "$T/bin/"*
printf 'env:\n  box:\n    health: {}\n' >"$T/cnf.yaml"

# agent <machine> <pid> <id> [comm]
agent() { mkdir -p "$T/$1/proc/$2" "$T/$1/pane" "$T/$1/tr"; echo "${4:-claude}" >"$T/$1/proc/$2/comm"; printf 'SPOOL_AGENT_ID=%s\0' "$3" >"$T/$1/proc/$2/environ"; }
# dead <machine> <first pid>: every seat alive, its claude login expired (not able)
dead() { local p; for p in "$2" $(( $2 + 1 )) $(( $2 + 2 )); do cp "$FX/login-expired-2026-10-05.pane" "$T/$1/pane/$p"; cp "$FX/login-expired.jsonl" "$T/$1/tr/$p"; done; }
# grok_seats <machine> <base pid>: the seats as the in-place switch leaves them (c-00N -> g-00N)
grok_seats() {
  local m="$1" n R="$T/$1/spool" d
  for n in 001 002 003; do rm -rf "${R:?}/c-$n" "${R:?}/g-$n"; mkdir -p "$R/g-$n"; ln -s "g-$n" "$R/c-$n"; done
  for d in "$T/$m/proc"/*; do rm -rf "$d"; done
  for n in 1 2 3; do agent "$m" $(( $2 + n )) "g-00$n" grok; done
}
reset() {
  rm -rf "${T:?}/sat" "${T:?}/pc" "${T:?}/deb" "${T:?}/hub" "${T:?}/owner-dm"; mkdir -p "$T/hub"
  agent sat 200 c-001; agent sat 201 c-002; agent sat 202 c-003
  agent pc 300 c-001; agent pc 301 c-002; agent pc 302 c-003
  agent deb 400 c-001; agent deb 401 c-002; agent deb 402 c-003
}

FB=deb
# tick <machine> <hub-now> [env...]: one fleet tick on that machine
tick() {
  local m="$1" now="$2"; shift 2
  env PROJ_PATH="$PROJ_ROOT" SRC="$SRC" SPOOL_ROOT="$T/$m/spool" LEASE_PROC_ROOT="$T/$m/proc" LEASE_SEND="$T/bin/send" \
    LEASE_PANE_CMD="$T/bin/pane" PANE_DIR="$T/$m/pane" LEASE_TRANSCRIPT_CMD="$T/bin/tr" TR_DIR="$T/$m/tr" \
    LEASE_OWNER_CMD="$T/bin/dm" SENT="$T/$m/sent" LEASE_HUB_CMD="$T/bin/hub" HUB_DIR="$T/hub" HUB_NOW="$now" LEASE_NOW="$now" \
    LEASE_FLEET=main LEASE_MACHINE="$m" LEASE_PRIORITY=sat,pc,deb LEASE_FALLBACK_BOXES="$FB" LEASE_LIMIT_TZ=Etc/GMT-3 \
    LEASE_HOLDDOWN=120 LEASE_ORCH_FALLBACK=none LEASE_DISPATCH_FALLBACK=none LEASE_HANDOFF=0 SPL_CNF="$T/cnf.yaml" \
    LEASE_ORCH=c-001 LEASE_MASTER=c-002 LEASE_FAILOVER=c-003 LEASE_SWITCH_RUN="$T/bin/switch" LEASE_SWITCH_SYNC=1 "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$SRC"
    spl_lease_init && spl_lease_ids master failover orch && spl_fleet_ids && spl_fleet_hub_init && spl_lease_fleet_tick' >>"$T/out" 2>&1
}
# all <hub-now> [env...]: sat, pc, deb tick in rank order
all() { local n="$1"; shift; tick sat "$n" "$@"; tick pc "$n" "$@"; tick deb "$n" "$@"; }
# run <from> <to> [env...]: a tick of every box every 60 s
run() { local n="$1" to="$2"; shift 2; while (( n <= to )); do all "$n" "$@"; n=$((n + 60)); done; }
hubh() { cut -d' ' -f1 "$T/hub/main.$1" 2>/dev/null; }
hub2() { echo "$(hubh orch) $(hubh dispatch)"; }
logc() { grep -c -- "$2" "$T/$1/spool/dispatch/lease.log" 2>/dev/null || true; }
# took <role> <box>: the holder's silence (s) when <box> took <role> over, from its lease.log
took() { grep -o "FLEET $1: $2 takes over from [^ ]* (silent [0-9]*s" "$T/$2/spool/dispatch/lease.log" 2>/dev/null | tail -1 | grep -o '[0-9]*s$' | tr -d s; }

# --- 1. a fresh grok holder on sat keeps both roles from deb's claude ---------------
reset; grok_seats sat 210; dead pc 300
run 10000 10480
[[ "$(hub2)" == "g-001@sat g-002@sat" && "$(logc deb 'takes over')" == 0 ]] &&
  pass "1. sat's grok renews, pc cannot act, deb's claude is able: sat keeps orch and dispatch for 480 s (4 x LEASE_HOLDDOWN)" ||
  fail "1. hub $(hub2): $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"
[[ "$(logc deb 'LAST-RANK orch: deb is a last-rank box (LEASE_FALLBACK_BOXES)')" == 1 && "$(logc deb 'LAST-RANK dispatch')" == 1 ]] &&
  pass "1. deb logs LAST-RANK once per role" || fail "1. log: $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"

# --- 2. CONTROL: no fallback box = the vendor tier as before ---------------------------
reset; grok_seats sat 210; dead pc 300
FB=""; run 20000 20060
[[ "$(hub2)" == "g-001@sat g-002@sat" ]] || fail "2. inside LEASE_HOLDDOWN: hub $(hub2)"
run 20120 20240; FB=deb
[[ "$(hub2)" == "c-001@deb c-002@deb" ]] &&
  pass "2. CONTROL (LEASE_FALLBACK_BOXES unset): deb's claude takes both from sat's grok after LEASE_HOLDDOWN" || fail "2. control: hub $(hub2)"

# --- 3. a box not listed keeps the vendor tier -----------------------------------------
reset; grok_seats sat 210
run 30000 30060
[[ "$(hub2)" == "g-001@sat g-002@sat" ]] || fail "3. inside LEASE_HOLDDOWN: hub $(hub2)"
run 30120 30240
[[ "$(hub2)" == "c-001@pc c-002@pc" && "$(logc pc 'LAST-RANK')" == 0 ]] &&
  pass "3. deb listed, pc not: pc's claude takes both from sat's grok after LEASE_HOLDDOWN (vendor tier unchanged)" || fail "3. hub $(hub2)"

# --- 4. sat and pc without an able seat: deb takes, last ------------------------------
reset
run 40000 40060
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] || fail "4. setup: hub $(hub2)"
dead sat 200; dead pc 300
run 40120 40600
[[ "$(hub2)" == "c-001@deb c-002@deb" ]] &&
  pass "4. sat and pc cannot act: deb (last rank) takes orch and dispatch" || fail "4. hub $(hub2): $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"
s="$(took orch deb)"
[[ -n "$s" ]] && (( s > 480 )) && [[ "$(logc deb 'LAST-RANK-WAIT orch')" == 1 ]] &&
  pass "4. ... only past every vendor step of every other box: sat silent ${s}s > LEASE_STALE + 5 x LEASE_FALLBACK_WAIT (480 s)" ||
  fail "4. took at silent ${s:-never}s: $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"

# --- 5. a higher box's worse vendor comes before deb's claude --------------------------
reset
run 50000 50060
dead sat 200; grok_seats pc 310
run 50120 50600
[[ "$(hub2)" == "g-001@pc g-002@pc" && "$(logc deb 'takes over')" == 0 ]] &&
  pass "5. sat silent, pc's grok able, deb's claude able: pc takes both, deb never does" || fail "5. hub $(hub2): $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"

# --- 6. sat comes back (on grok): the roles return after LEASE_HOLDDOWN -----------------
reset
run 60000 60060
dead sat 200; dead pc 300
run 60120 60600
[[ "$(hub2)" == "c-001@deb c-002@deb" ]] || fail "6. setup: hub $(hub2)"
grok_seats sat 210
run 60660 60720
[[ "$(hub2)" == "c-001@deb c-002@deb" && "$(logc sat 'HOLD orch: sat able')" == 1 ]] &&
  pass "6. sat back on grok: deb keeps both inside LEASE_HOLDDOWN" || fail "6. hold: hub $(hub2): $(cat "$T/sat/spool/dispatch/lease.log" 2>&1)"
run 60780 60900
[[ "$(hub2)" == "g-001@sat g-002@sat" ]] &&
  pass "6. after LEASE_HOLDDOWN both roles return to sat's grok (a last-rank holder yields to any higher box, whatever the vendor)" ||
  fail "6. return: hub $(hub2): $(cat "$T/sat/spool/dispatch/lease.log" 2>&1)"
run 60960 61200
[[ "$(hub2)" == "g-001@sat g-002@sat" ]] && pass "6. deb does not take them back" || fail "6. ping-pong: hub $(hub2)"

# --- 7. a role pinned to the last-rank box goes there and stays (SPL-9617) --------------
# pin <role> <box> <now>: the hub row do_spl_role_move writes
pin() { local g=0; [[ -s "$T/hub/main.pin-$1" ]] && g="$(cut -d' ' -f2 "$T/hub/main.pin-$1")"; echo "c-001@$2 $((g + 1)) $3" >"$T/hub/main.pin-$1"; }
P=(LEASE_PIN=1 LEASE_PIN_READ=0)
# pinned <from>: sat holds both, then orch is pinned to deb at <from> + 60
pinned() { reset; run "$1" $(( $1 + 60 )) "${P[@]}"; [[ "$(hub2)" == "c-001@sat c-002@sat" ]] || fail "setup $1: hub $(hub2)"; pin orch deb $(( $1 + 60 )); }
pinned 70000
run 70120 70600 "${P[@]}"
[[ "$(hub2)" == "c-001@deb c-002@sat" ]] &&
  pass "7. orch pinned to deb, sat healthy: deb takes orch and still holds it 480 s later, dispatch (not pinned) stays on sat" ||
  fail "7. hub $(hub2): $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"
[[ "$(logc deb 'FLEET orch: deb takes over')" == 1 && "$(logc sat 'FLEET orch: sat takes over')" == 0 && "$(logc deb 'LAST-RANK orch')" == 1 && "$(logc deb 'LAST-RANK dispatch')" == 1 ]] &&
  pass "7. ... (one LAST-RANK orch line, from before the pin) in one move, no ping-pong; deb stays last-rank for dispatch" || fail "7. log: $(cat "$T"/{sat,deb}/spool/dispatch/lease.log 2>&1)"
# the hold-down: a deb whose seat has just become able waits it out
reset; dead deb 400
run 71000 71060 "${P[@]}"; pin orch deb 71060; rm -f "$T"/deb/pane/* "$T"/deb/tr/*
run 71120 71180 "${P[@]}"
[[ "$(hubh orch)" == c-001@sat && "$(logc deb 'HOLD orch: deb able')" == 1 ]] && pass "7. ... not inside LEASE_HOLDDOWN" || fail "7. hold: hub $(hub2)"
run 71240 71240 "${P[@]}"
[[ "$(hubh orch)" == c-001@deb ]] && pass "7. ... right after it" || fail "7. after the hold: hub $(hub2)"

# --- 8. / 9. the pin gone or expired: last-rank again ------------------------------------
pinned 72000
run 72120 72180 "${P[@]}"
[[ "$(hubh orch)" == c-001@deb ]] || fail "8. setup: hub $(hub2)"
pin orch none 72180; run 72240 72420 "${P[@]}"
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] && pass "8. TO_BOX=none: sat takes orch back" || fail "8. hub $(hub2)"
run 72480 72660 "${P[@]}"
[[ "$(hub2)" == "c-001@sat c-002@sat" && "$(logc deb 'LAST-RANK orch')" == 2 ]] && pass "8. ... and deb is last-rank for orch again (its second LAST-RANK orch line)" || fail "8. again: hub $(hub2): $(cat "$T/deb/spool/dispatch/lease.log" 2>&1)"
pinned 73000
run 73120 73300 "${P[@]}" LEASE_PIN_TTL=300
[[ "$(hubh orch)" == c-001@deb ]] || fail "9. setup: hub $(hub2)"
run 73360 73600 "${P[@]}" LEASE_PIN_TTL=300
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] && pass "9. the pin past LEASE_PIN_TTL: sat takes orch back" || fail "9. hub $(hub2)"

# --- 10. the pinned box goes silent -------------------------------------------------------
pinned 74000
run 74120 74180 "${P[@]}"
[[ "$(hubh orch)" == c-001@deb ]] || fail "10. setup: hub $(hub2)"
for n in 74240 74300 74360 74420; do tick sat $n "${P[@]}"; tick pc $n "${P[@]}"; done
s="$(took orch sat)"
[[ "$(hubh orch)" == c-001@sat && -n "$s" ]] && (( s > 180 && s <= 240 )) &&
  pass "10. the pinned deb silent: sat takes orch at ${s} s, the usual LEASE_STALE" || fail "10. hub $(hub2), took at ${s:-never}"

# --- 11. CONTROL: the pin switched off ----------------------------------------------------
reset; run 75000 75060; pin orch deb 75060
run 75120 75360 LEASE_PIN=0
[[ "$(hub2)" == "c-001@sat c-002@sat" && "$(logc deb 'LAST-RANK orch')" == 1 ]] &&
  pass "11. CONTROL (LEASE_PIN=0, the pin row there): deb takes nothing" || fail "11. hub $(hub2)"

# --- 12. the pinned box has only a worse vendor -------------------------------------------
reset; grok_seats deb 410
run 76000 76060 "${P[@]}"; pin orch deb 76060
run 76120 76480 "${P[@]}"
[[ "$(hub2)" == "c-001@sat c-002@sat" ]] &&
  pass "12. deb pinned but on grok: sat's claude keeps orch (the vendor tier, as for any pinned box)" || fail "12. hub $(hub2)"

# --- 13. another last-rank box -------------------------------------------------------------
FB=pc,deb; pinned 77000; grok_seats deb 410
run 77120 77180 "${P[@]}"
echo "g-001@deb 9 77180" >"$T/hub/main.orch"
for n in 77240 77300 77360 77420; do tick deb $n "${P[@]}"; tick pc $n "${P[@]}"; done; FB=deb
[[ "$(hubh orch)" == g-001@deb && "$(logc pc 'FLEET orch: pc takes over')" == 0 ]] &&
  pass "13. pc listed too, on claude: it takes nothing from the pinned deb's grok" || fail "13. hub $(hub2): $(cat "$T/pc/spool/dispatch/lease.log" 2>&1)"

(( fails == 0 )) && { echo "PASS: all fleet-lease-last-rank.tst.sh assertions"; exit 0; }
echo "FAIL: $fails fleet-lease-last-rank.tst.sh assertion(s)"; exit 1
