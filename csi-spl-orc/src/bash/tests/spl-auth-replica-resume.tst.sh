#!/usr/bin/env bash
#------------------------------------------------------------------------------
# Purpose: do_spl_auth_replica_resume (SPL-8156, spec 058 auth-replicator.md
# section 2.7), the Auth Replicator's resume of the box's claude seats, on a
# temp root: fixture identity records, panes and transcripts; the kill, the
# restore (do_spl_agent_identity_restore) and the pane reads are stubbed;
# every call lands in $T/calls.
#   1. changed=1: the restart list is every running claude seat, each with
#      ITS OWN session (the restore stub reads the session from the seat's
#      record): pane + own pid stopped, then one restore per id
#   2. changed=0, every seat healthy: nothing stopped, nothing restored
#   3. changed=0, one seat on the login screen (footer + API-error
#      transcript): only that seat restarted; one on the limit screen too
#   4. the box lock (login-check's tick.lock) held: skipped, nothing
#      restarted
#   5. a second changed=1 run right after the first: every seat cools down,
#      nothing restarted (no restart storm)
#   6. DRY_RUN=1 plans per seat, touches nothing
#   7. a seat whose worktree is gone is never stopped (it could not resume)
#   8. a resumed seat parked on Claude's "This session belongs to another
#      account" dialog (deb drill 2026-12-16): the cursor is moved to
#      "Continue, and don't ask again" (Down x3 from option 1) + Enter in
#      code (owner c38f0819), then its input box is drawn: ready, failed=0;
#      the cursor below the option (another order): Up
#   9. another known dialog after the resume (Settings Warning): not
#      answered, the seat failed and named, exit 1
#  10. the restore names no pane: failed, exit 1
#  11. a resumed seat with its input box drawn whose history quotes the
#      dialog's words (mid-line, and its option rows pasted): ready, no keys
#      sent (R7 c-208 W1, msg 81259d47)
#   RED control: RESUME_RED=all replays "restart every seat whatever"
#   (case 2 fails, 1 and 3 with it), RESUME_RED=nolock replays "no box lock"
#   (case 4 fails), RESUME_RED=noanswer leaves the dialog as is (8 fails),
#   RESUME_RED=loose replays the unanchored "either phrase" match (11 fails).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replica-resume spl-agent-login-check"

mkdir -p "$T/bin" "$T/panes" "$T/turn"
printf '#!/bin/sh\ncat "%s/panes/$1" 2>/dev/null\n' "$T" >"$T/bin/capture"
printf '#!/bin/sh\ncat "%s/turn/$1" 2>/dev/null || echo ok\n' "$T" >"$T/bin/turn"
printf '#!/bin/sh\necho "kill $*" >>"%s/calls"\n' "$T" >"$T/bin/kill"
# the restore: one line per id with the session its record names; the
# resumed pane (c-70N -> %1N) then shows $T/after/<id>, else an input box
cat >"$T/bin/restore" <<EOF_RESTORE
#!/bin/sh
for i in \$IDENTITY_RESTORE_IDS; do
  echo "restore \$i sid=\$(jq -r .session_id "$T/spool/agents/\$i.json") dry=\$DRY_RUN" >>"$T/calls"
  p="%1\${i#c-70}"
  if [ -f "$T/after/\$i" ]; then cp "$T/after/\$i" "$T/panes/\$p"; else cp "$T/box" "$T/panes/\$p"; fi
  [ -f "$T/nopane" ] && { echo "STARTED \$i: claude session s in /w"; continue; }
  echo "STARTED \$i: claude session s in /w [\$p]"
done
EOF_RESTORE
# send-keys: logged; the pane then shows the input box
printf '#!/bin/sh\np="$1"; shift\necho "keys $p $*" >>"%s/calls"\ncp "%s/box" "%s/panes/$p"\n' "$T" "$T" "$T" >"$T/bin/keys"
printf 'resumed history\n────────────────\n❯ \n────────────────\n  ? for shortcuts\n' >"$T/box"
chmod +x "$T/bin/"*

rec() {
  local wt="$T/wt/$1" slug
  mkdir -p "$wt" "$T/spool/agents"
  slug="$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$T/home/.claude/projects/$slug"; touch "$T/home/.claude/projects/$slug/s-$1.jsonl"
  printf '{\n "id": "%s",\n "kind": "claude",\n "session_id": "s-%s",\n "worktree": "%s"\n}\n' "$1" "$1" "$wt" >"$T/spool/agents/$1.json"
}
reset() {
  rm -rf "$T/spool" "$T/state" "$T/calls" "$T/after" "$T/nopane" "$T/panes/"* "$T/turn/"* "${T:?}/wt" "${T:?}/home"
  mkdir -p "$T/spool" "$T/state" "$T/after"; touch "$T/calls"
  rec c-701; rec c-702; rec c-703
  printf 'c-701 999999701 %%11\nc-702 999999702 %%12\nc-703 999999703 %%13\n' >"$T/agents"
  for p in %11 %12 %13; do printf 'working on it\n  * Thinking (3s)\n' >"$T/panes/$p"; done
}
stuck() { printf 'old text\n%s\n' "$3" >"$T/panes/$1"; echo error >"$T/turn/$2"; }

run() {
  local sn='do_spl_auth_replica_resume'
  case "${RESUME_RED:-}" in
    all) sn='_lc_scan() { _lc_agents | sed "s/$/ login/"; }; _lc_stuck_now() { echo login; }; do_spl_auth_replica_resume' ;;
    nolock) sn='flock() { return 0; }; do_spl_auth_replica_resume' ;;
    noanswer) sn='_arr_continue() { return 1; }; do_spl_auth_replica_resume' ;;
    loose) sn='_ARR_ACCOUNT_DIALOG_RE="This session belongs to another account|Continue, and don.t ask again"; do_spl_auth_replica_resume' ;;
  esac
  SNIPPET="$sn" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" \
    LOGIN_STATE_DIR="$T/state" LOGIN_AGENTS_CMD="cat '$T/agents'" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$T/home" LOGIN_COOLDOWN_MIN=10 \
    AUTH_REPLICA_KEYS_CMD="$T/bin/keys" AUTH_REPLICA_READY_WAIT=3 START_CHECK_POLL=0.1 "$@" 2>&1
}
n() { grep -c "$1" "$T/calls"; }

# 1
reset; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(grep '^restore' "$T/calls" | tr '\n' '|')" == "restore c-701 sid=s-c-701 dry=0|restore c-702 sid=s-c-702 dry=0|restore c-703 sid=s-c-703 dry=0|" ]] \
  && [[ "$(n '^kill pane')" == 3 && "$(n '^kill TERM 99999970[123]$')" == 3 ]] && [[ "$out" == *"changed=1 seats=3 stuck=0 stopped=3 restored=3 failed=0"* ]] \
  && pass "1 changed login: every running claude seat stopped and resumed with its own session" || { fail "1 changed rc=$rc"; echo "$out"; cat "$T/calls"; }

# 2
reset; out="$(run AUTH_REPLICA_CHANGED=0 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"changed=0 seats=3 stuck=0 stopped=0 restored=0 failed=0"* ]] \
  && pass "2 unchanged login, healthy seats: nothing restarted" || { fail "2 healthy rc=$rc"; echo "$out"; cat "$T/calls"; }

# 3
reset; stuck %12 999999702 'Login expired · Please run /login'
out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(grep -E '^(kill|restore)' "$T/calls" | tr '\n' '|')" == "kill pane %12|kill TERM 999999702|restore c-702 sid=s-c-702 dry=0|" ]] \
  && [[ "$out" == *"stuck=1 stopped=1 restored=1"* ]] && pass "3 a seat on the login screen: only it restarted, its own session" || { fail "3 stuck login rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; stuck %13 999999703 "You've hit your limit · resets 3pm"
out="$(run DRY_RUN=0)"
[[ "$(grep '^restore' "$T/calls")" == "restore c-703 sid=s-c-703 dry=0" ]] && pass "3 a seat on the limit screen: only it restarted" || { fail "3 stuck limit"; echo "$out"; cat "$T/calls"; }

# 4: a holder takes the lock and keeps it until $T/release (a fixture wait)
reset; touch "$T/state/tick.lock"
flock -x "$T/state/tick.lock" -c "touch '$T/locked'; i=0; while [ ! -f '$T/release' ] && [ \$i -lt 300 ]; do sleep 0.1; i=\$((i + 1)); done" &
hp=$!
source "$TEST_DIR/wait-event.inc.sh"
wait_event 30 test -f "$T/locked"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
touch "$T/release"; wait "$hp"; rm -f "$T/locked" "$T/release"
[[ $rc == 0 && ! -s "$T/calls" && "$out" == *"another tick holds"*"skipped, nothing restarted"* ]] \
  && pass "4 the box lock held: skipped, nothing restarted" || { fail "4 lock rc=$rc"; echo "$out"; cat "$T/calls"; }

# 5
reset; run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 >/dev/null; : >"$T/calls"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"
[[ ! -s "$T/calls" && "$(grep -c 'left alone: restored by this check' <<<"$out")" == 3 ]] \
  && pass "5 a second changed run inside the cool-down: nothing restarted (no storm)" || { fail "5 cool-down"; echo "$out"; cat "$T/calls"; }

# 6
reset; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=1)"
[[ ! -s "$T/calls" && "$(grep -c 'PLAN stop c-70[123] .*resume its own session' <<<"$out")" == 3 && "$out" == *"(DRY_RUN)" ]] \
  && pass "6 DRY_RUN=1 plans per seat, touches nothing" || { fail "6 dry"; echo "$out"; cat "$T/calls"; }

# 7
reset; rm -rf "$T/wt/c-702"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"
[[ "$(grep -c '^restore' "$T/calls")" == 2 ]] && ! grep -q '999999702\|%12' "$T/calls" && [[ "$out" == *"c-702 (changed) cannot be restored: its worktree"* ]] \
  && pass "7 a seat that could not resume is never stopped" || { fail "7 not restorable"; echo "$out"; cat "$T/calls"; }

# 8
reset; printf 'This session belongs to another account\nStarted as acct-aaaa1111\nLogged in as acct-bbbb2222\n❯ 1. Exit\n  2. Change login\n  3. Copy and continue\n  4. Continue, and don'"'"'t ask again\n' >"$T/after/c-702"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(grep '^keys' "$T/calls")" == "keys %12 Down Down Down Enter" && "$out" == *"c-702: Claude's account dialog answered"* \
  && "$out" == *"c-702 ready: its input box is drawn in pane %12"* && "$out" == *"restored=3 failed=0"* ]] \
  && pass "8 the account dialog after a resume: Continue, and don't ask again, in code; the seat reaches its input box" || { fail "8 account dialog rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; printf 'This session belongs to another account\n  Exit\n  Change login\n  Continue, and don'"'"'t ask again\n❯ Copy and continue\n' >"$T/after/c-701"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"
[[ "$(grep '^keys' "$T/calls")" == "keys %11 Up Enter" && "$out" == *"failed=0"* ]] \
  && pass "8 the option order is read from the screen: the cursor below it goes Up" || { fail "8 order"; echo "$out"; cat "$T/calls"; }

# 9
reset; printf '  Settings Warning\n❯ 1. Continue\n  2. Exit and fix manually\n' >"$T/after/c-703"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 1 && ! "$(grep '^keys' "$T/calls")" && "$out" == *"c-703 NOT ready after its resume (pane %13): Settings Warning"* && "$out" == *"restored=3 failed=1"* ]] \
  && pass "9 another known dialog after a resume: not answered, the seat failed and named" || { fail "9 other dialog rc=$rc"; echo "$out"; cat "$T/calls"; }

# 10
reset; touch "$T/nopane"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 1 && "$out" == *"the resume of c-701 did not start it in a pane"* && "$out" == *"restored=0 failed=3"* ]] \
  && pass "10 a restore that names no pane: failed" || { fail "10 no pane rc=$rc"; echo "$out"; }

# 11
reset; { printf 'owner picks Continue, and don'"'"'t ask again\nc-144 was parked on: This session belongs to another account\n❯ 1. Exit\n  2. Continue, and don'"'"'t ask again\n'; cat "$T/box"; } >"$T/after/c-701"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && ! "$(grep '^keys' "$T/calls")" && "$out" == *"c-701 ready: its input box is drawn in pane %11"* && "$out" == *"restored=3 failed=0"* ]] \
  && pass "11 the dialog's words quoted in a ready seat's history: ready, no keys sent" || { fail "11 quoted words rc=$rc"; echo "$out"; cat "$T/calls"; }

echo "=== spl-auth-replica-resume${RESUME_RED:+ (RED control $RESUME_RED)}: $fails failure(s) ==="
((fails == 0))
