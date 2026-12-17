-- 0398_system_tenant_admin_door.sql - open the reserved `system` tenant (the
-- repository docs, rdb 0191) to sign-in by its admins (SPL-8295; owner HUM-10
-- 2026-12-17: "Open the system workspace for sign-ins, but ONLY people with
-- the admin role, I MUST BE ABLE TO DIRECTLY MODIFY THE PROMPTS THERE").
-- Forward-only.
--
--   tenants 'system'     suspended_at cleared: its doors no longer answer
--                        403 workspace_suspended. Who gets in is decided in
--                        the hub's code, not here: a seat of `system` that
--                        does not hold the admin role is no membership
--                        (store.SystemFenced: memberRead, the memberships
--                        list, admission), an act-as clone is fenced in the
--                        hub's access(), no invite, demo seat or bootstrap
--                        admits to it, and no agent token works in it. Seats
--                        are made by the operator (do_spl_tenant_member_add).
--   tenant_hosts 'system'
--                        queued again (0191 dropped it), so the tenant host
--                        reconcile (do_spl_tenant_host_reconcile) serves
--                        system.<fqdn>, the host its WUI page lives on.
--
-- Unchanged: the <doc table>_select_repo policies (every workspace still reads
-- system rows) and the write policies (only the `system` tenant scope and the
-- operator scope write them; another workspace's session still cannot). The
-- tenant keeps no channels, and the all-tenant sweeps, fleet enrolment and
-- the operator workspace list still leave it out (store.SystemTenant).
--
-- Only the reserved row (0191's root_pubkey) is opened; a `system` row that
-- 0191 did not make is left as it is.
-- DEPLOY ORDER: hub first. A hub older than SPL-8295 has no admin fence: a
-- member of any role would get in, and with SPOOL_HUB_AUTH_BOOTSTRAP_OWNER on
-- (dev) the first sign-in of an empty tenant becomes its owner. So: deploy
-- the hub of this commit, seat the admin (do_spl_tenant_member_add), then run
-- this file (do_spl_db_bootstrap), dev first.

SELECT set_config('app.rls_scope', 'operator', true);

UPDATE tenants SET suspended_at = NULL
 WHERE tenant_id = 'system'
   AND root_pubkey = sha256(convert_to('spool-hub system tenant: repository docs, no private key', 'UTF8'));

INSERT INTO tenant_hosts (tenant_id)
SELECT tenant_id FROM tenants
 WHERE tenant_id = 'system'
   AND root_pubkey = sha256(convert_to('spool-hub system tenant: repository docs, no private key', 'UTF8'))
ON CONFLICT (tenant_id) DO UPDATE
    SET status = 'pending', detail = '', requested_at = now(), updated_at = now()
    WHERE tenant_hosts.status IN ('removing', 'removed', 'failed');
