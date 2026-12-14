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
# A holder past its reclaim cap (its max x CRON_NO_STACK_RECLAIM_X) is frozen,
# not slow: the start ends THAT holder and runs (SPL-7576). On 2026-12-07 a
# done-claim-check holder froze in its box's dark window, its `timeout 600` child
# 5 h past its own timeout, and every start for 5 h exited 3: nothing could
# unlock it, since the kill guard refuses an agent's kill of a cron job. The
# job runs in its own session (setsid), its group id `pgid=` in the record,
# the holder's start time `st=` (field 22 of /proc/<pid>/stat) beside it. The
# reclaim signals only a pid that passes all three checks (R7 W1, SPL-7576):
# its argv is this wrapper on this lock (argv[0] or [1] is cron-no-stack.sh,
# the next one the lock), its fd 9 is the lock file and holds the flock (the
# fdinfo lock line), and its start time is the record's st= (checked again
# right before each signal: a reused pid is never signalled). Then it sends
# TERM and CONT to the job group (when its leader is the holder's child) and
# the holder (a stopped holder dies too), takes the lock, writes one RECLAIM
# line and sends one spool note. A failed check signals nothing: STUCK, exit
# 3. A holder under the cap is never touched.
#
# Why: on 2026-10-31 a slow box stacked 111 copies of the every-minute runner
# CPU budget line, 75 seat alarms, 25 box stats and 13 lane rotations (load
# 467 on 16 cores): a job that lasts longer than its period piles up.
#
# Env:
#   CRON_NO_STACK_MAX_S: holder age that counts as stuck (default 1800), for
#     a holder whose record carries no max= of its own.
#   CRON_NO_STACK_RECLAIM_X: the reclaim cap as a multiple of the max
#     (default 3); 0 never reclaims (a stuck holder only alerts).
#   CRON_NO_STACK_RECLAIM_WAIT_S: how long a reclaim waits for the lock after
#     each signal round, TERM then KILL (default 10).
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
#     A maximum shed time (SPL-7974): the header's `max_shed_s=N` (default
#     3600, 0 = none). A shed job whose lock record's last start= is N s old
#     or more, or that has no start on record, runs once anyway: one
#     SHED-OVERDUE line, then the normal run, whose record restarts the clock.
#     No file: one test, no fork.
#
# Exit: <command>'s code, 0 on a skip or a shed, 2 usage (no lock or command, no flock,
# the lock file cannot be opened), 3 the holder is stuck (or a reclaim failed).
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

# send_note <what> <body>: one spool note; rc 1 when it was not sent.
send_note() {
  local what="$1" body="$2"
  local send="${CRON_NO_STACK_ALERT_SEND_BIN:-$_here/../features/spawn-agents/scripts/spool-send.sh}"
  [ "$send" = none ] && return 1
  [ -f "$send" ] || { say "WARN no spool-send.sh at $send: $what alert not sent"; return 1; }
  local from; from="$(alert_from)" || { say "WARN no agent id to send the $what alert from (CRON_NO_STACK_ALERT_FROM, SPOOL_AGENT_ID, LEASE_ORCH of $SPOOL_ROOT/dispatch/lease.conf): not sent"; return 1; }
  if bash "$send" \
    --from "$from" \
    --to "${CRON_NO_STACK_ALERT_TO:-orchestrator}" --kind note \
    --task "${CRON_NO_STACK_ALERT_TASK:-cron-no-stack}" --body "$body" >/dev/null 2>&1; then
    say "INFO $what alert sent"
  else
    say "WARN the $what alert failed to send via $send"; return 1
  fi
}

# alert_stuck <rec> <body>: one spool note per stuck holder; the marker
# <lock>.stuck keeps the holder record it was sent for.
alert_stuck() {
  local rec="$1" body="$2" marker="$lock.stuck"
  [ "$(cat "$marker" 2>/dev/null)" = "$rec" ] && { say "INFO the alert for this stuck holder was sent already ($marker)"; return 0; }
  send_note stuck "$body" && printf '%s\n' "$rec" >"$marker"
  return 0
}

# stat_pp <pid>: "<ppid> <pgrp>" of a live process, from /proc (no fork)
stat_pp() {
  local s f
  s="$(<"/proc/$1/stat")" 2>/dev/null || return 1
  read -r -a f <<<"${s##*) }"
  printf '%s %s' "${f[1]}" "${f[2]}"
}

# proc_st <pid>: the process's start time, field 22 of /proc/<pid>/stat (clock
# ticks since boot), into $st; rc 1 when the pid is gone. No fork.
proc_st() {
  local s f; st=
  read -r s <"/proc/$1/stat" 2>/dev/null || return 1
  read -r -a f <<<"${s##*) }"; st="${f[19]}"
}

# holds_lock <pid>: rc 0 when the pid's fd 9 is $lock and holds a flock on it
# (the fdinfo of fd 9 has a FLOCK line on its own inode).
holds_lock() {
  local l ino=
  [ "/proc/$1/fd/9" -ef "$lock" ] || return 1
  while IFS= read -r l; do
    case "$l" in
      ino:*) ino="${l#ino:}"; ino="${ino//[[:space:]]/}" ;;
      lock:*FLOCK*) [ -n "$ino" ] && [[ "$l" == *":$ino "* ]] && return 0 ;;
    esac
  done <"/proc/$1/fdinfo/9" 2>/dev/null
  return 1
}

# pidfd_py: signal_holder through a pidfd (R7 W2): the pid is pinned by the
# pidfd FIRST, then its start time, argv and flock are checked on it, so a pid
# reused between the check and the signal is never signalled. The holder is
# stopped before its job group is signalled: a stopped holder cannot reap the
# group's leader, so the group id cannot be reused meanwhile. Prints one line
# per note; rc 0 signalled (a pid gone after the check is success: the lock
# frees), 1 nothing signalled, 4 no pidfd here.
# shellcheck disable=SC2016
pidfd_py='
import os, signal, sys, time
pid, st, pgid, sig, lock, delay = int(sys.argv[1]), sys.argv[2], sys.argv[3], getattr(signal, "SIG" + sys.argv[4]), sys.argv[5], float(sys.argv[6] or 0)
if not hasattr(os, "pidfd_open"): sys.exit(4)
def fields(p):
    s = open("/proc/%s/stat" % p).read()
    return s[s.rindex(")") + 2:].split()
def send(s):
    try: signal.pidfd_send_signal(fd, s)
    except ProcessLookupError: pass
def holds():
    a = open("/proc/%d/cmdline" % pid, "rb").read().split(b"\0")
    if not any(os.path.basename(a[i]) == b"cron-no-stack.sh" and a[i + 1] == os.fsencode(lock) for i in (0, 1) if i + 1 < len(a)): return False
    if not os.path.samefile("/proc/%d/fd/9" % pid, lock): return False
    ino = str(os.stat(lock).st_ino)
    return any("FLOCK" in l and (":" + ino + " ") in l for l in open("/proc/%d/fdinfo/9" % pid) if l.startswith("lock:"))
try:
    fd = os.pidfd_open(pid)
except OSError:
    print("WARN pid %d is no longer the holder of the record (start time gone, record %s): not signalled" % (pid, st)); sys.exit(1)
try:
    cur = fields(pid)[19]
    if cur != st:
        print("WARN pid %d is no longer the holder of the record (start time %s, record %s): not signalled" % (pid, cur, st)); sys.exit(1)
    if not holds():
        print("WARN pid %d does not run cron-no-stack.sh on %s holding its flock (pidfd check): not signalled" % (pid, lock)); sys.exit(1)
except OSError:
    print("WARN pid %d is no longer the holder of the record (start time gone, record %s): not signalled" % (pid, st)); sys.exit(1)
send(signal.SIGSTOP)
stopped = False
for _ in range(200):
    try: stopped = fields(pid)[0] in ("T", "t")
    except OSError: sys.exit(0)
    if stopped: break
    time.sleep(0.01)
if pgid.isdigit():
    if not stopped:
        print("WARN pid %d did not stop in 2 s: its job group %s not signalled" % (pid, pgid))
    else:
        try:
            g = fields(pgid)
            if g[1] == str(pid) and g[2] == pgid:
                os.killpg(int(pgid), sig); os.killpg(int(pgid), signal.SIGCONT)
        except (OSError, IndexError): pass
send(sig); time.sleep(delay); send(signal.SIGCONT)
'

# signal_holder <sig>: rc 1, nothing signalled, when the holder pid is not the
# process the record names (start time st=, argv, flock: it ended, the pid was
# reused). Else the holder's own job group (when the record names one whose
# leader is still the holder's child), then the holder; CONT after each, so a
# stopped process takes the signal. Never any other pid. rc 0 once the checks
# passed, whatever the signals find (R7 W1): a holder that TERM already ended
# fails the CONT with ESRCH, and the flock wait decides. Through a pidfd
# (pidfd_py) when python3 has one, else a start time check then kill(1), whose
# window between the two is the one pidfd closes (cron-no-stack.md section 5).
signal_holder() {
  local st l rc py="${CRON_NO_STACK_PYTHON:-python3}" delay="${CRON_NO_STACK_TEST_CONT_DELAY_S:-}"
  if [ "$py" != none ] && command -v "$py" >/dev/null 2>&1; then
    { "$py" -I -c "$pidfd_py" "$hpid" "$hst" "${hpgid:-}" "$1" "$lock" "$delay" 2>&1; echo "rc=$?"; } |
      while IFS= read -r l; do case "$l" in rc=*) exit "${l#rc=}" ;; *) say "$l" ;; esac; done
    rc=$?
    [ "$rc" = 4 ] || return "$(( rc != 0 ))"
  fi
  proc_st "$hpid" && [ "$st" = "$hst" ] || { say "WARN pid $hpid is no longer the holder of the record (start time ${st:-gone}, record $hst): not signalled"; return 1; }
  if [[ "$hpgid" =~ ^[0-9]+$ ]] && [ "$(stat_pp "$hpgid")" = "$hpid $hpgid" ]; then
    kill -s "$1" -- "-$hpgid" 2>/dev/null; kill -s CONT -- "-$hpgid" 2>/dev/null
  fi
  kill -s "$1" "$hpid" 2>/dev/null
  [ -z "$delay" ] || sleep "$delay"
  kill -s CONT "$hpid" 2>/dev/null
  return 0
}

# reclaim_holder: end a holder past its reclaim cap and take its lock (fd 9).
# rc 1, nothing signalled, when the record has no st= (an older wrapper), the
# pid does not run this wrapper on $lock, does not hold its flock, or is not
# the process the record names (a stale record, a reused pid); rc 1 when the
# lock stays held.
reclaim_holder() {
  local args=() own=0 i w="${CRON_NO_STACK_RECLAIM_WAIT_S:-10}"
  [[ "$w" =~ ^[0-9]{1,4}$ ]] || w=10
  [[ "$hpid" =~ ^[0-9]+$ && "$hst" =~ ^[0-9]+$ ]] || { say "WARN the record of $lock names no pid or no start time st= (an older wrapper): nothing reclaimed"; return 1; }
  mapfile -d '' args <"/proc/$hpid/cmdline" 2>/dev/null
  for i in 0 1; do
    [ "${args[i]-}" ] && [ "${args[i]##*/}" = cron-no-stack.sh ] && [ "${args[i+1]-}" = "$lock" ] && own=1
  done
  [ "$own" = 1 ] || { say "WARN pid $hpid does not run cron-no-stack.sh on $lock: nothing reclaimed"; return 1; }
  holds_lock "$hpid" || { say "WARN pid $hpid does not hold the flock of $lock: nothing reclaimed"; return 1; }
  [[ "$hpgid" =~ ^[0-9]+$ ]] || say "INFO the record names no job group: ending pid $hpid alone"
  signal_holder TERM || return 1
  flock -w "$w" 9 && return 0
  say "WARN the holder kept $lock $w s after TERM: KILL"
  signal_holder KILL || return 1
  flock -w "$w" 9
}

[ "$#" -ge 2 ] || { say "FATAL usage: cron-no-stack.sh <lock file> <command> [args...]"; exit 2; }
lock="$1"; shift
case "$lock" in /*) ;; *) say "FATAL the lock file must be an absolute path, got: '$lock'"; exit 2 ;; esac
# shed_overdue: rc 0 when the shed $job last started max_shed s ago or more
# (its lock record's start=, read with builtins) or has no start on record:
# it then runs once anyway (SPL-7974). max_shed 0: never (no maximum).
shed_overdue() {
  local r="" age
  ((max_shed > 0)) || return 1
  [ -f "$lock" ] && { IFS= read -r r <"$lock" || true; }
  if [[ "$r" =~ (^|\ )start=([0-9]{1,12})(\ |$) ]]; then
    age=$((EPOCHSECONDS - 10#${BASH_REMATCH[2]}))
    ((age >= max_shed)) || return 1
    say "SHED-OVERDUE $job: shed, but its last start was $age s ago (max_shed_s $max_shed, $shed_file): this start runs once"
  else
    say "SHED-OVERDUE $job: shed, but no start on record in $lock (max_shed_s $max_shed, $shed_file): this start runs once"
  fi
}

# The CPU guard's one switch (SPL-7426): a shed job does not start at all,
# unless it is overdue: its header's max_shed_s (default 3600) since its last
# start (SPL-7974).
shed_file="${CRON_NO_STACK_SHED_FILE:-$SPOOL_ROOT/.cpu-guard/shed}"
if [ -f "$shed_file" ]; then
  job="${1##*/}"
  case "$job" in bash | sh) job="${2:-}"; job="${job##*/}" ;; esac
  if [ "$job" != cpu-guard-cron.sh ]; then
    max_shed=3600
    while IFS= read -r l || [ -n "$l" ]; do
      [[ "$l" =~ ^#.*\ max_shed_s=([0-9]{1,7})(\ |$) ]] && max_shed=$((10#${BASH_REMATCH[1]}))
      [ "$l" = "$job" ] || continue
      shed_overdue && break
      say "SHED $job: the box is over its CPU band ($shed_file): this start exits"; exit 0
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
  hpgid="$(sed -n 's/.* pgid=\([0-9]*\).*/\1/p' <<<"$rec")"
  hst="$(sed -n 's/.* st=\([0-9]*\).*/\1/p' <<<"$rec")"
  max="$(sed -n 's/.* max=\([0-9][0-9]*\).*/\1/p' <<<"$rec")"
  # a max test(1) cannot compare (empty, not digits, over 9 digits) falls back
  # to the default, a bad default to 1800: a hung holder always alerts
  [[ "$max" =~ ^[0-9]{1,9}$ ]] || max="${CRON_NO_STACK_MAX_S:-1800}"
  [[ "$max" =~ ^[0-9]{1,9}$ ]] || max=1800
  max=$(( 10#$max ))
  if [[ "$hstart" =~ ^[0-9]+$ ]]; then
    age=$(( EPOCHSECONDS - hstart ))
    rx="${CRON_NO_STACK_RECLAIM_X:-3}"
    [[ "$rx" =~ ^[0-9]{1,3}$ ]] || rx=3
    cap=$(( max * 10#$rx ))
    if [ "$cap" -gt 0 ] && [ "$age" -gt "$cap" ]; then
      msg="RECLAIM ${hjob:-?} held $age s by pid ${hpid:-?} on $(box), past its cap $cap s (max $max s x $rx): $lock; this start ends that holder and runs ${1##*/}"
      say "$msg"
      if reclaim_holder; then
        send_note reclaim "$msg"
        reclaimed=1
      else
        say "STUCK the reclaim of $lock failed: this start of ${1##*/} exits 3"
        alert_stuck "$rec" "STUCK ${hjob:-?} held $age s by pid ${hpid:-?} on $(box): the reclaim failed: $lock"
        exit 3
      fi
    elif [ "$age" -gt "$max" ]; then
      msg="STUCK ${hjob:-?} held $age s by pid ${hpid:-?} on $(box) (max $max s): $lock; this start of ${1##*/} exits 3"
      say "$msg"
      alert_stuck "$rec" "$msg"
      exit 3
    fi
  fi
  if [ "${reclaimed:-0}" != 1 ]; then
    say "SKIP an earlier run of ${hjob:-${1##*/}} (pid ${hpid:-?}) still holds $lock: this start exits"
    exit 0
  fi
fi
[ ! -e "$lock.stuck" ] || rm -f "$lock.stuck"
job="${1##*/}"
proc_st "$$"
printf 'pid=%s start=%s job=%s st=%s\n' "$$" "$EPOCHSECONDS" "$job" "$st" >"$lock"
# The job in its own session, so a reclaim ends its group and nothing else:
# the child adds its pid, the new group id, to the record before it execs
# setsid (no fork: the child is no group leader), and the job runs from there.
{ printf 'pid=%s start=%s job=%s pgid=%s st=%s\n' "$$" "$EPOCHSECONDS" "$job" "$BASHPID" "$st" >"$lock"
  CRON_NO_STACK_LOCK="$lock" exec setsid "$@"; } 9>&- &
cpid=$!
# A signal to this wrapper (cron's group stopped, a reclaim) reaches the job.
trap 'kill -s TERM -- "-$cpid" 2>/dev/null' TERM HUP INT
wait "$cpid"; rc=$?
while kill -0 "$cpid" 2>/dev/null; do wait "$cpid"; rc=$?; done
exit "$rc"
