#!/bin/bash
#------------------------------------------------------------------------------
# The steps of the land train on LangGraph, done on the box with the functions
# of the bash train (SPL-9156, spec 157 section 4.23); called by
# spl-land-train-graph.func.sh, which sets LT_DIR, LT_STATE, LT_WT, LT_RESUMED.
# A step may be asked twice (the run was killed in it): each is safe to repeat.
#------------------------------------------------------------------------------

# --- the steps: each sets its answer in LT_SAY; 1 = it cannot be done now ---------
# _spl_land_train_step <name> <args> - only a step that exists, with whole entries.
_spl_land_train_step() {
  local n=$(($# - 1)) bad=0
  case "${1:-}" in
    take) (( n == 0 )) || bad=1 ;;
    stack) (( n % 4 == 0 )) || bad=1 ;;
    gate) (( n == 1 )) || bad=1 ;;
    sendback) (( n == 6 )) || bad=1 ;;
    push) (( n >= 7 && (n - 2) % 5 == 0 )) || bad=1 ;;
    release) (( n >= 2 )) || bad=1 ;;
    *) bad=1 ;;
  esac
  (( bad == 0 )) || { echo "GAVE-UP LAND-TRAIN: the graph asked for the step '${1:-}' with $n arguments"; return 1; }
  "_spl_land_train_step_$1" "${@:2}"
}

_spl_land_train_step_fetch() {
  git -C "$LT_DIR" fetch -q "$LT_REMOTE" "+refs/heads/master:$LT_MASTER_REF" && _spl_land_queue_fetch "$LT_DIR" "$LT_REMOTE" ||
    { echo "GAVE-UP LAND-TRAIN: cannot fetch $LT_REMOTE master and its queue"; return 1; }
}

# take -> the entries of a train, `<seq> <lane> <sha> <go>` each
_spl_land_train_step_take() {
  _spl_land_train_step_fetch || return 1
  _spl_land_train_fetch_shas "$LT_DIR" "$LT_REMOTE"
  mapfile -t LT_SAY < <(_spl_land_train_order "$LT_DIR")
  _spl_land_train_log "train: ${#LT_SAY[@]} entries on $LT_REMOTE/master $(git -C "$LT_DIR" rev-parse --short "$LT_MASTER_REF")"
}

# stack <seq> <lane> <sha> <go>... -> master's sha, then a line per entry that
# rides: `<entry> <its rebased top> <that tree>`. An entry released meanwhile
# (this step, killed, sent it back) is left out.
_spl_land_train_step_stack() {
  local i; local -a e=()
  _spl_land_train_step_fetch || return 1
  while (( $# >= 4 )); do
    if _spl_land_train_is_queued "$1 $2 $3 $4"; then e+=("$1 $2 $3 $4"); else _spl_land_train_log "$1 is no longer queued: left out"; fi
    shift 4
  done
  _spl_land_train_stack "${e[@]}"
  LT_SAY=("${LT_TOP[0]}")
  for ((i = 1; i <= LT_N; i++)); do
    LT_SAY+=("${LT_ENTRY[$i]} ${LT_TOP[$i]} $(git -C "$LT_WT" rev-parse "${LT_TOP[$i]}^{tree}")")
  done
}

# _spl_land_train_is_queued <entry> - in the queue as fetched last.
_spl_land_train_is_queued() {
  _spl_land_train_queued "$LT_DIR" | cut -d' ' -f1-4 | awk -v e="$1" '$0 == e { hit = 1 } END { exit !hit }'
}

# gate <sha> -> pass | fail | gone: a stack whose commits are not here any more
# is no red one, its lanes are not sent back.
_spl_land_train_step_gate() {
  LT_SAY=(gone)
  git -C "$LT_WT" cat-file -e "$1^{commit}" 2>/dev/null || { _spl_land_train_log "the stack ${1:0:12} is gone: built again"; return 0; }
  if _spl_land_train_gate "$1"; then LT_SAY=(pass); else LT_SAY=(fail); fi
}

# sendback <seq> <lane> <sha> <go> <the top below it> <its top> -> ok
_spl_land_train_step_sendback() {
  LT_SAY=(ok)
  _spl_land_queue_fetch "$LT_DIR" "$LT_REMOTE" || return 1
  _spl_land_train_is_queued "$1 $2 $3 $4" || return 0
  _spl_land_train_sendback "$1 $2 $3 $4" "$(_spl_land_train_red_why "$5" "$6")"
}

# push <the tree a gate passed> <base> then <seq> <lane> <sha> <go> <top>... ->
# landed | moved | refused. A top already on master is a push that landed
# before this step was killed. A resumed run may be hours old: each entry is
# checked again first, and one that fails has the train built again.
_spl_land_train_step_push() {
  local tree="$1" top rc=0 i
  LT_N=0 LT_SEQ=() LT_ENTRY=() LT_TOP=([0]="$2"); shift 2
  while (( $# >= 5 )); do
    # shellcheck disable=SC2034 # read by spl-land-train.func.sh, as LT_GATED below
    LT_N=$((LT_N + 1)) LT_SEQ[LT_N]="$1" LT_ENTRY[LT_N]="$1 $2 $3 $4" LT_TOP[LT_N]="$5"; shift 5
  done
  top="${LT_TOP[$LT_N]}"
  _spl_land_train_step_fetch || return 1
  if git -C "$LT_WT" merge-base --is-ancestor "$top" "$LT_MASTER_REF" 2>/dev/null; then LT_SAY=(landed); return 0; fi
  LT_SAY=(moved)
  for ((i = 1; LT_RESUMED && i <= LT_N; i++)); do
    _spl_land_train_still "${LT_ENTRY[$i]}" || return 0
  done
  # shellcheck disable=SC2034
  LT_GATED["$tree"]=0
  _spl_land_train_push_master "$LT_REMOTE" || rc=$?
  case "$rc" in
    0) LT_SAY=(landed) ;;
    9) _spl_land_train_log "$LT_REMOTE/master moved during the push: rebuild the train" ;;
    *) LT_SAY=(refused) ;;
  esac
}

# _spl_land_train_still <entry> - queued, and the queue's checks hold (strict).
_spl_land_train_still() {
  local seq lane sha go why="it is no longer queued"
  read -r seq lane sha go <<<"$1"
  _spl_land_train_is_queued "$1" && why="$(_spl_land_queue_verify "$LT_WT" "$LT_REMOTE" "$lane" "$sha" "$go" strict)" && return 0
  _spl_land_train_log "$seq changed since its gate ($why): the train is built again"; return 1
}

# release <top> <seq>... -> ok: the journal the push wrote, finished as the
# replay does (an entry released already is skipped).
_spl_land_train_step_release() {
  _spl_land_train_replay "$LT_DIR" "$LT_REMOTE" "$LT_STATE" "this run" || return 1
  LT_SAY=(ok)
  echo "LANDED LAND-TRAIN: $1 on $LT_REMOTE/master, $(($# - 1)) lanes: ${*:2}"
}
