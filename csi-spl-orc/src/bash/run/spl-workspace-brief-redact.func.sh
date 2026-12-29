#!/bin/bash
#------------------------------------------------------------------------------
# @description Replace one name in the stored briefs of ONE workspace's queue
# @description rows (SPL-10019), the half do_spl_workspace_name_redact cannot
# @description reach: a brief is an object t/<workspace>/files/<sha256> of the
# @description files bucket, named by fleet_asks.brief_sha. A changed text has a
# @description new sha, so the order is: put the new object, move brief_sha in
# @description one transaction, delete the old object last, and only when no row
# @description and no message names it. A row being placed (acked) is skipped
# @description and named: rc 1, run it again. The old briefs are kept in
# @description BRIEF_DIR/<env>-<tenant>-<utc>/ (0700) for the undo.
# @description DRY_RUN=1 (default): downloads, prints the rows with a hit and
# @description their count, changes nothing.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the workspace
# @param NAME_FILE (optional) - a file whose one line is the name; needed without BRIEF_UNDO_DIR; never printed
# @param REPLACE_WITH (optional) - the text that takes its place; needed without BRIEF_UNDO_DIR
# @param EXPECT_N (optional) - the rows the dry run counted; needed with DRY_RUN=0 and no BRIEF_UNDO_DIR
# @param BRIEF_UNDO_DIR (optional) - put back what the run that made this directory changed
# @param DRY_RUN (optional) - 1 (default) or 0
# @param BRIEF_DIR (optional) - default: $SPL_STATE_DIR/workspace-brief-redact
# @param SPL_PROXY_PORT (optional) - local proxy port, default: a free port
# @example ENV=dev TENANT_ID=t1 NAME_FILE=~/name.txt REPLACE_WITH="the customer repository" ./run -a do_spl_workspace_brief_redact
#------------------------------------------------------------------------------
do_spl_workspace_brief_redact() {
  do_require_bin yq psql gcloud || return 1
  do_spl_cloud_cnf || return 1
  spl_require_tenant_slug "${TENANT_ID:-}" || return 1
  local dry=1 bucket dir="${BRIEF_DIR:-$SPL_STATE_DIR/workspace-brief-redact}" undo="${BRIEF_UNDO_DIR:-}"
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if [[ -n "$undo" ]]; then
    [[ -s "$undo/map.tsv" && "$(basename "$undo")" == "$ENV-$TENANT_ID-"* ]] || { do_log "FATAL BRIEF_UNDO_DIR holds no map.tsv of $ENV/$TENANT_ID: '$undo'"; return 1; }
  else
    declare -F _spl_name_redact_args >/dev/null || source "$PROJ_PATH/src/bash/run/spl-workspace-name-redact.func.sh"
    _spl_name_redact_args "$dry" || return 1
  fi
  bucket="$(yq -r '.env.steps."050-gcs-files".files_bucket_name // ""' "$SPL_CNF")"
  [[ -n "$bucket" && "$bucket" != null ]] || { do_log "FATAL cnf steps.050-gcs-files.files_bucket_name is empty for $ENV"; return 1; }
  dir+="/$ENV-$TENANT_ID-$(date -u +%Y%m%dT%H%M%SZ)"
  (umask 077; mkdir -p "$dir/old" "$dir/new") && chmod 700 "$dir" || { do_log "FATAL cannot make the directory $dir"; return 1; }
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  SPL_BR_DRY="$dry" SPL_BR_DIR="$dir" SPL_BR_URL="gs://$bucket/t/$TENANT_ID/files" SPL_BR_UNDO="$undo" spl_via_proxy _spl_brief_redact_all
}

# _spl_brief_sql [psql args...]: the statement on stdin, under the tenant's RLS.
_spl_brief_sql() {
  { echo "BEGIN; SET LOCAL app.tenant_id = :'tenant';"; cat; echo 'COMMIT;'; } |
    spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 -v tenant="$TENANT_ID" "$@"
}

# rows.tsv: "<ask_id> <state> <sha>" per row with a brief; map.tsv: "<old sha>
# <new sha>" per brief to change, both files in old/ and new/.
_spl_brief_redact_all() {
  local d="$SPL_BR_DIR" at="$ENV/$TENANT_ID" n sha new
  umask 077
  _spl_brief_sql <<<"SELECT ask_id, state, brief_sha FROM fleet_asks WHERE tenant_id = :'tenant' AND brief_sha <> '' ORDER BY 1;" >"$d/rows.tsv" ||
    { do_log "FATAL cannot read the queue rows of $at"; return 1; }
  if [[ -n "$SPL_BR_UNDO" ]]; then
    cp "$SPL_BR_UNDO"/new/* "$d/old/" && cp "$SPL_BR_UNDO"/old/* "$d/new/" && awk '{ print $2, $1 }' "$SPL_BR_UNDO/map.tsv" >"$d/map.tsv" || return 1
  else
    _spl_brief_redact_plan || return 1
  fi
  awk 'NR == FNR { m[$1]; next } $3 in m { print "BRIEF", $1, $2 }' "$d/map.tsv" "$d/rows.tsv" | tee "$d/hits.tsv"
  n="$(grep -c '' "$d/hits.tsv")"
  do_log "INFO $at: $(grep -c '' "$d/rows.tsv") row(s) with a brief, $n to change ($(grep -c '' "$d/map.tsv") object(s))"
  if (( SPL_BR_DRY )); then rm -rf "$d"; do_log "OK DRY_RUN nothing changed in $at. Re-run with EXPECT_N=$n DRY_RUN=0."; return 0; fi
  [[ -n "$SPL_BR_UNDO" || "$n" == "$EXPECT_N" ]] || { rm -rf "$d"; do_log "FATAL $at: $n row(s), EXPECT_N=$EXPECT_N: refused, nothing changed"; return 1; }
  while read -r sha new; do
    gcloud storage cp "$d/new/$new" "$SPL_BR_URL/$new" --account="$GCP_ACCOUNT" >/dev/null 2>&1 &&
      [[ "$(gcloud storage cat "$SPL_BR_URL/$new" --account="$GCP_ACCOUNT" 2>/dev/null | sha256sum)" == "$new "* ]] ||
      { do_log "FATAL $at: the new object ${new:0:12} is not in the bucket: no row changed"; return 1; }
  done <"$d/map.tsv"
  _spl_brief_redact_move
}

# The names of the workspace's stored files, sorted. A listing that fails or is
# empty is a failure: it would read as "no brief is stored".
_spl_brief_ls() {
  local out
  out="$(gcloud storage ls "$SPL_BR_URL/**" --account="$GCP_ACCOUNT" 2>/dev/null)" && [[ -n "$out" ]] ||
    { do_log "FATAL cannot list the stored files of $ENV/$TENANT_ID" >&2; return 1; }
  sed 's|.*/||' <<<"$out" | LC_ALL=C sort
}

# Every stored brief once; old/ and new/ keep only those that hold the name.
_spl_brief_redact_plan() {
  local d="$SPL_BR_DIR" name f new
  name="$(<"$NAME_FILE")"
  cut -d' ' -f3 "$d/rows.tsv" | LC_ALL=C sort -u >"$d/shas"
  : >"$d/map.tsv"
  [[ -s "$d/shas" ]] || return 0
  _spl_brief_ls >"$d/stored" || return 1
  LC_ALL=C comm -12 "$d/shas" "$d/stored" >"$d/get"
  do_log "INFO $(grep -c '' "$d/get") of $(grep -c '' "$d/shas") brief(s) named by a row are stored"
  [[ -s "$d/get" ]] || return 0
  sed "s|^|$SPL_BR_URL/|" "$d/get" | gcloud storage cp -I "$d/old/" --account="$GCP_ACCOUNT" >/dev/null 2>&1
  (cd "$d/old" && LC_ALL=C sha256sum -- * 2>/dev/null) | awk '$1 == $2 { print $1 }' | LC_ALL=C sort | cmp -s - "$d/get" ||
    { do_log "FATAL a stored brief was not read whole, so the count would be wrong: nothing changed"; return 1; }
  for f in "$d"/old/*; do
    if ! LC_ALL=C grep -qiF -- "$name" "$f"; then rm -f "$f"; continue; fi
    printf 's/%s/%s/gI\n' "${name//./\\.}" "$REPLACE_WITH" | LC_ALL=C sed -f /dev/stdin "$f" >"$d/new.tmp" || return 1
    new="$(sha256sum "$d/new.tmp" | cut -d' ' -f1)"
    mv "$d/new.tmp" "$d/new/$new"
    echo "${f##*/} $new" >>"$d/map.tsv"
  done
}

_spl_brief_redact_move() {
  local d="$SPL_BR_DIR" at="$ENV/$TENANT_ID" sha new moved free left
  moved="$(_spl_brief_sql -v map="$(tr '\n' ',' <"$d/map.tsv")" <<<"WITH m AS (SELECT split_part(p, ' ', 1) AS o, split_part(p, ' ', 2) AS n FROM unnest(string_to_array(:'map', ',')) p WHERE p <> ''),
    u AS (UPDATE fleet_asks a SET brief_sha = m.n FROM m WHERE a.tenant_id = :'tenant' AND a.brief_sha = m.o AND a.state <> 'acked' RETURNING 1) SELECT count(*) FROM u;")" ||
    { do_log "FATAL $at: brief_sha was not moved; both objects of each brief are stored. Old briefs: $d"; return 1; }
  while read -r sha new; do
    free="$(_spl_brief_sql -v sha="$sha" <<<"SELECT NOT EXISTS (SELECT 1 FROM fleet_asks WHERE tenant_id = :'tenant' AND brief_sha = :'sha')
      AND NOT EXISTS (SELECT 1 FROM messages WHERE tenant_id = :'tenant' AND has_files
        AND (files @> jsonb_build_array(jsonb_build_object('file_id', :'sha')) OR files @> jsonb_build_array(jsonb_build_object('sha256', :'sha'))));")"
    [[ "$free" == t ]] || { do_log "WARN the old object ${sha:0:12} stays: a row being placed or a message names it"; continue; }
    gcloud storage rm "$SPL_BR_URL/$sha" --account="$GCP_ACCOUNT" --quiet >/dev/null 2>&1 || do_log "WARN the old object ${sha:0:12} could not be deleted"
  done <"$d/map.tsv"
  do_log "OK $at: $moved row(s) moved to their new brief ($GCP_ACCOUNT); undo: ENV=$ENV TENANT_ID=$TENANT_ID BRIEF_UNDO_DIR=$d ./run -a do_spl_workspace_brief_redact"
  # What is left is read from the stores, not from what the steps above said.
  cut -d' ' -f1 "$d/map.tsv" | LC_ALL=C sort >"$d/gone"
  left="$(_spl_brief_sql -v old="$(tr '\n' ',' <"$d/gone")" <<<"SELECT 'SKIPPED', ask_id, state FROM fleet_asks WHERE tenant_id = :'tenant' AND brief_sha <> '' AND brief_sha = ANY (string_to_array(:'old', ','));")" &&
    _spl_brief_ls >"$d/stored" || return 1
  left+="$(LC_ALL=C comm -12 "$d/gone" "$d/stored" | sed 's/^/ STORED /')"
  [[ -z "$left" ]] || { printf '%s\n' "$left"; do_log "FATAL $at: the rows and objects above still hold the old text; run it again"; return 1; }
}
