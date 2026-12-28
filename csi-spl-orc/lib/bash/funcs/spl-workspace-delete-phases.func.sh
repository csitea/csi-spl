#!/bin/bash
#------------------------------------------------------------------------------
# spec 203 row B7: phases 2 to 8 of do_spl_workspace_delete, a library. Every
# phase is safe to run again, so a run that stopped is finished by the same
# command; what the hub forgets in phase 5 is on this box, in the 0600 records
# <SPL_VAR_APP_DIR>/workspace-delete/<env>-<tenant>.*
#------------------------------------------------------------------------------

# _spl_wdx_step <phase> <cmd...>: runs cmd; a failure stops the deletion and
# says how to go on. Exit 3 (something is left) passes, any other one is 1.
_spl_wdx_step() {
  local p="$1" rc=0; shift
  do_log "INFO phase $p"
  "$@" || rc=$?
  ((rc != 0)) || return 0
  do_log "FATAL stopped in phase $p; the phases before it are done. Fix the cause, then run the same command again"
  ((rc == 3)) || rc=1
  return "$rc"
}

# _spl_wdx_erase <tenant>: phases 2 to 7. The order is the spec's: the records
# before the rows, the files before the rows (an open upload cannot come back
# once frozen), the host after the tenants row.
_spl_wdx_erase() {
  local ws="$1" boxes=()
  read -ra boxes <<<"$SPL_WDX_BOXES"
  [[ "$SPL_WDX_EXISTS" != true ]] || _spl_wdx_step "2 freeze" spl_wdx_hub POST "$ws" freeze || return $?
  # again: an edit or a repository written between the inventory and the freeze
  _spl_wdx_step "2 records" spl_wdx_facts "$ws" && _spl_wdx_step "2 repository" _spl_wdx_repo_same "$ws" || return $?
  if [[ "${BOX_CLEANUP:-1}" == 1 ]]; then
    REPO_SLUG="$SPL_WDX_REPO" _spl_wdx_step "2 boxes" spl_wdel_boxes_down "$ws" "${boxes[@]}" || return $?
  else do_log "WARN BOX_CLEANUP=0: its desks on the boxes are not stopped or removed"; fi
  _spl_wdx_step "3 private VM" spl_wdel_vm_down "$ws" || return $?
  _spl_wdx_step "4 files" spl_workspace_gcs_purge "$ws" "$SPL_WDX_KEYS" || return $?
  _spl_wdx_step "5 hub rows" spl_wdx_hub POST "$ws" delete || return $?
  _spl_wdx_step "5 journal" _spl_wdx_journal "$ws" in_progress || return $?
  _spl_wdx_step "6 web address" spl_wdel_host_down "$ws" || return $?
  [[ -z "$SPL_WDX_REPO" ]] || DELETE_REPO=1 _spl_wdx_step "7 repository" spl_wdel_repo_down "$ws"
}

# _spl_wdx_repo_same <tenant>: the checks again on the frozen workspace; stops
# when they now refuse or name another repository than the inventory did.
_spl_wdx_repo_same() {
  local was="$SPL_WDX_REPO"
  SPL_WDX_STOP=""
  spl_wdx_repo "$1" || return 1
  [[ -z "$SPL_WDX_STOP" && "$SPL_WDX_REPO" == "$was" ]] || { do_log "FATAL its repository changed since the inventory: ${SPL_WDX_STOP:-another one is primary now}"; return 1; }
}

# _spl_wdx_journal <tenant> <status>: one line of counts, never content, in
# journal.jsonl: a restore of an old backup must find every deletion in it.
_spl_wdx_journal() {
  local f stores="{}" k
  f="$SPL_VAR_APP_DIR/workspace-delete/journal.jsonl"
  [[ "$2" == in_progress ]] || stores="$(for k in "${!SPL_WDX[@]}"; do printf '%s %s\n' "$k" "${SPL_WDX[$k]}"; done | jq -Rcn '[inputs | split(" ") | {(.[0]): (.[1] | tonumber)}] | add // {}')" || return 1
  (umask 077; jq -c --arg e "$ENV" --arg t "$1" --arg s "$2" --arg g "${OWNER_GO:-}" --argjson st "$stores" --argjson b "$SPL_WDX_BEFORE" \
    '{at: (now | todate), env: $e, tenant_id: $t, status: $s, owner_go: $g, deletion_id, started_at, offsite_scrub_due_at,
      before: (.before // $b), after: (.after // {}), stores: $st}' <<<"$SPL_HUB_OP_BODY" >>"$f") || { do_log "FATAL cannot write $f"; return 1; }
}

# _spl_wdx_verify <tenant>: phase 8. The other stores first: the hub journals
# verified_zero on its own tables alone, so it is asked only once they are 0.
_spl_wdx_verify() {
  local ws="$1" s left="" sites="${SPL_WDX[021_sites]:-0}" gcal
  gcal="$(jq '.gcal_connections // 0' <<<"$SPL_WDX_BEFORE")"
  do_log "INFO phase 8 re-count"
  do_spl_cloud_cnf || return 1
  if ! spl_wdx_count recount "$ws"; then _spl_wdx_left "$ws" "$SPL_WDX_UNREAD (unread)"; return 1; fi
  for s in "${!SPL_WDX[@]}"; do ((SPL_WDX[$s] == 0)) || left+=" $s=${SPL_WDX[$s]}"; done
  [[ -z "$left" ]] || { _spl_wdx_left "$ws" "$left"; return 3; }
  spl_wdx_hub GET "$ws" delete-verify || return 1
  jq -r '.retained // {} | to_entries[] | "    RETAINED \(.key) \(.value)"' <<<"$SPL_HUB_OP_BODY"
  if ! jq -e '.status == "verified_zero" and (.leftover | length) == 0' >/dev/null <<<"$SPL_HUB_OP_BODY"; then
    _spl_wdx_left "$ws" "$(jq -r '.leftover // {} | to_entries[] | " \(.key)=\(.value)"' <<<"$SPL_HUB_OP_BODY" | tr -d '\n')"; return 3
  fi
  _spl_wdx_journal "$ws" verified_zero && _spl_wdx_blank "$ws" || return 1
  ((sites == 0)) || do_log "WARN the 021 site removal is UNCOMMITTED in $APP_PATH: commit and push the cnf"
  ((gcal == 0)) || do_log "WARN $gcal Google Calendar connection(s) were cut; their push channels end at Google by their own expiry"
  do_log "WARN not counted: names lists of dataset candidates that do not export '$ws' may hold its name until the bucket's lifecycle rule removes them, and backups until they age out (spec 203 2.12)"
  do_log "OK '$ws' ($ENV) is deleted: every counted store reads 0"
}

_spl_wdx_left() {
  SPL_HUB_OP_BODY="$(jq -c 'if type == "object" then . else {} end' <<<"${SPL_HUB_OP_BODY:-}" 2>/dev/null || echo '{}')"
  _spl_wdx_journal "$1" incomplete
  do_log "FATAL '$1' ($ENV) is NOT fully deleted, left:$2. Run the same command again"
}

# _spl_wdx_blank <tenant>: empties the records, which name docs and the
# repository. They stay as empty files: a run after this one still passes.
_spl_wdx_blank() {
  local f="$SPL_VAR_APP_DIR/workspace-delete/$ENV-$1"
  : >"$f.overlay-keys" || return 1
  [[ "${DELETE_REPO:-1}" == 1 ]] || return 0
  echo '[]' >"$f.repos.json" && rm -f -- "$f.repo-delete-sent"
}
