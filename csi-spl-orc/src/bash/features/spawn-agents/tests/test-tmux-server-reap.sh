#!/usr/bin/env bash
# A test's private tmux server never outlives it (SPL-7947). c-511's pre-push
# gate left a test server (/tmp/ppf.*/tmp.*/tmux.sock, test spool CLE-4441)
# and its notice strip (spool-notice-pane.sh + tail) running for about 2 h.
#   1. t_cleanup stops a pane that ignores SIGHUP (kill-server alone leaves
#      it: the RED of the old t_cleanup)
#   2. tmux_server_reap on the socket of a server whose test died before its
#      trap (SIGKILL): the server, a pane and that pane's child all end
#   3. CONTROL: a socket nothing answers on is skipped, rc 0, silent
# Every pid this test starts is recorded and stopped by pid in its own trap.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_FEAT/lib/tmux-server-reap.inc.sh"
W="$(mktemp -d)"
gone() { ! _tsr_alive "$1"; }
pids_of() { cat "$W"/*.pid 2>/dev/null; }
# shellcheck disable=SC2317 # run by the trap
w_cleanup() {
  local p
  for p in $(pids_of); do kill -9 "$p" 2>/dev/null; done
  tmux -S "$W/s2/tmux.sock" kill-server 2>/dev/null
  rm -rf "$W"
}
trap w_cleanup EXIT

# 1. a sandbox whose pane ignores SIGHUP; its EXIT trap is t_cleanup
( t_sandbox
  t_tmux
  p="$(t_window hup "trap '' HUP; exec sleep 600")"
  tmux -S "$SPOOL_TMUX_SOCKET" display-message -p -t "$p" '#{pane_pid}' >"$W/hup.pid" )
P1="$(cat "$W/hup.pid")"
check "1. the HUP-ignoring pane had a pid" grep -qxE '[0-9]+' <<<"$P1"
check "1. t_cleanup stopped the pane that ignores SIGHUP" gone "$P1"

# 2. a server nobody cleaned up: a pane running a pipeline, as the notice strip
mkdir -p "$W/s2"; S2="$W/s2/tmux.sock"
tmux -S "$S2" -f /dev/null new-session -d -s t -n home 'sleep 600'
p="$(tmux -S "$S2" new-window -d -t t: -n strip -P -F '#{pane_id}' "sleep 600 | while read -r _; do :; done")"
tmux -S "$S2" display-message -p '#{pid}' >"$W/srv.pid"
tmux -S "$S2" list-panes -a -F '#{pane_pid}' >"$W/panes.pid"
SRV="$(cat "$W/srv.pid")"
for x in $(cat "$W/panes.pid"); do ps -o pid= --ppid "$x"; done | tr -d ' ' >"$W/kids.pid"
check "2. the strip pane has a child (the pipeline)" test -s "$W/kids.pid"
out="$(TMUX_REAP_GRACE_S=1 tmux_server_reap "$S2")"
has "2. the reap names the socket" "tmux-reap: $S2" "$out"
check "2. the server ended" gone "$SRV"
for x in $(cat "$W/panes.pid" "$W/kids.pid"); do check "2. pid $x of the server's panes ended" gone "$x"; done
check "2. the socket answers no more" bash -c "! tmux -S '$S2' list-sessions >/dev/null 2>&1"
[ -n "$p" ] || nok "2. the strip window was created"

# 3. CONTROL
: >"$W/plain"
out="$(tmux_server_reap "$W/none.sock" "$W/plain")"; rc=$?
eq "3. CONTROL: no server on the socket: rc 0" 0 "$rc"
eq "3. CONTROL: ... and nothing printed" "" "$out"

t_done
