#!/bin/bash
#------------------------------------------------------------------------------
# @description Undo one do_spl_workspace_name_redact run from its journal: each
# @description changed column gets its old text back and each deleted message
# @description returns with its cascade children. ONE transaction under the
# @description workspace's RLS. A row the run never wrote (it stopped half way)
# @description counts as back. A row changed again since, or gone, stays as it
# @description is and is counted: rc 1. Refused when a deleted message exists
# @description again. DRY_RUN=1 (default): does it, prints the counts, rolls back.
# @param ENV (required) - dev or prd
# @param JOURNAL (required) - the .undo.tsv the run printed
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev JOURNAL=~/dev-t1-20261229T120000Z.undo.tsv ./run -a do_spl_workspace_name_redact_undo
#------------------------------------------------------------------------------
do_spl_workspace_name_redact_undo() {
  do_require_bin psql || return 1
  do_spl_cloud_cnf || return 1
  local j="${JOURNAL:-}" tenant dry=1
  [[ -n "$j" && -s "$j" ]] || { do_log "FATAL JOURNAL must be a non-empty .undo.tsv, got: '$j'"; return 1; }
  tenant="$(sed -n '1s/^=meta\t.*"tenant": "\([a-z0-9-]*\)".*/\1/p' "$j")"
  spl_require_tenant_slug "$tenant" || { do_log "FATAL $j has no =meta tenant line"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_NR_J="$j" SPL_NR_TENANT="$tenant" SPL_NR_DRY="$dry" spl_via_proxy _spl_name_redact_undo_run
}

_spl_name_redact_undo_run() {
  local out n ndel ok put same at="$ENV/$SPL_NR_TENANT"
  out="$(sed 's/\\/\\\\/g' "$SPL_NR_J" | spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 \
    -v tenant="$SPL_NR_TENANT" -v dry="$SPL_NR_DRY" -f "$PROJ_PATH/src/sql/workspace-name-redact/undo.sql")" ||
    { do_log "FATAL the undo failed on $at"; return 1; }
  IFS='|' read -r _ n ndel ok < <(grep '^J|' <<<"$out")
  [[ "$ok" == t ]] || { do_log "FATAL $SPL_NR_J is not this workspace's, or a deleted message is back already: refused, nothing changed"; return 1; }
  IFS='|' read -r _ put same < <(grep '^PUT|' <<<"$out")
  do_log "INFO $at: $put of $n changed row(s) and $(sed -n 's/^BACK|//p' <<<"$out") of $ndel deleted message(s) put back; $same row(s) the run never wrote"
  if (( SPL_NR_DRY )); then do_log "OK DRY_RUN rolled back: nothing changed in $at. Re-run with DRY_RUN=0."; return 0; fi
  grep -qx COMMITTED <<<"$out" || { do_log "FATAL $at: not committed"; return 1; }
  (( put + same == n )) || { do_log "FATAL $at: $((n - put - same)) row(s) were changed again since, or are gone: left as they are"; return 1; }
  do_log "OK undone in $at ($GCP_ACCOUNT)"
}
