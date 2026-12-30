-- events-clear/undo.sql: put back what one clear.sql run took, from its
-- backup on stdin (backslashes doubled for \copy's text format), in ONE
-- transaction (do_spl_events_clear_undo). psql variables: env, dry (1|0).
--
-- Refused unless the backup is whole, of this env and of one event table. A
-- row that is there again (its id, or its group fired anew) breaks a unique
-- index: the transaction ends and nothing is put back.
--
-- Output lines: J|table|n|ok, RESTORED|n, COMMITTED.
\set VERBOSITY terse
BEGIN;
SET LOCAL app.rls_scope = 'operator';
SET LOCAL lock_timeout = '5s';
CREATE TEMP TABLE ev_undo (tbl text, j jsonb) ON COMMIT DROP;
\copy ev_undo FROM pstdin
SELECT COALESCE(max(j->>'table') FILTER (WHERE tbl = '=meta'), '-') AS t,
       count(*) FILTER (WHERE tbl <> '=meta') AS n FROM ev_undo \gset
SELECT :'t' IN ('human_events', 'workspace_events', 'system_events')
       AND count(*) FILTER (WHERE tbl = '=meta') = 1 AND bool_and(tbl IN ('=meta', :'t'))
       AND COALESCE(bool_and(j->>'env' = :'env' AND (j->>'n')::int = :n) FILTER (WHERE tbl = '=meta'), false) AS ok
  FROM ev_undo \gset
\echo J|:t|:n|:ok
\if :ok
SELECT format('INSERT INTO %1$I (%2$s) OVERRIDING SYSTEM VALUE SELECT %2$s FROM jsonb_populate_recordset(NULL::%1$I, (SELECT jsonb_agg(j) FROM ev_undo WHERE tbl = %1$L))',
              :'t', string_agg(quote_ident(attname), ', ' ORDER BY attnum)) AS put_back
  FROM pg_attribute WHERE attrelid = :'t'::regclass AND attnum > 0 AND NOT attisdropped AND attgenerated = '' \gset
:put_back;
SELECT :ROW_COUNT AS back, :ROW_COUNT = :n AND NOT :'dry'::boolean AS go \gset
\echo RESTORED|:back
\if :go
COMMIT;
\echo COMMITTED
\else
ROLLBACK;
\endif
\else
ROLLBACK;
\endif
