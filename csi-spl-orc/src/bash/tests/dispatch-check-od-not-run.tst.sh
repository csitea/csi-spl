#!/usr/bin/env bash
# do_spl_dispatch_check, the "<workspace> OD seats" row (SPL-8507): an OD id
# a fleet box does not run is one ok info row "<id>@<box> not run on this
# box", never "GAP unseated". A box runs an id when it seats it (any vendor
# letter) in at least one workspace the check read.
#
# prd 2026-12-18: a box that retired its c-002 and seats c-001 + c-003 only
# read "unseated: c-002@<box> | GAP seat it (do_spl_desk_up)" everywhere.
#
# Hermetic: DISPATCH_SUBS_DIR fixture files, no hub, no DB, no prd.
#   box-a (this desk box) seats c-001..c-003 in w1; box-b seats c-001 + c-003.
#   C1 box-b runs no c-002 (seated in no workspace): no GAP, one info row.
#   C2 box-b runs c-002 (seated in w2) but has no c-002 desk in w1: GAP.
#   C3 a box-a id missing in w1 is still a GAP (the desk box runs all three).
#   C4 w2 fails to read (SPL-8630): box-b's missing c-002 in w1 stays a GAP,
#      never "not run" (the unread w2 may seat it), and the run fails (rc 1).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ_ROOT="$(cd "$HERE/../../.." && pwd)"
T="$(mktemp -d)"; fails=0
trap 'rm -rf "$T"' EXIT
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; fails=$((fails + 1)); }

ws() { # ws <tenant> <box|agent>... : one workspace's channels + roster
  local t="$1" r; shift
  { echo 'chan|lobby'; for r in "$@"; do echo "ros|$r"; done; } >"$T/subs/$t.txt"
}

run() { # run <tenants>: the OD seats rows of spl_dispatch_check_tenants
  env PROJ_PATH="$PROJ_ROOT" SPOOL_ROOT="$T/spool" DISPATCH_SUBS_DIR="$T/subs" DISPATCH_TENANTS="$1" \
    DISPATCH_ORCH=c-001 DISPATCH_MASTER=c-002 DISPATCH_FAILOVER=c-003 \
    DISPATCH_DESK_BOX=box-a DISPATCH_FLEET_BOXES="box-a box-b" SPL_ROLE_SEAT_RX='[acgmoqu]-00[1-3]' bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-dispatch-subscribe.func.sh"
    source "$PROJ_PATH/src/bash/run/spl-dispatch-check.func.sh"
    spl_dispatch_inbound() { :; }
    spl_lease_remote() { return 1; }
    gaps=0
    row() { echo "| $1 | $2 | $3 |"; }
    spl_dispatch_check_tenants; echo "rc=$?"' >"$T/all" 2>&1
  grep -F ' OD seats |' "$T/all" >"$T/o"
}

mkdir -p "$T/subs" "$T/spool"
A="box-a|c-001 box-a|c-002 box-a|c-003"

# C1: box-b runs no c-002 anywhere
# shellcheck disable=SC2086
ws w1 $A "box-b|c-001" "box-b|c-003"
run w1
if ! grep -q GAP "$T/o" && grep -qx '| w1 OD seats | c-002@box-b not run on this box | ok |' "$T/o" &&
  [[ "$(grep -c 'not run on this box' "$T/o")" == 1 ]]; then
  pass "C1 c-002 run nowhere on box-b: no GAP, one info row"
else
  fail "C1 want no GAP and one 'c-002@box-b not run on this box | ok' row, got: $(cat "$T/o")"
fi

# C2: box-b runs c-002 (seated in w2) but has no c-002 desk in w1
ws w2 "box-b|c-001" "box-b|c-002" "box-b|c-003"
run "w1 w2"
if grep -qx '| w1 OD seats | unseated: c-002@box-b | GAP seat it (do_spl_desk_up), then do_spl_dispatch_subscribe |' "$T/o" &&
  ! grep -q 'not run' "$T/o" && grep -qx '| w2 OD seats | every fleet OD seat seated | ok |' "$T/o"; then
  pass "C2 box-b runs c-002 (w2) but no w1 desk: still the GAP in w1, w2 ok"
else
  fail "C2 want the w1 GAP 'unseated: c-002@box-b' and w2 ok, got: $(cat "$T/o")"
fi

# C2b: the same with box-b's c-002 under another vendor letter (g-002)
ws w2 "box-b|c-001" "box-b|g-002" "box-b|c-003"
run "w1 w2"
grep -q '| w1 OD seats | unseated: c-002@box-b | GAP' "$T/o" &&
  pass "C2b box-b runs c-002 as g-002 (w2): still the GAP in w1" ||
  fail "C2b want the w1 GAP, got: $(cat "$T/o")"

# C3: the desk box misses c-003 in w1 while seating it in w2: GAP unchanged
ws w1 "box-a|c-001" "box-a|c-002" "box-b|c-001" "box-b|c-003"
ws w2 "box-a|c-003"
run "w1 w2"
grep -q '| w1 OD seats | unseated: c-003@box-a | GAP' "$T/o" &&
  grep -q '| w2 OD seats | unseated: c-001@box-a c-002@box-a | GAP' "$T/o" &&
  pass "C3 a desk-box id missing in a workspace: still the GAP" ||
  fail "C3 want 'unseated: c-003@box-a' GAP in w1 and c-001/c-002@box-a in w2, got: $(cat "$T/o")"

# C4: w2 cannot be read (no fixture file): the read is partial, so box-b's
# c-002 missing in w1 is judged unseated (GAP), not "not run" (SPL-8630)
ws w1 $A "box-b|c-001" "box-b|c-003"
rm -f "$T/subs/w2.txt"
run "w1 w2"
if grep -qx '| w1 OD seats | unseated: c-002@box-b | GAP seat it (do_spl_desk_up), then do_spl_dispatch_subscribe |' "$T/o" &&
  ! grep -q 'not run' "$T/o" && grep -qx 'rc=1' "$T/all"; then
  pass "C4 w2 unread: c-002@box-b stays a GAP in w1, no 'not run' row, rc 1"
else
  fail "C4 want the w1 GAP 'unseated: c-002@box-b', no 'not run' row and rc=1, got: $(cat "$T/all")"
fi

# C4b: the same w1 with w2 read (and not seating c-002): today's "not run"
ws w2 "box-b|c-001"
run "w1 w2"
grep -qx '| w1 OD seats | c-002@box-b not run on this box | ok |' "$T/o" && grep -qx 'rc=0' "$T/all" &&
  pass "C4b every workspace read: c-002@box-b not run, rc 0" ||
  fail "C4b want 'c-002@box-b not run on this box | ok' and rc=0, got: $(cat "$T/all")"

echo "---"; (( fails == 0 )) && { echo "PASS: all $(basename "$0") assertions"; exit 0; }
echo "FAIL: $fails assertion(s) in $(basename "$0")"; exit 1
