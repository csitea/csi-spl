#!/bin/bash
# spl-e1-teardown.func.sh: the teardown of do_spl_workspace_ready_e2e (spec 158 row E1).

# spl_e1_teardown <state>: the run's workspace goes, then its host (wf 40) and
# its overlay line (spl_private_overlay_drop, SPL-7243: only once trunk AND the
# reserve cron's checkout no longer name the placeholder). Only the run's own
# slug (rdy-<8 hex>) is ever touched. Wf 40 reads only pending, failed and
# removing rows, so the host row is closed as removed here ONLY when no address
# can exist: no placeholder, no ready host seen, and a trunk that was read and
# does not map it. Else it stays removing, wf 40 marks it removed, and the
# overlay line waits for that. A trunk that does not read stops it first.
spl_e1_teardown() {
  local st="$1" slug tok host=keep rc=0
  slug="$(sed -n 's/^slug=//p' "$st/run.env")"
  [[ "$slug" =~ ^rdy-[0-9a-f]{8}$ ]] || { do_log "FATAL teardown: $st/run.env holds no E1 slug"; return 1; }
  # an overlay that does not read would look like "no placeholder"
  spl_private_map >/dev/null || { do_log "FATAL teardown: the private overlay does not read: nothing deleted"; return 1; }
  tok="$(spl_private_token "$slug")" || return 1
  spl_e1_cnf_names "$tok" || rc=$?
  (( rc < 2 )) || { do_log "FATAL teardown: trunk's cnf is unread, the host may be mapped: nothing deleted; $(spl_e1_resume "$(basename "$st")")"; return 1; }
  [[ "$tok" != "$slug" || $rc == 0 ]] || grep -qs '^host	' "$st/seen.tsv" || host=close
  spl_via_proxy _spl_e1_delete_sql "$slug" "$host" >/dev/null 2>&1 ||
    { do_log "FATAL teardown: the workspace delete failed (its output withheld)"; return 1; }
  if [[ "$host" == close ]]; then
    do_log "OK teardown: the workspace row is deleted, its host row closed (no placeholder, never mapped)"
    # the reserve cron may have read the row just before the delete
    tok="$(spl_private_token "$slug")" || return 1
  else
    do_log "OK teardown: the workspace row is deleted, its host row is left to wf 40"
    spl_e1_wait_removed "$slug" "$tok" ||
      { do_log "WARN teardown: wf 40 has not removed the host yet, the overlay line stays; $(spl_e1_resume "$(basename "$st")")"; return 1; }
  fi
  [[ "$tok" != "$slug" ]] || { do_log "OK teardown: no overlay line to drop"; return 0; }
  spl_private_overlay_drop "$tok" "$slug" || return 1
}

# spl_e1_cnf_names <placeholder>: 0 when trunk's dev cnf maps it
# (env.dns.mapped_tenants), 1 when it does not, 2 when that is unknown: the
# fetch or the show failed, or the file has no such list
spl_e1_cnf_names() {
  local cnf list
  git -C "$APP_PATH" fetch -q origin master 2>/dev/null || { do_log "WARN git fetch failed: trunk's cnf unread"; return 2; }
  cnf="$(git -C "$APP_PATH" show "origin/master:$SPL_ORG_APP-cnf/$SPL_ORG_APP/$ENV.env.yaml" 2>/dev/null)" ||
    { do_log "WARN git show failed: trunk's cnf unread"; return 2; }
  yq -e '.env.dns.mapped_tenants | tag == "!!seq"' <<<"$cnf" >/dev/null 2>&1 &&
    list="$(yq -r '.env.dns.mapped_tenants[]' <<<"$cnf" 2>/dev/null)" ||
    { do_log "WARN trunk's cnf holds no env.dns.mapped_tenants list that parses: unread"; return 2; }
  grep -qxF -- "$1" <<<"$list" || return 1
}

# spl_e1_wait_removed <slug> <placeholder>: wf 40 marked the host row removed
# and trunk's cnf, read, does not map the placeholder, within
# E1_TEARDOWN_WAIT. A wf 40 run that was adding the host when the workspace
# went marks it ready over removing, and no run reads a ready row: queued again
spl_e1_wait_removed() {
  local end out rc
  end=$(( $(date +%s) + ${E1_TEARDOWN_WAIT:-3600} ))
  while :; do
    out="$(spl_via_proxy _spl_e1_host_sql "$1" 2>/dev/null | awk '$1 == "host" { print $2 }' | tail -1)"
    if [[ "$out" == removed || "$out" == none ]]; then
      rc=0; spl_e1_cnf_names "$2" || rc=$?
      (( rc != 1 )) || { do_log "OK teardown: wf 40 removed the host"; return 0; }
    elif [[ "$out" == ready ]]; then
      do_log "INFO teardown: the host turned ready after the delete: queued for its removal again"
      spl_via_proxy _spl_e1_delete_sql "$1" keep >/dev/null 2>&1 || do_log "WARN teardown: it was not queued (its output withheld); tried again"
    fi
    (( $(date +%s) < end )) || return 1
    sleep "${E1_POLL:-20}"
  done
}

# _spl_e1_delete_sql <slug> <close|keep>: the row goes (a trigger turns its host
# row removing); close: no address can exist, the host row is closed; keep: a
# host row that reads ready with its workspace gone is queued for wf 40
_spl_e1_delete_sql() {
  spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v t="$1" -v host="$2" <<'SQL'
BEGIN;
SET LOCAL app.rls_scope = 'operator';
DELETE FROM tenants WHERE tenant_id = :'t';
UPDATE tenant_hosts SET status = 'removed', detail = 'E1 workspace deleted before any address existed', updated_at = now()
 WHERE tenant_id = :'t' AND :'host' = 'close' AND status IN ('pending', 'failed', 'removing');
UPDATE tenant_hosts SET status = 'removing', detail = '', updated_at = now()
 WHERE tenant_id = :'t' AND :'host' = 'keep' AND status = 'ready';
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
