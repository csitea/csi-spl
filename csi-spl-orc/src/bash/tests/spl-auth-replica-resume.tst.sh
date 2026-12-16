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
#   RED control: RESUME_RED=all replays "restart every seat whatever"
#   (case 2 fails, 1 and 3 with it), RESUME_RED=nolock replays "no box lock"
#   (case 4 fails).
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
# the restore: one line per id with the session its record names
printf '#!/bin/sh\nfor i in $IDENTITY_RESTORE_IDS; do\n  echo "restore $i sid=$(jq -r .session_id "%s/spool/agents/$i.json") dry=$DRY_RUN" >>"%s/calls"\n  echo "STARTED $i: claude session s in /w"\ndone\n' "$T" "$T" >"$T/bin/restore"
chmod +x "$T/bin/"*

rec() {
  local wt="$T/wt/$1" slug
  mkdir -p "$wt" "$T/spool/agents"
  slug="$(printf '%s' "$wt" | sed 's/[^A-Za-z0-9]/-/g')"
  mkdir -p "$T/home/.claude/projects/$slug"; touch "$T/home/.claude/projects/$slug/s-$1.jsonl"
  printf '{\n "id": "%s",\n "kind": "claude",\n "session_id": "s-%s",\n "worktree": "%s"\n}\n' "$1" "$1" "$wt" >"$T/spool/agents/$1.json"
}
reset() {
  rm -rf "$T/spool" "$T/state" "$T/calls" "$T/panes/"* "$T/turn/"* "${T:?}/wt" "${T:?}/home"
  mkdir -p "$T/spool" "$T/state"; touch "$T/calls"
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
  esac
  SNIPPET="$sn" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" \
    LOGIN_STATE_DIR="$T/state" LOGIN_AGENTS_CMD="cat '$T/agents'" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$T/home" LOGIN_COOLDOWN_MIN=10 "$@" 2>&1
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

echo "=== spl-auth-replica-resume${RESUME_RED:+ (RED control $RESUME_RED)}: $fails failure(s) ==="
((fails == 0))
