-- workspace-name-redact/put.sql: defines pg_temp.nr_put(was, will, batch), which
-- writes nr_row.<will> into each row of that batch whose changed columns still
-- hold nr_row.<was> (redact.sql: old -> new, one short transaction per batch;
-- undo.sql: new -> old, batch 0). One UPDATE per table, no other column named,
-- so edited_at, received_at and the topic order stay. A written row gets
-- nr_row.done; each call adds (batch, written, already <will>, ms) to nr_done.
CREATE TEMP TABLE nr_done (b int, n bigint, same bigint, ms numeric);
CREATE PROCEDURE pg_temp.nr_put(was text, will text, bn int) LANGUAGE plpgsql AS $p$
DECLARE g record; k bigint; n bigint := 0; s bigint := 0; m text; w text;
BEGIN
  FOR g IN SELECT DISTINCT ON (rel) rel, pk FROM nr_row WHERE new <> '{}' AND b = bn ORDER BY rel LOOP
    m := format('nr_row x, LATERAL jsonb_populate_record(NULL::%1$s, x.%2$I || x.pk) r WHERE x.rel = %1$L AND x.b = $1 AND %3$s AND NOT EXISTS '
                '(SELECT 1 FROM jsonb_object_keys(x.new) k WHERE to_jsonb(t)->k IS DISTINCT FROM x.', g.rel::regclass, will,
                (SELECT string_agg(format('t.%1$I = r.%1$I', c), ' AND ') FROM jsonb_object_keys(g.pk) c));
    w := format('%I->k)', was);
    EXECUTE format('WITH u AS (UPDATE %s t SET %s FROM %s%s RETURNING x.i) UPDATE nr_row d SET done = true FROM u WHERE d.i = u.i',
                   g.rel::regclass, (SELECT string_agg(format('%1$I = CASE WHEN x.new ? %1$L THEN r.%1$I ELSE t.%1$I END', c), ', ')
                                       FROM (SELECT DISTINCT jsonb_object_keys(new) AS c FROM nr_row WHERE rel = g.rel AND b = bn) q), m, w) USING bn;
    GET DIAGNOSTICS k = ROW_COUNT; n := n + k;
    -- A row that holds <will> already: an undo of a run that stopped half way.
    EXECUTE format('SELECT count(*) FROM %s t, %s%I->k) AND NOT x.done', g.rel::regclass, m, will) INTO k USING bn; s := s + k;
  END LOOP;
  -- The issues trigger (rdb 0181) has just copied the replaced title into the
  -- issue's history, in the name of its last editor: that row goes.
  DELETE FROM issue_events WHERE tenant_id = current_setting('app.tenant_id') AND at = now() AND xmin = pg_current_xact_id()::xid;
  INSERT INTO nr_done VALUES (bn, n, s, extract(epoch FROM clock_timestamp() - statement_timestamp()) * 1000);
END $p$;
