#!/usr/bin/env bash
# SPL-7931: closing a seat's window ends the seat's OWN process tree.
# On the deb box a-008 / a-019 (agy) and c-018 / c-009 (claude) outlived
# their closed windows until a reboot: a seat's CLI runs under `su --pty` on
# its own pty and session, so the window kill's HUP never reaches it. The
# stub seat here is built the same way: the pane's launcher starts the CLI
# (argv0 claude / grok / agy) with setsid, in its own session, and it and its
# child ignore SIGHUP. A private tmux server; never a live seat.
#   1..3. one case per vendor stub (claude, grok, agy): --agent <id> closes the
#         window and no process of that seat's tree remains; the agy stub also
#         ignores SIGTERM, so it ends only by the KILL after the grace
#   4.    a claude seat whose launcher already left (its CLI an orphan, no
#         descendant of the pane): ended by its identity record's pid, which
#         names that pane
#   5.    untouched: a look-alike process (same argv0 and args, not in any
#         seat's tree) and another seat's window and tree
#   6.    control: a record that names ANOTHER pane is not followed: that
#         orphan stays (then the test ends it by its own pid)
# Every wait is wait_event on the state it asserts; the grace is 2 s here.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
# SPL-8491: every process this test starts carries T_STUB_OWNER; each stub
# sources T_STUB_GUARD first (it closes the fds of the test's caller, a gate's
# lock among them), and a detached watcher ends them all by pid once this test
# is gone, a SIGKILL that skips the EXIT trap included (fixtures/t-stub-guard.sh).
T_STUB_GUARD="$T_HERE/fixtures/t-stub-guard.sh"
T_STUB_OWNER="$$:$(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$$/stat")"
export T_STUB_GUARD T_STUB_OWNER
( t_close_fds; exec setsid env -u T_STUB_OWNER bash "$T_STUB_GUARD" --watch "$T_STUB_OWNER" </dev/null >/dev/null 2>&1 ) &
disown
SUT="$T_SCRIPTS/tmux-close-window.sh"
export CLOSE_LOG_DIR="$T_TMP/logs" SPOOL_BOX_TAG=tbox TCW_TREE_GRACE=2
mkdir -p "$CLOSE_LOG_DIR" "$SPOOL_ROOT/agents" "$T_TMP/pids"
PIDS="$T_TMP/pids"
# Every stub writes its pid here.
# Ends every process the test started, by pid, launchers included, until none is
# left: killing a CLI before its launcher let the launcher start it again, and
# that one outlived even a green run (SPL-8491).
finish() {
  env -u T_STUB_OWNER bash "$T_STUB_GUARD" --reap "$T_STUB_OWNER"
  t_cleanup
}
trap finish EXIT
t_tmux

# seat.sh NAME TAG [stubborn] - the pane's launcher. The CLI is NAME (argv0) in
# its own session; it and its child ignore HUP (stubborn: TERM too); each
# writes its pid to $PIDS/TAG.cli / TAG.child.
cat >"$T_TMP/seat.sh" <<'SEAT'
#!/usr/bin/env bash
. "$T_STUB_GUARD"
setsid bash -c '
  . "$T_STUB_GUARD"; trap "" HUP; [ "$3" = stubborn ] && trap "" TERM
  ( echo "$BASHPID" >"$4/$2.child"; exec -a "$1-child" sleep 600 ) &
  echo "$$" >"$4/$2.cli"; exec -a "$1" sleep 601' _ "$1" "$2" "${3:-}" "$PIDS" &
[ "${ORPHAN:-}" = 1 ] && exit 0
wait
SEAT
chmod +x "$T_TMP/seat.sh"

seat() {  # ID NAME TAG [stubborn] -> prints the pane id once both pids are written
  local p
  p="$(tmux -S "$SPOOL_TMUX_SOCKET" new-window -d -t t: -n "tbox: $1 work" -P -F '#{pane_id}' \
    "env PIDS='$PIDS' ORPHAN='${ORPHAN:-}' '$T_TMP/seat.sh' '$2' '$3' '${4:-}'; sleep 600")"
  wait_event 10 test -s "$PIDS/$3.child" && wait_event 10 test -s "$PIDS/$3.cli"
  t_accepted "$1"
  printf '%s\n' "$p"
}
pid_of() { cat "$PIDS/$1"; }
runs() { ! pid_gone "$1"; }
record() {  # ID PANE PID - the identity record agent-identity.py writes
  printf '{"id":"%s","pane_id":"%s","pid":%s,"proc_start":"%s","alive":true,"v":1}\n' \
    "$1" "$2" "$3" "$(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$3/stat")" >"$SPOOL_ROOT/agents/$1.json"
}

# --- 5. the look-alike and the other seat, alive through every case ------------------
setsid bash -c '. "$T_STUB_GUARD"; trap "" HUP; echo "$$" >"$1/lookalike.cli"; exec -a claude sleep 601' _ "$PIDS" &
disown
wait_event 10 test -s "$PIDS/lookalike.cli"
OTHER="$(seat c-599 claude other)"

# --- 1..3. one per vendor ---------------------------------------------------------------
n=0
for v in claude:c-501 grok:g-502 agy:a-503; do
  name="${v%%:*}" id="${v#*:}" n=$((n + 1))
  mode=""; [ "$name" = agy ] && mode=stubborn
  seat "$id" "$name" "$name" "$mode" >/dev/null
  cli="$(pid_of "$name.cli")" child="$(pid_of "$name.child")"
  check "$n. $name: the stub CLI runs in its own session" test "$(ps -o sid= -p "$cli" | tr -d ' ')" = "$cli"
  out="$(bash "$SUT" --agent "$id" 2>&1)"; eq "$n. $name: --agent $id exits 0" 0 "$?"
  has "$n. $name: the close says it ended the seat's tree" "ended the seat's own tree" "$out"
  check "$n. $name: the CLI ($cli) is gone" wait_event 10 pid_gone "$cli"
  check "$n. $name: its child ($child) is gone" wait_event 10 pid_gone "$child"
  [ "$mode" = stubborn ] && has "$n. $name: a CLI that ignores TERM is KILLed after the grace" "KILL 2" "$out"
done

# --- 4. an orphaned claude, found by its record --------------------------------------------
P4="$(ORPHAN=1 seat c-504 claude orphan)"
o_cli="$(pid_of orphan.cli)" o_child="$(pid_of orphan.child)"
check "4. the orphan's CLI is no descendant of its pane (its launcher left)" \
  test "$(ps -o ppid= -p "$o_cli" | tr -d ' ')" != "$(tmux -S "$SPOOL_TMUX_SOCKET" display-message -p -t "$P4" '#{pane_pid}')"
record c-504 "$P4" "$o_cli"
bash "$SUT" --agent c-504 >"$T_TMP/o4" 2>&1; eq "4. --agent c-504 exits 0" 0 "$?"
check "4. the orphan CLI is ended by its record's pid" wait_event 10 pid_gone "$o_cli"
check "4. and its child" wait_event 10 pid_gone "$o_child"

# --- 6. control: a record of another pane is not followed ------------------------------------
ORPHAN=1 seat c-506 claude stray >/dev/null
s_cli="$(pid_of stray.cli)"
record c-506 "$OTHER" "$s_cli"
bash "$SUT" --agent c-506 >"$T_TMP/o6" 2>&1; eq "6. --agent c-506 exits 0" 0 "$?"
check "6. a record naming another pane is not followed: that orphan runs" runs "$s_cli"
check "6. its pid is in no ended tree" bash -c "! grep 'ended the seat' '$T_TMP/o6' | tr ',()' '   ' | grep -qw '$s_cli'"

# --- 5. what must stay ----------------------------------------------------------------------
check "5. the look-alike claude (same argv0 and args, no seat's tree) runs" runs "$(pid_of lookalike.cli)"
check "5. the other seat's window stays" bash -c "tmux -S '$SPOOL_TMUX_SOCKET' list-panes -a -F '#{pane_id}' | grep -qx '$OTHER'"
check "5. the other seat's CLI runs" runs "$(pid_of other.cli)"
check "5. the other seat's child runs" runs "$(pid_of other.child)"
t_done
