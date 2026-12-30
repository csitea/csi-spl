#!/bin/bash
# shellcheck disable=SC2034 # the SIM_<side>_* globals are read through ${!name} (sim_hub, sim_tail)
#------------------------------------------------------------------------------
# @description Move issues from one workspace to another, with their history
# @description (SPL-10083; owner HUM-10, csitea msg b69140b3: "you MUST use
# @description the CSI code - move them all here"). For each key of ISSUE_KEY,
# @description epics first: read it in FROM_TENANT (get, and its comments with
# @description `spool hub-tail` of its own discussion), create it in TO_TENANT
# @description with its title, description (headed by where it came from, its
# @description creator, time, assignee and reviewer), priority, labels, kind,
# @description deadline, the five attributes and its epic (the new key of an
# @description epic moved before it, never the old one), then copy EVERY comment
# @description in order, each headed by its author and time, then set its
# @description status. The old issue gets the comment "Moved to workspace <to>
# @description as <new key>" first, then: an open one diss, and it is archived
# @description (never deleted). An old epic is closed last, and only when no
# @description open child is left under it in FROM_TENANT; else it stays open
# @description with the comment and one WARN names its children.
# @description One line per key: `<old key> -> <new key>`.
# @description Run twice = no second copy: a journal (ISSUE_MOVE_JOURNAL, one
# @description TSV row per step, a `creating` row before each create) resumes a
# @description move where it stopped, a create whose answer was lost is found in
# @description TO_TENANT by its description's first line, and an old issue whose
# @description comments say "Moved to workspace <to> as <key>" is moved already.
# @description Two runs at once: a DRY_RUN=0 run holds <journal>.lock for its
# @description whole run; a second one is refused in one line, nothing read.
# @description The Definition of Done (the six dod_* fields) goes with the create,
# @description before the status. A key whose comments the FROM desk's box does
# @description not all hold (hub-tail reads a box's posts only; --agent-count
# @description counts every box's) is refused before any write of it. The issue
# @description text in a temp dir is removed on every exit, a TERM included. A child whose epic is not moved yet is refused
# @description (move the epic first). TO_EPIC is read in TO_TENANT first: no such
# @description issue, not an epic or feature, or closed: refused, nothing
# @description written. TO_TENANT needs a row in the box map
# @description (workspace-repo.inc.sh): its desk files. The hub down: refused
# @description before any write, or, mid-move, one FATAL line that says what
# @description was done; the next run resumes. The issues it links: TO_DISCUSSION,
# @description else the first topic the old issue names that TO_TENANT reads,
# @description else TO_TENANT's backlog topic. The rule:
# @description csi-spl-doc/doc/md/lane-issue-and-docs.md section 5.7. The JSON
# @description side: csi-spl-orc/src/bash/scripts/issue-move.py; the write
# @description steps: spl-issue-move-steps.func.sh.
# @description DRY_RUN=1 (the default) reads only and prints one plan line per
# @description key: key, status, comment count, epic, title.
# @param ISSUE_KEY (required) - one key or a comma list, e.g. SPL-2398,SPL-9903
# @param TO_TENANT (required) - the target workspace, e.g. csitea; needs a box-map row
# @param FROM_TENANT (optional) - default the lease's LEASE_TENANT
# @param FROM_DESK_AGENT (optional) - the FROM desk that reads and closes; default its map row's, else the lease's LEASE_MASTER
# @param TO_EPIC (optional) - an epic key of the target workspace: every moved non-epic hangs under it, replacing its old epic link (that epic then need not move)
# @param TO_DISCUSSION (optional) - the topic uuid the new issues link
# @param ISSUE_MOVE_JOURNAL (optional) - default <spool root>/dispatch/issue-moves.tsv
# @param DESK_BOX (optional) - the FROM desk's box, default this box's desk box
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ISSUE_KEY=SPL-2398,SPL-9903 TO_TENANT=csitea DRY_RUN=1 ./run -a do_spl_issue_move
# @example ISSUE_KEY=SPL-9903,SPL-9924 TO_TENANT=csitea TO_EPIC=CSI-12 DRY_RUN=1 ./run -a do_spl_issue_move
# @example ISSUE_KEY=SPL-9903 TO_TENANT=csitea DRY_RUN=0 ./run -a do_spl_issue_move
#------------------------------------------------------------------------------
do_spl_issue_move() {
  declare -F wr_row >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh" || return 1
  declare -F spl_lane_issue_topic_probe >/dev/null || . "$PROJ_PATH/src/bash/run/spl-lane-issue-topic-ws.func.sh" || return 1
  declare -F sim_create >/dev/null || . "$PROJ_PATH/src/bash/run/spl-issue-move-steps.func.sh" || return 1
  local dry=1 k keys=() epics=() rest=() failed=0
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  SIM_DRY="$dry" SIM_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SIM_PY="$PROJ_PATH/src/bash/scripts/issue-move.py"
  SIM_JOURNAL="${ISSUE_MOVE_JOURNAL:-$SIM_ROOT/dispatch/issue-moves.tsv}"
  sim_sides && sim_to_epic_ok || return 1
  SIM_TMP="$(mktemp -d)" || return 1
  sim_traps_set
  sim_lock && sim_to_epic_check || { sim_end; return 1; }
  IFS=, read -r -a keys <<<"${ISSUE_KEY//[[:space:]]/}"
  for k in "${keys[@]}"; do
    if [[ ! "$k" =~ ^[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]*$ ]]; then
      do_log "FATAL ISSUE_KEY must be issue keys like SPL-12, comma separated, got: '$k'"; failed=1; break
    fi
    sim_read "$k" || { failed=1; break; }
    if [[ "$(sim_field "$k" kind)" == epic ]]; then epics+=("$k"); else rest+=("$k"); fi
  done
  SIM_SET=" ${keys[*]} "
  if (( ! failed )); then for k in "${epics[@]}" "${rest[@]}"; do sim_move_one "$k" || { failed=1; break; }; done; fi
  if (( ! failed )); then for k in "${epics[@]}"; do sim_finish_epic "$k" || { failed=1; break; }; done; fi
  sim_end
  return "$failed"
}

# sim_sides: SIM_FROM_* and SIM_TO_* (ENV, TENANT, AGENT, BOX) from the box
# map rows, the lease and the params. TO needs a map row; FROM may be the
# lease's own workspace.
sim_sides() {
  local conf="$SIM_ROOT/dispatch/lease.conf" row rc=0
  _sim_lease() { sed -n "s/^$1=\([A-Za-z0-9_.-]*\)\$/\1/p" "$conf" 2>/dev/null | tail -1; }
  SIM_TO_TENANT="${TO_TENANT:-}"
  [[ "$SIM_TO_TENANT" =~ ^${WR_TENANT_RE}$ ]] || { do_log "FATAL TO_TENANT must be a workspace id like csitea, got: '$SIM_TO_TENANT'"; return 1; }
  row="$(wr_row "$SIM_TO_TENANT")" || rc=$?
  if (( rc != 0 )); then
    (( rc == 1 )) && do_log "FATAL refused, nothing moved: workspace $SIM_TO_TENANT has no row in the box map $(wr_map) (its desk files the moved issues; csi-spl-doc/doc/md/lane-issue-and-docs.md section 5)"
    return 1
  fi
  SIM_TO_ENV="$(wr_field "$row" 1)" SIM_TO_AGENT="$(wr_field "$row" 6)" SIM_TO_BOX="$(wr_field "$row" 7)"
  SIM_FROM_TENANT="${FROM_TENANT:-$(_sim_lease LEASE_TENANT)}"
  [[ "$SIM_FROM_TENANT" =~ ^${WR_TENANT_RE}$ ]] || { do_log "FATAL FROM_TENANT unknown: set it (no LEASE_TENANT in $conf)"; return 1; }
  [[ "$SIM_FROM_TENANT" != "$SIM_TO_TENANT" ]] || { do_log "FATAL FROM_TENANT and TO_TENANT are both $SIM_TO_TENANT"; return 1; }
  if row="$(wr_row "$SIM_FROM_TENANT" 2>/dev/null)"; then
    SIM_FROM_ENV="$(wr_field "$row" 1)" SIM_FROM_AGENT="${FROM_DESK_AGENT:-$(wr_field "$row" 6)}" SIM_FROM_BOX="$(wr_field "$row" 7)"
  else
    SIM_FROM_ENV="${ENV:-$(_sim_lease LEASE_ENV)}" SIM_FROM_AGENT="${FROM_DESK_AGENT:-$(_sim_lease LEASE_MASTER)}"
    SIM_FROM_BOX="${DESK_BOX:-$(spl_desk_box_default)}"
  fi
  [[ -n "$SIM_FROM_ENV" && "$SIM_FROM_AGENT" =~ ^[A-Za-z]{1,3}-[0-9]{2,5}$ ]] ||
    { do_log "FATAL the desk of $SIM_FROM_TENANT is unknown: set FROM_DESK_AGENT (and ENV)"; return 1; }
}

# sim_hub SIDE OP ARGS: one `spool issue` call as SIDE's desk (FROM or TO);
# stdout is its one JSON line (spl_desk_issue_run).
sim_hub() {
  local s="$1"; shift
  local e="SIM_${s}_ENV" t="SIM_${s}_TENANT" a="SIM_${s}_AGENT" b="SIM_${s}_BOX"
  ( ENV="${!e}" TENANT_ID="${!t}" DESK_AGENT="${!a}" DESK_BOX="${!b}" SPL_DESK_ISSUE_READY='' RUN_STDOUT_IS_DATA=1
    export ENV TENANT_ID DESK_AGENT DESK_BOX
    spl_desk_issue_run "$@" )
}

# sim_tail SIDE TASK [FLAG]: the posts of TASK as SIDE's desk, NDJSON
# (hub-tail --json), or FLAG's answer.
sim_tail() {
  local e="SIM_${1}_ENV" t="SIM_${1}_TENANT" b="SIM_${1}_BOX"
  ( ENV="${!e}"; export ENV; do_spl_desk_cnf >/dev/null 2>&1 && spl_host_spool >/dev/null 2>&1 || exit 2
    local d; d="$(spl_desk_dir "${!t}" "${!b}" "${!e}")" || exit 2
    spl_desk_spool "$d" "${!b}" "${!t}" "$SPL_HUB_URL" -- hub-tail --task "$2" "${3:---json}" )
}

# sim_agent_count SIDE TASK -> how many posts of TASK an agent sent, from
# any box (hub-tail --agent-count, SPL-4444).
sim_agent_count() {
  local out
  out="$(sim_tail "$1" "$2" --agent-count 2>/dev/null)" || return 1
  out="$(sed -n 's/.*"agents": *\([0-9][0-9]*\).*/\1/p' <<<"$out" | tail -1)"
  [[ -n "$out" ]] && printf '%s\n' "$out"
}

# sim_py ARGS: the JSON helper (issue-move.py).
sim_py() { python3 "$SIM_PY" "$@"; }

# sim_field KEY NAME -> one field of the read issue ("" when absent).
sim_field() { sim_py field "$SIM_TMP/$1.json" "$2"; }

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

# sim_move_one KEY: create, comments, status, old close (an epic: the last
# two in sim_finish_epic). Prints `<old> -> <new>`; rc 1 stops the run.
sim_move_one() {
  local k="$1" j="" new="" step="" n=0 ep rc=0
  if j="$(sim_journal_get "$k")"; then IFS=$'\t' read -r new step n <<<"$j"; fi
  [[ "$new" != - ]] || new=""
  if [[ -z "$new" ]] && new="$(sim_marker "$k")"; then step=closed; fi
  if [[ "$step" == closed ]]; then printf '%s -> %s (moved already)\n' "$k" "$new"; return 0; fi
  ep="$(sim_epic_of "$k")" || rc=$?
  (( rc == 0 || ! SIM_DRY )) || { sim_plan "$k" "$(sim_field "$k" epic) NOT MOVED: refused on DRY_RUN=0" "" "" 0; return 0; }
  if (( rc != 0 )); then
    do_log "FATAL refused: $k is under epic $(sim_field "$k" epic), which is not moved to $SIM_TO_TENANT yet: move the epic first (it may be in the same ISSUE_KEY list)"
    return 1
  fi
  if (( SIM_DRY )); then sim_plan "$k" "$ep" "$new" "$step" "$n"; return 0; fi
  if [[ -z "$new" ]]; then new="$(sim_create_once "$k" "$ep" "$step")" || return 1; step=created n=0; fi
  if [[ "$step" == created ]]; then sim_copy_comments "$k" "$new" "$n" || return 1; step=comments; fi
  [[ "$(sim_field "$k" kind)" == epic ]] && { printf '%s -> %s (epic: status and close after its children)\n' "$k" "$new"; return 0; }
  if [[ "$step" == comments ]]; then sim_status "$k" "$new" || return 1; fi
  sim_close_old "$k" "$new" || return 1
  printf '%s -> %s\n' "$k" "$new"
}

