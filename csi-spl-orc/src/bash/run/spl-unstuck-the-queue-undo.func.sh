#!/bin/bash
#------------------------------------------------------------------------------
# @description Undo ONE do_spl_unstuck_the_queue run (SPL-8403) or ONE
# @description do_spl_priority_triage_shift run (SPL-9556): put back the
# @description priorities it wrote (topics, issues, queue rows) from its own
# @description backup CSVs (/var/tmp/<run id>/), in ONE transaction. Only the
# @description rows that still carry the run's writer ("<owner msg id>
# @description unstuck-the-queue", or priority-triage-shift) go back; a row someone
# @description changed after the run keeps its newer value and is counted
# @description (KEPT) and named (LEFT). A triage run's issue goes back unless
# @description its priority changed since: another edit is no reason. A topic row the
# @description run created is deleted. Refused while a LATER run of the env is
# @description still open (undo the newest first), for a run that is not open
# @description in the ledger, and without the backup. DRY_RUN=1 (default) runs
# @description it and rolls back; DRY_RUN=0 only on the owner's order
# @description (UNSTUCK_OWNER_MSG), and marks the run undone in the ledger.
# @description The agents told by the run are not told again: say it in the
# @description discussion the owner ordered the undo in.
# @param ENV (required) - dev or prd
# @param UNSTUCK_RUN (required) - the run id the run printed (unstuck-<UTC>-<KEY>, or unstuck-<UTC>-triage-<8 hex>)
# @param UNSTUCK_OWNER_MSG (required) - the owner's msg id (uuid) that ordered the undo
# @param DRY_RUN (optional) - 1 (default) or 0
# @param SPL_UNSTUCK_DIR (optional) - the ledger dir, default <spool root>/dispatch/unstuck (tests)
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=prd UNSTUCK_RUN=unstuck-20261218T101500Z-SPL-8402 UNSTUCK_OWNER_MSG=<uuid> ./run -a do_spl_unstuck_the_queue_undo
#------------------------------------------------------------------------------
do_spl_unstuck_the_queue_undo() {
  do_require_bin psql flock || return 1
  local run="${UNSTUCK_RUN:-}" owner_msg="${UNSTUCK_OWNER_MSG:-}" dry=1 dir row later rc=0
  declare -F _spl_unstuck_dir >/dev/null || source "$PROJ_PATH/src/bash/run/spl-unstuck-the-queue.func.sh"
  [[ "$run" =~ ^unstuck-[0-9]{8}T[0-9]{6}Z-([A-Z][A-Z0-9]{0,9}-[1-9][0-9]*|triage-[0-9a-f]{8})$ ]] ||
    { do_log "FATAL UNSTUCK_RUN must be a run id like unstuck-20261218T101500Z-SPL-8402, got: '$run'"; return 1; }
  [[ "$owner_msg" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] ||
    { do_log "FATAL UNSTUCK_OWNER_MSG must be the owner's msg id (a uuid), got: '$owner_msg'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  dir="$(_spl_unstuck_dir)"
  row="$(_spl_unstuck_open "$dir" | awk -F'\t' -v r="$run" '$1 == r')"
  [[ -n "$row" ]] || { do_log "FATAL $run is no open run of $ENV in $dir/ledger.tsv (unknown, closed or undone): refused"; return 1; }
  later="$(_spl_unstuck_open "$dir" | awk -F'\t' -v t="$(cut -f5 <<<"$row")" '$5 > t { print $1 }' | paste -sd' ')"
  [[ -z "$later" ]] || { do_log "FATAL a later run is still open on $ENV: $later - undo it first (newest first): refused"; return 1; }
  local bk f; bk="$(cut -f6 <<<"$row")"
  for f in topic_priorities issues fleet_asks; do
    [[ -s "$bk/$f.before.csv" ]] || { do_log "FATAL the backup $bk/$f.before.csv is missing: refused, nothing changed"; return 1; }
  done
  [[ "$run" != *-triage-* || -s "$bk/issues.after.csv" ]] || { do_log "FATAL the backup $bk/issues.after.csv is missing: refused, nothing changed"; return 1; }
  do_spl_cloud_cnf || return 1
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_UNSTUCK_BY="$(_spl_unstuck_by "$(cut -f3 <<<"$row")" "$(cut -f4 <<<"$row")")" SPL_UNSTUCK_BK="$bk" SPL_UNSTUCK_DRY="$dry" \
    spl_via_proxy _spl_unstuck_undo_run || rc=$?
  (( rc == 0 && ! dry )) || return "$rc"
  awk -F'\t' -v OFS='\t' -v r="$run" -v m="$owner_msg" '$1 == r { $7 = "undone"; $8 = m } 1' "$dir/ledger.tsv" >"$dir/ledger.tsv.$$" &&
    mv -f "$dir/ledger.tsv.$$" "$dir/ledger.tsv"
  do_log "OK $ENV: run $run undone on owner msg $owner_msg (ledger: undone); the backup $bk stays"
}

# undo.sql, its loader naming the run's three CSVs. In the proxy's shell.
_spl_unstuck_undo_run() {
  local out bk="$SPL_UNSTUCK_BK" loader rc=0
  [[ "$bk" =~ ^[A-Za-z0-9/._-]+$ ]] || { do_log "FATAL the backup path $bk is not a plain path: refused"; return 1; }
  loader="$(mktemp)"
  printf '\\copy b_tp FROM %s CSV HEADER\n\\copy b_is FROM %s CSV HEADER\n\\copy b_fa FROM %s CSV HEADER\n' \
    "'$bk/topic_priorities.before.csv'" "'$bk/issues.before.csv'" "'$bk/fleet_asks.before.csv'" >"$loader"
  [[ ! -s "$bk/issues.after.csv" ]] || printf "\\\\copy a_is FROM '%s' CSV HEADER\n" "$bk/issues.after.csv" >>"$loader"
  out="$(spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -F $'\t' -v ON_ERROR_STOP=1 -v by="$SPL_UNSTUCK_BY" -v dry="$SPL_UNSTUCK_DRY" \
    -v loader="$loader" -f "$PROJ_PATH/src/sql/unstuck-the-queue/undo.sql" </dev/null 2>&1)" || rc=$?
  rm -f "$loader"
  (( rc == 0 )) || { do_log "FATAL the undo failed on $ENV (nothing was committed): $out"; return 1; }
  awk -F'\t' '$1 == "DONE" || $1 == "KEPT" { printf "%s %s: %s\n", $1, $2, $3 }
    $1 == "LEFT" { printf "LEFT %s %s: changed since the run, stays at %s (before the run %s)\n", $2, $3, $4, $5 }' <<<"$out"
  if (( SPL_UNSTUCK_DRY )); then
    do_log "OK DRY_RUN rolled back: nothing was restored"
  else
    grep -qx COMMITTED <<<"$out" || { do_log "FATAL no COMMITTED line: treat the undo as not applied"; return 1; }
  fi
}
