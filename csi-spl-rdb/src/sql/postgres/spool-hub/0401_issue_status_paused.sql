-- 0401_issue_status_paused.sql - a stored issue status `paused` in every
-- tenant (SPL-7681, spec 179 section 10 v0.4.0). Forward-only.
--
-- Owner HUM-10, 2026-12-17 ~10:4xZ (quoted in SPL-7681): "PAUSING A LANE
-- SHOULD PAUSE THE LANE AND THE WORK ON THE ISSUES, THE ISSUES GETS A
-- STATUS PAUSED". It replaces the alias of SPL-6895 (owner msgs 58b65193,
-- 255b1d71: paused stored and shown as onhold).
--   paused  04-paused: held by a pause of its discussion or of its lane;
--                      the pause's resume sets the previous status back
--   onhold  06-onhold: held on purpose by a person, unchanged
-- Order: 01-eval, 02-todo, 03-wip, 03-diss, 04-paused, 05-blocked,
-- 06-onhold, 07-qas, 09-done. One global CHECK, as rdb 0061.
--
-- The issues a live discussion pause holds today (rows of
-- topic_pause_issues still onhold) become paused, so the resume, which now
-- restores a held issue that is paused, still finds them. An issue moved
-- out of onhold by hand while paused is left as it is, as the resume does.

ALTER TABLE issues DROP CONSTRAINT issues_status_check;
ALTER TABLE issues ADD CONSTRAINT issues_status_check CHECK (status IN
    ('eval', 'todo', 'wip', 'diss', 'paused', 'blocked', 'onhold', 'qas', 'done',
     'backlog', 'in_progress', 'in_review', 'canceled'));

UPDATE issues i SET status = 'paused'
  FROM topic_pause_issues p
 WHERE i.tenant_id = p.tenant_id AND i.number = p.number
   AND i.status = 'onhold';
