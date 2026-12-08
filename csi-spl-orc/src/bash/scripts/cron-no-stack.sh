#!/usr/bin/env bash
# cron-no-stack.sh - run a crontab job at most once at a time (SPL-4495). Every
# every-minute and every-few-minute line the box installers write runs its job
# through this wrapper, each line on its own lock file:
#
#   cron-no-stack.sh <lock file> <command> [args...]
#
# It takes `flock -n` on <lock file> and writes the holder (pid, start epoch,
# job) into it. While an earlier run of the same line still holds it, the new
# start exits 0 at once and writes one SKIP line (to the line's own log). Else
# it runs <command> and exits with its code. The lock lives on an fd of this
# wrapper only: <command> runs with that fd closed, so a daemon it leaves
# behind never holds the lock, and the lock goes when <command> returns.
#
# A holder older than its max is stuck: the start writes a STUCK line, exits 3
# and sends one spool note per stuck holder, so a hung job never reads as a
# quiet, healthy line (review W1). The max is the holder's own `max=` when its
# record carries one, else CRON_NO_STACK_MAX_S: a job that runs long by design
# (the file follower, its run_s) declares its own with
# spl_cron_no_stack_declare_max, which rewrites the record of the lock this
# wrapper names to the job in CRON_NO_STACK_LOCK (SPL-4768).
#
# Why: on 2026-10-31 a slow box stacked 111 copies of the every-minute runner
# CPU budget line, 75 seat alarms, 25 box stats and 13 lane rotations (load
# 467 on 16 cores): a job that lasts longer than its period piles up.
#
# Env:
#   CRON_NO_STACK_MAX_S: holder age that counts as stuck (default 1800), for
#     a holder whose record carries no max= of its own.
#   CRON_NO_STACK_ALERT_TO: spool recipient (default "orchestrator").
#   CRON_NO_STACK_ALERT_FROM: spool sender, an agent id (default $SPOOL_AGENT_ID,
#     else LEASE_ORCH of $SPOOL_ROOT/dispatch/lease.conf).
#   CRON_NO_STACK_ALERT_TASK: spool task id (default "cron-no-stack").
#   CRON_NO_STACK_ALERT_SEND_BIN: spool-send.sh or a compatible tool (default
#     the orc spool-send.sh next to this script); "none" sends nothing.
#   CRON_NO_STACK_SHED_FILE: the CPU guard's switch (default
#     $SPOOL_ROOT/.cpu-guard/shed). While it exists, a job it names (one per
#     line, the basename of the job's script; `#` lines are comments) is not
#     run: one SHED line, exit 0. cpu-guard-cron.sh writes it while the box is
#     over its CPU band and removes it below (SPL-7426); it never sheds itself.
#     No file: one test, no fork.
#
# Exit: <command>'s code, 0 on a skip or a shed, 2 usage (no lock or command, no flock,
# the lock file cannot be opened), 3 the holder is stuck.
set -uo pipefail

# spl_box_name: the box name from the config, never the hostname (SPL-4201)
# Parameter expansion, not dirname/basename/date/mkdir/rm on the run path:
# every frequent cron line starts here, each fork counts (SPL-7426).
_here="${0%/*}"; [ "$_here" = "$0" ] && _here=.
_box_lib="$_here/../../../lib/bash/funcs/spl-desk-box.func.sh"
# shellcheck source=/dev/null
[ -r "$_box_lib" ] && source "$_box_lib"
box() { if declare -F spl_box_name >/dev/null; then spl_box_name; else hostname -s; fi; }

SPOOL_ROOT="${SPOOL_ROOT:-/var/spool-hub}"; export SPOOL_ROOT

say() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# alert_from: the sender of the stuck note. spool-send.sh takes only an agent
# id, so a <job>@<box> default is refused (R7 W2). As reliability-check-cron.sh:
# CRON_NO_STACK_ALERT_FROM, else SPOOL_AGENT_ID, else this box's orchestrator
# seat, LEASE_ORCH of the lease conf. rc 1 when none is an agent id.
alert_from() {
  local id
  for id in "${CRON_NO_STACK_ALERT_FROM:-}" "${SPOOL_AGENT_ID:-}" \
    "$(sed -n 's/^LEASE_ORCH=//p' "$SPOOL_ROOT/dispatch/lease.conf" 2>/dev/null | tail -1)"; do
    [[ "$id" =~ ^([acgmq]-[0-9]{3}|[A-Z]{2,4}-[0-9]+)$ ]] && { printf '%s' "$id"; return 0; }
  done
  return 1
}

# alert_stuck <body>: one spool note per stuck holder; the marker
# <lock>.stuck keeps the holder record it was sent for.
alert_stuck() {
  local rec="$1" body="$2" marker="$lock.stuck"
  [ "$(cat "$marker" 2>/dev/null)" = "$rec" ] && { say "INFO the alert for this stuck holder was sent already ($marker)"; return 0; }
  local send="${CRON_NO_STACK_ALERT_SEND_BIN:-$_here/../features/spawn-agents/scripts/spool-send.sh}"
  [ "$send" = none ] && return 0
  [ -f "$send" ] || { say "WARN no spool-send.sh at $send: stuck alert not sent"; return 0; }
  local from; from="$(alert_from)" || { say "WARN no agent id to send the stuck alert from (CRON_NO_STACK_ALERT_FROM, SPOOL_AGENT_ID, LEASE_ORCH of $SPOOL_ROOT/dispatch/lease.conf): not sent"; return 0; }
  if bash "$send" \
    --from "$from" \
    --to "${CRON_NO_STACK_ALERT_TO:-orchestrator}" --kind note \
    --task "${CRON_NO_STACK_ALERT_TASK:-cron-no-stack}" --body "$body" >/dev/null 2>&1; then
    printf '%s\n' "$rec" >"$marker"
    say "INFO stuck alert sent"
  else
    say "WARN the stuck alert failed to send via $send"
  fi
}

[ "$#" -ge 2 ] || { say "FATAL usage: cron-no-stack.sh <lock file> <command> [args...]"; exit 2; }
lock="$1"; shift
case "$lock" in /*) ;; *) say "FATAL the lock file must be an absolute path, got: '$lock'"; exit 2 ;; esac
# The CPU guard's one switch (SPL-7426): a shed job does not start at all.
shed_file="${CRON_NO_STACK_SHED_FILE:-$SPOOL_ROOT/.cpu-guard/shed}"
if [ -f "$shed_file" ]; then
  job="${1##*/}"
  case "$job" in bash | sh) job="${2:-}"; job="${job##*/}" ;; esac
  if [ "$job" != cpu-guard-cron.sh ]; then
    while IFS= read -r l || [ -n "$l" ]; do
      [ "$l" = "$job" ] && { say "SHED $job: the box is over its CPU band ($shed_file): this start exits"; exit 0; }
    done <"$shed_file"
  fi
fi
command -v flock >/dev/null 2>&1 || { say "FATAL flock is not installed: $1 not run"; exit 2; }
[ -d "${lock%/*}" ] || mkdir -p "${lock%/*}" 2>/dev/null
exec 9>>"$lock" || { say "FATAL cannot open the lock file $lock: $1 not run"; exit 2; }
if ! flock -n 9; then
  rec="$(head -n 1 "$lock" 2>/dev/null)"
  hpid="$(sed -n 's/.*pid=\([0-9]*\).*/\1/p' <<<"$rec")"
  hstart="$(sed -n 's/.*start=\([0-9]*\).*/\1/p' <<<"$rec")"
  hjob="$(sed -n 's/.*job=\([^ ]*\).*/\1/p' <<<"$rec")"
  max="$(sed -n 's/.* max=\([0-9][0-9]*\).*/\1/p' <<<"$rec")"
  # a max test(1) cannot compare (empty, not digits, over 9 digits) falls back
  # to the default, a bad default to 1800: a hung holder always alerts
  [[ "$max" =~ ^[0-9]{1,9}$ ]] || max="${CRON_NO_STACK_MAX_S:-1800}"
  [[ "$max" =~ ^[0-9]{1,9}$ ]] || max=1800
  max=$(( 10#$max ))
  if [[ "$hstart" =~ ^[0-9]+$ ]]; then
    age=$(( EPOCHSECONDS - hstart ))
    if [ "$age" -gt "$max" ]; then
      msg="STUCK ${hjob:-?} held $age s by pid ${hpid:-?} on $(box) (max $max s): $lock; this start of ${1##*/} exits 3"
      say "$msg"
      alert_stuck "$rec" "$msg"
      exit 3
    fi
  fi
  say "SKIP an earlier run of ${hjob:-${1##*/}} (pid ${hpid:-?}) still holds $lock: this start exits"
  exit 0
fi
[ ! -e "$lock.stuck" ] || rm -f "$lock.stuck"
printf 'pid=%s start=%s job=%s\n' "$$" "$EPOCHSECONDS" "${1##*/}" >"$lock"
CRON_NO_STACK_LOCK="$lock" "$@" 9>&-
