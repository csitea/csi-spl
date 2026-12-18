#!/usr/bin/env bash
# The t_tmux fixture (lib.inc.sh) leaves nothing behind: its private tmux
# server, every process its panes started (a `sleep 600`, a pane child such as
# a notice strip and its `tail`) are gone once the test that made them has
# exited, whether it exits normally, on TERM, on INT or on HUP, and whether
# or not the test set its own EXIT trap after the fixture's (SPL-8466).
#
# Defect: on one box the orphan advisory and the runtime-tree check counted test
# fixtures as live work: `sleep 600` (ppid 1, SPOOL_TEST=1, SPOOL_ROOT=/tmp/...)
# 10 min after a spawn-agents test, and a test server under /tmp/ppf.*/
# tmux.sock with 6 spool-notice-pane.sh children 10 h after its gate was
# killed (msgs 7f183e7d, dffe3ce9, d1d0edfe).
#
# Each case runs a child test that sources lib.inc.sh, starts the fixture
# with a pane that forks a HUP- and TERM-deaf child, then ends one way. Right
# after the child is reaped (no wait for the home pane's 1 s poll), no process
# of this user may carry the child's SPOOL_ROOT in its environment or its
# socket on its command line. Only this user's own processes are read; the
# leftovers of a red run are stopped by pid at the end.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
LIB="$T_HERE/lib.inc.sh"
CHILD="$T_TMP/child.sh"
cat >"$CHILD" <<'EOS'
#!/usr/bin/env bash
# child.sh LIB OUT MODE [OWN_TRAP [PRE_TRAP]]
set -uo pipefail
. "$1"
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
[ -n "${5:-}" ] && trap "$5" EXIT
t_sandbox
t_tmux
# a pane whose child ignores HUP and TERM, like a notice strip's tail
t_window strip "bash -c 'trap \"\" HUP TERM; sleep 600 & exec sleep 600'" >/dev/null
[ -n "${4:-}" ] && trap "$4" EXIT
# ready once the strip pane's sleep has forked its sibling
forked() {
  local p
  p="$(tmux -S "$SPOOL_TMUX_SOCKET" list-panes -t t:strip -F '#{pane_pid}' 2>/dev/null)"
  [ -n "$p" ] && [ -n "$(ps -o pid= --ppid "$p")" ]
}
wait_event 20 forked || exit 3
printf '%s\n%s\n' "$SPOOL_ROOT" "$SPOOL_TMUX_SOCKET" >"$2.tmp" && mv "$2.tmp" "$2"
[ "$3" = exit ] && exit 0
exec 3<> <(:)
read -r -t 60 -u 3
EOS

# leftovers ROOT SOCK: this user's pids (not this test's) whose environ holds
# SPOOL_ROOT=ROOT or whose command line names SOCK
leftovers() {
  { grep -lzxF "SPOOL_ROOT=$1" /proc/[0-9]*/environ
    grep -lzxF "$2" /proc/[0-9]*/cmdline; } 2>/dev/null |
    while IFS=/ read -r _ _ p _; do [ -O "/proc/$p" ] && [ "$p" != "$$" ] && echo "$p"; done | sort -un
}
STRAYS=()
finish() {
  local p
  for p in "${STRAYS[@]}"; do kill -KILL "$p" 2>/dev/null; done
  t_cleanup
}
trap finish EXIT

# run_case N DESC MODE SIGNAL [OWN_TRAP [PRE_TRAP]]
run_case() {
  local n="$1" desc="$2" mode="$3" sig="$4" own="${5:-}" pre="${6:-}" out="$T_TMP/out.$1" pid root sock left
  # a job started with & ignores INT; the child gets its default back
  # grace 0: the deaf child gets its SIGKILL at once (the reap's own wait is
  # tmux-server-reap.inc.sh's, not under test here)
  TMUX_REAP_GRACE_S=0 env --default-signal=INT bash "$CHILD" "$LIB" "$out" "$mode" "$own" "$pre" >"$T_TMP/child.$n.log" 2>&1 &
  pid=$!
  if ! wait_event 30 test -s "$out"; then nok "$n. $desc: the child never started its fixture"; return; fi
  { read -r root; read -r sock; } <"$out"
  [ "$sig" != - ] && kill "-$sig" "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  left="$(leftovers "$root" "$sock" | tr '\n' ' ')"
  eq "$n. $desc: nothing of the fixture outlives the test" "" "$left"
  # shellcheck disable=SC2206
  STRAYS+=($left)
  [ -n "$own" ] && [ "$own" != - ] && has "$n. ... and the test's own EXIT trap still ran" "own-trap-ran" "$(cat "$T_TMP/child.$n.log")"
  [ -n "$pre" ] && has "$n. ... and the trap set before t_sandbox still ran" "pre-trap-ran" "$(cat "$T_TMP/child.$n.log")"
}

run_case 1 "a normal exit" exit -
run_case 2 "TERM mid-way" wait TERM
run_case 3 "INT mid-way" wait INT
run_case 4 "HUP mid-way" wait HUP
run_case 5 "a normal exit, the test set its own EXIT trap after t_tmux" exit - 'echo own-trap-ran'
run_case 6 "TERM mid-way, the test set its own EXIT trap after t_tmux" wait TERM 'echo own-trap-ran'
run_case 7 "INT mid-way, the test reset the EXIT trap after t_tmux" wait INT -
run_case 8 "TERM mid-way, the test set its EXIT trap before t_sandbox" wait TERM '' 'echo pre-trap-ran'

# 9. a ( subshell ): its t_sandbox never runs the parent's EXIT trap, and its
# own EXIT trap never runs t_cleanup on the sandbox it shares with the parent
# (an early head of this fix did both: test-tmux-server-reap.sh lost its files)
out9="$(env --default-signal=INT bash -c '
  . "$1"; t_sandbox; trap "echo parent-trap-ran" EXIT
  ( t_sandbox ) ; echo "after-sub: $(ls -d "$T_TMP" 2>/dev/null)"
  ( trap "echo sub-trap-ran" EXIT; : ); [ -d "$T_TMP" ] && echo "sandbox-kept"
' _ "$LIB" 2>&1)"
hasnt "9. a subshell t_sandbox does not run the parent's EXIT trap in the subshell" "parent-trap-ran
after-sub" "$out9"
has "9. ... a subshell's own EXIT trap runs" "sub-trap-ran" "$out9"
has "9. ... and leaves the parent's sandbox in place" "sandbox-kept" "$out9"
has "9. ... and the parent's own trap runs once, at its exit" "parent-trap-ran" "$out9"
t_done
