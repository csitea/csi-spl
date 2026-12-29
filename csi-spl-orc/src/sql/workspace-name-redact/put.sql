-- workspace-name-redact/put.sql: write nr_row.<will> into each row whose
-- changed columns still hold nr_row.<was> (redact.sql: old -> new; undo.sql:
-- new -> old). One UPDATE per table, no other column named, so edited_at,
-- received_at and the topic order stay. Sets :done, prints PUT|n.
CREATE TEMP TABLE nr_done (n bigint) ON COMMIT DROP;
SELECT format('WITH u AS (UPDATE %1$s t SET %2$s FROM nr_row x, LATERAL jsonb_populate_record(NULL::%1$s, x.%3$I || x.pk) r '
              'WHERE x.rel = %1$L AND %4$s AND NOT EXISTS (SELECT 1 FROM jsonb_object_keys(x.new) k WHERE to_jsonb(t)->k IS DISTINCT FROM x.%5$I->k) '
              'RETURNING 1) INSERT INTO nr_done SELECT count(*) FROM u',
         g.rel::regclass, (SELECT string_agg(format('%1$I = CASE WHEN x.new ? %1$L THEN r.%1$I ELSE t.%1$I END', k), ', ')
                   FROM (SELECT DISTINCT jsonb_object_keys(new) AS k FROM nr_row WHERE rel = g.rel) s),
         :'will', (SELECT string_agg(format('t.%1$I = r.%1$I', k), ' AND ') FROM jsonb_object_keys(g.pk) k), :'was')
  FROM (SELECT DISTINCT ON (rel) rel, pk FROM nr_row WHERE new <> '{}') g ORDER BY g.rel \gexec
-- The issues trigger (rdb 0181) has just copied the replaced title into the
-- issue's history, in the name of its last editor: that row goes.
DELETE FROM issue_events WHERE tenant_id = :'tenant' AND at = now() AND xmin = pg_current_xact_id()::xid;
SELECT COALESCE(sum(n), 0) AS done FROM nr_done \gset
\echo PUT|:done
