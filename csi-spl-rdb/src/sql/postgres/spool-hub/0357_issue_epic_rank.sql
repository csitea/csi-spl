-- 0357_issue_epic_rank.sql - an epic's manual place in the Issues left
-- panel (spec 039 FR-014.5, plan epic-panel-fr014-round-plan.md row T017a,
-- SPL-7362). Forward-only, idempotent.
--
-- epic_rank, epic_rank_by, epic_rank_at : the level-1 row's place among the
--     open epics of its priority (lower first), who dragged THIS row and
--     when. NULL = never placed. A row ranked only because a drag landed
--     below it has a rank and no epic_rank_by. Ranks use gaps of 1024. A
--     priority or kind change clears epic_rank (store, row T017b).
--
-- Nullable columns, no rewrite, no backfill. The inline CHECK makes Postgres
-- scan issues once under ACCESS EXCLUSIVE to validate it; lock_timeout
-- bounds the wait for that lock. The existing issues RLS policies cover the
-- new columns. No personal data, no secret.
SET LOCAL lock_timeout = '5s';
ALTER TABLE issues ADD COLUMN IF NOT EXISTS epic_rank bigint
    CHECK (epic_rank > 0);
ALTER TABLE issues ADD COLUMN IF NOT EXISTS epic_rank_by text;
ALTER TABLE issues ADD COLUMN IF NOT EXISTS epic_rank_at timestamptz;
