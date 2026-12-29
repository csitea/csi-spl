#!/bin/bash
#------------------------------------------------------------------------------
# spec 203 row B10: the two statements do_spl_workspace_offsite_scrub runs on
# workspace_deletion_journal, inside spl_via_proxy. A library, not an action;
# spl-workspace-offsite-scrub-pg.tst.sh runs them on a real Postgres.
#------------------------------------------------------------------------------

# _spl_wos_due: one JSON line per due row, oldest first, then wos-end. A
# workspace made again and deleted again has two rows: the older one waits
# until the newer one is due too, both have the same place in the bucket.
_spl_wos_due() {
  _spl_wos_sql <<'SQL'
SELECT json_build_object('id', j.deletion_id, 'ws', j.tenant_id, 'live', EXISTS (SELECT 1 FROM tenants t WHERE t.tenant_id = j.tenant_id))
  FROM workspace_deletion_journal j
 WHERE j.env = :'env' AND j.offsite_scrubbed_at IS NULL AND j.offsite_scrub_due_at <= now()
   AND NOT EXISTS (SELECT 1 FROM workspace_deletion_journal n
                    WHERE n.tenant_id = j.tenant_id AND n.env = j.env AND n.deletion_id <> j.deletion_id
                      AND n.offsite_scrub_due_at > now())
 ORDER BY j.offsite_scrub_due_at, j.deletion_id;
SELECT 'wos-end';
SQL
}

# _spl_wos_mark <id>: prints the id once the row is marked, by this run or by
# one on another box
_spl_wos_mark() {
  _spl_wos_sql -v id="$1" <<'SQL'
UPDATE workspace_deletion_journal SET offsite_scrubbed_at = COALESCE(offsite_scrubbed_at, now())
 WHERE deletion_id = :'id'::uuid AND env = :'env' RETURNING deletion_id;
SQL
}

# _spl_wos_sql [psql args]: the SQL on stdin in one operator transaction
_spl_wos_sql() {
  { echo "BEGIN; SET LOCAL app.rls_scope = 'operator';"; cat; echo "COMMIT;"; } |
    spl_pg_env "$SPL_PROXY_DSN" psql -X -q -At -v ON_ERROR_STOP=1 -v env="$ENV" "$@"
}
