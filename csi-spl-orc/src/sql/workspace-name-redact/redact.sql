-- workspace-name-redact/redact.sql: replace one name in every text of ONE
-- tenant under its RLS context (do_spl_workspace_name_redact,
-- src/bash/run/spl-workspace-name-redact.func.sh). The scan takes no row lock
-- (SPL-10035): a sign-in or a message never waits for it. The write is short
-- transactions of :batch rows each, after the journal of every row is on disk;
-- each gives way (lock_timeout, statement_timeout) instead of the people.
--
-- psql variables: tenant, name_file (line 1 = the name; read here, so it is on
-- no command line), to (the replacement), del ("<msg_id>,..." or empty),
-- expect (rows to change), dry (1|0), ids and journal (files; /dev/null),
-- batch (rows per write transaction), pause (optional: a test's advisory lock).
--
-- The columns come from the catalog: every text, varchar, char, text[], jsonb
-- and bytea column of every table with a tenant_id. bytea counts because
-- messages.env, the envelope the web UI shows, is bytea. Not changed, only
-- counted (HIT .. LEFT:<why>): a key column (key), an append-only table
-- (append-only), no UPDATE right (no-right), no primary key (no-key).
-- Output: HIT|table|column|rows|change or LEFT:why, CUT|issues|title|rows,
-- BAD|table|constraint|rows,
-- PENDING|n, N|rows|deleted|asked|ok, and on a real run PUT|written|left,
-- SKIP|table|rows left,
-- WRITE|batches written|batches|seconds|longest batch ms, COMMITTED (the write
-- step ran; a row changed, gone or locked since the scan is left: PUT left).
\set VERBOSITY terse
\set name `head -n 1 :'name_file'`
\set wait '500ms'
\set stmt '3s'
SET app.tenant_id = :'tenant';
SET statement_timeout = '30min';
-- Later statements read the settings, so no slow-query log repeats the name.
SELECT set_config('app.nr_low', lower(:'name'), false) IS NULL OR set_config('app.nr_to', :'to', false) IS NULL
    OR set_config('app.nr_pat', replace(:'name', '.', '\.'), false) IS NULL AS unset \gset
-- In JSON text a match right after an odd run of backslashes starts inside an
-- escape (\n + "ame"), so it is not the name. bytea goes through LATIN1: every
-- byte maps to one character and back.
CREATE FUNCTION pg_temp.nr(x text) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT regexp_replace(x, current_setting('app.nr_pat'), current_setting('app.nr_to'), 'gi') $$;
-- A name part (a branch, a repo, a queue row's placement) takes no space.
CREATE FUNCTION pg_temp.nr_slug(x text) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT regexp_replace(x, current_setting('app.nr_pat'), lower(replace(current_setting('app.nr_to'), ' ', '-')), 'gi') $$;
CREATE FUNCTION pg_temp.nr_json(x text) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT regexp_replace(x, '(?<!(^|[^\\])(\\\\)*\\)' || current_setting('app.nr_pat'), current_setting('app.nr_to'), 'gi') $$;
CREATE FUNCTION pg_temp.nr(x jsonb) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT pg_temp.nr_json(x::text)::jsonb $$;
CREATE FUNCTION pg_temp.nr(x bytea) RETURNS bytea LANGUAGE sql STABLE AS
$$ SELECT convert_to(pg_temp.nr_json(convert_from(x, 'LATIN1')), 'LATIN1') $$;
CREATE FUNCTION pg_temp.nr(x text[]) RETURNS text[] LANGUAGE sql STABLE AS
$$ SELECT array_agg(pg_temp.nr(e) ORDER BY o) FROM unnest(x) WITH ORDINALITY AS u(e, o) $$;

CREATE TEMP TABLE nr_del AS SELECT DISTINCT unnest(string_to_array(:'del', ','))::uuid AS msg_id;
-- messages and its cascade children: the columns that hold tenant_id and msg_id.
CREATE TEMP TABLE nr_fk AS
SELECT 'messages'::regclass AS rel, 'c'::"char" AS del, 'tenant_id'::name AS tcol, 'msg_id'::name AS mcol UNION ALL
SELECT k.conrelid::regclass, k.confdeltype, max(a.attname) FILTER (WHERE f.attname = 'tenant_id'), max(a.attname) FILTER (WHERE f.attname = 'msg_id')
  FROM pg_constraint k, unnest(k.conkey, k.confkey) AS u(ck, fk), pg_attribute a, pg_attribute f
 WHERE k.contype = 'f' AND k.confrelid = 'messages'::regclass AND a.attrelid = k.conrelid AND a.attnum = u.ck
   AND f.attrelid = k.confrelid AND f.attnum = u.fk GROUP BY k.oid, k.conrelid, k.confdeltype;
CREATE TEMP TABLE nr_col AS
SELECT c.oid::regclass AS rel, c.relpages, a.attname AS col, p.pk,
       format(CASE format_type(a.atttypid, NULL) WHEN 'bytea' THEN 'encode(t.%I, ''escape'')' ELSE 't.%I::text' END, a.attname) AS txt,
       CASE WHEN p.pk IS NULL THEN 'no-key'
            WHEN NOT has_table_privilege(c.oid, 'UPDATE') THEN 'no-right'
            WHEN EXISTS (SELECT 1 FROM pg_trigger g JOIN pg_proc f ON f.oid = g.tgfoid
                          WHERE g.tgrelid = c.oid AND g.tgtype & 18 = 18 AND f.proname ~ 'append_only|immutable') THEN 'append-only'
            WHEN EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid = c.oid AND i.indisunique AND a.attnum = ANY (i.indkey))
              OR EXISTS (SELECT 1 FROM pg_constraint k WHERE k.contype = 'f' AND k.conrelid = c.oid AND a.attnum = ANY (k.conkey)) THEN 'key'
            ELSE '' END AS why
  FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped AND a.attgenerated = '',
       LATERAL (SELECT array_agg(k.attname::text) AS pk FROM pg_index i JOIN pg_attribute k ON k.attrelid = i.indrelid
                   AND k.attnum = ANY (i.indkey) WHERE i.indrelid = c.oid AND i.indisprimary) p
 WHERE c.relkind IN ('r', 'p') AND NOT c.relispartition AND c.relpersistence <> 't' AND a.attname <> 'tenant_id'
   AND EXISTS (SELECT 1 FROM pg_attribute t WHERE t.attrelid = c.oid AND t.attname = 'tenant_id' AND NOT t.attisdropped)
   AND format_type(a.atttypid, NULL) IN ('text', 'character varying', 'character', 'text[]', 'jsonb', 'bytea');

-- Every row with a hit: all its hit columns, its key, the whole old row and the
-- new values of the columns to change. No row lock: put.sql writes a row only
-- where it still holds what the scan read.
-- OFFSET 0 keeps h.cols one value per row: without it the planner copies the
-- whole search into every CASE below and repeats it for each column.
CREATE TEMP TABLE nr_row (rel text, cols text[], pk jsonb, old jsonb, new jsonb, i bigserial, b int, done boolean NOT NULL DEFAULT false);
SELECT format('INSERT INTO nr_row (rel, cols, pk, old, new) SELECT %1$L, h.cols, jsonb_build_object(%2$s), to_jsonb(t), ''{}''::jsonb%3$s FROM %1$s t, '
              'LATERAL (SELECT array_remove(ARRAY[%4$s]::text[], NULL) AS cols OFFSET 0) h WHERE t.tenant_id = %5$L AND cardinality(h.cols) > 0%6$s%7$s',
         rel, (SELECT string_agg(format('%1$L, t.%1$I', k), ', ') FROM unnest(pk) k),
         string_agg(format(' || CASE WHEN %1$L = ANY (h.cols) THEN jsonb_build_object(%1$L, pg_temp.%2$I(t.%1$I)) ELSE ''{}'' END', col,
                           CASE WHEN rel::text || '.' || col IN ('fleet_asks.placement', 'fleet_lanes.branch', 'fleet_lanes.repo') THEN 'nr_slug' ELSE 'nr' END), '') FILTER (WHERE why = ''),
         string_agg(format('CASE WHEN strpos(lower(%1$s), current_setting(''app.nr_low'')) > 0 AND pg_temp.nr(t.%2$I) IS DISTINCT FROM t.%2$I THEN %2$L END', txt, col), ', '),
         :'tenant', (SELECT string_agg(format(' AND NOT EXISTS (SELECT 1 FROM nr_del d WHERE d.msg_id = t.%I)', f.mcol), '') FROM nr_fk f WHERE f.rel = c.rel), '')
  FROM nr_col c GROUP BY rel, relpages, pk ORDER BY relpages DESC, rel::text \gexec
ANALYZE nr_row;
-- An issue title at its limit gets too long: its end is cut, as its writers do.
UPDATE nr_row SET new = jsonb_set(new, '{title}', to_jsonb(left(new->>'title', 254) || '…')) WHERE rel = 'issues' AND length(new->>'title') > 255;
SELECT 'CUT|issues|title|' || :ROW_COUNT WHERE :ROW_COUNT > 0;
UPDATE nr_row y SET b = q.r / :batch FROM (SELECT i, row_number() OVER (ORDER BY rel, i) - 1 AS r FROM nr_row WHERE new <> '{}') q WHERE y.i = q.i;
SELECT concat_ws('|', 'HIT', x.rel, h, count(*), CASE c.why WHEN '' THEN 'change' ELSE 'LEFT:' || c.why END)
  FROM nr_row x, unnest(x.cols) h, nr_col c WHERE c.rel::text = x.rel AND c.col = h GROUP BY x.rel, h, c.why ORDER BY x.rel, h;
-- A CHECK the new text would break (a length limit), found before any write.
CREATE TEMP TABLE nr_bad (rel text, con text, n bigint);
SELECT format('INSERT INTO nr_bad SELECT %1$L, %2$L, count(*) FROM (SELECT r.* FROM nr_row x, LATERAL jsonb_populate_record(NULL::%1$s, x.old || x.new) r WHERE x.rel = %1$L) q WHERE (%3$s) IS FALSE',
              k.conrelid::regclass, k.conname, pg_get_expr(k.conbin, k.conrelid))
  FROM pg_constraint k WHERE k.contype = 'c' AND k.conrelid::regclass::text IN (SELECT rel FROM nr_row WHERE new <> '{}') \gexec
SELECT concat_ws('|', 'BAD', rel, con, n) FROM nr_bad WHERE n > 0;
SELECT 'PENDING|' || count(*) FROM nr_row x JOIN deliveries d ON x.rel = 'messages' AND x.new ? 'env' AND d.tenant_id = :'tenant'
   AND d.msg_id = (x.pk->>'msg_id')::uuid AND d.state = 'queued' AND d.expires_at > now();
\o :ids
SELECT rel || E'\t' || array_to_string(cols, ',') || E'\t' || pk::text FROM nr_row ORDER BY 1;
\o
-- A message to delete must exist and leave its topic another row; a cascade
-- the journal cannot hold refuses, as in msg-purge/purge.sql.
SELECT (SELECT count(*) FROM nr_row WHERE new <> '{}') AS n, count(m.msg_id) AS ndel, count(*) AS nids,
       count(m.msg_id) = count(*) AND NOT EXISTS (SELECT 1 FROM nr_bad WHERE n > 0)
       AND COALESCE(bool_and(EXISTS (SELECT 1 FROM messages r WHERE r.tenant_id = :'tenant' AND r.task_id = m.task_id
                                        AND r.msg_id NOT IN (SELECT msg_id FROM nr_del))), true)
       AND NOT EXISTS (SELECT 1 FROM nr_fk WHERE del <> 'c' OR tcol IS NULL OR mcol IS NULL)
       AND NOT EXISTS (SELECT 1 FROM pg_constraint d WHERE d.contype = 'f' AND d.confdeltype = 'c'
                         AND d.confrelid IN (SELECT rel FROM nr_fk WHERE rel <> 'messages'::regclass)) AS ok
  FROM nr_del l LEFT JOIN messages m ON m.tenant_id = :'tenant' AND m.msg_id = l.msg_id \gset
\echo N|:n|:ndel|:nids|:ok
SELECT :dry = 0 AND :'ok'::boolean AND :n = :expect AS go \gset
\if :go
-- The journal, BEFORE the first write: "<table>\t<row json>" for a deleted row
-- and its children, "=upd\t{rel, pk, old, new}" for a changed one.
\o :journal
SELECT '=meta' || E'\t' || jsonb_build_object('tenant', :'tenant', 'at', now(), 'n', :n, 'ndel', :ndel)::text;
SELECT format('SELECT %L || E''\t'' || to_jsonb(c)::text FROM %s c WHERE c.%I = %L AND c.%I IN (SELECT msg_id FROM nr_del)',
              rel::text, rel, tcol, :'tenant', mcol) FROM nr_fk ORDER BY rel <> 'messages'::regclass, rel::text \gexec
SELECT '=upd' || E'\t' || jsonb_build_object('rel', rel, 'pk', pk, 'old', old, 'new', new)::text FROM nr_row WHERE new <> '{}';
\o
-- A test holds the run here, between its scan and its write.
\if :{?pause}
SELECT pg_advisory_lock(:pause), pg_advisory_unlock(:pause) \g /dev/null
\endif
-- Each write gives way: an error ends its own transaction only.
\set ON_ERROR_STOP 0
\set del_ok false
BEGIN;
SET LOCAL lock_timeout = :'wait';
SET LOCAL statement_timeout = :'stmt';
DELETE FROM messages WHERE tenant_id = :'tenant' AND msg_id IN (SELECT msg_id FROM nr_del);
SELECT :ROW_COUNT = :ndel AS del_ok \gset
\if :del_ok
COMMIT;
\ir put.sql
SELECT clock_timestamp() AS t0 \gset
SELECT 'BEGIN', format('SET LOCAL lock_timeout = %L', :'wait'), format('SET LOCAL statement_timeout = %L', :'stmt'),
       format('CALL pg_temp.nr_put(''old'', ''new'', %s)', b), 'COMMIT' FROM (SELECT DISTINCT b FROM nr_row WHERE new <> '{}') s ORDER BY b \gexec
\set ON_ERROR_STOP 1
SELECT count(*) FILTER (WHERE done) AS done, count(*) FILTER (WHERE NOT done) AS nleft, count(DISTINCT b) AS nb FROM nr_row WHERE new <> '{}' \gset
SELECT count(*) AS wb, round(extract(epoch FROM clock_timestamp() - :'t0'::timestamptz), 3) AS secs, round(COALESCE(max(ms), 0)) AS maxms FROM nr_done \gset
\echo PUT|:done|:nleft
SELECT concat_ws('|', 'SKIP', rel, count(*)) FROM nr_row WHERE new <> '{}' AND NOT done GROUP BY rel ORDER BY rel;
\echo WRITE|:wb|:nb|:secs|:maxms
\echo COMMITTED
\else
ROLLBACK;
\endif
\set ON_ERROR_STOP 1
\endif
