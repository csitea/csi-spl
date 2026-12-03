-- 0349_workspace_doc_namespace.sql - Qto namespaces, migration 1 of 2
-- (spec 137 namespaces.md v0.5 section 5.1, build row NS-1a, SPL-7207;
-- owner HUM-10 topic 283e1d2c, poll ed89b7e6 = C: a namespace is a SEPARATE
-- document tree; poll 919d4128 Q1..Q7). Forward-only, additive, safe for the
-- hub pods still running when wf 20 applies it.
--
--   workspace_doc_namespace        one row per namespace of a workspace:
--                                  title, description, URL slug, rules
--                                  (publish / readers / naming), nested by
--                                  parent_id (depth <= 7, <= 100 per
--                                  workspace). Every workspace, and 'system'
--                                  (fs=repo), holds ONE default namespace.
--   workspace_doc_namespace_alias  the permanent old-slug redirects (Q5 = B):
--                                  a retired full path -> its namespace id.
--   workspace_doc.namespace_id,    every document and every tree node belongs
--   workspace_doc_node.namespace_id  to exactly one namespace; the nested set
--                                  (0165) is now one per (tenant, namespace),
--                                  each with its own hidden root at lft 1.
--
-- Old-pod safety (spec 5, R7 W1 and R7-2 W1):
--   - workspace_doc_node_one_root (0165, UNIQUE (tenant_id) WHERE root) STAYS:
--     today's hub creates the root with ON CONFLICT (tenant_id) WHERE kind =
--     'root', and dropping that index refuses every tree write (42P10). Every
--     workspace still has one root, so it agrees with the new per-namespace
--     index. Migration 2 (NS-1b) drops it once NS-2 serves dev and prd.
--   - workspace_doc_ns_compat fills namespace_id on an insert that names
--     none (today's hub), creating the workspace's default namespace when a
--     workspace signed up after this file ran has none yet. It also corrects
--     a namespace of ANOTHER workspace: today's channel move (store
--     channel_move_docs_postgres.go) copies every column of a moved doc but
--     tenant_id into <DST>, so it would carry <SRC>'s namespace_id into
--     <DST> and the new FK would refuse the move. Migration 2 drops it.
-- The per-namespace functions below equal 0165/0192's while every workspace
-- has one namespace, so the old pods' shifts and checks run unchanged.
--
-- Spec deviation, kept narrow: the FKs the spec writes ON DELETE RESTRICT are
-- NO ACTION here (checked at statement end), so a tenant delete, which
-- cascades to the namespaces, docs and nodes in one statement, is not
-- refused by the order the cascades run in. A direct delete of a namespace
-- that still holds a doc, a node or a child is refused all the same.
--
-- Live-data safety: adds two tables, one column per doc table (backfilled to
-- the default namespace), one permission; no lft, rgt, parent_id, counter,
-- item or rev log row changes (the check at the end refuses otherwise).
-- No personal data, no secret.

SET LOCAL lock_timeout = '5s';

-- 1. The permission (Q1 = A), as 0279: a system grant to three roles.
INSERT INTO rbac_permissions (permission_id, description) VALUES
    ('docs.namespaces', 'create, edit, move and delete the workspace''s doc namespaces')
ON CONFLICT DO NOTHING;

INSERT INTO rbac_role_permissions (role_id, permission_id) VALUES
    ('biz_owner', 'docs.namespaces'), ('product_owner', 'docs.namespaces'), ('admin', 'docs.namespaces')
ON CONFLICT DO NOTHING;

-- 2. The two tables (spec 2.1).
CREATE TABLE workspace_doc_namespace (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    parent_id   uuid        NULL,
    slug        text        NOT NULL,
    title       text        NOT NULL CHECK (length(title) BETWEEN 1 AND 500),
    description text        NOT NULL DEFAULT '' CHECK (length(description) <= 1000),
    is_default  boolean     NOT NULL DEFAULT false,
    rules       jsonb       NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(rules) = 'object'),
    created_by  text        NOT NULL DEFAULT '' CHECK (length(created_by) <= 200),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_namespace_tenant_id UNIQUE (tenant_id, id),
    CONSTRAINT workspace_doc_namespace_slug_fmt CHECK (
        slug ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$'),
    CONSTRAINT workspace_doc_namespace_default_shape CHECK (
        NOT is_default OR (parent_id IS NULL AND slug = 'default')),
    CONSTRAINT workspace_doc_namespace_top_reserved CHECK (
        parent_id IS NOT NULL OR is_default
        OR slug NOT IN ('default', 'repo', 'new', 'settings', 'search')),
    CONSTRAINT workspace_doc_namespace_no_self CHECK (parent_id IS DISTINCT FROM id),
    CONSTRAINT workspace_doc_namespace_parent_fk FOREIGN KEY (tenant_id, parent_id)
        REFERENCES workspace_doc_namespace (tenant_id, id)
);
CREATE UNIQUE INDEX workspace_doc_namespace_top_slug
    ON workspace_doc_namespace (tenant_id, slug) WHERE parent_id IS NULL;
CREATE UNIQUE INDEX workspace_doc_namespace_child_slug
    ON workspace_doc_namespace (tenant_id, parent_id, slug) WHERE parent_id IS NOT NULL;
CREATE UNIQUE INDEX workspace_doc_namespace_one_default
    ON workspace_doc_namespace (tenant_id) WHERE is_default;
CREATE INDEX workspace_doc_namespace_parent
    ON workspace_doc_namespace (tenant_id, parent_id, slug);

CREATE TABLE workspace_doc_namespace_alias (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id    text        NOT NULL REFERENCES tenants (tenant_id) ON DELETE CASCADE,
    old_path     text        NOT NULL CHECK (
        old_path ~ '^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(/[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?){0,6}$'),
    namespace_id uuid        NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT workspace_doc_namespace_alias_uniq UNIQUE (tenant_id, old_path),
    CONSTRAINT workspace_doc_namespace_alias_ns_fk FOREIGN KEY (tenant_id, namespace_id)
        REFERENCES workspace_doc_namespace (tenant_id, id) ON DELETE CASCADE
);
CREATE INDEX workspace_doc_namespace_alias_ns
    ON workspace_doc_namespace_alias (tenant_id, namespace_id);

-- RLS in the 0157 shape, and the system tenant's rows readable like its docs
-- (0191).
ALTER TABLE workspace_doc_namespace ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_doc_namespace FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_scope ON workspace_doc_namespace
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
CREATE POLICY operator_scope ON workspace_doc_namespace
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
CREATE POLICY doc_ns_select_repo ON workspace_doc_namespace
    FOR SELECT USING (tenant_id = 'system');

ALTER TABLE workspace_doc_namespace_alias ENABLE ROW LEVEL SECURITY;
ALTER TABLE workspace_doc_namespace_alias FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_scope ON workspace_doc_namespace_alias
    USING (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''))
    WITH CHECK (tenant_id = NULLIF(current_setting('app.tenant_id', true), ''));
CREATE POLICY operator_scope ON workspace_doc_namespace_alias
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');
CREATE POLICY doc_ns_alias_select_repo ON workspace_doc_namespace_alias
    FOR SELECT USING (tenant_id = 'system');

-- The namespace tree at commit (spec 2.2, R7 N4): the workspace's default
-- namespace row FOR UPDATE first, the one lock every structural namespace
-- write takes, so two creates at 99 queue and the second counts 101. Then
-- the walk up from the row (a cycle, or deeper than 7), the height of the
-- subtree it carries (a move may push a descendant past 7), and the cap.
-- A row deleted again in the same transaction has nothing to check.
CREATE FUNCTION workspace_doc_namespace_tree() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    v_cur    uuid;
    v_depth  integer := 1;
    v_height integer;
    v_count  integer;
BEGIN
    PERFORM 1 FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND is_default FOR UPDATE;
    PERFORM 1 FROM workspace_doc_namespace WHERE id = NEW.id;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    SELECT parent_id INTO v_cur FROM workspace_doc_namespace WHERE id = NEW.id;
    WHILE v_cur IS NOT NULL LOOP
        IF v_cur = NEW.id THEN
            RAISE EXCEPTION 'workspace_doc_namespace_cycle: namespace % is its own ancestor', NEW.id
                USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_cycle';
        END IF;
        v_depth := v_depth + 1;
        IF v_depth > 7 THEN
            RAISE EXCEPTION 'workspace_doc_namespace_depth: namespace % is deeper than 7 levels', NEW.id
                USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_depth';
        END IF;
        SELECT parent_id INTO v_cur FROM workspace_doc_namespace
         WHERE tenant_id = NEW.tenant_id AND id = v_cur;
    END LOOP;
    WITH RECURSIVE sub (id, h) AS (
        SELECT NEW.id, 1
        UNION ALL
        SELECT c.id, sub.h + 1 FROM workspace_doc_namespace c JOIN sub ON c.parent_id = sub.id
         WHERE c.tenant_id = NEW.tenant_id AND sub.h <= 7)
    SELECT max(h) INTO v_height FROM sub;
    IF v_depth + v_height - 1 > 7 THEN
        RAISE EXCEPTION 'workspace_doc_namespace_depth: namespace % at level % carries % level(s), deeper than 7',
            NEW.id, v_depth, v_height
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_depth';
    END IF;
    SELECT count(*) INTO v_count FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id;
    IF v_count > 100 THEN
        RAISE EXCEPTION 'workspace_doc_namespace_cap: workspace % holds % namespaces, at most 100', NEW.tenant_id, v_count
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_cap';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER workspace_doc_namespace_tree
    AFTER INSERT OR UPDATE OF parent_id ON workspace_doc_namespace
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_namespace_tree();

-- The default namespace stays (spec 2.1): no delete, no new parent, slug or
-- default flag; its title, description and rules may change. A tenant
-- delete's cascade (the FK's RI trigger runs it, pg_trigger_depth() > 1,
-- 0171) takes it.
CREATE FUNCTION workspace_doc_namespace_default_fixed() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.is_default AND pg_trigger_depth() <= 1 THEN
            RAISE EXCEPTION 'workspace_doc_namespace_default: the default namespace of % cannot be deleted', OLD.tenant_id
                USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_default';
        END IF;
        RETURN OLD;
    END IF;
    IF NEW.is_default IS DISTINCT FROM OLD.is_default
       OR (OLD.is_default AND (NEW.parent_id IS DISTINCT FROM OLD.parent_id OR NEW.slug IS DISTINCT FROM OLD.slug)) THEN
        RAISE EXCEPTION 'workspace_doc_namespace_default: namespace % of % keeps its default flag, and a default its slug and place',
            OLD.id, OLD.tenant_id
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_namespace_default';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workspace_doc_namespace_default_fixed
    BEFORE UPDATE OR DELETE ON workspace_doc_namespace
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_namespace_default_fixed();

-- 3. Every existing workspace, and 'system', gets its default namespace.
INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default)
SELECT tenant_id, 'default', CASE WHEN tenant_id = 'system' THEN 'Repository docs' ELSE 'Default' END, '', true
  FROM tenants
ON CONFLICT DO NOTHING;

-- 4 + 5. The column, backfilled to the default namespace.
ALTER TABLE workspace_doc ADD COLUMN IF NOT EXISTS namespace_id uuid NULL;
ALTER TABLE workspace_doc_node ADD COLUMN IF NOT EXISTS namespace_id uuid NULL;

UPDATE workspace_doc d SET namespace_id = n.id
  FROM workspace_doc_namespace n
 WHERE n.tenant_id = d.tenant_id AND n.is_default AND d.namespace_id IS NULL;
-- The column is new, so this UPDATE moves no bound; the nested-set check
-- (0165, AFTER UPDATE OF lft, rgt, parent_id) does not fire for it.
UPDATE workspace_doc_node x SET namespace_id = n.id
  FROM workspace_doc_namespace n
 WHERE n.tenant_id = x.tenant_id AND n.is_default AND x.namespace_id IS NULL;

-- 6. The old-pod fill (R7-2 W1, see the head of this file).
CREATE FUNCTION workspace_doc_ns_compat_fill() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.namespace_id IS NOT NULL THEN
        PERFORM 1 FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND id = NEW.namespace_id;
        IF FOUND THEN
            RETURN NEW;
        END IF;
    END IF;
    SELECT id INTO NEW.namespace_id FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND is_default;
    IF NEW.namespace_id IS NULL THEN
        INSERT INTO workspace_doc_namespace (tenant_id, slug, title, description, is_default)
        VALUES (NEW.tenant_id, 'default',
                CASE WHEN NEW.tenant_id = 'system' THEN 'Repository docs' ELSE 'Default' END, '', true)
        ON CONFLICT (tenant_id) WHERE is_default DO NOTHING;
        SELECT id INTO NEW.namespace_id FROM workspace_doc_namespace WHERE tenant_id = NEW.tenant_id AND is_default;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER workspace_doc_ns_compat
    BEFORE INSERT ON workspace_doc
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_ns_compat_fill();
CREATE TRIGGER workspace_doc_ns_compat
    BEFORE INSERT ON workspace_doc_node
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_ns_compat_fill();

-- 7. NOT NULL and the (tenant_id, namespace_id) keys (spec 2.3, 2.4). The
-- swapped constraints keep their 0165 names: the hub maps errors by them.
-- workspace_doc_node_one_root STAYS (head of this file).
ALTER TABLE workspace_doc ALTER COLUMN namespace_id SET NOT NULL;
ALTER TABLE workspace_doc
    ADD CONSTRAINT workspace_doc_tenant_ns_id UNIQUE (tenant_id, namespace_id, id),
    ADD CONSTRAINT workspace_doc_ns_fk FOREIGN KEY (tenant_id, namespace_id)
        REFERENCES workspace_doc_namespace (tenant_id, id);

ALTER TABLE workspace_doc_node ALTER COLUMN namespace_id SET NOT NULL;
ALTER TABLE workspace_doc_node
    DROP CONSTRAINT workspace_doc_node_parent_fk,
    DROP CONSTRAINT workspace_doc_node_doc_fk,
    DROP CONSTRAINT workspace_doc_node_lft_once,
    DROP CONSTRAINT workspace_doc_node_rgt_once;
ALTER TABLE workspace_doc_node DROP CONSTRAINT workspace_doc_node_tenant_id;
ALTER TABLE workspace_doc_node
    ADD CONSTRAINT workspace_doc_node_tenant_id UNIQUE (tenant_id, namespace_id, id, kind),
    ADD CONSTRAINT workspace_doc_node_tenant_ns_id UNIQUE (tenant_id, namespace_id, id),
    ADD CONSTRAINT workspace_doc_node_lft_once UNIQUE (tenant_id, namespace_id, lft) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT workspace_doc_node_rgt_once UNIQUE (tenant_id, namespace_id, rgt) DEFERRABLE INITIALLY DEFERRED,
    ADD CONSTRAINT workspace_doc_node_ns_fk FOREIGN KEY (tenant_id, namespace_id)
        REFERENCES workspace_doc_namespace (tenant_id, id),
    ADD CONSTRAINT workspace_doc_node_parent_fk FOREIGN KEY (tenant_id, namespace_id, parent_id, parent_kind)
        REFERENCES workspace_doc_node (tenant_id, namespace_id, id, kind),
    ADD CONSTRAINT workspace_doc_node_doc_fk FOREIGN KEY (tenant_id, namespace_id, doc_id)
        REFERENCES workspace_doc (tenant_id, namespace_id, id) ON DELETE CASCADE;
CREATE UNIQUE INDEX workspace_doc_node_ns_one_root
    ON workspace_doc_node (tenant_id, namespace_id) WHERE kind = 'root';
DROP INDEX workspace_doc_node_folder_name;
CREATE UNIQUE INDEX workspace_doc_node_folder_name
    ON workspace_doc_node (tenant_id, namespace_id, parent_id, lower(name)) WHERE kind = 'folder';
DROP INDEX workspace_doc_node_children;
CREATE INDEX workspace_doc_node_children ON workspace_doc_node (tenant_id, namespace_id, parent_id, lft);

-- 8. The 0165 / 0192 functions, per (tenant, namespace).
-- A node's kind, workspace and namespace never change (Q4 = A).
CREATE OR REPLACE FUNCTION workspace_doc_node_fixed() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.kind IS DISTINCT FROM OLD.kind OR NEW.tenant_id IS DISTINCT FROM OLD.tenant_id
       OR NEW.namespace_id IS DISTINCT FROM OLD.namespace_id THEN
        RAISE EXCEPTION 'workspace_doc_node_fixed: node % kind/tenant/namespace change refused (%/%/% -> %/%/%)',
            OLD.id, OLD.tenant_id, OLD.namespace_id, OLD.kind, NEW.tenant_id, NEW.namespace_id, NEW.kind
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_fixed';
    END IF;
    RETURN NEW;
END $$;
DROP TRIGGER workspace_doc_node_fixed ON workspace_doc_node;
CREATE TRIGGER workspace_doc_node_fixed
    BEFORE UPDATE OF kind, tenant_id, namespace_id ON workspace_doc_node
    FOR EACH ROW EXECUTE FUNCTION workspace_doc_node_fixed();

-- The caps per namespace root (Q6: each namespace keeps 10,000 / 1,000).
CREATE OR REPLACE FUNCTION workspace_doc_node_count() RETURNS trigger
    LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        UPDATE workspace_doc_node r
           SET doc_count = r.doc_count + c.docs, folder_count = r.folder_count + c.folders
          FROM (SELECT tenant_id, namespace_id, count(*) FILTER (WHERE kind = 'doc') AS docs,
                       count(*) FILTER (WHERE kind = 'folder') AS folders
                  FROM workspace_doc_node_new GROUP BY tenant_id, namespace_id) c
         WHERE r.tenant_id = c.tenant_id AND r.namespace_id = c.namespace_id AND r.kind = 'root'
           AND (c.docs > 0 OR c.folders > 0);
    ELSE
        UPDATE workspace_doc_node r
           SET doc_count = r.doc_count - c.docs, folder_count = r.folder_count - c.folders
          FROM (SELECT tenant_id, namespace_id, count(*) FILTER (WHERE kind = 'doc') AS docs,
                       count(*) FILTER (WHERE kind = 'folder') AS folders
                  FROM workspace_doc_node_old GROUP BY tenant_id, namespace_id) c
         WHERE r.tenant_id = c.tenant_id AND r.namespace_id = c.namespace_id AND r.kind = 'root'
           AND (c.docs > 0 OR c.folders > 0);
    END IF;
    RETURN NULL;
END $$;

-- The nested-set check at commit (0165), once per namespace per firing
-- statement: its root FOR UPDATE, its bounds only.
CREATE OR REPLACE FUNCTION workspace_doc_node_ns() RETURNS trigger
    LANGUAGE plpgsql AS $$
DECLARE
    v_tenant text;
    v_ns     uuid;
    v_stamp  text := statement_timestamp()::text;
    v_key    text;
    v_prev   integer := 0;
    v_stack  uuid[] := '{}';
    v_depth  integer := 0;
    r        record;
BEGIN
    IF TG_OP = 'DELETE' THEN
        v_tenant := OLD.tenant_id;
        v_ns := OLD.namespace_id;
    ELSE
        v_tenant := NEW.tenant_id;
        v_ns := NEW.namespace_id;
    END IF;
    v_key := 'spool_wsdocnode.k' || md5(v_tenant || '/' || v_ns::text);
    IF current_setting(v_key, true) IS NOT DISTINCT FROM v_stamp THEN
        RETURN NULL;
    END IF;

    PERFORM 1 FROM workspace_doc_node WHERE tenant_id = v_tenant AND namespace_id = v_ns AND kind = 'root' FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM 1 FROM workspace_doc_node WHERE tenant_id = v_tenant AND namespace_id = v_ns LIMIT 1;
        IF FOUND THEN
            RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % has nodes but no root', v_tenant, v_ns
                USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
        END IF;
        PERFORM set_config(v_key, v_stamp, true);
        RETURN NULL;
    END IF;

    FOR r IN
        SELECT b.bound, b.id, b.is_lft, b.parent_id FROM (
            SELECT lft AS bound, id, true AS is_lft, parent_id FROM workspace_doc_node
             WHERE tenant_id = v_tenant AND namespace_id = v_ns
            UNION ALL
            SELECT rgt, id, false, parent_id FROM workspace_doc_node
             WHERE tenant_id = v_tenant AND namespace_id = v_ns) b
        ORDER BY b.bound, b.is_lft
    LOOP
        IF r.bound <> v_prev + 1 THEN
            RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % bound % of node % follows % (gap, overlap or a bound used twice)',
                v_tenant, v_ns, r.bound, r.id, v_prev
                USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
        END IF;
        IF r.is_lft THEN
            IF (v_depth = 0 AND r.parent_id IS NOT NULL)
               OR (v_depth > 0 AND r.parent_id IS DISTINCT FROM v_stack[v_depth]) THEN
                RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % node % at lft % has parent_id %, its enclosing interval is %',
                    v_tenant, v_ns, r.id, r.bound, r.parent_id, CASE WHEN v_depth > 0 THEN v_stack[v_depth]::text ELSE 'none' END
                    USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
            END IF;
            v_depth := v_depth + 1;
            IF v_depth > 33 THEN
                RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % node % at lft % is deeper than 32 levels',
                    v_tenant, v_ns, r.id, r.bound
                    USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
            END IF;
            v_stack[v_depth] := r.id;
        ELSE
            IF v_depth = 0 OR v_stack[v_depth] IS DISTINCT FROM r.id THEN
                RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % node % closes at rgt % inside node % (crossing intervals)',
                    v_tenant, v_ns, r.id, r.bound, CASE WHEN v_depth > 0 THEN v_stack[v_depth]::text ELSE 'none' END
                    USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
            END IF;
            v_depth := v_depth - 1;
        END IF;
        v_prev := r.bound;
    END LOOP;
    IF v_depth <> 0 THEN
        RAISE EXCEPTION 'workspace_doc_node_ns: workspace % namespace % ends with % open node(s)', v_tenant, v_ns, v_depth
            USING ERRCODE = 'check_violation', CONSTRAINT = 'workspace_doc_node_ns';
    END IF;
    PERFORM set_config(v_key, v_stamp, true);
    RETURN NULL;
END $$;

-- The ACL walk stays inside the node's namespace: two namespaces of one
-- workspace reuse the same lft / rgt numbers, so without the namespace a
-- grant on one tree would reach the other.
CREATE OR REPLACE FUNCTION workspace_doc_acl_effect(p_tenant text, p_node uuid, p_subjects text[], p_action text)
    RETURNS text
    LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN bool_or(a.effect = 'deny') THEN 'deny'
                WHEN bool_or(a.effect = 'allow') THEN 'allow' END
      FROM workspace_doc_node n
      JOIN workspace_doc_node up
        ON up.tenant_id = n.tenant_id AND up.namespace_id = n.namespace_id
       AND up.lft <= n.lft AND up.rgt >= n.rgt
      JOIN workspace_doc_acl a
        ON a.tenant_id = up.tenant_id AND a.node_id = up.id
     WHERE n.tenant_id = p_tenant AND n.id = p_node
       AND a.action = p_action AND a.subject = ANY (p_subjects)
$$;

-- The readers rule (spec 4.2, Q2 = A): a caller passes when the namespace
-- and EVERY ancestor admit it. A namespace whose rules name no readers, or
-- readers.mode 'workspace', admits every caller (Layer 1, docs.read, stays
-- the hub's); 'allowlist' admits a caller holding one of its subjects.
-- p_subjects are the caller's (user:, agent:, role:, workspace:*). An
-- unknown namespace reads false. SECURITY INVOKER: under the caller's RLS.
CREATE FUNCTION workspace_doc_namespace_readable(p_tenant text, p_ns uuid, p_subjects text[])
    RETURNS boolean
    LANGUAGE sql STABLE AS $$
    WITH RECURSIVE up (id, parent_id, rules, n) AS (
        SELECT id, parent_id, rules, 1 FROM workspace_doc_namespace WHERE tenant_id = p_tenant AND id = p_ns
        UNION ALL
        SELECT p.id, p.parent_id, p.rules, up.n + 1 FROM workspace_doc_namespace p JOIN up ON p.id = up.parent_id
         WHERE p.tenant_id = p_tenant AND up.n <= 7)
    SELECT count(*) > 0 AND coalesce(bool_and(
               jsonb_typeof(rules -> 'readers') IS DISTINCT FROM 'object'
            OR coalesce(rules -> 'readers' ->> 'mode', 'workspace') <> 'allowlist'
            OR EXISTS (SELECT 1 FROM jsonb_array_elements_text(
                           CASE WHEN jsonb_typeof(rules -> 'readers' -> 'subjects') = 'array'
                                THEN rules -> 'readers' -> 'subjects' ELSE '[]'::jsonb END) s
                        WHERE s = ANY (p_subjects))), false)
      FROM up
$$;

-- 9. The invariants after the backfill (R7 W3): every row in a namespace,
-- each doc node in its doc's namespace (the FK holds it), and each root's
-- doc_count equal to its doc nodes.
DO $$
DECLARE
    v_bad text;
BEGIN
    PERFORM 1 FROM workspace_doc WHERE namespace_id IS NULL;
    IF FOUND THEN
        RAISE EXCEPTION '0349: a workspace_doc has no namespace' USING ERRCODE = 'check_violation';
    END IF;
    PERFORM 1 FROM workspace_doc_node WHERE namespace_id IS NULL;
    IF FOUND THEN
        RAISE EXCEPTION '0349: a workspace_doc_node has no namespace' USING ERRCODE = 'check_violation';
    END IF;
    SELECT string_agg(x.id::text, ', ') INTO v_bad
      FROM workspace_doc_node x JOIN workspace_doc d ON d.id = x.doc_id
     WHERE x.namespace_id <> d.namespace_id;
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION '0349: node(s) outside their document''s namespace: %', v_bad USING ERRCODE = 'check_violation';
    END IF;
    SELECT string_agg(r.tenant_id, ', ' ORDER BY r.tenant_id) INTO v_bad
      FROM workspace_doc_node r
     WHERE r.kind = 'root'
       AND r.doc_count <> (SELECT count(*) FROM workspace_doc_node x
                            WHERE x.tenant_id = r.tenant_id AND x.namespace_id = r.namespace_id AND x.kind = 'doc');
    IF v_bad IS NOT NULL THEN
        RAISE EXCEPTION '0349: doc_count differs from the doc nodes for: %', v_bad USING ERRCODE = 'check_violation';
    END IF;
END $$;
