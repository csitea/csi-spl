-- 0405_saved_views.sql - a person's (or a box's) saved searches, the Views
-- section's Favorites (spec 209 section 4.6, build row R2, SPL-8626; owner
-- HUM-10, t1 3d9033fa). Forward-only, additive.
--
--   saved_views   one row per view: a named saved search (the search line q,
--                 its sort and its kind filter types), filed under ONE owner
--                 in ONE workspace. owner_id is the authenticated caller as
--                 the hub resolves it: a person's human id (HUM-n) or, for an
--                 agent token, its box (box:<box>, Q5 = B). name_key is the
--                 name folded by the hub (search.Fold), unique per owner per
--                 workspace. position is the owner's order of the list.
--
-- RLS, the rdb 0255 shape: the tenant_scope (PERMISSIVE) AND a RESTRICTIVE
-- owner_scope on its own setting app.view_owner, which the store (row A2,
-- inViewOwner) sets transaction-locally from the resolved caller only.
-- RESTRICTIVE is ANDed with tenant_scope; a PERMISSIVE owner policy would be
-- ORed with it and let every member read every member's views. Another
-- member, an admin, another box, a person for a box and a box for a person,
-- a statement with the tenant alone and another workspace read and write 0
-- rows. NO operator_scope policy (the rdb 0174 / 0255 shape): the operator
-- scope and the ops psql read 0 rows. The one other way in is
-- app.rls_scope = 'saved_views_member_gone' (set by removeMemberTx only):
-- it opens USING (read, delete) for the removed member's rows; WITH CHECK
-- keeps the owner rule, so that scope cannot write a row for another owner.
-- A workspace delete cascades through the tenants FK (an RI action is not
-- subject to RLS).
--
-- Grants: none here. The runtime login gets SELECT, INSERT, UPDATE, DELETE
-- from the default privileges of spool-hub-roles/runtime-grants.sql (DML
-- only, no DDL).
--
-- Live-data safety: one new empty table, no row copied. CREATE POLICY holds
-- its table's lock until COMMIT, hence lock_timeout. DEPLOY ORDER: wf 20
-- applies this on dev and prd before the hub that writes the table (row A2)
-- rolls. Runs under the operator RLS scope (spool migrate, rdb 0014). No
-- secret; a view's q is a search line its owner typed. Test:
-- csi-spl-api/src/go/spool-hub-api/internal/store/saved_views_rls_test.go.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS saved_views (
    tenant_id  text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    owner_id   text        NOT NULL CHECK (char_length(owner_id) BETWEEN 1 AND 70),
    view_id    uuid        NOT NULL,
    name       text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    name_key   text        NOT NULL CHECK (char_length(name_key) BETWEEN 1 AND 80),
    q          text        NOT NULL CHECK (char_length(q) BETWEEN 1 AND 1024),
    sort       text        NOT NULL DEFAULT 'newest' CHECK (sort IN ('newest', 'relevance')),
    types      text        NULL CHECK (types IS NULL OR char_length(types) BETWEEN 1 AND 200),
    position   integer     NOT NULL CHECK (position >= 0),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, view_id),
    UNIQUE (tenant_id, owner_id, name_key)
);

CREATE INDEX IF NOT EXISTS saved_views_by_owner
    ON saved_views (tenant_id, owner_id, position);

ALTER TABLE saved_views ENABLE ROW LEVEL SECURITY;
ALTER TABLE saved_views FORCE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tenant_scope ON saved_views;
CREATE POLICY tenant_scope ON saved_views
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));

-- RESTRICTIVE: ANDed with tenant_scope, never ORed (a PERMISSIVE owner
-- policy would be ORed with tenant_scope and let every member read every
-- member's views). The 0255 owner_scope shape, on its own setting.
DROP POLICY IF EXISTS owner_scope ON saved_views;
CREATE POLICY owner_scope ON saved_views AS RESTRICTIVE
    USING (owner_id = NULLIF(current_setting('app.view_owner', true), '')
           OR current_setting('app.rls_scope', true) = 'saved_views_member_gone')
    WITH CHECK (owner_id = NULLIF(current_setting('app.view_owner', true), ''));
