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
#   4. the box lock (login-check's tick.lock) held through the wait (the cnf's
#      resume_lock_wait_s): exit 75, not 0, the holder named, nothing
#      restarted; freed within the wait: the resume runs; the lock file not
#      openable, a wait that is no number: exit 75 (SPL-8361)
#   5. a second changed=1 run right after the first: every seat cools down,
#      nothing restarted (no restart storm)
#   6. DRY_RUN=1 plans per seat, touches nothing
#   7. a seat whose worktree is gone is never stopped (it could not resume)
#   8. a resumed seat parked on Claude's "This session belongs to another
#      account" dialog (the screen captured on a box 2026-12-15), both accounts
#      in the private overlay's claude_trusted_accounts: the cursor is moved to "Continue, and don't ask
#      again for A → B" (Down x3) and then Enter; its input box is drawn:
#      ready, failed=0, no report; another row order: Up; another letter case;
#      a cursor that does not move: never an Enter; the list in the cnf key
#   9. another known dialog after the resume (Settings Warning): not
#      answered, the seat failed and named, exit 1
#  10. the restore names no pane: failed, exit 1
#  11. a resumed seat with its input box drawn whose history quotes the
#      dialog's words (mid-line, and its option rows pasted): ready, no keys
#      sent (R7 c-208 W1, msg 81259d47); the WHOLE trusted dialog pasted: same
#  12. an account outside the list (as started, as logged in; a part of a
#      listed one; in another overlay section; no overlay; a malformed
#      overlay section; no cnf), accounts that cannot be read, a
#      wrapped option row: no keys, the seat failed, one blocker to the lease
#      holder that names the box and the agent; no output carries an account
#  13. a retry (AUTH_REPLICA_SINCE, cool-down 0) killed midway, as the cron's
#      time limit does, then tried again by the replicator's own _ar_retry: no
#      seat restarted twice, every seat reached (R7 c-298 W1); a claude started
#      after the new login is left alone, one from before it is not; a bad
#      parameter: exit 75
#  14. a seat parked on the dialog that this run did not resume (SPL-8461:
#      a hand restart; changed=0 with healthy seats, or changed=1 with the
#      seat left alone by its cool-down): both accounts trusted = the same
#      keys as case 8, nothing stopped or restored; an account outside the
#      list = no keys, failed, one blocker, and a second run sends no second
#      one, a new claude pid does; an Enter that leaves the dialog: failed,
#      reported; a quoted dialog above an input box: no keys; DRY_RUN=1: a
#      plan, no keys
#  15. a seat whose own gate runs (SPL-8862) is left until the gate ends: a
#      live gate slot (slot-*.who) or ticket (q-*) naming it, or a gate
#      process (do_check_pre_push) under its claude; changed=1: the others
#      resumed, exit 76 (the replicator keeps the resume pending), gated=1;
#      changed=0, a stuck seat with a gate: left, exit 0; changed=1, a
#      gated seat and another seat's restore exits 1: 76 wins over 1, the
#      failure named, resume.pending kept (R7 g-787 W1); a slot of a dead pid,
#      of another id (c-7020) or older than AUTH_REPLICA_GATE_MAX_AGE holds
#      nothing
#  16. the restore gets the real cause for the seat's restore note
#      (IDENTITY_RESTORE_CAUSE): a renewal, or the seat stuck on the login
#      screen; never empty (SPL-8862)
#   RED control: RESUME_RED=nogate replays "no gate check" (15 fails;
#   origin/master is the same), RESUME_RED=nocause a restore with no cause
#   (16 fails). RESUME_RED=nosince replays a retry that starts over (case 13
#   fails), RESUME_RED=all replays "restart every seat whatever"
#   (case 2 fails, 1 and 3 with it), RESUME_RED=nolock replays "no box lock"
#   (case 4 fails), RESUME_RED=noanswer leaves the dialog as is (8 fails),
#   RESUME_RED=loose replays the match on the quoted title (11 fails),
#   RESUME_RED=notrust answers whatever the accounts are (12 fails),
#   RESUME_RED=noparked replays "only the seats this run resumed" (14 fails;
#   origin/master before SPL-8461 is the same).
#------------------------------------------------------------------------------
set -uo pipefail
TEST_DIR=$(cd "$(dirname "$0")" && pwd)
source "$TEST_DIR/test-lib.inc.sh"
fails=0
export IN_ORC_RUN="spl-auth-replica-resume spl-agent-login-check spl-auth-replicator"

mkdir -p "$T/bin" "$T/panes" "$T/turn"
printf '#!/bin/sh\ncat "%s/panes/$1" 2>/dev/null\n' "$T" >"$T/bin/capture"
printf '#!/bin/sh\ncat "%s/turn/$1" 2>/dev/null || echo ok\n' "$T" >"$T/bin/turn"
printf '#!/bin/sh\necho "kill $*" >>"%s/calls"\n' "$T" >"$T/bin/kill"
# the restore: one line per id with the session its record names; the
# resumed pane (c-70N -> %1N) then shows $T/after/<id>, else an input box
cat >"$T/bin/restore" <<EOF_RESTORE
#!/bin/sh
for i in \$IDENTITY_RESTORE_IDS; do
  [ -f "$T/block/\$i" ] && { touch "$T/blocked"; while [ -f "$T/block/\$i" ]; do sleep 0.1; done; exit 1; }
  [ -f "$T/rfail/\$i" ] && { echo "restore-failed \$i" >>"$T/calls"; exit 1; }
  echo "restore \$i sid=\$(jq -r .session_id "$T/spool/agents/\$i.json") dry=\$DRY_RUN" >>"$T/calls"
  echo "\$i \${IDENTITY_RESTORE_CAUSE:-none}" >>"$T/causes"
  p="%1\${i#c-70}"
  if [ -f "$T/after/\$i" ]; then cp "$T/after/\$i" "$T/panes/\$p"; else cp "$T/box" "$T/panes/\$p"; fi
  [ -f "$T/nopane" ] && { echo "STARTED \$i: claude session s in /w"; continue; }
  echo "STARTED \$i: claude session s in /w [\$p]"
done
EOF_RESTORE
# send-keys: logged; an arrow moves the ❯ one row (not with $T/frozen),
# Enter shows the input box
cat >"$T/bin/keys" <<EOF_KEYS
#!/bin/sh
echo "keys \$1 \$2" >>"$T/calls"; f="$T/panes/\$1"
[ "\$2" = Enter ] && { [ -f "$T/enterstuck" ] || cp "$T/box" "\$f"; exit 0; }
[ -f "$T/frozen" ] && exit 0
d=1; [ "\$2" = Up ] && d=-1
awk -v d="\$d" '{ l[NR] = \$0 } /^  ❯ /{ c = NR } END { sub(/❯/, " ", l[c]); sub(/^   /, "  ❯", l[c + d]); for (i = 1; i <= NR; i++) print l[i] }' "\$f" >"\$f.n" && mv "\$f.n" "\$f"
EOF_KEYS
printf '#!/bin/sh\nprintf "%%s\\n" "send $*" >>"%s/sent"\n' "$T" >"$T/bin/send"
printf 'env:\n  box:\n    auth_replicator:\n      trusted_accounts: []\n' >"$T/cnf.yaml"
printf 'env:\n  box:\n    auth_replicator:\n      trusted_accounts:\n        - user1@example.com\n        - user2@example.com\n' >"$T/cnf-full.yaml"
printf 'box_pick:\n  - box1\nclaude_trusted_accounts:\n  - user1@example.com\n  - "user2@example.com"\ncustomer_strings:\n  - other@example.com\n' >"$T/overlay.yaml"
sed 's/^  - user1/ - user1/' "$T/overlay.yaml" >"$T/overlay-bad.yaml"
# dialog <started as> <logged in as>: the live screen under a resumed history
dialog() {
  printf 'old text: Please run /login\n▔▔▔▔▔▔▔▔▔▔▔▔\n  This session belongs to another account\n  Started as    %s\n  Logged in as  %s\n' "$1" "$2"
  printf '  ❯ Exit Claude Code\n    Change login\n    Copy to %s and continue\n' "$2"
  printf "    Continue, and don't ask again for %s → %s\n  enter to confirm · esc to exit\n\n" "$1" "$2"
}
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
  rm -rf "$T/spool" "$T/state" "$T/rfail" "$T/arst" "$T/calls" "$T/causes" "$T/slots" "$T/after" "$T/nopane" "$T/frozen" "$T/enterstuck" "$T/sent" "$T/panes/"* "$T/turn/"* "${T:?}/wt" "${T:?}/home"
  mkdir -p "$T/spool" "$T/state" "$T/after" "$T/slots"; touch "$T/calls" "$T/sent" "$T/causes"
  rec c-701; rec c-702; rec c-703
  printf 'c-701 999999701 %%11\nc-702 999999702 %%12\nc-703 999999703 %%13\n' >"$T/agents"
  for p in %11 %12 %13; do printf 'working on it\n  * Thinking (3s)\n' >"$T/panes/$p"; done
}
stuck() { printf 'old text\n%s\n' "$3" >"$T/panes/$1"; echo error >"$T/turn/$2"; }

run() {
  local sn="${RUN_SN:-do_spl_auth_replica_resume}"
  case "${RESUME_RED:-}" in
    all) sn='_lc_scan() { _lc_agents | sed "s/$/ login/"; }; _lc_stuck_now() { echo login; }; do_spl_auth_replica_resume' ;;
    nosince) sn="_arr_since() { return 1; }; $sn" ;;
    nolock) sn='flock() { return 0; }; do_spl_auth_replica_resume' ;;
    noanswer) sn='_arr_account() { return 1; }; do_spl_auth_replica_resume' ;;
    loose) sn='_arr_capture() { if _lc_capture "$1" | grep -q "belongs to another account"; then echo ARR-ACCOUNT-DIALOG; else _lc_capture "$1"; fi; }; do_spl_auth_replica_resume' ;;
    notrust) sn='_arr_trusted() { return 0; }; do_spl_auth_replica_resume' ;;
    noparked) sn="_arr_parked() { :; }; $sn" ;;
    nogate) sn="_arr_gate() { return 1; }; $sn" ;;
    nocause) sn="_arr_cause() { :; }; $sn" ;;
  esac
  SNIPPET="$sn" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" \
    LOGIN_STATE_DIR="$T/state" LOGIN_AGENTS_CMD="cat '$T/agents'" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$T/home" LOGIN_COOLDOWN_MIN=10 \
    AUTH_REPLICA_KEYS_CMD="$T/bin/keys" LOGIN_SEND="$T/bin/send" LOGIN_ALERT_TO=c-001 LOGIN_FROM=c-009 \
    AUTH_REPLICA_CNF="$T/cnf.yaml" AUTH_REPLICA_GATE_SLOT_DIR="$T/slots" SPL_PRIVATE_CNF="$T/overlay.yaml" AUTH_REPLICA_READY_WAIT=3 START_CHECK_POLL=0.1 "$@" 2>&1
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
hold() {
  touch "$T/state/tick.lock"
  flock -x "$T/state/tick.lock" -c "touch '$T/locked'; i=0; while [ ! -f '$T/release' ] && [ \$i -lt 600 ]; do sleep 0.1; i=\$((i + 1)); done" &
  hp=$!; wait_event 30 test -f "$T/locked"
}
free() { touch "$T/release"; wait "$hp"; rm -f "$T/locked" "$T/release"; }
# a process waits for the lock file (the kernel's lock table, "->")
waited() { grep -q -- "-> FLOCK .*:$(stat -c %i "$T/state/tick.lock") " /proc/locks; }
printf 'env:\n  box:\n    auth_replicator:\n      resume_lock_wait_s: 1\n' >"$T/cnf-wait.yaml"
reset; hold; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 AUTH_REPLICA_CNF="$T/cnf-wait.yaml")"; rc=$?; free
[[ $rc == 75 && ! -s "$T/calls" && "$out" == *"auth-replica-resume@box1: did NOT run, nothing restarted (exit 75): another tick holds"*"after a wait of 1 s (open in pid $hp flock"* ]] \
  && pass "4 the box lock held past the cnf's wait: exit 75, the holder named, nothing restarted" || { fail "4 lock held rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; hold; run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 AUTH_REPLICA_RESUME_LOCK_WAIT=60 >"$T/out4" & rp=$!
wait_event 20 waited; w=$?; free; wait "$rp"; rc=$?; out="$(cat "$T/out4")"
[[ $w == 0 && $rc == 0 && "$out" == *"changed=1 seats=3 stuck=0 stopped=3 restored=3 failed=0"* ]] \
  && pass "4 the box lock freed within the wait: the resume runs" || { fail "4 lock freed waited=$w rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; mkdir "$T/state/tick.lock"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 75 && ! -s "$T/calls" && "$out" == *"(exit 75): cannot open "*"tick.lock"* ]] \
  && pass "4 the lock file cannot be opened: exit 75, nothing restarted" || { fail "4 lock unopenable rc=$rc"; echo "$out"; cat "$T/calls"; }
bad=0; for v in 1m -1 1.5 '1 2'; do reset; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 AUTH_REPLICA_RESUME_LOCK_WAIT="$v")"; rc=$?
  [[ $rc == 75 && ! -s "$T/calls" && "$out" == *"must be whole seconds, got '$v'"* ]] || { bad=1; echo "  '$v' rc=$rc $out"; }; done
((bad == 0)) && pass "4 a wait that is no number: exit 75, nothing restarted" || fail "4 bad wait"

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
keys() { grep '^keys' "$T/calls" | cut -d' ' -f2- | tr '\n' '|'; }
reset; dialog user1@example.com user2@example.com >"$T/after/c-702"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(keys)" == "%12 Down|%12 Down|%12 Down|%12 Enter|" && "$out" == *"c-702: Claude's account dialog answered"* && ! -s "$T/sent" \
  && "$out" == *"c-702 ready: its input box is drawn in pane %12"* && "$out" == *"restored=3 failed=0"* && "$out" != *@example* ]] \
  && pass "8 both accounts trusted: Continue, and don't ask again, in code; the seat reaches its input box" || { fail "8 account dialog rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; { printf "  This session belongs to another account\n  Started as    User1@Example.com\n  Logged in as  user2@example.com\n    Exit Claude Code\n    Change login\n"
  printf "    Continue, and don't ask again for User1@Example.com → user2@example.com\n  ❯ Copy to user2@example.com and continue\n  enter to confirm · esc to exit\n"; } >"$T/after/c-701"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"
[[ "$(keys)" == "%11 Up|%11 Enter|" && "$out" == *"failed=0"* ]] \
  && pass "8 the option order is read from the screen (Up), the account in any letter case" || { fail "8 order"; echo "$out"; cat "$T/calls"; }
reset; touch "$T/frozen"; dialog user1@example.com user2@example.com >"$T/after/c-701"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 1 && "$(keys)" == "%11 Down|%11 Down|%11 Down|" && "$(grep -c . "$T/sent")" == 1 ]] \
  && pass "8 the cursor did not reach the option: no Enter, reported" || { fail "8 frozen rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; dialog user1@example.com user2@example.com >"$T/after/c-702"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 AUTH_REPLICA_CNF="$T/cnf-full.yaml" SPL_PRIVATE_CNF="$T/none.yaml")"; rc=$?
[[ $rc == 0 && "$(keys)" == "%12 Down|%12 Down|%12 Down|%12 Enter|" ]] \
  && pass "8 the cnf key is read too, with no overlay" || { fail "8 cnf key rc=$rc"; echo "$out"; cat "$T/calls"; }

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

reset; { dialog user1@example.com user2@example.com; cat "$T/box"; } | grep -v 'old text' >"$T/after/c-701"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && -z "$(keys)" && ! -s "$T/sent" && "$out" == *"c-701 ready: its input box is drawn in pane %11"* ]] \
  && pass "11 the whole trusted dialog pasted above a drawn input box: ready, no keys, no report" || { fail "11 whole dialog rc=$rc"; echo "$out"; cat "$T/calls"; }

# 12
no() { # <label> [VAR=value]: c-702's screen is in after/; no keys, one blocker
  local l="$1"; shift; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 "$@")"; rc=$?
  [[ $rc == 1 && -z "$(keys)" && "$out" == *"c-702: Claude's account dialog NOT answered"* && "$out" == *"restored=3 failed=1"* && "$(grep -c . "$T/sent")" == 1 ]] \
    && grep -q -- '--to c-001 --kind blocker .*auth-replica-resume@box1.*agent c-702 ' "$T/sent" && ! grep -qi '@example' "$T/sent" && [[ "${out,,}" != *@example* ]] \
    && pass "12 $l: no keys, one blocker with the box and the agent, no account in any output" || { fail "12 $l rc=$rc"; echo "$out"; cat "$T/calls" "$T/sent"; }
}
reset; dialog user1@example.com other@example.com >"$T/after/c-702"; no "logged in as an account outside the list"
reset; dialog other@example.com user2@example.com >"$T/after/c-702"; no "started as an account outside the list"
reset; dialog user1@example.com ser2@example.com >"$T/after/c-702"; no "a part of a listed account"
reset; dialog user1@example.com user2@exampleXcom >"$T/after/c-702"; no "a dot of a listed account is no wildcard"
reset; dialog user1@example.com user2@example.com >"$T/after/c-702"; no "no overlay on the box" SPL_PRIVATE_CNF="$T/none.yaml"
[[ "$out" == *"the owner's trusted list is empty or unreadable on this box"* ]] && pass "12 an empty list is named as such" || { fail "12 empty named"; echo "$out"; }
reset; dialog user1@example.com user2@example.com >"$T/after/c-702"; no "a malformed overlay section" SPL_PRIVATE_CNF="$T/overlay-bad.yaml"
reset; dialog user1@example.com user2@example.com >"$T/after/c-702"; no "no cnf file" AUTH_REPLICA_CNF="$T/none.yaml"
reset; dialog user1@example.com user2@example.com | grep -v 'Logged in as' >"$T/after/c-702"; no "an account that cannot be read"
reset; dialog user1@example.com user2@example.com | sed 's/ → user2.*/ →\n  user2@example.com/' >"$T/after/c-702"; no "the option row wrapped"

# 13: the tick runs in its own process group, killed whole, as timeout does
reset; mkdir -p "$T/block" "$T/arst"; touch "$T/block/c-702"; date +%s >"$T/arst/resume.pending"; at="$(cat "$T/arst/resume.pending")"
tick13() { RUN_SN='_ar_retry' run DRY_RUN=0 LOGIN_COOLDOWN_MIN=0 AUTH_REPLICA_STATE_DIR="$T/arst"; }
set -m; tick13 >"$T/out13" 2>&1 & pg=$!; set +m
wait_event 60 test -f "$T/blocked"; kill -9 -- "-$pg"; wait "$pg" 2>/dev/null; rm -f "$T/block/c-702"
k1="$(grep -c '^restore' "$T/calls")"; p1="$(cat "$T/arst/resume.pending" 2>/dev/null)"
out="$(tick13)"; n3="$(for i in 1 2 3; do grep -c "^restore c-70$i " "$T/calls"; done | paste -sd,)"
[[ "$k1" == 1 && "$p1" == "$at" && "$n3" == 1,1,1 && "$out" == *"c-701 left alone: already restored since the new login"* && ! -e "$T/arst/resume.pending" ]] \
  && pass "13 a retry killed midway goes on where it stopped: no seat restarted twice, all reached" || { fail "13 killed retry k1=$k1 mark=$p1/$at restores=$n3"; echo "$out"; cat "$T/calls"; }
# 13 the claude's own start time, a live process of this test
reset; sleep 300 & lp=$!; printf 'c-701 %s %%11\n' "$lp" >"$T/agents"; now="$(date +%s)"
o1="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=1 LOGIN_COOLDOWN_MIN=0 AUTH_REPLICA_SINCE=$((now - 60)))"
o2="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=1 LOGIN_COOLDOWN_MIN=0 AUTH_REPLICA_SINCE=$((now + 600)))"; kill "$lp"; wait "$lp" 2>/dev/null
[[ "$o1" == *"c-701 left alone: its claude started after the new login"* && "$o1" != *PLAN* && "$o2" == *"PLAN stop c-701"* ]] \
  && pass "13 a claude started after the new login is left alone, one from before it is restarted" || { fail "13 start time"; echo "$o1"; echo "$o2"; }
bad=0; for v in AUTH_REPLICA_SINCE=x LOGIN_STOP_WAIT=1s AUTH_REPLICA_CHANGED=2; do reset; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 "$v")"; rc=$?
  [[ $rc == 75 && ! -s "$T/calls" && "$out" == *"did NOT run, nothing restarted (exit 75)"* ]] || { bad=1; echo "  $v rc=$rc $out"; }; done
((bad == 0)) && pass "13 a bad parameter: exit 75, nothing restarted" || fail "13 bad parameter"

# 14: c-702 (pane %12) is parked on the dialog; no run resumed it
reset; dialog user1@example.com user2@example.com >"$T/panes/%12"
out="$(run AUTH_REPLICA_CHANGED=0 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(keys)" == "%12 Down|%12 Down|%12 Down|%12 Enter|" && ! "$(grep -E '^(kill|restore)' "$T/calls")" && ! -s "$T/sent" \
  && "$out" == *"c-702: parked on Claude's account dialog (pane %12), answered"* && "$out" == *"stopped=0 restored=0 failed=0 parked=1"* && "$out" != *@example* ]] \
  && pass "14 a seat parked by a hand restart, both accounts trusted: answered, nothing stopped or restored" || { fail "14 parked trusted rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 >/dev/null; : >"$T/calls"; dialog user1@example.com user2@example.com >"$T/panes/%11"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(keys)" == "%11 Down|%11 Down|%11 Down|%11 Enter|" && ! "$(grep '^restore' "$T/calls")" && "$out" == *"c-701 left alone: restored by this check"* && "$out" == *"parked=1"* ]] \
  && pass "14 changed=1, a seat left alone by its cool-down and parked: answered" || { fail "14 parked cooling rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; dialog user1@example.com other@example.com >"$T/panes/%13"
o1="$(run DRY_RUN=0)"; r1=$?; o2="$(run DRY_RUN=0)"; r2=$?; s2="$(grep -c . "$T/sent")"
sed -i 's/^c-703 999999703/c-703 999999713/' "$T/agents"; o3="$(run DRY_RUN=0)"; s3="$(grep -c . "$T/sent")"
[[ $r1 == 1 && $r2 == 1 && -z "$(keys)" && "$s2" == 1 && "$s3" == 2 && "$o1" == *"c-703: Claude's account dialog NOT answered: an account in it is not on the owner's trusted list"* \
  && "$o2" == *"c-703: the blocker about its account dialog was sent before; not again"* && "$o2" == *"failed=1 parked=1"* ]] \
  && grep -q -- '--to c-001 --kind blocker .*auth-replica-resume@box1.*agent c-703 ' "$T/sent" && ! grep -qi '@example' "$T/sent" && [[ "${o1,,}${o2,,}${o3,,}" != *@example* ]] \
  && pass "14 parked under an account outside the list: no keys, failed, one blocker per seat and claude pid" || { fail "14 parked untrusted r1=$r1 r2=$r2 sent=$s2/$s3"; echo "$o1"; echo "$o2"; cat "$T/calls" "$T/sent"; }
reset; touch "$T/enterstuck"; dialog user1@example.com user2@example.com >"$T/panes/%12"; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 1 && "$(keys)" == "%12 Down|%12 Down|%12 Down|%12 Enter|" && "$(grep -c . "$T/sent")" == 1 && "$out" == *"c-702 stays parked on Claude's account dialog"* ]] \
  && pass "14 an Enter that leaves the dialog on the screen: failed, reported" || { fail "14 enter stuck rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; { dialog user1@example.com user2@example.com; cat "$T/box"; } >"$T/panes/%12"; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 0 && -z "$(keys)" && ! -s "$T/sent" && "$out" == *"parked=0"* ]] \
  && pass "14 the dialog quoted above a drawn input box: not parked, no keys" || { fail "14 quoted rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; dialog user1@example.com user2@example.com >"$T/panes/%12"; out="$(run DRY_RUN=1)"
[[ ! -s "$T/calls" && ! -s "$T/sent" && "$out" == *"PLAN answer Claude's account dialog c-702 is parked on (pane %12)"* && "$out" == *"parked=1 gated=0 (DRY_RUN)"* ]] \
  && pass "14 DRY_RUN=1: the parked seat planned, no keys" || { fail "14 dry"; echo "$out"; cat "$T/calls"; }

# 15: gates. pstart <pid> = its start as gate-slot.func.sh writes it
pstart() { awk '{sub(/^.*\) /, ""); print $20}' "/proc/$1/stat"; }
sleep 300 & gp=$!
reset; printf '%s %s %s c-702 2026-12-21T00:00:00Z pre-push orc c-702\n' "$gp" "$(pstart "$gp")" "$(id -un)" >"$T/slots/slot-1.who"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 76 && "$(grep '^restore' "$T/calls" | cut -d' ' -f2 | paste -sd,)" == c-701,c-703 && ! "$(grep '999999702\|%12' "$T/calls")" \
  && "$out" == *"c-702 left alone until its gate ends: gate slot-1.who (pid $gp,"* && "$out" == *"restored=2 failed=0 parked=0 gated=1"* ]] \
  && pass "15 a seat holding a gate slot: left until the gate ends, the others resumed, exit 76" || { fail "15 slot rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; printf '%s %s - pre-push api c-703\n' "$gp" "$(pstart "$gp")" >"$T/slots/q-17"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 76 && "$(grep '^restore' "$T/calls" | cut -d' ' -f2 | paste -sd,)" == c-701,c-702 && "$out" == *"c-703 left alone until its gate ends: gate q-17"* ]] \
  && pass "15 a seat waiting for a gate slot (ticket, agent read from the label): left" || { fail "15 ticket rc=$rc"; echo "$out"; cat "$T/calls"; }
# a gate process under the seat's claude (a live parent with the gate as its child)
bash -c 'bash -c "exec -a \"bash ./run -a do_check_pre_push\" sleep 300" & wait' & cp=$!
wait_event 20 pgrep -P "$cp" >/dev/null
reset; printf 'c-701 %s %%11\nc-702 999999702 %%12\nc-703 999999703 %%13\n' "$cp" >"$T/agents"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 LOGIN_COOLDOWN_MIN=0)"; rc=$?
[[ $rc == 76 && "$(grep '^restore' "$T/calls" | cut -d' ' -f2 | paste -sd,)" == c-702,c-703 && "$out" == *"c-701 left alone until its gate ends: pid "*"do_check_pre_push"* ]] \
  && pass "15 a gate process under the seat's claude: left until it ends" || { fail "15 process rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; printf 'c-701 %s %%11\nc-702 999999702 %%12\nc-703 999999703 %%13\n' "$cp" >"$T/agents"; stuck %11 "$cp" 'Login expired · Please run /login'
out="$(run DRY_RUN=0 LOGIN_COOLDOWN_MIN=0)"; rc=$?
[[ $rc == 0 && ! "$(grep '^restore' "$T/calls")" && "$out" == *"c-701 left alone until its gate ends"* && "$out" == *"gated=1"* ]] \
  && pass "15 changed=0, a stuck seat with a gate: left, exit 0" || { fail "15 stuck gated rc=$rc"; echo "$out"; cat "$T/calls"; }
kp="$(pgrep -P "$cp")"; kill "$kp" "$cp" 2>/dev/null; wait "$cp" 2>/dev/null
# a renewal that leaves a gated seat AND fails another seat's restore: 76 wins
# over the seat-failure 1, so _ar_settle keeps resume.pending (R7 g-787 W1)
reset; mkdir -p "$T/rfail" "$T/arst"; touch "$T/rfail/c-701"; echo 1 >"$T/arst/resume.pending"
printf '%s %s %s c-702 2026-12-21T00:00:00Z pre-push orc c-702\n' "$gp" "$(pstart "$gp")" "$(id -un)" >"$T/slots/slot-1.who"
out="$(RUN_SN='do_spl_auth_replica_resume; r=$?; _ar_settle "'"$T/arst"'" "$r" 1; echo "RC=$r"; exit "$r"' run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?
[[ $rc == 76 && "$out" == *"RC=76"* && -e "$T/arst/resume.pending" && "$(grep -c '^restore-failed c-701' "$T/calls")" == 1 \
  && "$out" == *"c-702 left alone until its gate ends: gate slot-1.who"* && "$out" == *"the resume of c-701 did not start it in a pane (exit 1)"* && "$out" == *"failed=1 parked=0 gated=1"* ]] \
  && pass "15 a gated seat plus a failed restore: exit 76, the failure named, resume.pending kept" || { fail "15 gated+failed rc=$rc pending=$(cat "$T/arst/resume.pending" 2>/dev/null || echo gone)"; echo "$out"; cat "$T/calls"; }
bad=0
for v in dead other old; do reset
  case $v in
    dead) printf '999999 1 %s c-702 x pre-push\n' "$(id -un)" >"$T/slots/slot-1.who"; ex=() ;;
    other) printf '%s %s %s c-7020 x pre-push\n' "$gp" "$(pstart "$gp")" "$(id -un)" >"$T/slots/slot-1.who"; ex=() ;;
    old) printf '%s %s %s c-702 x pre-push\n' "$gp" "$(pstart "$gp")" "$(id -un)" >"$T/slots/slot-1.who"; ex=(AUTH_REPLICA_GATE_MAX_AGE=0) ;;
  esac
  out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 "${ex[@]}")"; rc=$?
  [[ $rc == 0 && "$(grep -c '^restore' "$T/calls")" == 3 && "$out" == *"gated=0"* ]] || { bad=1; echo "  $v rc=$rc"; echo "$out"; }
done
kill "$gp" 2>/dev/null; wait "$gp" 2>/dev/null
((bad == 0)) && pass "15 a slot of a dead pid, of another id (c-7020) or past the cap holds nothing" || fail "15 no gate"

# 16: the cause reaches the restore
reset; run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 >/dev/null
c1="$(grep '^c-701 ' "$T/causes")"
reset; stuck %12 999999702 'Login expired · Please run /login'; run DRY_RUN=0 >/dev/null; c2="$(grep '^c-702 ' "$T/causes")"
[[ "$c1" == "c-701 the Auth Replicator, which resumed every claude seat of the box after a login renewal" \
  && "$c2" == "c-702 the Auth Replicator's resume of this seat, stuck on the login screen" ]] \
  && pass "16 the restore gets the real cause: a renewal, or the seat stuck on the login screen" || fail "16 cause '$c1' '$c2'"

echo "=== spl-auth-replica-resume${RESUME_RED:+ (RED control $RESUME_RED)}: $fails failure(s) ==="
((fails == 0))
