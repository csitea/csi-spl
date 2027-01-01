package hub

import (
	"context"
	"slices"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// laneLiveIssueTopics sets, in rows (the view rows of active, index for
// index), the topic id, title and channel of each lane whose topic is
// archived in tenant, or gone (no message left, and of names no other
// workspace holding it), to those of the newest link of its own issue (a key
// of tenant's prefix) to a live topic of tenant the reader may open, the
// default discussion aside (spec 041 section 9, SPL-10390; owner HUM-10, t1
// 1ae1ecaf and 14f43d6c). A role seat, a lane with no topic or no such link
// stays as it is, and so do the row's discussion, prio and workspace. One
// links read and one states read for all rows, the door once per topic; a
// failed read leaves every row as it is and logs one WARN.
func (s *Server) laneLiveIssueTopics(ctx context.Context, tenant, reader string, active []store.FleetLane,
	of map[string]string, rows []fleetLaneViewJSON) {
	is, ok := s.o.Store.(store.Issues)
	d, linked := s.issueDiscussionStore()
	if !ok || !linked {
		return
	}
	prefix, err := is.IssuePrefix(ctx, tenant)
	own, numbers := map[int]int{}, []int{} // row index -> own issue number
	for i, l := range active {
		if n, ok := store.ParseIssueRef(l.IssueKey); ok && err == nil && !laneNoTopic(l) && !laneIsRoleSeat(l) &&
			strings.EqualFold(l.IssueKey, store.IssueKey(prefix, n)) {
			own[i], numbers = n, append(numbers, n)
		}
	}
	links := map[int][]store.IssueDiscussion{}
	if err == nil && len(own) > 0 {
		links, err = d.IssueDiscussionLinks(ctx, tenant, numbers)
	}
	topics := []string{}
	for i, n := range own {
		topics = append(topics, active[i].Topic)
		for _, x := range links[n] {
			topics = append(topics, x.TaskID)
		}
	}
	states := map[string]store.DiscussionState{}
	if err == nil && len(own) > 0 {
		states, err = d.DiscussionStates(ctx, tenant, slices.Compact(slices.Sorted(slices.Values(topics))))
	}
	may, swap, def := map[string]bool{}, map[int]string{}, store.IssueDiscussionDefault(tenant)
	for i, n := range own {
		st := states[active[i].Topic].State
		gone := (st == "" || st == store.DiscussionGone) && of[active[i].Topic] == ""                       // no other workspace holds it
		for j := len(links[n]) - 1; err == nil && (gone || st == store.DiscussionArchived) && j >= 0; j-- { // the newest link last
			x := links[n][j]
			if x.OriginTenant != "" || x.TaskID == def || states[x.TaskID].State != store.DiscussionLive {
				continue
			}
			if _, seen := may[x.TaskID]; !seen {
				may[x.TaskID], _, err = s.canReadTopic(ctx, tenant, x.TaskID, reader)
			}
			if err == nil && may[x.TaskID] {
				swap[i] = x.TaskID
				break
			}
		}
	}
	for i, t := range swap {
		if err == nil {
			rows[i].TopicID, rows[i].TopicTitle, rows[i].TopicChannel = t, states[t].Title, states[t].Channel
		}
	}
	if err != nil {
		s.o.Log.Warn().Err(err).Str("tenant", tenant).Msg("fleet lanes: issue links unread, archived topics shown as they are")
	}
}
