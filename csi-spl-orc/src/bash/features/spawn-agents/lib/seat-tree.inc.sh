# shellcheck shell=bash
# seat-tree.inc.sh — a seat's own process tree: read it, end it, and prove that
# a start left a tmux window (SPL-7931, SPL-8341). Sourced, not executed.
#
# The fleet rule "an agent runs only in a tmux window" (its home is listed in
# csi-spl-doc/doc/md/fleet-rules-index.md section 2): an agent with no window is
# ended, and a start that leaves none is refused.
#
#   seat_tree_walk PID...        "<pid> <start>" per process under each PID, it
#                                included; never the caller or its ancestors
#   seat_tree_live SNAPSHOT      the lines that still run with that start time
#   seat_tree_end SNAPSHOT       TERM, up to TCW_TREE_GRACE s (5), then KILL
#   seat_top_of PID ID           the topmost ancestor of PID that is ID's own
#                                launcher or pty relay, else PID; never a tmux
#                                server nor anything above one
#   seat_pids_of ID [any-root]   the live agent CLIs that carry ID and this
#                                SPOOL_ROOT in their environment; any-root:
#                                those that name no root too
#   seat_window_or_end ID PANE SINCE [WAIT]
#                                0 = tmux has PANE; 1 = it is gone, and what
#                                the start left running (CLIs of ID begun at or
#                                after epoch SINCE, in no pane) is ended
#   seat_kill_window ID PANE     kill PANE's window and end its seat's tree
#   seat_need_window             1 + why when this launcher runs in no pane
#
# Every process is picked by pid AND start time, never by a name. The caller
# sets the tmux command in SEAT_TM (default SPOOL_TM, spool_tmux_argv).

_seat_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=proc-owner.inc.sh
declare -F spool_proc_env_get >/dev/null || . "$_seat_lib/proc-owner.inc.sh"

seat_tmux() { if [ "${#SEAT_TM[@]}" -gt 0 ]; then "${SEAT_TM[@]}" "$@"; else "${SPOOL_TM[@]}" "$@"; fi; }
declare -p SEAT_TM >/dev/null 2>&1 || SEAT_TM=()

proc_stat_of() {  # PID -> "<state> <start ticks>" (/proc/<pid>/stat fields 3, 22)
  local s
  s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  s="${s##*) }"
  # shellcheck disable=SC2086
  set -- $s
  [[ -n "${20:-}" ]] && printf '%s %s\n' "$1" "${20}"
}
proc_start_of() { local s; s="$(proc_stat_of "$1")" || return 1; printf '%s\n' "${s#* }"; }
proc_ppid_of() { local s; s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1; s="${s##*) }"; s="${s#* }"; printf '%s\n' "${s%% *}"; }

seat_self_chain() {  # " <pid> <ppid> ... " of the caller, up to init
  local p="${BASHPID:-$$}" out=" "
  while [[ -n "$p" && "$p" != 0 && "$p" != 1 ]]; do
    out+="$p "
    p="$(proc_ppid_of "$p")"
  done
  printf '%s' "$out"
}

seat_tree_walk() {
  local p c st self visited=" " queue=("$@")
  self="$(seat_self_chain)"
  while ((${#queue[@]} > 0)); do
    p="${queue[0]}"; queue=("${queue[@]:1}")
    [[ "$visited" == *" $p "* ]] && continue
    visited+="$p "
    [[ "$p" == "${BASHPID:-$$}" ]] && continue
    st="$(proc_start_of "$p")" || continue
    [[ "$self" == *" $p "* ]] || printf '%s %s\n' "$p" "$st"
    while read -r c; do [[ -n "$c" ]] && queue+=("$c"); done < <(pgrep -P "$p" 2>/dev/null || true)
  done
}

seat_tree_live() {  # SNAPSHOT (a zombie is gone)
  local pid st now
  while read -r pid st; do
    [[ -n "$pid" ]] || continue
    now="$(proc_stat_of "$pid")" || continue
    [[ "${now#* }" == "$st" && "${now%% *}" != Z ]] && printf '%s %s\n' "$pid" "$st"
  done <<<"$1"
}

seat_tree_signal() {  # SIG SNAPSHOT: another user's process (the agent user) through sudo -n
  local sig="$1" pid st
  while read -r pid st; do
    [[ -n "$pid" ]] || continue
    kill -s "$sig" "$pid" 2>/dev/null || sudo -n kill -s "$sig" "$pid" 2>/dev/null || true
  done <<<"$2"
}

seat_tree_end() {  # SNAPSHOT
  local left n=$(( ${TCW_TREE_GRACE:-5} * 10 )) termed killed=0
  left="$(seat_tree_live "$1")"
  [[ -n "$left" ]] || return 0
  termed="$(grep -c . <<<"$left")"
  seat_tree_signal TERM "$left"
  while (( n-- > 0 )); do
    left="$(seat_tree_live "$left")"
    [[ -n "$left" ]] || break
    sleep 0.1
  done
  left="$(seat_tree_live "$left")"
  if [[ -n "$left" ]]; then
    killed="$(grep -c . <<<"$left")"
    seat_tree_signal KILL "$left"
  fi
  echo "${SEAT_TREE_TAG:-seat-tree}: ended the seat's own tree: TERM $termed, KILL $killed (pids $(cut -d' ' -f1 <<<"$1" | paste -sd, -))"
}

# The launcher outlives a killed CLI and restore-core.inc.sh starts the CLI
# once more when it ends on an error, so the tree is ended from its top: the
# highest ancestor whose own argv names this id, as a launcher script with the
# id as its first argument or as the relay's SPOOL_AGENT_ID='<id>' word.
# The climb stops at the caller's own ancestors (SPL-8649): the walk below a
# top skips only that chain, so a top inside it took the caller's siblings.
# A CLI started under the caller (a test's fixture) whose id is the caller's
# own lane matched the lane's real launcher (`spawn-claude.sh c-567`), and the
# close ended the gate's tee and the feature runner's jobs: rc 141, n=5 on
# one box, each lane's id a fixture id of test-tmux-close-window-windowless.
seat_top_of() {  # PID ID
  local p="$1" top="$1" a self
  local rx="(^| |/)(spawn|restore)-[a-z-]+\.sh'? '?$2'?( |\$)|SPOOL_AGENT_ID='$2'"
  self="$(seat_self_chain)"
  while p="$(proc_ppid_of "$p")" && [[ -n "$p" && "$p" != 0 && "$p" != 1 ]]; do
    [[ "$self" == *" $p "* ]] && break
    # A tmux server keeps the argv that started it, maybe this seat's launcher:
    # it is never a seat's top, it holds other windows.
    [[ "$(cat "/proc/$p/comm" 2>/dev/null)" == tmux* ]] && break
    a="$(tr '\0\n' '  ' <"/proc/$p/cmdline" 2>/dev/null)"
    [[ "$a" =~ $rx ]] && top="$p"
  done
  printf '%s\n' "$top"
}

# The pane PID runs in (it or an ancestor is a pane's process), from PANES,
# lines "<pane id>|<pane pid>|...": prints that line.
seat_pane_row_of() {  # PID PANES
  local p="$1" row
  while [[ -n "$p" && "$p" != 0 && "$p" != 1 ]]; do
    row="$(awk -F'|' -v p="$p" '$2 == p && !f { print; f = 1 }' <<<"$2")"
    [[ -n "$row" ]] && { printf '%s\n' "$row"; return 0; }
    p="$(proc_ppid_of "$p")"
  done
  return 1
}

seat_pids_of() {  # ID [any-root]
  local id="$1" d a0 a1 comm r
  local -a cand=() mine=()
  for d in /proc/[0-9]*; do
    a0="" a1="" comm=""
    { IFS= read -r -d '' a0; IFS= read -r -d '' a1; } 2>/dev/null <"$d/cmdline"
    { read -r comm <"$d/comm"; } 2>/dev/null
    case "${a0##*/}" in node|nodejs|bun|python|python3*) a0="$a1" ;; esac
    case "${a0##*/}" in claude|grok|agy|qwen|vibe|"Vibe CLI"*|codex) cand+=("${d##*/}"); continue ;; esac
    case "$comm" in claude|grok|agy|qwen|vibe|"Vibe CLI"|codex) cand+=("${d##*/}") ;; esac
  done 2>/dev/null
  [[ "${#cand[@]}" -gt 0 ]] || return 0
  # The bot's id counts where no SPOOL_AGENT_ID names another seat.
  mapfile -t mine < <({ spool_proc_env_get /proc SPOOL_AGENT_ID "${cand[@]}"; spool_proc_env_get /proc MCP_BOT_AGENT_ID "${cand[@]}"; } |
    awk -v i="$id" '!($1 in v) { v[$1] = $2 } END { for (p in v) if (v[p] == i) print p }')
  [[ "${#mine[@]}" -gt 0 ]] || return 0
  r="${SPOOL_ROOT:-/var/spool-hub}"
  if [[ "${2:-}" == any-root ]]; then  # all but those that name another root
    spool_proc_env_get /proc SPOOL_ROOT "${mine[@]}" | awk -v r="$r" '{ p = $1; sub(/^[0-9]+ ?/, "") } $0 != r && $0 != "" { print p }' |
      grep -vxF -f - <(printf '%s\n' "${mine[@]}")
    return 0
  fi
  spool_proc_env_get /proc SPOOL_ROOT "${mine[@]}" | awk -v r="$r" '{ p = $1; sub(/^[0-9]+ /, "") } $0 == r { print p }'
}

proc_epoch_of() {  # PID -> the epoch second it started
  local st hz bt
  st="$(proc_start_of "$1")" || return 1
  hz="$(getconf CLK_TCK)"; bt="$(awk '/^btime/ { print $2 }' /proc/stat)"
  printf '%s\n' $(( bt + st / hz ))
}

# End the CLIs of ID begun at or after SINCE that sit in none of PANES, for
# SEAT_SETTLE s (3): one behind a pty relay may still be on its way up.
seat_end_windowless() {  # ID SINCE PANES
  local p n
  for (( n = ${SEAT_SETTLE:-3} * 5; n >= 0; n-- )); do
    while read -r p; do
      [[ -n "$p" && "$(proc_epoch_of "$p" || echo 0)" -ge $(( $2 - 1 )) ]] || continue
      seat_pane_row_of "$p" "$3" >/dev/null && continue
      seat_tree_end "$(seat_tree_walk "$(seat_top_of "$p" "$1")")"
    done < <(seat_pids_of "$1")
    (( n > 0 )) && sleep 0.2
  done
  return 0
}

seat_window_or_end() {  # ID PANE SINCE [WAIT]
  local id="$1" pane="$2" panes err n ended tag="${SEAT_TREE_TAG:-seat-tree}"
  err="$(mktemp)" || return 0
  for (( n = ${4:-0} * 5; ; n-- )); do
    if ! panes="$(seat_tmux list-panes -a -F '#{pane_id}|#{pane_pid}' 2>"$err")" &&
       ! grep -qE 'no server running|No such file or directory|Connection refused|server exited' "$err"; then
      echo "$tag: WARN $id: tmux could not be asked for its window: $(sed -n 1p "$err")" >&2
      rm -f "$err"; return 0
    fi
    cut -d'|' -f1 <<<"$panes" | grep -xF -- "$pane" >/dev/null || break
    (( n > 0 )) || { rm -f "$err"; return 0; }
    sleep 0.2
  done
  rm -f "$err"
  ended="$(seat_end_windowless "$id" "$3" "$panes")"
  echo "$tag: REFUSED $id: its start left no tmux window (pane $pane is gone); an agent runs only in a tmux window (SPL-8341). ${ended:-nothing of it was running}" >&2
  return 1
}

# kill-window HUPs only the pane's own session; the CLI of a seat sits behind
# `su --pty` in another one and outlived the kill (SPL-7931).
seat_kill_window() {  # ID PANE
  local pp snap=""
  pp="$(seat_tmux display-message -p -t "$2" '#{pane_id} #{pane_pid}' 2>/dev/null)"
  [[ "${pp%% *}" == "$2" ]] && snap="$(seat_tree_walk "${pp#* }")"
  seat_tmux kill-window -t "$2" 2>/dev/null || true
  [[ -z "$snap" ]] || seat_tree_end "$snap" >&2
}

# A launcher run outside tmux (a plain shell, cron) would start an agent no
# window shows. SPOOL_NEED_WINDOW=0|1 (default 1; 0 under SPOOL_TEST=1).
seat_need_window() {
  local need="${SPOOL_NEED_WINDOW:-}"
  [[ -n "$need" ]] || { need=1; [[ "${SPOOL_TEST:-}" == 1 ]] && need=0; }
  [[ "$need" == 0 || -n "${TMUX_PANE:-}" ]] && return 0
  echo "this launcher runs in no tmux window (no \$TMUX_PANE): an agent runs only in a tmux window (SPL-8341); start it with spawn-window.sh or do_spl_agent_identity_restore"
  return 1
}
