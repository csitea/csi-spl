package hub

import (
	"context"
	"maps"
	"slices"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// relinkArchivedAsks runs when tenant's topic task was archived, before its
// queue rows are parked: a row whose issue links another live discussion goes
// to the first such one (relinkAsks; spec 153 3.45). It answers the note that
// names the issues of the rows that leave the queue and of those that moved,
// "" for no row. Only issue keys are named: the row's text is the operator's.
func (s *Server) relinkArchivedAsks(ctx context.Context, tenant, task string) string {
	rows, err := s.queueRowIssues(ctx, task)
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", task).Msg("topic archive: queue rows read")
	}
	var gone, moved []string
	for _, key := range slices.Sorted(maps.Keys(rows)) {
		to := s.issueLiveElsewhere(ctx, tenant, task, key)
		if to != "" && len(s.relinkAsks(ctx, tenant, task, to, []string{key})) > 0 {
			moved = append(moved, key+" (now /t/"+to+")")
		} else if rows[key] {
			gone = append(gone, key)
		}
	}
	var out []string
	if len(gone) > 0 {
		out = append(out, "Out of the queue, because this discussion is archived: "+strings.Join(gone, ", ")+". Unarchive it to queue them again.")
	}
	if len(moved) > 0 {
		out = append(out, "Still queued, under another live discussion of the issue: "+strings.Join(moved, ", ")+".")
	}
	return strings.Join(out, "\n\n")
}

// queueRowIssues is the issue keys of task's queued and paused rows in the
// operator workspace; true: one of them is queued.
func (s *Server) queueRowIssues(ctx context.Context, task string) (map[string]bool, error) {
	ds, ok := s.o.Store.(store.AskDiscussionFleets)
	op, err := s.operatorTenant(ctx)
	if !ok || err != nil || op == "" {
		return nil, err
	}
	fleets, err := ds.FleetsWithDiscussionAsks(ctx, op, task)
	keys := map[string]bool{}
	for _, fleet := range fleets {
		as, err := s.o.Store.ListFleetAsks(ctx, op, fleet, "", false, s.o.Now())
		if err != nil {
			return nil, err
		}
		for _, a := range store.DiscardableAsks(as, task) {
			if a.State != "open" && a.IssueKey != "" {
				keys[a.IssueKey] = keys[a.IssueKey] || a.State == "queued"
			}
		}
	}
	return keys, err
}

// issueLiveElsewhere is the oldest live discussion of tenant's issue key
// other than task and the issue backlog, "" for none.
func (s *Server) issueLiveElsewhere(ctx context.Context, tenant, task, key string) string {
	is, ie := s.issueStore()
	d, ok := s.issueDiscussionStore()
	if ie != nil || !ok {
		return ""
	}
	prefix, err := is.IssuePrefix(ctx, tenant)
	n, ok := issueNumberOfKey(prefix, key)
	if err != nil || !ok {
		return ""
	}
	links, err := d.IssueDiscussionLinks(ctx, tenant, []int{n})
	var ids []string
	for _, l := range links[n] {
		if l.OriginTenant == "" && l.TaskID != task && l.TaskID != store.IssueDiscussionDefault(tenant) {
			ids = append(ids, l.TaskID)
		}
	}
	if err != nil || len(ids) == 0 {
		return ""
	}
	states, err := d.DiscussionStates(ctx, tenant, ids)
	i := slices.IndexFunc(ids, func(id string) bool { return states[id].State == store.DiscussionLive })
	if err != nil || i < 0 {
		return ""
	}
	return ids[i]
}

// postQueueNote stores note in the archived topic, by the one who archived it.
func (s *Server) postQueueNote(ctx context.Context, tenant string, card store.EditableMessage, by, note string, at time.Time) {
	if note == "" {
		return
	}
	d := topicPauseDo{tenant: tenant, task: strings.ToLower(card.TaskID), card: card, by: by}
	id := uid.FromSeed("spool-topic-archive-queue:" + tenant + ":" + d.task + ":" + at.Format(time.RFC3339Nano))
	if err := s.postTopicNotice(ctx, d, id, note, at); err != nil {
		s.o.Log.Warn().Err(err).Str("task", d.task).Msg("topic archive: queue note not stored")
	}
}
