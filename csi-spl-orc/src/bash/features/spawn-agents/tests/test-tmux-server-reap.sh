#!/usr/bin/env bash
# A test's private tmux server never outlives it (SPL-7947). c-511's pre-push
# gate left a test server (/tmp/ppf.*/tmp.*/tmux.sock, test spool CLE-4441)
# and its notice strip (spool-notice-pane.sh + tail) running for about 2 h.
#   1. t_cleanup stops a pane that ignores SIGHUP (kill-server alone leaves
#      it: the RED of the old t_cleanup)
#   2. tmux_server_reap on the socket of a server whose test died before its
#      trap (SIGKILL): the server, a pane and that pane's child all end
#   3. CONTROL: a socket nothing answers on is skipped, rc 0, silent
#   4. SPL-8400: a test that holds a lock fd, starts t_tmux, a strip pane and
#      a pane that ignores TERM, then dies by SIGKILL (a gate's `timeout -k`):
#      its server holds no fd of it, and the home pane reaps the server and
#      every pane with its children (it never signals itself, so it lives to
#      KILL the stubborn one), no process of that sandbox is left and the
#      lock is free
# Every pid this test starts is recorded and stopped by pid in its own trap.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
. "$T_FEAT/lib/tmux-server-reap.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_FEAT/../../tests/wait-event.inc.sh"
W="$(mktemp -d)"
gone() { ! _tsr_alive "$1"; }
pids_of() { cat "$W"/*.pid 2>/dev/null; }
# shellcheck disable=SC2317 # run by the trap
w_cleanup() {
  local p v
  for p in $(pids_of); do kill -9 "$p" 2>/dev/null; done
  tmux -S "$W/s2/tmux.sock" kill-server 2>/dev/null
  tmux -S "$W/s5/tmux.sock" kill-server 2>/dev/null
  tmux -S "$W/s5q/tmux.sock" kill-server 2>/dev/null
  v="$(cat "$W/v.tmp" 2>/dev/null)"
  if [ -n "$v" ] && [ -d "$v" ]; then
    tmux_server_reap "$v/tmux.sock" >/dev/null
    rm -rf "$v"
  fi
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

# 4. a sandbox killed before its trap: a separate bash, so t_tmux's home pane
#    watches that process, not this one
cat >"$W/victim.sh" <<EOS
. "$T_HERE/lib.inc.sh"
t_sandbox
echo "\$T_TMP" >"$W/v.tmp"
exec 9>"$W/lock"; flock 9
t_tmux
t_window strip "sleep 600 | while read -r _; do :; done" >/dev/null
# a pane that ignores TERM: only KILL ends it, so a reaper that would KILL
# its own caller (the home pane) dies first and leaves this one behind
t_window stubborn "trap '' TERM HUP; sleep 600; :" >/dev/null
echo "\$SPOOL_ROOT" >"$W/v.root"
tmux -S "\$SPOOL_TMUX_SOCKET" display-message -p -t t:home '#{pane_pid}' >"$W/v.home"
{ tmux -S "\$SPOOL_TMUX_SOCKET" display-message -p '#{pid}'
  for p in \$(tmux -S "\$SPOOL_TMUX_SOCKET" list-panes -a -F '#{pane_pid}'); do echo "\$p"; ps -o pid= --ppid "\$p"; done
} | tr -d ' ' >"$W/v.left"
for p in \$(cat "$W/v.left"); do ls -l "/proc/\$p/fd/" 2>/dev/null; done | grep -cF "$W/lock" >"$W/v.lockfds"
kill -KILL \$\$
EOS
{ bash "$W/victim.sh" >/dev/null 2>&1; } 2>/dev/null; rc=$?
eq "4. the sandbox died by SIGKILL, before its trap" 137 "$rc"
check "4. ...its server and panes were running: server, home, strip, stubborn and their children" test "$(grep -c . "$W/v.left")" -ge 6
eq "4. the server and its panes hold no fd of the test (its lock)" 0 "$(cat "$W/v.lockfds")"
all_gone() { local p; for p in $(cat "$W/v.left"); do _tsr_alive "$p" && return 1; done; return 0; }
# Wait on the reap's own end, the home pane's exit, not on a wall time
# (SPL-8499): the reaper's TERM grace counts polls that each run ps once per
# pid (the server's tree lists every pane a second time), and the stubborn
# pane always uses the whole grace. Its "2 s" took 11 s for 13 pids at load
# 12 and the whole reap 16-17 s here; a 15 s wait failed at load 38. 120 s
# is only a cap. Once the home pane is gone every KILL was sent: all_gone
# then gets 2 s for the kernel, so a process the reap left still fails it.
home_gone() { ! _tsr_alive "$(cat "$W/v.home")"; }
check "4. the home pane had a pid" grep -qxE '[0-9]+' "$W/v.home"
check "4. the home pane finished its reap and exited" wait_event 120 home_gone
check "4. the home pane reaped the server and every pane with its children (stubborn one too)" wait_event 2 all_gone
check "4. no process of that sandbox is left (SPOOL_ROOT=$(cat "$W/v.root"))" wait_event 5 env_idle "SPOOL_ROOT=$(cat "$W/v.root")"
check "4. the lock is free" flock -n "$W/lock" true

# 5. SPL-8607: deduplicated pids (each signalled at most once) and wall-clock
#    TERM grace (a slow ps / _tsr_alive no longer stretches a 1 s grace into
#    10+ s), while a TERM-ignoring pane is still KILLed; plus quick exit ends
#    a long grace early.
mkdir -p "$W/s5" "$W/bin"; S5="$W/s5/tmux.sock"
tmux -S "$S5" -f /dev/null new-session -d -s t -n home 'sleep 600'
tmux -S "$S5" new-window -d -t t: -n strip "sleep 600 | while read -r _; do :; done" >/dev/null
stub5_pane="$(tmux -S "$S5" new-window -d -t t: -n stubborn -P -F '#{pane_id}' "trap '' TERM HUP; sleep 600; :")"
STUB5="$(tmux -S "$S5" display-message -p -t "$stub5_pane" '#{pane_pid}')"
{ tmux -S "$S5" display-message -p '#{pid}'
  for x in $(tmux -S "$S5" list-panes -a -F '#{pane_pid}'); do echo "$x"; ps -o pid= --ppid "$x"; done
} | tr -d ' ' | sort -u >"$W/c5.pid"
cat >"$W/bin/ps" <<'EOS'
#!/usr/bin/env bash
case " $* " in *" -o stat="*) sleep 0.05 ;; esac
exec /usr/bin/ps "$@"
EOS
chmod +x "$W/bin/ps"
(
  PATH="$W/bin:$PATH"
  # shellcheck disable=SC2317 # overrides builtin kill inside this subshell
  kill() {
    printf '%s %s %s\n' "${EPOCHREALTIME//[!0-9]/}" "$1" "$2" >>"$W/c5.kills"
    builtin kill "$@"
  }
  out="$(TMUX_REAP_GRACE_S=1 tmux_server_reap "$S5")"
  printf '%s\n' "$out" >"$W/c5.out"
)
c5_out="$(cat "$W/c5.out")"
c5_t_term="$(awk '$2 == "-TERM" { print $1; exit }' "$W/c5.kills")"
c5_t_kill="$(awk '$2 == "-KILL" { print $1; exit }' "$W/c5.kills")"
c5_grace_ms=$(( (c5_t_kill - c5_t_term) / 1000 ))
has "5. the reap names the socket" "tmux-reap: $S5" "$c5_out"
check "5. the stubborn pane pid was read" grep -qxE '[0-9]+' <<<"$STUB5"
check "5. slow ps: 1 s grace ran at least ~1 s and stayed within grace + 1 s (${c5_grace_ms} ms in 900..2000 ms)" test "$c5_grace_ms" -ge 900 -a "$c5_grace_ms" -le 2000
check "5. the stubborn pane that ignores TERM was KILLed" gone "$STUB5"
check "5. stub recorded kill signals" test -s "$W/c5.kills"
check "5. stubborn pane received -KILL" grep -qE "^[0-9]+ -KILL ${STUB5}$" "$W/c5.kills"
dup_term="$(awk '$2 == "-TERM" { c[$3]++ } END { for (p in c) if (c[p] > 1) printf "%s:%d ", p, c[p] }' "$W/c5.kills")"
dup_kill="$(awk '$2 == "-KILL" { c[$3]++ } END { for (p in c) if (c[p] > 1) printf "%s:%d ", p, c[p] }' "$W/c5.kills")"
eq "5. no pid was sent -TERM twice" "" "$dup_term"
eq "5. no pid was sent -KILL twice" "" "$dup_kill"
while IFS= read -r x; do check "5. pid $x ended" gone "$x"; done <"$W/c5.pid"
# Quick exit: a 5 s grace ends early when panes exit on TERM
mkdir -p "$W/s5q"; S5Q="$W/s5q/tmux.sock"
tmux -S "$S5Q" -f /dev/null new-session -d -s t -n home 'sleep 600'
t0="${EPOCHREALTIME//[!0-9]/}"
TMUX_REAP_GRACE_S=5 tmux_server_reap "$S5Q" >/dev/null
t1="${EPOCHREALTIME//[!0-9]/}"
c5q_ms=$(( (t1 - t0) / 1000 ))
check "5. quick exit: 5 s grace ended early (${c5q_ms} ms < 2000 ms)" test "$c5q_ms" -lt 2000

t_done
