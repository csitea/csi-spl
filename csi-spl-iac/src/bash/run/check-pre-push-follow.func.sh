#!/bin/bash
# The land gate follows master between two test files (SPL-10281; owner
# HUM-10, t1 0cf29e1b, msgs 7919a48a and 8d01d30e: "sort some files in
# alphabetical order and just take the next one in alphabetical order in some
# kind of a loop", "perform the rebasement between the tests"). Sourced by
# check-pre-push.func.sh; functions only.
#
# Only the push worker's land gate follows (PRE_PUSH_REF=master and the
# worker's SPL_PUSH_MASTER_STATE, where it reads the new head back); the
# hook's own run, a hand run and the land train do not. PRE_PUSH_FOLLOW=0 is
# the undo. Between two batches of a part that runs file by file (today: orc,
# its batches of ORC_TEST_JOBS files), _ppw_step fetches master and, when it
# moved and the tree is clean, rebases onto it: the next batch runs on the
# new code and the loop keeps its place. A conflict aborts the rebase and
# stops the run; a rebase that changes the gate's own code starts the gate
# over, once (_PPW_GATE_PATHS). At most PRE_PUSH_FOLLOW_MAX (5) rebases a
# run: after them the run finishes on the last base and the worker's carried
# push does the rest. The state crosses the parts' subshells in _PPW_STATE:
#   n <rebases>, last <base sha>, conflict <base sha>, restart <base sha>.
_PPW_GATE_PATHS="csi-spl-iac/src/bash/run/check-pre-push* csi-spl-iac/lib csi-spl-iac/run csi-spl-iac/src/bash/run/run.sh"

_ppw_on() {
  [[ "${_PP_REF:-}" == master && "${PRE_PUSH_FOLLOW:-1}" == 1 && -n "${_PPW_STATE:-}" \
    && -n "${SPL_PUSH_MASTER_STATE:-}" && -d "${SPL_PUSH_MASTER_STATE:-}" ]]
}
_ppw_get() { sed -n "s/^$1 //p" "$_PPW_STATE" 2>/dev/null | tail -n1; }
_ppw_put() { printf '%s %s\n' "$1" "$2" >>"$_PPW_STATE"; }
# <tree> <base> -> rc 0 go on (rebased or not), 3 conflict (aborted), 4 the
# gate's own code moved (rebased; start over)
_ppw_step() {
  local tree="$1" base="$2" rem br mb new n gate=""
  _ppw_on && [[ "$tree" == "${_PP_TOP:-}" && "$base" == */* ]] || return 0
  n="$(_ppw_get n)"; n="${n:-0}"
  (( n < ${PRE_PUSH_FOLLOW_MAX:-5} )) || return 0
  rem="${base%%/*}" br="${base#*/}"
  mb="$(git -C "$tree" merge-base HEAD "$base" 2>/dev/null)" || return 0
  timeout 120 git -C "$tree" fetch -q "$rem" "+refs/heads/$br:refs/remotes/$rem/$br" 2>/dev/null || return 0
  new="$(git -C "$tree" rev-parse -q --verify "$base^{commit}")" || return 0
  [[ "$new" != "$mb" ]] && ! git -C "$tree" merge-base --is-ancestor "$new" HEAD 2>/dev/null || return 0
  [[ -z "$(git -C "$tree" status --porcelain 2>/dev/null)" ]] || { _ppw_log "no rebase onto ${new:0:12}: the tree is not clean"; return 0; }
  # shellcheck disable=SC2086 # a list of pathspecs, the * is git's
  git -C "$tree" diff --quiet "$mb" "$new" -- $_PPW_GATE_PATHS 2>/dev/null || gate=1
  if [[ -n "$gate" && "${PRE_PUSH_FOLLOW_RESTARTED:-0}" == 1 ]]; then
    _ppw_log "no rebase onto ${new:0:12}: it changes the gate's code again (started over once already)"; return 0
  fi
  if ! git -C "$tree" -c "user.name=$(git -C "$tree" log -1 --format=%cn)" -c "user.email=$(git -C "$tree" log -1 --format=%ce)" \
      rebase -q "$new" >/dev/null 2>&1; then
    git -C "$tree" rebase --abort >/dev/null 2>&1
    _ppw_put conflict "$new"; _ppw_log "rebase onto ${new:0:12} conflicts (aborted): the run stops"; return 3
  fi
  _ppw_put n "$(( n + 1 ))"; _ppw_put last "$new"
  _ppw_log "rebased onto ${new:0:12} (was ${mb:0:12}), rebase $(( n + 1 )); the next file runs on it"
  [[ -z "$gate" ]] || { _ppw_put restart "$new"; return 4; }
  return 0
}
_ppw_log() {
  local now; TZ=UTC printf -v now '%(%FT%TZ)T' -1
  printf '%s\n' "$now ${SPOOL_AGENT_ID:-${USER:-}} PART ${_PP_CUR:--} follow: $1 tree=${_PP_TOP:-} ref=${_PP_REF:-}" >>"${_PP_LOG:-/dev/null}" 2>/dev/null
  echo "pre-push follow: $1"
}
# <part> <file> <how: ran|repeat> <secs> <rc>: E, one line per file
_ppw_file_log() {
  local now; TZ=UTC printf -v now '%(%FT%TZ)T' -1
  printf '%s\n' "$now ${SPOOL_AGENT_ID:-${USER:-}} PART $1 file: $2 $3 rc=$5 ${4}s master=$(git -C "$_PP_TOP" merge-base HEAD "$_PPW_BASE" 2>/dev/null | cut -c1-12) tree=${_PP_TOP:-} ref=${_PP_REF:-}" >>"${_PP_LOG:-/dev/null}" 2>/dev/null
}
# <tree> <part> <files> <runner fn> <batch size>: A and B. <runner fn> <tree>
# <files...> runs those files; the files go in alphabetical order, a batch at
# a time, with _ppw_step before each batch. Then each file that ran on an
# older base runs once more when the newer commits touch its inputs (the
# carry rule, _pp_carry_shared, for the part; a failed or unclear call runs
# it). rc: the worst runner rc; 3 conflict; 4 start over.
_ppw_loop() {
  local tree="$1" part="$2" fn="$4" size="${5:-1}" rc=0 r f t0 i=0 mb
  local -a files batch again=()
  local -A on=()
  mapfile -t files < <(tr ' ' '\n' <<<"$3" | sed '/^$/d' | LC_ALL=C sort -u)
  while (( i < ${#files[@]} )); do
    r=0; _ppw_step "$tree" "$_PPW_BASE" || r=$?
    (( r == 3 || r == 4 )) && return "$r"
    batch=(); for f in "${files[@]:i:size}"; do [[ -e "$tree/$f" ]] && batch+=("$f"); done
    i=$(( i + size )); (( ${#batch[@]} )) || continue
    mb="$(git -C "$tree" merge-base HEAD "$_PPW_BASE")"; t0=$SECONDS
    r=0; "$fn" "$tree" "${batch[@]}" || r=$?; (( r > rc )) && rc=$r
    for f in "${batch[@]}"; do on[$f]="$mb"; _ppw_file_log "$part" "$f" ran "$(( SECONDS - t0 ))" "$r"; done
  done
  mb="$(git -C "$tree" merge-base HEAD "$_PPW_BASE")"
  for f in "${files[@]}"; do
    [[ -n "${on[$f]:-}" && "${on[$f]}" != "$mb" && -e "$tree/$f" ]] || continue
    _ppw_touched "$tree" "$part" "${on[$f]}" "$mb" "$f" && again+=("$f")
  done
  r="$(_ppw_get repeated)"; _ppw_put repeated "$(( ${r:-0} + ${#again[@]} ))"
  (( ${#again[@]} )) || return "$rc"
  t0=$SECONDS; r=0; "$fn" "$tree" "${again[@]}" || r=$?; (( r > rc )) && rc=$r
  for f in "${again[@]}"; do _ppw_file_log "$part" "$f" repeat "$(( SECONDS - t0 ))" "$r"; done
  return "$rc"
}
# <tree> <part> <old base> <new base> <file> -> rc 0 when the commits
# <old>..<new> may affect <file>: they change it, or they touch an input of
# the part (_pp_carry_shared of the lane's change), or the check fails
_ppw_touched() {
  local sh
  git -C "$1" diff --quiet "$3" "$4" -- "$5" 2>/dev/null || return 0
  sh="$(_pp_carry_shared "$1" "$2" "$3" "$4" "$4" HEAD)" || return 0
  [[ -n "$sh" ]]
}
