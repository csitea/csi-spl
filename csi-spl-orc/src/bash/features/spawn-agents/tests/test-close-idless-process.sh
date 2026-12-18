#!/usr/bin/env bash
# SPL-8449: close-idless-process.sh ends a process that runs in no tmux window
# and carries NO agent id (SPL-8341 closes the ones with an id), by pid AND
# start time, only on an approval reference written to its log; dry run by
# default. Stub processes in their own session, a private tmux server, a
# private spool root; never a live process.
#   1. a fake id-less process: a dry run (the default) ends nothing and logs;
#      with the reference and the matching start it and its child are ended,
#      its parent is not, the log holds the reference
#   2. a reused pid (another start time) is refused, it runs on
#   3. no reference, a reference that is no message id, no start: refused (2)
#   4. a process or a child that carries an agent id: refused, it runs on
#   5. a process under a tmux pane: refused; a tmux that cannot be asked:
#      refused; a pid that does not run, pid 1, the caller: refused
#   6. the orc action do_spl_idless_process_close: a dry run by default
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
SUT="$T_SCRIPTS/close-idless-process.sh"
PIDS="$T_TMP/pids"
LOG="$SPOOL_ROOT/.close-idless/close.log"
REF=8df2aabf
mkdir -p "$PIDS"
finish() {
  local f p
  for f in "$PIDS"/*; do
    [ -e "$f" ] || continue
    p="$(cat "$f")"; [ -n "$p" ] && kill -KILL "$p" 2>/dev/null
  done
  t_cleanup
}
trap finish EXIT

runs() { ! pid_gone "$1"; }
start_of() { awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$1/stat"; }
pid_of() { cat "$PIDS/$1"; }
# stub NAME [ENV=VAL ...]: a parent in its own session (no pane, as after a
# tmux restart) that waits on the stub and its child, then runs on; NAME.p,
# NAME, NAME.c
stub() {
  local n="$1"; shift
  # shellcheck disable=SC2016 # the inner shell expands them
  env "$@" PIDS="$PIDS" setsid bash -c '
    echo "$$" >"$PIDS/$1.p"
    ( ( echo "$BASHPID" >"$PIDS/$1.c"; exec -a idless-child sleep 600 ) & echo "$BASHPID" >"$PIDS/$1"; exec -a idless-stub sleep 601 ) &
    wait; exec -a idless-parent sleep 604' _ "$n" </dev/null >/dev/null 2>&1 &
  disown
  wait_event 10 test -s "$PIDS/$n.c" && wait_event 10 test -s "$PIDS/$n" && wait_event 10 test -s "$PIDS/$n.p"
}
close() { bash "$SUT" "$@" 2>&1; }

# --- 1. the id-less process -----------------------------------------------------------
stub s1
p="$(pid_of s1)"; st="$(start_of "$p")"
out="$(close --pid "$p" --start "$st" --approval "$REF")"; eq "1. a dry run (the default) exits 0" 0 "$?"
has "1. ...names pid and start" "would end pid $p start $st" "$out"
check "1. ...the process runs on" runs "$p"
has "1. ...the dry run is logged with its reference" "$REF	dry-run	would end" "$(cat "$LOG" 2>/dev/null)"

out="$(close --pid "$p" --start "$st" --approval "$REF" --apply)"; eq "1. --apply with the reference and the start exits 0" 0 "$?"
has "1. ...says it ended it" "ended pid $p start $st, approved by $REF" "$out"
check "1. the process is gone" wait_event 10 pid_gone "$p"
check "1. its child is gone" wait_event 10 pid_gone "$(pid_of s1.c)"
check "1. its parent runs on" runs "$(pid_of s1.p)"
has "1. the log holds the reference before the end" "$p	$st	$REF	apply	ending" "$(cat "$LOG")"
has "1. ...and the end" "$p	$st	$REF	apply	ended" "$(cat "$LOG")"

# --- 2. a reused pid -------------------------------------------------------------------
stub s2
p="$(pid_of s2)"; st="$(start_of "$p")"
out="$(close --pid "$p" --start "$((st - 1))" --approval "$REF" --apply)"; eq "2. another start time is refused (3)" 3 "$?"
has "2. ...naming both starts" "runs with start $st, not $((st - 1))" "$out"
check "2. ...the process runs on" runs "$p"
has "2. ...the refusal is logged" "$p	$((st - 1))	$REF	apply	refused" "$(cat "$LOG")"

# --- 3. no reference ---------------------------------------------------------------------
out="$(close --pid "$p" --start "$st" --apply)"; eq "3. no reference is refused (2)" 2 "$?"
has "3. ...saying so" "no approval reference" "$out"
out="$(close --pid "$p" --start "$st" --approval "please" --apply)"; eq "3. a reference that is no msg id is refused (2)" 2 "$?"
out="$(close --pid "$p" --approval "$REF" --apply)"; eq "3. no start time is refused (2)" 2 "$?"
check "3. ...the process runs on" runs "$p"

# --- 4. an agent id: SPL-8341's close, not this one ----------------------------------------
stub s4 SPOOL_AGENT_ID=c-901
p4="$(pid_of s4)"
out="$(close --pid "$p4" --start "$(start_of "$p4")" --approval "$REF" --apply)"; eq "4. a process with an agent id is refused (3)" 3 "$?"
has "4. ...pointing at the id's close" "tmux-close-window.sh --agent c-901 --retire" "$out"
check "4. ...it runs on" runs "$p4"
stub s5 MCP_BOT_AGENT_ID=c-902
p5="$(pid_of s5.p)"
out="$(close --pid "$p5" --start "$(start_of "$p5")" --approval "$REF" --apply)"; eq "4. a tree that carries a bot id is refused (3)" 3 "$?"
check "4. ...its child runs on" runs "$(pid_of s5)"

# --- 5. a window, a blind tmux, what is never ended -------------------------------------------
t_tmux
pane="$(t_window "w-idless" "exec -a idless-pane sleep 603")"
pp="$(tmux -S "$SPOOL_TMUX_SOCKET" display-message -p -t "$pane" '#{pane_pid}')"
out="$(close --pid "$pp" --start "$(start_of "$pp")" --approval "$REF" --apply)"; eq "5. a process in a pane is refused (3)" 3 "$?"
has "5. ...naming the pane" "runs in pane $pane" "$out"
check "5. ...it runs on" runs "$pp"
out="$(close --pid "$p" --start "$st" --approval "$REF" --apply)"; eq "5. the id-less stub beside a live server is ended (0)" 0 "$?"
check "5. ...it is gone" wait_event 10 pid_gone "$p"
(
  . "$T_FEAT/lib/idless-process.inc.sh"
  stub s6 >/dev/null
  q="$(pid_of s6)"
  printf '#!/usr/bin/env bash\necho "error connecting to socket (Permission denied)" >&2; exit 1\n' >"$T_TMP/blind-tmux"
  # shellcheck disable=SC2034 # ilp_close reads it
  ILP_TM=(bash "$T_TMP/blind-tmux")
  out="$(ilp_close "$q" "$(start_of "$q")" "$REF" 0 2>&1)"; eq "5. a tmux that cannot be asked is refused (3)" 3 "$?"
  has "5. ...saying why" "could not be asked" "$out"
  check "5. ...it runs on" runs "$q"
  echo "$T_PASS $T_FAIL" >"$T_TMP/sub"
)
read -r T_PASS T_FAIL <"$T_TMP/sub"
( exec sleep 0 ) & dead=$!; wait "$dead"
out="$(close --pid "$dead" --start 1 --approval "$REF" --apply)"; eq "5. a pid that does not run is refused (3)" 3 "$?"
out="$(close --pid 1 --start "$(start_of 1)" --approval "$REF" --apply)"; eq "5. pid 1 is refused (3)" 3 "$?"
out="$(close --pid "$$" --start "$(start_of "$$")" --approval "$REF" --apply)"; eq "5. the caller is refused (3)" 3 "$?"

# --- 6. the orc action ----------------------------------------------------------------------
stub s7
p7="$(pid_of s7)"
out="$(
  export PROJ_PATH="$T_REPO/csi-spl-orc"; do_log() { echo "$*"; }
  . "$T_REPO/csi-spl-orc/src/bash/run/spl-idless-process-close.func.sh"
  PROC_PID="$p7" PROC_START="$(start_of "$p7")" CLOSE_APPROVAL="$REF" do_spl_idless_process_close 2>&1
)"; eq "6. the action exits 0" 0 "$?"
has "6. ...as a dry run by default" "[dry-run] would end pid $p7" "$out"
check "6. ...the process runs on" runs "$p7"
out="$(
  export PROJ_PATH="$T_REPO/csi-spl-orc"; do_log() { echo "$*"; }
  . "$T_REPO/csi-spl-orc/src/bash/run/spl-idless-process-close.func.sh"
  PROC_PID="$p7" PROC_START="$(start_of "$p7")" DRY_RUN=0 do_spl_idless_process_close 2>&1
)"; eq "6. the action with no reference is refused (2)" 2 "$?"
check "6. ...the process runs on" runs "$p7"
out="$(
  export PROJ_PATH="$T_REPO/csi-spl-orc"; do_log() { echo "$*"; }
  . "$T_REPO/csi-spl-orc/src/bash/run/spl-idless-process-close.func.sh"
  PROC_PID="$p7" PROC_START="$(start_of "$p7")" CLOSE_APPROVAL="$REF" DRY_RUN=0 do_spl_idless_process_close 2>&1
)"; eq "6. the action with DRY_RUN=0 ends it" 0 "$?"
check "6. ...it is gone" wait_event 10 pid_gone "$p7"

t_done
