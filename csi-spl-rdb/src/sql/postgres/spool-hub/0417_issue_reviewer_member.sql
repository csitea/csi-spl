-- 0417_issue_reviewer_member.sql — a member can review an issue (SPL-9229, spec
-- 039 section Reviewer). Forward-only; 0347 is not edited, this file
-- supersedes its issues_reviewer_check.
--
-- Owner HUM-10, csitea topic 8ad139df, msg 25d38f55: "HUMANS MUST be able to
-- be the reviewers of issues".
--
--   issues.reviewer  NULL = none; else one agent id, bare or <ID>@<box> (as in
--                    0347), or one member id HUM-<n>, the form issues.assignee
--                    holds a member in. That they are a member of the
--                    workspace is the hub's check (bad_reviewer), as it is for
--                    the assignee. A guest GST-*, a legacy CLE-* and a member
--                    at a box stay refused.
--
-- Widening a CHECK fails no existing row. The statements re-run cleanly.
-- DEPLOY ORDER: before the hub that accepts a member reviewer.

SET LOCAL lock_timeout = '5s';

ALTER TABLE issues DROP CONSTRAINT IF EXISTS issues_reviewer_check;
ALTER TABLE issues ADD CONSTRAINT issues_reviewer_check
    CHECK (reviewer ~ '^(HUM-[0-9]+|[acgmoqu]-(00[1-9]|0[1-9][0-9]|[1-9][0-9]{2})(@[a-z0-9][a-z0-9-]{0,31})?)$');
