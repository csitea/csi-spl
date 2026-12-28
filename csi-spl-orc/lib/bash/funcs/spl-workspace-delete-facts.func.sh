#!/bin/bash
# shellcheck disable=SC2034 # the SPL_WDX_* it sets are read by the action and its libraries
#------------------------------------------------------------------------------
# spec 203 row B7: what do_spl_workspace_delete must know before it erases, and
# the refusals that depend on it. A library, not an action. It sets:
#   SPL_WDX_KEYS       the file of the 051 overlay keys
#   SPL_WDX_BOXES      the boxes phase 2 takes the workspace off
#   SPL_WDX_REPO       the slug of its own repository, when it is to go
#   SPL_WDX_LANES, SPL_WDX_OWN_BOXES   live lanes, pinned boxes not the fleet's
#   SPL_WDX_STOP       why a live run would be refused, one reason per line
#------------------------------------------------------------------------------

# spl_wdx_state <cmd...>: runs cmd on the state files of this deletion
# (spl_wdel_state_file): the box's own, or in a dry run a scratch copy, so a
# dry run writes nothing that stays.
spl_wdx_state() {
  local SPL_VAR_APP_DIR="${SPL_WDX_SCRATCH:-$SPL_VAR_APP_DIR}"
  "$@"
}

# spl_wdx_scratch <tenant>: the scratch copy, with the records of an earlier
# live run in it, so the dry run of a half done deletion reads them too.
spl_wdx_scratch() {
  local f d
  d="$(umask 077 && mktemp -d)" && mkdir -m 700 "$d/workspace-delete" || return 1
  for f in overlay-keys repos.json repo-delete-sent sites; do
    f="$SPL_VAR_APP_DIR/workspace-delete/$ENV-$1.$f"
    [[ ! -e "$f" ]] || cp -p -- "$f" "$d/workspace-delete/" || { rm -rf "$d"; return 1; }
  done
  SPL_WDX_SCRATCH="$d"
}

# spl_wdx_facts <tenant>: one read of the hub DB for what no hub route gives:
# the overlay keys of 051 (gone with the rows in phase 5, so they are kept in
# the 0600 record <env>-<tenant>.overlay-keys; an earlier record is added to,
# never replaced), the fleet's desk boxes, the live lanes and the boxes of its own.
spl_wdx_facts() {
  local out f
  out="$(spl_via_proxy _spl_wdx_facts_sql "$1")" && [[ "$(grep -c '^wdx-end$' <<<"$out")" == 1 ]] ||
    { do_log "FATAL cannot read the boxes, lanes and overlay keys of '$1' ($ENV)"; return 1; }
  f="$(spl_wdx_state spl_wdel_state_file "$1" overlay-keys)" || return 1
  if ! grep -qx 'wdx-tenant 1' <<<"$out" && [[ ! -e "$f" ]]; then
    do_log "FATAL no workspace '$1' in the $ENV hub, and no record of an earlier run on this box ($f): nothing was touched"; return 1
  fi
  (umask 077; { sed -n 's/^wdx-key //p' <<<"$out"; if [[ -e "$f" ]]; then cat "$f"; fi; } | LC_ALL=C sort -u >"$f.new") && mv -f -- "$f.new" "$f" ||
    { do_log "FATAL cannot write $f"; return 1; }
  SPL_WDX_KEYS="$f"
  SPL_WDX_LANES="$(sed -n 's/^wdx-lanes //p' <<<"$out")"
  SPL_WDX_OWN_BOXES="$(sed -n 's/^wdx-own-boxes //p' <<<"$out")"
  # shellcheck disable=SC2086 # WDEL_BOXES is a list
  SPL_WDX_BOXES="$({ sed -n 's/^wdx-fbox //p' <<<"$out"; printf '%s\n' ${WDEL_BOXES:-}; } | sed "s/^$(spl_desk_box_default)\$/local/" | awk 'NF && !s[$0]++' | paste -sd' ')"
}

_spl_wdx_facts_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" <<'SQL'
BEGIN READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'wdx-tenant ' || count(*) FROM tenants WHERE tenant_id = :'t';
SELECT 'wdx-key ' || overlay_key FROM repo_doc_edits WHERE tenant_id = :'t';
SELECT 'wdx-fbox ' || box_id FROM fleet_desk_boxes ORDER BY box_id;
SELECT 'wdx-own-boxes ' || count(DISTINCT p.box_id) FROM pins p WHERE p.tenant_id = :'t' AND p.box_id <> 'box-wui'
   AND NOT EXISTS (SELECT 1 FROM fleet_desk_boxes f WHERE f.box_id = p.box_id);
SELECT 'wdx-lanes ' || count(*) FROM fleet_lanes l WHERE l.state <> 'done' AND (l.tenant_id = :'t'
   OR l.repo IN (SELECT split_part(r.repo_slug, '/', 2) FROM workspace_repos r WHERE r.tenant_id = :'t'));
SELECT 'wdx-end';
COMMIT;
SQL
}

# spl_wdx_stop <reason>: one more reason a live run is refused.
spl_wdx_stop() { SPL_WDX_STOP+="$1"$'\n'; }

# spl_wdx_hub <GET|POST> <tenant> <route>: one of the hub's four routes of the
# full delete; the answer is in SPL_HUB_OP_BODY. rc 2: the hub says protected.
spl_wdx_hub() {
  local body="" err
  [[ "$1" == GET ]] || body="$(jq -cn --arg w "$2" --arg c "${CONFIRM_TENANT_ID:-}" --arg g "${OWNER_GO:-}" \
    '{workspace_id: $w, confirm_workspace_id: $c, owner_go: $g}')" || return 1
  # the hub's own cap on one erase is 15 min (store wsDelStatementTimeout)
  SPL_HUB_OP_MAX_TIME=960 spl_hub_operator_call "$1" "/v1/operator/workspaces/$2/$3" "$body" || return 1
  if [[ "$SPL_HUB_OP_STATUS" == 200 ]] && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$SPL_HUB_OP_BODY"; then return 0; fi
  err="$(jq -r '"\(.error // ""): \(.detail // "")"' <<<"$SPL_HUB_OP_BODY" 2>/dev/null)"
  do_log "FATAL the $ENV hub refused $3 of '$2' (http $SPL_HUB_OP_STATUS ${err:-no JSON answer})"
  [[ "$err" != protected_workspace:* ]] || return 2
  return 1
}

# spl_wdx_repo <tenant>: records its repositories and names the one to erase in
# SPL_WDX_REPO. It goes only when no OTHER workspace of this env and NO
# workspace of the other env has rows of it: each hub knows only its own.
spl_wdx_repo() {
  local keep="DELETE_REPO=0 keeps it"
  SPL_WDX_REPO=""
  spl_wdx_state spl_wdel_repos_record "$1" || return 1
  [[ "${DELETE_REPO:-1}" == 1 ]] || { do_log "INFO DELETE_REPO=0: a repository of '$1' and its clones are kept"; return 0; }
  SPL_WDX_REPO="$(spl_wdx_state spl_wdel_repo_slug "$1")" || { SPL_WDX_REPO=""; spl_wdx_stop "its repository must not be erased ($keep)"; return 0; }
  [[ -n "$SPL_WDX_REPO" ]] || return 0
  spl_wdx_repo_other_env "$SPL_WDX_REPO" || spl_wdx_stop "its repository is used in the other environment, or that could not be read ($keep)"
  spl_wdx_gh_scope || spl_wdx_stop "gh's login may not erase a repository ($keep)"
  ( export DRY_RUN=1 DELETE_REPO=1; spl_wdx_state spl_wdel_repo_down "$1" ) || spl_wdx_stop "its repository cannot be erased now ($keep)"
}

# spl_wdx_repo_other_env <slug>: rc 0 only when the other env's hub was read and
# no workspace there has rows of it, one of the same name included (tenant '').
# A subshell with nothing of this env's identity, project or cnf left in it.
spl_wdx_repo_other_env() (
  trap - EXIT
  unset ACCOUNT GCP_ACCOUNT GCP_SA_KEY_FILE CLOUDSDK_CONFIG _SPL_GCP_CFG_DIRS PROJ_ID GCP_PROJECT SPL_PROJECT SPL_STATE_DIR SPL_CNF
  if [[ "$ENV" == prd ]]; then export ENV=dev; else export ENV=prd; fi
  do_spl_cloud_cnf && do_gcp_pin_account "$SPL_CNF" && spl_wdel_repo_unshared "" "$1" && do_log "OK no workspace of $ENV has rows of $1"
)

# spl_wdx_gh_scope: gh's login shows the delete_repo scope. A token that shows
# no scopes at all (a fine-grained one) passes with a WARN: only GitHub knows.
spl_wdx_gh_scope() {
  local out s
  out="$(gh api -i user 2>/dev/null)" || { do_log "FATAL gh is not logged in to GitHub on this box"; return 1; }
  s="$(tr -d '\r' <<<"$out" | sed -n 's/^[Xx]-[Oo][Aa]uth-[Ss]copes: *//p')"
  [[ -n "$s" ]] || { do_log "WARN gh's token shows no scopes: whether it may erase a repository is unknown until phase 7"; return 0; }
  if [[ ", $s," == *", delete_repo,"* ]]; then do_log "OK gh's login has the delete_repo scope"; return 0; fi
  do_log "FATAL gh's login has no delete_repo scope (it has: $s): gh auth refresh -h github.com -s delete_repo"; return 1
}
