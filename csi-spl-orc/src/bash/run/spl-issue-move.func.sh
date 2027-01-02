#!/bin/bash
# shellcheck disable=SC2034 # the SIM_<side>_* globals are read through ${!name} (sim_hub, sim_tail)
#------------------------------------------------------------------------------
# @description Plan the move of issues from one workspace to another, or with
# @description DRY_RUN=0 move them: copy, note on the old issue, close (SPL-10083). For each key of ISSUE_KEY it reads the issue in
# @description FROM_TENANT with every field (the six dod_* fields included)
# @description and every post of its discussion, oldest first, with its
# @description author, and prints what a move would copy: one plan line per
# @description key, then one line per comment. A read it cannot prove
# @description complete is refused in one FATAL line per key: the hub's agent
# @description count of the discussion is unreadable, differs from the agent
# @description posts read, or reads 0 with 0 posts read (a closed count door
# @description reads 0 too; ISSUE_MOVE_EMPTY_OK names keys whose discussion is
# @description really empty). Human, guest and responder posts are not in the
# @description hub's count: every line names how many were read, unproven.
# @description TO_EPIC is read in TO_TENANT: it must exist, be open, and be an
# @description epic or a feature. The issue text sits in a temp dir removed on
# @description every exit, a TERM included. A dry run writes nothing to any hub.
# @description DRY_RUN=0 copies each key its read proved, under one lock, with one
# @description row per step in <spool root>/dispatch/issue-moves.tsv, so a stopped
# @description run resumes and never makes a second copy. Epics and features are copied
# @description first and closed last; an issue under an epic that is not moved needs
# @description TO_EPIC. Every old issue gets one note "Moved to workspace <to> as <KEY>",
# @description then an open one goes to diss; an epic with open issues left stays open.
# @description The rule: csi-spl-doc/doc/md/lane-issue-and-docs.md section 5.7.
# @param ISSUE_KEY (required) - one key or a comma list, e.g. SPL-12,SPL-13
# @param TO_TENANT (required) - the target workspace; needs a box-map row (workspace-repo.inc.sh)
# @param FROM_TENANT (optional) - default the lease's LEASE_TENANT
# @param TO_EPIC (optional) - an epic or feature key of TO_TENANT the moved issues would hang under
# @param ISSUE_MOVE_EMPTY_OK (optional) - comma list of keys whose discussion may read 0 posts
# @param SPOOL_ROOT (optional) - default /var/spool-hub
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ISSUE_KEY=SPL-12,SPL-13 TO_TENANT=csitea TO_EPIC=CSI-4 ./run -a do_spl_issue_move
#------------------------------------------------------------------------------
do_spl_issue_move() {
  local SIM_DRY=1
  spl_dry_run || { [[ $? -eq 1 ]] && SIM_DRY=0; } || return 1
  declare -F wr_row >/dev/null || . "$PROJ_PATH/src/bash/features/spawn-agents/lib/workspace-repo.inc.sh" || return 1
  declare -F sim_read >/dev/null || . "$PROJ_PATH/src/bash/run/spl-issue-move-read.func.sh" || return 1
  declare -F sim_copy >/dev/null || . "$PROJ_PATH/src/bash/run/spl-issue-move-copy.func.sh" || return 1
  declare -F sim_move >/dev/null || . "$PROJ_PATH/src/bash/run/spl-issue-move-close.func.sh" || return 1
  ( sim_main )
}

# sim_main: runs in a subshell, so its traps never touch the caller's.
sim_main() {
  local k keys=() good=()
  SIM_BAD=()
  SIM_ROOT="${SPOOL_ROOT:-/var/spool-hub}" SIM_PY="$PROJ_PATH/src/bash/scripts/issue-move.py"
  sim_sides || return 1
  (( SIM_DRY )) || sim_lock || return 1
  SIM_TMP="$(mktemp -d)" || return 1
  trap 'rm -rf "$SIM_TMP"' EXIT
  trap 'exit 143' TERM; trap 'exit 130' INT; trap 'exit 129' HUP
  sim_to_epic_check || return 1
  IFS=, read -r -a keys <<<"${ISSUE_KEY//[[:space:]]/}"
  (( ${#keys[@]} )) || { do_log "FATAL ISSUE_KEY is empty"; return 1; }
  for k in "${keys[@]^^}"; do
    if [[ ! "$k" =~ ^[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]*$ ]]; then
      do_log "FATAL refused: '$k' is not an issue key like SPL-12"; SIM_BAD+=("$k"); continue
    fi
    if (( SIM_DRY )); then
      sim_read "$k" && sim_py plan "$SIM_TMP/$k.json" "$SIM_TMP/$k.comments" "$SIM_TO_TENANT" "${TO_EPIC:-}" || SIM_BAD+=("$k")
    else good+=("$k"); fi
  done
  (( SIM_DRY )) || sim_move "${good[@]}"
  do_log "INFO not checked: posts tagged with a key in other discussions; no box can read them, and they stay in $SIM_FROM_TENANT"
  (( ${#SIM_BAD[@]} == 0 ))
}

# sim_sides: SIM_<FROM|TO>_{TENANT,ENV,AGENT,BOX}. TO needs a box-map row;
# FROM uses its row when it has one, else the lease's desk.
sim_sides() {
  local conf="$SIM_ROOT/dispatch/lease.conf" row
  SIM_TO_TENANT="${TO_TENANT:-}"
  [[ "$SIM_TO_TENANT" =~ ^${WR_TENANT_RE}$ ]] && row="$(wr_row "$SIM_TO_TENANT")" ||
    { do_log "FATAL refused: TO_TENANT '$SIM_TO_TENANT' has no row in the box map $(wr_map)"; return 1; }
  SIM_TO_ENV="$(wr_field "$row" 1)" SIM_TO_AGENT="$(wr_field "$row" 6)" SIM_TO_BOX="$(wr_field "$row" 7)"
  SIM_FROM_TENANT="${FROM_TENANT:-$(sed -n 's/^LEASE_TENANT=//p' "$conf" 2>/dev/null | tail -1)}"
  [[ "$SIM_FROM_TENANT" =~ ^${WR_TENANT_RE}$ && "$SIM_FROM_TENANT" != "$SIM_TO_TENANT" ]] ||
    { do_log "FATAL refused: FROM_TENANT '$SIM_FROM_TENANT' must be a workspace other than TO_TENANT"; return 1; }
  if row="$(wr_row "$SIM_FROM_TENANT" 2>/dev/null)"; then
    SIM_FROM_ENV="$(wr_field "$row" 1)" SIM_FROM_AGENT="$(wr_field "$row" 6)" SIM_FROM_BOX="$(wr_field "$row" 7)"
  else
    SIM_FROM_ENV="$(sed -n 's/^LEASE_ENV=//p' "$conf" 2>/dev/null | tail -1)"
    SIM_FROM_AGENT="$(sed -n 's/^LEASE_MASTER=//p' "$conf" 2>/dev/null | tail -1)" SIM_FROM_BOX="$(spl_desk_box_default)"
  fi
  [[ -n "$SIM_FROM_ENV" && -n "$SIM_FROM_AGENT" ]] || { do_log "FATAL refused: the desk of $SIM_FROM_TENANT is unknown (no box-map row, no lease)"; return 1; }
}

# sim_hub SIDE OP ARGS: one `spool issue` call as SIDE's desk.
sim_hub() {
  local e="SIM_${1}_ENV" t="SIM_${1}_TENANT" a="SIM_${1}_AGENT" b="SIM_${1}_BOX"; shift
  ( ENV="${!e}" TENANT_ID="${!t}" DESK_AGENT="${!a}" DESK_BOX="${!b}" SPL_DESK_ISSUE_READY='' RUN_STDOUT_IS_DATA=1
    export ENV TENANT_ID DESK_AGENT DESK_BOX
    spl_desk_issue_run "$@" )
}

# sim_tail SIDE TASK [FLAG]: `spool hub-tail` of TASK as SIDE's desk, FLAG
# default --json (NDJSON posts); --agent-count prints the hub's count.
sim_tail() {
  local e="SIM_${1}_ENV" t="SIM_${1}_TENANT" b="SIM_${1}_BOX"
  ( ENV="${!e}"; export ENV; do_spl_desk_cnf >/dev/null 2>&1 && spl_host_spool >/dev/null 2>&1 || exit 2
    d="$(spl_desk_dir "${!t}" "${!b}" "${!e}")" || [[ $? -eq 1 ]] || exit 2
    spl_desk_spool "$d" "${!b}" "${!t}" "$SPL_HUB_URL" -- hub-tail --task "$2" "${3:---json}" )
}
