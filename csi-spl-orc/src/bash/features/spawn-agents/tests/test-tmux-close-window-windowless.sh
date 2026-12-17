#!/usr/bin/env bash
# SPL-8341: tmux-close-window.sh --agent <ID> --retire ends a seat that has no
# tmux window. On 2026-12-16 a tmux restart took the windows of eleven live
# agents; their CLIs, behind a pty relay, ran on and no close tool ended them.
# A stub CLI (argv0 claude) in its own session under a launcher, a private tmux
# server, a private spool root; never a live seat.
#   1. its tmux server killed, the process alive: the tree ended (launcher
#      included), the issue ended before the retire, the id retired
#   2. the record's pid runs with another start time: refused, it lives
#   3. no process, no window: the id is retired; an id nothing holds: refused
#   4. a neighbour seat and a look-alike untouched; a role id, a desk id refused
#   5. an uncommitted file: refused (6), named, told to the holder, it lives
#   6. --dry-run prints pid and start, ends nothing
#   7. a commit on no remote branch: refused (6), its sha named; the same patch
#      on a remote branch under another sha: ended; white space differs: refused
#   8. its pane lives in a window of another name: refused, it lives
#   9. tmux cannot be asked (no such-server answer is missing): refused
#  10. agent-id-reap.sh names such a seat in a WARN with pid and command
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
SUT="$T_SCRIPTS/tmux-close-window.sh"
export CLOSE_LOG_DIR="$T_TMP/logs" SPOOL_BOX_TAG=tbox TCW_TREE_GRACE=2 RETIRE_LANE=0
PIDS="$T_TMP/pids"
mkdir -p "$CLOSE_LOG_DIR" "$SPOOL_ROOT/agents" "$PIDS"
finish() {
  local f p
  for f in "$PIDS"/*; do
    [ -e "$f" ] || continue
    p="$(cat "$f")"; [ -n "$p" ] && kill -KILL "$p" 2>/dev/null
  done
  t_cleanup
}
trap finish EXIT

# The holder's note and the issue end, recorded instead of sent.
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$T_TMP/sent" >"$T_TMP/send.sh"
printf '#!/usr/bin/env bash\necho "$AGENT_ID $LANE_ISSUE_OP $LANE_ISSUE_STATUS dry=$DRY_RUN dir=$([ -d "$SPOOL_ROOT/$AGENT_ID" ] && echo live)" >>"%s"\n' "$T_TMP/issue" >"$T_TMP/issue.sh"
export REAP_SEND_CMD="bash $T_TMP/send.sh" TCW_ISSUE_CMD="bash $T_TMP/issue.sh"

# restore-stub.sh ID TAG: the pane's launcher. Like restore-core.inc.sh it
# starts the CLI again when it ends on an error; it ignores HUP, and the CLI
# sits in its own session, as behind `su --pty`.
cat >"$T_TMP/restore-stub.sh" <<'SEAT'
#!/usr/bin/env bash
trap "" HUP
echo "$$" >"$PIDS/$2.launcher"
for n in cli again; do
  setsid bash -c '
    ( echo "$BASHPID" >"$3/$1.$2-child"; exec -a claude-child sleep 600 ) &
    echo "$$" >"$3/$1.$2"; exec -a claude sleep 601' _ "$2" "$n" "$PIDS" && break
done
SEAT
pid_of() { cat "$PIDS/$1"; }
runs() { ! pid_gone "$1"; }
start_of() { awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$1/stat"; }
record() {  # ID PID START WORKTREE
  printf '{\n "alive": true,\n "id": "%s",\n "kind": "claude",\n "pane_id": null,\n "pid": %s,\n "proc_start": "%s",\n "worktree": "%s"\n}\n' \
    "$1" "$2" "$3" "$4" >"$SPOOL_ROOT/agents/$1.json"
}
# A seat whose launcher runs under no pane: what is left once tmux died.
seat() {  # ID [WORKTREE]
  env PIDS="$PIDS" SPOOL_AGENT_ID="$1" setsid bash "$T_TMP/restore-stub.sh" "$1" "$1" </dev/null >/dev/null 2>&1 &
  disown
  wait_event 10 test -s "$PIDS/$1.cli-child" && wait_event 10 test -s "$PIDS/$1.cli"
  mkdir -p "$SPOOL_ROOT/$1/lifetime"
  record "$1" "$(pid_of "$1.cli")" "$(start_of "$(pid_of "$1.cli")")" "${2:-$T_TMP/plain}"
}
close() { bash "$SUT" --agent "$1" --retire "${@:2}" 2>&1; }
retired() { [ ! -e "$SPOOL_ROOT/$1" ] && [ ! -e "$SPOOL_ROOT/agents/$1.json" ] && compgen -G "$SPOOL_ROOT/.retired/$1.*" >/dev/null; }
mkdir -p "$T_TMP/plain"
G=(git -c user.name=t -c user.email=t@example.com -c init.defaultBranch=master -c commit.gpgsign=false)

# --- 1. the server dies, the seat runs on -----------------------------------------
t_tmux
t_window "tbox: c-501 work" "env PIDS='$PIDS' SPOOL_AGENT_ID=c-501 bash '$T_TMP/restore-stub.sh' c-501 c-501" >/dev/null
wait_event 10 test -s "$PIDS/c-501.cli-child"; wait_event 10 test -s "$PIDS/c-501.cli"
cli="$(pid_of c-501.cli)"
mkdir -p "$SPOOL_ROOT/c-501/lifetime"; echo SPL-1 >"$SPOOL_ROOT/c-501/lifetime/issue"
record c-501 "$cli" "$(start_of "$cli")" "$T_TMP/plain"
tmux -S "$SPOOL_TMUX_SOCKET" kill-server
seat c-502; seat c-503
check "1. the tmux server is gone, the CLI runs on" runs "$cli"
before="$(start_of "$cli")"

out="$(close c-501 --dry-run)"; eq "6. --dry-run exits 0" 0 "$?"
has "6. ...and prints pid and start" "pid $cli start $before" "$out"
check "6. ...the CLI runs on" runs "$cli"
check "6. ...nothing is retired, no done mark" test -e "$SPOOL_ROOT/agents/c-501.json" -a ! -e "$SPOOL_ROOT/c-501/lifetime/done"

out="$(close c-501)"; eq "1. --retire exits 0" 0 "$?"
check "1. the CLI is gone" wait_event 10 pid_gone "$cli"
check "1. its child is gone" wait_event 10 pid_gone "$(pid_of c-501.cli-child)"
check "1. its launcher is gone" wait_event 10 pid_gone "$(pid_of c-501.launcher)"
check "1. the launcher did not start the CLI again" test ! -e "$PIDS/c-501.again"
check "1. the id is retired" retired c-501
eq "1. its issue was ended onhold, before the retire" "c-501 end onhold dry=0 dir=live" "$(cat "$T_TMP/issue" 2>/dev/null)"

# --- 4. what must stay ---------------------------------------------------------------
check "4. the neighbour seat's CLI runs" runs "$(pid_of c-502.cli)"
check "4. the neighbour seat's launcher runs" runs "$(pid_of c-502.launcher)"
check "4. the neighbour is not retired" test -e "$SPOOL_ROOT/agents/c-502.json"
for id in c-001 c-684; do
  seat "$id"
  out="$(close "$id")"; eq "4. $id (role / desk) is refused (3)" 3 "$?"
  check "4. ...$id runs on" runs "$(pid_of "$id.cli")"
done

# --- 2. the same pid, another start ---------------------------------------------------
p="$(pid_of c-503.cli)"
record c-503 "$p" "$(( $(start_of "$p") - 1 ))" "$T_TMP/plain"
out="$(close c-503)"; eq "2. another start time is refused (3)" 3 "$?"
has "2. ...naming the pid" "pid $p" "$out"
check "2. ...the process runs on" runs "$p"
check "2. ...the id is not retired" test -e "$SPOOL_ROOT/agents/c-503.json"

# --- 3. no process, no window ------------------------------------------------------------
mkdir -p "$SPOOL_ROOT/c-504/lifetime"
( exec sleep 0 ) & dead=$!; wait "$dead"
record c-504 "$dead" 1 "$T_TMP/plain"
out="$(close c-504 --dry-run)"; eq "3. no process: --dry-run exits 0" 0 "$?"
check "3. ...retires nothing" test -e "$SPOOL_ROOT/agents/c-504.json"
out="$(close c-504)"; eq "3. no process: exits 0" 0 "$?"
check "3. ...the id is retired" retired c-504
close c-599 >/dev/null; eq "3. an id nothing on this box holds is refused (3)" 3 "$?"

# --- 5 and 7. the worktree ------------------------------------------------------------------
"${G[@]}" init -q --bare "$T_TMP/origin.git"
"${G[@]}" clone -q "$T_TMP/origin.git" "$T_TMP/c-505" 2>/dev/null
W="$T_TMP/c-505"
( cd "$W" && printf 'def f():\n    a\n' >f.py && "${G[@]}" add f.py && "${G[@]}" commit -qm base && "${G[@]}" push -q origin HEAD:master )
seat c-505 "$W"; p="$(pid_of c-505.cli)"
echo draft >"$W/notes draft.txt"
out="$(close c-505)"; eq "5. an uncommitted file is refused (6)" 6 "$?"
has "5. ...the file is named" "notes draft.txt" "$out"
check "5. ...the process runs on" runs "$p"
has "5. ...the holder is told" "c-505 on this box runs with no tmux window and was NOT ended" "$(cat "$T_TMP/sent" 2>/dev/null)"
rm "$W/notes draft.txt"; : >"$T_TMP/sent"

( cd "$W" && printf 'def f():\n    a\n    b\n' >f.py && "${G[@]}" commit -qam "lane work" )
sha="$(git -C "$W" rev-parse --short=12 HEAD)"
out="$(close c-505 --dry-run)"; eq "7. a commit on no remote branch is refused (6)" 6 "$?"
has "7. ...its sha is named" "$sha" "$out"
check "7. ...a dry run tells nobody" test ! -s "$T_TMP/sent"
"${G[@]}" clone -q "$T_TMP/origin.git" "$T_TMP/other" 2>/dev/null
( cd "$T_TMP/other" && printf 'def f():\n    a\nb\n' >f.py && "${G[@]}" commit -qam "other indent" && "${G[@]}" push -q origin HEAD:refs/heads/wip/indent )
git -C "$W" fetch -q origin
out="$(close c-505 --dry-run)"; eq "7. the same text at another indent is no twin: refused (6)" 6 "$?"
( cd "$T_TMP/other" && "${G[@]}" reset -q --hard origin/master && printf 'def f():\n    a\n    b\n' >f.py && "${G[@]}" commit -qam "reworded" && "${G[@]}" push -q origin HEAD:refs/heads/wip/twin )
git -C "$W" fetch -q origin
check "7. the twin has another sha" test "$(git -C "$W" rev-parse origin/wip/twin)" != "$(git -C "$W" rev-parse HEAD)"
out="$(close c-505)"; eq "7. its patch on a remote branch under another sha: ended (0)" 0 "$?"
check "7. ...the CLI is gone" wait_event 10 pid_gone "$p"
check "7. ...the id is retired" retired c-505

# --- 8. a window of another name, and 9. a tmux that cannot be asked ---------------------------
t_tmux
t_window "renamed by hand" "env PIDS='$PIDS' SPOOL_AGENT_ID=c-508 bash '$T_TMP/restore-stub.sh' c-508 c-508" >/dev/null
wait_event 10 test -s "$PIDS/c-508.cli"
mkdir -p "$SPOOL_ROOT/c-508"; record c-508 "$(pid_of c-508.cli)" "$(start_of "$(pid_of c-508.cli)")" "$T_TMP/plain"
out="$(close c-508)"; eq "8. a seat in a window of another name is refused (3)" 3 "$?"
has "8. ...the window is named" "renamed by hand" "$out"
check "8. ...it runs on" runs "$(pid_of c-508.cli)"
mkdir -p "$T_TMP/bin"; printf '#!/usr/bin/env bash\necho "sudo: a password is required" >&2; exit 1\n' >"$T_TMP/bin/tmux"; chmod +x "$T_TMP/bin/tmux"
out="$(PATH="$T_TMP/bin:$PATH" close c-502)"; eq "9. a tmux that cannot be asked is refused (3)" 3 "$?"
check "9. ...the seat runs on" runs "$(pid_of c-502.cli)"

# --- 10. the reaper names it ----------------------------------------------------------------------
out="$(bash "$T_SCRIPTS/agent-id-reap.sh" 2>&1)"
has "10. agent-id-reap.sh WARNs with the pid" "WARN c-502: runs with no tmux window (pid $(pid_of c-502.cli)" "$out"
has "10. ...and the command" "tmux-close-window.sh --agent c-502 --retire" "$out"
check "10. ...and ends nothing" runs "$(pid_of c-502.cli)"
t_done
