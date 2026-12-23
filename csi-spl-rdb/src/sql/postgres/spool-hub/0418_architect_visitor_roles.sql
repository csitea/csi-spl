-- 0418_architect_visitor_roles.sql - two system roles an admin can give a
-- member, architect and visitor, and the RESTRICTIVE policies that refuse a
-- visitor's writes in the database (specs/025 section 14, SPL-9220; owner
-- HUM-10, csitea 9f73e7c9 msgs 2dcc2ec4, 7068a34d, b7d7aab8; t1 msg a87d03c6
-- = poll 856df542 answer A). Forward-only, additive.
--
--   architect  developer's grants plus docs.namespaces, issues.prioritise and
--              results.accept (developer holds the last two already). Written
--              out as a copy of developer's rows, as 0039 did.
--   visitor    topics.read and docs.read, nothing else. A member like any
--              other: not demo_user (specs/077) nor channel_guest (specs/121),
--              and not exclusive: next to another role the union holds.
--
-- read_only_member (tenant, human, permission) is true when the human holds
-- visitor in the tenant and no role of its set grants the permission there,
-- tenant_role_grants (0223) included. Anybody who does not hold visitor is
-- false, so no existing role changes. It runs as the caller, so the RBAC
-- tables' own RLS applies.
--
-- The policy read_only_member, FOR INSERT, on every row that names its author:
--   messages (from_id), message_reactions (actor)            notes.send
--   message_revisions (edited_by), revision 2 and up         notes.send
--   channels (created_by)                                    channels.manage
--   issues (created_by)                                      issues.create
--   workspace_doc (created_by)                               docs.write
--   workspace_doc_version (actor), every kind but baseline   docs.write
-- Not refused, because the row records an older author and not the writer:
-- revision 1 (the original author) and a baseline version (the document's
-- creator), both written by somebody else's edit; a copied message
-- (copied_from, 0250); and the operator scope (channel move and copy).
-- FOR INSERT only: no read, UPDATE or DELETE plan changes. A row does not say
-- who updates or deletes it, so those stay the hub's check.
--
-- Live-data safety: two roles and their grants; CREATE POLICY is catalog-only
-- but holds ACCESS EXCLUSIVE until COMMIT, hence lock_timeout. No member gets
-- a role here. The rows MUST equal internal/rbac Defaults (store
-- TestRBACSeedMatchesDefaults). DEPLOY ORDER: apply BEFORE the hub that
-- bundles this file (spec 072 A45). No personal data, no secret.

SET LOCAL lock_timeout = '5s';

INSERT INTO rbac_roles (role_id, tenant_owner, description) VALUES
    ('architect', false, 'developer plus document namespaces, issue priorities and accepting results (specs/025 14)'),
    ('visitor',   false, 'a member who only reads topics and documents (specs/025 14)');

INSERT INTO rbac_role_permissions (role_id, permission_id)
SELECT 'architect', permission_id FROM rbac_role_permissions WHERE role_id = 'developer'
UNION
SELECT 'architect', unnest(ARRAY['docs.namespaces', 'issues.prioritise', 'results.accept']);

INSERT INTO rbac_role_permissions (role_id, permission_id) VALUES
    ('visitor', 'topics.read'),
    ('visitor', 'docs.read');

CREATE FUNCTION public.read_only_member(p_tenant text, p_human text, p_permission text)
    RETURNS boolean
    LANGUAGE sql STABLE
    SET search_path = pg_catalog, public, pg_temp
AS $fn$
    SELECT EXISTS (SELECT 1 FROM public.tenant_member_roles v
            WHERE v.tenant_id = p_tenant AND v.human_id = p_human AND v.role_id = 'visitor')
       AND NOT EXISTS (SELECT 1 FROM public.tenant_member_roles r
            WHERE r.tenant_id = p_tenant AND r.human_id = p_human
              AND COALESCE(
                    (SELECT g.granted FROM public.tenant_role_grants g
                      WHERE g.tenant_id = p_tenant AND g.role_id = r.role_id AND g.permission_id = p_permission),
                    EXISTS (SELECT 1 FROM public.rbac_role_permissions p
                      WHERE p.role_id = r.role_id AND p.permission_id = p_permission)))
$fn$;

DO $$
DECLARE
    t      text;
    author text;
    perm   text;
    older  text;
BEGIN
    FOR t, author, perm, older IN VALUES
        ('messages',              'from_id',    'notes.send',      'copied_from IS NOT NULL'),
        ('message_reactions',     'actor',      'notes.send',      'false'),
        ('message_revisions',     'edited_by',  'notes.send',      'revision = 1'),
        ('channels',              'created_by', 'channels.manage', 'false'),
        ('issues',                'created_by', 'issues.create',   'false'),
        ('workspace_doc',         'created_by', 'docs.write',      'false'),
        ('workspace_doc_version', 'actor',      'docs.write',      'kind = ''baseline''')
    LOOP
        -- CASE keeps the order: an agent's row never calls the function.
        EXECUTE format($p$CREATE POLICY read_only_member ON %1$I AS RESTRICTIVE FOR INSERT
            WITH CHECK (CASE WHEN %2$I NOT LIKE 'HUM-%%' OR %4$s
                               OR current_setting('app.rls_scope', true) IS NOT DISTINCT FROM 'operator' THEN true
                             ELSE NOT public.read_only_member(tenant_id, %2$I, %3$L) END)$p$, t, author, perm, older);
    END LOOP;
END
$$;
