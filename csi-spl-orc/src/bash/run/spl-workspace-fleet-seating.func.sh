#!/bin/bash
#------------------------------------------------------------------------------
# @description Turn spec 158 fleet seating (tenants.fleet_seating, rdb 0230,
# @description section 4.2.1) on or off for ONE workspace of a cloud env's
# @description hub: true lets every listed fleet desk box (do_spl_fleet_desk_box)
# @description enrol a key into the workspace. THROUGH THE HUB: PATCH
# @description /v1/operator/workspaces/{id} {"fleet_seating": <bool>}, which
# @description writes one operator_audit row, authenticated as the env's
# @description project service account (do_gcp_pin_account; never the owner
# @description account). The switch applies to EVERY listed fleet desk box,
# @description not to one box. Both runs first read the workspace (GET
# @description /v1/operator/workspaces/{id}): an unknown one is refused. The
# @description operator workspace csitea is refused unless FLEET_SEATING_FORCE=1.
# @description DRY_RUN=1 (default): read the workspace, print the PATCH, send
# @description no write. DRY_RUN=0: send it and read the stored value back
# @description from the hub's answer; a value other than the one asked fails.
# @param ENV (required) - dev or prd
# @param WS (required) - the workspace slug, ^[a-z0-9][a-z0-9-]{0,31}$
# @param FLEET_SEATING (required) - true or false
# @param FLEET_SEATING_FORCE (optional) - 1 lets the run switch csitea; default 0 (scoped: a generic FORCE left in the shell is ignored)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd WS=demo FLEET_SEATING=true ./run -a do_spl_workspace_fleet_seating
# @example ENV=prd WS=demo FLEET_SEATING=true DRY_RUN=0 ./run -a do_spl_workspace_fleet_seating
#------------------------------------------------------------------------------
do_spl_workspace_fleet_seating() {
  do_require_bin jq curl gcloud yq || return 1
  local ws="${WS:-}" want="${FLEET_SEATING:-}" force="${FLEET_SEATING_FORCE:-0}" dry=1
  [[ "$ws" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] \
    || { do_log "FATAL WS must be a workspace slug ^[a-z0-9][a-z0-9-]{0,31}\$, got: '$ws'"; return 1; }
  [[ "$want" == true || "$want" == false ]] \
    || { do_log "FATAL FLEET_SEATING must be true or false, got: '$want'"; return 1; }
  [[ "$force" == 0 || "$force" == 1 ]] || { do_log "FATAL FLEET_SEATING_FORCE must be 0 or 1, got: '$force'"; return 1; }
  if [[ "$ws" == csitea && "$force" == 0 ]]; then
    do_log "FATAL csitea is the operator workspace: this run does not switch it without FLEET_SEATING_FORCE=1 (the owner's go). Nothing sent."
    return 1
  fi
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_spl_cloud_cnf || return 1
  spl_hub_operator_url || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  _spl_ws_fleet_seating_known "$ws" || return 1
  local path="/v1/operator/workspaces/$ws" body="{\"fleet_seating\":$want}"
  if (( dry )); then
    do_log "OK DRY_RUN would PATCH $SPL_HUB_URL$path $body ($ENV workspace $ws, as $GCP_ACCOUNT). Re-run with DRY_RUN=0."
    return 0
  fi
  spl_hub_operator_call PATCH "$path" "$body" || return 1
  _spl_ws_fleet_seating_report "$ws" "$want"
}

# _spl_ws_fleet_seating_known <ws>: GET the workspace; 0 only on 200.
_spl_ws_fleet_seating_known() {
  spl_hub_operator_call GET "/v1/operator/workspaces/$1" || return 1
  case "$SPL_HUB_OP_STATUS" in
    200) return 0 ;;
    404) do_log "FATAL no workspace '$1' in $ENV (404): nothing sent." ;;
    401|403) do_log "FATAL the hub refused the operator id token ($SPL_HUB_OP_STATUS): is $GCP_ACCOUNT in SPOOL_HUB_OPERATOR_EMAILS? Nothing sent." ;;
    *) do_log "FATAL reading workspace $1 failed (http $SPL_HUB_OP_STATUS): nothing sent. $(_spl_ws_fleet_seating_detail)" ;;
  esac
  return 1
}

# _spl_ws_fleet_seating_report <ws> <want>: the PATCH answer and its read back.
_spl_ws_fleet_seating_report() {
  local got
  if [[ "$SPL_HUB_OP_STATUS" != 200 ]]; then
    do_log "FATAL PATCH fleet_seating=$2 on $1 failed (http $SPL_HUB_OP_STATUS): $(_spl_ws_fleet_seating_detail)"
    return 1
  fi
  got="$(jq -r 'if has("fleet_seating") then (.fleet_seating | tostring) else "absent" end' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"
  if [[ "$got" != "$2" ]]; then
    do_log "FATAL read back of $1 fleet_seating in $ENV is '${got:-unreadable}', not $2"
    return 1
  fi
  do_log "OK $ENV workspace $1 fleet_seating=$got (read back from the hub; $GCP_ACCOUNT, audited)"
}

# _spl_ws_fleet_seating_detail -> the hub's refusal detail of the last call
_spl_ws_fleet_seating_detail() {
  jq -r '.detail // .error // .' <<<"$SPL_HUB_OP_BODY" 2>/dev/null
}
