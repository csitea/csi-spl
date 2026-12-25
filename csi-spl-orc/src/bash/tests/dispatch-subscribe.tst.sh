#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_dispatch_subscribe (owner 2026-10-03: "Of course every OD
#          should be a member of every channel"; the hub delivers to a
#          channel's subscribed agents). The hub DB is fixture files
#          (DISPATCH_SUBS_DIR), live agents a fake /proc, and the add / remove
#          runners stubs that record calls.
#   1. the plan: add the missing OD seats (orchestrator, master, failover) per
#      channel (defaults included), remove none, leave right channels
#   2. dead subscriptions are REPORTED (no live process), never removed; any
#      agent kind counts as live; another box is not judged
#   3. DRY_RUN (default) calls no runner; DRY_RUN=0 calls exactly the planned
#      ones, the add with ALLOW_DEFAULT_CHANNEL=1
#   4. a failing runner fails the action; a missing workspace file fails it
#   5. a complete workspace plans nothing
#   8. fleet mode: every box of the lease rankings gets its rostered OD seats;
#      an unrostered one is UNSEATED (report only), never added; a box with no
#      OD seat in the workspace at all is ABSENT (report only)
#  12. SPL-8597: an OD id a fleet box seats in no workspace read is NOT-RUN
#      (report only), never UNSEATED, so the tick raises no GAP for it; one the
#      box seats in another workspace is still UNSEATED, also when the
#      workspace that seats it is read after the one that misses it
#  13. SPL-8597 W1: when a workspace fails to read, no NOT-RUN is judged: an
#      id the unread workspace may seat stays UNSEATED and the run fails rc 1
#   9. SPL-2423: a humans-only channel (hon|, its people removed every agent)
#      gets no OD seat add, is reported HUMANS-ONLY, and is no GAP for the check
#  10. SPL-2650: another box's role seat under another vendor letter is not
#      UNSEATED (the check's spl_dispatch_seat_on); a really missing one is
#  11. spec 158 R2 (row S4 = T10): a workspace the fleet seat (S2) just pinned
#      on this box is picked up by the tick with no DISPATCH_TENANTS given, and
#      its role seats are put in every one of its channels; a channel created
#      after that gets them on the next tick. Control: the same tick with the
#      new workspace skipped leaves it unsubscribed, and the check says so
#  14. SPL-8731: a role seat's other vendor letter (a-001 for c-001,
#      spl_role_seat_ids) is that seat: not DEAD while the seat is live;
#      DEAD when the seat is not live, and a lane id with no process still is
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
# /var/spool-hub/box.env out (its SPOOL_DESK_BOX=sat made every workspace
# ABSENT on that box), and no desk box comes from the caller's environment.
export SPOOL_TEST=1
unset SPOOL_DESK_BOX SPOOL_BOX_ENV DESK_BOX

P="$T/proc" SUBS="$T/subs"
mkdir -p "$P" "$SUBS" "$T/state/desk/w1/box-desk" "$T/state/desk/w2/box-desk"
touch "$T/state/desk/w1/box-desk/pinned" "$T/state/desk/w2/box-desk/pinned"
proc() { mkdir -p "$P/$1"; echo "$3" >"$P/$1/comm"; printf 'HOME=/x\0SPOOL_AGENT_ID=%s\0' "$2" >"$P/$1/environ"; }
proc 101 CLE-8 claude; proc 102 AGY-5 agy

cat >"$SUBS/w1.txt" <<'EOF'
chan|alerts
chan|lobby
chan|devel
chan|ops
chan|right
ros|box-desk|c-001
ros|box-desk|c-002
ros|box-desk|c-003
ros|box-other|c-001
sub|lobby|box-desk|c-002|invite
sub|devel|box-desk|c-001|invite
sub|devel|box-other|c-001|invite
sub|devel|box-desk|CLE-8|invite
sub|devel|box-desk|CLE-9|invite
sub|devel|box-desk|AGY-5|invite
sub|devel|box-other|CLE-7|invite
sub|ops|box-desk|c-002|invite
sub|ops|box-desk|c-003|invite
sub|ops|box-desk|c-001|invite
sub|right|box-desk|c-001|invite
sub|right|box-desk|c-002|invite
sub|right|box-desk|c-003|invite
EOF
ODS='ros|box-desk|c-001\nros|box-desk|c-002\nros|box-desk|c-003\n'
printf "chan|lobby\n${ODS}sub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\n" >"$SUBS/w2.txt"

run() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/repo" SPL_STATE_DIR="$T/state" LEASE_PROC_ROOT="$P" \
    DISPATCH_SUBS_DIR="$SUBS" SPOOL_ROOT="$T/spool" ENV=prd CALLS="$T/calls" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    for f in "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh; do source "$f"; done
    _spl_channel_agent_add_op_run() { echo "add $*" >>"$CALLS"; [[ "${FAIL_ADD:-}" != "$2" ]]; }
    _spl_channel_agent_remove_op_run() { echo "remove $*" >>"$CALLS"; }
    do_spl_dispatch_subscribe' >"$T/o" 2>&1
}

# --- 1. the plan ---------------------------------------------------------------------------
: >"$T/calls"
run DISPATCH_TENANTS=w1; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && pass "3. DRY_RUN (default) calls no runner" || fail "3. dry: rc=$rc $(cat "$T/calls" "$T/o")"
grep -qx 'PLAN add w1 #alerts c-001 c-002 c-003 (box-desk)' "$T/o" && grep -qx 'PLAN add w1 #lobby c-001 c-003 (box-desk)' "$T/o" &&
  grep -qx 'PLAN add w1 #devel c-002 c-003 (box-desk)' "$T/o" &&
  pass "1. the missing OD seats are planned per channel, the orchestrator too, default channels included" || fail "1. adds: $(cat "$T/o")"
! grep -q '^PLAN remove' "$T/o" && ! grep -q 'PLAN add w1 #ops' "$T/o" && ! grep -q 'box-other' <(grep '^PLAN' "$T/o") &&
  pass "1. the orchestrator is never removed; a box outside the fleet is not touched" || fail "1. removes: $(cat "$T/o")"
! grep -q '#right' <(grep '^PLAN' "$T/o") && grep -q 'SUM  w1: 5 channel(s), 2 already right, 3 OD seat add(s), 0 legacy role row(s) to remove, 1 with dead subscriptions, 0 OD seat(s) unseated' "$T/o" &&
  pass "1. a right channel plans nothing; the summary counts it" || fail "1. sum: $(grep SUM "$T/o")"

# --- 2. dead subscriptions -----------------------------------------------------------------
grep -qx 'DEAD w1 #devel CLE-9 (no live process on this box; report only)' "$T/o" &&
  pass "2. a subscription with no live process is reported; a live agy agent is not; another box is not judged" ||
  fail "2. dead: $(grep DEAD "$T/o")"

# --- 3. apply ---------------------------------------------------------------------------------
: >"$T/calls"
run DISPATCH_TENANTS=w1 DRY_RUN=0; rc=$?
sort "$T/calls" >"$T/got"
printf '%s\n' 'add w1 alerts box-desk c-001 c-002 c-003 1 1' 'add w1 devel box-desk c-002 c-003 1 1' 'add w1 lobby box-desk c-001 c-003 1 1' | sort >"$T/want"
[[ $rc -eq 0 ]] && cmp -s "$T/got" "$T/want" &&
  pass "3. DRY_RUN=0 calls exactly the planned runners, the add with ALLOW_DEFAULT_CHANNEL=1 as the system (skips a humans-only channel)" || fail "3. calls: $(diff "$T/want" "$T/got") rc=$rc"
grep -q 'CLE-9' "$T/calls" && fail "2. a dead subscription was acted on" || pass "2. a dead subscription is never removed"

# --- 4. failures -------------------------------------------------------------------------------
run DISPATCH_TENANTS=w1 DRY_RUN=0 FAIL_ADD=devel; rc=$?
[[ $rc -ne 0 ]] && grep -q '1 subscription change(s) failed' "$T/o" && pass "4. a failing runner fails the action" || fail "4. runner failure: rc=$rc $(cat "$T/o")"
run DISPATCH_TENANTS="w1 w3"; rc=$?
[[ $rc -ne 0 ]] && grep -q "no $SUBS/w3.txt" "$T/o" && pass "4. a workspace that cannot be read fails the action" || fail "4. missing: rc=$rc"
run DISPATCH_TENANTS=w1 DRY_RUN=2; rc=$?
[[ $rc -ne 0 ]] && pass "4. DRY_RUN=2 refused" || fail "4. DRY_RUN=2 accepted"

# --- 5. complete workspace -----------------------------------------------------------------
: >"$T/calls"
run DISPATCH_TENANTS=w2 DRY_RUN=0; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && ! grep -q '^PLAN' "$T/o" && grep -q 'SUM  w2: 1 channel(s), 1 already right' "$T/o" &&
  pass "5. a complete workspace plans and changes nothing" || fail "5. w2: $(cat "$T/o")"

# --- 6. inbound silence (CLE-77876) -----------------------------------------------------------
# w4: people posted, the seated dispatchers received nothing, 3 posts unsigned.
# w5: people posted and the desk got a file. w6: one post only. e2e: a test workspace.
for w in w4 w5 w6 e2e; do
  mkdir -p "$T/state/desk/$w/box-desk/spool/c-002/inbox" "$T/state/desk/$w/box-desk/spool/c-002/archive"
done
touch -d '1 day ago' "$T/state/desk/w4/box-desk/spool/c-002/inbox/old.json"
touch "$T/state/desk/w5/box-desk/spool/c-002/archive/new.json"
printf 'chan|lobby\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nhum|5|3\n' >"$SUBS/w4.txt"
printf 'chan|lobby\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nhum|5|0\n' >"$SUBS/w5.txt"
printf 'chan|lobby\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nhum|1|0\n' >"$SUBS/w6.txt"
cp "$SUBS/w4.txt" "$SUBS/e2e.txt"
run DISPATCH_TENANTS="w4 w5 w6 e2e"; rc=$?
[[ $rc -eq 0 ]] && grep -qx "SILENT w4 5 human posts in 120 min, 0 inbound files on the dispatchers' desk: the workspace receives nothing" "$T/o" &&
  grep -qx 'UNSIGNED w4 3 of 5 human posts in 120 min stored unsigned, no agent got them: no box-wui pin, see do_spl_check_box_wui_pins' "$T/o" &&
  pass "6. people post, the desk receives nothing: SILENT, and the unsigned posts named" || fail "6. w4: rc=$rc $(cat "$T/o")"
grep -qE '^(SILENT|UNSIGNED) (w5|w6|e2e) ' "$T/o" && fail "6. a healthy / quiet / test workspace was flagged: $(grep -E '^(SILENT|UNSIGNED)' "$T/o")" ||
  pass "6. a desk that received, a single post and a test workspace are not flagged"
run DISPATCH_TENANTS=w2; grep -qE '^(SILENT|UNSIGNED)' "$T/o" && fail "6. no hum line flagged w2" || pass "6. no hum line = nothing to judge"

# --- 7. spec 061 L6: a role's legacy rows go where its new id is subscribed ---------------------
mkdir -p "$T/spool"; printf 'CLE-002\tc-002\tclaude\tbox-desk\t2026-10-02T16:35:05Z\nCLE-003\tc-003\tclaude\tbox-desk\t2026-10-02T16:35:05Z\n' >"$T/spool/agent-id-aliases.tsv"
printf "chan|lobby\nchan|ops\n${ODS}sub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-desk|CLE-002|invite\nsub|lobby|box-desk|CLE-003|invite\nsub|ops|box-desk|CLE-002|invite\n" >"$SUBS/w7.txt"
: >"$T/calls"
run DISPATCH_TENANTS=w7; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'PLAN remove w7 #lobby CLE-002 (box-desk; legacy id of c-002, which is subscribed)' "$T/o" &&
  grep -qx 'PLAN remove w7 #lobby CLE-003 (box-desk; legacy id of c-003, which is subscribed)' "$T/o" &&
  pass "7. the legacy role rows are planned for removal where the new ids are subscribed" || fail "7. legacy plan: rc=$rc $(cat "$T/o")"
grep -q 'PLAN remove w7 #ops CLE-002' "$T/o" && fail "7. a legacy row with NO new row beside it was removed" ||
  pass "7. ... and kept where the new id is not subscribed yet (#ops: add first)"
grep -qx 'PLAN add w7 #ops c-001 c-002 c-003 (box-desk)' "$T/o" && pass "7. ... #ops adds the new ids" || fail "7. ops add: $(cat "$T/o")"
grep -q '^DEAD w7 #lobby' "$T/o" && fail "7. legacy role rows reported DEAD too" || pass "7. ... not reported DEAD"
grep -q 'SUM  w7: 2 channel(s), 1 already right, 1 OD seat add(s), 2 legacy role row(s) to remove' "$T/o" &&
  pass "7. the summary counts them" || fail "7. sum: $(grep SUM "$T/o")"
run DISPATCH_TENANTS=w7 DRY_RUN=0
grep -q 'remove w7 lobby box-desk CLE-002' "$T/calls" && grep -q 'remove w7 lobby box-desk CLE-003' "$T/calls" &&
  pass "7. DRY_RUN=0 removes them through the remove op" || fail "7. calls: $(cat "$T/calls")"

# --- 8. fleet mode: every box of the lease rankings ---------------------------------------
mkdir -p "$T/spool/dispatch"
printf 'LEASE_FLEET=main\nLEASE_PRIORITY=box-desk,box-sat,box-old\nLEASE_PRIORITY_ORCH=box-sat,box-desk\n' >"$T/spool/dispatch/lease.conf"
printf "chan|lobby\n${ODS}ros|box-sat|c-001\nros|box-sat|c-002\nsub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-sat|c-002|invite\n" >"$SUBS/w8.txt"
# w8b: box-sat seats c-003 there, so box-sat runs c-003 (SPL-8507's rule)
printf "chan|lobby\nros|box-sat|c-003\nsub|lobby|box-sat|c-003|invite\n" >"$SUBS/w8b.txt"
: >"$T/calls"
run DISPATCH_TENANTS="w8 w8b"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'PLAN add w8 #lobby c-001 (box-sat)' "$T/o" && ! grep -q 'PLAN add w8 #lobby .*(box-desk)' "$T/o" &&
  pass "8. fleet mode: the other box's rostered OD seats are added, this box's complete one is not" || fail "8. fleet plan: rc=$rc $(cat "$T/o")"
grep -qx 'UNSEATED w8 c-003@box-sat (no roster row in w8: seat it with do_spl_desk_up; report only)' "$T/o" &&
  ! grep -q 'PLAN add w8 .*c-003 (box-sat)' "$T/o" &&
  pass "8. an OD seat the workspace does not roster is reported UNSEATED, never added" || fail "8. unseated: $(cat "$T/o")"
grep -qx 'ABSENT w8 box-old (no OD seat of that box in w8: not judged here; report only)' "$T/o" && ! grep -q 'box-old' <(grep -v '^ABSENT' "$T/o") &&
  pass "8. a ranking box with no OD seat in the workspace (a retired box id) is ABSENT, never UNSEATED or planned" || fail "8. absent: $(cat "$T/o")"
run DISPATCH_TENANTS=w8 DRY_RUN=0
[[ "$(cat "$T/calls")" == 'add w8 lobby box-sat c-001 1 1' ]] && pass "8. DRY_RUN=0 adds exactly that seat" || fail "8. calls: $(cat "$T/calls")"
run DISPATCH_TENANTS=w8 DISPATCH_FLEET_BOXES=box-desk
! grep -q 'box-sat' "$T/o" && pass "8. DISPATCH_FLEET_BOXES overrides the rankings" || fail "8. override: $(cat "$T/o")"
rm -f "$T/spool/dispatch/lease.conf"

# --- 9. humans-only channels (SPL-2423) ------------------------------------------------------
# owner HUM-10 2026-10-17: "once the users have removed all of the agents from
# the properties of a channel, no new agents should be added by the system".
printf "chan|lobby\nchan|quiet\nchan|lounge\nhon|quiet\nhon|lounge\n${ODS}sub|lobby|box-desk|c-001|invite\n" >"$SUBS/w9.txt"
: >"$T/calls"
run DISPATCH_TENANTS=w9 DRY_RUN=0; rc=$?
[[ $rc -eq 0 && "$(cat "$T/calls")" == 'add w9 lobby box-desk c-002 c-003 1 1' ]] && ! grep -qE 'PLAN add w9 #(quiet|lounge)' "$T/o" &&
  pass "9. a humans-only channel gets no OD seat add; an ordinary one still does" || fail "9. calls: rc=$rc $(cat "$T/calls") $(cat "$T/o")"
grep -qx 'HUMANS-ONLY w9 #quiet #lounge (its people removed every agent: no OD seat is added; report only)' "$T/o" &&
  grep -q 'SUM  w9: 1 channel(s)' "$T/o" &&
  pass "9. ... it is reported HUMANS-ONLY and not counted as a channel to seat" || fail "9. report: $(cat "$T/o")"
chk="$(env PROJ_PATH="$PROJ_ROOT" DISPATCH_SUBS_DIR="$SUBS" SPOOL_ROOT="$T/spool" bash -c '
  set -uo pipefail
  for f in "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh; do source "$f"; done
  DISPATCH_ORCH=c-001 DISPATCH_MASTER=c-002 DISPATCH_FAILOVER=c-003 DISPATCH_DESK_BOX=box-desk
  spl_dispatch_chans "$(cat "$DISPATCH_SUBS_DIR/w9.txt")"' 2>&1)"
[[ "$chk" == lobby ]] && pass "9. spl_dispatch_chans (the check's channel list too) leaves the humans-only channels out" || fail "9. chans: $chk"

# --- 10. SPL-2650: another box's role seat under another vendor letter is seated ---------------
# prd 2026-10-20: the tick reported c-001@<box> c-002@<box> "unseated" on 8
# workspaces while do_spl_dispatch_check read every seat seated: that box ran
# the role seats under another letter, which the check accepts
# (spl_dispatch_seat_on, SPL-1756) and subscribe's exact roster match did not.
mkdir -p "$T/spool/dispatch"
printf 'LEASE_FLEET=main\nLEASE_PRIORITY=box-desk,box-sat\n' >"$T/spool/dispatch/lease.conf"
printf "chan|lobby\n${ODS}ros|box-sat|g-001\nros|box-sat|g-002\nros|box-sat|c-003\nsub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-sat|c-003|invite\n" >"$SUBS/w10.txt"
printf "chan|lobby\n${ODS}ros|box-sat|g-001\nros|box-sat|c-003\nsub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-sat|c-003|invite\n" >"$SUBS/w11.txt"
: >"$T/calls"
run DISPATCH_TENANTS="w10 w11"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q '^UNSEATED w10' "$T/o" && grep -q 'SUM  w10: .* 0 OD seat(s) unseated' "$T/o" &&
  pass "10. a role seat held under another vendor letter on another box (g-001 for c-001) is not UNSEATED" || fail "10. role seat: rc=$rc $(cat "$T/o")"
grep -qx 'UNSEATED w11 c-002@box-sat (no roster row in w11: seat it with do_spl_desk_up; report only)' "$T/o" &&
  pass "10. ... a role seat with no row under any letter is still UNSEATED" || fail "10. missing seat: $(cat "$T/o")"
! grep -q 'PLAN add w1[01] .*(box-sat)' "$T/o" && pass "10. ... and what subscribe adds is unchanged (no add for the aliased seat)" ||
  fail "10. adds: $(grep PLAN "$T/o")"
rm -f "$T/spool/dispatch/lease.conf"

# --- 12. SPL-8597: an OD id the box does not run is NOT-RUN, never UNSEATED --------------------
# prd 2026-12-18: a box that retired its c-002 and runs c-001 + c-003 read
# "UNSEATED <t> c-002@<box>" every tick in every workspace, and the tick made
# it "GAP <t> OD seats: unseated" (spl-dispatch-tick.func.sh parses UNSEATED).
mkdir -p "$T/spool/dispatch"
printf 'LEASE_FLEET=main\nLEASE_PRIORITY=box-desk,box-sat\n' >"$T/spool/dispatch/lease.conf"
printf "chan|lobby\n${ODS}ros|box-sat|c-001\nros|box-sat|c-003\nsub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-sat|c-001|invite\nsub|lobby|box-sat|c-003|invite\n" >"$SUBS/w12a.txt"
cp "$SUBS/w12a.txt" "$SUBS/w12b.txt"
: >"$T/calls"
run DISPATCH_TENANTS="w12a w12b"; rc=$?
[[ $rc -eq 0 ]] && ! grep -q '^UNSEATED' "$T/o" &&
  grep -qx 'NOT-RUN w12a c-002@box-sat (seated in no workspace read: the box does not run it; report only)' "$T/o" &&
  grep -qx 'NOT-RUN w12b c-002@box-sat (seated in no workspace read: the box does not run it; report only)' "$T/o" &&
  grep -q 'SUM  w12a: .* 0 OD seat(s) unseated' "$T/o" &&
  pass "12. an OD id box-sat seats in no workspace is NOT-RUN, never UNSEATED (no tick GAP)" ||
  fail "12. not run: rc=$rc $(cat "$T/o")"
# box-sat runs c-002 (seated in w12c, read LAST): w12a still misses it, a real GAP
printf "chan|lobby\nros|box-sat|g-002\nsub|lobby|box-sat|g-002|invite\n" >"$SUBS/w12c.txt"
run DISPATCH_TENANTS="w12a w12c"; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'UNSEATED w12a c-002@box-sat (no roster row in w12a: seat it with do_spl_desk_up; report only)' "$T/o" &&
  ! grep -q '^NOT-RUN w12a' "$T/o" &&
  pass "12. ... an id the box seats in a workspace read later (g-002) is still UNSEATED where it is missing" ||
  fail "12. runs: rc=$rc $(cat "$T/o")"
: >"$T/calls"
run DISPATCH_TENANTS="w12a w12b" DRY_RUN=0; rc=$?
[[ $rc -eq 0 && ! -s "$T/calls" ]] && pass "12. ... and DRY_RUN=0 adds nothing for a NOT-RUN id" || fail "12. calls: rc=$rc $(cat "$T/calls")"

# --- 13. SPL-8597 W1: a workspace that fails to read makes no NOT-RUN -------------------------
# The unread workspace may be the one that seats c-002 on box-sat: judging
# against the partial read would call it NOT-RUN and clear the tick's GAP.
cp "$SUBS/w12a.txt" "$SUBS/w13a.txt"
rm -f "$SUBS/w13_missing.txt"
run DISPATCH_TENANTS="w13a w13_missing"; rc=$?
[[ $rc -eq 1 ]] && grep -qx 'UNSEATED w13a c-002@box-sat (no roster row in w13a: seat it with do_spl_desk_up; report only)' "$T/o" &&
  ! grep -q '^NOT-RUN' "$T/o" &&
  pass "13. a workspace that fails to read: the missing seat stays UNSEATED, never NOT-RUN, rc 1" ||
  fail "13. partial read: rc=$rc $(cat "$T/o")"
rm -f "$T/spool/dispatch/lease.conf"

# --- 11. spec 158 R2 (row S4 = T10): the tick subscribes the role seats of a new workspace ------
# The tick takes DISPATCH_TENANTS from this box's pinned desk dirs
# (spl_dispatch_cnf); the fleet seat (row S2, do_spl_desk_fleet_seat) writes
# <state>/desk/<ws>/<box>/pinned for a workspace created after setup. Synthetic
# slugs only. The desk roots are this user's alone (SPOOL_DESK_USER /
# SPOOL_BOX_USER), so no real desk on the box running the test is read.
ST11="$T/st11" S11="$T/subs11" me="$(id -un)"
mkdir -p "$S11" "$ST11/desk/ws-seated/box-desk" "$ST11/desk/ws-new/box-desk/spool" \
  "$ST11/desk/ws-e2e-new/box-desk" "$ST11/desk/ws-half/box-desk"
echo seated-pub >"$ST11/desk/ws-seated/box-desk/pinned"
echo new-pub >"$ST11/desk/ws-new/box-desk/pinned"
echo test-pub >"$ST11/desk/ws-e2e-new/box-desk/pinned"
# ws-half: a desk dir the fleet seat has not finished (no pinned): not seated yet
printf "chan|lobby\n${ODS}sub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\n" >"$S11/ws-seated.txt"
NEWCH="alerts feedback general lobby support"
{ for c in $NEWCH; do echo "chan|$c"; done; printf "${ODS}"; } >"$S11/ws-new.txt"
cp "$S11/ws-new.txt" "$T/ws-new.first"
run11() {
  env PROJ_PATH="$PROJ_ROOT" APP_PATH="$T/repo" SPL_STATE_DIR="$ST11" LEASE_PROC_ROOT="$P" \
    DISPATCH_SUBS_DIR="$S11" SPOOL_ROOT="$T/spool" ENV=prd CALLS="$T/calls" \
    SPOOL_DESK_USER="$me" SPOOL_BOX_USER="$me" SPOOL_AGENT_USER="$me" "$@" bash -c '
    set -uo pipefail
    unset DISPATCH_TENANTS
    for f in "$PROJ_PATH"/lib/bash/funcs/*.func.sh "$PROJ_PATH"/src/bash/run/spl-dispatch-*.func.sh; do source "$f"; done
    do_log() { echo "$*"; }
    _spl_channel_agent_add_op_run() { echo "add $*" >>"$CALLS"; }
    _spl_channel_agent_remove_op_run() { echo "remove $*" >>"$CALLS"; }
    do_spl_dispatch_subscribe' >"$T/o" 2>&1
}
# t10_all_in <channels>: 0 when the calls put all three role seats of this box
# in each of <channels> of ws-new, and changed nothing else.
t10_all_in() {
  local c want=""
  for c in $1; do want+="add ws-new $c box-desk c-001 c-002 c-003 1 1"$'\n'; done
  [[ "$(sort "$T/calls")" == "$(printf '%s' "$want" | sort)" ]]
}
: >"$T/calls"
run11 DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && t10_all_in "$NEWCH" &&
  pass "11. R2: the tick, with no workspace list given, puts the role seats in every channel of the newly pinned workspace" ||
  fail "11. R2 new workspace: rc=$rc calls=[$(cat "$T/calls")] $(cat "$T/o")"
grep -q '^SUM  ws-new: 5 channel(s), 0 already right, 5 OD seat add(s)' "$T/o" && grep -q '^SUM  ws-seated: 1 channel(s), 1 already right, 0 OD seat add(s)' "$T/o" &&
  [[ "$(grep -c '^SUM ' "$T/o")" -eq 2 ]] &&
  pass "11. ... a seated workspace is left as it is; a test workspace and an unfinished desk dir (no pinned) are not ticked" ||
  fail "11. workspaces ticked: $(grep '^SUM ' "$T/o")"
# a channel created after the seating: the next tick adds the role seats there only
{ for c in $NEWCH; do printf 'sub|%s|box-desk|c-001|invite\nsub|%s|box-desk|c-002|invite\nsub|%s|box-desk|c-003|invite\n' "$c" "$c" "$c"; done
  echo "chan|later"; } >>"$S11/ws-new.txt"
: >"$T/calls"
run11 DRY_RUN=0; rc=$?
[[ $rc -eq 0 ]] && t10_all_in later &&
  pass "11. R2: a channel created later gets the role seats on the next tick, the others nothing" ||
  fail "11. R2 later channel: rc=$rc calls=[$(cat "$T/calls")] $(cat "$T/o")"
# control: the same first tick with the new workspace skipped subscribes nothing
# there, and the check above reads it as a failure
cp "$T/ws-new.first" "$S11/ws-new.txt"
: >"$T/calls"
run11 DRY_RUN=0 DISPATCH_SKIP_TENANTS=ws-new; rc=$?
[[ $rc -eq 0 ]] && ! t10_all_in "$NEWCH" && ! grep -q '^SUM  ws-new' "$T/o" &&
  pass "11. control: a tick that skips the new workspace leaves it unsubscribed, and the check fails it" ||
  fail "11. control: rc=$rc calls=[$(cat "$T/calls")]"

# --- 14. a role seat's other vendor letter is that seat (SPL-8731) ---------------------------
rm -f "$T/spool/dispatch/lease.conf"
proc 140 c-001 claude
printf "chan|lobby\n${ODS}sub|lobby|box-desk|c-001|invite\nsub|lobby|box-desk|c-002|invite\nsub|lobby|box-desk|c-003|invite\nsub|lobby|box-desk|a-001|invite\nsub|lobby|box-desk|g-001|invite\nsub|lobby|box-desk|a-003|invite\nsub|lobby|box-desk|c-904|invite\n" >"$SUBS/w14.txt"
run DISPATCH_TENANTS=w14; rc=$?
[[ $rc -eq 0 ]] && grep -qx 'DEAD w14 #lobby a-003 c-904 (no live process on this box; report only)' "$T/o" &&
  pass "14. a-001 / g-001 with c-001 live are not DEAD; a-003 (c-003 not live) and a lane with no process are" ||
  fail "14. alias: rc=$rc $(grep DEAD "$T/o")"

echo "dispatch-subscribe: $fails failure(s)"
[[ $fails -eq 0 ]]
