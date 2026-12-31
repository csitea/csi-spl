package hub

import (
	"context"
	"net/http"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/search"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// GET /v1/view/search for an agent (spec 209 row C2, SPL-9573; owner HUM-10,
// msg bd7ec640: "the search shows an agent only what it may already read").
// The reader is the box of the upload token, never "no reader". Messages,
// topics and files are read with store.SearchBox, its channels from the tail's
// and the file route's own doors; every other section is empty, with a notice.
// The box owner lock, which the store does not know, is applied here.

// noticeAgentSectionClosed: no read door opens a section asked for to an agent.
const noticeAgentSectionClosed = "agent_section_closed"

// searchDoor sends an agent token to its own door and every other request to
// person. A bearer that is no live token may reach person only while the
// session door is on, which reads the session alone: with the door off (lde)
// it would be the unfiltered "no reader".
func (s *Server) searchDoor(person http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		_, box, reason, ok := s.bearerAny(r)
		if (ok && box == WUIBox) || (!ok && (reason == "no_bearer" || s.o.ViewDoor != ViewDoorOff)) {
			person(w, r)
			return
		}
		s.allowOrigin(w, r)
		t, box, ok := s.tokenTenant(w, r)
		if !ok {
			return
		}
		// a revoked box's token outlives its socket; no box id has a pin either
		if _, err := s.o.Store.GetPin(r.Context(), t.ID, box); box == "" || err != nil {
			writeErr(w, http.StatusUnauthorized, "door", "the box of this token is not pinned here")
			return
		}
		s.runSearch(w, r.WithContext(store.WithMemo(r.Context())), t, box)
	}
}

// boxKey is box as the search's rate and cursors name it: a person's cursor,
// or another box's, is bad_cursor. "" for a person.
func boxKey(box string) string {
	if box == "" {
		return ""
	}
	return "box:" + box + "|"
}

// aboutYou refuses a term about the person who searches (is:unanswered,
// assignee:me), negated or not: an agent's box is no such reader.
func aboutYou(n *search.Node) error {
	if n == nil {
		return nil
	}
	if t := n.Term; n.Kind == search.Leaf && ((t.Op == search.OpIs && t.Enum == "unanswered") || (t.Op == search.OpAssignee && t.Enum == "me")) {
		return &search.Error{Pos: t.Pos, Token: t.Raw, Detail: "is about the person who searches; an agent cannot use it"}
	}
	for _, k := range n.Kids {
		if err := aboutYou(k); err != nil {
			return err
		}
	}
	return nil
}

// searchBoxOf is what box may read: the tail's channel door (boxSeats,
// boxCarriesChannel) and the file door's seat rule (seatServesChannel), asked
// of each channel that holds a message. A box with an owner lock opens files
// on the rows it holds alone: the file door then admits a channel's file by
// its sender, which a channel list cannot say. nil for a person (box "").
func (s *Server) searchBoxOf(ctx context.Context, tenant, box string) (*store.SearchBox, error) {
	if box == "" {
		return nil, nil
	}
	rows, err := s.o.Store.ViewChannels(ctx, tenant, s.o.Now())
	if err != nil {
		return nil, err
	}
	lock, err := s.boxLock(ctx, tenant, box)
	if err != nil {
		return nil, err
	}
	sb := &store.SearchBox{ID: box}
	for _, row := range rows {
		ch := store.NormalizeChannel(row.Channel)
		seats := s.boxSeats(ctx, tenant, box, ch)
		if len(seats) == 0 || !s.boxCarriesChannel(ctx, tenant, box, ch) {
			continue
		}
		sb.Channels = append(sb.Channels, ch)
		if lock == nil && slices.ContainsFunc(seats, func(as string) bool { return s.seatServesChannel(ctx, tenant, box, as, ch) }) {
			sb.FileChannels = append(sb.FileChannels, ch)
		}
	}
	return sb, nil
}

// agentSection is one section for sq.Box: only the three with a door. A row is
// dropped before the page is cut (keptRows), so neither a short page nor a
// cursor tells that a hidden one matched.
func (s *Server) agentSection(ctx context.Context, se store.Searcher, tenant string, q *search.Query, sq store.SearchQuery, c searchCursor, limit int) (section, error) {
	hides, err := s.agentHides(ctx, tenant, sq.Box.ID)
	if err != nil {
		return section{}, err
	}
	se = boxSearcher{se, hides}
	switch c.T {
	case search.TypeMessage:
		return messageSection(ctx, se, tenant, q, sq, c, limit)
	case search.TypeTopic:
		sq.Relevance = false
		return topicSection(ctx, se, tenant, q, sq, c, limit)
	case search.TypeFile:
		sq.Relevance = false
		return fileSection(ctx, se, tenant, q, sq, c, limit)
	}
	return section{Results: []any{}, notice: noticeAgentSectionClosed}, nil
}

// agentLockView is lockViewFor for an agent's box: a lock admits its own box and
// its peers, as for the pins (lockKeepPins).
func (s *Server) agentLockView(ctx context.Context, tenant, box string) (lockView, error) {
	all, err := s.tenantLocks(ctx, tenant)
	if err != nil {
		return lockView{}, err
	}
	v := lockView{locks: map[string]*store.BoxLock{}}
	for b, l := range all {
		if !lockAdmitsBox(l, box) {
			v.locks[b] = l
		}
	}
	return v, nil
}

// agentHides is what the locks and the demo workspace's moderation hide from
// box: a row from or to a box locked to someone else, and all of a topic that
// touches one. The lobby room is every member's: there only the messages go,
// and the room itself is no topic hit (m.MsgID ""), its count being of all of
// them. The locks are agentLockView's.
func (s *Server) agentHides(ctx context.Context, tenant, box string) (func(search.Msg, string) (bool, error), error) {
	v, err := s.agentLockView(ctx, tenant, box)
	if err != nil {
		return nil, err
	}
	mod, err := s.moderation(ctx, tenant, "")
	if err != nil {
		return nil, err
	}
	topics := map[string]bool{}
	return func(m search.Msg, title string) (bool, error) {
		if v.hiddenByLock(m.FromBox, m.ToBox) || mod.drops(m.MsgID) || (m.MsgID == "" && mod.dropsTopic(m.TaskID, title)) {
			return true, nil
		}
		hidden, seen := topics[m.TaskID]
		if seen || !v.any() || (m.MsgID != "" && m.TaskID == s.o.LobbyTaskID) {
			return hidden, nil
		}
		a, err := s.o.Store.TopicAccess(ctx, tenant, m.TaskID, s.o.Now())
		if err == nil {
			hidden = !a.Found || v.hidesAny(a.Boxes)
			topics[m.TaskID] = hidden
		}
		return hidden, err
	}, nil
}

// boxSearcher is the store's search less the rows hides names (a topic has no
// MsgID and passes its title).
type boxSearcher struct {
	store.Searcher
	hides func(m search.Msg, title string) (bool, error)
}

func (b boxSearcher) SearchMessages(ctx context.Context, tenant string, q store.SearchQuery) ([]store.SearchMsgRow, error) {
	return keptRows(ctx, tenant, q, b.Searcher.SearchMessages, func(q *store.SearchQuery, r store.SearchMsgRow) (bool, error) {
		q.AfterAt, q.AfterID = r.ReceivedAt, r.MsgID
		return b.hides(r.Msg, "")
	})
}

func (b boxSearcher) SearchFiles(ctx context.Context, tenant string, q store.SearchQuery) ([]store.SearchFileRow, error) {
	return keptRows(ctx, tenant, q, b.Searcher.SearchFiles, func(q *store.SearchQuery, r store.SearchFileRow) (bool, error) {
		q.AfterAt, q.AfterID, q.AfterIdx = r.Msg.ReceivedAt, r.Msg.MsgID, r.Idx
		return b.hides(r.Msg, "")
	})
}

func (b boxSearcher) SearchTopics(ctx context.Context, tenant string, q store.SearchQuery) ([]store.SearchTopicRow, error) {
	return keptRows(ctx, tenant, q, b.Searcher.SearchTopics, func(q *store.SearchQuery, r store.SearchTopicRow) (bool, error) {
		q.AfterAt, q.AfterID = r.LastAt, r.TaskID
		return b.hides(search.Msg{TaskID: r.TaskID}, r.Title)
	})
}

// keptRows reads on until q.Limit rows are kept or none are left. step moves
// the keyset past a row and says whether it is hidden. By rank, q.Offset
// counts kept rows, so that page is read from the top.
func keptRows[R any](ctx context.Context, tenant string, q store.SearchQuery,
	read func(context.Context, string, store.SearchQuery) ([]R, error), step func(*store.SearchQuery, R) (bool, error)) ([]R, error) {
	var out []R
	skip, next := q.Offset, q
	next.Offset = 0
	for {
		rows, err := read(ctx, tenant, next)
		if err != nil {
			return nil, err
		}
		for _, r := range rows {
			hidden, err := step(&next, r)
			switch {
			case err != nil:
				return nil, err
			case hidden:
			case skip > 0:
				skip--
			default:
				if out = append(out, r); len(out) == q.Limit {
					return out, nil
				}
			}
		}
		if len(rows) < q.Limit {
			return out, nil
		}
		if q.Relevance { // no keyset by rank
			next.AfterAt, next.AfterID, next.Offset = q.AfterAt, q.AfterID, next.Offset+len(rows)
		}
	}
}
