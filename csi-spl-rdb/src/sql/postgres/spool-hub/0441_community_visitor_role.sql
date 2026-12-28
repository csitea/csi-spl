-- 0441_community_visitor_role.sql - the community_visitor role (specs/215
-- section 4.1, FR-01, build row L1; SPL-9036). Forward-only, additive.
--
-- Owner HUM-10, csitea 438266c1 msg 34eb4307: "EVERYONE from the internet
-- should be able to login to the spool-hub repo as a visitor".
--
-- 1. The role community_visitor: topics.read, notes.send and docs.read,
--    nothing else. No agents.*, files.write, channels.*, issues.* or members.*.
--    It is not the member role "visitor" of SPL-9220, which an admin grants.
-- 2. It is EXCLUSIVE, as demo_user and channel_guest (0201 trigger 2): a role
--    set or an invite holding it holds nothing else. The function below is
--    0201's with the third id; its two triggers stay as they are.
--
-- NOBODY GETS THE ROLE HERE, and no member route of the hub offers or grants
-- it (hub memberRoles). The gate that closes the hub's routes to its holder is
-- a later change of the same row: seat no one before it.
--
-- Live-data safety: four seed rows and one CREATE OR REPLACE FUNCTION; no
-- table is altered or scanned. The rows MUST equal internal/rbac Defaults
-- (store TestRBACSeedMatchesDefaults). DEPLOY ORDER: apply BEFORE the hub that
-- bundles this file (spec 072 A45). No personal data, no secret.

SET LOCAL lock_timeout = '5s';

INSERT INTO rbac_roles (role_id, tenant_owner, description) VALUES
    ('community_visitor', false, 'a community visitor from the Internet: read and post in open channels, read listed docs (specs/215)');

INSERT INTO rbac_role_permissions (role_id, permission_id) VALUES
    ('community_visitor', 'topics.read'),
    ('community_visitor', 'notes.send'),
    ('community_visitor', 'docs.read');

CREATE OR REPLACE FUNCTION tenant_member_roles_exclusive() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    excl text[] := ARRAY['demo_user', 'channel_guest', 'community_visitor'];
    clash boolean;
BEGIN
    IF TG_TABLE_NAME = 'tenant_member_roles' THEN
        SELECT EXISTS (SELECT 1 FROM tenant_member_roles x
            WHERE x.tenant_id = NEW.tenant_id AND x.human_id = NEW.human_id AND x.role_id <> NEW.role_id
              AND (NEW.role_id = ANY (excl) OR x.role_id = ANY (excl))) INTO clash;
    ELSE
        SELECT EXISTS (SELECT 1 FROM tenant_invite_roles x
            WHERE x.tenant_id = NEW.tenant_id AND x.email = NEW.email AND x.role_id <> NEW.role_id
              AND (NEW.role_id = ANY (excl) OR x.role_id = ANY (excl))) INTO clash;
    END IF;
    IF clash THEN
        RAISE EXCEPTION 'role % cannot share a role set with demo_user, channel_guest or community_visitor', NEW.role_id
            USING ERRCODE = '23514', CONSTRAINT = 'tenant_member_roles_exclusive';
    END IF;
    RETURN NEW;
END
$$;
