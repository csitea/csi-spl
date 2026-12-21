-- 0409_netvisor_agent_read.sql - every agent of the Netvisor workspace READS
-- its Netvisor figures too; only the Netvisor owner still writes them (spec
-- 125 1.4, C7, C8 and D1 as rewritten, SPL-8827; owner HUM-10, csitea topic
-- 2405a5ac, msg fd8ed4f5: "no no all of the agents should be able to see
-- everything", msg 56039a86: "overrule my previous msg", poll d5579d1b
-- answer c3ddb331: A, "Agents see everything" overrules msg 91a1bc9a,
-- "agents never see the figures"). Forward-only, idempotent: a second apply
-- changes nothing. 0255, 0257, 0258 and 0260 are not edited; 0260's
-- netvisor_person_seat() stays as it is, unused by any policy after this.
--
-- rdb 0260's RESTRICTIVE member_read (FOR SELECT) is recreated on the four
-- tables with netvisor_reader_seat() in place of netvisor_person_seat():
--
--   a member seat  a live membership of app.human_id in app.tenant_id (as
--                  0260: not disabled, not past access_until, its human not
--                  disabled and not technical, not a channel guest) with at
--                  least one role that is not time_accountant: a pure_agent
--                  seat now reads (0260 refused it).
--   a box seat     app.netvisor_box names a box that holds at least one
--                  agent seat (rdb 0107 agent_seats) in app.tenant_id. Only
--                  store inNetvisorAgent sets app.netvisor_box, after the
--                  hub proved the box's upload token for that workspace.
--
-- Still refused: a time accountant, a channel guest, a technical human (an
-- act-as clone), a suspended seat, another workspace's human or box (tenant
-- scope), a box with no agent seat in the workspace, the tenant alone and
-- the operator scope (no operator_scope policy, as 0255). The write policies
-- (0260's owner_insert / owner_update / owner_delete) are untouched: an
-- agent box sets no app.human_id, so it writes nothing. On the three data
-- tables a row still passes only when it is filed under the workspace's
-- CURRENT owner (0260's EXISTS).
--
-- Live-data safety: as 0260, catalog-only, ACCESS EXCLUSIVE until COMMIT,
-- hence lock_timeout; no row is rewritten. The old hub keeps working: it
-- reads as the owner or a person, both of whom this policy still passes.
-- DEPLOY ORDER: wf 20 applies this before the hub whose door lets agents
-- in; that hub on 0260's policies answers an agent 403 (no settings row
-- read), never another workspace's figures. No figure, id or account
-- number here.

SET LOCAL lock_timeout = '5s';

-- A string body records no column dependency (0260's reason); it runs as
-- the caller, so tenant_memberships' and agent_seats' own RLS still apply.
CREATE OR REPLACE FUNCTION public.netvisor_reader_seat()
    RETURNS boolean
    LANGUAGE sql STABLE COST 1
    SET search_path = pg_catalog, public, pg_temp
AS $fn$
    SELECT EXISTS (SELECT 1 FROM public.tenant_memberships m JOIN public.humans h ON h.human_id = m.human_id
        WHERE m.tenant_id = NULLIF(current_setting('app.tenant_id', true), '')
          AND m.human_id = NULLIF(current_setting('app.human_id', true), '')
          AND m.disabled_at IS NULL AND h.disabled_at IS NULL AND NOT h.technical
          AND (m.access_until IS NULL OR m.access_until > now())
          AND m.role <> 'channel_guest'
          AND EXISTS (SELECT 1 FROM (SELECT m.role UNION ALL SELECT x.role_id FROM public.tenant_member_roles x
                                     WHERE x.tenant_id = m.tenant_id AND x.human_id = m.human_id) AS r (role)
                      WHERE r.role <> 'time_accountant'))
        OR EXISTS (SELECT 1 FROM public.agent_seats s
            WHERE s.tenant_id = NULLIF(current_setting('app.tenant_id', true), '')
              AND s.box_id = NULLIF(current_setting('app.netvisor_box', true), ''))
$fn$;

DO $$
DECLARE
    t             text;
    owner         text;
    current_owner text;
    reader        text := 'netvisor_reader_seat()';
BEGIN
    FOREACH t IN ARRAY ARRAY['netvisor_settings', 'netvisor_snapshots', 'netvisor_forecast_items',
                             'netvisor_card_cost_lines'] LOOP
        current_owner := format($c$EXISTS (SELECT 1 FROM netvisor_settings s WHERE s.tenant_id = %1$I.tenant_id
                                 AND s.owner_human_id = %1$I.owner_human_id)$c$, t);
        IF t = 'netvisor_settings' THEN
            owner := $c$(owner_human_id = NULLIF(current_setting('app.human_id', true), '')
                     OR current_setting('app.rls_scope', true) = 'netvisor_ingest')$c$;
        ELSE
            owner := format($c$(owner_human_id = NULLIF(current_setting('app.human_id', true), '') AND %s)$c$, current_owner);
        END IF;
        EXECUTE format('DROP POLICY IF EXISTS member_read ON %I', t);
        IF t = 'netvisor_settings' THEN
            EXECUTE format('CREATE POLICY member_read ON %1$I AS RESTRICTIVE FOR SELECT USING (%2$s OR %3$s)', t, owner, reader);
        ELSE
            EXECUTE format('CREATE POLICY member_read ON %1$I AS RESTRICTIVE FOR SELECT USING (%2$s OR (%3$s AND %4$s))',
                           t, owner, reader, current_owner);
        END IF;
    END LOOP;
END
$$;
