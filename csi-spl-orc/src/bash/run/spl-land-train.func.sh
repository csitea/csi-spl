#!/bin/bash
#------------------------------------------------------------------------------
# @description The land train (spec 206 F3 row R10, SPL-8222): one worker, on
# @description the dispatch lease holder's machine, lands every queued entry of
# @description the land queue (do_spl_land_queue, R09) with ONE gate and ONE
# @description push. A pass: the holder check (a stale lease or one held on
# @description another machine: SKIP, nothing touched), the entries, the leave
# @description rule (2+ entries, or the oldest waited LAND_TRAIN_WAIT_S), the
# @description land slot claimed as its lock (refs/land-slot, as
# @description do_spl_push_master), then in a scratch worktree on <remote>/master:
# @description each entry, `fix` / `revert` ranges first, then by number, at most
# @description LAND_TRAIN_MAX of them, is checked again (R09's (a)..(d)) and
# @description rebased onto the stack (committer = its author) with S1 checked
# @description on the exact patch: its rebased commits against its GO'd range
# @description <its base>..<GO sha> with Rule 2's matcher
# @description (_spl_accepted_close_patches). Its base is the merge base with
# @description master, or the head of a queued entry it sits on, which must ride
# @description ahead of it in this train: a range that carries another entry's
# @description commits never lands them without that entry's own GO. A second
# @description migration waits for the next train (S8). A refused entry, a
# @description conflict or an S1 miss sends that lane back ("rebase, delta GO")
# @description and releases its entry. Then one gate (tier auto) on the top. Red:
# @description bisect by halves (at most log2 N more gates), the first red
# @description entry is the culprit, sent back with the FAIL lines, and the rest
# @description is rebuilt without it and gated AGAIN before its push: a pushed
# @description sha is always one a gate passed on that exact tree. One push of
# @description the gated sha to master (a fast-forward, never forced; a moved
# @description master rebuilds the train, LAND_TRAIN_RETRIES times), then per
# @description lane `<iso> <base>..<top>` in its pushes.log (spec 157 Rule 2)
# @description and its entry released. The push is journaled first
# @description (<state>/landing): a run killed between the push and the
# @description releases leaves it, and the next pass, under the lock, reads
# @description its top on master as landed: each range recorded, each entry
# @description released, none sent back (SPL-9450). Every send-back writes the lane's
# @description phase build again (spl_lane_phase_set, spec 206 F4 row R14b):
# @description it works again, so the box pick counts it. The why: csi-spl-doc/specs/016-spool-testability/land-train.md.
# @description With LAND_TRAIN_LANGGRAPH=dev the same steps run as a LangGraph
# @description graph (spl-land-train-graph.func.sh, SPL-9156), and a killed
# @description train resumes after its last finished step.
# @description LAND_TRAIN_CMD=show (default) prints the queue and what a train
# @description would take; run is a dry run (the plan, nothing pushed, sent or
# @description released) unless DRY_RUN=0.
# @param LAND_TRAIN_CMD (optional) - show (default) | run
# @param LAND_TRAIN_MAX (optional) - the most lanes in one train; default cnf env.land_train.max, else 4
# @param LAND_TRAIN_WAIT_S (optional) - a single entry leaves after this wait; default cnf env.land_train.wait_s, else 300
# @param LAND_TRAIN_RETRIES (optional) - pushes refused by a moved master, each a rebuilt train; default cnf env.land_train.retries, else 3
# @param LAND_TRAIN_LANGGRAPH (optional) - none, or dev / prd: the train runs as a LangGraph graph with its checkpoints in that hub's Postgres; default cnf env.land_train.langgraph, else none
# @param LAND_TRAIN_GRAPH_CMD (optional) - with LAND_TRAIN_LANGGRAPH: the graph's process, run as `<cmd> <run id> <tries>`, its DSN from LAND_TRAIN_GRAPH_DSN (tests); default delivery_graph.land_train in the container
# @param LAND_TRAIN_GRAPH_STARTS (optional) - a graph run started this often without an end is dropped; default 4
# @param CON_DELIVERY_GRAPH (optional) - that container; default con-csi-csi-spl-delivery-graph
# @param LAND_TRAIN_REMOTE (optional) - default origin
# @param LAND_TRAIN_STATE (optional) - the lock and gate logs; default <SPOOL_ROOT>/dispatch/land-train
# @param LAND_TRAIN_GATE_CMD (optional) - the gate, run as `<cmd> <worktree> <sha>` in the scratch worktree; default do_check_pre_push, tier auto, ref master
# @param LAND_TRAIN_SEND_CMD (optional) - the send-back, run as `<cmd> --from <holder> --to <lane> --kind reject --task <task> --body <text>`; default spool-send.sh
# @param SPOOL_ROOT (optional) - the spool root (the lease, the holder's outbox, the lanes' pushes.log), default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0, for run
# @example ./run -a do_spl_land_train
# @example LAND_TRAIN_CMD=run DRY_RUN=0 ./run -a do_spl_land_train
#------------------------------------------------------------------------------

do_spl_land_train() {
  local cmd="${LAND_TRAIN_CMD:-show}" remote="${LAND_TRAIN_REMOTE:-origin}" dir dry=1
  dir="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FATAL LAND-TRAIN: not in a git checkout"; return 1; }
  [[ "${DRY_RUN:-1}" == 0 ]] && dry=0
  _spl_land_train_libs || return 1
  _spl_land_train_knobs "$dir" || return 1
  case "$cmd" in
    show|run) ;;
    *) echo "FATAL LAND-TRAIN: LAND_TRAIN_CMD must be show or run, got '$cmd'"; return 1 ;;
  esac
  LT_REMOTE="$remote" LT_MASTER_REF="refs/remotes/$remote/master"
  # A run off the holder's machine stops here, before any fetch: the box-crons
  # row land-train ticks on every box every minute.
  [[ "$cmd" == run ]] && { _spl_land_train_holder || return 0; }
  _spl_land_queue_fetch "$dir" "$remote" || { echo "FATAL LAND-TRAIN: cannot fetch refs/land-queue/* from $remote"; return 1; }
  _spl_land_train_fetch_shas "$dir" "$remote"
  if [[ "$cmd" == show ]]; then
    _spl_land_queue_show "$dir"; _spl_land_train_plan "$dir"; return 0
  fi
  local state="${LAND_TRAIN_STATE:-${SPOOL_ROOT:-/var/spool-hub}/dispatch/land-train}"
  mkdir -p "$state" || { echo "FATAL LAND-TRAIN: cannot create $state"; return 1; }
  (
    flock -n 9 || { echo "SKIP LAND-TRAIN: another train runs ($state/lock)"; exit 0; }
    _spl_land_train_run "$dir" "$remote" "$state" "$dry"
  ) 9>"$state/lock"
}

# _spl_land_train_libs - the land queue (it brings the lease and the land
# slot), Rule 2's matcher and its patch-id, the push worker's moved-master test.
_spl_land_train_libs() {
  local d="${BASH_SOURCE[0]%/*}" f
  declare -F do_log >/dev/null || do_log() { echo "$*" >&2; }
  for f in spl-land-queue:_spl_land_queue_verify spl-accepted-close:_spl_accepted_close_patches \
    spl-done-claim-check:spl_done_claim_patch_id spl-push-master:_spl_push_master_moved spl-lane-phase:spl_lane_phase_set \
    spl-land-train-graph:_spl_land_train_graph spl-land-train-steps:_spl_land_train_step \
    spl-land-train-dsn:_spl_land_train_graph_dsn spl-langgraph-checkpointer:spl_langgraph_proxy_start; do
    declare -F "${f#*:}" >/dev/null && continue
    # shellcheck source=/dev/null
    source "$d/${f%%:*}.func.sh" || { echo "FATAL LAND-TRAIN: cannot read $d/${f%%:*}.func.sh"; return 1; }
  done
  # shellcheck source=../../../lib/bash/funcs/spl-wt-drop.func.sh
  declare -F spl_wt_drop >/dev/null || source "$d/../../../lib/bash/funcs/spl-wt-drop.func.sh" || return 1
  _spl_land_queue_libs
}

# _spl_land_train_knobs <dir> - LT_MAX, LT_WAIT, LT_RETRIES, LT_GRAPH: the env, else
# the cnf env.land_train (SPL_CNF, else the checkout's all.env.yaml), else 4 / 300 / 3 / none.
_spl_land_train_knobs() {
  local cnf="${SPL_CNF:-}" k v ev
  [[ -r "$cnf" ]] || cnf="$1/csi-spl-cnf/csi-spl/all.env.yaml"
  local -A def=([max]=4 [wait_s]=300 [retries]=3) got=()
  for k in max wait_s retries; do
    ev="LAND_TRAIN_${k^^}"; v="${!ev:-}"
    [[ -z "$v" && -r "$cnf" ]] && command -v yq >/dev/null && v="$(yq ".env.land_train.$k // \"\"" "$cnf" 2>/dev/null)"
    [[ -z "$v" ]] && v="${def[$k]}"
    [[ "$v" =~ ^[1-9][0-9]*$ ]] || { echo "FATAL LAND-TRAIN: $ev (or cnf env.land_train.$k) must be a positive integer, got '$v'"; return 1; }
    got[$k]="$v"
  done
  LT_MAX="${got[max]}" LT_WAIT="${got[wait_s]}" LT_RETRIES="${got[retries]}"
  # shellcheck disable=SC2034 # LT_GRAPH_CON is read by spl-land-train-graph.func.sh
  LT_GRAPH="${LAND_TRAIN_LANGGRAPH:-}" LT_GRAPH_CON="${CON_DELIVERY_GRAPH:-con-csi-csi-spl-delivery-graph}"
  [[ -z "$LT_GRAPH" && -r "$cnf" ]] && command -v yq >/dev/null && LT_GRAPH="$(yq '.env.land_train.langgraph // ""' "$cnf" 2>/dev/null)"
  [[ "${LT_GRAPH:=none}" =~ ^(none|dev|prd)$ ]] || { echo "FATAL LAND-TRAIN: LAND_TRAIN_LANGGRAPH (or cnf env.land_train.langgraph) must be none, dev or prd, got '$LT_GRAPH'"; return 1; }
}

_spl_land_train_now() { echo "${LAND_TRAIN_NOW:-$(date +%s)}"; }
_spl_land_train_log() { echo "$(date -u +%TZ) $*"; }

# _spl_land_train_queued <dir> - the queued entries, oldest first:
# `<seq> <lane> <sha> <go> <at>` (bad and released ones left out).
_spl_land_train_queued() {
  _spl_land_queue_rows "$1" | awk '$6 == "queued" { print $1, $2, $3, $4, $5 }'
}

# _spl_land_train_plan <dir> - one line: what a train would take now, or why
# it waits; 1 when no train leaves.
_spl_land_train_plan() {
  local rows n oldest age
  rows="$(_spl_land_train_queued "$1")"
  n="$(grep -c . <<<"$rows")"
  (( n )) || { echo "land train: no queued entry"; return 1; }
  oldest="$(awk 'NR == 1 { print $5 }' <<<"$rows")"; [[ "$oldest" =~ ^[0-9]+$ ]] || oldest=0
  age=$(( $(_spl_land_train_now) - oldest ))
  if (( n < 2 && age < LT_WAIT )); then
    echo "land train: waits, 1 entry, the oldest queued ${age} s of $LT_WAIT s"; return 1
  fi
  echo "land train: leaves with $(( n < LT_MAX ? n : LT_MAX )) of $n queued (max $LT_MAX, oldest ${age} s)"
}

# _spl_land_train_holder - LT_HOLDER, the live lease holder on this machine;
# 1 with one SKIP line when the lease is stale, unreadable or held elsewhere.
_spl_land_train_holder() {
  local why
  spl_lease_init ro >/dev/null 2>&1 || { echo "SKIP LAND-TRAIN: the dispatch lease cannot be read"; return 1; }
  spl_lease_conf; spl_lease_read
  why="$(_spl_land_queue_holder)" || { echo "SKIP LAND-TRAIN: ${why#(a) }: the train runs only where the holder is"; return 1; }
  LT_HOLDER="$why"
}

# _spl_land_train_run <dir> <remote> <state> <dry> - one pass, under the lock
# (the holder check ran before the fetch: LT_HOLDER). A journal a killed run
# left is replayed even when no train leaves now: its lanes wait for the word.
# So is a graph run it left; with the switch off that run is dropped, its stack is old.
_spl_land_train_run() {
  local dir="$1" remote="$2" state="$3" dry="$4" me seq rc=0 leave=1 left=0
  _spl_land_train_plan "$dir" || leave=0
  [[ -s "$state/landing" || ( "$LT_GRAPH" != none && -s "$state/graph-run" ) ]] && left=1
  (( leave )) || [[ "$dry" == 0 && "$left" == 1 ]] || return 0
  if (( dry )); then
    _spl_land_train_order "$dir" | sed 's/^/DRY_RUN would take /'
    echo "DRY_RUN nothing pushed, sent back or released; DRY_RUN=0 to run the train"; return 0
  fi
  me="$(_spl_land_slot_owner "land-train@$(spl_box_name)")"
  seq="$(_spl_land_slot_claim "$dir" "$remote" "$me" "$(git -C "$dir" rev-parse HEAD)")" ||
    { echo "GAVE-UP LAND-TRAIN: cannot claim the land slot on $remote"; return 1; }
  _spl_land_train_log "claimed the land slot $seq as the train's lock"
  if ! _spl_land_slot_wait "$dir" "$remote" "$me"; then
    echo "GAVE-UP LAND-TRAIN: refs/land-slot/* unreadable; nothing pushed"; rc=1
  elif [[ "$LT_GRAPH" != none ]]; then
    _spl_land_train_graph "$dir" "$remote" "$state" "$leave" || rc=$?
  else
    rm -f "$state/graph-run"
    _spl_land_train_replay "$dir" "$remote" "$state" || rc=$?
    (( rc || ! leave )) || _spl_land_train_go "$dir" "$remote" "$state" || rc=$?
  fi
  _spl_land_slot_release "$dir" "$remote" "$seq" train | sed "s/^/$(date -u +%TZ) /"
  return "$rc"
}

# _spl_land_train_order <dir> - the train's entries: `fix` / `revert` ranges
# first, then the rest, each by number; at most LT_MAX. `<seq> <lane> <sha> <go>`.
_spl_land_train_order() {
  local seq lane sha go front
  while read -r seq lane sha go _; do
    [[ -n "$seq" ]] || continue
    front=1
    git -C "$1" cat-file -e "$sha^{commit}" 2>/dev/null &&
      [[ -z "$(git -C "$1" log --format=%s "$(_spl_land_train_mbase "$1" "$sha")..$sha" 2>/dev/null |
        grep -vE '^((fix|revert)(\(|:|!)|Revert ")')" ]] && front=0
    echo "$front $seq $lane $sha $go"
  done < <(_spl_land_train_queued "$1") | sort -k1,1n -k2,2 | awk -v m="$LT_MAX" 'NR <= m' | cut -d' ' -f2-
}

# _spl_land_train_mbase <dir> <sha> - its merge base with the fetched master.
_spl_land_train_mbase() {
  git -C "$1" merge-base "$2" "${LT_MASTER_REF:-refs/remotes/origin/master}" 2>/dev/null
}

# _spl_land_train_go <dir> <remote> <state> - under the slot: fetch master,
# take the entries, then build, gate and push, LT_RETRIES times on a moved master.
_spl_land_train_go() {
  local dir="$1" remote="$2" state="$3" try rc
  local -a take
  for ((try = 1; try <= LT_RETRIES; try++)); do
    git -C "$dir" fetch -q "$remote" "+refs/heads/master:$LT_MASTER_REF" || { echo "GAVE-UP LAND-TRAIN: cannot fetch $remote master"; return 1; }
    _spl_land_queue_fetch "$dir" "$remote"
    _spl_land_train_fetch_shas "$dir" "$remote"
    mapfile -t take < <(_spl_land_train_order "$dir")
    (( ${#take[@]} )) || { echo "land train: no queued entry left"; return 0; }
    _spl_land_train_log "train try $try/$LT_RETRIES: ${#take[@]} entries on $remote/master $(git -C "$dir" rev-parse --short "$LT_MASTER_REF")"
    rc=0; _spl_land_train_once "$dir" "$remote" "$state" "${take[@]}" || rc=$?
    (( rc == 9 )) || return "$rc"
    _spl_land_train_log "$remote/master moved during the push: rebuild the train"
  done
  echo "GAVE-UP LAND-TRAIN: $remote/master moved during each of $LT_RETRIES pushes; the entries stay queued"; return 1
}

# _spl_land_train_fetch_shas <dir> <remote> - the review branches, once, when
# an entry's sha is not here (its lane pushed it only there).
_spl_land_train_fetch_shas() {
  local sha
  while read -r _ _ sha _; do
    git -C "$1" cat-file -e "$sha^{commit}" 2>/dev/null && continue
    git -C "$1" fetch -q "$2" '+refs/heads/review/*:refs/remotes/'"$2"'/review/*' 2>/dev/null; return 0
  done < <(_spl_land_train_queued "$1")
}

# _spl_land_train_once <dir> <remote> <state> <entry>... - one train on the
# fetched master in a scratch worktree. 0 = landed or nothing left; 9 = master
# moved (rebuild); 1 = gave up, every entry left stays queued.
_spl_land_train_once() {
  local dir="$1" remote="$2" state="$3" wt rc=0
  shift 3
  wt="$(mktemp -d "${TMPDIR:-/tmp}/land-train.XXXXXX")" || { echo "GAVE-UP LAND-TRAIN: no scratch dir"; return 1; }
  rmdir "$wt"
  git -C "$dir" worktree add -q --detach "$wt" "$LT_MASTER_REF" >/dev/null 2>&1 ||
    { echo "GAVE-UP LAND-TRAIN: cannot add the scratch worktree $wt"; return 1; }
  LT_WT="$wt" LT_STATE="$state"
  declare -gA LT_GATED=()
  _spl_land_train_land "$remote" "$@" || rc=$?
  spl_wt_drop "$dir" "$wt"
  return "$rc"
}

# _spl_land_train_land <remote> <entry>... - stack, gate, split on red, push.
_spl_land_train_land() {
  local remote="$1" i c
  shift
  local -a rest=("$@")
  while :; do
    _spl_land_train_stack "${rest[@]}"
    (( LT_N )) || { echo "land train: nothing left to land"; return 0; }
    _spl_land_train_gate "${LT_TOP[$LT_N]}" && break
    _spl_land_train_bisect; c="$LT_CULPRIT"
    _spl_land_train_sendback "${LT_ENTRY[$c]}" "$(_spl_land_train_red_why "${LT_TOP[$((c - 1))]}" "${LT_TOP[$c]}")"
    rest=()
    for ((i = 1; i <= LT_N; i++)); do
      (( i == c )) || rest+=("${LT_ENTRY[$i]}")
    done
    _spl_land_train_log "rebuild without ${LT_SEQ[$c]}: ${#rest[@]} entries, gated again before any push"
  done
  _spl_land_train_push "$remote"
}

# _spl_land_train_red_why <the top below it> <its top> - why the culprit goes back.
_spl_land_train_red_why() {
  echo "the train's gate is red with your range on $(git -C "$LT_WT" rev-parse --short "$1") and green without it ($(_spl_land_train_fails "$2"))"
}

# _spl_land_train_stack <entry>... - rebuilds the stack from master: LT_N
# entries ride, i = 1..LT_N: LT_SEQ[i], LT_ENTRY[i] (`<seq> <lane> <sha> <go>`)
# and LT_TOP[i] (LT_TOP[0] = master); the others are sent back or wait.
_spl_land_train_stack() {
  local e seq lane sha go top mig="" m why new
  LT_N=0 LT_SEQ=() LT_ENTRY=() LT_TOP=()
  LT_TOP[0]="$(git -C "$LT_WT" rev-parse "$LT_MASTER_REF")"
  git -C "$LT_WT" checkout -q --detach "${LT_TOP[0]}" 2>/dev/null
  for e in "$@"; do
    read -r seq lane sha go <<<"$e"
    top="${LT_TOP[$LT_N]}"
    why="$(_spl_land_queue_verify "$LT_WT" "$LT_REMOTE" "$lane" "$sha" "$go" strict)" ||
      { _spl_land_train_refused "$e" "$why"; continue; }
    m="$(_spl_land_train_migration "$sha")"
    if [[ -n "$m" && -n "$mig" ]]; then
      _spl_land_train_log "$seq waits for the next train: a second migration ($m after $mig, S8)"; continue
    fi
    new="$(_spl_land_train_rebase "$e" "$top")" || { _spl_land_train_sendback "$e" "$new"; continue; }
    [[ -n "$m" ]] && mig="$m"
    LT_N=$((LT_N + 1)) LT_SEQ[LT_N]="$seq" LT_ENTRY[LT_N]="$e" LT_TOP[LT_N]="$new"
    _spl_land_train_log "stacked $seq (${lane%@*} ${sha:0:12}) as $(git -C "$LT_WT" rev-parse --short "$new")"
  done
}

# _spl_land_train_refused <entry> <why> - a check (a)..(d) that failed: a
# reason that only says something cannot be read now leaves the entry queued;
# any other sends the lane back and releases it.
_spl_land_train_refused() {
  if [[ "$2" == *"cannot "* || "$2" == *"no live dispatch lease holder"* || "$2" == *"another machine"* ]]; then
    _spl_land_train_log "${1%% *} stays queued: $2"; return 0
  fi
  _spl_land_train_sendback "$1" "the land queue check refused it again: $2"
}

# _spl_land_train_migration <sha> - the first rdb migration its own range adds, if any.
_spl_land_train_migration() {
  git -C "$LT_WT" diff --name-only --diff-filter=A "$(_spl_land_train_mbase "$LT_WT" "$1")" "$1" -- \
    'csi-spl-rdb/src/sql/postgres/spool-hub/*.sql' 2>/dev/null | sed -n 1p
}

# _spl_land_train_base <entry> - the base of its GO'd range: the merge base
# with master, or the newest queued entry its sha sits on (that entry's own
# GO covers those commits). 1 with the reason when such an entry is not on
# the stack (sent back, refused, or behind it): its commits would ride under
# this lane's GO alone.
_spl_land_train_base() {
  local seq lane sha go s2 l2 sha2 base
  read -r seq lane sha go <<<"$1"
  base="$(_spl_land_train_mbase "$LT_WT" "$sha")" || { echo "${sha:0:12} shares no history with master"; return 1; }
  while read -r s2 l2 sha2 _; do
    [[ "$s2" != "$seq" && "$sha2" != "$sha" ]] || continue
    git -C "$LT_WT" merge-base --is-ancestor "$sha2" "$sha" 2>/dev/null || continue
    git -C "$LT_WT" merge-base --is-ancestor "$sha2" "$LT_MASTER_REF" 2>/dev/null && continue
    [[ " ${LT_SEQ[*]} " == *" $s2 "* ]] ||
      { echo "its range carries the commits of entry $s2 (${l2%@*} ${sha2:0:12}), which does not ride ahead of it in this train: land it after that entry, or rebase it off it"; return 1; }
    git -C "$LT_WT" merge-base --is-ancestor "$base" "$sha2" && base="$sha2"
  done < <(_spl_land_queue_rows "$LT_WT" | awk '$6 != "bad" { print $1, $2, $3 }')
  echo "$base"
}

# _spl_land_train_rebase <entry> <top> - rebases <base>..<sha> onto <top>
# (committer = the sha's author) and checks S1 on the result; prints the new
# top, or 1 with the reason (a conflict, two identities, an S1 miss).
_spl_land_train_rebase() {
  local seq lane sha go base name email new why
  read -r seq lane sha go <<<"$1"
  base="$(_spl_land_train_base "$1")" || { echo "$base"; return 1; }
  name="$(git -C "$LT_WT" log -1 --no-mailmap --format=%an "$sha")"; email="$(git -C "$LT_WT" log -1 --no-mailmap --format=%ae "$sha")"
  [[ -z "$(git -C "$LT_WT" log --no-mailmap --format=%ae "$base..$sha" | grep -vxF -- "$email")" ]] ||
    { echo "its range has more than one author address: one identity per range"; return 1; }
  if ! git -C "$LT_WT" -c user.name="$name" -c user.email="$email" rebase -q --onto "$2" "$base" "$sha" >"$LT_STATE/rebase.out" 2>&1; then
    why="$(_spl_land_train_conflict "$base" "$2")"
    git -C "$LT_WT" rebase --abort >/dev/null 2>&1
    git -C "$LT_WT" checkout -q --detach "$2" 2>/dev/null
    echo "$why"; return 1
  fi
  new="$(git -C "$LT_WT" rev-parse HEAD)"
  [[ "$new" != "$2" ]] || { echo "its range ${base:0:12}..${sha:0:12} is empty on the train's stack (landed already?)"; return 1; }
  why="$(ACC_RANGES="$2..$new" ACC_PRE="" _spl_accepted_close_patches "$LT_WT" "$sha" "$base" "$new")" || {
    git -C "$LT_WT" checkout -q --detach "$2" 2>/dev/null
    echo "S1: its rebased range is not its GO'd patch: $why"; return 1
  }
  echo "$new"
}

# _spl_land_train_conflict <base> <top> - during a stopped rebase: the
# reason a conflict gives (owner rule, t1 feb11733 msg c97fc3b0: "a conflict
# stops the lane", which fixes it within the scope of its own issue after
# reading the issue the conflict came from): the conflicted files, and each
# commit of <base>..<top> that touched them with the issue key its subject cites.
_spl_land_train_conflict() {
  local files from
  files="$(git -C "$LT_WT" diff --name-only --diff-filter=U 2>/dev/null | sed -n 1,10p)"
  # shellcheck disable=SC2086 # a list of paths, split on purpose
  from="$(git -C "$LT_WT" log --no-merges --format='%h %s' "$1..$2" -- ${files:-.} 2>/dev/null | sed -n 1,5p |
    awk '{ k = "no issue key"; if (match($0, /SPL-[0-9]+/)) k = substr($0, RSTART, RLENGTH); print $1 " (" k ")" }' | paste -sd, -)"
  echo "CONFLICT, your lane stops: its range ${1:0:12}.. conflicts with the train's stack at ${2:0:12} in $(paste -sd, <<<"${files:-an unnamed file}") with ${from:-a commit outside its base}; fix it within the scope of your own issue, after reading the issue of the commit it conflicts with, then rebase onto origin/master and ask for a delta GO"
}

# _spl_land_train_gate <sha> - the gate on that exact tree, once per tree
# (LT_GATED holds each verdict: a rebuilt stack with an equal tree was gated).
_spl_land_train_gate() {
  local tree log rc=0
  tree="$(git -C "$LT_WT" rev-parse "$1^{tree}")"
  [[ -n "${LT_GATED[$tree]:-}" ]] && return "${LT_GATED[$tree]}"
  log="$LT_STATE/gate-${tree:0:12}.log"
  git -C "$LT_WT" checkout -q --detach "$1" >/dev/null 2>&1 || { echo "cannot check out $1" >"$log"; LT_GATED[$tree]=1; return 1; }
  _spl_land_train_log "gate on $(git -C "$LT_WT" rev-parse --short "$1") (tree ${tree:0:12})"
  if [[ -n "${LAND_TRAIN_GATE_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    ( cd "$LT_WT" && $LAND_TRAIN_GATE_CMD "$LT_WT" "$1" ) </dev/null >"$log" 2>&1 || rc=$?
  else
    _spl_land_train_gate_default </dev/null >"$log" 2>&1 || rc=$?
  fi
  (( rc )) && rc=1
  LT_GATED[$tree]="$rc"
  _spl_land_train_log "gate on tree ${tree:0:12}: $( ((rc)) && echo FAIL || echo PASS) ($log)"
  return "$rc"
}

# _spl_land_train_gate_default - do_check_pre_push in the scratch worktree,
# tier auto, ref master, with the push worker's record paths: the hook's own
# run on the push then finds this exact tree passed.
_spl_land_train_gate_default() {
  local d="${SPL_PREPUSH_LOG_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/csi-spl}"
  [[ -x "$LT_WT/csi-spl-iac/run" ]] || { echo "no csi-spl-iac/run in the scratch worktree: no gate, no push"; return 1; }
  mkdir -p "$d" 2>/dev/null
  ( cd "$LT_WT/csi-spl-iac" && env -u GIT_DIR -u GIT_INDEX_FILE -u GIT_WORK_TREE -u SPL_PREPUSH_OVERRIDE -u AGENT_ID \
      PRE_PUSH_ONLY="" PRE_PUSH_MODE=fast PRE_PUSH_TIER=auto PRE_PUSH_REF=master \
      PRE_PUSH_LOG="$d/pre-push.log" PRE_PUSH_CACHE="$d/pre-push.parts.green" \
      PRE_PUSH_PASS="$d/pre-push.tree.pass" PRE_PUSH_SKIP_PASSED=1 ./run -a do_check_pre_push )
}

# _spl_land_train_fails <sha> - the first FAIL lines of that tree's gate log, one line.
_spl_land_train_fails() {
  local tree f
  tree="$(git -C "$LT_WT" rev-parse "$1^{tree}")"
  f="$(grep -m 3 -E 'FAIL|REFUSED' "$LT_STATE/gate-${tree:0:12}.log" 2>/dev/null | cut -c1-200 | paste -sd';' -)"
  echo "${f:-the gate failed, no FAIL line in its log}"
}

# _spl_land_train_bisect - the stack's top is red, master (LT_TOP[0]) is
# green: LT_CULPRIT = the index of the first red prefix, found by halves (at
# most log2 N more gates).
_spl_land_train_bisect() {
  local lo=0 hi=$LT_N mid
  while (( hi - lo > 1 )); do
    mid=$(( (lo + hi) / 2 ))
    if _spl_land_train_gate "${LT_TOP[$mid]}"; then lo=$mid; else hi=$mid; fi
  done
  LT_CULPRIT="$hi"
  _spl_land_train_log "bisect: the first red entry is ${LT_SEQ[$hi]} ($LT_N stacked)"
}

# _spl_land_train_push <remote> - the push, then each lane's range recorded and
# its entry released. 0 landed; 9 master moved; 1 any other refusal.
_spl_land_train_push() {
  local remote="$1" n=$LT_N top="${LT_TOP[$LT_N]}" i left=0
  _spl_land_train_push_master "$remote" || return $?
  for ((i = 1; i <= n; i++)); do
    _spl_land_train_record "${LT_ENTRY[$i]}" "${LT_TOP[$((i - 1))]}" "${LT_TOP[$i]}"
    _spl_land_queue_release "$LT_WT" "$remote" "${LT_SEQ[$i]}" "landed-${top:0:12}" "${LT_TOP[$((i - 1))]}..${LT_TOP[$i]}" | sed "s/^/$(date -u +%TZ) /" || left=1
  done
  # an entry whose release failed keeps the journal: the next pass finishes it
  (( left )) || rm -f "$LT_STATE/landing"
  echo "LANDED LAND-TRAIN: $top on $remote/master, $n lanes: ${LT_SEQ[*]}"
}

# _spl_land_train_push_master <remote> - one push of the gated top to master,
# journaled first, never forced. 0 on master; 9 master moved; 1 any other
# refusal (the entries stay queued).
_spl_land_train_push_master() {
  local remote="$1" n=$LT_N top out="$LT_STATE/push.out" i
  top="${LT_TOP[$n]}"
  [[ "${LT_GATED[$(git -C "$LT_WT" rev-parse "$top^{tree}")]:-1}" == 0 ]] ||
    { echo "GAVE-UP LAND-TRAIN: ${top:0:12} has no passed gate on its tree: not pushed"; return 1; }
  _spl_land_train_log "push $top -> $remote master ($n lanes)"
  { echo "top $top"; for ((i = 1; i <= n; i++)); do echo "${LT_ENTRY[$i]} ${LT_TOP[$((i - 1))]} ${LT_TOP[$i]}"; done; } >"$LT_STATE/landing" ||
    { echo "GAVE-UP LAND-TRAIN: cannot write $LT_STATE/landing: not pushed"; return 1; }
  if ! git -C "$LT_WT" push "$remote" "$top:refs/heads/master" >"$out" 2>&1; then
    # the journal stays: a push cut off after master moved fails here too, and
    # the replay tells the two apart
    cat "$out"
    _spl_push_master_moved "$out" && return 9
    echo "GAVE-UP LAND-TRAIN: the push of ${top:0:12} was refused; the entries stay queued"; return 1
  fi
  git -C "$LT_WT" fetch -q "$remote" "+refs/heads/master:$LT_MASTER_REF" 2>/dev/null
  git -C "$LT_WT" merge-base --is-ancestor "$top" "$LT_MASTER_REF" 2>/dev/null ||
    { echo "GAVE-UP LAND-TRAIN: the push exited 0 but ${top:0:12} is not on $remote/master after a fetch"; return 1; }
}

# _spl_land_train_replay <dir> <remote> <state> [<who>] - the journal a run killed
# between its push and its releases left (<state>/landing: `top <sha>`, then
# `<seq> <lane> <sha> <go> <base> <top>` per entry). Its top on master: the
# push landed, so each entry not yet released gets its range recorded and is
# released as landed-<top>, as the push step does; never sent back. Not on
# master: the entries stay queued. 1, the journal kept and no train built,
# when the journal, master or the queue cannot be read, a line of a landed
# journal is no whole entry, or a release fails: a train built then would find
# the landed patch empty and send its lane back.
_spl_land_train_replay() {
  local dir="$1" remote="$2" j="$3/landing" top seq lane sha go base new left=0
  [[ -s "$j" ]] || return 0
  [[ -r "$j" ]] || { echo "GAVE-UP LAND-TRAIN: cannot read the journal $j of a killed run"; return 1; }
  top="$(awk '$1 == "top" { print $2; exit }' "$j")"
  git -C "$dir" fetch -q "$remote" "+refs/heads/master:$LT_MASTER_REF" || { echo "GAVE-UP LAND-TRAIN: cannot fetch $remote master to read $j"; return 1; }
  if [[ "$top" =~ ^[0-9a-f]{40}$ ]] && git -C "$dir" merge-base --is-ancestor "$top" "$LT_MASTER_REF" 2>/dev/null; then
    _spl_land_train_log "${4:-a killed run} pushed ${top:0:12}, on $remote/master: its entries are landed"
    _spl_land_queue_fetch "$dir" "$remote" || { echo "GAVE-UP LAND-TRAIN: cannot fetch the land queue from $remote to finish $j"; return 1; }
    while read -r seq lane sha go base new; do
      [[ "$seq" != top ]] || continue
      [[ "$seq" =~ ^[0-9]{6}$ && "$base $new" =~ ^[0-9a-f]{40}\ [0-9a-f]{40}$ ]] ||
        { _spl_land_train_log "cannot read the line '$seq $lane' of $j"; left=1; continue; }
      git -C "$dir" rev-parse -q --verify "refs/land-queue/$seq-done^{commit}" >/dev/null && continue
      _spl_land_train_record "$seq $lane $sha $go" "$base" "$new"
      _spl_land_queue_release "$dir" "$remote" "$seq" "landed-${top:0:12}" "$base..$new" | sed "s/^/$(date -u +%TZ) /" || left=1
    done <"$j"
    (( left == 0 )) || { echo "GAVE-UP LAND-TRAIN: an entry of the landed ${top:0:12} is not released; $j stays for the next pass"; return 1; }
  else
    _spl_land_train_log "a killed run's push ${top:0:12} is not on $remote/master: its entries stay queued"
  fi
  rm -f "$j"
}

# _spl_land_train_record <entry> <base> <top> - `<iso> <base>..<top>` in the
# lane's pushes.log (spec 157 Rule 2 reads every range of a lane, as one the
# lane's own push worker wrote). Only for a lane of this box: the same id on
# another box is another agent, its spool is not here (SPL-8524): it reads
# its range from its entry's release (_spl_push_master_train_range).
_spl_land_train_record() {
  local seq lane sha go d
  read -r seq lane sha go <<<"$1"
  [[ "$lane" == "$(_spl_land_slot_owner "${lane%@*}@$(spl_box_name)")" ]] ||
    { _spl_land_train_log "${lane%@*} is a lane of another box: ${2:0:12}..${3:0:12} is in its entry's release, not recorded here"; return 0; }
  d="${SPOOL_ROOT:-/var/spool-hub}/${lane%@*}/lifetime"
  [[ -d "$d" ]] || { _spl_land_train_log "WARN no $d: ${2:0:12}..${3:0:12} of ${lane%@*} not recorded"; return 0; }
  grep -qF " $2..$3" "$d/push-master/pushes.log" 2>/dev/null && return 0
  mkdir -p "$d/push-master" && echo "$(date -u +%FT%TZ) $2..$3" >>"$d/push-master/pushes.log" ||
    _spl_land_train_log "WARN could not append $2..$3 to $d/push-master/pushes.log"
}

# _spl_land_train_sendback <entry> <why> - tells the lane (kind reject, on the
# task of its GO) and releases its entry: the lane rebases and asks for a delta GO.
_spl_land_train_sendback() {
  local seq lane sha go task body to rc=0
  read -r seq lane sha go <<<"$1"
  task="$(_spl_land_train_go_task "$go")"
  body="SENT BACK by the land train: entry $seq (${sha:0:12}) does not land: $2. Rebase onto origin/master, then ask for a delta GO; your entry is released."
  to="$(_spl_land_train_lane_to "$lane" "$go")"
  _spl_land_train_log "send back $seq to ${to:-${lane%@*}}: $2"
  [[ -n "$to" ]] && spl_lane_phase_set "${lane%@*}" build "$(_spl_land_train_lane_box "$lane" "$go")"
  if [[ -z "$to" ]]; then
    _spl_land_train_log "WARN ${lane%@*} is a lane of a box neither its GO nor lease.conf names: not sent back (the same id here is another agent)"
  elif [[ -n "${LAND_TRAIN_SEND_CMD:-}" ]]; then
    # shellcheck disable=SC2086 # a command line, split on purpose
    $LAND_TRAIN_SEND_CMD --from "$LT_HOLDER" --to "$to" --kind reject --task "$task" --body "$body" >/dev/null 2>&1 || rc=$?
  else
    bash "${BASH_SOURCE[0]%/*}/../features/spawn-agents/scripts/spool-send.sh" --from "$LT_HOLDER" --to "$to" \
      --kind reject --task "$task" --body "$body" >/dev/null 2>&1 || rc=$?
  fi
  (( rc )) && _spl_land_train_log "WARN the send-back to $to failed (rc $rc)"
  _spl_land_queue_release "$LT_WT" "$LT_REMOTE" "$seq" sent-back | sed "s/^/$(date -u +%TZ) /"
}

# _spl_land_train_lane_box <lane id@box-tag> <go> - the lane's box name for
# its phase row and its send-back: the @box of its GO's `to` (the GO in a
# dispatch seat's outbox, _spl_land_queue_go_file; a bare `to` is the
# holder's box), only when it hashes to the entry's tag. No GO here (a
# lander: <go> is its review msg; a forged entry): the box of the fleet
# (_spl_land_train_fleet_boxes) whose name hashes to the entry's tag
# (SPL-9450, review r1 W4). Else nothing, and the writer takes the lane's one
# open row.
_spl_land_train_lane_box() {
  local f to="" b
  f="$(_spl_land_queue_go_file "$LT_HOLDER" "$2")"
  [[ -n "$f" ]] && to="$(_spl_land_queue_field_of "$f" to)"
  if [[ -n "$to" ]]; then
    [[ "$to" == *@* ]] || to="$to@$(_spl_land_queue_holder_box)"
    [[ "${to##*@}" =~ ^[a-z0-9][a-z0-9-]{0,31}$ && "$(_spl_land_slot_owner "$to")" == "$1" ]] && echo "${to##*@}"
    return 0
  fi
  while read -r b; do
    [[ "$(_spl_land_slot_owner "${1%@*}@$b")" == "$1" ]] && { echo "$b"; return 0; }
  done < <(_spl_land_train_fleet_boxes)
  return 0
}

# _spl_land_train_fleet_boxes - this box and every box the dispatch
# lease.conf names (LEASE_MACHINE, LEASE_DESK_BOX, the LEASE_PRIORITY*
# rankings, LEASE_FALLBACK_BOXES, LEASE_INTERMITTENT), one per line.
_spl_land_train_fleet_boxes() {
  { spl_box_name
    tr ', ' '\n\n' <<<"${LEASE_MACHINE:-},${LEASE_DESK_BOX:-},${LEASE_PRIORITY:-},${LEASE_PRIORITY_ORCH:-},${LEASE_PRIORITY_DISPATCH:-},${LEASE_FALLBACK_BOXES:-},${LEASE_INTERMITTENT:-}"
  } | awk '/^[a-z0-9][a-z0-9-]*$/ && !seen[$0]++'
}

# _spl_land_train_lane_to <lane id@box-tag> <go> - where a lane is sent to:
# its bare id on this box, <id>@<box> on another box (the box of its GO,
# _spl_land_train_lane_box); nothing for a lane of another box its GO does
# not name: the same id here is another agent (SPL-8524).
_spl_land_train_lane_to() {
  local box here
  box="$(_spl_land_train_lane_box "$1" "$2")"; here="$(spl_box_name)"
  if [[ -n "$box" && "$box" != "$here" ]]; then echo "${1%@*}@$box"
  elif [[ "$1" == "$(_spl_land_slot_owner "${1%@*}@$here")" ]]; then echo "${1%@*}"
  fi
}

# _spl_land_train_go_task <go> - the task_id of the GO message in a dispatch
# seat's outbox; else a lander's own task (the review's task in the LANDER
# row of <go>, plus `-land`, as review-go's lander brief names it); else
# land-train.
_spl_land_train_go_task() {
  local f t=""
  f="$(_spl_land_queue_go_file "$LT_HOLDER" "$1")"
  [[ -n "$f" ]] && t="$(_spl_land_queue_field_of "$f" task_id)"
  [[ -n "$t" ]] || t="$(_spl_land_queue_lander_row "$1" | awk '{ print $4 "-land" }')"
  [[ "$t" =~ ^[A-Za-z0-9._:-]+$ && "$t" != -land ]] || t=land-train
  echo "$t"
}
