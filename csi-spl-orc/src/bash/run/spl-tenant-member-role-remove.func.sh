#!/bin/bash
#------------------------------------------------------------------------------
# @description REMOVE one extra role from a tenant member's role set in a cloud
# @description env's hub DB (025 §10.2, rdb 0201 tenant_member_roles): the
# @description inverse of do_spl_tenant_member_role_add. It deletes exactly
# @description one tenant_member_roles row and never writes tenant_memberships
# @description (the PRIMARY role). Refused, and the transaction rolled back:
# @description a non-member, the member's primary role (change the primary
# @description with do_spl_tenant_member_role), a role the member does not
# @description hold, and a delete of any count other than one row. Through
# @description the Cloud SQL proxy as the env's project service account;
# @description values travel as psql variables (:'var', quoted by psql),
# @description never spliced into the SQL. Prints the role set read back.
# @description DRY_RUN=1 (default): print the row it would delete, call no cloud.
# @description This is the OPERATOR path: it is outside the hub's RBAC checks.
# @param ENV (required) - dev or prd
# @param TENANT_ID (required) - the tenant slug
# @param HUMAN_ID (required) - e.g. HUM-4 (a member)
# @param MEMBER_ROLE (required) - the role id to remove (biz_owner|
# @param   product_owner|admin|developer|tester|pure_agent|biz_customer|
# @param   regular_user|architect|visitor; legacy owner|member map)
# @param DRY_RUN (optional) - 1 (default) or 0
# @example ENV=dev TENANT_ID=example-ws HUMAN_ID=HUM-4 MEMBER_ROLE=biz_owner DRY_RUN=0 ./run -a do_spl_tenant_member_role_remove
#------------------------------------------------------------------------------
do_spl_tenant_member_role_remove() {
  do_require_bin yq psql || return 1
  do_spl_cloud_cnf || return 1
  local tenant="${TENANT_ID:-}" human="${HUMAN_ID:-}" role dry=1
  spl_require_tenant_slug "$tenant" || return 1
  [[ "$human" =~ ^[A-Z]+-[0-9]+$ ]] || { do_log "FATAL HUMAN_ID must look like HUM-4, got: '$human'"; return 1; }
  role="$(spl_role_id "${MEMBER_ROLE:-}")" || { do_log "FATAL MEMBER_ROLE must be a role id ($SPL_ROLE_IDS), got: '${MEMBER_ROLE:-}'"; return 1; }
  if spl_dry_run; then :; else local drc=$?; [[ $drc -eq 1 ]] || return 1; dry=0; fi
  if (( dry )); then
    do_log "OK DRY_RUN would delete the one tenant_member_roles row ($tenant, $human, $role) on $SPL_SQL_CONN (refused if $role is the primary or not held; primary role kept). Re-run with DRY_RUN=0."
    return 0
  fi
  do_gcp_pin_account "$SPL_CNF" || return 1
  do_gcp_require_live_account "$GCP_ACCOUNT" || return 1
  spl_via_proxy _spl_tenant_member_role_remove_run "$tenant" "$human" "$role"
}

# _spl_tenant_member_role_remove_sql: the one transaction, on stdin of psql.
# Output lines: 'refuse-not-member | ...', 'refuse-primary | ...',
# 'refuse-not-held | ...', 'refuse-count | <n> | ...', or 'removed | ...'
# and then 'set | tenant | human | primary | roles'. Every refusal rolls back.
_spl_tenant_member_role_remove_sql() {
  cat <<'SQL'
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
SELECT coalesce((SELECT role FROM tenant_memberships
                  WHERE tenant_id = :'tenant' AND human_id = :'human'), '') AS prim \gset
SELECT :'prim' = '' AS not_member, :'prim' = :'role' AS is_primary,
       (SELECT count(*) FROM tenant_member_roles
         WHERE tenant_id = :'tenant' AND human_id = :'human' AND role_id = :'role') = 1 AS held \gset
\if :not_member
SELECT format('refuse-not-member | %s | %s', :'tenant', :'human');
ROLLBACK;
\elif :is_primary
SELECT format('refuse-primary | %s | %s | %s', :'tenant', :'human', :'role');
ROLLBACK;
\elif :held
WITH d AS (
  DELETE FROM tenant_member_roles
   WHERE tenant_id = :'tenant' AND human_id = :'human' AND role_id = :'role'
  RETURNING role_id)
SELECT count(*) AS n, count(*) = 1 AS one FROM d \gset
\if :one
SELECT format('removed | %s | %s | %s', :'tenant', :'human', :'role');
SELECT format('set | %s | %s | %s | %s', m.tenant_id, m.human_id, m.role,
              string_agg(r.role_id, ',' ORDER BY r.role_id))
  FROM tenant_memberships m
  JOIN tenant_member_roles r ON r.tenant_id = m.tenant_id AND r.human_id = m.human_id
 WHERE m.tenant_id = :'tenant' AND m.human_id = :'human'
 GROUP BY m.tenant_id, m.human_id, m.role;
COMMIT;
\else
SELECT format('refuse-count | %s | %s | %s | %s', :'n', :'tenant', :'human', :'role');
ROLLBACK;
\endif
\else
SELECT format('refuse-not-held | %s | %s | %s', :'tenant', :'human', :'role');
ROLLBACK;
\endif
SQL
}

# _spl_tenant_member_role_remove_run <tenant> <human> <role>: runs the SQL,
# maps each refusal to a FATAL, checks the read-back no longer holds <role>.
_spl_tenant_member_role_remove_run() {
  local out set
  out="$(_spl_tenant_member_role_remove_sql | spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 \
    -v tenant="$1" -v human="$2" -v role="$3")" || { do_log "FATAL removing $3 from $2 in $1 failed: $out"; return 1; }
  case "$out" in
    *'refuse-not-member | '*) do_log "FATAL $2 is not a member of $1: nothing changed"; return 1 ;;
    *'refuse-primary | '*) do_log "FATAL $3 is the primary role of $2 in $1: change it with do_spl_tenant_member_role, nothing changed"; return 1 ;;
    *'refuse-not-held | '*) do_log "FATAL $2 does not hold $3 in $1: nothing changed"; return 1 ;;
    *'refuse-count | '*) do_log "FATAL the delete of $3 from $2 in $1 did not touch exactly one row, rolled back: $out"; return 1 ;;
  esac
  grep -q '^removed | ' <<<"$out" || { do_log "FATAL no removed line for $3 of $2 in $1: $out"; return 1; }
  set="$(grep '^set | ' <<<"$out")"
  [[ -n "$set" ]] || { do_log "FATAL no role set read back for $2 in $1: $out"; return 1; }
  [[ ",${set##* | }," != *",$3,"* ]] || { do_log "FATAL $3 is still in the role set of $2 in $1 after the delete: $set"; return 1; }
  do_log "OK $1 member $2 no longer holds $3 ($GCP_ACCOUNT): $set"
}
