-- 0449_commit_token_burn.sql - the tokens each landed commit used (spec 143
-- section 8.7, row T070, SPL-9965). Forward-only, additive.
--
-- One row per (commit, vendor, day, part). part: 'slice' is written when the
-- commit lands, 'tail' onto the lane's last commit when the lane closes,
-- 'prior_lane' onto an issue's first landed commit for a lane that landed
-- nothing. slice_from / slice_to keep the cut of the minute rows, which are
-- pruned after 30 days. No reader and no writer yet (rows T071 to T076).
--
-- The commit is named by release_notes' key (tenant_id, repo_slug, sha, rdb
-- 0281): sha alone is no longer unique there, so no foreign key can name it
-- alone (spec 143 releases-projects.md A2). The foreign key cascades, and
-- through release_notes a workspace delete reaches these rows.
--
-- RLS: the operator scope only, read and write (spec 143 section 0 poll 4).
-- A workspace's own scope reads and writes 0 rows. operator_select's
-- predicate also lets the workspace delete's counting door (rdb 0414) see
-- the rows; it needs the SELECT grant below (as 0423, 0428, 0448).
--
-- Runtime grants: the default privileges of spool-hub-roles/runtime-grants.sql.
-- Live-data safety: a new empty table; the foreign key takes a short lock on
-- release_notes, hence lock_timeout.
-- DEPLOY ORDER: none; the running hub does not read the table.

SET LOCAL lock_timeout = '5s';

CREATE TABLE IF NOT EXISTS commit_token_burn (
    tenant_id          text        NOT NULL,
    repo_slug          text        NOT NULL,
    sha                text        NOT NULL,
    vendor             text        NOT NULL CHECK (vendor IN ('claude', 'mistral', 'grok', 'agy', 'qwen')),
    day_bucket         date        NOT NULL,
    part               text        NOT NULL CHECK (part IN ('slice', 'tail', 'prior_lane')),
    issue_key          text        NOT NULL,
    agent_id           text        NOT NULL,
    tokens_metered     bigint      NOT NULL CHECK (tokens_metered >= 0),
    tokens_cache_read  bigint      NOT NULL DEFAULT 0 CHECK (tokens_cache_read >= 0),
    slice_from         timestamptz NOT NULL,
    slice_to           timestamptz NOT NULL,
    commit_time_source text        NOT NULL CHECK (commit_time_source IN ('push_log', 'committer_date')),
    created_at         timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant_id, repo_slug, sha, vendor, day_bucket, part),
    CONSTRAINT commit_token_burn_slice_order CHECK (slice_to >= slice_from),
    CONSTRAINT commit_token_burn_note_fk FOREIGN KEY (tenant_id, repo_slug, sha)
        REFERENCES release_notes (tenant_id, repo_slug, sha) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS commit_token_burn_issue ON commit_token_burn (issue_key);
CREATE INDEX IF NOT EXISTS commit_token_burn_agent ON commit_token_burn (agent_id);
CREATE INDEX IF NOT EXISTS commit_token_burn_day ON commit_token_burn (day_bucket);

ALTER TABLE commit_token_burn ENABLE ROW LEVEL SECURITY;
ALTER TABLE commit_token_burn FORCE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS operator_select ON commit_token_burn;
CREATE POLICY operator_select ON commit_token_burn FOR SELECT
    USING (current_setting('app.rls_scope', true) = 'operator');
DROP POLICY IF EXISTS operator_write ON commit_token_burn;
CREATE POLICY operator_write ON commit_token_burn FOR ALL
    USING (current_setting('app.rls_scope', true) = 'operator')
    WITH CHECK (current_setting('app.rls_scope', true) = 'operator');

GRANT SELECT ON commit_token_burn TO spool_workspace_counter;
