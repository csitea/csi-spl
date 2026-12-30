#!/bin/bash
# The reads (the FROM issue, its comments and their count) and the journal of do_spl_issue_move (spl-issue-move.func.sh, SPL-10083), split
# out whole (lint-new-sh-cap: 100 logic lines a new script). The JSON side:
# csi-spl-orc/src/bash/scripts/issue-move.py.

# sim_journal_get KEY -> "<new key>\t<step>\t<comments copied>" of KEY's last
# journal row for this FROM -> TO; rc 1: none.
sim_journal_get() {
  [[ -r "$SIM_JOURNAL" ]] || return 1
  awk -F'\t' -v f="$SIM_FROM_TENANT" -v k="$1" -v t="$SIM_TO_TENANT" '$1 == f && $2 == k && $3 == t { r = $4 "\t" $5 "\t" $6 } END { if (r == "") exit 1; print r }' "$SIM_JOURNAL"
}

# sim_journal_put KEY NEW STEP N: one row (from, key, to, new, step, n, utc).
sim_journal_put() {
  mkdir -p "${SIM_JOURNAL%/*}" 2>/dev/null
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$SIM_FROM_TENANT" "$1" "$SIM_TO_TENANT" "$2" "$3" "$4" "$(date -u +%FT%TZ)" >>"$SIM_JOURNAL" ||
    { do_log "FATAL cannot write the move journal $SIM_JOURNAL: stopped after $1 -> $2 step $3" >&2; return 1; }
}

# sim_marker KEY -> the new key a "Moved to workspace <to> as <key>" comment
# of KEY names; rc 1: none.
sim_marker() { sim_py marker "$SIM_TMP/$1.comments" "$SIM_TO_TENANT"; }

# sim_get KEY: the FROM issue to $SIM_TMP/KEY.json and its comments (posts of
# its own discussion, oldest first) to $SIM_TMP/KEY.comments.
sim_get() {
  local out task
  out="$(sim_hub FROM get --ref "$1" 2>/dev/null)" || return 1
  sim_py issue "$SIM_TMP/$1.json" <<<"$out" || return 1
  task="$(sim_field "$1" task_id)"
  [[ -n "$task" ]] || { printf '[]' >"$SIM_TMP/$1.comments"; return 0; }
  sim_tail FROM "$task" >"$SIM_TMP/$1.tail" 2>/dev/null || return 1
  sim_py comments "$SIM_TMP/$1.tail" "$SIM_TMP/$1.comments" || return 1
  sim_complete "$1" "$task"
}

# sim_read KEY: sim_get, once more when the read failed; rc 1 + one FATAL
# line, rc 2: refused, sim_complete said why.
sim_read() {
  local rc=0
  sim_get "$1" || rc=$?
  if (( rc == 1 )); then rc=0; sim_get "$1" || rc=$?; fi
  (( rc != 1 )) || do_log "FATAL refused, nothing moved from here on: $1 could not be read in $SIM_FROM_TENANT (the hub did not answer, or no such issue)"
  return "$rc"
}

# sim_complete KEY TASK: the read holds every agent post the hub holds of
# TASK. hub-tail answers only what the FROM desk's box sent, got or carries;
# the agent count is of every box. Fewer: rc 2, one FATAL line, nothing of
# KEY written. (A human's post is not counted: not checked.)
sim_complete() {
  local hub have
  hub="$(sim_agent_count FROM "$2")" || { do_log "FATAL refused, nothing of $1 written: the count of its comments could not be read in $SIM_FROM_TENANT"; return 2; }
  have="$(sim_py agents "$SIM_TMP/$1.comments")"
  (( have >= hub )) && return 0
  do_log "FATAL refused, nothing of $1 written: the hub holds $hub agent comment(s) of its discussion $2, the $SIM_FROM_TENANT desk of box $SIM_FROM_BOX reads $have (a box reads only the posts it sent, got or carries): run it with DESK_BOX of a box that holds them all"
  return 2
}
