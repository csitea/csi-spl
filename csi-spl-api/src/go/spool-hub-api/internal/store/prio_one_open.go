package store

import (
	"context"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5"
)

// The unfinished issues of the priority-1 discussions (spec 150 3.4.1,
// SPL-9515; owner HUM-10, t1 587aedf5, msg 682cfe6f: "You should not start
// anything prio non 1 unlesd you have finnished ALL of the prio 1
// discussions with all of their topics"). The placer starts nothing below
// priority 1 while this list is not empty.
//
// An issue is finished when it is done or diss (IssueClosed), archived or
// deleted; every other status (eval, todo, wip, blocked, onhold, qas) is not.
// An archived discussion is over: its archive already closed its open issues
// (issue_follow.go). An issue's default discussion and a link to another
// workspace's topic made by the operator route (OriginTenant) are no link of
// the discussion, as in the priority follow.

// PrioOneIssue is one unfinished issue linked to a discussion set to
// priority 1: PrioTenant and SetBy are the priority row's workspace and
// setter, TaskID the discussion, IssueTenant and Key the issue's.
type PrioOneIssue struct {
	PrioTenant, SetBy, TaskID string
	IssueTenant, Key          string
}

// PrioOneOpen is implemented by Memory and Postgres.
type PrioOneOpen interface {
	// PrioOneOpenIssues reads them in one query: tenant's own, or with all
	// (the operator workspace's caller only) those of every live workspace.
	// A discussion set to 1 in two workspaces answers a row for each.
	PrioOneOpenIssues(ctx context.Context, tenant string, all bool) ([]PrioOneIssue, error)
}

var (
	_ PrioOneOpen = (*Memory)(nil)
	_ PrioOneOpen = (*Postgres)(nil)
)

// PrioOneOpenIssues implements PrioOneOpen on the Memory store.
func (s *Memory) PrioOneOpenIssues(_ context.Context, tenant string, all bool) ([]PrioOneIssue, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.iss.init()
	out := []PrioOneIssue{}
	for k, p := range s.topicPrio {
		if p.Priority != TopicPriorityMin || (!all && k[0] != tenant) || k[1] == IssueDiscussionDefault(k[0]) || s.cardArchivedLocked(k[1], tenant, all) {
			continue
		}
		for tn, rows := range s.iss.rows { // an archived or deleted issue is not in rows
			if !all && tn != tenant {
				continue
			}
			for n, i := range rows {
				if IssueClosed(NormalizeIssueStatus(i.Status)) || !linksTopic(s.iss.linksOf(tn, n), k[1]) {
					continue
				}
				out = append(out, PrioOneIssue{PrioTenant: k[0], SetBy: p.SetBy, TaskID: k[1], IssueTenant: tn, Key: IssueKey(s.iss.prefixOf(tn), n)})
			}
		}
	}
	sort.Slice(out, func(a, b int) bool {
		x, y := out[a], out[b]
		return x.TaskID+x.PrioTenant+x.IssueTenant+x.Key < y.TaskID+y.PrioTenant+y.IssueTenant+y.Key
	})
	return out, nil
}

// cardArchivedLocked: the topic's opening message is archived in tenant, or
// with all in any workspace (what row level security leaves Postgres to
// read); mu held.
func (s *Memory) cardArchivedLocked(task, tenant string, all bool) bool {
	for k, m := range s.messages {
		if k[1] == task && (all || k[0] == tenant) && !m.ArchivedAt.IsZero() {
			return true
		}
	}
	return false
}

func linksTopic(ls []IssueDiscussion, task string) bool {
	for _, l := range ls {
		if l.OriginTenant == "" && strings.EqualFold(l.TaskID, task) {
			return true
		}
	}
	return false
}

// prioOneOpenSQL runs in the caller's scope: the workspace's own rows, or
// every workspace's in the operator scope. The tenants join gives each probe
// of issue_discussions its index (tenant_id, task_id). gone is the archived
// ones of those discussions, read once per discussion and workspace: asked in
// the last WHERE it was read again for every issue link (SPL-9751,
// TestPrioOneOpenReadsHeadsOncePerTopic).
const prioOneOpenSQL = `WITH p AS MATERIALIZED (
		SELECT tenant_id, task_id, set_by FROM topic_priorities
		WHERE priority = 1 AND task_id <> issue_discussion_default(tenant_id)),
	gone AS MATERIALIZED (
		SELECT h.task_id FROM (SELECT DISTINCT task_id FROM p) q
		CROSS JOIN tenants a
		JOIN topic_heads h ON h.tenant_id = a.tenant_id AND h.task_id = q.task_id
		WHERE h.card_archived)
	SELECT p.tenant_id, p.set_by, p.task_id::text, i.tenant_id,
		COALESCE((SELECT c.prefix FROM issue_counters c WHERE c.tenant_id = i.tenant_id), 'SPL'), i.number
	FROM p
	JOIN tenants t ON t.archived_at IS NULL
	JOIN issue_discussions d ON d.tenant_id = t.tenant_id AND d.task_id = p.task_id AND d.origin_tenant IS NULL
	JOIN issues i ON i.tenant_id = d.tenant_id AND i.number = d.number
	WHERE i.status NOT IN ('done', 'diss') AND i.archived_at IS NULL AND i.deleted_at IS NULL
	  AND NOT EXISTS (SELECT 1 FROM gone WHERE gone.task_id = p.task_id)
	ORDER BY 3, 1, 4, 6`

// PrioOneOpenIssues implements PrioOneOpen on Postgres.
func (s *Postgres) PrioOneOpenIssues(ctx context.Context, tenant string, all bool) ([]PrioOneIssue, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	out := []PrioOneIssue{}
	each := func(r pgx.Rows) error {
		var i PrioOneIssue
		var prefix string
		var n int
		if err := r.Scan(&i.PrioTenant, &i.SetBy, &i.TaskID, &i.IssueTenant, &prefix, &n); err != nil {
			return err
		}
		i.Key = IssueKey(prefix, n)
		out = append(out, i)
		return nil
	}
	var err error
	if all {
		err = s.asOperatorQuery(ctx, prioOneOpenSQL, nil, each)
	} else {
		err = s.queryTenant(ctx, tenant, prioOneOpenSQL, nil, each)
	}
	return out, err
}
