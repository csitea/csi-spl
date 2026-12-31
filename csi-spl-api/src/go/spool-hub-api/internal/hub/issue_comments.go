package hub

import (
	"context"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// GET /v1/issues/{ref}/comments: the issue's Discussion tab (spec 212 section
// 5.1, row M4 part (a), SPL-9441; the store is store/issue_comments.go). The
// messages of the issue's own topic, merged with every other message tagged
// with the issue's key that this reader may read, each msg_id once, oldest
// first. A mirrored message says so and names its source; it stays a message
// of its own topic, so it is edited and deleted there.
//
// It pages as the topic read does (GET /v1/view/topics/{task_id}): limit=,
// after=, order=desc with before=, and next. Both read doors of the tag
// routes hold (message_tags.go), the topic's with its box owner lock and the
// message's; they are in the store's statement, so nothing left out is
// counted or named by next. An archived issue reads too; a deleted or missing
// one is 404.

// issueComment is one message of the feed. The three source fields are on a
// mirrored one only; source_channel is "" for a DM.
type issueComment struct {
	viewMsg
	Mirrored         bool    `json:"mirrored,omitempty"`
	SourceTaskID     string  `json:"source_task_id,omitempty"`
	SourceTopicTitle *string `json:"source_topic_title,omitempty"`
	SourceChannel    *string `json:"source_channel,omitempty"`
}

type issueCommentsBody struct {
	Key      string         `json:"key"`
	TaskID   string         `json:"task_id"`
	Messages []issueComment `json:"messages"`
	Next     *string        `json:"next"`
}

func (s *Server) handleIssueComments(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	is, ie := s.issueStore()
	if ie != nil {
		writeIssueErr(w, ie)
		return
	}
	n, ok := store.ParseIssueRef(r.PathValue("ref"))
	if !ok {
		writeErr(w, http.StatusNotFound, "not_found", "no such issue")
		return
	}
	i, err := is.GetIssueAnyState(r.Context(), t.ID, n)
	if ie := storeIssueErr(err); ie != nil {
		writeIssueErr(w, ie)
		return
	}
	q, mod, ok := s.issueCommentQuery(w, r, t.ID, i)
	if !ok {
		return
	}
	cr, ok := s.o.Store.(store.IssueCommentReader)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "comments unavailable")
		return
	}
	rows, err := cr.ViewIssueComments(r.Context(), t.ID, q)
	if err != nil {
		s.issueCommentsErr(w, i.Key(), err)
		return
	}
	body := issueCommentsBody{Key: i.Key(), TaskID: i.TaskID}
	if len(rows) == q.Limit {
		rows = rows[:q.Limit-1]
		c := encCursor(rows[len(rows)-1].ReceivedAt, rows[len(rows)-1].MsgID)
		body.Next = &c
	}
	if body.Messages, err = s.issueCommentsOut(r, t.ID, i.TaskID, rows, mod); err != nil {
		s.issueCommentsErr(w, i.Key(), err)
		return
	}
	writeJSON(w, http.StatusOK, body)
}

func (s *Server) issueCommentsErr(w http.ResponseWriter, key string, err error) {
	s.o.Log.Error().Err(err).Str("issue", key).Msg("issue comments")
	writeErr(w, http.StatusInternalServerError, "internal", "comments unavailable")
}

// issueCommentQuery is the feed's query as the request's reader: the window,
// the reader's channels, and what a box owner lock or a moderator hides from
// them. false has answered.
func (s *Server) issueCommentQuery(w http.ResponseWriter, r *http.Request, tenant string, i store.Issue) (store.IssueCommentQuery, modView, bool) {
	q := store.IssueCommentQuery{Slug: strings.ToLower(i.Key()), Lobby: s.o.LobbyTaskID}
	hum, ok := s.readerID(r, tenant)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "comments unavailable")
		return q, modView{}, false
	}
	if q.TopicMsgQuery, ok = s.topicQuery(w, r, tenant, i.TaskID, hum); !ok {
		return q, modView{}, false
	}
	var mod modView
	var err error
	if q.HideBoxes, q.HideMsgs, mod, err = s.readerHides(r.Context(), tenant, hum); err != nil {
		s.issueCommentsErr(w, i.Key(), err)
		return q, mod, false
	}
	return q, mod, true
}

// readerHides is what hides messages from hum: the boxes locked to someone
// else and the messages a moderator hid that hum does not see. The comments
// and the issue history (SPL-10291) share it.
func (s *Server) readerHides(ctx context.Context, tenant, hum string) (boxes, msgs []string, mod modView, err error) {
	lv, err := s.lockViewFor(ctx, tenant, hum)
	if err == nil {
		mod, err = s.moderation(ctx, tenant, hum)
	}
	if err != nil {
		return nil, nil, mod, err
	}
	for b := range lv.locks {
		boxes = append(boxes, b)
	}
	for id := range mod.hidden {
		if mod.drops(id) {
			msgs = append(msgs, id)
		}
	}
	return boxes, msgs, mod, nil
}

// issueCommentsOut is rows as the topic read of the issue's topic task serves
// them, the mirrored ones with their source.
func (s *Server) issueCommentsOut(r *http.Request, tenant, task string, rows []store.IssueComment, mod modView) ([]issueComment, error) {
	ms := make([]store.ViewMsg, len(rows))
	for k := range rows {
		ms[k] = rows[k].ViewMsg
	}
	react, err := s.rowReactions(r.Context(), tenant, ms)
	if err != nil {
		return nil, err
	}
	vs := viewMsgsIn(ms, react, task)
	mod.markMsgs(ms, vs)
	out := make([]issueComment, len(vs))
	for k := range vs {
		out[k].viewMsg = vs[k]
		if rows[k].SourceTask != task {
			title := subject(rows[k].TopicTitle)
			out[k].Mirrored, out[k].SourceTaskID = true, rows[k].SourceTask
			out[k].SourceTopicTitle, out[k].SourceChannel = &title, &rows[k].RowChannel
		}
	}
	return out, nil
}
