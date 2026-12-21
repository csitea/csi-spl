#!/usr/bin/env bash
# test-agent-winch-leak.sh - test-agent-winch.sh leaves no probe behind
# (SPL-8786): after a full run, and after a TERM and a KILL midway, no process
# of its `sudo su --pty` hop is left. Each run leaked one endless loop before;
# 165 of them had piled up on one box.
#
# It reads the run's own /tmp/winch.XXXXXX from that run's private tmux server
# (winch-<pid of the run>), so it never counts or stops another run's probe.
# WINCH_LEAK_T_SUITE points it at another copy of the suite: the control run
# against the pre-fix one must go RED.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITE="${WINCH_LEAK_T_SUITE:-$HERE/test-agent-winch.sh}"
# shellcheck source=../../../tests/wait-event.inc.sh
. "$HERE/../../../tests/wait-event.inc.sh"
PASS=0; FAIL=0; SKIP=0
ok()   { PASS=$((PASS+1)); printf 'ok   - %s\n' "$1"; }
nok()  { FAIL=$((FAIL+1)); printf 'FAIL - %s\n' "$1"; [ -n "${2:-}" ] && printf '       %s\n' "$2"; return 0; }
skip() { SKIP=$((SKIP+1)); printf 'skip - %s\n' "$1"; }
done_() { echo "-- $(basename "$0"): ${PASS} passed, ${FAIL} failed, ${SKIP} skipped"; [ "$FAIL" -eq 0 ]; exit $?; }

# The suite's own conditions: without them it starts no probe.
command -v tmux >/dev/null 2>&1 || { skip "no tmux"; done_; }
AGENT="${WINCH_AGENT_USER:-$(stat -c %U "$HERE")}"
if [ -z "$AGENT" ] || [ "$AGENT" = "$(id -un)" ] || ! getent passwd "$AGENT" >/dev/null; then
  skip "leak: no distinct agent user here"; done_
fi
[ "$(id -u)" -eq 0 ] || sudo -n su - "$AGENT" -c true >/dev/null 2>&1 \
  || { skip "leak: no passwordless sudo to $AGENT here"; done_; }
export WINCH_AGENT_USER="$AGENT"
unset TMUX TMUX_PANE

OUT="$(mktemp)"; RUN=""; LIVE=""; DIR=""  # LIVE: RUN is not yet reaped
probes() { pgrep -f "$DIR/probe.sh"; }
no_probes() { ! probes >/dev/null; }
probe_started() { grep -q '^start' "$DIR/log/su-dash.log" 2>/dev/null; }
find_dir() {  # the run's dir, from the command of its private server's pane
  DIR="$(tmux -L "winch-$RUN" list-panes -a -F '#{pane_start_command}' 2>/dev/null \
    | grep -oE '/tmp/winch\.[A-Za-z0-9]{6}' | sed -n 1p)"
  [ -n "$DIR" ]
}
sweep() {  # what a killed or leaking run left: its suite, server, probes, dir
  local p
  [ -n "$RUN" ] || return 0
  [ -z "$LIVE" ] || kill -s KILL "$RUN" 2>/dev/null
  tmux -L "winch-$RUN" kill-server 2>/dev/null
  if [ -n "$DIR" ]; then
    for p in $(probes); do
      # Only the probe itself: su and sudo above it end with it.
      [ "$(ps -o user= -p "$p" 2>/dev/null)" = "$AGENT" ] || continue
      if [ "$(id -u)" -eq 0 ]; then kill "$p"; else sudo -n -u "$AGENT" kill "$p"; fi
    done
    rm -rf "$DIR"
  fi
  RUN=""; LIVE=""; DIR=""
}
trap 'sweep; rm -f "$OUT"' EXIT

leak_case() {  # LABEL SIGNAL ("" = let the suite finish)
  local label="$1" sig="$2" rc
  bash "$SUITE" >"$OUT" 2>&1 & RUN=$!; LIVE=1
  if ! wait_event 20 find_dir || ! wait_event 20 probe_started; then
    nok "$label: the suite's su-dash probe started" "$(tr '\n' '|' < "$OUT")"; sweep; return
  fi
  [ -n "$sig" ] && kill -s "$sig" "$RUN"
  wait "$RUN" 2>/dev/null; rc=$?; LIVE=""
  if [ -z "$sig" ] && [ "$rc" -ne 0 ]; then nok "$label: the suite passes" "$(tr '\n' '|' < "$OUT")"; fi
  if [ -n "$sig" ] && [ "$rc" -le 128 ]; then nok "$label: the signal ended the suite midway" "rc $rc"; fi
  if wait_event 10 no_probes; then ok "$label: no probe process is left"
  else nok "$label: no probe process is left" "left: $(probes | tr '\n' ' ')($DIR)"; fi
  sweep
}

leak_case "full run" ""
leak_case "TERM midway" TERM
leak_case "KILL midway" KILL
done_
