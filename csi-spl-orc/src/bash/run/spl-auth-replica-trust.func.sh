#!/bin/bash
#------------------------------------------------------------------------------
# @description Provision the Auth Replicator's trusted boxes (SPL-7854, spec 058
# @description "Auth Replicator" section 3; owner HUM-10: "there should be a
# @description script to provision it"): trust, revoke or list the desks of the
# @description env's fleet workspace, the shell twin of the hub's
# @description PUT|DELETE|GET /v1/auth-replica routes. The OPERATOR path, like
# @description do_spl_tenant_member_remove: the env's project service account
# @description through the Cloud SQL proxy, one transaction, app.tenant_id set
# @description (rdb 0386 row-level security), every value a psql variable.
# @description   trust:  the cnf env.box.auth_replicator.trust desks: source
# @description           as role source, each of replicas as replica. Every
# @description           desk needs a live pin in the workspace and another
# @description           live source is refused; nothing changes then. A
# @description           revoked trust is renewed; an unchanged one is left
# @description           alone. One audit row (op trust, by TRUST_BY) per
# @description           change, as the hub route writes.
# @description           A cnf desk may be a placeholder, box-hidden-NN: the
# @description           private overlay's boxes: section maps it to the desk
# @description           id (SPL-1874's overlay; the box ids are estate data
# @description           and never enter this public repo). A placeholder it
# @description           does not map, or no overlay, is a FATAL.
# @description   revoke: AUTH_REPLICA_BOX's live trust; one audit row.
# @description   list:   the trusts and the stored copies (account label,
# @description           expiry, publisher; never the ciphertext). Read only:
# @description           runs whatever DRY_RUN says.
# @description DRY_RUN=1 (default): trust and revoke print the plan, call no cloud.
# @param ENV (required) - dev or prd
# @param AUTH_REPLICA_OP (optional) - list (default), trust or revoke
# @param TENANT_ID (optional) - the fleet workspace, default box.env SPOOL_FLEET_TENANT
# @param TRUST_BY (trust, revoke) - the owner or admin whose go it is, HUM-<n> (the audit actor)
# @param AUTH_REPLICA_BOX (revoke) - the desk id to revoke
# @param AUTH_REPLICA_KIND (optional) - trust, revoke: the kind the audit row names (a trust is per box, for every kind), as do_spl_auth_replicator takes it; unknown or off = FATAL, exit 2
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=prd ./run -a do_spl_auth_replica_trust
# @example ENV=prd AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 ./run -a do_spl_auth_replica_trust
# @example ENV=prd AUTH_REPLICA_OP=trust TRUST_BY=HUM-10 DRY_RUN=0 ./run -a do_spl_auth_replica_trust
# @example ENV=prd AUTH_REPLICA_OP=revoke AUTH_REPLICA_BOX=<desk> TRUST_BY=HUM-10 DRY_RUN=0 ./run -a do_spl_auth_replica_trust
#------------------------------------------------------------------------------
do_spl_auth_replica_trust() {
  do_require_bin yq psql || return 1
  local op="${AUTH_REPLICA_OP:-list}" tenant by="${TRUST_BY:-}" box="${AUTH_REPLICA_BOX:-}" src reps names="" dry=1 d kind=""
  [[ "$op" =~ ^(list|trust|revoke)$ ]] || { do_log "FATAL AUTH_REPLICA_OP must be list, trust or revoke, got: '$op'"; return 1; }
  do_spl_cloud_cnf || return 1
  tenant="${TENANT_ID:-$(spl_box_key SPOOL_FLEET_TENANT)}"
  spl_require_tenant_slug "$tenant" || return 1
  if [[ "$op" != list ]]; then
    [[ "$by" =~ ^HUM-[0-9]+$ ]] || { do_log "FATAL TRUST_BY must be the owner's or an admin's id, HUM-<n>, got: '$by'"; return 1; }
    kind="$(spl_auth_replica_kind)" || return 2
  fi
  case "$op" in
    trust)
      src="$(yq -r '.env.box.auth_replicator.trust.source // ""' "$SPL_CNF")"
      reps="$(yq -r '(.env.box.auth_replicator.trust.replicas // []) | join(",")' "$SPL_CNF")"
      names="$src${reps:+ ($reps)}"
      src="$(_spl_auth_replica_unhide "$src")" || return 1
      reps="$(_spl_auth_replica_unhide "$reps")" || return 1
      for d in $src ${reps//,/ }; do
        [[ "$d" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL cnf env.box.auth_replicator.trust names '$d', not a desk id"; return 1; }
      done
      [[ -n "$src" ]] || { do_log "FATAL cnf env.box.auth_replicator.trust.source is empty for $ENV: nothing to trust"; return 1; }
      [[ ",$reps," != *",$src,"* ]] || { do_log "FATAL cnf env.box.auth_replicator.trust names $src as source and replica"; return 1; } ;;
    revoke)
      [[ "$box" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] || { do_log "FATAL AUTH_REPLICA_BOX must be a desk id, got: '$box'"; return 1; } ;;
  esac
  if [[ "$op" != list ]]; then
    if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
    if ((dry)); then
      case "$op" in
        trust) do_log "OK DRY_RUN would trust in $tenant on $SPL_SQL_CONN the cnf desks $names: the first as source, the rest as replica (each a live pin; another live source refused), audited by $by. Re-run with DRY_RUN=0." ;;
        revoke) do_log "OK DRY_RUN would revoke $box's trust in $tenant on $SPL_SQL_CONN, audited by $by. Re-run with DRY_RUN=0." ;;
      esac
      return 0
    fi
  fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_auth_replica_trust_run "$op" "$tenant" "$by" "${src:-}" "${reps:-}" "$box" "$kind"
}

# _spl_auth_replica_unhide <desk[,desk...]> -> the same list with every
# box-hidden-NN placeholder replaced by its desk id from the private overlay's
# boxes: section ("  box-hidden-NN: <desk>" lines). FATAL, printing nothing,
# on a placeholder the overlay does not map, a malformed or duplicate line,
# or a placeholder and no overlay. Needs spl_private_cnf_path (do_spl_cloud_cnf
# loads it). Logs name the placeholder, never the desk it stands for.
_spl_auth_replica_unhide() {
  local list="$1" f out
  [[ "$list" =~ (^|,)box-hidden- ]] || { printf '%s\n' "$list"; return 0; }
  f="$(spl_private_cnf_path)"
  [[ -r "$f" && -s "$f" ]] || { do_log "FATAL the cnf trust list names a box-hidden placeholder and the private overlay is missing: $f (csi-spl-doc/doc/md/private-overlay.md)" >&2; return 1; }
  out="$(awk -v want="$list" '
    /^[^[:space:]#]/ { sec = $0; sub(/:.*/, "", sec); next }
    sec != "boxes" || /^[[:space:]]*(#|$)/ { next }
    {
      line = $0; sub(/[[:space:]]+#.*$/, "", line)
      if (line !~ /^  box-hidden-[0-9][0-9]+: [a-z0-9][a-z0-9-]*[[:space:]]*$/) { bad = 1; next }
      split(line, kv, /: /); k = kv[1]; v = kv[2]; gsub(/[[:space:]]/, "", k); gsub(/[[:space:]]/, "", v)
      if ((k in m) || (v in seen)) { bad = 1; next }
      m[k] = v; seen[v] = 1
    }
    END {
      if (bad) { print "malformed or duplicate boxes: line"; exit 2 }
      n = split(want, w, ","); s = ""
      for (i = 1; i <= n; i++) {
        if (w[i] ~ /^box-hidden-/) { if (!(w[i] in m)) { print w[i]; exit 3 } w[i] = m[w[i]] }
        s = s (i > 1 ? "," : "") w[i]
      }
      print s
    }
  ' "$f")" || { do_log "FATAL the private overlay's boxes: section does not resolve the cnf trust list: $out ($f)" >&2; return 1; }
  printf '%s\n' "$out"
}

# _spl_auth_replica_trust_run <op> <tenant> <by> <source> <replicas csv> <box> <kind>:
# run op's SQL against SPL_PROXY_DSN; a refusal is judged by its marker.
_spl_auth_replica_trust_run() {
  local out rc=0 mark boxes="$4${5:+,$5}"
  out="$(_spl_auth_replica_trust_sql "$1" |
    spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 \
      -v tenant="$2" -v by="$3" -v source="$4" -v boxes="$boxes" -v box="$6" -v kind="$7" 2>&1)" || rc=$?
  if mark="$(spl_psql_mark "$out" refuse-unpinned)"; then
    do_log "FATAL no live pin of $mark in $2: nothing trusted (join the box first)"
  elif mark="$(spl_psql_mark "$out" refuse-source-taken)"; then
    do_log "FATAL $mark is $2's live source: revoke it first; nothing trusted"
  elif ((rc != 0)); then
    do_log "FATAL auth replica $1 in $2 failed: $out"
  elif [[ "$1" == revoke ]] && ! grep -q '^revoked | ' <<<"$out"; then
    do_log "FATAL $6 holds no live trust in $2: nothing revoked"
  else
    [[ "$1" == trust ]] && ! grep -q '^trusted | ' <<<"$out" && out="nothing to change: every desk is trusted in its role"
    do_log "OK auth replica $1 in $2 ($GCP_ACCOUNT):"
    printf '%s\n' "$out"
    return 0
  fi
  return 1
}

# _spl_auth_replica_trust_sql <op>: the one-transaction script of op. A
# refusal ROLLBACKs, prints "refuse-<why> | <value>" and quits; trust prints
# "trusted | <box> | <role>", revoke "revoked | <box>", list "box | ..." and
# "copy | ..." rows (no ciphertext column is read).
_spl_auth_replica_trust_sql() {
  case "$1" in
    trust) cat <<'SQL'
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
SELECT coalesce(string_agg(b, ','), '') AS missing
  FROM unnest(string_to_array(:'boxes', ',')) AS b
 WHERE NOT EXISTS (SELECT 1 FROM pins p WHERE p.tenant_id = :'tenant' AND p.box_id = b AND p.revoked_at IS NULL) \gset
SELECT (:'missing' = '')::int AS pinned \gset
\if :pinned
\else
ROLLBACK;
SELECT format('refuse-unpinned | %s', :'missing');
\quit
\endif
SELECT coalesce(string_agg(box_id, ','), '') AS other FROM auth_replica_boxes
 WHERE tenant_id = :'tenant' AND role = 'source' AND revoked_at IS NULL AND box_id <> :'source' \gset
SELECT (:'other' = '')::int AS free \gset
\if :free
\else
ROLLBACK;
SELECT format('refuse-source-taken | %s', :'other');
\quit
\endif
WITH want AS (
  SELECT b AS box_id, CASE WHEN b = :'source' THEN 'source' ELSE 'replica' END AS role
    FROM unnest(string_to_array(:'boxes', ',')) AS b
), up AS (
  INSERT INTO auth_replica_boxes (tenant_id, box_id, role, trusted_by, trusted_at)
  SELECT :'tenant', box_id, role, :'by', now() FROM want
  ON CONFLICT (tenant_id, box_id) DO UPDATE
     SET role = EXCLUDED.role, trusted_by = EXCLUDED.trusted_by, trusted_at = EXCLUDED.trusted_at,
         revoked_by = NULL, revoked_at = NULL
   WHERE auth_replica_boxes.revoked_at IS NOT NULL OR auth_replica_boxes.role <> EXCLUDED.role
  RETURNING box_id, role
), au AS (
  INSERT INTO auth_replica_audit (tenant_id, kind, box_id, op, actor, result)
  SELECT :'tenant', :'kind', box_id, 'trust', :'by', role FROM up
  RETURNING box_id, result
)
SELECT format('trusted | %s | %s', box_id, result) FROM au ORDER BY box_id;
COMMIT;
SQL
    ;;
    revoke) cat <<'SQL'
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
WITH r AS (
  UPDATE auth_replica_boxes SET revoked_by = :'by', revoked_at = now()
   WHERE tenant_id = :'tenant' AND box_id = :'box' AND revoked_at IS NULL
  RETURNING box_id
), au AS (
  INSERT INTO auth_replica_audit (tenant_id, kind, box_id, op, actor, result)
  SELECT :'tenant', :'kind', box_id, 'revoke', :'by', 'ok' FROM r
  RETURNING box_id
)
SELECT format('revoked | %s', box_id) FROM au;
COMMIT;
SQL
    ;;
    list) _spl_auth_replica_trust_sql_list ;;
  esac
}

# _spl_auth_replica_trust_sql_list: the read-only script of op list (the
# trusted boxes and the sealed copies, never a credential byte).
_spl_auth_replica_trust_sql_list() {
  cat <<'SQL'
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
SELECT format('box | %s | %s | trusted by %s at %s | %s', box_id, role, trusted_by,
              to_char(trusted_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
              CASE WHEN revoked_at IS NULL THEN 'live' ELSE 'revoked by ' || revoked_by END)
  FROM auth_replica_boxes WHERE tenant_id = :'tenant' ORDER BY box_id;
SELECT format('copy | %s | %s | expires %s | published by %s at %s | sealed to %s', kind, account_label,
              to_char(expires_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), published_by,
              to_char(published_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), cardinality(recipients))
  FROM auth_replica_blobs WHERE tenant_id = :'tenant' ORDER BY kind;
COMMIT;
SQL
}
