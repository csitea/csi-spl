#!/bin/bash
# The reads of do_spl_issue_move (spl-issue-move.func.sh, SPL-10083 part 2):
# the FROM issue, its discussion's posts, the hub's agent count of them, and
# TO_EPIC. Each refusal is one FATAL line. The JSON side:
# csi-spl-orc/src/bash/scripts/issue-move.py.

# sim_py ARGS: the JSON helper.
sim_py() { SPL_RSP_AGENT="$SPL_RSP_AGENT" python3 "$SIM_PY" "$@"; }

# sim_read KEY: the issue and its posts; rc 1 + one FATAL line.
sim_read() { sim_get "$1" && sim_posts "$1"; }

# sim_get KEY: $SIM_TMP/KEY.json, every field of the old issue as it is now.
sim_get() {
  local k="$1" out
  out="$(sim_hub FROM get --ref "$k" 2>&1)" ||
    { do_log "FATAL refused: $k could not be read in $SIM_FROM_TENANT (no such issue, or the hub did not answer): $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  sim_py issue "$SIM_TMP/$k.json" "$k" <<<"$out" ||
    { do_log "FATAL refused: $k: the answer of $SIM_FROM_TENANT is not the issue $k"; return 1; }
}

# sim_posts KEY: KEY.comments, every post of its discussion, oldest first,
# proven complete.
sim_posts() {
  local k="$1" task
  task="$(sim_py field "$SIM_TMP/$k.json" task_id)"
  [[ -n "$task" ]] || { do_log "FATAL refused: $k: the answer of $SIM_FROM_TENANT names no discussion (empty task_id), so its comments cannot be read"; return 1; }
  sim_tail FROM "$task" >"$SIM_TMP/$k.tail" 2>/dev/null && sim_py comments "$SIM_TMP/$k.tail" "$SIM_TMP/$k.comments" ||
    { do_log "FATAL refused: the discussion $task of $k could not be read in $SIM_FROM_TENANT"; return 1; }
  sim_complete "$k" "$task"
}

# sim_agent_count SIDE TASK -> the hub's count of TASK's agent posts, from
# every box (hub-tail --agent-count, SPL-4444); rc 1: not read. Never 0 for
# an answer it cannot parse.
sim_agent_count() {
  local out
  out="$(sim_tail "$1" "$2" --agent-count 2>/dev/null)" || return 1
  sim_py agent-count <<<"$out"
}

# sim_complete KEY TASK: the agent posts read equal the hub's count, and a 0
# with 0 posts read (the closed count door reads 0 too) is refused unless
# ISSUE_MOVE_EMPTY_OK names KEY. The hub does not count human, guest and
# responder posts: the FATAL line names those read, unproven.
sim_complete() {
  local k="$1" hub have total humans
  have="$(sim_py agents "$SIM_TMP/$k.comments")" total="$(sim_py count "$SIM_TMP/$k.comments")"
  humans="$(sim_py humans "$SIM_TMP/$k.comments")"
  hub="$(sim_agent_count FROM "$2")" ||
    { do_log "FATAL refused: $k: the hub's count of its discussion $2 could not be read in $SIM_FROM_TENANT, never taken as 0 ($humans)"; return 1; }
  if (( hub != have )); then
    do_log "FATAL refused: $k: the hub holds $hub agent post(s) of its discussion $2, the $SIM_FROM_TENANT desk of box $SIM_FROM_BOX reads $have ($humans)"
    return 1
  fi
  if (( hub == 0 && total == 0 )) && [[ ",${ISSUE_MOVE_EMPTY_OK:-}," != *",$k,"* ]]; then
    do_log "FATAL refused: $k: its discussion $2 reads 0 posts and the hub counts 0, which a closed count door answers too; ISSUE_MOVE_EMPTY_OK=$k if it is really empty"
    return 1
  fi
}

# sim_to_epic_check: TO_EPIC, read in TO_TENANT, is an open epic or feature.
sim_to_epic_check() {
  [[ -n "${TO_EPIC:-}" ]] || return 0
  local out why
  out="$(sim_hub TO get --ref "$TO_EPIC" 2>&1)" ||
    { do_log "FATAL refused: TO_EPIC $TO_EPIC could not be read in $SIM_TO_TENANT (no such issue, or the hub did not answer): $(tail -1 <<<"$out" | cut -c1-200)"; return 1; }
  why="$(sim_py target-epic "$TO_EPIC" <<<"$out")" ||
    { do_log "FATAL refused: TO_EPIC $TO_EPIC in $SIM_TO_TENANT is $why; it must be an open epic or feature"; return 1; }
}
