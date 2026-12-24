#!/bin/bash
#------------------------------------------------------------------------------
# @description Undo a password set on ONE TEST ACCOUNT of ours (spec 015
# @description FR-006d): RESTORE_MODE=snapshot, before the test, writes the
# @description account's sign-in rows (humans email + display_name,
# @description human_identities, password_credentials, session_revocations) to
# @description a NEW 0600 SNAPSHOT_FILE and changes nothing; rehearse does the
# @description restore in one transaction, compares row for row and ALWAYS
# @description rolls back; restore commits only when every row equals the
# @description snapshot, else rolls back and fails. It runs `spool
# @description hub-native-credential-restore` against the env's hub DB through
# @description a Cloud SQL proxy, as the env's project SA. An account with a
# @description membership outside e2e / e2e-<x>, or with none, is refused in
# @description every mode; nothing switches that off. So is, on rehearse and
# @description restore, a snapshot that names a row or an address that is not
# @description this account's own in the database. NOT undone (the list: spec
# @description 015 FR-006d): the test's own session, its activity row, an added
# @description membership. And an OLD session of the account, ended by the
# @description password set, can be valid again after the restore, until its TTL.
# @description The log holds table
# @description names, row counts and equal or not, never a hash or an email.
# @description The snapshot holds both: keep it outside the repo and delete it
# @description after the restore. Dry run (a plan, no call) unless DRY_RUN=0;
# @description ENV=prd DRY_RUN=0 also needs OWNER_GO, in every mode.
# @param ENV (required) - dev or prd
# @param RESTORE_MODE (required) - snapshot, rehearse or restore
# @param HUMAN_ID (required) - the test account, HUM-<n>
# @param SNAPSHOT_FILE (required) - absolute path; new for snapshot, existing for the others
# @param OWNER_GO (optional) - the owner's go message id; needed with ENV=prd DRY_RUN=0
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev RESTORE_MODE=snapshot HUMAN_ID=HUM-4 SNAPSHOT_FILE=<abs path> DRY_RUN=0 ./run -a do_spl_native_credential_restore
# @example ENV=prd RESTORE_MODE=rehearse HUMAN_ID=HUM-4 SNAPSHOT_FILE=<abs path> OWNER_GO=<msg id> DRY_RUN=0 ./run -a do_spl_native_credential_restore
#------------------------------------------------------------------------------
do_spl_native_credential_restore() {
  [[ "${ENV:-}" == dev || "${ENV:-}" == prd ]] || { do_log "FATAL ENV must be dev or prd"; return 1; }
  local mode="${RESTORE_MODE:-}" human="${HUMAN_ID:-}" file="${SNAPSHOT_FILE:-}" dry=1
  [[ "$mode" =~ ^(snapshot|rehearse|restore)$ ]] || { do_log "FATAL RESTORE_MODE must be snapshot, rehearse or restore"; return 1; }
  [[ "$human" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL HUMAN_ID must look like HUM-4"; return 1; }
  [[ "$file" == /* ]] || { do_log "FATAL SNAPSHOT_FILE must be an absolute path"; return 1; }
  if [[ "$mode" == snapshot ]]; then
    [[ ! -e "$file" && ! -L "$file" ]] || { do_log "FATAL SNAPSHOT_FILE exists: a snapshot is never overwritten"; return 1; }
  else
    [[ -r "$file" ]] || { do_log "FATAL SNAPSHOT_FILE is not a readable file: take RESTORE_MODE=snapshot first"; return 1; }
  fi
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if (( ! dry )) && [[ "$ENV" == prd ]]; then
    [[ "${OWNER_GO:-}" =~ ^[0-9a-f]{8}([0-9a-f-]{28})?$ ]] ||
      { do_log "FATAL ENV=prd DRY_RUN=0 needs OWNER_GO, the owner's go message id"; return 1; }
  fi
  do_spl_cloud_cnf || return 1
  if (( dry )); then
    do_log "OK DRY_RUN would $mode the sign-in rows of test account $human on the $ENV hub DB ($SPL_SQL_CONN) via spool hub-native-credential-restore. Re-run with DRY_RUN=0."
    return 0
  fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_host_spool || return 1
  spl_via_proxy _spl_native_credential_restore_run "$mode" "$human" "$file"
}

# _spl_native_credential_restore_run <mode> <human> <file>: SPL_PROXY_DSN is
# the hub DB through the proxy (spl_via_proxy), passed in the CLI's
# environment, never in its argv.
_spl_native_credential_restore_run() {
  local out rc=0
  out="$(SPOOL_HUB_DB_DSN="$SPL_PROXY_DSN" "$SPL_SPOOL" hub-native-credential-restore \
    --mode "$1" --human "$2" --file "$3" </dev/null 2>&1)" || rc=$?
  if (( rc != 0 )); then
    do_log "FATAL $1 of $2 on $ENV failed ($GCP_ACCOUNT): $out"
    return 1
  fi
  do_log "OK $1 of $2 on $ENV${OWNER_GO:+, owner go $OWNER_GO} ($GCP_ACCOUNT): $out"
}
