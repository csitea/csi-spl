#!/usr/bin/env bash
# model-call-watch.sh — after a seat starts, read its session log until its
# first model call and stop the seat when that call ran another model than
# the one its start asked for (spec 184 section 11, SPL-7759). Run detached
# by spawn-window.sh and restore-core.inc.sh; never by hand on a live seat.
#
# Usage: model-call-watch.sh <SEAT> <VENDOR> <WANT> <PANE> [TASK]
#
# WANT "-": the model this start recorded, once the launcher wrote it at or
# after the start: agy's quota fallback (lifetime/agy-fallback.json .model),
# else lifetime/model.txt; "cli-default" there = nothing to check, exit 0.
#
# It polls the seat's own log (spool_model_seat_log: the newest log under the
# agent home whose head holds a seed typed to SEAT) every MODEL_WATCH_POLL_S
# (default 2) for up to MODEL_WATCH_WAIT_S (default 900). The first call at or
# after the start decides, so a seat costs at most that one call (agy writes
# the step when the call returns; the next is not sent before the tool runs):
#   same model  "ok <id>" in lifetime/model-check.txt, exit 0
#   another     the pane is stopped (MODEL_WATCH_STOP_CMD, else tmux
#               respawn-pane -k: the CLI ends, the window stays with the line
#               on it for a human), the line "<vendor> model mismatch: wanted
#               <id>, got <id>" in model-check.txt and the lane journal, one
#               alert (spool_model_alert, on TASK when given), exit 3
#   no call     "none within <s>s" in model-check.txt, exit 4: nothing stopped
#   no reader   (grok, mistral, qwen, codex) exit 2 at once, nothing written
#
# Env: SPOOL_ROOT, SPOOL_AGENT_HOME / SPOOL_AGENT_USER (where the logs are),
# MODEL_WATCH_SINCE (an epoch, default now - 5 s).
# Test: tests/test-model-guard.sh
set -uo pipefail
HERE="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=../lib/spool-env.inc.sh
. "$HERE/../lib/spool-env.inc.sh"
# shellcheck source=../lib/model-guard.inc.sh
. "$HERE/../lib/model-guard.inc.sh"

seat="${1:-}" vendor="${2:-}" want="${3:-}" pane="${4:-}" task="${5:-}"
[ -n "$seat" ] && [ -n "$vendor" ] && [ -n "$want" ] && [ -n "$pane" ] || {
  echo "usage: model-call-watch.sh <SEAT> <VENDOR> <WANT> <PANE> [TASK]" >&2; exit 1; }
SPOOL_ENV_NO_BINS=1 spool_env_resolve
case "$vendor" in agy|claude) ;; *) exit 2 ;; esac
since="${MODEL_WATCH_SINCE:-$(( $(date +%s) - 5 ))}"
wait_s="${MODEL_WATCH_WAIT_S:-900}" poll="${MODEL_WATCH_POLL_S:-2}"
life="$SPOOL_ROOT/$seat/lifetime"

record() {  # TEXT
  mkdir -p "$life" 2>/dev/null || true
  printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >"$life/model-check.txt" 2>/dev/null || true
}

stop_seat() {  # LINE
  if [ -n "${MODEL_WATCH_STOP_CMD:-}" ]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $MODEL_WATCH_STOP_CMD "$pane" "$1"; return 0
  fi
  spool_tmux_argv
  local msg
  printf -v msg '%q' "$1 -- the seat is stopped (SPL-7759); nothing else ran on it."
  "${SPOOL_TM[@]}" respawn-pane -k -t "$pane" "printf '%s\n' $msg; exec sleep 86400" 2>/dev/null || true
}

# The recorded model of this start, else nothing (not written yet).
recorded_want() {
  local f m
  f="$life/agy-fallback.json"
  if [ "$vendor" = agy ] && [ -r "$f" ] && (( $(stat -c %Y "$f" 2>/dev/null || echo 0) >= since )); then
    m="$(jq -r '.model // empty' "$f" 2>/dev/null)"
    [ -z "$m" ] || { printf '%s\n' "$m"; return 0; }
  fi
  f="$life/model.txt"
  [ -r "$f" ] && (( $(stat -c %Y "$f" 2>/dev/null || echo 0) >= since )) || return 1
  head -n1 "$f"
}

deadline=$(( $(date +%s) + wait_s ))
while :; do
  if [ "$want" = - ] && m="$(recorded_want)" && [ -n "$m" ]; then
    [ "$m" != cli-default ] || exit 0
    want="$m"
  fi
  if [ "$want" != - ] && log="$(spool_model_seat_log "$vendor" "$seat" "$since")"; then
    line="$(spool_model_call_check "$vendor" "$want" "$log" "$since")"; rc=$?
    case "$rc" in
      0) record "ok $want"; exit 0 ;;
      3) stop_seat "$line"
         record "$line"
         printf '%s model-call-watch %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$line" >>"$life/journal.log" 2>/dev/null || true
         spool_model_alert "$seat: $line" "$seat" "$task"
         echo "$line" >&2
         exit 3 ;;
    esac
  fi
  (( $(date +%s) < deadline )) || { record "none within ${wait_s}s"; exit 4; }
  sleep "$poll"
done
