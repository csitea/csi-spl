package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// The idle topic heads of a workspace (spec 166 section 3.2, build row B5,
// SPL-4323): the hub's read-only half of the zombie sweep. Conditions 1, 2
// and 6 of 3.2 are this query; 3-5 (asks, lanes, issues) are the box sweep's
// (row B6). It reads topic_heads (rdb 0144) and topic_priorities (rdb 0214),
// and messages, issues and topic_head_parts to leave out what no archive can
// take (SPL-9117), and writes nothing.

// ZombieTopic is one idle topic head: its task id, its latest line's time and
// msg_id. LastMsgID lets a box whose own tail misses that line (a post routed
// only to another box) see that it does (spec 041 section 7, SPL-5520 R7 W1).
type ZombieTopic struct {
	TaskID    string    `json:"task_id"`
	LastAt    time.Time `json:"last_at"`
	LastMsgID string    `json:"last_msg_id"`
}

// ZombieTopicsQuery is one read of the idle heads: the workspace, the idle
// cut, the hub's now (what is still in retention), at most Limit candidates,
// the young end first when Newest, only the topics any agent may post in
// when Open (zombieTopicsOpen).
type ZombieTopicsQuery struct {
	Tenant     string
	IdleBefore time.Time
	Now        time.Time
	Limit      int
	Newest     bool
	Open       bool
}

// ZombieTopicsResult is the candidates and the idle heads left out because
// no archive can take them (SPL-9117): Expiring has no opening card and no
// anchor in retention (the archive answers not_found, SPL-7367 / SPL-7775),
// IssueTopic is an issue's discussion or a #issues topic (issue_topic). The
// two counts cover every such head, not only Limit of them.
type ZombieTopicsResult struct {
	Topics     []ZombieTopic
	Expiring   int
	IssueTopic int
}

// ZombieTopicLister is implemented by Postgres only: the heads exist there.
type ZombieTopicLister interface {
	// ZombieTopics answers at most q.Limit topics of q.Tenant, oldest last_at
	// first (newest first when q.Newest is set), whose head is not
	// card-archived, whose latest line is before q.IdleBefore, that are no DM
	// thread (dm_last_at IS NULL), that have no topic_priorities row, that
	// still have a card or an anchor in retention and that are no issue's
	// discussion; the last two are counted instead (ZombieTopicsResult).
	ZombieTopics(ctx context.Context, q ZombieTopicsQuery) (ZombieTopicsResult, error)
}

var _ ZombieTopicLister = (*Postgres)(nil)

// zombieTopicsWhere is conditions 1, 2 and 6 of spec 166 3.2, and the two
// facts the archive refuses on, per head: kept = a row in retention that
// TaskCard (is_parent = 1) or TaskAnchor (no loop row) would answer; issue =
// an issues row of the task (TaskCard.IssueTopic) or a part in #issues.
const zombieTopicsWhere = `WITH c AS (SELECT h.task_id, h.last_at, h.last_msg_id,
	    EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = h.tenant_id AND m.task_id = h.task_id
	        AND m.expires_at > $4 AND (m.is_parent = 1 OR m.loop_id IS NULL)) AS kept,
	    (EXISTS (SELECT 1 FROM issues i WHERE i.tenant_id = h.tenant_id AND i.task_id = h.task_id)
	      OR EXISTS (SELECT 1 FROM topic_head_parts p WHERE p.tenant_id = h.tenant_id AND p.task_id = h.task_id
	        AND p.channel = 'issues')) AS issue
	FROM topic_heads h
	WHERE h.tenant_id = $1 AND h.last_at < $2 AND NOT h.card_archived AND h.dm_last_at IS NULL
	  AND NOT EXISTS (SELECT 1 FROM topic_priorities p WHERE p.tenant_id = h.tenant_id AND p.task_id = h.task_id)`

// zombieTopicsOpen is scope=open (spec 041 section 7, SPL-5520 R7 W4): the
// archive suggestion polls only a topic any desk agent may post in. Out: a
// topic in no channel; one with a part in #lobby (a welcome topic: the desk
// answers it in a DM), in a member-only (is_private), humans-only, AI-off
// (its own switch, else the workspace default channel_ai_agents) or
// private-scope channel; one with a private-scope line (topic scope, rdb 0219).
const zombieTopicsOpen = `
	  AND EXISTS (SELECT 1 FROM topic_head_parts p WHERE p.tenant_id = h.tenant_id AND p.task_id = h.task_id AND p.channel IS NOT NULL)
	  AND NOT EXISTS (SELECT 1 FROM topic_head_parts p
	        LEFT JOIN channels c ON c.tenant_id = p.tenant_id AND c.channel_id = p.channel
	        WHERE p.tenant_id = h.tenant_id AND p.task_id = h.task_id AND p.channel IS NOT NULL
	          AND (p.channel = 'lobby' OR c.is_private OR c.humans_only_at IS NOT NULL OR c.is_private_scope
	            OR COALESCE(c.ai_agents, (SELECT tn.settings->'channel_ai_agents' <> 'false'::jsonb
	                 FROM tenants tn WHERE tn.tenant_id = h.tenant_id), true) IS FALSE))
	  AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.tenant_id = h.tenant_id AND m.task_id = h.task_id AND m.is_private_scope)`

// zombieTopicsTail closes c: the counts over every head of c, and at most
// $3 candidates (kept, no issue) in the order asked. One row with a NULL
// task when there is no candidate, so the counts always come back.
// Oldest walks topic_heads_last (tenant_id, last_at DESC) from the old end,
// newest from the young end (spec 041 section 7, the archive suggestion: a
// backlog over the limit hid the newest idle topics).
const (
	zombieTopicsTail = `),
	n AS (SELECT count(*) FILTER (WHERE NOT c.kept) AS expiring,
	    count(*) FILTER (WHERE c.kept AND c.issue) AS issue_topic FROM c)
	SELECT x.task_id::text, x.last_at, x.last_msg_id::text, n.expiring, n.issue_topic
	FROM n LEFT JOIN LATERAL (SELECT c.task_id, c.last_at, c.last_msg_id FROM c WHERE c.kept AND NOT c.issue`
	zombieTopicsOldest = "\n\tORDER BY c.last_at, c.task_id\n\tLIMIT $3) x ON true\n\tORDER BY x.last_at, x.task_id"
	zombieTopicsNewest = "\n\tORDER BY c.last_at DESC, c.task_id DESC\n\tLIMIT $3) x ON true\n\tORDER BY x.last_at DESC, x.task_id DESC"
)

// ZombieTopics implements ZombieTopicLister, in the workspace's own scope.
func (s *Postgres) ZombieTopics(ctx context.Context, q ZombieTopicsQuery) (ZombieTopicsResult, error) {
	out := ZombieTopicsResult{Topics: []ZombieTopic{}}
	sql, order := zombieTopicsWhere, zombieTopicsOldest
	if q.Open {
		sql += zombieTopicsOpen
	}
	if q.Newest {
		order = zombieTopicsNewest
	}
	sql += zombieTopicsTail + order
	args := []any{q.Tenant, q.IdleBefore.UTC(), q.Limit, q.Now.UTC()}
	err := s.queryTenant(ctx, q.Tenant, sql, args, func(r pgx.Rows) error {
		var task, last *string
		var at *time.Time
		if err := r.Scan(&task, &at, &last, &out.Expiring, &out.IssueTopic); err != nil || task == nil {
			return err
		}
		out.Topics = append(out.Topics, ZombieTopic{TaskID: *task, LastAt: at.UTC(), LastMsgID: deref(last)})
		return nil
	})
	if err != nil {
		return ZombieTopicsResult{}, err
	}
	return out, nil
}
