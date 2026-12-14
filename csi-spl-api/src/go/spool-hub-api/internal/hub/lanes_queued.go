package hub

import (
	"cmp"
	"context"
	"regexp"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Every Lanes row names its issue, its discussion and its workspace (spec
// 153 v1.3 section 3.8, SPL-3818; owner HUM-10, csitea a1ae72a7 msgs
// 80e92ffb + a6c87420, t1 f94e07bf msgs 77d5b3ab, 33f8eecb, 67c63b8d):
//
//   - a spawn ask the placer holds (state queued) is a row too, state
//     "queued", after the live lanes, in the queue's order: the owner was
//     told a lane was coming and saw none;
//   - every row carries the workspace it belongs to, the last column of the
//     Lanes table: the workspace holding its topic, else the operator
//     workspace, where the row lives.
//
// An ask's topic is its topic when a full uuid, else the 8 hex of a
// dispatch-<topic8> topic resolved as a lane put resolves it (laneTopic):
// the operator's topic first, else the one topic of another workspace,
// else (SPL-8006) the ask's discussion, the owner topic it works for: on
// prd 2026-12-14 34 of 44 queued asks named no hub topic (a dispatch-<word>
// or another task), 29 of them with their discussion. Neither (gc-sat with
// no discussion) names no topic.

const laneStateQueued = "queued"

// askDispatchRe is an ask topic that names its hub topic by 8 hex.
var askDispatchRe = regexp.MustCompile(`^dispatch-([0-9a-f]{8})$`)

// queuedLane is one queued ask: its resolved topic, its own issue key, its
// brief's slug (the placement after "<vendor>:", "" for none) and its row
// before links.
type queuedLane struct {
	topic    string
	issueKey string
	brief    string
	row      fleetLaneViewJSON
}

// queuedLanes is the operator workspace's queued asks of fleet, queue order:
// the orch role's line first, by the position the store numbers it
// (askPositions, the order spl_spawn_q_rows prints), then any other role's.
// Each row carries its ask, position, class and discussion, and the ask's
// effective prio with its source (own | discussion | default): the one its
// position ranks by (spec 153 3.31, SPL-6817). The prio starts read only
// (queuedPrioLock*); the operator route opens it (queuedPrioSettable).
func (s *Server) queuedLanes(ctx context.Context, op, fleet string) ([]queuedLane, error) {
	now := s.o.Now()
	as, err := s.o.Store.ListFleetAsks(ctx, op, fleet, "", false, now)
	if err != nil {
		return nil, err
	}
	as = slices.DeleteFunc(as, func(a store.FleetAsk) bool { return a.State != laneStateQueued })
	slices.SortStableFunc(as, func(a, b store.FleetAsk) int {
		if ao, bo := a.Role == fleetQueueRole, b.Role == fleetQueueRole; ao != bo {
			return cmp.Compare(btoi(bo), btoi(ao))
		}
		return cmp.Compare(a.Position, b.Position)
	})
	out, seen := []queuedLane{}, map[string]string{}
	for _, a := range as {
		topic, err := s.askTopic(ctx, op, a.Topic, seen)
		if err != nil {
			return nil, err
		}
		if topic == "" && uuidRe.MatchString(a.Discussion) {
			topic = a.Discussion // SPL-8006: a dispatch-<word> ask links its discussion
		}
		_, brief, _ := strings.Cut(a.Placement, ":")
		out = append(out, queuedLane{topic: topic, issueKey: a.IssueKey, brief: brief, row: queuedRow(a, topic, now)})
	}
	return out, nil
}

// queuedRow is one queued ask's row before links.
func queuedRow(a store.FleetAsk, topic string, now time.Time) fleetLaneViewJSON {
	at := cmp.Or(a.EnqueuedAt, a.CreatedAt)
	vendor, _, _ := strings.Cut(a.Placement, ":")
	v := fleetLaneViewJSON{Vendor: vendor, Scope: a.Summary, TopicID: topic, Issues: []fleetLaneIssueJSON{},
		UpdatedAt: at.UTC().Format(time.RFC3339), AgeS: int64(now.Sub(at).Seconds()), State: laneStateQueued, Wait: a.Reason,
		AskID: a.AskID, Class: a.Class, Discussion: a.Discussion, Priority: a.Priority, PrioritySource: a.PrioritySource,
		PrioLock: queuedPrioLockOperator}
	if a.Role == fleetQueueRole {
		v.Position, v.QueueLen = a.Position, a.QueueLen
	}
	if v.Priority < store.TopicPriorityMin || v.Priority > store.TopicPriorityMax {
		v.Priority, v.PrioritySource = store.TopicPriorityDefault, store.AskPrioDefault
	}
	if a.Discussion == "" {
		v.PrioLock = queuedPrioLockNoDiscussion
	}
	return v
}

func btoi(b bool) int {
	if b {
		return 1
	}
	return 0
}

// queuedLinkRows is what fleetLaneLinks reads for the queued asks on the
// operator route beyond their topics: each ask's own key and its discussion.
func queuedLinkRows(queued []queuedLane) []store.FleetLane {
	out := []store.FleetLane{}
	for _, q := range queued {
		out = append(out, store.FleetLane{Topic: q.row.Discussion, IssueKey: q.issueKey})
	}
	return out
}

// askTopic is the hub topic an ask's topic names, "" for none; seen caches
// the short ids already resolved in this answer.
func (s *Server) askTopic(ctx context.Context, op, topic string, seen map[string]string) (string, error) {
	if uuidRe.MatchString(topic) {
		return topic, nil
	}
	m := askDispatchRe.FindStringSubmatch(topic)
	if m == nil {
		return "", nil
	}
	if got, ok := seen[m[1]]; ok {
		return got, nil
	}
	got, ae := s.laneTopic(ctx, op, m[1])
	if ae != nil {
		return "", ae
	}
	seen[m[1]] = got
	return got, nil
}

// laneDispatchTopics resolves, in place, each lane topic that is a task id
// dispatch-<topic8> to the hub topic it names, as an ask's (askTopic): the
// operator's topic first, else the one topic of another workspace, else ""
// (none, or a prefix two topics share: never a guess). SPL-4705: such a lane
// named no workspace but the operator's.
func (s *Server) laneDispatchTopics(ctx context.Context, tenant string, ls []store.FleetLane) error {
	seen := map[string]string{}
	for i, l := range ls {
		if !askDispatchRe.MatchString(l.Topic) {
			continue
		}
		topic, err := s.askTopic(ctx, tenant, l.Topic, seen)
		if err != nil {
			return err
		}
		ls[i].Topic = topic
	}
	return nil
}

// laneWorkspaces is every workspace's name by id (the id when it has no
// name), and for each of topics the one other workspace than op (archived
// ones aside) that holds it, read in that workspace's own scope. A store
// with no workspace list names nothing.
func (s *Server) laneWorkspaces(ctx context.Context, op string, topics []string) (names, of map[string]string, err error) {
	names, of = map[string]string{}, map[string]string{}
	ws, listed := s.o.Store.(store.OperatorWorkspaces)
	if !listed {
		return names, of, nil
	}
	all, err := ws.ListWorkspaces(ctx)
	if err != nil {
		return nil, nil, err
	}
	d, ok := s.issueDiscussionStore()
	left := slices.DeleteFunc(slices.Clone(topics), func(t string) bool { return !uuidRe.MatchString(t) })
	for _, w := range all {
		names[w.ID] = cmp.Or(w.DisplayName, w.ID)
		if !ok || len(left) == 0 || w.ID == op || !w.ArchivedAt.IsZero() {
			continue
		}
		st, err := d.DiscussionStates(ctx, w.ID, left)
		if err != nil {
			return nil, nil, err
		}
		left = slices.DeleteFunc(left, func(t string) bool {
			if x := st[t]; x.State != "" && x.State != store.DiscussionGone {
				of[t] = w.ID
				return true
			}
			return false
		})
	}
	return names, of, nil
}

// laneLinkRows is the lanes and the queued asks as fleetLaneLinks reads
// them: the topic and the own key of each.
func laneLinkRows(active []store.FleetLane, queued []queuedLane) []store.FleetLane {
	out := slices.Clone(active)
	for _, q := range queued {
		if q.topic != "" {
			out = append(out, store.FleetLane{Topic: q.topic})
		}
	}
	return out
}
