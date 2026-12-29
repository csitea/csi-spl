-- workspace-name-redact/undo.sql: put back what one redact.sql run changed,
-- from its journal on stdin (backslashes doubled for \copy), in ONE
-- transaction under the tenant's RLS (do_spl_workspace_name_redact_undo).
-- psql variables: tenant, dry (1|0). A row that was changed again since the
-- run, or is gone, is left as it is; one the run never wrote (it stopped half
-- way, SPL-10035) is counted as back already. Refused when the journal is not
-- this tenant's or a deleted message exists again.
-- Output: J|changed|deleted|ok, PUT|put back|back already, BACK|n, COMMITTED.
\set VERBOSITY terse
BEGIN;
SET LOCAL app.tenant_id = :'tenant';
CREATE TEMP TABLE nr_undo (tbl text, j jsonb) ON COMMIT DROP;
\copy nr_undo FROM pstdin
CREATE TEMP TABLE nr_row ON COMMIT DROP AS
SELECT j->>'rel' AS rel, j->'pk' AS pk, j->'old' AS old, j->'new' AS new, row_number() OVER () AS i, 0 AS b, false AS done
  FROM nr_undo WHERE tbl = '=upd';
ANALYZE nr_row;
SELECT (SELECT count(*) FROM nr_row) AS n, count(*) FILTER (WHERE tbl = 'messages') AS ndel,
       COALESCE(count(*) FILTER (WHERE tbl = '=meta') = 1 AND bool_and(tbl <> '=meta' OR j->>'tenant' = :'tenant')
       AND bool_and(COALESCE(j->>'tenant_id', j->'old'->>'tenant_id', :'tenant') = :'tenant')
       AND NOT EXISTS (SELECT 1 FROM messages m JOIN nr_undo u ON u.tbl = 'messages'
                         AND m.tenant_id = :'tenant' AND m.msg_id = (u.j->>'msg_id')::uuid), false) AS ok
  FROM nr_undo \gset
\echo J|:n|:ndel|:ok
\if :ok
SELECT format('INSERT INTO %1$s (%2$s) OVERRIDING SYSTEM VALUE SELECT %2$s FROM jsonb_populate_recordset(NULL::%1$s, (SELECT jsonb_agg(j) FROM nr_undo WHERE tbl = %3$L))',
              t.tbl::regclass, (SELECT string_agg(quote_ident(attname), ', ') FROM pg_attribute
                       WHERE attrelid = t.tbl::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = ''), t.tbl)
  FROM (SELECT DISTINCT tbl FROM nr_undo WHERE tbl NOT LIKE '=%') t ORDER BY t.tbl <> 'messages', t.tbl \gexec
\ir put.sql
CALL pg_temp.nr_put('new', 'old', 0);
SELECT COALESCE(sum(n), 0) AS done, COALESCE(sum(same), 0) AS same FROM nr_done \gset
\echo PUT|:done|:same
SELECT 'BACK|' || count(*) FROM messages m JOIN nr_undo u ON u.tbl = 'messages' AND m.tenant_id = :'tenant' AND m.msg_id = (u.j->>'msg_id')::uuid;
\if :dry
ROLLBACK;
\else
COMMIT;
\echo COMMITTED
\endif
\else
ROLLBACK;
\endif
