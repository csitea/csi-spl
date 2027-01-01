#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: spec 192 row L5 (section 6.2 items 3-5, owner Q-4 B), the box's
#          restart after a sign-in or a sign-out, do_spl_ws_vendor_restart,
#          on fixtures under $T: the identity map, the seats, the stop, the
#          restore and the hub are stubs (WS_VENDOR_SEATS_CMD, LOGIN_KILL_CMD,
#          LOGIN_RESTORE_CMD, WS_VENDOR_HUB_CMD); no real seat, no hub.
#   1. (n=3) R9: 3 seats of the kind for W's user (1 stuck, 2 working), the
#      login probes ok -> 3 stops, 3 restores, then ONE unpause carrying
#      restarted=3; seats of another kind are untouched
#   2. (n=1) R9: the login probes expired -> 0 stops, no hub call
#   3. (n=2) a seat with no transcript (unrestorable) is not stopped and is
#      named, in the report and in the unpause
#   4. (n=3) R10: on a shared box, W1's switch stops none of W2's seats; a
#      desk that serves W2 never sends W1's pause; W2's seat is restored as
#      W2's OS user
#   5. (n=2) a sign-out (none) pauses (W, kind) on this box for 8 days less
#      a minute, reason "logged out"; no seat is stopped
#   6. (n=2) DRY_RUN unset: the plan only, no stop, no restore, no hub call
#   7. (n=2) the seam: after a sign-out do_spl_ws_signin_relay's
#      spl_wsr_after_switch runs this action with the bound user
#   8. (n=1) bad input is refused before anything runs
#   9. (n=3) the relay's status op (spl_wsr_check): signed out, each check
#      re-sets the logged-out pause (spec 192 6.2 item 5), for claude and for
#      a kinds-file kind; signed in, it runs nothing; the status line stays
#      the last stdout line
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=test-lib.inc.sh
source "$TEST_DIR/test-lib.inc.sh"
fails=0

ME=$(id -un)
mkdir -p "$T/bin" "$T/home" "$T/spool/agents" "$T/adapters"
touch "$T/adapters/restore-claude.sh" "$T/adapters/restore-grok.sh"
# rec <id> <kind>: an identity record with its worktree and transcript.
rec() {
  local wt="$T/wt/$1" slug
  mkdir -p "$wt"
  slug="$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$T/home/.claude/projects/$slug"; touch "$T/home/.claude/projects/$slug/s-$1.jsonl"
  printf '{\n "id": "%s",\n "kind": "%s",\n "session_id": "s-%s",\n "worktree": "%s"\n}\n' "$1" "$2" "$1" "$wt" >"$T/spool/agents/$1.json"
}
# the stubs log every call to $T/calls
# shellcheck disable=SC2016  # the stubs expand their own args
printf '#!/bin/sh\necho "kill $*" >>"%s/calls"\n' "$T" >"$T/bin/kill"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "restore $IDENTITY_RESTORE_IDS" >>"%s/calls"\necho "$IDENTITY_RESTORE_IDS ${IDENTITY_RESTORE_USER:-box}" >>"%s/restore-as"\necho "STARTED $IDENTITY_RESTORE_IDS"\n' "$T" "$T" >"$T/bin/restore"
printf '#!/bin/sh\necho "hub $*" >>"%s/calls"\necho "{}"\n' "$T" >"$T/bin/hub"
chmod +x "$T/bin/"*
reset() {
  rm -rf "$T/spool/agents/"* "$T/wt" "$T/home/.claude"; : >"$T/calls"; : >"$T/restore-as"
  # W's user ($ME): c-701 stuck, c-702 and c-703 working (claude); g-704 grok.
  # W2's user (w2usr) on the same box: c-801 claude.
  printf '%s\n' "c-701 999999701 %11 claude $ME" "c-702 999999702 %12 claude $ME" "c-703 999999703 %13 claude $ME" \
    "g-704 999999704 %14 grok $ME" "c-801 999999801 %21 claude w2usr" >"$T/seats"
  rec c-701 claude; rec c-702 claude; rec c-703 claude; rec g-704 grok; rec c-801 claude
}
# wvr <VAR=value>...: the action; stdout and stderr in $T/o.
wvr() {
  SNIPPET=do_spl_ws_vendor_restart IN_ORC_RUN="spl-ws-vendor-restart" in_orc SPOOL_ROOT="$T/spool" \
    TENANT_ID=wsa VENDOR_KIND=claude WS_VENDOR_USER="$ME" WS_VENDOR_SEATS_CMD="cat '$T/seats'" \
    WS_VENDOR_HUB_CMD="$T/bin/hub" LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" \
    LOGIN_AGENT_HOME="$T/home" IDENTITY_RESTORE_ADAPTER_DIR="$T/adapters" SPOOL_TENANT=wsa "$@" >"$T/o" 2>&1
}
report() { grep '^WS_VENDOR_RESTART ' "$T/o" | tail -n 1; }
n() { grep -c -- "$1" "$T/calls" || true; }

# ---- 1. R9: every seat of the kind, stuck or working --------------------------
reset
wvr WS_VENDOR_LOGIN=ok DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ "$(n '^kill pane')" == 3 && "$(n '^kill TERM')" == 3 && "$(n '^restore ')" == 3 ]] &&
   [[ "$(report)" == "WS_VENDOR_RESTART login=ok stopped=3 restored=3 skipped=none pause=lifted" ]]; then
  pass "1 R9: a new login probes ok -> 3 stops and 3 restores, stuck and working alike"
else fail "1 R9: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi
if grep -qx 'hub fleet-load unpause claude 3 ' "$T/calls" && [[ "$(n '^hub ')" == 1 ]] &&
   [[ "$(sed -n '$p' "$T/calls")" == "hub fleet-load unpause claude 3 " ]]; then
  pass "1 ONE unpause of (W, claude) on this box, after the restarts, carrying restarted=3"
else fail "1 unpause: $(cat "$T/calls")"; fi
if ! grep -qE '999999704|%14|g-704|999999801|c-801' "$T/calls"; then pass "1 the grok seat and W2's seat are untouched"
else fail "1 other kind or workspace touched: $(cat "$T/calls")"; fi

# ---- 2. R9: an expired login stops nothing ------------------------------------
reset
wvr WS_VENDOR_LOGIN=expired DRY_RUN=0; rc=$?
if (( rc == 0 )) && [[ ! -s "$T/calls" ]] && [[ "$(report)" == "WS_VENDOR_RESTART login=expired stopped=0 restored=0 skipped=none pause=kept" ]]; then
  pass "2 R9: the new login probes expired -> 0 stops, no hub call"
else fail "2 expired: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi

# ---- 3. an unrestorable seat is named, never stopped ---------------------------
reset
rm -f "$T/home/.claude/projects/"*c-702*/s-c-702.jsonl
wvr WS_VENDOR_LOGIN=ok DRY_RUN=0; rc=$?
if (( rc == 0 )) && ! grep -qE '999999702|%12|restore c-702' "$T/calls" &&
   [[ "$(report)" == "WS_VENDOR_RESTART login=ok stopped=2 restored=2 skipped=c-702 pause=lifted" ]]; then
  pass "3 c-702 has no transcript: not stopped, named skipped"
else fail "3 unrestorable: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi
if grep -qx 'hub fleet-load unpause claude 2 c-702' "$T/calls"; then pass "3 the unpause names the skipped seat"
else fail "3 unpause skipped: $(cat "$T/calls")"; fi

# ---- 4. R10: two workspaces on one box ------------------------------------------
reset
wvr WS_VENDOR_LOGIN=ok DRY_RUN=0 TENANT_ID=wsb WS_VENDOR_USER=w2usr SPOOL_TENANT=wsb; rc=$?
if (( rc == 0 )) && [[ "$(n '^kill TERM')" == 1 ]] && grep -qx 'kill TERM 999999801' "$T/calls" &&
   ! grep -qE '99999970[1-4]' "$T/calls"; then
  pass "4 R10: W2's switch restarts W2's seat only; W1's seats untouched"
else fail "4 R10 seats: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi
if [[ "$(cat "$T/restore-as")" == "c-801 w2usr" ]]; then
  pass "4 W2's seat comes back as W2's OS user, not as the box's agent user (SPL-10374)"
else fail "4 restored as: $(cat "$T/restore-as")"; fi
reset
wvr WS_VENDOR_LOGIN=none DRY_RUN=0 SPOOL_TENANT=wsb; rc=$?
if [[ "$(n '^hub ')" == 0 ]] && grep -q "this desk serves 'wsb'" "$T/o" && [[ "$(report)" == *"pause=kept" ]]; then
  pass "4 R10: a desk that serves W2 never sends W1's pause"
else fail "4 R10 hub: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi

# ---- 5. a sign-out pauses (W, kind) on this box ---------------------------------
reset
before=$(date +%s)
wvr WS_VENDOR_LOGIN=none DRY_RUN=0; rc=$?
line="$(grep '^hub ' "$T/calls")"
until_s=$(date -u -d "$(awk '{print $5}' <<<"$line")" +%s 2>/dev/null || echo 0)
if (( rc == 0 )) && [[ "$line" == "hub fleet-load pause claude "*" logged out" ]] &&
   (( until_s >= before + 8 * 86400 - 61 && until_s <= $(date +%s) + 8 * 86400 - 59 )); then
  pass "5 a sign-out pauses (W, claude) on this box for 8 days less a minute, reason logged out"
else fail "5 sign-out: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi
if ! grep -q '^kill\|^restore' "$T/calls" && [[ "$(report)" == "WS_VENDOR_RESTART login=none stopped=0 restored=0 skipped=none pause=set" ]]; then
  pass "5 a sign-out stops no seat"
else fail "5 sign-out stops: $(cat "$T/o") calls: $(cat "$T/calls")"; fi

# ---- 6. dry run ----------------------------------------------------------------
reset
wvr WS_VENDOR_LOGIN=ok; rc=$?
if (( rc == 0 )) && [[ ! -s "$T/calls" ]] && [[ "$(grep -c '^PLAN stop ' "$T/o")" == 3 ]] && grep -q '^PLAN spool fleet-load unpause claude' "$T/o"; then
  pass "6 DRY_RUN unset: 3 stops and the unpause planned, nothing done"
else fail "6 dry run: rc=$rc $(cat "$T/o") calls: $(cat "$T/calls")"; fi
if [[ "$(report)" == "WS_VENDOR_RESTART login=ok stopped=0 restored=0 skipped=none pause=would-be-lifted" ]]; then
  pass "6 the dry report says would-be-lifted"
else fail "6 dry report: $(report)"; fi

# ---- 7. the seam in do_spl_ws_signin_relay ---------------------------------------
reset
SNIPPET='WSR_USER='"$ME"' spl_wsr_after_switch wsa claude 0; echo "rc=$?"' IN_ORC_RUN="spl-ws-claude-signin spl-ws-signin-relay spl-ws-vendor-restart" \
  in_orc SPOOL_ROOT="$T/spool" WS_VENDOR_LOGIN=none WS_VENDOR_SEATS_CMD="cat '$T/seats'" WS_VENDOR_HUB_CMD="$T/bin/hub" \
  LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" SPOOL_TENANT=wsa >"$T/o" 2>"$T/e"
if grep -qx 'rc=0' "$T/o" && grep -q '^hub fleet-load pause claude .* logged out$' "$T/calls" && grep -q '^WS_VENDOR_RESTART login=none' "$T/e"; then
  pass "7 seam 2: after a sign-out the relay runs this action; its report goes to stderr"
else fail "7 seam: $(cat "$T/o" "$T/e") calls: $(cat "$T/calls")"; fi
if ! grep -q '^WS_VENDOR_RESTART' "$T/o"; then pass "7 the relay's stdout keeps its own report last"
else fail "7 stdout: $(cat "$T/o")"; fi

# ---- 8. bad input --------------------------------------------------------------
reset
bad=0
for a in "TENANT_ID=Bad/slug" "VENDOR_KIND=gpt" "WS_VENDOR_USER=" "DRY_RUN=2"; do
  wvr WS_VENDOR_LOGIN=ok "$a" WSR_USER=; rc=$?
  if (( rc != 1 )) || [[ -s "$T/calls" ]]; then bad=1; echo "  $a: rc=$rc $(cat "$T/o")"; fi
done
if (( bad == 0 )); then pass "8 a bad slug, kind, user or DRY_RUN is refused before anything runs"; else fail "8 bad input"; fi

# ---- 9. the relay's status op re-sets the logged-out pause -----------------------
# chk <kind> <signed_in>: spl_wsr_check with the kind's status stubbed; the
# login is probed through that same stub (no WS_VENDOR_LOGIN).
chk() {
  reset
  SNIPPET='spl_wsr_status() { echo "SIGNIN_RELAY state=status signed_in='"$2"' account=x"; }
    spl_wsk_grok() { echo "SIGNIN_RELAY state=status signed_in='"$2"' account=x"; }
    WSR_USER='"$ME"' spl_wsr_check wsa '"$1"' 0; echo "rc=$?"' \
    IN_ORC_RUN="spl-ws-claude-signin spl-ws-signin-relay spl-ws-vendor-restart" \
    in_orc SPOOL_ROOT="$T/spool" WS_VENDOR_SEATS_CMD="cat '$T/seats'" WS_VENDOR_HUB_CMD="$T/bin/hub" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$T/home" \
    IDENTITY_RESTORE_ADAPTER_DIR="$T/adapters" SPOOL_TENANT=wsa >"$T/o" 2>"$T/e"
}
for k in claude grok; do
  chk "$k" no
  if grep -qx 'rc=0' "$T/o" && [[ "$(grep -c . "$T/calls")" == 1 ]] && grep -q "^hub fleet-load pause $k .* logged out$" "$T/calls" &&
     [[ "$(grep -v '^rc=' "$T/o" | tail -n 1)" == "SIGNIN_RELAY state=status signed_in=no account=x" ]]; then
    pass "9 $k signed out: the status check re-sets the logged-out pause, its line stays last"
  else fail "9 $k signed out: $(cat "$T/o" "$T/e") calls: $(cat "$T/calls")"; fi
done
chk claude yes
if grep -qx 'rc=0' "$T/o" && [[ ! -s "$T/calls" ]]; then
  pass "9 signed in: the status check stops no seat and sends nothing"
else fail "9 signed in: $(cat "$T/o" "$T/e") calls: $(cat "$T/calls")"; fi

echo "---"
if (( fails == 0 )); then echo "ws-vendor-restart: all checks passed"; exit 0; fi
echo "ws-vendor-restart: $fails check(s) failed"; exit 1
