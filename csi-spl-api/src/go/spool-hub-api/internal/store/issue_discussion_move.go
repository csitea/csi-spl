package store

import (
	"context"
	"sort"
	"time"

	"github.com/jackc/pgx/v5"
)

// Re-incarnate a discussion (spec 034, section "Re-incarnate a discussion",
// SPL-8900; owner HUM-10, t1 35d083a3): the open issues of the old topic
// move to the new one. An issue is open while it is live (not deleted, not
// archived) and its status is not done or diss (IssueClosed). A move links
// the new topic and drops the old link in one transaction; a closed issue
// keeps its old link, and a link to another workspace's topic (the
// operator's, SPL-5126) is never touched.

// IssueDiscussionMover is the store side of the move.
type IssueDiscussionMover interface {
	// MoveOpenIssueDiscussions moves every open issue of tenant that links
	// topic from to topic to, as by at now, and answers the issue numbers it
	// moved, ascending. Two moves at once move each issue once.
	MoveOpenIssueDiscussions(ctx context.Context, tenant, from, to, by string, now time.Time) ([]int, error)
}

var (
	_ IssueDiscussionMover = (*Memory)(nil)
	_ IssueDiscussionMover = (*Postgres)(nil)
)

// MoveOpenIssueDiscussions moves the open issues of topic from to topic to (on the Memory store).
func (s *Memory) MoveOpenIssueDiscussions(_ context.Context, tenant, from, to, by string, now time.Time) ([]int, error) {
	if !canonUUIDRe.MatchString(from) || !canonUUIDRe.MatchString(to) || from == to {
		return nil, invalidIssue("from and to must be two different topic ids")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.iss.init()
	moved := []int{}
	for n, ls := range s.iss.links[tenant] {
		row, live := s.iss.rows[tenant][n]
		if !live || IssueClosed(NormalizeIssueStatus(row.Status)) {
			continue
		}
		if next, ok := movedLinks(ls, from, to, by, now); ok {
			s.iss.setLinks(tenant, n, next)
			moved = append(moved, n)
		}
	}
	sort.Ints(moved)
	return moved, nil
}

// movedLinks is ls with its own-workspace link to from replaced by a link to
// to (kept where it was when ls already links to); false when ls has no
// such link.
func movedLinks(ls []IssueDiscussion, from, to, by string, now time.Time) ([]IssueDiscussion, bool) {
	has, hasTo := false, false
	for _, l := range ls {
		has = has || (l.TaskID == from && l.OriginTenant == "")
		hasTo = hasTo || (l.TaskID == to && l.OriginTenant == "")
	}
	if !has {
		return nil, false
	}
	out := []IssueDiscussion{}
	for _, l := range ls {
		if l.TaskID != from || l.OriginTenant != "" {
			out = append(out, l)
		}
	}
	if !hasTo {
		out = append(out, IssueDiscussion{TaskID: to, LinkedBy: by, LinkedAt: now})
	}
	return out, true
}

// moveOpenIssuesLockSQL locks the old topic's own-workspace links of the
// tenant's open issues: $1 tenant, $2 from. A link a concurrent move deleted
// is skipped once its lock is released (READ COMMITTED re-check).
const moveOpenIssuesLockSQL = `SELECT d.number FROM issue_discussions d
	JOIN issues i ON i.tenant_id = d.tenant_id AND i.number = d.number
	WHERE d.tenant_id = $1 AND d.task_id = $2 AND d.origin_tenant IS NULL
	  AND i.deleted_at IS NULL AND i.archived_at IS NULL AND i.status NOT IN ('done', 'diss')
	ORDER BY d.number
	FOR UPDATE OF d`

// MoveOpenIssueDiscussions moves the open issues of topic from to topic to (on Postgres).
func (s *Postgres) MoveOpenIssueDiscussions(ctx context.Context, tenant, from, to, by string, now time.Time) ([]int, error) {
	if !canonUUIDRe.MatchString(from) || !canonUUIDRe.MatchString(to) || from == to {
		return nil, invalidIssue("from and to must be two different topic ids")
	}
	moved := []int{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, moveOpenIssuesLockSQL, tenant, from)
		if err != nil {
			return err
		}
		nums, err := scanNumbers(rows)
		if err != nil {
			return err
		}
		mv := issueLinkMove{tenant: tenant, from: from, to: to, by: by, now: now}
		for _, n := range nums {
			ok, err := mv.one(ctx, tx, n)
			if err != nil {
				return err
			}
			if ok {
				moved = append(moved, n)
			}
		}
		return nil
	})
	if err != nil {
		return nil, issueDiscussionErr(err)
	}
	return moved, nil
}

// issueLinkMove is one move: tenant's links to from go to to, by at now.
type issueLinkMove struct {
	tenant, from, to, by string
	now                  time.Time
}

// one drops issue n's link to from and links to; false when the old link
// was already gone (another move took it first).
func (m issueLinkMove) one(ctx context.Context, tx pgx.Tx, n int) (bool, error) {
	tag, err := tx.Exec(ctx, `DELETE FROM issue_discussions WHERE tenant_id = $1 AND number = $2 AND task_id = $3 AND origin_tenant IS NULL`,
		m.tenant, n, m.from)
	if err != nil || tag.RowsAffected() == 0 {
		return false, err
	}
	_, err = tx.Exec(ctx, `INSERT INTO issue_discussions (tenant_id, number, task_id, linked_by, linked_at)
		VALUES ($1, $2, $3, $4, $5) ON CONFLICT (tenant_id, number, task_id) DO NOTHING`,
		m.tenant, n, m.to, m.by, m.now.UTC().Truncate(time.Microsecond))
	return err == nil, err
}
