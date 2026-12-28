#!/bin/bash
#------------------------------------------------------------------------------
# @description Delete ONE workspace and everything it owns (spec 203 section 3,
# @description row B7), in eight phases: 0 the refusals, 1 the inventory, 2 the
# @description freeze and its boxes, 3 its private VM, 4 its files, 5 its rows
# @description in the hub, 6 its web address, 7 its own repository, 8 a count
# @description of every store again, to 0. DRY_RUN=1 (default) ends after phase
# @description 1: it counts and changes nothing. A run that stopped half way is
# @description finished by the same command. No archive is made (D6); backups
# @description age out by themselves (D7); paid invoices stay (D8). Exit: 0
# @description done; 1 refused, unread or a phase failed; 2 the workspace is
# @description protected (t1, csitea, system, the apex, the operator's); 3 the
# @description re-count is not 0. Runbook: csi-spl-doc/doc/md/runbook-workspace-delete.md
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the workspace slug
# @param DRY_RUN (optional) - 1 (default) counts only; 0 erases
# @param CONFIRM_TENANT_ID (optional) - the slug again; needed with DRY_RUN=0
# @param OWNER_GO (optional) - the owner's go message id; needed with ENV=prd DRY_RUN=0
# @param TH_ISSUE (optional) - the issue key the cnf commit cites; needed with DRY_RUN=0
# @param DELETE_REPO (optional) - 1 (default) erases its own GitHub repository; 0 keeps it
# @param BOX_CLEANUP (optional) - 1 (default) takes it off the boxes; 0 skips them
# @param WDEL_BOXES (optional) - more boxes than the fleet's desk boxes, e.g. its dedicated one
# @example ENV=dev TENANT_ID=acme ./run -a do_spl_workspace_delete
# @example ENV=dev TENANT_ID=acme CONFIRM_TENANT_ID=acme TH_ISSUE=ABC-1 DRY_RUN=0 ./run -a do_spl_workspace_delete
#------------------------------------------------------------------------------
do_spl_workspace_delete() {
  local ws="${TENANT_ID:-}" dry=1 rc=0 lk
  # shellcheck disable=SC2034 # the libraries set and read SPL_WDX_REPO
  local SPL_WDX_SCRATCH="" SPL_WDX_STOP="" SPL_WDX_REPO="" SPL_WDX_BEFORE="{}" SPL_WDX_EXISTS=""
  _spl_wdx_inputs "$ws" || return $?
  spl_dry_run || dry=0
  spl_run_paths && lk="$(spl_wdel_state_file "$ws" lock)" || return 1
  exec {lk}>"$lk" && flock -n "$lk" || { do_log "FATAL another run deletes '$ws' ($ENV) now"; return 1; }
  ((dry == 0)) || spl_wdx_scratch "$ws" || { exec {lk}>&-; return 1; }
  _spl_wdx_inventory "$ws" "$dry" || rc=$?
  if ((rc == 0 && dry == 0)); then _spl_wdx_erase "$ws" && _spl_wdx_verify "$ws" || rc=$?; fi
  [[ -z "$SPL_WDX_SCRATCH" ]] || rm -rf -- "$SPL_WDX_SCRATCH"
  exec {lk}>&-
  return "$rc"
}

# _spl_wdx_inputs <tenant>: phase 0, before any network call. The protected
# list is checked first and for any spelling of the slug.
_spl_wdx_inputs() {
  local id rc=0 v
  id="$(tr -d '[:space:]' <<<"$1" | tr '[:upper:]' '[:lower:]')"
  spl_wdel_refuse_protected "${id:-none}" || rc=$?
  ((rc != 2)) || return 2
  spl_require_tenant_slug "$1" && spl_require_cloud_env || return 1
  for v in "DELETE_REPO=${DELETE_REPO:-1}" "BOX_CLEANUP=${BOX_CLEANUP:-1}"; do
    [[ "$v" == *=[01] ]] || { do_log "FATAL ${v%%=*} must be 0 or 1"; return 1; }
  done
  [[ -z "${OWNER_GO:-}" ]] || ENV=prd spl_wdel_owner_go || return 1
  spl_dry_run || rc=$?
  ((rc < 2)) || return 1
  if ((rc == 1)); then
    [[ "${CONFIRM_TENANT_ID:-}" == "$1" ]] || { do_log "FATAL DRY_RUN=0 needs CONFIRM_TENANT_ID, the same slug as TENANT_ID; nothing ran"; return 1; }
    spl_wdel_owner_go || return 1
  fi
  do_require_bin yq jq gcloud curl gh psql flock || return 1
  do_spl_cloud_cnf || return 1
  spl_wdel_refuse_protected "$1" || return $? # again: the apex is known now
  ((rc == 0)) || spl_th_issue_ok
}

# _spl_wdx_inventory <tenant> <dry>: phase 1. Reads every store, prints the
# counts, then says every reason a live run is refused. rc 0: go on (or the
# dry run is complete).
_spl_wdx_inventory() {
  local ws="$1" bad=0 r
  spl_hub_operator_url && do_gcp_pin_account "$SPL_CNF" || return 1
  spl_wdx_hub GET "$ws" delete-inventory || return $?
  SPL_WDX_EXISTS="$(jq -r .exists <<<"$SPL_HUB_OP_BODY")" SPL_WDX_BEFORE="$(jq -c '.counts // {}' <<<"$SPL_HUB_OP_BODY")"
  do_log "INFO inventory of '$ws' ($ENV): exists=$SPL_WDX_EXISTS, hub rows=$(jq 'add // 0' <<<"$SPL_WDX_BEFORE")"
  jq -r '(.counts // {} | to_entries[] | select(.value > 0) | "    \(.key) \(.value)"), (.retained // {} | to_entries[] | select(.value > 0) | "    RETAINED \(.key) \(.value)"),
    "    accounts that go \(.solo_accounts), that stay \(.shared_accounts)"' <<<"$SPL_HUB_OP_BODY"
  [[ "$(jq -r '.role_refs' <<<"$SPL_HUB_OP_BODY")" == 0 ]] || spl_wdx_stop "another workspace uses a custom role of this one"
  r="$(yq -r '.env.public_dataset.workspace_ids // [] | .[]' "$SPL_CNF")" || return 1
  ! grep -xF -- "$ws" <<<"$r" >/dev/null || spl_wdx_stop "cnf public_dataset.workspace_ids of $ENV still lists it: the next export would write it again"
  spl_wdx_facts "$ws" && spl_wdx_repo "$ws" || return 1
  [[ "$SPL_WDX_LANES" == 0 ]] || spl_wdx_stop "$SPL_WDX_LANES live lane(s) of it or on its repository"
  [[ "$SPL_WDX_OWN_BOXES" == 0 ]] || do_log "WARN $SPL_WDX_OWN_BOXES box(es) outside the fleet were pinned to it: name a dedicated one in WDEL_BOXES, a member's own computer is not ours to clean"
  spl_wdx_count inventory "$ws" || bad=1
  ((${SPL_WDX[062_vm]:-0} == 0)) || _spl_wdx_vm_known "$ws" || spl_wdx_stop "its private VM is not in this box's map: run on the box that made it"
  while IFS= read -r r; do [[ -z "$r" ]] || { do_log "WARN a live run is refused: $r"; bad=$((bad | 2 * (1 - $2))); }; done <<<"$SPL_WDX_STOP"
  ((bad == 0)) || { do_log "FATAL '$ws' ($ENV): $( ((bad & 1)) && echo 'the inventory is not complete' || echo 'refused'); nothing was erased"; return 1; }
  (($2 == 0)) || do_log "OK DRY_RUN nothing was changed"
}

# _spl_wdx_vm_known <tenant>: phase 3 destroys only a VM in this box's map
_spl_wdx_vm_known() {
  # shellcheck disable=SC2034 # _spl_pwv_map_file reads the step
  local map SPL_PWV_STEP=062-gcp-workspace-vms
  map="$(_spl_pwv_map_file "$ENV")" && [[ -e "$map" ]] && jq -e --arg t "$1" 'has($t)' "$map" >/dev/null 2>&1
}
