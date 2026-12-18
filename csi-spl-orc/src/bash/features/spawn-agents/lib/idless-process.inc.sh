# shellcheck shell=bash
# idless-process.inc.sh — end a process that runs in no tmux window and carries
# NO agent id (SPL-8449, follow-up of SPL-8341). Sourced, not executed.
#
# Owner rule: "anything not visible via tmux CANNOT RUN" (HUM-10, 2026-12-17).
# SPL-8341 ends a window-less seat that HAS an id (tmux-close-window.sh --agent
# <ID> --retire, lib/windowless-seat.inc.sh). A process with no id (an old
# gc, a test stub, an ad-hoc run) had no close path. ilp_close PID START REF DRY:
#   1. the reference REF (the owner's or the orchestrator's message id that
#      approved this one end) is required and written to the log first: no
#      line in the log, nothing ended
#   2. the process is named by pid AND start time (/proc/<pid>/stat field 22):
#      another start time is a reused pid, refused. Never a name
#   3. refused: pid 0 or 1, the caller or its parents, a kernel thread, a
#      tmux, systemd, init, sshd or cron process, one that sits under a pane
#      of a tmux server (it has a window: close that), a tmux that cannot be
#      asked, and any process of its tree that carries an agent id
#      (SPOOL_AGENT_ID / MCP_BOT_AGENT_ID: that is SPL-8341's close) or whose
#      environment cannot be read
#   4. the process and what it started are ended (seat_tree_end: TERM, then
#      KILL), each by pid and start time; never its parent
# Dry run unless DRY is 0. Exit: 0 ended (or dry run), 1 still runs, 2 usage
# (no reference, no pid, no start), 3 refused.
#
# The caller sets ILP_TM, the tmux command without its socket (default tmux).
# Log: ILP_LOG (default $SPOOL_ROOT/.close-idless/close.log), one TSV line per
# run: time, user, AGENT_ID, pid, start, reference, mode, verdict, command.

_ilp_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=seat-tree.inc.sh
declare -F seat_tree_walk >/dev/null || . "$_ilp_lib/seat-tree.inc.sh"
declare -p ILP_TM >/dev/null 2>&1 || ILP_TM=(tmux)

ILP_REF_RX='^[0-9a-f]{8}(-?[0-9a-f]{4}){0,7}$'

_ilp_say() { echo "close-idless-process: $*"; }
_ilp_refuse() { echo "close-idless-process: REFUSED — $*; ended nothing" >&2; }

ilp_log_file() { printf '%s\n' "${ILP_LOG:-${SPOOL_ROOT:-/var/spool-hub}/.close-idless/close.log}"; }

ilp_log() {  # PID START REF MODE VERDICT CMD
  local f
  f="$(ilp_log_file)"
  mkdir -p "$(dirname "$f")" 2>/dev/null || return 1
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$(id -un)" "${AGENT_ID:-${SPOOL_AGENT_ID:--}}" \
    "$1" "$2" "$3" "$4" "$(tr '\t\n' '  ' <<<"$5")" "$(tr '\t\n' '  ' <<<"$6")" >>"$f" 2>/dev/null
}

ilp_cmdline() { tr '\0\n' '  ' <"/proc/$1/cmdline" 2>/dev/null | cut -c1-200; }  # PID

# 0 + the agent id a process of SNAPSHOT carries; 0 + why when an environment
# cannot be read (no id is then not proven); 1 when none carries one.
ilp_tree_id() {  # SNAPSHOT
  local pid st env id
  while read -r pid st; do
    [[ -n "$pid" ]] || continue
    if ! env="$(tr '\0' '\n' <"/proc/$pid/environ" 2>/dev/null)" &&
       ! env="$(sudo -n cat "/proc/$pid/environ" 2>/dev/null | tr '\0' '\n')"; then
      [[ "$(proc_start_of "$pid" 2>/dev/null)" == "$st" ]] || continue
      echo "the environment of pid $pid cannot be read, so it is not proven to carry no agent id"; return 0
    fi
    id="$(sed -nE 's/^(SPOOL_AGENT_ID|MCP_BOT_AGENT_ID)=(.+)$/\2/p' <<<"$env" | sed -n 1p)"
    if [[ -n "$id" ]]; then
      echo "pid $pid carries agent id $id: close it with tmux-close-window.sh --agent $id --retire (SPL-8341)"; return 0
    fi
  done <<<"$1"
  return 1
}

# "<pane id>|<pane pid>" of every pane of the box's server and of ILP_SOCK
# (the caller's own); 1 + why when a server answers anything but "none here".
ilp_panes() {
  local s out err rc
  local -a socks=("$SPOOL_TMUX_SOCKET")
  [[ -n "${ILP_SOCK:-}" && "$ILP_SOCK" != "$SPOOL_TMUX_SOCKET" ]] && socks+=("$ILP_SOCK")
  err="$(mktemp)" || { echo "no temp file"; return 1; }
  for s in "${socks[@]}"; do
    rc=0; out="$("${ILP_TM[@]}" -S "$s" list-panes -a -F '#{pane_id}|#{pane_pid}' 2>"$err")" || rc=$?
    if (( rc != 0 )) && ! grep -qE 'no server running|No such file or directory|Connection refused' "$err"; then
      echo "tmux on $s could not be asked ($(sed -n 1p "$err")), so 'no window' is not proven"; rm -f "$err"; return 1
    fi
    printf '%s\n' "$out"
  done
  rm -f "$err"
}

ilp_check_args() {  # PID START REF -> 2 + why
  [[ -n "$3" ]] || { echo "no approval reference: name the owner's or the orchestrator's message id that approved this end (CLOSE_APPROVAL / --approval)"; return 2; }
  [[ "$3" =~ $ILP_REF_RX ]] || { echo "the approval reference '$3' is not a message id (8 or more hex digits)"; return 2; }
  [[ "$1" =~ ^[0-9]+$ && "$2" =~ ^[0-9]+$ ]] || { echo "a pid and its start time (/proc/<pid>/stat field 22) are both required, got pid '$1' start '$2'"; return 2; }
}

# The read-only checks; prints the snapshot of the tree to end. 2 or 3 + why.
ilp_check() {  # PID START REF
  local pid="$1" start="$2" now comm panes row snap why
  ilp_check_args "$@" || return 2
  (( pid > 1 )) || { echo "pid $pid is never ended"; return 3; }
  now="$(proc_start_of "$pid")" || { echo "pid $pid does not run"; return 3; }
  [[ "$now" == "$start" ]] || { echo "pid $pid runs with start $now, not $start: another process took the pid"; return 3; }
  [[ "$(seat_self_chain)" == *" $pid "* ]] && { echo "pid $pid is the caller or one of its parents"; return 3; }
  [[ -n "$(ilp_cmdline "$pid")" ]] || { echo "pid $pid is a kernel thread"; return 3; }
  comm="$(cat "/proc/$pid/comm" 2>/dev/null)"
  case "$comm" in tmux*|systemd*|init|sshd*|cron|crond) echo "pid $pid is $comm, never ended this way"; return 3 ;; esac
  panes="$(ilp_panes)" || { echo "$panes"; return 3; }
  if row="$(seat_pane_row_of "$pid" "$panes")"; then echo "pid $pid runs in pane ${row%%|*}: it has a window, close that one"; return 3; fi
  snap="$(seat_tree_walk "$pid")"
  grep -xF "$pid $start" <<<"$snap" >/dev/null || { echo "pid $pid changed while it was read"; return 3; }
  if why="$(ilp_tree_id "$snap")"; then echo "$why"; return 3; fi
  printf '%s\n' "$snap"
}

ilp_close() {  # PID START REF DRY
  local pid="$1" start="$2" ref="$3" dry="${4:-1}" out rc=0 cmd mode=apply tree
  [[ "$dry" == 0 ]] || mode="dry-run"
  cmd="$(ilp_cmdline "$pid")"
  out="$(ilp_check "$pid" "$start" "$ref")" || rc=$?
  if (( rc != 0 )); then
    ilp_log "$pid" "$start" "${ref:--}" "$mode" "refused: $out" "$cmd" || true
    _ilp_refuse "$out"; return "$rc"
  fi
  tree="$(cut -d' ' -f1 <<<"$out" | paste -sd, -)"
  if [[ "$dry" != 0 ]]; then
    ilp_log "$pid" "$start" "$ref" "$mode" "would end $tree" "$cmd" || true
    _ilp_say "[dry-run] would end pid $pid start $start ($cmd), tree $tree, approved by $ref; DRY_RUN=0 ends it"
    return 0
  fi
  ilp_log "$pid" "$start" "$ref" "$mode" "ending $tree" "$cmd" ||
    { _ilp_refuse "the approval $ref cannot be written to $(ilp_log_file)"; return 3; }
  SEAT_TREE_TAG=close-idless-process seat_tree_end "$out"
  for _ in $(seq 1 20); do [[ -n "$(seat_tree_live "$out")" ]] || break; sleep 0.1; done
  if [[ -n "$(seat_tree_live "$out")" ]]; then
    ilp_log "$pid" "$start" "$ref" "$mode" "FAILED still runs" "$cmd" || true
    _ilp_say "FAILED pid $pid still runs" >&2; return 1
  fi
  ilp_log "$pid" "$start" "$ref" "$mode" "ended" "$cmd" || true
  _ilp_say "ended pid $pid start $start, approved by $ref (log $(ilp_log_file))"
}
