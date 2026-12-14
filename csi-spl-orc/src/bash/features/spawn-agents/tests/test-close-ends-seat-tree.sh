#!/usr/bin/env bash
# Closing a seat's window ends the seat's OWN process tree (SPL-7931,
# lib/seat-tree.inc.sh). On a box where the CLI runs behind `sudo su --pty`
# the window's hangup never reaches it: agy, claude and the GC seats ran on
# until a reboot. Stub seats on a private tmux server; nothing live is read.
#
# A stub seat is a process named as the vendor's CLI (argv[0]), with its id in
# its environment, on a pty of its own whose holder ignores SIGHUP (what su
# --pty does to it), plus one child that ignores SIGHUP. Beside it runs a
# look-alike: another seat of the same vendor, same argv, another id.
#
#   1. per vendor (claude, grok, agy, qwen, mistral): --agent <ID> ends the
#      whole tree; the look-alike still runs and got no signal
#   2. --defer: a claude mid-turn at the timeout, and one that left on its own
#      /exit but left its child behind: nothing of either tree remains
#   3. a child that ignores SIGTERM too is ended by SIGKILL, one that does not
#      gets only SIGTERM
#   4. a process that merely carries the closed id, outside its tree, stays;
#      so does what a window of no agent left running
#   5. the role rotation: the close of c-001's retiring window leaves the new
#      seat's CLI, though the record of c-001 names that one
#   6. a close run from INSIDE the seat's own window still retires the id
#   7. agent-id-retire.sh ends the recorded CLI whose window is already gone;
#      it keeps it when tmux cannot be read or its pane is open, and a dry run
#      ends nothing
#   8. --kill-window (the GC's close): the tree of a seat with no id ends
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
t_sandbox
CLOSE="$T_SCRIPTS/tmux-close-window.sh" RET="$T_SCRIPTS/agent-id-retire.sh" TREE="$T_FEAT/lib/seat-tree.inc.sh"
unset MISTRAL_TMUX_PANE
export CLOSE_LOG_DIR="$T_TMP/logs" SPOOL_BOX_TAG=tbox SEAT_END_GRACE_S=1 SEAT_END_TERM_S=3; mkdir -p "$CLOSE_LOG_DIR" "$T_TMP/run" "$SPOOL_ROOT/agents"
export T_RUN="$T_TMP/run"   # before the server: the panes inherit it
t_tmux
R="$SPOOL_ROOT"
tm() { tmux -S "$SPOOL_TMUX_SOCKET" "$@"; }

# hold-pty.py CMD...: CMD on a new pty, the holder deaf to the hangup (su --pty)
cat >"$T_TMP/hold-pty.py" <<'PY'
import os, pty, select, signal, sys
signal.signal(signal.SIGHUP, signal.SIG_IGN)
pid, fd = pty.fork()
if pid == 0:
    signal.signal(signal.SIGHUP, signal.SIG_DFL)
    os.execvp(sys.argv[1], sys.argv[1:])
src = [fd, 0]
while fd in src:
    for r in select.select(src, [], [])[0]:
        try:
            b = os.read(r, 4096)
        except OSError:
            b = b""
        if not b:
            src.remove(r)
            continue
        try:
            os.write(1 if r == fd else fd, b)
        except OSError:
            pass
os.waitpid(pid, 0)
PY
# cli.sh NAME MODE: the stub CLI. Its pid, its child's, and each signal go to
# run/NAME.*; MODE exit leaves on /exit (its screen an idle claude prompt),
# stubborn gives it a child deaf to SIGTERM too. Each ends by itself once the
# sandbox is gone, so an aborted run leaves nothing.
cat >"$T_TMP/cli.sh" <<'SH'
f="$T_RUN/$1"
trap 'echo HUP >>"$f.sig"' HUP
trap 'echo TERM >>"$f.sig"; exit 0' TERM
if [ "$2" = stubborn ]; then bash -c 'trap "" HUP TERM; while [ -d "$T_RUN" ]; do sleep 0.2; done' &
else bash -c 'trap "" HUP; while [ -d "$T_RUN" ]; do sleep 0.2; done' & fi
echo "$!" >"$f.child"
if [ "$2" = exit ]; then
  printf '%s\n' '────' $'❯ ' '────' '  ⏵⏵ bypass permissions on (shift+tab to cycle)'
  echo "$$" >"$f.pid"
  while IFS= read -r l; do [ "$l" = /exit ] && exit 0; done
fi
echo "$$" >"$f.pid"
while [ -d "$T_RUN" ]; do sleep 0.2; done
SH
wait_for() { local n; for ((n = 0; n < $1 * 10; n++)); do "${@:2}" 2>/dev/null && return 0; sleep 0.1; done; return 1; }
pid_of() { cat "$T_RUN/$1.pid" 2>/dev/null; }
child_of() { cat "$T_RUN/$1.child" 2>/dev/null; }
runs() { [ -n "$1" ] && [ -d "/proc/$1" ] && ! grep -q '^State:.*Z' "/proc/$1/status"; }
# A stub that never came up proves nothing: not "gone".
tree_gone() { [ -s "$T_RUN/$1.pid" ] && [ -s "$T_RUN/$1.child" ] && ! runs "$(pid_of "$1")" && ! runs "$(child_of "$1")"; }
tree_runs() { runs "$(pid_of "$1")" && runs "$(child_of "$1")"; }
gone_ok() {  # DESC ID [SECONDS]: its whole tree ends; red = what the close said
  if wait_for "${3:-1}" tree_gone "$2"; then ok "$1"; else nok "$1"; why "$2"; fi
}
why() { echo "  pid $(pid_of "$1") child $(child_of "$1")"; cat "$T_TMP/o" "$CLOSE_LOG_DIR"/*.log 2>/dev/null | sed 's/^/  | /'; }
seat() {  # ID ARGV0 [MODE] [WINDOW-NAME] [RUN-NAME]: a pane with a stub seat -> its pane id
  local p n="${5:-$1}"
  p="$(t_window "${4:-$1@tbox}" "env SPOOL_AGENT_ID=$1 python3 $T_TMP/hold-pty.py bash -c 'exec -a \"$2\" bash $T_TMP/cli.sh $n ${3:-run}'; sleep 600")"
  wait_for 10 test -s "$T_RUN/$n.pid" || echo "  the stub of $n never came up" >&2
  printf '%s' "$p"
}
record() {  # ID KIND PANE PID: the identity record of a live seat
  python3 - "$R/agents/$1.json" "$@" "$(awk '{print $22}' "/proc/$4/stat")" <<'PY'
import json, sys
f, i, kind, pane, pid, start = sys.argv[1:]
json.dump({"alive": True, "id": i, "kind": kind, "pane_id": pane or None, "pid": int(pid), "proc_start": start, "v": 1},
          open(f, "w"), indent=1, sort_keys=True)
PY
}

# --- 1. every vendor -----------------------------------------------------------------
n=0
for v in claude:c grok:g agy:a qwen:q "Vibe CLI:m"; do
  a0="${v%:*}" id="${v##*:}-510" other="${v##*:}-511"
  seat "$other" "$a0" >/dev/null
  seat "$id" "$a0" >/dev/null
  check "1. $a0: the stub seat is up" tree_runs "$id"
  bash "$CLOSE" --agent "$id" >"$T_TMP/o" 2>&1; eq "1. $a0: the close exits 0" 0 "$?"
  gone_ok "1. $a0: no process of $id's tree remains" "$id"
  check "1. $a0: the look-alike $other still runs" tree_runs "$other"
  check "1. $a0: ... and got no signal" test ! -e "$T_RUN/$other.sig"
  n=$((n + 1))
done
eq "1. vendors measured" 5 "$n"

# --- 2. --defer ------------------------------------------------------------------------
t_accepted c-520; t_accepted c-521
P="$(seat c-520 claude)"
CLE_TMUX_PANE="$P" bash "$CLOSE" --agent c-520 --defer --timeout 2 >"$T_TMP/o" 2>&1; eq "2. --defer returns 0" 0 "$?"
gone_ok "2. a claude mid-turn at the timeout: its tree ends" c-520 30
P="$(seat c-521 claude exit)"
CLE_TMUX_PANE="$P" bash "$CLOSE" --agent c-521 --defer --timeout 60 >"$T_TMP/o" 2>&1
gone_ok "2. a claude that took /exit: the child it left behind ends too" c-521 40
check "2. ... and the CLI itself got no SIGTERM: it left by /exit" test ! -e "$T_RUN/c-521.sig"

# --- 3. TERM, then KILL ----------------------------------------------------------------
seat c-530 claude stubborn >/dev/null
bash "$CLOSE" --agent c-530 >"$T_TMP/o" 2>&1
gone_ok "3. a child deaf to SIGTERM is ended" c-530
has "3. ... by SIGKILL, said in the output" "(TERM+KILL)" "$(cat "$T_TMP/o")"
eq "3. ... the CLI got its SIGTERM first" TERM "$(tail -n 1 "$T_RUN/c-530.sig")"
seat c-531 claude >/dev/null
bash "$CLOSE" --agent c-531 >"$T_TMP/o" 2>&1
has "3. control: one that takes SIGTERM gets no SIGKILL" "(TERM)" "$(cat "$T_TMP/o")"

# --- 4. only its own tree --------------------------------------------------------------
seat c-540 claude run "notes" c-540x >/dev/null    # carries the id, in a window of no agent
seat c-540 claude >/dev/null
bash "$CLOSE" --agent c-540 >"$T_TMP/o" 2>&1
gone_ok "4. c-540's tree ends" c-540
check "4. a process that only carries its id, outside the tree, stays" tree_runs c-540x
W="$(tm list-windows -a -F '#{session_name}:#{window_index} #{window_name}' | awk '$2 == "notes" { print $1 }')"
bash "$CLOSE" "$W" >"$T_TMP/o" 2>&1; eq "4. a window of no agent closes" 0 "$?"
sleep 1.5
check "4. ... and what it left running is not touched" tree_runs c-540x

# --- 5. the role rotation ------------------------------------------------------------------
OLD="$(seat c-001 claude run c-001-0405Z-retiring c-001old)"
NEW="$(seat c-001 claude run c-001@tbox c-001new)"
record c-001 claude "$NEW" "$(pid_of c-001new)"
CLE_TMUX_PANE="$OLD" SPOOL_AGENT_ID='' bash "$CLOSE" --pane "$OLD" >"$T_TMP/o" 2>&1
gone_ok "5. the retiring seat's tree ends" c-001old 20
check "5. the new seat, the one the record names, runs on" tree_runs c-001new
check "5. ... with no signal" test ! -e "$T_RUN/c-001new.sig"
rm -f "$R/agents/c-001.json"

# --- 6. from inside its own window --------------------------------------------------------
t_accepted c-560; mkdir -p "$R/c-560/inbox"
cat >"$T_TMP/inside.sh" <<SH
echo "\$\$" >"$T_RUN/c-560.pid"; echo "\$\$" >"$T_RUN/c-560.child"
bash "$CLOSE" --agent c-560 --retire >"$T_TMP/o" 2>&1
while [ -d "$T_RUN" ]; do sleep 0.2; done
SH
t_window c-560@tbox "env SPOOL_AGENT_ID=c-560 python3 $T_TMP/hold-pty.py bash -c 'exec -a claude bash $T_TMP/inside.sh'" >/dev/null
gone_ok "6. a close from inside: the caller's tree ends" c-560 30
check "6. ... and the id is retired all the same" wait_for 30 grep -qs 'agent-id-retire: c-560 retired' "$CLOSE_LOG_DIR"/*.log

# --- 7. agent-id-retire.sh: the window went before ------------------------------------------
orphan() {  # ID -> a stub seat whose window is already closed, with its record
  local p; p="$(seat "$1" claude)"
  mkdir -p "$R/$1/inbox"; record "$1" claude "$p" "$(pid_of "$1")"
  tm kill-window -t "$p"
}
orphan c-570
check "7. control: kill-window alone leaves the stub running" tree_runs c-570
out="$(bash "$RET" c-570 2>&1)"
has "7. the dry run plans it" "PLAN process   pid $(pid_of c-570) (claude)" "$out"
check "7. ... and ends nothing" tree_runs c-570
SPOOL_TMUX_SOCKET=/proc/1/mem/x bash "$RET" c-570 >"$T_TMP/o" 2>&1
has "7. tmux that cannot be read: kept, with a WARN" "tmux was not read" "$(cat "$T_TMP/o")"
bash "$RET" --apply c-570 >"$T_TMP/o" 2>&1; eq "7. the retire exits 0" 0 "$?"
gone_ok "7. ... and the recorded CLI and its child ended" c-570
P="$(seat c-571 claude run "renamed by hand")"; mkdir -p "$R/c-571/inbox"; record c-571 claude "$P" "$(pid_of c-571)"
bash "$RET" --apply c-571 >"$T_TMP/o" 2>&1
check "7. control: a CLI in an open pane is left" tree_runs c-571
has "7. ... with a WARN naming the pane" "in the open pane $P" "$(cat "$T_TMP/o")"

# --- 8. the GC's close ------------------------------------------------------------------------
P="$(seat '' claude run gc@tbox gc)"
bash "$TREE" --kill-window "$P" tmux -S "$SPOOL_TMUX_SOCKET" >"$T_TMP/o" 2>&1; eq "8. --kill-window exits 0" 0 "$?"
gone_ok "8. the GC seat's tree ends" gc
bash "$TREE" --kill-window %9999 tmux -S "$SPOOL_TMUX_SOCKET" >/dev/null 2>&1; eq "8. a pane that is not there: 1, nothing closed" 1 "$?"
check "8. ... every other seat still runs" tree_runs c-511

t_done
