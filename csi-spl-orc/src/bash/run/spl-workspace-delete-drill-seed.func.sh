#!/bin/bash
#------------------------------------------------------------------------------
# @description Fill ONE throwaway workspace of dev with one of everything, for
# @description the drill of do_spl_workspace_delete (spec 203 section 4.1, row
# @description B8): a member with a role of its own, messages, an issue, docs
# @description (one locked to its person), a fake vendor key, a row in every
# @description append-only table, an instance task, a public export row, files
# @description in 050, 051 and 052 (an old version too) and a live desk. Every
# @description value is made up. It only takes e2e-del-<8 hex> and only dev:
# @description ENV=prd is always refused, before any call, with no override.
# @description The workspace must exist (do_spl_tenant_create). At the end it
# @description counts what it wrote with the code the deletion counts with and
# @description fails when one is 0. Safe to run again: rows that are there stay.
# @description Not seeded: 053 (a real public export), 062, 021, a GitHub
# @description repository (only its row: erase with DELETE_REPO=0, or make the
# @description repository first). Runbook: csi-spl-doc/doc/md/runbook-workspace-delete.md
# @param ENV (required) - dev, nothing else
# @param TENANT_ID (required) - the throwaway workspace, e2e-del-<8 hex>
# @param DRY_RUN (optional) - 1 (default): say what would be written, no call; 0: write
# @param DRILL_DESK (optional) - 1 (default) seats a desk with a live sidecar on this box; 0 skips it
# @param ROOT_KEY_JSON (optional) - the 0600 JSON do_spl_tenant_create printed; needed with DRY_RUN=0 and DRILL_DESK=1
# @param DRILL_AGENT (optional) - the agent id of that desk, default $AGENT_ID, else c-999
# @param DRILL_REPO (optional) - <owner>/<repo> of the repository row, default csitea/<TENANT_ID>
# @example ENV=dev TENANT_ID=e2e-del-0a1b2c3d ./run -a do_spl_workspace_delete_drill_seed
# @example ENV=dev TENANT_ID=e2e-del-0a1b2c3d ROOT_KEY_JSON=<file> DRY_RUN=0 ./run -a do_spl_workspace_delete_drill_seed
#------------------------------------------------------------------------------
do_spl_workspace_delete_drill_seed() {
  local ws="${TENANT_ID:-}" repo="${DRILL_REPO:-csitea/${TENANT_ID:-}}" agent="${DRILL_AGENT:-${AGENT_ID:-c-999}}" d rc=0
  _spl_wdds_inputs "$ws" "$repo" || return 1
  spl_dry_run || rc=$?
  ((rc < 2)) || return 1
  if ((rc == 0)); then
    do_log "INFO DRY_RUN would write to '$ws' (dev): rows in $(_spl_wdds_tables | wc -l) tables, 1 file and 1 unfinished upload in 050, 1 doc edit in 051, 3 files and 1 old version in 052"
    [[ "${DRILL_DESK:-1}" == 0 ]] || do_log "INFO DRY_RUN would seat $agent on box-del-drill, with a sidecar on this box"
    do_log "OK DRY_RUN nothing was touched"
    return 0
  fi
  [[ "${DRILL_DESK:-1}" == 0 || -s "${ROOT_KEY_JSON:-}" ]] ||
    { do_log "FATAL the desk needs ROOT_KEY_JSON, the file with the workspace's create JSON (or DRILL_DESK=0); nothing was touched"; return 1; }
  do_require_bin yq jq gcloud psql python3 sha256sum || return 1
  do_spl_cloud_cnf && do_gcp_pin_account "$SPL_CNF" || return 1
  _spl_wdds_rows "$ws" "$repo" || return 1
  d="$(umask 077 && mktemp -d)" || return 1
  rc=0
  _spl_wdds_files "$ws" "$d" || rc=1
  rm -rf -- "$d"
  ((rc == 0)) && _spl_wdds_desk "$ws" "$agent" || return 1
  do_log "OK '$ws' (dev) is seeded. Next: ENV=dev TENANT_ID=$ws ./run -a do_spl_workspace_delete"
}

# _spl_wdds_tables: the tables every seed must leave with a row, by the name the
# deletion counts them under (spool_workspace_table_counts, rdb 0414). In a
# function, not a top-level value: the run loader then stubs this file.
_spl_wdds_tables() {
  echo "tenant_memberships tenant_member_roles rbac_roles channels messages message_reactions
    message_revisions issues issue_labels issue_discussions workspace_doc workspace_doc_item
    workspace_vendor_keys workspace_vendor_key_audit workspace_vendor_login_audit usage_events hours_changes
    sql_query_audit demo_post_audit marketing_post_events marketing_metric_definitions marketing_metric_samples
    auth_replica_audit message_revocations drive_upload_events fleet_token_burn_events.work_tenant
    scheduled_tasks.instance_tenants public_export_workspace.workspace_id software_projects workspace_repos
    repo_doc_edits" | xargs -n1
}

# _spl_wdds_inputs <workspace> <repo slug>: the refusals, before any call. prd
# is the first one and nothing lifts it.
_spl_wdds_inputs() {
  [[ "${ENV:-}" != prd ]] || { do_log "FATAL ENV=prd is refused, always: the drill's data is for dev only; nothing was touched"; return 1; }
  [[ "${ENV:-}" == dev ]] || { do_log "FATAL ENV must be dev, got: '${ENV:-}'"; return 1; }
  [[ "$1" =~ ^e2e-del-[0-9a-f]{8}$ ]] || { do_log "FATAL TENANT_ID must be a throwaway workspace, e2e-del-<8 hex>, got: '$1'; nothing was touched"; return 1; }
  [[ "${DRILL_DESK:-1}" == [01] ]] || { do_log "FATAL DRILL_DESK must be 0 or 1"; return 1; }
  [[ "$2" =~ ^[a-z0-9._-]+/[a-z0-9._-]+$ ]] || { do_log "FATAL DRILL_REPO is not <owner>/<repo>: '$2'"; return 1; }
}

# _spl_wdds_uuid <workspace> <name> -> a uuid that is the same on every run
_spl_wdds_uuid() {
  printf '%s/%s' "$1" "$2" | sha256sum | sed -E 's/^(.{8})(.{4}).(.{3}).(.{3})(.{12}).*/\1-\2-4\3-8\4-\5/'
}

_spl_wdds_key() { echo ".edits/drill/$(_spl_wdds_uuid "$1" edit).md"; }

# _spl_wdds_rows <workspace> <repo slug>: every row, in one transaction, then
# the one the hub's login may not write (public_export_workspace has no insert
# policy: only the owner of the tables adds to it), then the counts.
_spl_wdds_rows() {
  local out t bad=""
  out="$(_spl_wdds_psql runtime "$1" "$2" "$(<"${BASH_SOURCE[0]%/*}/assets/spl-workspace-delete-drill-seed.sql")")" ||
    { do_log "FATAL the rows of '$1' were not written: $(tail -3 <<<"$out")"; return 1; }
  out="$(_spl_wdds_psql owner "$1" "$2" "INSERT INTO public_export_workspace (workspace_id) VALUES (:'t') ON CONFLICT DO NOTHING;
    SELECT 'wdds-end';")" ||
    { do_log "FATAL the public export row of '$1' was not written: $(tail -3 <<<"$out")"; return 1; }
  out="$(_spl_wdds_psql runtime "$1" "$2" "BEGIN; SET LOCAL app.rls_scope = 'operator';
    SELECT 'wdds-count ' || table_name || ' ' || row_count FROM spool_workspace_table_counts(:'t');
    COMMIT; SELECT 'wdds-end';")" ||
    { do_log "FATAL the rows of '$1' cannot be counted: $(tail -3 <<<"$out")"; return 1; }
  for t in $(_spl_wdds_tables); do grep -E "^wdds-count $t [1-9][0-9]*\$" <<<"$out" >/dev/null || bad+=" $t"; done
  [[ -z "$bad" ]] || { do_log "FATAL no row of '$1' in:$bad"; return 1; }
  do_log "OK rows of '$1' in all $(_spl_wdds_tables | wc -l) tables of the drill"
}

# _spl_wdds_psql <runtime|owner> <workspace> <repo slug> <sql>: the SQL with
# that login of the hub DB; rc 0 only when it ran to its last line. A subshell:
# the login it names goes nowhere else.
_spl_wdds_psql() (
  who="$1"
  spl_read_dsn() { do_spl_cloud_dispatch db_dsn read "$who"; }
  out="$(spl_via_proxy _spl_wdds_run "$2" "$3" "$4")"; rc=$?
  printf '%s\n' "$out"
  ((rc == 0)) && [[ "${out##*$'\n'}" == wdds-end ]]
)

_spl_wdds_run() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" -v repo="$2" \
    -v role="r_${1//-/_}" -v edit="$(_spl_wdds_uuid "$1" edit)" -v key="$(_spl_wdds_key "$1")" 2>&1 <<<"$3"
}

# _spl_wdds_files <workspace> <scratch dir>: the objects of 050, 051 and 052,
# then the deletion's own inventory of them.
_spl_wdds_files() {
  local ws="$1" d="$2" sha o s bad=""
  _spl_wsgcs_cnf || return 1
  printf 'deletion drill %s\n' "$ws" >"$d/f" && _spl_wdds_key "$ws" >"$d/keys" && sha="$(sha256sum <"$d/f")" || return 1
  sha="${sha%% *}"
  # backup/ twice: the first upload becomes the old version
  for o in "$SPL_WSGCS_FILES/t/$ws/files/$sha" "$SPL_WSGCS_FILES/tmp/$ws/drill" "$SPL_WSGCS_DOCS/$(_spl_wdds_key "$ws")" \
    "$SPL_WSGCS_WSDOCS$ws/qto-assets/$sha" "$SPL_WSGCS_WSDOCS$ws/qto-media/$(_spl_wdds_uuid "$ws" media)/$sha.mp4" \
    "$SPL_WSGCS_WSDOCS$ws/backup/drill" "$SPL_WSGCS_WSDOCS$ws/backup/drill"; do
    gcloud storage cp "$d/f" "gs://$o" --account="$GCP_ACCOUNT" --quiet >"$d/cp.log" 2>&1 ||
      { do_log "FATAL an object of '$ws' was not written to gs://${o%%/*}: $(tail -1 "$d/cp.log")"; return 1; }
  done
  spl_workspace_gcs_inventory "$ws" "$d/keys" || return 1
  for s in 050_files 050_tmp 051_edits 052_live 052_noncurrent; do ((${SPL_WSGCS_COUNT[$s]:-0} > 0)) || bad+=" $s"; done
  [[ -z "$bad" ]] || { do_log "FATAL nothing of '$ws' is counted in:$bad"; return 1; }
  do_log "OK files of '$ws' in 050, 051 and 052, an old version included"
}

# _spl_wdds_desk <workspace> <agent>: the box pin, the desk dir and the sidecar
_spl_wdds_desk() {
  [[ "${DRILL_DESK:-1}" == 1 ]] || { do_log "INFO DRILL_DESK=0: no desk of '$1' on this box"; return 0; }
  (TENANT_ID="$1" DESK_BOX=box-del-drill DESK_AGENT="$2" DESK_NOTIFY_CMD=off do_spl_desk_up) ||
    { do_log "FATAL the desk of '$1' did not come up"; return 1; }
}
