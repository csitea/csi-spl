#!/bin/bash
#------------------------------------------------------------------------------
# The host side of the land train on LangGraph (SPL-9156, spec 157 section
# 4.17), sourced by spl-land-train.func.sh; on when cnf env.land_train.langgraph
# (LAND_TRAIN_LANGGRAPH) names the environment whose hub Postgres keeps the
# checkpoints. The graph (delivery_graph.land_train, in the delivery-graph
# container) decides the next step and saves a checkpoint after each one; the
# steps run here (spl-land-train-steps.func.sh), and spl-land-train-dsn.func.sh
# is the way to the database. It asks on its stdout
# (`STEP <name> <args>`), the answer goes to its stdin (lines, then END).
#
# <state>/graph-run holds `<run id> <starts>`: written before a run starts,
# removed when it is over. A pass that finds it resumes that run. A step may be
# asked twice (the run was killed in it), so each is safe to run again.
# Every function here runs under the train's lock (<state>/lock) and land slot.
#------------------------------------------------------------------------------

# a run killed this often is dropped, and the next one reads the queue afresh
LT_GRAPH_STARTS="${LAND_TRAIN_GRAPH_STARTS:-4}"

# _spl_land_train_graph <dir> <remote> <state> <leave> - one pass: resumes the
# run a killed pass left, else starts one when a train leaves (<leave> 1).
_spl_land_train_graph() {
  local dir="$1" remote="$2" state="$3" f="$3/graph-run" run="" n="" rc=0
  [[ -s "$f" ]] && read -r run n <"$f"
  [[ "$n" =~ ^[0-9]+$ && "$run" =~ ^land-train-[a-z0-9-]+$ ]] || run="" n=0
  if [[ -n "$run" ]] && (( n >= LT_GRAPH_STARTS )); then
    _spl_land_train_log "WARN run $run was started $n times and did not end: dropped, the queue is read afresh"; run=""
  fi
  LT_RESUMED=1
  if [[ -z "$run" ]]; then
    rm -f "$f"; LT_RESUMED=0 n=0
    _spl_land_train_replay "$dir" "$remote" "$state" || return 1
    [[ "$4" == 1 ]] || return 0
    run="land-train-$(_spl_land_slot_boxtag "$(spl_box_name)")-$(date -u +%Y%m%dt%H%M%Sz)-$BASHPID"
  fi
  _spl_land_train_log "$( ((LT_RESUMED)) && echo resumes || echo starts) the run $run (checkpoints: $LT_GRAPH)"
  echo "$run $((n + 1))" >"$f" || { echo "GAVE-UP LAND-TRAIN: cannot write $f"; return 1; }
  LT_DIR="$dir" LT_STATE="$state" LT_WT=""
  # shellcheck disable=SC2034 # the gate verdicts, read by spl-land-train.func.sh
  declare -gA LT_GATED=()
  _spl_land_train_graph_scratch && _spl_land_train_graph_talk "$run" || rc=$?
  _spl_land_train_graph_scratch_drop
  case "$rc" in
    0) rm -f "$f" ;;
    3) echo "$run $n" >"$f"; echo "SKIP LAND-TRAIN: another process holds the run $run"; return 0 ;;
    *) echo "GAVE-UP LAND-TRAIN: the run $run stopped before its end; the next pass resumes it"; return 1 ;;
  esac
  case "$LT_OUTCOME" in
    landed) ;;
    empty) echo "land train: nothing left to land" ;;
    moved) echo "GAVE-UP LAND-TRAIN: $remote/master moved in each of $LT_RETRIES tries; the entries stay queued"; return 1 ;;
    *) return 1 ;; # refused: the push step said why
  esac
}

# _spl_land_train_graph_scratch - LT_WT, a scratch worktree on master; its path
# is kept in <state>/graph-wt, so the next pass removes what a killed one left.
_spl_land_train_graph_scratch() {
  _spl_land_train_graph_scratch_drop
  LT_WT="$(mktemp -d "${TMPDIR:-/tmp}/land-train.XXXXXX")" || { echo "GAVE-UP LAND-TRAIN: no scratch dir"; return 1; }
  echo "$LT_WT" >"$LT_STATE/graph-wt"
  rmdir "$LT_WT" && git -C "$LT_DIR" worktree add -q --detach "$LT_WT" "$LT_MASTER_REF" >/dev/null 2>&1 ||
    { echo "GAVE-UP LAND-TRAIN: cannot add the scratch worktree $LT_WT"; return 1; }
}
_spl_land_train_graph_scratch_drop() {
  local wt=""
  [[ -s "$LT_STATE/graph-wt" ]] && read -r wt <"$LT_STATE/graph-wt"
  [[ "$wt" == */land-train.?????? ]] && spl_wt_drop "$LT_DIR" "$wt"
  rm -f "$LT_STATE/graph-wt"
}

# _spl_land_train_graph_talk <run id> - starts the graph and does its steps;
# LT_OUTCOME. 0 the run is over, 3 another process holds it, 1 it stopped (a
# step that cannot be done now is not answered: the graph keeps no checkpoint
# of it). The graph ends when its stdin closes, so it never outlives this shell.
_spl_land_train_graph_talk() {
  local dsn="" rc=1 in out pid
  local -a cmd w fds
  LT_OUTCOME=""
  if [[ -n "${LAND_TRAIN_GRAPH_CMD:-}" ]]; then
    read -ra cmd <<<"$LAND_TRAIN_GRAPH_CMD"; dsn="${LAND_TRAIN_GRAPH_DSN:-}"
  else
    dsn="$(_spl_land_train_graph_dsn)" || { echo "GAVE-UP LAND-TRAIN: no way to the checkpoints in $LT_GRAPH"; return 1; }
    cmd=(docker exec -i -w "$PROJ_PATH/lib/python/delivery-graph" "$LT_GRAPH_CON" .venv/bin/python -m delivery_graph.land_train)
  fi
  coproc LT_COPROC { exec "${cmd[@]}" "$1" "$LT_RETRIES"; }
  # bash drops LT_COPROC and its fds when the graph exits, at once when it cannot start: read a copy
  pid="${LT_COPROC_PID:-}" fds=("${LT_COPROC[@]:-}"); in="${fds[1]:-}"
  { [[ -n "$in" ]] && exec {out}<&"${fds[0]}"; } 2>/dev/null || { echo "GAVE-UP LAND-TRAIN: the graph did not start"; return 1; }
  _spl_land_train_graph_say "$in" "$dsn"
  while read -r -a w <&"$out"; do
    case "${w[0]:-}" in
      STEP) LT_SAY=(); _spl_land_train_step "${w[@]:1}" && _spl_land_train_graph_say "$in" "${LT_SAY[@]}" END || break ;;
      LOCKED) rc=3; break ;;
      DONE) LT_OUTCOME="${w[1]:-}" rc=0; break ;;
      *) echo "GAVE-UP LAND-TRAIN: the graph said '${w[*]}'"; break ;;
    esac
  done
  exec {out}<&-
  { exec {in}>&-; } 2>/dev/null || true
  [[ -z "$pid" ]] || wait "$pid" 2>/dev/null || true
  [[ -n "${LAND_TRAIN_GRAPH_CMD:-}" ]] || docker rm -f "$(_spl_land_train_graph_proxy)" >/dev/null 2>&1 || true
  return "$rc"
}

# _spl_land_train_graph_say <fd> <line>... - a graph that is gone is a failed
# write, never a SIGPIPE that ends the train (nor one its children ignore).
_spl_land_train_graph_say() {
  local fd="$1" rc=0; shift
  trap '' PIPE
  { printf '%s\n' "$@" >&"$fd"; } 2>/dev/null || rc=1
  trap - PIPE
  return "$rc"
}
