# shellcheck shell=bash
# shellcheck disable=SC2154  # TM, sock and BOX_TMUX_SOCKET are tmux-close-window.sh's
# windowless-seat.inc.sh — tmux-close-window.sh --agent <ID> --retire for a seat
# that has no tmux window (SPL-8341). Sourced, not executed.
#
# A tmux server that dies takes its windows, not the CLIs behind `su --pty`:
# after a tmux restart on 2026-12-16 eleven agents of one box ran on with no
# window, and no close tool could end them. wls_close ID DRY-RUN:
#   1. no window, proven: every pane of the server(s) was read (a server that is
#      not there has none; one that cannot be asked is a refusal), no window
#      name carries the id, and the process sits under no pane
#   2. the process, proven: agents/<ID>.json names its pid, start time and kind,
#      and it carries the id (ai_alive_fast). Never a name: two processes may
#      share one. A pid that runs but is not proven is a refusal, so is an
#      agent CLI that carries the id outside that record. No process: nothing
#      to end, the id is retired
#   3. nothing is lost: an uncommitted file, a half-done rebase or merge, a
#      stash, or a commit (of HEAD or of a branch this worktree worked on) that
#      is on no branch the remote has NOW and has no patch-id twin on one, is a
#      refusal (exit 6) naming it, told to the dispatch holder. So is a remote
#      or a worktree that cannot be read
#   4. the tree is ended from its top (seat_top_of), the lane's open issue goes
#      onhold (LANE_ISSUE_STATUS / LANE_ISSUE_REASON override), and
#      agent-id-retire.sh retires the id (its hub lane row done)
# Refused ids: the role seats 001-003 and the desk services, which have no
# window by design.
#
# Env: TCW_ISSUE_CMD (tests) replaces `./run -a do_spl_lane_issue`; REAP_SEND_CMD
# (tests) replaces spool-send.sh; under SPOOL_TEST=1 neither runs without it.

_wls_lib="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_wls_say() { echo "tmux-close-window: $*"; }
_wls_refuse() { echo "tmux-close-window: REFUSED — $*; ended nothing, retired nothing" >&2; }

wls_id_refused() {  # ID -> 0 + why
  # shellcheck source=../../../../../lib/bash/funcs/spl-desk-agents.func.sh
  . "$_wls_lib/../../../../../lib/bash/funcs/spl-desk-agents.func.sh" || { echo "the desk ids could not be read"; return 0; }
  case "${1#*-}" in 1|01|001|2|02|002|3|03|003) echo "$1 is a role id: roles are rotated, never closed this way"; return 0 ;; esac
  case " $SPL_DESK_AGENT_IDS " in *" $1 "*) echo "$1 is a desk service id: it has no window by design"; return 0 ;; esac
  return 1
}

# WLS_PANES: "<pane id>|<pane pid>|<window name>" of the resolved server and,
# when the caller's $TMUX names another one, of the box's. 1 + WLS_WHY when a
# server could not be asked.
wls_read_panes() {
  local s out err rc
  local -a socks=("$sock")
  [[ "$sock" == "$BOX_TMUX_SOCKET" ]] || socks+=("$BOX_TMUX_SOCKET")
  WLS_PANES=""
  err="$(mktemp)" || { WLS_WHY="no temp file"; return 1; }
  for s in "${socks[@]}"; do
    # TM ends in the socket path: the same command on server s
    rc=0; out="$("${TM[@]:0:${#TM[@]}-1}" "$s" list-panes -a -F '#{pane_id}|#{pane_pid}|#{window_name}' 2>"$err")" || rc=$?
    if (( rc != 0 )) && ! grep -qE 'no server running|No such file or directory|Connection refused' "$err"; then
      WLS_WHY="tmux on $s could not be asked ($(sed -n 1p "$err")), so 'no window' is not proven"; rm -f "$err"; return 1
    fi
    WLS_PANES+="$out"$'\n'
  done
  rm -f "$err"
}

# Git as the tree's owner, never taking the index lock.
wls_git() {  # DIR ARGS...
  local d="$1" o; shift
  o="$(stat -c %U "$d" 2>/dev/null)" || return 1
  if [[ "$o" == "$(id -un)" ]]; then LC_ALL=C GIT_OPTIONAL_LOCKS=0 timeout 120 git -C "$d" "$@"
  else timeout 120 sudo -n -u "$o" env LC_ALL=C GIT_OPTIONAL_LOCKS=0 git -C "$d" "$@"; fi
}

# --verbatim (patch-id): a change in white space alone is another change;
# --full-index: a binary file counts.
WLS_PATCH=(--no-color --no-ext-diff --no-textconv --full-index --binary)

# 0 when COMMIT has a patch-id twin on a remote branch (WLS_HEADS): a commit
# landed or parked there under another sha (a rebase, a reworded message). A
# merge or an empty commit has no patch id, so no twin.
wls_has_twin() {  # WT COMMIT
  local wt="$1" sha="$2" id since
  local -a files=()
  id="$(wls_git "$wt" show "${WLS_PATCH[@]}" --format='commit %H' "$sha" 2>/dev/null | git patch-id --verbatim | cut -d' ' -f1)"
  [[ "$id" =~ ^[0-9a-f]{40,64}$ ]] || return 1
  mapfile -d '' -t files < <(wls_git "$wt" diff-tree --no-commit-id --name-only -r -z --root "$sha" 2>/dev/null)
  [[ "${#files[@]}" -gt 0 ]] || return 1
  since="$(wls_git "$wt" show -s --format=%at "$sha" 2>/dev/null)"
  [[ "$since" =~ ^[0-9]+$ ]] || return 1
  wls_git "$wt" --literal-pathspecs log --stdin --no-merges --full-diff --since="$((since - 86400))" -p "${WLS_PATCH[@]}" \
    --format='commit %H' -- "${files[@]}" 2>/dev/null <<<"$WLS_HEADS" | git patch-id --verbatim | cut -d' ' -f1 | grep -xF -- "$id" >/dev/null
}

# WLS_HEADS: the commits the remote's branches are at NOW, asked of the remote
# itself: a tracking ref outlives its branch. 1 + WLS_HEADS_WHY when it cannot
# be asked.
# A head whose commit is not here is fetched; one still missing is left out
# (then less counts as saved, never more).
wls_read_heads() {  # WT
  local wt="$1" out all have
  if ! out="$(wls_git "$wt" ls-remote --heads origin 2>&1)"; then WLS_HEADS_WHY="its remote could not be asked for its branches: ${out##*$'\n'}"; return 1; fi
  all="$(awk '$2 ~ /^refs\/heads\// { print $1 }' <<<"$out" | sort -u)"
  [[ -n "$all" ]] || { WLS_HEADS_WHY="its remote has no branch"; return 1; }
  have="$(wls_git "$wt" cat-file --batch-check='%(objectname) %(objecttype)' <<<"$all" | awk '$2 == "commit" { print $1 }')"
  if [[ "$have" != "$all" ]]; then
    wls_git "$wt" fetch -q origin '+refs/heads/*:refs/remotes/origin/*' >/dev/null 2>&1 || true
    have="$(wls_git "$wt" cat-file --batch-check='%(objectname) %(objecttype)' <<<"$all" | awk '$2 == "commit" { print $1 }')"
  fi
  [[ -n "$have" ]] || { WLS_HEADS_WHY="no commit of its remote's branches could be read"; return 1; }
  WLS_HEADS="$have"
}

# The branches this worktree worked on: the one checked out, each one its HEAD
# log says it left (a detached commit too), and each one named for ID that
# moved since the worktree began (an id is used again, its old branches stay).
wls_tips() {  # WT ID -> "<sha> <branch or ->" lines
  local wt="$1" id="$2" log since b sha t
  wls_git "$wt" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null | sed 's/$/ -/'
  b="$(wls_git "$wt" symbolic-ref -q --short HEAD 2>/dev/null)" && echo "$(wls_git "$wt" rev-parse -q --verify "refs/heads/$b^{commit}" 2>/dev/null) $b"
  log="$(wls_git "$wt" log -g --date=unix --format='%gd %gs' HEAD -- 2>/dev/null)"
  since="$(sed -n '$s/^[^{]*{\([0-9]*\)}.*/\1/p' <<<"$log")"
  while read -r b; do
    sha="$(wls_git "$wt" rev-parse -q --verify "refs/heads/$b^{commit}" 2>/dev/null)" ||
      { [[ "$b" =~ ^[0-9a-f]{40}$ ]] && sha="$(wls_git "$wt" rev-parse -q --verify "$b^{commit}" 2>/dev/null)"; } || continue
    echo "$sha $b"
  done < <(sed -nE 's/^[^ ]+ checkout: moving from ([^ ]+) to .*/\1/p' <<<"$log" | sort -u)
  while read -r sha t b; do
    [[ "$b" =~ (^|/)$id(-|$) ]] && (( t >= ${since:-0} )) && echo "$sha $b"
  done < <(wls_git "$wt" for-each-ref --format='%(objectname) %(committerdate:unix) %(refname:short)' refs/heads)
}

# 0 + why for a file git status shows, or a rebase, merge, pick or am that
# stands half done (its commits are on no branch yet).
wls_dirty() {  # WT
  local wt="$1" out n d f
  out="$(wls_git "$wt" status --porcelain --untracked-files=all 2>&1)" || { echo "git status failed in $wt: ${out##*$'\n'}"; return 0; }
  if [[ -n "$out" ]]; then
    n="$(grep -c . <<<"$out")"
    echo "uncommitted work in $wt: $(sed -n 1,5p <<<"$out" | cut -c4- | paste -sd, - | sed 's/,/, /g')$( (( n > 5 )) && echo " and $((n - 5)) more")"
    return 0
  fi
  d="$(wls_git "$wt" rev-parse --absolute-git-dir 2>&1)" || { echo "git cannot name the git dir of $wt"; return 0; }
  [[ -r "$d" && -x "$d" ]] || { echo "the git dir of $wt cannot be read: $d"; return 0; }
  for f in rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD sequencer; do
    [[ -e "$d/$f" ]] && { echo "a git operation stands half done in $wt ($f)"; return 0; }
  done
  return 1
}

# 0 + why for a stash made on a branch of TIPS, or on no branch from a commit
# this worktree's HEAD was at (the stash list is the whole repository's).
wls_stashed() {  # WT TIPS
  local wt="$1" ref base msg b heads
  heads="$(wls_git "$wt" log -g --format=%H HEAD -- 2>/dev/null)"
  while IFS=$'\t' read -r ref base msg; do
    [[ -n "$ref" ]] || continue
    b="$(sed -nE 's/^(WIP on|On) (\(no branch\)|[^:]+):.*/\2/p' <<<"$msg")"
    if [[ "$b" == "(no branch)" ]]; then grep -xF -- "${base%% *}" <<<"$heads" >/dev/null || continue
    else cut -d' ' -f2- <<<"$2" | grep -xF -- "$b" >/dev/null || continue; fi
    echo "a stash of $wt holds work: $ref ($msg)"; return 0
  done < <(wls_git "$wt" stash list --format='%gd%x09%P%x09%gs' 2>/dev/null)
  return 1
}

# 0 when nothing is at WT for certain: its nearest existing parent can be
# searched. A path behind a directory this user cannot enter is not "gone".
wls_gone() {  # WT
  local p="$1"
  while [[ ! -e "$p" && ! -L "$p" ]]; do p="$(dirname "$p")"; done
  [[ "$p" != "$1" && -d "$p" && -x "$p" ]]
}

# 0 + why when the worktree holds work that is nowhere else (or cannot be
# read). The files are read last: the agent still runs.
wls_unsaved() {  # WT ID
  local wt="$1" out sha tips
  [[ -n "$wt" ]] || { echo "its worktree is unknown, so unsaved work cannot be ruled out"; return 0; }
  wls_gone "$wt" && return 1
  [[ -d "$wt" && -x "$wt" ]] || { echo "its worktree $wt cannot be read, so unsaved work cannot be ruled out"; return 0; }
  if ! out="$(wls_git "$wt" rev-parse --show-toplevel 2>&1)"; then
    [[ "$out" == *"not a git repository"* && ! -e "$wt/.git" && ! -L "$wt/.git" ]] && return 1
    echo "git cannot read its worktree $wt: ${out##*$'\n'}"; return 0
  fi
  wls_read_heads "$wt" || { echo "$WLS_HEADS_WHY"; return 0; }
  tips="$(wls_tips "$wt" "$2")"
  out="$( { cut -d' ' -f1 <<<"$tips"; sed 's/^/^/' <<<"$WLS_HEADS"; } | wls_git "$wt" rev-list --stdin 2>&1)" || { echo "git rev-list failed in $wt: ${out##*$'\n'}"; return 0; }
  for sha in $out; do
    wls_has_twin "$wt" "$sha" && continue
    echo "commit ${sha:0:12} of $wt is on no remote branch, and no remote commit has its patch id"; return 0
  done
  wls_stashed "$wt" "$tips" && return 0
  wls_dirty "$wt"
}

# WLS_PID / WLS_START / WLS_WT from the proven record; WLS_PID empty when no
# process runs. 1 + WLS_WHY when a process runs that is not proven.
wls_read_process() {  # ID
  local id="$1" pid start now
  WLS_PID="" WLS_START="" WLS_WT=""
  # shellcheck source=agent-identity.inc.sh
  declare -F ai_alive_fast >/dev/null || . "$_wls_lib/agent-identity.inc.sh"
  if ai_alive_fast "$id" >/dev/null 2>&1; then
    WLS_PID="${AI_REC[pid]}" WLS_START="${AI_REC[proc_start]}" WLS_WT="${AI_REC[worktree]:-}"
    [[ "$WLS_WT" != null ]] || WLS_WT=""
    [[ -n "$WLS_WT" ]] || WLS_WT="$(awk -F'\t' -v i="$id" '$1 == i && $4 != "" { w = $4 } END { print w }' "$SPOOL_ROOT/registry.tsv" 2>/dev/null)"
    return 0
  fi
  if [[ -e "$SPOOL_ROOT/agents/$id.json" ]] && ! ai_load "$id"; then WLS_WHY="its identity record cannot be read"; return 1; fi
  pid="${AI_REC[pid]:-}" start="${AI_REC[proc_start]:-}"
  if ! { [[ "$pid" =~ ^[0-9]+$ ]] && now="$(proc_start_of "$pid")" && [[ "$now" == "$start" || "${AI_REC[alive]:-}" == true ]]; }; then
    # The record proves nothing: an agent may still run under the id.
    pid="$(seat_pids_of "$id" any-root | paste -sd, -)"
    [[ -n "$pid" ]] || return 0
    WLS_WHY="its identity record names no live process, but pid $pid runs and carries $id: renew the record first (cd csi-spl-orc && DRY_RUN=0 ./run -a do_spl_agent_identity_reconcile), then close it"
    return 1
  fi
  WLS_WHY="its record names pid $pid (start $start), and the pid $pid that runs now (start $now) is not proven to be $id"
  return 1
}

wls_tell_holder() {  # ID WHY
  [[ "${SPOOL_TEST:-}" == 1 && -z "${REAP_SEND_CMD:-}" ]] && return 0
  # shellcheck disable=SC2034  # rlc_tell reads it
  local _here="$_wls_lib/../scripts"
  # shellcheck source=spool-fleet.inc.sh
  . "$_wls_lib/spool-fleet.inc.sh"
  # shellcheck source=reap-lane-close.inc.sh
  . "$_wls_lib/reap-lane-close.inc.sh"
  rlc_tell dispatch-windowless-seat "Seat $1 on this box runs with no tmux window and was NOT ended: $2. Save that work on a remote branch, then: tmux-close-window.sh --agent $1 --retire" ||
    _wls_say "WARN the dispatch holder was not told about $1" >&2
}

# The lane's open issue: onhold, its work being on the remote for whoever
# takes it up. Ended before the retire, which moves the lane's key away.
wls_issue_end() {  # ID
  local id="$1" life="$SPOOL_ROOT/$1/lifetime" orc rc=0 st="${LANE_ISSUE_STATUS:-onhold}"
  [[ -s "$life/issue" && ! -e "$life/issue-end" ]] || return 0
  [[ "${SPOOL_TEST:-}" == 1 && -z "${TCW_ISSUE_CMD:-}" ]] && return 0
  orc="$(cd "$_wls_lib/../../../../.." && pwd)"
  # shellcheck disable=SC2086 # TCW_ISSUE_CMD: a command line, split on purpose
  ( cd "$orc" && export AGENT_ID="$id" LANE_ISSUE_OP=end LANE_ISSUE_STATUS="$st" DRY_RUN=0 \
      LANE_ISSUE_REASON="${LANE_ISSUE_REASON:-seat $id was stopped: it ran with no tmux window (SPL-8341). Its work is on the remote; a new lane continues it}" &&
    timeout 300 ${TCW_ISSUE_CMD:-./run -a do_spl_lane_issue} </dev/null >/dev/null 2>&1 ) || rc=$?
  if (( rc == 0 )); then _wls_say "issue $(sed -n 1p "$life/issue") of $id ended ($st)"; return 0; fi
  _wls_say "WARN issue $(sed -n 1p "$life/issue") of $id was not ended (rc $rc); by hand: cd csi-spl-orc && AGENT_ID=$id LANE_ISSUE_OP=end LANE_ISSUE_STATUS=$st LANE_ISSUE_REASON='<why>' DRY_RUN=0 ./run -a do_spl_lane_issue" >&2
}

wls_retire() {  # ID DRY-RUN
  local rc=0 args=(--apply)
  [[ "$2" == 1 ]] && args=()
  bash "$_wls_lib/../scripts/agent-id-retire.sh" "${args[@]}" "$1" || rc=$?
  (( rc == 4 )) && return 3
  (( rc == 0 )) || { _wls_say "retire of $1 failed (rc $rc); its number stays held" >&2; return 1; }
}

# The checks that read only; sets WLS_*. 3 refused, 6 unsaved work.
wls_check() {  # ID
  local id="$1" why row
  WLS_WHY="" WLS_PID=""
  if why="$(wls_id_refused "$id")"; then _wls_refuse "$why"; return 3; fi
  wls_read_panes || { _wls_refuse "$WLS_WHY"; return 3; }
  row="$(cut -d'|' -f3- <<<"$WLS_PANES" | grep -E "(^|[^A-Za-z0-9])${id}([^0-9]|\$)" | sed -n 1p)"
  if [[ -n "$row" ]]; then
    _wls_refuse "the window '$row' still carries $id, under a name this tool does not take for its own"; return 3
  fi
  wls_read_process "$id" || { _wls_refuse "$id has no window, and $WLS_WHY"; return 3; }
  [[ -n "$WLS_PID" ]] || return 0
  if row="$(seat_pane_row_of "$WLS_PID" "$WLS_PANES")"; then
    _wls_refuse "$id (pid $WLS_PID) runs in pane ${row%%|*}, window '${row#*|*|}': it has a window, close that one"; return 3
  fi
  if [[ "$(seat_self_chain)" == *" $WLS_PID "* ]]; then
    _wls_refuse "$id (pid $WLS_PID) is the caller itself; another seat closes it"; return 3
  fi
  why="$(wls_unsaved "$WLS_WT" "$id")" || return 0
  WLS_WHY="$why"
  _wls_refuse "$id (pid $WLS_PID) has no window, but $why"
  return 6
}

wls_close() {  # ID DRY-RUN
  local id="$1" dry="$2" rc=0 snap done_f rest why
  wls_check "$id" || rc=$?
  if (( rc != 0 )); then
    (( rc == 6 && dry == 0 )) && wls_tell_holder "$id" "$WLS_WHY"
    return "$rc"
  fi
  if [[ -z "$WLS_PID" ]]; then
    _wls_say "$([[ "$dry" == 1 ]] && echo '[dry-run] ')$id has no window and no live process: retiring the id only"
    wls_retire "$id" "$dry"; return
  fi
  snap="$(seat_tree_walk "$(seat_top_of "$WLS_PID" "$id")")"
  if ! grep -xF "$WLS_PID $WLS_START" <<<"$snap" >/dev/null; then _wls_refuse "pid $WLS_PID of $id changed while it was read"; return 3; fi
  # Another process under the id would run on, with no record to close it by.
  rest="$(seat_pids_of "$id" any-root | grep -vxF -f <(cut -d' ' -f1 <<<"$snap") | paste -sd, -)"
  if [[ -n "$rest" ]]; then _wls_refuse "pid $rest carries $id too, outside the tree of pid $WLS_PID: end or tell apart that one first"; return 3; fi
  if [[ "$dry" == 1 ]]; then
    _wls_say "[dry-run] would end $id, which has no window: pid $WLS_PID start $WLS_START (tree: $(cut -d' ' -f1 <<<"$snap" | paste -sd, -)), then retire it"
    return 0
  fi
  # The agent ran on while the checks did: its files once more.
  if [[ -n "$WLS_WT" ]] && ! wls_gone "$WLS_WT" && [[ -e "$WLS_WT/.git" ]] && why="$(wls_dirty "$WLS_WT")"; then
    _wls_refuse "$id (pid $WLS_PID) has no window, but $why"; wls_tell_holder "$id" "$why"; return 6
  fi
  _wls_say "$id has no window: ending pid $WLS_PID start $WLS_START"
  # done first, so no watchdog pass reads the end as a crash
  done_f="${SPOOL_ROOT:?}/${id:?}/lifetime/done"
  mkdir -p "${done_f%/*}" 2>/dev/null && date -u +%FT%TZ >"$done_f"
  seat_tree_end "$snap"
  for _ in $(seq 1 20); do [[ -n "$(seat_tree_live "$snap")" ]] || break; sleep 0.1; done
  if [[ -n "$(seat_tree_live "$snap")" ]]; then
    rm -f "${SPOOL_ROOT:?}/${id:?}/lifetime/done"
    _wls_say "FAILED $id still runs (pids $(seat_tree_live "$snap" | cut -d' ' -f1 | paste -sd, -)); not retired" >&2
    return 1
  fi
  wls_issue_end "$id"
  wls_retire "$id" 0
}
