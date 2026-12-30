#!/bin/bash
#------------------------------------------------------------------------------
# @description Undo one do_spl_events_clear run from its backup file: the
# @description entries go back with every column they had, in ONE transaction.
# @description Nothing goes back when one of them is there again, when its
# @description group fired anew, or when its person or workspace is gone. The
# @description log.deleted trace row stays. DRY_RUN=1 (default): puts them back
# @description inside the transaction, prints the count, rolls back.
# @param ENV (required) - dev or prd, the env the backup came from
# @param JOURNAL (required) - the .undo.tsv the clear printed
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev JOURNAL=<file>.undo.tsv DRY_RUN=0 ./run -a do_spl_events_clear_undo
#------------------------------------------------------------------------------
do_spl_events_clear_undo() {
  do_require_bin psql || return 1
  do_spl_cloud_cnf || return 1
  local dry=1
  [[ -s "${JOURNAL:-}" ]] || { do_log "FATAL JOURNAL must be a non-empty .undo.tsv, got: '${JOURNAL:-}'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_EV_DRY="$dry" spl_via_proxy _spl_events_clear_undo_run
}

# undo.sql with the backup on stdin, backslashes doubled for \copy.
_spl_events_clear_undo_run() {
  local out t n ok
  out="$(sed 's/\\/\\\\/g' "$JOURNAL" | spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 \
    -v env="$ENV" -v dry="$SPL_EV_DRY" -f "$PROJ_PATH/src/sql/events-clear/undo.sql")" ||
    { do_log "FATAL the undo ended in an error (above): an entry is back already, or its person or workspace is gone"; return 1; }
  IFS='|' read -r _ t n ok < <(grep '^J|' <<<"$out")
  [[ "$ok" == t ]] || { do_log "FATAL $JOURNAL is not a whole backup of one $ENV event table: refused, nothing changed"; return 1; }
  grep -qx "RESTORED|$n" <<<"$out" || { do_log "FATAL put back $(grep '^RESTORED|' <<<"$out"), not $n: rolled back"; return 1; }
  if (( SPL_EV_DRY )); then do_log "OK DRY_RUN would put back $n in $ENV/$t; rolled back. Re-run with DRY_RUN=0."; return 0; fi
  grep -qx COMMITTED <<<"$out" || { do_log "FATAL the undo was not committed: nothing changed"; return 1; }
  do_log "OK put back $n in $ENV/$t"
}
