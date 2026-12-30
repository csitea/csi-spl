#!/bin/bash
# The write steps of do_spl_issue_move (spl-issue-move.func.sh, SPL-10083):
# the target discussion, the create, the comment copy, the status and the old
# issue's close. Each step writes its journal row (sim_journal_put), so a
# stopped move resumes at the step it stopped in. The JSON side:
# csi-spl-orc/src/bash/scripts/issue-move.py.

# sim_epic_of KEY -> the TO key of KEY's epic: TO_EPIC for every non-epic when
# set (it replaces the old link), else the moved epic's key (journal or
# marker); "" for no epic; rc 1: its epic is not moved yet.
sim_epic_of() {
  local ep j
  [[ -n "${TO_EPIC:-}" && "$(sim_field "$1" kind)" != epic ]] && { printf '%s' "$TO_EPIC"; return 0; }
  ep="$(sim_field "$1" epic)"; [[ -n "$ep" && "$ep" != "$1" ]] || return 0
  if j="$(sim_journal_get "$ep")"; then printf '%s' "${j%%$'\t'*}"; return 0; fi
  [[ -e "$SIM_TMP/$ep.comments" ]] || sim_get "$ep" >/dev/null 2>&1 || return 1
  sim_marker "$ep" && return 0
  (( SIM_DRY )) && [[ "$SIM_SET" == *" $ep "* ]] && { printf '<new key of %s>' "$ep"; return 0; }
  return 1
}

# sim_finish_epic KEY: an epic's status, then its old close, after the run's
# children.
sim_finish_epic() {
  local k="$1" j new step
  (( SIM_DRY )) && return 0
  j="$(sim_journal_get "$k")" || return 0
  IFS=$'\t' read -r new step _ <<<"$j"
  [[ "$step" == closed ]] && return 0
  if [[ "$step" == comments ]]; then sim_status "$k" "$new" || return 1; fi
  sim_close_old "$k" "$new" || return 1
  printf '%s -> %s\n' "$k" "$new"
}

# sim_plan KEY EPIC NEW STEP N: the dry run's line.
sim_plan() {
  printf '%s\t%s\t%s comments\tepic %s\t%s%s\n' "$1" "$(sim_field "$1" status)" "$(sim_py count "$SIM_TMP/$1.comments")" \
    "${2:--}" "$(sim_field "$1" title)" "${3:+	(resumes: $3 at step $4, $5 comments copied)}"
  do_log "OK DRY_RUN $1 -> $SIM_TO_TENANT; nothing written" >&2
}

# sim_to_epic_ok: TO_EPIC is empty or an issue key.
sim_to_epic_ok() { [[ -z "${TO_EPIC:-}" || "$TO_EPIC" =~ ^[A-Za-z][A-Za-z0-9]{0,9}-[1-9][0-9]*$ ]] || { do_log "FATAL refused, nothing moved: TO_EPIC must be an issue key of $SIM_TO_TENANT like CSI-12, got: '$TO_EPIC'"; return 1; }; }

# sim_discussion KEY -> the TO topic the new issue links: TO_DISCUSSION, else
# the first topic uuid the old issue names (its discussions, description,
# attributes) that TO_TENANT reads posts of, else TO_TENANT's backlog topic.
sim_discussion() {
  local t hub
  [[ -n "${TO_DISCUSSION:-}" ]] && { printf '%s' "$TO_DISCUSSION"; return 0; }
  hub="$(ENV="$SIM_TO_ENV" do_spl_desk_cnf >/dev/null 2>&1; printf '%s' "${SPL_HUB_URL:-}")"
  for t in $(grep -oiE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}' "$SIM_TMP/$1.json" | tr 'A-F' 'a-f' | awk '!s[$0]++'); do
    [[ "$t" == "$(sim_field "$1" task_id)" ]] && continue
    SPL_HUB_URL="$hub" spl_lane_issue_topic_probe "$SIM_TO_ENV" "$SIM_TO_TENANT" "$SIM_TO_BOX" "$t" 2>/dev/null && { printf '%s' "$t"; return 0; }
  done
  TENANT_ID="$SIM_TO_TENANT" spl_lane_issue_default_topic
}

# sim_create KEY EPIC -> the new key. Labels or an assignee the TO workspace
# refuses: created once more without them, the description says so.
sim_create() {
  local k="$1" d="$SIM_TMP/$1.desc" out rc=0 try note="" disc
  local -a args=() extra=()
  disc="$(sim_discussion "$k")"
  mapfile -d '' -t args < <(sim_py create-args "$SIM_TMP/$k.json")
  [[ -n "$2" ]] && args+=(--epic "$2")
  for try in full bare; do
    extra=()
    if [[ "$try" == full ]]; then
      [[ -n "$(sim_field "$k" labels)" ]] && extra+=(--labels "$(sim_field "$k" labels)")
      [[ -n "$(sim_field "$k" assignee)" ]] && extra+=(--assignee "$(sim_field "$k" assignee)")
    else
      note=" Its labels ($(sim_field "$k" labels)) and assignee ($(sim_field "$k" assignee)) were refused here, so the move left them out."
    fi
    sim_py desc "$SIM_TMP/$k.json" "$SIM_TMP/$k.comments" "$SIM_FROM_TENANT" "$note" >"$d"
    rc=0; out="$(sim_hub TO create --discussions "$disc" --description-file "$d" "${args[@]}" "${extra[@]}" 2>&1)" || rc=$?
    (( rc == 0 )) && break
    [[ "$try" == full && "$out" =~ (bad_assignee|label|unknown_assignee) ]] || break
    do_log "WARN $k: $SIM_TO_TENANT refused its labels or assignee ($(tail -1 <<<"$out" | cut -c1-160)): created without them" >&2
  done
  (( rc == 0 )) || { do_log "FATAL $k: the create in $SIM_TO_TENANT was refused, nothing of $k was written: $(tail -1 <<<"$out" | cut -c1-300)" >&2; return 1; }
  sim_py newkey <<<"$out" || { do_log "FATAL $k: the create in $SIM_TO_TENANT answered no key: $(tail -1 <<<"$out" | cut -c1-300)" >&2; return 1; }
}

# sim_copy_comments KEY NEW FROM_N: every comment from index FROM_N on, each
# headed by its author and time; the journal counts each one.
sim_copy_comments() {
  local k="$1" new="$2" total i f out
  total="$(sim_py count "$SIM_TMP/$k.comments")"
  for (( i = $3; i < total; i++ )); do
    f="$SIM_TMP/$k.c$i"
    sim_py comment "$SIM_TMP/$k.comments" "$i" "$k" >"$f"
    out="$(sim_hub TO comment --ref "$new" --body-file "$f" 2>&1)" ||
      { do_log "FATAL $k -> $new: comment $((i + 1)) of $total was refused ($(tail -1 <<<"$out" | cut -c1-200)); done: the create and $i comment(s). Run again to resume" >&2; return 1; }
    sim_journal_put "$k" "$new" created "$((i + 1))" || return 1
  done
  sim_journal_put "$k" "$new" comments "$total"
}

# sim_status KEY NEW: the new issue takes the old one's status.
sim_status() {
  local st out
  st="$(sim_field "$1" status)"
  if [[ -n "$st" && "$st" != todo ]]; then
    out="$(sim_hub TO update --ref "$2" --status "$st" 2>&1)" ||
      { do_log "FATAL $1 -> $2: status $st refused ($(tail -1 <<<"$out" | cut -c1-200)); done: the create and every comment. Run again to resume" >&2; return 1; }
  fi
  sim_journal_put "$1" "$2" status 0
}

# sim_close_old KEY NEW: the marker comment first (a close can archive the
# issue, SPL-3064), then an open one diss, then archived. An epic with open
# children left in FROM: the comment only, one WARN.
sim_close_old() {
  local k="$1" new="$2" st out kids=""
  sim_marker "$k" >/dev/null || out="$(sim_hub FROM comment --ref "$k" --body "Moved to workspace $SIM_TO_TENANT as $new, with its description, status and all of its comments (do_spl_issue_move, SPL-10083). Follow it there." 2>&1)" ||
    { do_log "FATAL $k -> $new: the moved note on $k was refused ($(tail -1 <<<"$out" | cut -c1-200)); $new is complete. Run again to close $k" >&2; return 1; }
  if [[ "$(sim_field "$k" kind)" == epic ]]; then
    out="$(sim_hub FROM list --epic "$k" --status eval,todo,wip,blocked,onhold,qas --limit 500 2>/dev/null)" && kids="$(sim_py children "$k" <<<"$out")" ||
      { do_log "WARN $k: its children could not be listed: left open, with the moved note" >&2; sim_journal_put "$k" "$new" status 0; return; }
    if [[ -n "$kids" ]]; then
      do_log "WARN $k stays open in $SIM_FROM_TENANT with the moved note: open children are still there ($kids); move them, then run again" >&2
      sim_journal_put "$k" "$new" status 0; return 0
    fi
  fi
  st="$(sim_field "$k" status)"
  if [[ "$st" != "done" && "$st" != diss ]]; then
    out="$(sim_hub FROM update --ref "$k" --status diss 2>&1)" ||
      { do_log "FATAL $k: diss refused ($(tail -1 <<<"$out" | cut -c1-200)); the moved note is on it" >&2; return 1; }
  fi
  out="$(sim_hub FROM archive --ref "$k" 2>&1)" || do_log "WARN $k: not archived ($(tail -1 <<<"$out" | cut -c1-160)); it is closed and says where it went" >&2
  sim_journal_put "$k" "$new" closed 0
}
