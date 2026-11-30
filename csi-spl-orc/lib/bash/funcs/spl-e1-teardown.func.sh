#!/bin/bash
# spl-e1-teardown.func.sh: the teardown of do_spl_workspace_ready_e2e (spec 158 row E1).

# spl_e1_teardown <state>: the run's workspace goes, then its host (wf 40) and
# its overlay line (spl_private_overlay_drop, SPL-7243: only once trunk AND the
# reserve cron's checkout no longer name the placeholder). Only the run's own slug (rdy-<8 hex>)
# is ever touched.
spl_e1_teardown() {
  local st="$1" slug tok mapped
  slug="$(sed -n 's/^slug=//p' "$st/run.env")"
  [[ "$slug" =~ ^rdy-[0-9a-f]{8}$ ]] || { do_log "FATAL teardown: $st/run.env holds no E1 slug"; return 1; }
  tok="$(spl_private_token "$slug")" || return 1
  mapped=0; spl_e1_cnf_names "$tok" && mapped=1
  spl_via_proxy _spl_e1_delete_sql "$slug" "$mapped" >/dev/null 2>&1 ||
    { do_log "FATAL teardown: the workspace delete failed (its output withheld)"; return 1; }
  do_log "OK teardown: the workspace row is deleted (host mapped on trunk: $mapped)"
  if (( mapped )); then
    spl_e1_wait_removed "$st" "$slug" "$tok" ||
      { do_log "WARN teardown: wf 40 has not removed the host yet; resume: ENV=dev SPL_PRIVATE_MASTER_BOX=$SPL_PRIVATE_MASTER_BOX E1_CMD=teardown E1_RUN_ID=$(basename "$st") DRY_RUN=0 ./run -a do_spl_workspace_ready_e2e"; return 1; }
  fi
  [[ "$tok" != "$slug" ]] || { do_log "OK teardown: no overlay line to drop"; return 0; }
  spl_private_overlay_drop "$tok" "$slug" || return 1
}

# spl_e1_cnf_names <placeholder>: trunk's dev cnf maps it (env.dns.mapped_tenants)
spl_e1_cnf_names() {
  git -C "$APP_PATH" fetch -q origin master 2>/dev/null || do_log "WARN git fetch failed: trunk's cnf read as last fetched"
  git -C "$APP_PATH" show "origin/master:$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.yaml" 2>/dev/null |
    yq -r '.env.dns.mapped_tenants // [] | .[]' | grep -xF "$1" >/dev/null
}

# spl_e1_wait_removed <state> <slug> <placeholder>: the host row is removed and
# trunk's cnf no longer maps the placeholder, within E1_TEARDOWN_WAIT
spl_e1_wait_removed() {
  local end out
  end=$(( $(date +%s) + ${E1_TEARDOWN_WAIT:-3600} ))
  while :; do
    out="$(spl_via_proxy _spl_e1_host_sql "$2" 2>/dev/null | awk '$1 == "host" { print $2 }' | tail -1)"
    [[ "$out" == removed || "$out" == none ]] && ! spl_e1_cnf_names "$3" && { do_log "OK teardown: wf 40 removed the host"; return 0; }
    (( $(date +%s) < end )) || return 1
    sleep "${E1_POLL:-20}"
  done
}

_spl_e1_delete_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" -v mapped="$2" <<'SQL'
BEGIN;
SET LOCAL app.rls_scope = 'operator';
DELETE FROM tenants WHERE tenant_id = :'t';
UPDATE tenant_hosts SET status = 'removed', detail = 'E1 workspace deleted before any address existed', updated_at = now()
 WHERE tenant_id = :'t' AND :'mapped' = '0' AND status IN ('pending', 'failed', 'removing');
COMMIT;
SQL
}

_spl_e1_host_sql() {
  PGOPTIONS='-c default_transaction_read_only=on' spl_pg_env "$SPL_PROXY_DSN" \
    psql -X -q -At -F ' ' -v ON_ERROR_STOP=1 -v t="$1" <<'SQL'
BEGIN TRANSACTION READ ONLY;
SET LOCAL app.rls_scope = 'operator';
SELECT 'host', coalesce((SELECT status FROM tenant_hosts WHERE tenant_id = :'t'), 'none');
ROLLBACK;
SQL
}
