#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_dispatch_tick, the dispatchers' upkeep on every desk cron
#          tick (2026-10-01: two channels created after the morning's
#          subscribe reached nobody until it was re-run by hand). The hub DB is
#          fixture files the stub add runner appends to (as the hub would), the
#          check a stub printing its table, the note sender a stub.
#   1. no lease.conf: nothing runs, nothing is printed
#   2. a new channel: the next tick subscribes every OD seat to it
#   3. no change: the next tick calls no runner, prints nothing, writes nothing
#   4. a dead subscription: logged once per agent, never sent
#   5. a new check GAP on prd: logged and ONE note to the lease holder; the
#      same gap with another value is not new; still open after
#      DISPATCH_GAP_ESCALATE s: the orchestrator told once; a gone gap is
#      logged as cleared; on dev the same gap is logged and never sent
#   6. a failing subscribe fails the tick and prints its output
#   7. desk-reconcile-cron.sh logs only the tick's DISPATCH lines, a failing
#      tick makes the tick exit 1, DESK_DISPATCH=0 skips it
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
# Hermetic outside run-all-tests.sh too: SPOOL_TEST=1 keeps the live
# /var/spool-hub/box.env out (its SPOOL_DESK_BOX moved the desk off
# box-desk), no desk box comes from the caller's environment, and the
# fixture ids are c-0NN, so the legacy-id cutoff (specs/061) needs no
# SPOOL_NOW pin.
export SPOOL_TEST=1
unset SPOOL_DESK_BOX SPOOL_BOX_ENV DESK_BOX

P="$T/proc" S="$T/spool" SUBS="$T/subs"
mkdir -p "$P" "$S/dispatch" "$SUBS" "$T/state/desk/w1/box-desk"
touch "$T/state/desk/w1/box-desk/pinned"
mkdir -p "$P/101"; echo claude >"$P/101/comm"; printf 'HOME=/x\0SPOOL_AGENT_ID=c-008\0' >"$P/101/environ"
printf 'chan|lobby\nros|box-desk|c-001\nros|box-desk|c-002\nros|box-desk|c-003\nsub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\n' >"$SUBS/w1.txt"
printf '| what | value | verdict |\n|---|---|---|\n| c-002 process | pid 7, SPOOL_AGENT_ID=c-002 | ok |\n' >"$T/check"

tick() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/repo" SPL_STATE_DIR="$T/state" LEASE_PROC_ROOT="$P" \
    DISPATCH_SUBS_DIR="$SUBS" SPOOL_ROOT="$S" ENV=prd CALLS="$T/calls" CHECK="$T/check" \
    DISPATCH_TICK_SEND="$T/send.sh" SENT="$T/sent" SPOOL_BIN=/bin/true "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh; do source "$f"; done
    _spl_channel_agent_add_op_run() {
      echo "add $*" >>"$CALLS"
      [[ "${FAIL_ADD:-}" == "$2" ]] && return 1
      local a; for a in $4; do echo "sub|$2|$3|$a|invite" >>"$DISPATCH_SUBS_DIR/$1.txt"; done
    }
    _spl_channel_agent_remove_op_run() { echo "remove $*" >>"$CALLS"; }
    do_spl_dispatch_check() { cat "$CHECK"; grep -q "| GAP" "$CHECK" && return 1; return 0; }
    do_spl_dispatch_tick' >"$T/o" 2>&1
}
printf '#!/usr/bin/env bash\necho "send $*" >>"$SENT"\nwhile [ $# -gt 0 ]; do [ "$1" = --body-file ] && cat "$2" >>"$SENT"; shift; done\n' >"$T/send.sh"
chmod +x "$T/send.sh"

# --- 1. no opt-in ---------------------------------------------------------------------------
echo 'chan|newc' >>"$SUBS/w1.txt"
: >"$T/calls"
tick; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" && ! -s "$T/o" && ! -e "$S/dispatch/gaps.prd.state" ]] &&
  pass "1. without lease.conf the tick does nothing and prints nothing" || fail "1. rc=$rc $(cat "$T/calls" "$T/o")"

# --- 2. a new channel ------------------------------------------------------------------------
printf 'LEASE_MASTER=c-002\nLEASE_FAILOVER=c-003\nLEASE_ORCH=c-001\n' >"$S/dispatch/lease.conf"
tick; rc=$?
[[ $rc -eq 0 && "$(cat "$T/calls")" == 'add w1 newc box-desk c-001 c-002 c-003 1 1' ]] &&
  grep -qx 'DISPATCH subscribe add w1 #newc c-001 c-002 c-003 (box-desk)' "$T/o" &&
  pass "2. a new channel: the next tick subscribes every OD seat, the orchestrator too, and says so" || fail "2. rc=$rc calls=$(cat "$T/calls") $(cat "$T/o")"

# --- 3. no change ----------------------------------------------------------------------------
: >"$T/calls"; touch "$T/mark"; sleep 1
tick; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" && ! -s "$T/o" ]] && [[ -z "$(find "$S/dispatch" -newer "$T/mark")" ]] &&
  pass "3. no change: no runner, no line, no write" || fail "3. rc=$rc calls=$(cat "$T/calls") $(cat "$T/o") new=$(find "$S/dispatch" -newer "$T/mark")"

# --- 4. a dead subscription ------------------------------------------------------------------
printf 'sub|lobby|box-desk|c-009|invite\nsub|lobby|box-desk|c-010|invite\nsub|newc|box-desk|c-008|invite\n' >>"$SUBS/w1.txt"
tick; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'DISPATCH gap DEAD w1 #lobby c-009' "$T/o" && grep -qx 'DISPATCH gap DEAD w1 #lobby c-010' "$T/o" &&
  ! grep -q 'c-008' "$T/o" && [[ ! -s "$T/sent" ]] &&
  pass "4. a dead subscription: one line per agent, a live one not, nothing sent" || fail "4. rc=$rc $(cat "$T/o") sent=$(cat "$T/sent" 2>&1)"
tick
[[ ! -s "$T/o" ]] && pass "4. the same dead subscriptions are not logged again" || fail "4. again: $(cat "$T/o")"

# --- 5. a check GAP --------------------------------------------------------------------------
echo '| c-003 process | none with SPOOL_AGENT_ID=c-003 | GAP not running |' >>"$T/check"
echo '| c-002 unread | 25 | GAP over 20 |' >>"$T/check"
tick; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'DISPATCH gap GAP c-003 process: GAP not running (none with SPOOL_AGENT_ID=c-003)' "$T/o" &&
  grep -qx 'DISPATCH gap GAP c-002 unread: GAP over 20 (25)' "$T/o" && grep -qx 'DISPATCH told c-002' "$T/o" &&
  pass "5. a new check GAP is logged and the lease holder told" || fail "5. rc=$rc $(cat "$T/o")"
[[ "$(grep -c '^send ' "$T/sent")" == 1 ]] && grep -q -- '--from c-001 --to c-002 --kind note --task dispatch-gaps' "$T/sent" &&
  grep -qx -- '- c-003 process: GAP not running (none with SPOOL_AGENT_ID=c-003)' "$T/sent" && ! grep -q 'DEAD' "$T/sent" &&
  pass "5. ONE note, the new GAP rows only" || fail "5. sent: $(cat "$T/sent")"
sed -i 's/| 25 |/| 31 |/' "$T/check"
tick
[[ ! -s "$T/o" && "$(grep -c '^send ' "$T/sent")" == 1 ]] && pass "5. the same gap with another value is not new" || fail "5. value: $(cat "$T/o")"
echo "c-003 $(date +%s)" >"$S/dispatch/lease"
tick DISPATCH_NOW=$(( $(date +%s) + 3700 ))
grep -q '^DISPATCH still open after 3600s: GAP c-003 process' "$T/o" && grep -qx 'DISPATCH told c-001' "$T/o" &&
  [[ "$(grep -c -- '--to c-001 ' "$T/sent")" == 1 ]] && pass "5. still open after an hour: the orchestrator told" || fail "5. escalate: $(cat "$T/o")"
tick DISPATCH_NOW=$(( $(date +%s) + 7400 ))
[[ ! -s "$T/o" && "$(grep -c '^send ' "$T/sent")" == 2 ]] && pass "5. escalated once only" || fail "5. escalate twice: $(cat "$T/o")"
echo '| lease watch loop | not running | GAP LEASE_CMD=ensure do_spl_dispatch_lease |' >>"$T/check"
tick
grep -q -- '--to c-003 ' "$T/sent" && pass "5. a new gap goes to the CURRENT lease holder" || fail "5. holder: $(grep '^send' "$T/sent")"
n="$(grep -c '^send ' "$T/sent")"
echo '| c-002 desks | 1/2, missing: w2 | GAP seat it |' >>"$T/check"
tick ENV=dev
grep -q '^DISPATCH gap GAP c-002 desks: GAP seat it' "$T/o" && [[ "$(grep -c '^send ' "$T/sent")" == "$n" ]] &&
  pass "5. dev: logged, never sent" || fail "5. dev: $(cat "$T/o")"
sed -i '/c-002 desks/d' "$T/check"
sed -i '/c-003 process/d' "$T/check"
tick
grep -qx 'DISPATCH cleared GAP c-003 process: GAP not running' "$T/o" && [[ "$(grep -c '^send ' "$T/sent")" == "$n" ]] &&
  pass "5. a gone gap is logged as cleared, nothing sent" || fail "5. cleared: $(cat "$T/o")"

# --- 5b. an unseated OD seat (owner 2026-10-03: every OD in every channel) ---------------------
# w5b seats c-001 on box-desk, so the box runs it (SPL-8507's rule, SPL-8597)
mkdir -p "$T/state/desk/w5b/box-desk"; touch "$T/state/desk/w5b/box-desk/pinned"
printf 'chan|lobby\nros|box-desk|c-001\nsub|lobby|box-desk|c-001|invite\n' >"$SUBS/w5b.txt"
cp "$SUBS/w1.txt" "$T/w1.keep"; grep -v '^ros|box-desk|c-001$' "$T/w1.keep" >"$SUBS/w1.txt"
tick ENV=dev
grep -qx 'DISPATCH gap GAP w1 OD seats: unseated, seat them with do_spl_desk_up (c-001@box-desk)' "$T/o" &&
  pass "5b. an OD seat the workspace does not seat is a GAP item" || fail "5b. unseated: $(cat "$T/o")"
cp "$T/w1.keep" "$SUBS/w1.txt"; tick ENV=dev
grep -q '^DISPATCH cleared GAP w1 OD seats' "$T/o" && pass "5b. seated again: cleared" || fail "5b. cleared: $(cat "$T/o")"
# SPL-8597: an OD id the box seats in no workspace (it does not run it) is no GAP item
rm -rf "$T/state/desk/w5b" "$SUBS/w5b.txt"; tick ENV=dev
grep -v '^ros|box-desk|c-001$' "$T/w1.keep" >"$SUBS/w1.txt"; tick ENV=dev
! grep -q 'GAP w1 OD seats' "$T/o" && pass "5b. an OD id seated in no workspace (not run on this box): no GAP item" ||
  fail "5b. not run: $(cat "$T/o")"
cp "$T/w1.keep" "$SUBS/w1.txt"; tick ENV=dev

# --- 5c. SILENT while the fleet lease is held on another box (c-001, sat 2026-10-03) ----------
mkdir -p "$T/state/desk/w1/box-desk/spool/c-002/inbox"
cp "$SUBS/w1.txt" "$T/w1.keep"; echo 'hum|6|0' >>"$SUBS/w1.txt"
echo "c-002@box-desk $(date +%s)" >"$S/dispatch/lease"; tick ENV=dev
grep -q '^DISPATCH gap GAP w1 inbound: the workspace receives nothing' "$T/o" &&
  pass "5c. lease held on this box: a silent desk is a GAP (the control)" || fail "5c. control: $(cat "$T/o")"
echo "c-002@other-box $(date +%s)" >"$S/dispatch/lease"; tick ENV=dev
grep -q '^DISPATCH cleared GAP w1 inbound' "$T/o" && ! grep -q '^DISPATCH gap GAP w1 inbound' "$T/o" &&
  pass "5c. lease held on another box: the silent desk here is no GAP" || fail "5c. remote: $(cat "$T/o")"
cp "$T/w1.keep" "$SUBS/w1.txt"; echo "c-003 $(date +%s)" >"$S/dispatch/lease"; tick ENV=dev

# --- 5d. the silence window starts at the dispatch takeover (c-322, prd t1 2026-10-05) -------
# sat took dispatch at 08:16:12Z; its 08:16:49Z tick counted the previous holder's two hours
# of posts against sat's empty desk. fleet.dispatch.holder's mtime = takeover.
N0="$(date +%s)"
win() { env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" DISPATCH_NOW="$N0" "$@" bash -c 'do_log() { :; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-subscribe.func.sh"; spl_dispatch_silence_win' 2>&1; }
H="$S/dispatch/fleet.dispatch.holder"
rm -f "$H"
[[ "$(win)" == 120 ]] && pass "5d. no holder file: the whole window" || fail "5d. no file: $(win)"
echo c-002@box-desk >"$H"; touch -d "@$(( N0 - 600 ))" "$H"
[[ "$(win)" == 10 ]] && pass "5d. holder changed 10 min ago: a 10 min window" || fail "5d. 10 min: $(win)"
[[ "$(win DISPATCH_SILENCE_WINDOW=5)" == 5 ]] && pass "5d. a shorter configured window stays" || fail "5d. cfg 5: $(win DISPATCH_SILENCE_WINDOW=5)"
touch -d "@$(( N0 - 18000 ))" "$H"
[[ "$(win)" == 120 ]] && pass "5d. holder changed 5 h ago: the whole window" || fail "5d. 5 h: $(win)"
mkdir -p "$T/state/desk/w1/box-desk/spool/c-002/archive"
touch -d "@$(( N0 - 1800 ))" "$T/state/desk/w1/box-desk/spool/c-002/archive/old.json"
echo c-002@box-desk >"$H"; touch -d "@$(( N0 - 600 ))" "$H"
out="$(env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$S" DISPATCH_NOW="$N0" bash -c 'do_log() { :; }
  source "$PROJ_PATH/src/bash/run/spl-dispatch-subscribe.func.sh"
  spl_test_workspace() { return 1; }; spl_dispatch_seated() { return 0; }
  DISPATCH_MASTER=c-002 DISPATCH_FAILOVER=c-003 DISPATCH_STATE_DIR="$1" DISPATCH_DESK_BOX=box-desk
  spl_dispatch_inbound w1 "hum|3|0"' _ "$T/state" 2>&1)"
[[ "$out" == "SILENT w1 3 human posts in 10 min, 0 inbound files on the dispatchers' desk: the workspace receives nothing" ]] &&
  pass "5d. a desk file from before the takeover does not count, the line names the clipped window" || fail "5d. inbound: $out"
rm -f "$H" "$T/state/desk/w1/box-desk/spool/c-002/archive/old.json"

# --- 6. failing subscribe ------------------------------------------------------------------
echo 'chan|other' >>"$SUBS/w1.txt"
tick FAIL_ADD=other; rc=$?
[[ $rc -eq 1 ]] && grep -q '^DISPATCH subscribe FAILED (prd)' "$T/o" && grep -q '^DISPATCH   .*subscription change(s) failed' "$T/o" &&
  pass "6. a failing subscribe fails the tick and shows why" || fail "6. rc=$rc $(cat "$T/o")"

# --- 6b. a silent workspace (CLE-77876) -------------------------------------------------------
sed -i '/^chan|other$/d' "$SUBS/w1.txt"
mkdir -p "$T/state/desk/w1/box-desk/spool/c-002/inbox"
echo 'hum|4|4' >>"$SUBS/w1.txt"
n="$(grep -c '^send ' "$T/sent")"
tick; rc=$?
[[ $rc -eq 0 ]] && grep -qx "DISPATCH gap GAP w1 inbound: the workspace receives nothing (4 human posts in 120 min, 0 inbound files on the dispatchers' desk)" "$T/o" &&
  grep -qx 'DISPATCH gap GAP w1 unsigned posts: no agent got them: no box-wui pin, see do_spl_check_box_wui_pins (4 of 4 human posts in 120 min stored unsigned)' "$T/o" &&
  [[ "$(grep -c '^send ' "$T/sent")" == $((n + 1)) ]] && grep -q -- '- w1 inbound: the workspace receives nothing' "$T/sent" &&
  pass "6b. people post, the desk receives nothing: a GAP to the lease holder" || fail "6b. rc=$rc $(cat "$T/o")"
sed -i 's/^hum|4|4$/hum|9|9/' "$SUBS/w1.txt"
tick
[[ ! -s "$T/o" ]] && pass "6b. the same silence with other counts is not new" || fail "6b. again: $(cat "$T/o")"
touch "$T/state/desk/w1/box-desk/spool/c-002/inbox/new.json"
sed -i 's/^hum|9|9$/hum|9|0/' "$SUBS/w1.txt"
tick
grep -q '^DISPATCH cleared GAP w1 inbound' "$T/o" && grep -q '^DISPATCH cleared GAP w1 unsigned posts' "$T/o" &&
  pass "6b. a delivered file clears it" || fail "6b. cleared: $(cat "$T/o")"

# --- 7. the cron script -----------------------------------------------------------------------
ORC_NAME="$(basename "$PROJ_ROOT")" O="$T/co/$ORC_NAME"
mkdir -p "$O/src/bash/scripts"
cp "$PROJ_ROOT/src/bash/scripts/desk-reconcile-cron.sh" "$O/src/bash/scripts/"
printf '#!/bin/sh\necho "run $*" >>"%s/runs"\n[ "$2" = do_spl_dispatch_tick ] || exit 0\necho "INFO START noise"\necho "DISPATCH subscribe add w1 #x c-002 c-003"\nexit "${TICK_RC:-0}"\n' "$T" >"$O/run"
chmod +x "$O/run"
cron() {
  env DESK_CRON_TOOLS=true DESK_TRUNK_CHECK=0 DESK_LEASE=0 DESK_WELCOME=0 DESK_RESPONDER=0 DESK_ALL_TENANTS=0 "$@" \
    bash "$O/src/bash/scripts/desk-reconcile-cron.sh" >"$T/o" 2>&1
}
cron; rc=$?
[[ $rc -eq 0 ]] && grep -q 'INFO DISPATCH subscribe add w1 #x c-002 c-003$' "$T/o" && ! grep -q noise "$T/o" &&
  pass "7. the cron logs only the tick's DISPATCH lines" || fail "7. rc=$rc $(cat "$T/o")"
cron TICK_RC=1; rc=$?
[[ $rc -eq 1 ]] && grep -q 'WARN do_spl_dispatch_tick exit 1' "$T/o" && pass "7. a failing tick fails the cron tick" || fail "7. rc=$rc $(cat "$T/o")"
: >"$T/runs"
cron DESK_DISPATCH=0
! grep -q do_spl_dispatch_tick "$T/runs" && pass "7. DESK_DISPATCH=0 skips it" || fail "7. off: $(cat "$T/runs")"

echo "dispatch-tick: $fails failure(s)"
[[ $fails -eq 0 ]]
