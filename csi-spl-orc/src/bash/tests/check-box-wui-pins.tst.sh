#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_check_box_wui_pins (SPL-1290; prd 2026-10-01: csitea had no
#          box-wui pin, so every browser post there was stored unsigned and
#          reached no agent). The hub DB is a rows file (PINS_ROWS_FILE), the
#          hub's key BOX_WUI_PUBKEY.
#   1. a workspace pinned to the hub's key is ok, also with old unsigned posts
#   2. no pin, a revoked pin and a foreign key are each a GAP naming the fix
#   3. any GAP exits 1; all pinned exits 0
#   4. the system workspace is exempt, never a GAP (spec 158 10.6 item 4,
#      SPL-5020: no fleet seats, 0 unsigned posts, M21)
#   5. SPL-7092: optional 5th column (post-pin unsigned count): >0 is a GAP
#      naming post-pin unsigned posts, 0 stays ok (predate the pin)
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
PROJ_ROOT=$(cd "$TEST_DIR/../../.." && pwd)
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

HUB="7ginIASzAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
OTHER="OTHERkeyAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="
cat >"$T/rows" <<EOF
good|$HUB||0
healed|$HUB||128
nopin|||12
revoked|$HUB|revoked|0
foreign|$OTHER||3
EOF
printf 'good|%s||0\n' "$HUB" >"$T/ok"
printf 'good|%s||0\nsystem|||0\n' "$HUB" >"$T/sys"

run() {
  env PROJ_PATH="$PROJ_ROOT" ENV=prd BOX_WUI_PUBKEY="$HUB" "$@" bash -c '
    set -uo pipefail
    do_log() { echo "$*"; }
    source "$PROJ_PATH/src/bash/run/spl-check-box-wui-pins.func.sh"
    do_spl_check_box_wui_pins' >"$T/o" 2>&1
}

run PINS_ROWS_FILE="$T/rows"; rc=$?
grep -qE '^\| good \| 7ginIASz\.\.\. \| 0 \| ok \|$' "$T/o" &&
  grep -qE '^\| healed \| .* \| 128 \| ok \(the unsigned posts predate the pin\) \|$' "$T/o" &&
  pass "1. pinned to the hub's key is ok, old unsigned posts noted" || fail "1. $(cat "$T/o")"
grep -qE '^\| nopin \| none \| 12 \| GAP no pin: do_spl_cloud_pin_box_wui \|$' "$T/o" &&
  grep -qE '^\| revoked \| .* revoked \| 0 \| GAP revoked' "$T/o" &&
  grep -qE '^\| foreign \| OTHERkey\.\.\. \| 3 \| GAP not the hub.s key' "$T/o" &&
  pass "2. no pin / revoked / foreign key are GAPs naming the fix" || fail "2. $(cat "$T/o")"
[[ $rc -eq 1 ]] && grep -q '5 workspace(s), 3 gap(s)' "$T/o" &&
  pass "3. a GAP exits 1 with the count" || fail "3. rc=$rc $(tail -2 "$T/o")"
run PINS_ROWS_FILE="$T/ok"; rc=$?
[[ $rc -eq 0 ]] && grep -q '1 workspace(s), 0 gap(s)' "$T/o" &&
  pass "3. all pinned exits 0" || fail "3. ok rc=$rc $(cat "$T/o")"
run PINS_ROWS_FILE="$T/missing"; rc=$?
[[ $rc -eq 1 ]] && pass "3. a missing rows file fails" || fail "3. missing rc=$rc"

run PINS_ROWS_FILE="$T/sys"; rc=$?
[[ $rc -eq 0 ]] && grep -qE '^\| system \| none \| 0 \| exempt \(system: no fleet seats\) \|$' "$T/o" &&
  grep -q '2 workspace(s), 0 gap(s)' "$T/o" &&
  pass "4. the system workspace with no pin is exempt, not a GAP" || fail "4. rc=$rc $(cat "$T/o")"

printf 'afterpin|%s||2|1\n' "$HUB" >"$T/after"
run PINS_ROWS_FILE="$T/after"; rc=$?
[[ $rc -eq 1 ]] && grep -qE '^\| afterpin \| 7ginIASz\.\.\. \| 2 \| GAP 1 unsigned post\(s\) after the pin \|$' "$T/o" &&
  grep -q '1 workspace(s), 1 gap(s)' "$T/o" &&
  pass "5a. post-pin unsigned posts are a GAP, never claimed to predate the pin" || fail "5a. rc=$rc $(cat "$T/o")"
printf 'prepin|%s||2|0\n' "$HUB" >"$T/pre"
run PINS_ROWS_FILE="$T/pre"; rc=$?
[[ $rc -eq 0 ]] && grep -qE '^\| prepin \| 7ginIASz\.\.\. \| 2 \| ok \(the unsigned posts predate the pin\) \|$' "$T/o" &&
  grep -q '1 workspace(s), 0 gap(s)' "$T/o" &&
  pass "5b. pre-pin unsigned posts (5th col 0) stay ok" || fail "5b. rc=$rc $(cat "$T/o")"

printf 'legacy4|%s||3\n' "$HUB" >"$T/legacy4"
run PINS_ROWS_FILE="$T/legacy4"; rc=$?
[[ $rc -eq 0 ]] && grep -qE '^\| legacy4 \| 7ginIASz\.\.\. \| 3 \| ok \(the unsigned posts predate the pin\) \|$' "$T/o" &&
  grep -q '1 workspace(s), 0 gap(s)' "$T/o" &&
  pass "5c. legacy 4-column PINS_ROWS_FILE form defaults after_pin to 0 and stays ok" || fail "5c. rc=$rc $(cat "$T/o")"

(( fails == 0 )) && echo "ALL PASS" || { echo "$fails FAILED"; exit 1; }
