package store

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// insertBurn writes one commit_token_burn row: $4 vendor, $5 part, $6
// tokens_metered, $7 tokens_cache_read, $8 slice_to, $9 commit_time_source.
const insertBurn = `INSERT INTO commit_token_burn (tenant_id, repo_slug, sha, vendor, day_bucket, part, issue_key, agent_id,
	tokens_metered, tokens_cache_read, slice_from, slice_to, commit_time_source)
	VALUES ($1, $2, $3, $4, '2026-12-01', $5, 'SPL-1', 'c-100', $6, $7, '2026-12-01T10:00:00Z', $8::timestamptz, $9)`

// TestRLSCommitTokenBurn (rdb 0449, spec 143 section 8.7, T070): a second
// row of one (commit, vendor, day, part) is 23505, a commit release_notes
// does not hold 23503, a value outside a CHECK 23514. Only the operator scope
// reads or writes: the workspace's own scope reads 0 rows, its INSERT is
// 42501, its UPDATE / DELETE reach 0. Deleting the note takes its rows. No
// store API yet (T071), so the rows are written raw.
func TestRLSCommitTokenBurn(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	a, b := newTenant(t, pg), newTenant(t, pg)
	repo, sha, now := "csitea/repo-"+a, randSHA(), time.Now().UTC()
	if err := pg.PutReleaseNotes(ctx, a, repo, []ReleaseNote{noteOK(sha, "", now)}, now); err != nil {
		t.Fatal(err)
	}
	const to, before = "2026-12-01T10:30:00Z", "2026-12-01T09:59:59Z"
	for _, c := range []struct {
		name string
		args []any
		want string // SQLSTATE, "" = accepted
	}{
		{"a slice", []any{a, repo, sha, "claude", "slice", 100, 5, to, "push_log"}, ""},
		{"the same key again", []any{a, repo, sha, "claude", "slice", 7, 0, to, "push_log"}, "23505"},
		{"its tail", []any{a, repo, sha, "claude", "tail", 0, 0, to, "committer_date"}, ""},
		{"its prior lane", []any{a, repo, sha, "claude", "prior_lane", 1, 0, to, "push_log"}, ""},
		{"another vendor", []any{a, repo, sha, "grok", "slice", 1, 0, to, "push_log"}, ""},
		{"an unknown sha", []any{a, repo, randSHA(), "claude", "slice", 1, 0, to, "push_log"}, "23503"},
		{"the sha under another workspace", []any{b, repo, sha, "claude", "slice", 1, 0, to, "push_log"}, "23503"},
		{"an unknown part", []any{a, repo, sha, "agy", "whole", 1, 0, to, "push_log"}, "23514"},
		{"an unknown vendor", []any{a, repo, sha, "nobody", "slice", 1, 0, to, "push_log"}, "23514"},
		{"negative tokens", []any{a, repo, sha, "agy", "slice", -1, 0, to, "push_log"}, "23514"},
		{"negative cache tokens", []any{a, repo, sha, "agy", "slice", 1, -1, to, "push_log"}, "23514"},
		{"a slice that ends before it starts", []any{a, repo, sha, "agy", "slice", 1, 0, before, "push_log"}, "23514"},
		{"an unknown time source", []any{a, repo, sha, "agy", "slice", 1, 0, to, "guess"}, "23514"},
	} {
		err := pg.asOperator(ctx, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, insertBurn, c.args...)
			return err
		})
		if (err == nil) != (c.want == "") || (err != nil && pgCode(err) != c.want) {
			t.Errorf("%s: %v, want SQLSTATE %q", c.name, err, c.want)
		}
	}
	const tb = "commit_token_burn"
	for _, c := range []struct {
		scope, tenant string
		want          int
	}{{"operator", "", 4}, {"tenant", a, 0}, {"tenant", b, 0}, {"empty", "", 0}, {"none", "", 0}} {
		if got := scopedCount(t, pg, c.scope, c.tenant, "", tb, a); got != c.want {
			t.Errorf("%s %s reads %d rows, want %d", c.scope, c.tenant, got, c.want)
		}
	}
	if _, err := pg.execTenant(ctx, a, insertBurn, a, repo, sha, "qwen", "slice", 1, 0, to, "push_log"); pgCode(err) != "42501" {
		t.Errorf("a row written in the workspace's own scope: %v (want 42501)", err)
	}
	for _, w := range []string{`UPDATE commit_token_burn SET tokens_metered = 0`, `DELETE FROM commit_token_burn`} {
		if tag, err := pg.execTenant(ctx, a, w); err != nil || tag.RowsAffected() != 0 {
			t.Errorf("the workspace's scope: %s reached %d rows: %v", w, tag.RowsAffected(), err)
		}
	}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `DELETE FROM release_notes WHERE tenant_id = $1 AND sha = $2`, a, sha)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if got := scopedCount(t, pg, "operator", "", "", tb, a); got != 0 {
		t.Errorf("after the note's delete %d rows remain, want 0", got)
	}
}
