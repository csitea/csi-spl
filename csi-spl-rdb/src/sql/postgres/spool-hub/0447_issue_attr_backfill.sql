-- 0447_issue_attr_backfill.sql — old issues get their fields (rdb 0434) from
-- the lines of their description (SPL-9355, spec 135 section 14.3, build row
-- P2-08). Forward-only.
--
-- Owner HUM-10, t1 3bd6710e, msg 6b5d6f36: every attribute in its own
-- non-null text field; msg 1b3a8f12: "The description should still be there
-- anyway." Only a field that is still unset is written, from its line:
--   attr_*  the first `Name: value` line, as hub IssueAttrValue reads it;
--           attr_type its first word, only Feature, Bug or Chore as spelled
--   dod_*   the LAST item of that name in the first Definition of Done
--           block, as hub dodBlock reads it; a placeholder is copied as it is
-- No line, or a blank one (a lone no-break space too): the field stays unset.
-- description, updated_at and updated_by are not set. Archived and deleted
-- issues are filled too: both can be restored.
--
-- ONE UPDATE whose SET and WHERE read only the row's own columns: PostgreSQL
-- evaluates both again on the newest version of a row somebody edits
-- meanwhile. A row with nothing to fill is not written, so a second run
-- writes nothing. The rows it writes stay locked until the file commits.
-- app.issue_attr_backfill = 'on' (rdb 0438): no issue_events row, this is no
-- edit. lock_timeout: a row or table held for 5 s fails the file, it rolls
-- back and the next deploy applies it again.
-- DEPLOY ORDER: after the hub that keeps lines and fields in step (P2-03c)
-- and judges the fields (P2-03d).

SET LOCAL lock_timeout = '5s';
SET LOCAL app.issue_attr_backfill = 'on';

-- The 11 fields as they must be: cur, each unset one filled from its line.
-- One walk over the rows. The regexes only test and capture nothing: a capture
-- costs 74 us a row here, a test 2 us (PostgreSQL 16).
CREATE FUNCTION issue_attr_fill(descr text, cur text[]) RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    -- In a row (no newline): what Go's strings.TrimSpace trims, and what its regex \s matches.
    ws    constant text := E' \t\r\f\x0b\u0085\u00a0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a\u2028\u2029\u202f\u205f\u3000';
    s     constant text := E' \t\r\f';
    unset constant text[] := ARRAY['', 'to be defined'];
    names constant text[] := ARRAY['context / why', 'scope & non-goals', 'acceptance criteria', 'traceability anchor',
        'type & priority', 'ac verified', 'review passed', 'go given', 'checks green', 'traceability complete', 'deployed'];
    vals  text[] := array_fill(NULL::text, ARRAY[11]);
    -- The first Definition of Done block: 0 not seen, 1 no item yet, 2 has items, 3 ended or none.
    block int := CASE WHEN strpos(lower(descr COLLATE "C"), 'definition of done') > 0 THEN 0 ELSE 3 END;
    r     text COLLATE "C";
    v     text COLLATE "C";
    n     int;
BEGIN
    FOREACH r IN ARRAY string_to_array(descr, E'\n') LOOP
        IF block IN (1, 2) THEN
            IF r ~ '^[ \t\r\f]*[-*][ \t\r\f]+(?:\[[ xX]\][ \t\r\f]+)?\**[^:*]+\**[ \t\r\f]*:' THEN
                block := 2;
                v := ltrim(substr(ltrim(split_part(r, ':', 1), s), 2), s); -- without its bullet
                IF v ~ '^\[[ xX]\][ \t\r\f]' THEN
                    v := substr(v, 4);
                END IF;
                n := array_position(names, lower(btrim(btrim(btrim(v, s), '*'), ws)));
                IF n > 5 THEN
                    vals[n] := btrim(substr(r, strpos(r, ':') + 1), s); -- the last item of a name wins
                END IF;
            ELSIF block = 2 OR btrim(r, ws) <> '' THEN
                block := 3;
            END IF;
        ELSIF block = 0 AND strpos(lower(r), 'definition of done') > 0 AND
            r ~* '^[ \t\r\f]*(?:#{1,6}[ \t\r\f]*)?\**[ \t\r\f]*definition of done[ \t\r\f]*\**[ \t\r\f]*:?[ \t\r\f]*\**[ \t\r\f]*$' THEN
            block := 1;
        END IF;
        CONTINUE WHEN strpos(r, ':') = 0;
        n := array_position(names, btrim(lower(split_part(r, ':', 1)), E' \t*-'));
        IF n <= 5 AND vals[n] IS NULL AND r ~* ('^[ \t]*(?:[-*][ \t]+)?(?:\*\*)?' || names[n] || '(?:\*\*)?[ \t]*:') THEN
            v := substr(r, strpos(r, ':') + 1);
            IF v ~ '^\*\*[ \t]*[^ \t\r\f]' THEN
                v := substr(v, 3); -- the bold that closes after the colon
            END IF;
            IF v ~ '^[ \t]*[^ \t\r\f]' THEN
                vals[n] := btrim(v, ws); -- the first line with a value wins
            END IF;
        END IF;
    END LOOP;
    vals[5] := substring(vals[5] FROM '^(Feature|Bug|Chore)(?:[ \t\r\f,;:.(]|$)');
    FOR n IN 1..11 LOOP
        IF btrim(vals[n], ws) <> '' AND lower(btrim(cur[n], E'\n' || ws)) = ANY (unset) THEN
            cur[n] := vals[n];
        END IF;
    END LOOP;
    RETURN cur;
END
$$;

UPDATE issues SET (attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type,
                   dod_ac, dod_review, dod_go, dod_checks, dod_trace, dod_deploy) =
    (SELECT v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11]
     FROM issue_attr_fill(issues.description, ARRAY[attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type,
                   dod_ac, dod_review, dod_go, dod_checks, dod_trace, dod_deploy]) AS f(v))
WHERE issue_attr_fill(description, ARRAY[attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type,
                   dod_ac, dod_review, dod_go, dod_checks, dod_trace, dod_deploy])
    <> ARRAY[attr_context, attr_scope, attr_acceptance, attr_anchor, attr_type,
                   dod_ac, dod_review, dod_go, dod_checks, dod_trace, dod_deploy];

DROP FUNCTION issue_attr_fill(text, text[]);
