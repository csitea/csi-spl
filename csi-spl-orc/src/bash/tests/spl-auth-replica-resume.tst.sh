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
#      overlay section), accounts that cannot be read, a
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
#  15. the checker claude cut off at its time limit (timeout, the whole
#      process group) between a seat's stop and its restore (SPL-8361 N3):
#      the stopped seat, gone from the box's list, is brought back by the
#      shell resume that follows; no seat stopped or restored twice
#  16. the box user's tmux socket (SPL-9302), a real scratch tmux server and
#      no SPOOL_TMUX_SOCKET in the environment: the socket of the box config is
#      read and its seat found, also from the replicator's retry; no server on
#      the socket, no socket named (the default has none), 0 panes: exit 75,
#      "did NOT run", and the pending resume stays pending
#  17. Claude's second screen, "Continue this session as ...?", the cursor on
#      "Go Back" (SPL-9302, as captured on a box 2026-12-23): after the first
#      one (resumed, parked, drawn late) or alone, both accounts trusted: Up,
#      Enter, the input box; an account outside the list, one that cannot be
#      read, a text that contradicts the title, an unknown footer or option
#      row: no keys on it, failed, one blocker; an Enter that leaves it:
#      failed; quoted above an input box: nothing
#  18. the review of case 16 and 17's first form (SPL-9302): a socket in the
#      environment wins over the box config's, a ~/ value is expanded; the
#      accounts, rows and footer of the second screen come from one block, so
#      a trusted screen quoted above another one or above another dialog sends
#      no Enter; a parked seat that was answered and draws its input box is
#      ready whatever old login or limit line stands above the box, not when
#      the footer below the box says "Not logged in"; a half drawn screen is
#      read again; at most 3 answers; a seat stopped by a cut-off run that was
#      the only pane is brought back with no tmux server
#  19. SPL-9904: a stopped seat whose restore fails is tried again by each next
#      tick (_ar_retry), 3 times in all, then ONE note and no more tries; a
#      note that is not sent is sent by the next tick; a held seat is not
#      started; one the watchdog brought back is neither started nor reported.
#      Red on master: no second try, no note
#  20. SPL-8862: a seat whose own check runs is not stopped: a gate slot or a
#      ticket that names it, a check under its claude; the others are resumed,
#      exit 76, also when another seat failed; still so after a second renewal
#      and for a seat stuck on a dead login; the tick after the check's end
#      resumes it once. A slot of a reused pid, of another id or a check past
#      the age limit holds nothing. Red on master: every one is stopped
#   RED control: RESUME_RED=nogate replays "no check is looked for" (20 fails),
#   RESUME_RED=nosince replays a retry that starts over (case 13
#   fails), RESUME_RED=all replays "restart every seat whatever"
#   (case 2 fails, 1 and 3 with it), RESUME_RED=nolock replays "no box lock"
#   (case 4 fails), RESUME_RED=noanswer leaves the dialog as is (8 fails),
#   RESUME_RED=loose replays the match on the quoted title (11 fails),
#   RESUME_RED=notrust answers whatever the accounts are (12 fails),
#   RESUME_RED=noparked replays "only the seats this run resumed" (14 fails;
#   origin/master before SPL-8461 is the same), RESUME_RED=nostopped replays
#   "a seat stopped by a cut-off run is forgotten" (15 fails; origin/master
#   before SPL-8361 N3 is the same), RESUME_RED=nosocket replays "tmux at the
#   caller's own socket, its error dropped" (16 fails), RESUME_RED=noscreen2
#   replays "only the first screen is known" (17 fails).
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
  echo "restore \$i sid=\$(jq -r .session_id "$T/spool/agents/\$i.json") dry=\$DRY_RUN" >>"$T/calls"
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
if [ "\$2" = Enter ]; then
  [ -f "$T/enterstuck" ] && exit 0
  if [ -f "$T/second" ] && grep -q "belongs to another account" "\$f"; then
    [ -f "$T/late" ] && { printf 'loading\n' >"\$f"; (sleep 1; cp "$T/second" "\$f") >/dev/null 2>&1 & exit 0; }
    cp "$T/second" "\$f"
  elif [ -f "$T/loop" ]; then cp "$T/loop" "\$f"
  elif [ ! -f "$T/stuck2" ]; then cp "$T/box" "\$f"; fi
  exit 0
fi
[ -f "$T/frozen" ] && exit 0
d=1; [ "\$2" = Up ] && d=-1
awk -v d="\$d" '{ l[NR] = \$0 } /^  ❯ /{ c = NR } END { sub(/❯/, " ", l[c]); sub(/^   /, "  ❯", l[c + d]); for (i = 1; i <= NR; i++) print l[i] }' "\$f" >"\$f.n" && mv "\$f.n" "\$f"
EOF_KEYS
printf '#!/bin/sh\nprintf "%%s\\n" "send $*" >>"%s/sent"\n' "$T" >"$T/bin/send"
REG='    agent_cred_sync: {claude: {main: {files: [x], replicate: true, resume: true}}}\n' # the registry (SPL-10220)
printf "env:\n  box:\n$REG    auth_replicator:\n      trusted_accounts: []\n" >"$T/cnf.yaml"
printf "env:\n  box:\n$REG    auth_replicator:\n      trusted_accounts:\n        - user1@example.com\n        - user2@example.com\n" >"$T/cnf-full.yaml"
printf 'box_pick:\n  - box1\nclaude_trusted_accounts:\n  - user1@example.com\n  - "user2@example.com"\ncustomer_strings:\n  - other@example.com\n' >"$T/overlay.yaml"
sed 's/^  - user1/ - user1/' "$T/overlay.yaml" >"$T/overlay-bad.yaml"
# dialog <started as> <logged in as>: the live screen under a resumed history
dialog() {
  printf 'old text: Please run /login\n▔▔▔▔▔▔▔▔▔▔▔▔\n  This session belongs to another account\n  Started as    %s\n  Logged in as  %s\n' "$1" "$2"
  printf '  ❯ Exit Claude Code\n    Change login\n    Copy to %s and continue\n' "$2"
  printf "    Continue, and don't ask again for %s → %s\n  enter to confirm · esc to exit\n\n" "$1" "$2"
}
# second <started as> <logged in as>: the second screen as captured on a box
# 2026-12-23, its text wrapped inside the sentence that names both accounts
second() {
  printf 'old text\n Background update waiting while this panel is open\n▔▔▔▔▔▔▔▔▔▔▔▔\n  Continue this session as %s?\n' "$2"
  printf "  Continuing this conversation in a new account shares its history, including the files that Claude read, with that account. You won't\n"
  printf "  be asked again about sessions started as %s while you're\n  logged in as %s.\n    Continue\n  ❯ Go Back\n  enter to confirm · esc to cancel\n\n" "$1" "$2"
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
  rm -rf "$T/spool" "$T/state" "$T/calls" "$T/after" "$T/nopane" "$T/frozen" "$T/enterstuck" "$T/second" "$T/late" "$T/stuck2" "$T/loop" "$T/sent" "$T/panes/"* "$T/turn/"* "${T:?}/wt" "${T:?}/home"
  mkdir -p "$T/spool" "$T/state" "$T/after"; touch "$T/calls" "$T/sent"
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
    nosocket) sn="_arr_socket() { :; }; _arr_no_panes() { return 1; }; $sn" ;;
    noscreen2) sn="eval \"\$(declare -f _arr_dialog | sed 's/Continue this session as/NO SUCH TITLE/g')\"; $sn" ;;
    nogate) sn="_arr_gate() { return 1; }; $sn" ;;
    nostopped) sn="_arr_stopped() { :; }; $sn" ;;
  esac
  SNIPPET="$sn" in_orc SPOOL_ROOT="$T/spool" SPOOL_BOX_ENV="$T/spool/box.env" SPOOL_BOX_TAG=box1 SPOOL_AGENT_USER="$(id -un)" \
    LOGIN_STATE_DIR="$T/state" LOGIN_AGENTS_CMD="cat '$T/agents'" LOGIN_CAPTURE_CMD="$T/bin/capture" LOGIN_TURN_CMD="$T/bin/turn" \
    LOGIN_KILL_CMD="$T/bin/kill" LOGIN_RESTORE_CMD="$T/bin/restore" LOGIN_AGENT_HOME="$T/home" LOGIN_COOLDOWN_MIN=10 \
    AUTH_REPLICA_KEYS_CMD="$T/bin/keys" LOGIN_SEND="$T/bin/send" LOGIN_ALERT_TO=c-001 LOGIN_FROM=c-009 \
    AUTH_REPLICA_CNF="$T/cnf.yaml" SPL_PRIVATE_CNF="$T/overlay.yaml" AUTH_REPLICA_READY_WAIT=3 START_CHECK_POLL=0.1 SPL_GATE_SLOT_DIR="$T/slots" "$@" 2>&1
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
printf "env:\n  box:\n$REG    auth_replicator:\n      resume_lock_wait_s: 1\n" >"$T/cnf-wait.yaml"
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
reset; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 AUTH_REPLICA_CNF="$T/none.yaml")"; rc=$?
[[ $rc == 2 && "$out" == *"FATAL the cnf could not be read"* && ! -s "$T/calls" ]] && pass "12 no cnf file: no kind is known, refused, no seat stopped (SPL-10220)" || { fail "12 no cnf file rc=$rc"; echo "$out"; }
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

# 15 (SPL-8361 N3): the checker claude cut off at its time limit (timeout
# kills its whole process group) between a seat's stop and its restore. The
# stopped seat runs no claude and has no pane, so the box lists it no more;
# the shell resume that follows must still bring it back, once, and restart
# no seat twice. A stand-in claude runs the resume as the real one does
# (its own process, the action, RESUME-DONE); the agent list drops a killed
# pid and the restore gives the seat a new one. The cut is timeout's own
# expiry, on the event: c-702's restore sends timeout SIGALRM, which timeout
# handles as its limit reached (exit 124, TERM to its group); 600 s is a cap.
cat >"$T/bin/claude15" <<EOF_C15
#!/usr/bin/env bash
echo "\$PPID" >"$T/timeout15.pid"
do_log() { echo "\$*"; }
for f in "\$PROJ_PATH"/lib/bash/funcs/*.func.sh; do source "\$f"; done
for f in \$IN_ORC_RUN; do source "\$PROJ_PATH/src/bash/run/\$f.func.sh"; done
AUTH_REPLICA_CHANGED=1 DRY_RUN=0 do_spl_auth_replica_resume; echo "RESUME-DONE \$?"
EOF_C15
cat >"$T/bin/kill15" <<EOF_K15
#!/bin/sh
echo "kill \$*" >>"$T/calls"; [ "\$1" = TERM ] && touch "$T/dead/\$2"; exit 0
EOF_K15
cat >"$T/bin/agents15" <<EOF_A15
#!/bin/sh
while read -r i p w; do [ -e "$T/dead/\$p" ] || echo "\$i \$p \$w"; done <"$T/agents"
EOF_A15
cat >"$T/bin/restore15" <<EOF_R15
#!/bin/sh
for i in \$IDENTITY_RESTORE_IDS; do
  [ -f "$T/hang15/\$i" ] && { rm -f "$T/hang15/\$i"; touch "$T/hung15"; kill -ALRM "\$(cat "$T/timeout15.pid")"; exec sleep 300; }
  sed -i "s/^\$i [0-9]*/\$i 88888\${i#c-}/" "$T/agents"
done
exec "$T/bin/restore"
EOF_R15
chmod +x "$T/bin/"*15
reset; mkdir -p "$T/dead" "$T/hang15" "$T/arst"; touch "$T/hang15/c-702"; rm -f "$T/hung15"
out="$(RUN_SN='_ar_checker "$AUTH_REPLICA_STATE_DIR" "$(id -un)" box1' run DRY_RUN=0 LOGIN_COOLDOWN_MIN=0 AUTH_REPLICA_STATE_DIR="$T/arst" \
  AUTH_REPLICA_CHECKER_CMD="timeout 600 $T/bin/claude15" LOGIN_KILL_CMD="$T/bin/kill15" LOGIN_AGENTS_CMD="$T/bin/agents15" LOGIN_RESTORE_CMD="$T/bin/restore15")"
r15="$(for i in 1 2 3; do grep -c "^restore c-70$i " "$T/calls"; done | paste -sd,)"
k15="$(for i in 1 2 3; do grep -c "^kill TERM 99999970$i$" "$T/calls"; done | paste -sd,)"
[[ -e "$T/hung15" && "$out" == *"WARN checker: the claude did not finish (exit 124"* && "$r15" == 1,1,1 && "$k15" == 1,1,1 ]] \
  && [[ "$out" == *"c-701 left alone: already restored since the new login"* && "$out" == *"c-702: an earlier run stopped it and did not bring it back; resumed now"* ]] \
  && [[ ! -e "$T/arst/resume.pending" && ! -e "$T/state/stopped.c-702" && "$(cut -d' ' -f1-2 "$T/agents" | tr '\n' '|')" == "c-701 88888701|c-702 88888702|c-703 88888703|" ]] \
  && pass "15 the checker cut off at its time limit between a stop and its restore: the stopped seat brought back, no seat restarted twice" \
  || { fail "15 checker cut hung=$([[ -e "$T/hung15" ]] && echo y) restores=$r15 kills=$k15"; echo "$out"; cat "$T/calls"; }

# 16: a scratch tmux server on a socket of this test's own; the seat's record
# names its pane, its claude is a process of a fixture /proc
sk="$T/tm/s.sock"; mkdir -p "$T/tm"
tm() { env -u TMUX tmux -f /dev/null -S "$sk" "$@"; }
trap 'tm kill-server 2>/dev/null; rm -rf "$T"' EXIT
r16() { RUN_SN="${SN16:-do_spl_auth_replica_resume}" run AI_PROC_ROOT="$T/proc" LOGIN_AGENTS_CMD= TMUX= SPOOL_TMUX_SOCKET= SPOOL_BOX_ENV="$T/box16.env" AUTH_REPLICA_CHANGED=1 "$@"; }
rec16() { # c-701 alive in pane %0, as the identity map writes it
  local pr="$T/proc/999999701"; mkdir -p "$pr"
  printf '999999701 (claude) S%s 4242 0\n' "$(printf ' 0%.0s' {1..18})" >"$pr/stat"
  printf 'claude\0' >"$pr/cmdline"; echo claude >"$pr/comm"; printf 'SPOOL_AGENT_ID=c-701\0' >"$pr/environ"
  sed -i 's/^ "kind"/ "alive": true,\n "pid": 999999701,\n "proc_start": 4242,\n "pane_id": "%0",\n "kind"/' "$T/spool/agents/c-701.json"
}
printf 'SPOOL_TMUX_SOCKET=%s\n' "$sk" >"$T/box16.env"; : >"$T/box16-none.env"
reset; rec16; tm new-session -d -s s16 'exec sleep 600'; out="$(r16 DRY_RUN=1)"; rc=$?
[[ $rc == 0 && "$out" == *"PLAN stop c-701 (pane %0"* && "$out" == *"seats=1 "* ]] \
  && pass "16 the box config's tmux socket is used: its seat is found" || { fail "16 socket rc=$rc"; echo "$out"; }
reset; rec16; mkdir -p "$T/arst"; date +%s >"$T/arst/resume.pending"
out="$(SN16=_ar_retry r16 DRY_RUN=0 LOGIN_COOLDOWN_MIN=0 AUTH_REPLICA_STATE_DIR="$T/arst")"
[[ "$out" == *"seats=1 "*"stopped=1 restored=1"* && "$(n '^restore c-701')" == 1 && ! -e "$T/arst/resume.pending" ]] \
  && pass "16 the replicator's retry finds the seat too, the pending resume is done" || { fail "16 retry"; echo "$out"; cat "$T/calls"; }
norun() { # <label> <why>: $out, $rc of a run that could list no pane
  [[ $rc == 75 && ! -s "$T/calls" && "$out" == *"did NOT run, nothing restarted (exit 75): $2"* && "$out" != *"seats="* ]] \
    && pass "16 $1: exit 75, not done" || { fail "16 $1 rc=$rc"; echo "$out"; }
}
reset; out="$(r16 DRY_RUN=0 SPOOL_BOX_ENV="$T/box16-none.env")"; rc=$?; norun "no socket named, no server on the default" "no tmux pane to read on socket "
tm kill-server; reset; out="$(r16 DRY_RUN=0)"; rc=$?; norun "no server on the box's socket" "no tmux pane to read on socket $sk"
reset; date +%s >"$T/arst/resume.pending"; out="$(SN16=_ar_retry r16 DRY_RUN=0 AUTH_REPLICA_STATE_DIR="$T/arst")"
[[ -s "$T/arst/resume.pending" && "$out" == *"the next tick tries it again"* ]] && pass "16 no server: the pending resume stays pending" || { fail "16 pending"; echo "$out"; }
tm new-session -d -s s16 'exec sleep 600' \; set -s exit-empty off \; kill-session -t s16; reset; out="$(r16 DRY_RUN=0)"; rc=$?
norun "a server with 0 panes" "no tmux pane to read on socket $sk"
tm kill-server

# 17
u1=user1@example.com u2=user2@example.com D3="Down|%12 Down|%12 Down|%12 Enter|"
ok17() { # <label> <parked=n> [keys before]: the second screen answered, the input box drawn
  [[ $rc == 0 && "$(keys)" == "${3-%12 $D3}%12 Up|%12 Enter|" && ! -s "$T/sent" && "$out" == *"failed=0 parked=$2"* && "$out" != *@example* ]] \
    && cmp -s "$T/box" "$T/panes/%12" && pass "${N17:-17} $1: answered Continue, the input box reached" || { fail "${N17:-17} $1 rc=$rc"; echo "$out"; cat "$T/calls" "$T/sent"; }
}
two() { reset; dialog $u1 $u2 >"$1"; second "${2:-$u1}" "${3:-$u2}" >"$T/second"; }
two "$T/after/c-702"; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?; ok17 "a resumed seat, the second screen after the first" 0
two "$T/panes/%12"; out="$(run DRY_RUN=0)"; rc=$?; ok17 "a parked seat, the second screen after the first" 1
two "$T/panes/%12"; touch "$T/late"; out="$(run DRY_RUN=0)"; rc=$?; ok17 "the second screen drawn late" 1
reset; second $u1 $u2 >"$T/panes/%12"; out="$(run DRY_RUN=0)"; rc=$?; ok17 "a seat parked on the second screen alone" 1 ""
bad17() { # <label> <keys>: failed, one blocker, no account in any output
  [[ $rc == 1 && "$(keys)" == "$2" && "$out" == *"failed=1 parked=1"* && "$(grep -c . "$T/sent")" == 1 && "${out,,}" != *@example* ]] && ! grep -qi '@example' "$T/sent" \
    && pass "${N17:-17} $1: failed, one blocker, no account in any output" || { fail "${N17:-17} $1 rc=$rc"; echo "$out"; cat "$T/calls" "$T/sent"; }
}
alone17() { out="$(run DRY_RUN=0)"; rc=$?; bad17 "$1" "${2:-}"; } # its screen is in panes/%12
two "$T/panes/%12" $u1 other@example.com; out="$(run DRY_RUN=0)"; rc=$?; bad17 "after a trusted first screen it names another account" "%12 $D3"
reset; second other@example.com $u2 >"$T/panes/%12"; alone17 "started as an account outside the list"
reset; second $u1 $u2 | grep -v 'started as' >"$T/panes/%12"; alone17 "the account started as cannot be read"
reset; second $u1 $u2 | sed "s/logged in as $u2/logged in as $u1/" >"$T/panes/%12"; alone17 "its text and its title name two different accounts"
reset; second $u1 $u2 | sed 's/esc to cancel/esc to leave/' >"$T/panes/%12"; alone17 "an unknown footer"
reset; second $u1 $u2 | sed 's/^    Continue$/    Continue for now/' >"$T/panes/%12"; alone17 "an unknown option row"
reset; touch "$T/stuck2"; second $u1 $u2 >"$T/panes/%12"; alone17 "an Enter that leaves it on the screen" "%12 Up|%12 Enter|"
reset; { second $u1 $u2; cat "$T/box"; } >"$T/panes/%12"; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 0 && -z "$(keys)" && ! -s "$T/sent" && "$out" == *"parked=0"* ]] \
  && pass "17 quoted above a drawn input box: not parked, no keys" || { fail "17 quoted rc=$rc"; echo "$out"; }

N17=18 # the number the helpers of case 17 print from here on
# 18: the env's socket has the live server, the box config names another one
ev="$T/tm/env.sock"; tmE() { env -u TMUX tmux -f /dev/null -S "$ev" "$@"; }
trap 'tm kill-server 2>/dev/null; tmE kill-server 2>/dev/null; rm -rf "$T"' EXIT
sock18() { # <label>: $out, $rc of a dry run that must find the one seat
  [[ $rc == 0 && "$out" == *"PLAN stop c-701 (pane %0"* && "$out" == *"seats=1 "* ]] && pass "18 $1" || { fail "18 $1 rc=$rc"; echo "$out"; }
}
tmE new-session -d -s e18 'exec sleep 600'; printf 'SPOOL_TMUX_SOCKET=%s\n' "$T/tm/dead.sock" >"$T/box-dead.env"
reset; rec16; out="$(r16 DRY_RUN=1 SPOOL_TMUX_SOCKET="$ev" SPOOL_BOX_ENV="$T/box-dead.env")"; rc=$?; sock18 "the environment's socket wins over the box config's"
reset; rec16; out="$(r16 DRY_RUN=1 SPOOL_TMUX_SOCKET="$ev" SPOOL_BOX_ENV="$T/box16-none.env")"; rc=$?; sock18 "the environment's socket is used when the box config names none"
mkdir -p "$T/home1"; ln -s "$ev" "$T/home1/s.sock"; printf 'SPOOL_TMUX_SOCKET=~/s.sock\n' >"$T/box-tilde.env"
reset; rec16; out="$(r16 HOME="$T/home1" DRY_RUN=1 SPOOL_BOX_ENV="$T/box-tilde.env")"; rc=$?; sock18 "a ~/ socket of the box config is expanded"
reset; rec16; out="$(SN16='spl_box_env_apply; do_spl_auth_replica_resume' r16 HOME="$T/home1" DRY_RUN=1 SPOOL_BOX_ENV="$T/box-tilde.env")"; rc=$?; sock18 "a ~/ socket expanded by spl_box_env_apply is kept"
tmE kill-server
reset; date +%s >"$T/state/stopped.c-701"; out="$(r16 DRY_RUN=0)"; rc=$?
[[ $rc == 0 && "$(n '^restore c-701')" == 1 && "$out" == *"restored=1 failed=0"* && ! -e "$T/state/stopped.c-701" ]] \
  && pass "18 a stopped seat was the only pane, no server: it is brought back" || { fail "18 stopped, no server rc=$rc"; echo "$out"; cat "$T/calls"; }
reset; date +%s >"$T/state/stopped.c-701"; rm -rf "$T/wt/c-701"; out="$(r16 DRY_RUN=0)"; rc=$?
[[ $rc == 75 && ! -s "$T/calls" && "$out" == *"c-701 was stopped by an earlier run and cannot be restored"*"did NOT run, nothing restarted (exit 75)"* ]] \
  && pass "18 a stopped seat that cannot be restored, no server: named, exit 75" || { fail "18 stopped, not restorable rc=$rc"; echo "$out"; }

# the second screen on a narrow pane, its title wrapped after "as"
o=other@example.com
wrapped() {
  printf '  Continue this session as\n  %s?\n  shares its history. You will not\n  be asked again about sessions started as %s while you'"'"'re logged in as %s.\n' "$2" "$1" "$2"
  printf '    Continue\n  ❯ Go Back\n  enter to confirm · esc to cancel\n'
}
other18() { printf '  Delete everything?\n    No\n  > Yes\n  enter to confirm · esc to cancel\n'; }
oncont() { sed 's/^    Continue$/  ❯ Continue/; s/^  ❯ Go Back/    Go Back/'; }
reset; { second $u1 $u2; wrapped $u1 $o; } >"$T/panes/%12"; alone17 "a trusted screen quoted above a wrapped one of another account"
reset; { second $u1 $u2 | sed '/^    Continue$/,$d'; wrapped $u1 $o; } >"$T/panes/%12"; alone17 "the same, the quote cut before its rows"
reset; { second $u1 $u2 | sed '/enter to confirm/,$d'; wrapped $u1 $o; } >"$T/panes/%12"; alone17 "the same, the quote cut before its footer"
reset; { second $u1 $u2 | sed '/^    Continue$/,$d'; printf '  Delete everything?\n  ❯ Continue\n    Go Back\n  enter to confirm · esc to cancel\n'; } >"$T/panes/%12"
alone17 "a quote cut before its rows above another question with the same rows"
reset; { second $u1 $u2 | oncont; other18; } >"$T/panes/%12"; alone17 "a quote with its cursor on Continue above another dialog with that footer"
reset; { dialog $u1 $u2 | sed 's/^  ❯ Exit/    Exit/; s/^    Continue, and/  ❯ Continue, and/'; other18 | sed 's/cancel/exit/'; } >"$T/panes/%12"; alone17 "the first screen quoted above another dialog with its footer"
reset; { dialog $u1 $u2; second $u1 $o; } >"$T/panes/%12"; alone17 "a trusted first screen above an untrusted second one"
reset; { second $u1 $u2; dialog $o $u2; } >"$T/panes/%12"; alone17 "a trusted second screen above an untrusted first one"

# the old lines of a parked seat's history, redrawn above its input box
cp "$T/box" "$T/box.o"
for h in 'API Error: 401 Please run /login' 'Claude usage limit reached'; do
  reset; dialog $u1 $u2 >"$T/panes/%12"; { echo "  $h"; cat "$T/box.o"; } >"$T/box"; out="$(run DRY_RUN=0)"; rc=$?
  [[ $rc == 0 && "$(keys)" == "%12 $D3" && ! -s "$T/sent" && "$out" == *"failed=0 parked=1"* ]] \
    && pass "18 parked, answered, '$h' above its input box: ready" || { fail "18 history '$h' rc=$rc"; echo "$out"; }
done
reset; dialog $u1 $u2 >"$T/panes/%12"; { cat "$T/box.o"; echo '  Not logged in · Run /login'; } >"$T/box"; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 1 && "$out" == *"c-702 NOT ready"*"auth/login"* && "$out" == *"failed=1 parked=1"* ]] \
  && pass "18 parked, answered, the footer below its box says not logged in: failed" || { fail "18 not logged in rc=$rc"; echo "$out"; }
cp "$T/box.o" "$T/box"

# the first $CUT reads of pane %12 show the screen half drawn
cat >"$T/bin/capslow" <<EOF_SLOW
#!/bin/sh
[ "\$1" = %12 ] || exec cat "$T/panes/\$1"
n=\$(cat "$T/capn" 2>/dev/null || echo 0); n=\$((n + 1)); echo \$n >"$T/capn"
if [ \$n -le \$CUT ]; then head -n 5 "$T/panes/%12"; else cat "$T/panes/%12"; fi
EOF_SLOW
chmod +x "$T/bin/capslow"
reset; rm -f "$T/capn"; second $u1 $u2 >"$T/after/c-702"; printf 'c-702 999999702 %%12\n' >"$T/agents"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 LOGIN_CAPTURE_CMD="env CUT=4 $T/bin/capslow")"; rc=$?; ok17 "a resumed seat, the screen half drawn on the first reads" 0 ""
reset; dialog $u1 $u2 | tee "$T/loop" >"$T/panes/%12"; second $u1 $u2 >"$T/second"; out="$(run DRY_RUN=0)"; rc=$?
[[ $rc == 1 && "$(keys | tr '|' '\n' | grep -c Enter)" == 3 && "$out" == *"failed=1 parked=1"* ]] \
  && pass "18 two screens that follow each other without end: 3 answers in all, failed" || { fail "18 loop rc=$rc"; echo "$out"; cat "$T/calls"; }

# 19: c-702's restore starts nothing; its first run is the renewal's own
printf '#!/bin/sh\ncase " $IDENTITY_RESTORE_IDS " in *" c-702 "*) echo "restore c-702" >>"%s/calls"; echo "SKIP    c-702: x"; exit 0 ;; esac\nexec "%s/bin/restore"\n' "$T" "$T" >"$T/bin/restore19"
printf '#!/bin/sh\n[ -e "%s/nosend" ] && exit 10\nexec "%s/bin/send" "$@"\n' "$T" "$T" >"$T/bin/send19"; chmod +x "$T/bin/"*19
r19() { run DRY_RUN=0 LOGIN_RESTORE_CMD="$T/bin/restore19" LOGIN_SEND="$T/bin/send19" AUTH_REPLICA_STATE_DIR="$T/arst" "$@"; }
tick19() { RUN_SN=_ar_retry r19; }
down19() { reset; rm -f "$T/arst/resume.pending" "$T/nosend"; r19 AUTH_REPLICA_CHANGED=1 >/dev/null; sed -i /^c-702/d "$T/agents"; }
down19; m1="$(n '^restore c-702')"; o="$(tick19)"; m2="$(n '^restore c-702')$(grep -c . "$T/sent")"
touch "$T/nosend"; o3="$(tick19)"; m3="$(n '^restore c-702')$(grep -c . "$T/sent")"; rm "$T/nosend"; tick19 >/dev/null; tick19 >/dev/null
[[ "$m1/$m2/$m3" == 1/20/30 && "$o3" == *"was not sent to c-001; the next run sends it"* && "$(n '^restore c-702')" == 3 && "$(grep -c . "$T/sent")" == 1 && ! -e "$T/state/stopped.c-702" ]] \
  && grep -q -- '--from c-009 --to c-001 --kind note .*agent c-702 was stopped for a login renewal and is still down: 3 tries' "$T/sent" \
  && pass "19 a seat that does not start: tried by each next tick, 3 times in all, then one note" || { fail "19 tries $m1/$m2/$m3/$(n '^restore c-702')"; echo "$o"; echo "$o3"; cat "$T/sent"; }
down19; mkdir -p "$T/spool/c-702/lifetime"; touch "$T/spool/c-702/lifetime/heldout"; o="$(tick19)"
[[ "$(n '^restore c-702')" == 1 && "$o" == *"c-702 stays stopped: held out"* && ! -s "$T/sent" ]] && pass "19 a held seat is not started" || { fail "19 held"; echo "$o"; }
down19; echo 'c-702 999999712 %12' >>"$T/agents"; tick19 >/dev/null
[[ "$(n '^restore c-702')" == 1 && ! -s "$T/sent" && ! -e "$T/state/stopped.c-702" ]] && pass "19 a seat the watchdog brought back: not started again, no note" || { fail "19 back"; cat "$T/calls" "$T/sent"; }

# 20: $gp plays a check out of the seat's tree, $cp a claude with one under it
pst() { awk '{ sub(/^.*\) /, ""); print $20 }' "/proc/$1/stat"; }
sleep 600 & gp=$!
bash -c 'bash -c "exec -a \"bash ./run -a do_spl_review_ready\" sleep 600" & wait' & cp=$!
under() { kid="$(pgrep -P "$cp")" && grep -qa do_spl_review_ready "/proc/$kid/cmdline"; }; wait_event 20 under
new20() { reset; rm -rf "$T/slots" "$T/arst"; mkdir -p "$T/slots" "$T/arst"; }
slot20() { echo "$gp $(pst "$gp") me c-702 2026-12-31T23:50:00Z pre-push orc c-702" >"$T/slots/slot-1.who"; }
got() { grep '^restore' "$T/calls" | cut -d' ' -f2 | paste -sd,; }
held20() { # <label> <rc> <restored ids> <held id>: $out, $rc
  [[ $rc == "$2" && "$(got)" == "$3" && "$out" == *"$4 left alone until its check ends: pid "*"gated=1"* && ! -e "$T/state/stopped.$4" ]] \
    && ! grep -qE "^kill (pane %1${4#c-70}|TERM $(awk -v i="$4" '$1 == i { print $2 }' "$T/agents"))$" "$T/calls" \
    && pass "20 $1: left until it ends" || { fail "20 $1 rc=$rc"; echo "$out"; cat "$T/calls"; }
}
new20; slot20; out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?; held20 "a renewal, a check that holds a gate slot" 76 c-701,c-703 c-702
new20; echo "$gp $(pst "$gp") - pre-push api c-703 [land turn]" >"$T/slots/q-17"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?; held20 "a land worker's ticket" 76 c-701,c-702 c-703
new20; sed -i "s/999999701/$cp/" "$T/agents"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 LOGIN_COOLDOWN_MIN=0)"; rc=$?; held20 "a self-check under its claude" 76 c-702,c-703 c-701
new20; slot20; stuck %12 999999702 'Login expired · Please run /login'
out="$(run DRY_RUN=0)"; rc=$?; held20 "a seat stuck on a dead login, its check still runs" 0 "" c-702
new20; slot20; printf '  Settings Warning\n❯ 1. Continue\n' >"$T/after/c-703"
out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0)"; rc=$?; held20 "another seat failed, still 76" 76 c-701,c-703 c-702
# two renewals in ten minutes, then the check ends: the replicator's own retry
t20() { RUN_SN="${1:-_ar_retry}" run DRY_RUN=0 AUTH_REPLICA_STATE_DIR="$T/arst" AUTH_REPLICA_CHECKER_CMD=false; }
new20; slot20; ck='_ar_checker "$AUTH_REPLICA_STATE_DIR" me box1'
t20 "$ck" >/dev/null; t20 "$ck" >/dev/null; g1="$(got)"; p1="$(cat "$T/arst/resume.pending" 2>/dev/null)"; rm "$T/slots/"*; out="$(t20)"
[[ "$g1" == c-701,c-703 && -n "$p1" && "$(got)" == c-701,c-703,c-702 && ! -e "$T/arst/resume.pending" ]] \
  && pass "20 two renewals during one check: pending; the tick after its end resumes the seat, once" || { fail "20 pending $g1 mark=$p1 $(got)"; echo "$out"; }
bad=0; for v in reused other old; do new20; slot20; ex=AUTH_REPLICA_GATE_MAX_AGE=14400
  case $v in reused) sed -i "s/^$gp [0-9]*/$gp 1/" "$T/slots/slot-1.who" ;; other) sed -i 's/c-702/c-7020/g' "$T/slots/slot-1.who" ;; old) ex=AUTH_REPLICA_GATE_MAX_AGE=0 ;; esac
  out="$(run AUTH_REPLICA_CHANGED=1 DRY_RUN=0 "$ex")"; rc=$?; [[ $rc == 0 && "$(got)" == c-701,c-702,c-703 && "$out" == *"gated=0"* ]] || { bad=1; echo "  $v rc=$rc $out"; }; done
((bad == 0)) && pass "20 a reused pid, another id's check, a check past the age limit: no hold" || fail "20 no hold"
kill "$gp" "$kid" "$cp" 2>/dev/null; wait "$gp" "$cp" 2>/dev/null

echo "=== spl-auth-replica-resume${RESUME_RED:+ (RED control $RESUME_RED)}: $fails failure(s) ==="
((fails == 0))
