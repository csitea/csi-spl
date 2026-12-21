#!/usr/bin/env bash
# test-agent-top-status-cache.sh — the tmux status line's process starts
# (SPL-8421). tmux runs status-right's #(agent-top.sh --status-line) on each
# status redraw, up to once a second per client; measured on one box: 227 runs
# a minute, ~270 process starts each, 65 % of every exec on the box. A PATH
# shim logs each external command the script starts; the fixture is one
# client's minute of redraws: 60 calls with TMUX set, as tmux runs them.
#
#   1. 60 calls start the processes of ONE rebuild, not of 60 (the counting
#      gate; RED on the script before the cache: 60 x one rebuild)
#   2. every call prints the same line a fresh rebuild prints
#   3. CONTROL: AGENT_TOP_STATUS_TTL=0 rebuilds on every call (10 calls, 10 x)
#   4. a stale line is rebuilt: a state change shows after the TTL
#   5. another tmux server never reads this server's line
#   6. with the cache lock held by another caller, a stale line is printed
#      and nothing is rebuilt
#   7. no cache path known (TMUX unset, the socket only in the cfg file): the
#      line is printed and the call exits 0
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/lib.inc.sh"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$T_REPO/csi-spl-orc/src/bash/tests/wait-event.inc.sh"
t_sandbox
unset TMUX TMUX_PANE SPOOL_BOX_TAG BOX_TAG
export XDG_CONFIG_HOME="$T_TMP/cfg" SPOOL_ORCHESTRATOR_ID=CLE-01 AGENT_TOP_PIDFILE="$T_TMP/loop.pid"
TOP="$T_SCRIPTS/agent-top.sh"
fake() {  # KIND ID SCREEN-TEXT
  printf "printf '%%s\\\\n' '%s'; exec -a 'spawn-%s.sh %s' sleep 600" "$3" "$1" "$2"
}
t_tmux
t_window 'tbx: CLE-07 build x' "bash -c \"$(fake claude CLE-07 'esc to interrupt')\"" >/dev/null
t_window 'tbx: GRK-08 ask'     "bash -c \"$(fake grok GRK-08 'Do you want to proceed?')\"" >/dev/null
P3="$(t_window 'tbx: QWN-09 quiet' "bash -c \"$(fake qwen QWN-09 'ready')\"")"
t_window 'tbx: CLE-10 gone'    'sleep 600' >/dev/null
t_window 'tbx: CLE-00 orc'     'sleep 600' >/dev/null
t_window 'tbx: AGY-11 legacy'  "bash -c \"$(fake agy AGY-11 'ready')\"" >/dev/null
mkdir -p "$SPOOL_ROOT/CLE-01/inbox"
# tmux sets TMUX=<socket>,<pid>,<session> for its #() jobs.
TMUX_JOB="$SPOOL_TMUX_SOCKET,1,0"

# The shim: one log line per external command the script starts.
SHIM="$T_TMP/shim"; LOG="$T_TMP/starts.log"; mkdir -p "$SHIM"
for c in awk cat cut date dirname find flock git grep head id mv ps readlink sed sort stat tac tail tmux tr uniq wc xargs; do
  real="$(command -v "$c")" || continue
  printf '#!/bin/sh\necho %s >>"%s"\nexec %s "$@"\n' "$c" "$LOG" "$real" >"$SHIM/$c"
  chmod +x "$SHIM/$c"
done
cache="$SPOOL_TMUX_SOCKET.agent-top-status"
# The rebuild holds the cache lock on an fd its process substitutions inherit
# (`read ... < <(grep . | count_states)`), and bash does not wait for those:
# under load one outlives its call, and the next call finds the lock held,
# prints the stale line and rebuilds nothing (1 start, "flock"). That is the
# design for concurrent tmux clients, not what 1 and 3 count (SPL-8813: 10
# TTL-0 calls read 1274 = 8 x 159 + 2 x 1 at load ~58). So each call starts
# once no earlier call holds the lock: the calls are one after another, as
# the counts assume.
lock_free() { flock -n "$cache.lock" true; }
starts() {  # N [ENV=VAL ...] -> process starts of N status-line calls
  local n="$1" i; shift
  : >"$LOG"
  for ((i = 0; i < n; i++)); do
    wait_event 30 lock_free || echo "# cache lock still held before call $i" >&2
    env "$@" PATH="$SHIM:$PATH" TMUX="$TMUX_JOB" bash "$TOP" --status-line >/dev/null 2>&1
  done
  wc -l <"$LOG" | tr -d ' '
}

# --- 1 ------------------------------------------------------------------------------
rm -f "$cache"; one="$(starts 1 AGENT_TOP_STATUS_TTL=3600)"
rm -f "$cache"; sixty="$(starts 60 AGENT_TOP_STATUS_TTL=3600)"
echo "# process starts: 1 call = $one, 60 calls = $sixty (before the cache: 60 x $one = $((60 * one)))"
check "1. one rebuild starts processes (the shim sees them)" test "$one" -gt 20
eq "1. 60 calls in one TTL start the processes of one rebuild" "$one" "$sixty"

# --- 2 ------------------------------------------------------------------------------
want="$(SPOOL_TMUX_SOCKET="$SPOOL_TMUX_SOCKET" bash "$TOP" --status-line)"
eq "2. the fresh line counts the fixture" "agents 6  >1 ?1 !1 .2  orc=1" "$want"
outs="$(for _ in 1 2 3; do TMUX="$TMUX_JOB" bash "$TOP" --status-line; done | sort -u)"
eq "2. a cached call prints the same line" "$want" "$outs"

# --- 3 ------------------------------------------------------------------------------
rm -f "$cache"; nocache="$(starts 10 AGENT_TOP_STATUS_TTL=0)"
echo "# process starts: 10 calls with TTL 0 = $nocache"
check "3. CONTROL: TTL 0 rebuilds on every call ($nocache >= 10 x $one)" test "$nocache" -ge $((10 * one))

# --- 4 ------------------------------------------------------------------------------
TMUX="$TMUX_JOB" bash "$TOP" --status-line >/dev/null
tmux -S "$SPOOL_TMUX_SOCKET" respawn-pane -k -t "$P3" "bash -c \"$(fake qwen QWN-09 'esc to interrupt')\""
is_busy() { [ "$(bash "$TOP" 2>/dev/null | awk '$1=="QWN-09"{print $3}')" = busy ]; }
check "4. the fixture pane now reads busy" wait_event 20 is_busy
eq "4. within the TTL the cached line stands" "$want" "$(TMUX="$TMUX_JOB" bash "$TOP" --status-line)"
eq "4. past the TTL the line is rebuilt" "agents 6  >2 ?1 !1 .1  orc=1" \
  "$(AGENT_TOP_STATUS_TTL=0 TMUX="$TMUX_JOB" bash "$TOP" --status-line)"

# --- 5 ------------------------------------------------------------------------------
S2="$T_TMP/s2.sock"; tmux -S "$S2" -f /dev/null new-session -d 'sleep 600'
eq "5. another server gets its own line" "agents 0  >0 ?0 !0 .0  orc=0" "$(TMUX="$S2,1,0" bash "$TOP" --status-line)"
tmux -S "$S2" kill-server

# --- 6 ------------------------------------------------------------------------------
printf '%s\t%s\n' 1 'stale line' >"$cache"
exec 9>>"$cache.lock"; flock -n 9
: >"$LOG"
eq "6. lock held elsewhere: the stale line is printed" "stale line" \
  "$(PATH="$SHIM:$PATH" TMUX="$TMUX_JOB" bash "$TOP" --status-line 2>/dev/null)"
eq "6. ... and only the lock attempt ran, no rebuild" "flock" "$(sort -u "$LOG" | tr '\n' ' ' | sed 's/ $//')"
exec 9>&-

# --- 7 ------------------------------------------------------------------------------
# A CLI call from a plain shell: TMUX unset, the socket only in the cfg file, so
# no cache path is known. The line is printed and the call exits 0 (W1, R7 bababf93).
mkdir -p "$XDG_CONFIG_HOME/spool-agent"
printf 'SPOOL_TMUX_SOCKET=%s\n' "$SPOOL_TMUX_SOCKET" >"$XDG_CONFIG_HOME/spool-agent/env"
out7="$(env -u TMUX -u SPOOL_TMUX_SOCKET bash "$TOP" --status-line)"; rc7=$?
eq "7. no cache path known: the line is printed" "agents 6  >2 ?1 !1 .1  orc=1" "$out7"
eq "7. ... and the call exits 0" 0 "$rc7"
rm -f "$XDG_CONFIG_HOME/spool-agent/env"
t_done
