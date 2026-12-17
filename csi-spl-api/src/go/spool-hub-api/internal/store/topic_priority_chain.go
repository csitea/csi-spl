package store

import (
	"context"
	"strconv"
	"strings"
	"time"
)

// A topic's priority reaches the whole chain (spec 153 3.34, SPL-8085,
// rdb 0390; owner HUM-10, t1 343d150f, msg 4302970b: "it MUST get reflected
// to the wole chain - discussion - linked inssues , lanes , use db
// triggers"). On Postgres the trigger topic_priority_chain does it in the
// statement that sets the row; the Memory store does the same here, under
// the same lock as the set:
//   - every open issue that links the topic, or is the issue of an open lane
//     on it, takes the highest set priority of all its topics (its links and
//     its lanes' topics), unless its own change is as new as all of them;
//   - every waiting ask with no discussion whose topic is
//     dispatch-<topic8> takes the topic as its discussion, unless another
//     set topic of the workspace starts the same.

// LaneTopicLinks reads the open lanes' topics of a workspace's issues: the
// lane-to-topic link of rdb 0390 (fleet_lanes.topic_task, issue_number).
type LaneTopicLinks interface {
	// LaneIssueTopics answers, for each of numbers (nil: every one) that is
	// the issue of an open lane (live or paused) in tenant, the lanes'
	// topics (lower case uuids), sorted, without repeats. A lane whose key
	// carries another workspace's prefix or whose topic is no uuid is none.
	LaneIssueTopics(ctx context.Context, tenant string, numbers []int) (map[int][]string, error)
}

// TopicPriorityPrefixes finds a set topic by its first 8 hex digits, the
// short id of a dispatch-<topic8> task.
type TopicPriorityPrefixes interface {
	// SetTopicsByPrefix answers up to limit set topics of tenant whose id
	// starts with prefix (8 hex digits), sorted; none for another shape.
	SetTopicsByPrefix(ctx context.Context, tenant, prefix string, limit int) ([]string, error)
}

var (
	_ LaneTopicLinks        = (*Memory)(nil)
	_ LaneTopicLinks        = (*Postgres)(nil)
	_ TopicPriorityPrefixes = (*Memory)(nil)
	_ TopicPriorityPrefixes = (*Postgres)(nil)
)

// laneIssueNumber is the number of a lane's issue key when its prefix is
// prefix, else 0.
func laneIssueNumber(key, prefix string) int {
	p, n, ok := strings.Cut(key, "-")
	if !ok || p != prefix || !LaneIssueRe.MatchString(key) {
		return 0
	}
	num, _ := strconv.Atoi(n)
	return num
}

// laneIssueTopicsLocked is LaneIssueTopics on the Memory store; mu held.
func (s *Memory) laneIssueTopicsLocked(tenant string) map[int][]string {
	s.iss.init()
	prefix := s.iss.prefixOf(tenant)
	out := map[int][]string{}
	for k, l := range s.lanes {
		if k[0] != tenant || l.State == LaneDone {
			continue
		}
		topic := strings.ToLower(l.Topic)
		n := laneIssueNumber(l.IssueKey, prefix)
		if n == 0 || !canonUUIDRe.MatchString(topic) {
			continue
		}
		out[n] = addSorted(out[n], topic)
	}
	return out
}

// addSorted inserts v into the sorted xs once.
func addSorted(xs []string, v string) []string {
	for i, x := range xs {
		if x == v {
			return xs
		}
		if x > v {
			return append(xs[:i], append([]string{v}, xs[i:]...)...)
		}
	}
	return append(xs, v)
}

// LaneIssueTopics implements LaneTopicLinks.
func (s *Memory) LaneIssueTopics(_ context.Context, tenant string, numbers []int) (map[int][]string, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	all := s.laneIssueTopicsLocked(tenant)
	if numbers == nil {
		return all, nil
	}
	out := map[int][]string{}
	for _, n := range numbers {
		if ts, ok := all[n]; ok {
			out[n] = ts
		}
	}
	return out, nil
}

// SetTopicsByPrefix implements TopicPriorityPrefixes.
func (s *Memory) SetTopicsByPrefix(_ context.Context, tenant, prefix string, limit int) ([]string, error) {
	out := []string{}
	if err := checkTenant(tenant); err != nil || !TopicPrefixRe.MatchString(prefix) {
		return out, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for k := range s.topicPrio {
		if k[0] == tenant && strings.HasPrefix(k[1], prefix) {
			out = addSorted(out, k[1])
		}
	}
	if len(out) > limit {
		out = out[:limit]
	}
	return out, nil
}

// topicPriorityChainLocked is the Memory twin of the rdb 0390 trigger, for
// the set row p; mu held.
func (s *Memory) topicPriorityChainLocked(p TopicPriority) {
	s.chainIssuesLocked(p, p.SetAt)
	s.chainAsksLocked(p)
}

// issueTopicsLocked is every topic issue n of tenant takes a priority from:
// its own workspace's links (not the default discussion) and its open
// lanes' topics.
func (s *Memory) issueTopicsLocked(tenant string, n int, lanes map[int][]string) []string {
	def := strings.ToLower(IssueDiscussionDefault(tenant))
	out := append([]string{}, lanes[n]...)
	for _, l := range s.iss.links[tenant][n] {
		if k := strings.ToLower(l.TaskID); l.OriginTenant == "" && k != def {
			out = addSorted(out, k)
		}
	}
	return out
}

// chainIssuesLocked is step 1 of rdb 0390: the issues of one set move. It
// walks s.iss.rows only, so it skips what the SQL's deleted_at / archived_at
// IS NULL skips: a deleted or archived issue lives in s.iss.gone /
// s.iss.archived instead (SPL-8119, TestTopicPriorityChainSkipsArchived).
func (s *Memory) chainIssuesLocked(p TopicPriority, now time.Time) {
	tenant := p.TenantID
	lanes := s.laneIssueTopicsLocked(tenant)
	for n, row := range s.iss.rows[tenant] {
		topics := s.issueTopicsLocked(tenant, n, lanes)
		if !containsString(topics, p.TaskID) || row.Status == IssueDone || row.Status == IssueDiss {
			continue
		}
		best, newest := 0, time.Time{}
		for _, t := range topics {
			if q, ok := s.topicPrio[[2]string{tenant, t}]; ok {
				if best == 0 || q.Priority < best {
					best = q.Priority
				}
				if q.SetAt.After(newest) {
					newest = q.SetAt
				}
			}
		}
		own, stamped := s.iss.ownPriorityAtLocked(tenant, row) // rdb 0446: the stamp, else a chosen creation (SPL-8291)
		if best == 0 || best == row.Priority || (stamped && !own.Before(newest)) {
			continue
		}
		was := copyIssue(row)
		row = copyIssue(row)
		row.Priority, row.UpdatedBy, row.UpdatedAt = best, p.SetBy, now
		s.iss.rows[tenant][n] = row
		s.iss.recordLocked(tenant, n, issueChanges(was, row)...)
	}
}

func containsString(xs []string, v string) bool {
	for _, x := range xs {
		if x == v {
			return true
		}
	}
	return false
}

// chainAsksLocked is step 2 of rdb 0390: the waiting asks of the set's
// dispatch topic take it as their discussion.
func (s *Memory) chainAsksLocked(p TopicPriority) {
	short := p.TaskID[:8]
	for k := range s.topicPrio {
		if k[0] == p.TenantID && k[1] != p.TaskID && strings.HasPrefix(k[1], short) {
			return
		}
	}
	for k, a := range s.asks {
		if k[0] != p.TenantID || a.Discussion != "" || a.Topic != "dispatch-"+short {
			continue
		}
		switch a.State {
		case "open", "acked", "queued", "paused":
			a.Discussion = p.TaskID
			s.asks[k] = a
		}
	}
}
