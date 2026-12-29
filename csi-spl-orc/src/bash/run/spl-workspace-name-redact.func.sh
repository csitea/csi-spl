#!/bin/bash
#------------------------------------------------------------------------------
# @description Replace one name in every text of ONE workspace of a cloud env
# @description (SPL-10019): messages, issues, queue rows, every column the
# @description schema has. Case-insensitive; the rest of a text stays byte for
# @description byte. Under the workspace's RLS context, through the proxy as the
# @description env's project service account. The scan locks no row; the write
# @description is short transactions of REDACT_BATCH rows that give way to a
# @description person's lock (SPL-10035): a row changed, gone or held since the
# @description scan is left, rc 1, run again. Nobody is
# @description pinged and no message moves: no edit mark, no revision, no
# @description issue history row. A changed message keeps its old signature,
# @description so a box refuses it if it is sent again; the web UI shows it.
# @description DRY_RUN=1 (default) changes nothing: it prints the rows per table
# @description and column and writes the ids to REDACT_DIR/<env>-<tenant>-<utc>.ids.tsv.
# @description DRY_RUN=0 writes the full old rows to the .undo.tsv beside it
# @description first (do_spl_workspace_name_redact_undo puts them back, also after
# @description a run that stopped half way), prints how long the write took, then
# @description counts again: rc 1 when a hit is left. Both files are 0600.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the workspace
# @param NAME_FILE (required) - a file whose one line is the name (4..64 of A-Z a-z 0-9 space . _ -); never printed
# @param REPLACE_WITH (required) - the text that takes its place
# @param EXPECT_N (optional) - the rows to change, as the dry run counted them; needed with DRY_RUN=0
# @param DELETE_IDS_FILE (optional) - message ids, one per line, deleted instead of changed; their topics are not archived
# @param DRY_RUN (optional) - 1 (default) or 0
# @param REDACT_BATCH (optional) - rows per write transaction, 1..2000, default 200
# @param REDACT_DIR (optional) - default: $SPL_STATE_DIR/workspace-name-redact
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=dev TENANT_ID=t1 NAME_FILE=~/name.txt REPLACE_WITH="the customer repository" ./run -a do_spl_workspace_name_redact
#------------------------------------------------------------------------------
do_spl_workspace_name_redact() {
  do_require_bin yq psql || return 1
  do_spl_cloud_cnf || return 1
  spl_require_tenant_slug "${TENANT_ID:-}" || return 1
  local dry=1 del
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  _spl_name_redact_args "$dry" || return 1
  del="$(_spl_name_redact_del "${DELETE_IDS_FILE:-}")" || return 1
  local dir="${REDACT_DIR:-$SPL_STATE_DIR/workspace-name-redact}"
  mkdir -p "$dir" && chmod 700 "$dir" || { do_log "FATAL cannot make the directory $dir"; return 1; }
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_NR_DRY="$dry" SPL_NR_DEL="$del" SPL_NR_BASE="$dir/$ENV-$TENANT_ID-$(date -u +%Y%m%dT%H%M%SZ)" spl_via_proxy _spl_name_redact_all
}

# The name and its replacement: no quote, backslash or control character, so the
# JSON around them stays valid, and the replacement does not hold the name.
_spl_name_redact_args() {
  local dry="$1" name to="${REPLACE_WITH:-}" file="${NAME_FILE:-}"
  [[ -f "$file" && -r "$file" ]] || { do_log "FATAL NAME_FILE must be a readable file"; return 1; }
  name="$(<"$file")"
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._-]{2,62}[A-Za-z0-9]$ ]] ||
    { do_log "FATAL NAME_FILE must hold one line, 4..64 of A-Z a-z 0-9 space . _ -, a letter or digit at both ends"; return 1; }
  [[ "$to" =~ ^[A-Za-z0-9\ ._-]{1,64}$ ]] || { do_log "FATAL REPLACE_WITH must be 1..64 of A-Z a-z 0-9 space . _ -"; return 1; }
  [[ "${to,,}" != *"${name,,}"* ]] || { do_log "FATAL REPLACE_WITH holds the name itself"; return 1; }
  [[ "${REDACT_BATCH:-200}" =~ ^[1-9][0-9]{0,3}$ ]] && (( ${REDACT_BATCH:-200} <= 2000 )) || { do_log "FATAL REDACT_BATCH must be 1..2000"; return 1; }
  (( dry )) || [[ "${EXPECT_N:-}" =~ ^[0-9]+$ ]] || { do_log "FATAL DRY_RUN=0 needs EXPECT_N, the rows the dry run counted"; return 1; }
}

# _spl_name_redact_del <file or ''> -> "<uuid>,<uuid>"
_spl_name_redact_del() {
  local id out=""
  [[ -n "$1" ]] || return 0
  [[ -s "$1" && -r "$1" ]] || { do_log "FATAL DELETE_IDS_FILE must be a non-empty readable file, got: '$1'" >&2; return 1; }
  while read -r id || [[ -n "$id" ]]; do
    [[ -n "$id" ]] || continue
    [[ "$id" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || { do_log "FATAL DELETE_IDS_FILE: not a message uuid: '$id'" >&2; return 1; }
    out+="${out:+,}$id"
  done <"$1"
  printf '%s' "$out"
}

# _spl_name_redact_sql <dry> <del> <ids file> <journal>: one redact.sql run.
_spl_name_redact_sql() {
  (umask 077; spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v tenant="$TENANT_ID" -v name_file="$NAME_FILE" \
    -v to="$REPLACE_WITH" -v dry="$1" -v del="$2" -v ids="$3" -v journal="$4" -v expect="${EXPECT_N:-0}" \
    -v batch="${REDACT_BATCH:-200}" ${SPL_NR_PAUSE:+-v pause="$SPL_NR_PAUSE"} \
    -f "$PROJ_PATH/src/sql/workspace-name-redact/redact.sql" </dev/null)
}

_spl_name_redact_all() {
  local out n ndel nids ok at="$ENV/$TENANT_ID" ids="$SPL_NR_BASE.ids.tsv" journal=/dev/null
  (( SPL_NR_DRY )) || journal="$SPL_NR_BASE.undo.tsv"
  if ! out="$(_spl_name_redact_sql "$SPL_NR_DRY" "$SPL_NR_DEL" "$ids" "$journal")"; then
    # A lost connection can hide a COMMIT that went through: the journal stays.
    do_log "FATAL the statement failed on $at; run the dry run to see what holds. Kept: $ids $journal"; return 1
  fi
  grep -E '^(HIT|CUT|BAD)\|' <<<"$out" | tr '|' ' '
  IFS='|' read -r _ n ndel nids ok < <(grep '^N|' <<<"$out")
  do_log "INFO $at: $n row(s) to change, $ndel of $nids message(s) to delete, $(grep '^PENDING|' <<<"$out" | cut -d'|' -f2) queued delivery(ies) of a changed message (a box will refuse them); ids: $ids"
  [[ "$ok" == t ]] || { do_log "FATAL $at: a BAD limit above, a message to delete that is missing or is the last of its topic, or a cascade the journal cannot hold: refused, nothing changed"; return 1; }
  if (( SPL_NR_DRY )); then
    do_log "OK DRY_RUN nothing changed in $at. Re-run with EXPECT_N=$n DRY_RUN=0."
    return 0
  fi
  if ! grep -qx COMMITTED <<<"$out"; then
    rm -f "$journal"
    do_log "FATAL $at: n=$n, EXPECT_N=$EXPECT_N, or a message to delete held by another writer: refused, nothing changed"
    return 1
  fi
  local put left wb nb secs maxms
  IFS='|' read -r _ put left < <(grep '^PUT|' <<<"$out"); IFS='|' read -r _ wb nb secs maxms < <(grep '^WRITE|' <<<"$out")
  do_log "INFO $at: the write took $secs s, $wb of $nb batch(es) of at most ${REDACT_BATCH:-200} row(s) written, the longest ${maxms} ms"
  do_log "OK $at: $put row(s) changed, $ndel message(s) deleted ($GCP_ACCOUNT); undo: ENV=$ENV JOURNAL=$journal ./run -a do_spl_workspace_name_redact_undo"
  grep '^SKIP|' <<<"$out" | tr '|' ' '
  (( left == 0 )) || do_log "FATAL $at: $left row(s) left: changed, gone or held by another writer since the scan; run again (dry run first)"
  out="$(_spl_name_redact_sql 1 "" "$SPL_NR_BASE.left.tsv" /dev/null)" || { do_log "FATAL the count after the change failed on $at"; return 1; }
  ! grep '^HIT|' <<<"$out" | tr '|' ' ' | grep . || { do_log "FATAL $at: the hits above are left (ids: $SPL_NR_BASE.left.tsv)"; return 1; }
  (( left == 0 )) || return 1
  do_log "OK $at: counted again, no hit left"
}
