#!/bin/bash
#------------------------------------------------------------------------------
# Box-wide test-gate slots (SPL-7125, spec 071): at most N heavy test-gate runs
# at a time per box; the rest queue. Measured 2026-12-02..03 on one 16-core
# box (box-proc samples every 5 min, n=370): 2 or more lanes ran a gate in 130
# of 370 samples, and the mean load1 rose with them: 24 (no gate), 36 (1),
# 50 (2), 59 (3), 87 (4). A full orc suite took 87 min under it.
#
#   gate_slot_take <label>   wait for a free slot, then hold it on an fd of
#                            THIS shell (call it in the shell that runs the
#                            gate, never in a $(...) subshell). It exports
#                            GATE_SLOT_HELD=<pid>, so a gate the holder starts
#                            (pre-push -> run-all-tests.sh -> a test that runs
#                            either) never waits on its own slot.
#   gate_slot_drop           give it back (the process exit does it too).
#
# A slot is <GATE_SLOT_DIR>/slot.<i>, held by flock; its content names the
# holder (pid, start time, user, agent, label, dir, since). A waiting run
# prints those lines, and again whenever they change. A busy slot whose
# recorded holder is dead (no /proc/<pid>, or a reused pid with another start
# time) is stale: a test orphan that inherited the fd still holds the lock.
# It is removed and taken anew, so the orphan keeps a deleted inode. Every
# slot try and reclaim runs under <dir>/mutex.
#
# N: GATE_SLOTS, else cnf env.prepush.gate_slots (GATE_SLOT_CNF, default this
# tree's csi-spl-cnf/csi-spl/all.env.yaml), else 2; 0 = no cap.
# No cap at all: GATE_SLOT_SKIP=1, or on CI (GITHUB_ACTIONS=true: a runner is
# its own box) unless GATE_SLOT_SKIP=0.
# GATE_SLOT_DIR      default /var/tmp/spl-gate-slots (dir 0777, files 0666:
#                    every OS user of the box shares the same slots)
# GATE_SLOT_POLL     seconds between tries while waiting, default 5
# GATE_SLOT_WAIT_MAX seconds to wait before running uncapped with a WARN,
#                    default 0 = as long as it takes
# Callers run under set -e too (the api suite): every command that may fail
# sits in a condition or carries || true.
#------------------------------------------------------------------------------

# _gs_cnf_n <yaml> -> env.prepush.gate_slots, or nothing (awk: no yq in a hook)
_gs_cnf_n() {
  awk '
    /^[^ #]/ { e = ($0 ~ /^env:/); p = 0; next }
    e && /^  [^ #]/ { p = ($0 ~ /^  prepush:/); next }
    p && /^    gate_slots:[ ]*[0-9]+[ ]*(#.*)?$/ { print $2; exit }
  ' "$1" 2>/dev/null || true
}

# _gs_n -> the slot count N
_gs_n() {
  local n="${GATE_SLOTS:-}" cnf
  if [[ -z "$n" ]]; then
    cnf="${GATE_SLOT_CNF:-$(cd -P "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && cd ../../../.. && pwd)/csi-spl-cnf/csi-spl/all.env.yaml}"
    n="$(_gs_cnf_n "$cnf")"
  fi
  [[ "$n" =~ ^[0-9]+$ ]] || n=2
  echo "$n"
}

# _gs_start <pid> -> its start time in clock ticks (stat field 22), or nothing
_gs_start() {
  local s
  s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 0
  s="${s##*\) }"
  awk '{ print $20 }' <<<"$s"
}

# _gs_stale <slot file>: its recorded holder is gone
_gs_stale() {
  local pid start _
  IFS=$'\t' read -r pid start _ 2>/dev/null <"$1" || return 1
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  [[ -d "/proc/$pid" ]] || return 0
  [[ "$start" =~ ^[0-9]+$ && "$(_gs_start "$pid")" != "$start" ]]
}

# _gs_holders <dir> <n> -> one line per busy slot
_gs_holders() {
  local i pid start user agent label wd since now
  now="$(date +%s)"
  for ((i = 1; i <= $2; i++)); do
    pid=""
    IFS=$'\t' read -r pid start user agent label wd since 2>/dev/null <"$1/slot.$i" || true
    if [[ -z "$pid" ]]; then echo "  slot $i: busy, holder not recorded"; continue; fi
    [[ "$since" =~ ^[0-9]+$ ]] || since="$now"
    echo "  slot $i: pid $pid $user $agent $label since $(date -u -d "@$since" +%H:%M:%SZ) ($(( (now - since) / 60 )) min) in $wd"
  done
}

# _gs_try_slot <file> -> 0 with GATE_SLOT_FD set when this shell holds it
_gs_try_slot() {
  local f="$1" fd
  [[ -e "$f" ]] || (umask 0; : >>"$f") 2>/dev/null || true
  # the braces: a bare exec would keep its 2>/dev/null for the whole shell
  { exec {fd}<>"$f"; } 2>/dev/null || return 1
  if flock -n "$fd" && [[ "/dev/fd/$fd" -ef "$f" ]]; then
    GATE_SLOT_FD="$fd"; return 0
  fi
  exec {fd}>&-
  return 1
}

# _gs_try <dir> <n> <label> -> 0 when a slot was taken (GATE_SLOT_FD and
# GATE_SLOT_FILE set, the holder line written); runs under the mutex
_gs_try() {
  local i f me="$BASHPID" st  # here: inside $(...) BASHPID is the subshell's
  for ((i = 1; i <= $2; i++)); do
    f="$1/slot.$i"
    if ! _gs_try_slot "$f"; then
      _gs_stale "$f" || continue
      echo "gate-slot: reclaimed slot $i: its holder ($(cut -f1,4,5 "$f" 2>/dev/null | tr '\t' ' ')) is gone" >&2
      rm -f "$f"
      _gs_try_slot "$f" || continue
    fi
    GATE_SLOT_FILE="$f"
    st="$(_gs_start "$me")"
    # no field is empty: a tab is IFS white space, so read would shift the rest
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$me" "${st:--}" "$(id -un 2>/dev/null || echo -)" \
      "${AGENT_ID:--}" "${3:--}" "$PWD" "$(date +%s)" >"$f"
    return 0
  done
  return 1
}

# _gs_skip -> 0 (and why) when this run takes no slot
_gs_skip() {
  [[ "${GATE_SLOT_SKIP:-}" == 1 ]] && { echo "GATE_SLOT_SKIP=1"; return 0; }
  [[ "${GITHUB_ACTIONS:-}" == true && "${GATE_SLOT_SKIP:-}" != 0 ]] && { echo "CI"; return 0; }
  [[ "${GATE_SLOT_HELD:-}" =~ ^[1-9][0-9]*$ && -d "/proc/${GATE_SLOT_HELD:-0}" ]] && { echo "nested in pid $GATE_SLOT_HELD"; return 0; }
  command -v flock >/dev/null 2>&1 || { echo "no flock"; return 0; }
  return 1
}

gate_slot_take() {  # <label>
  local label="${1:-gate}" n dir mx said="" hold t0="$SECONDS" last=0
  local poll="${GATE_SLOT_POLL:-5}" max="${GATE_SLOT_WAIT_MAX:-0}"
  [[ -n "${GATE_SLOT_FD:-}" ]] && return 0
  _gs_skip >/dev/null && return 0
  n="$(_gs_n)"; (( n > 0 )) || return 0
  dir="${GATE_SLOT_DIR:-/var/tmp/spl-gate-slots}"
  [[ -d "$dir" ]] || { mkdir -p "$(dirname "$dir")" && mkdir -m 0777 "$dir"; } 2>/dev/null || true
  [[ -e "$dir/mutex" ]] || (umask 0; : >>"$dir/mutex") 2>/dev/null || true
  if ! { exec {mx}<>"$dir/mutex"; } 2>/dev/null; then
    echo "gate-slot: WARN cannot open $dir/mutex -- $label runs uncapped" >&2; return 0
  fi
  while :; do
    hold=""
    if flock -w 30 "$mx"; then
      if _gs_try "$dir" "$n" "$label"; then
        flock -u "$mx"; exec {mx}>&-
        export GATE_SLOT_HELD="$BASHPID"
        echo "gate-slot: $label took ${GATE_SLOT_FILE##*/} of $n (waited $((SECONDS - t0)) s)" >&2
        return 0
      fi
      hold="$(_gs_holders "$dir" "$n")"
      flock -u "$mx"
    fi
    if [[ "$hold" != "$said" ]] || (( SECONDS - last >= 300 )); then
      echo "gate-slot: all $n test-gate slots of this box are busy, $label waits (GATE_SLOT_SKIP=1 runs it uncapped):" >&2
      echo "$hold" >&2
      said="$hold" last="$SECONDS"
    fi
    if (( max > 0 && SECONDS - t0 >= max )); then
      echo "gate-slot: WARN waited $((SECONDS - t0)) s (GATE_SLOT_WAIT_MAX) -- $label runs uncapped" >&2
      exec {mx}>&-; return 0
    fi
    sleep "$poll"
  done
}

gate_slot_drop() {
  [[ -n "${GATE_SLOT_FD:-}" ]] || return 0
  if [[ "/dev/fd/$GATE_SLOT_FD" -ef "${GATE_SLOT_FILE:-}" ]]; then : >"$GATE_SLOT_FILE"; fi
  exec {GATE_SLOT_FD}>&-
  unset GATE_SLOT_FD GATE_SLOT_FILE GATE_SLOT_HELD
}
