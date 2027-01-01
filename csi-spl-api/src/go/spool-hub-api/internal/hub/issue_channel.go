package hub

import (
	"context"
	"errors"
	"net/http"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// The default #issues channel (SPL-9231, specs/039 "The default #issues
// channel"): the reserved channel id `issues` is listed as a default channel,
// its topic list holds one topic per live issue, and an issue's topic read
// carries the issue and its derived opening line "<KEY> <title>". The data
// stays where it is: the topic IS issues.task_id, its comments the messages
// stored under `issues`.

const (
	// tokenIssueTopicNeedsIssue refuses every door that would start a topic
	// in #issues with no issue behind it (one issue, one topic: owner 191868d8).
	tokenIssueTopicNeedsIssue  = "issue_topic_needs_issue"
	detailIssueTopicNeedsIssue = "a topic in #issues is an issue's discussion: open an issue instead"
)

// issueTopicRefusal is the (token, status, detail) of a post tagged channel
// into task: "" when channel is not #issues or task is an issue's topic (live,
// archived or deleted: a comment door that works today keeps working), 409
// when no issue ever had task.
func (s *Server) issueTopicRefusal(ctx context.Context, tenant, channel, task string) (string, int, string) {
	if store.NormalizeChannel(channel) != store.ChannelIssues {
		return "", 0, ""
	}
	bi, ok := s.o.Store.(store.BlockerIssues)
	if !ok {
		return "internal", http.StatusInternalServerError, "issue lookup unavailable"
	}
	switch _, err := bi.IssueByTask(ctx, tenant, task); {
	case errors.Is(err, store.ErrNotFound):
		return tokenIssueTopicNeedsIssue, http.StatusConflict, detailIssueTopicNeedsIssue
	case err != nil:
		return "internal", http.StatusInternalServerError, "issue lookup failed"
	}
	return "", 0, ""
}

// viewChannelStats is the channel list of GET /v1/view/channels: with the
// #issues row where the store has it (store.IssueChannelStats).
func (s *Server) viewChannelStats(ctx context.Context, tenant string, reads map[string]store.ReadMark, hum string) ([]store.ChannelStat, error) {
	lv, err := s.lockViewFor(ctx, tenant, hum)
	if err != nil {
		return nil, err
	}
	mod, err := s.moderation(ctx, tenant, hum)
	if err != nil {
		return nil, err
	}
	if lv.any() || (len(mod.hidden) > 0 && !mod.moderator) { // the counts follow the topic lists (spec 025 box-owner-lock.md path 4c)
		return s.listedChannelStats(ctx, tenant, lv, mod, store.ChannelStatsQuery{Now: s.o.Now(), Reads: reads, Reader: hum, Lobby: s.o.LobbyTaskID})
	}
	if is, ok := s.o.Store.(store.IssueChannelStats); ok {
		return is.ViewChannelStatsIssues(ctx, tenant, s.o.Now(), reads, hum, s.o.LobbyTaskID)
	}
	return s.o.Store.ViewChannelStats(ctx, tenant, s.o.Now(), reads, hum, s.o.LobbyTaskID)
}

// issueTopicsRefused names the first topic-list filter #issues does not take
// ("" = none): its rows are issues, not message walks. per_topic is taken and
// ignored (SPL-9307): the web page sends it on every channel read.
func issueTopicsRefused(r *http.Request) string {
	q := r.URL.Query()
	for _, k := range []string{"dm", "peer", "tag", "agent", "dm_counts"} {
		if q.Has(k) {
			return k
		}
	}
	if q.Get("roots") == "false" {
		return "roots"
	}
	return ""
}

// listIssueTopics is GET /v1/view/topics?channel=issues: one row per live
// issue, newest activity first, paged in SQL by before=. Every member who
// passed the view door (topics.read) reads every issue, as the issue list.
func (s *Server) listIssueTopics(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	if k := issueTopicsRefused(r); k != "" {
		writeErr(w, http.StatusBadRequest, "bad_query", k+" is not taken on channel issues")
		return
	}
	if _, ok := perTopicWanted(w, r); !ok { // valid = ignored: no inline messages
		return
	}
	if _, ok := s.readerID(r, t.ID); !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	lister, ok := s.o.Store.(store.IssueTopicLister)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	q := store.IssueTopicQuery{Limit: viewLimit(r) + 1, Now: s.o.Now()}
	if c := r.URL.Query().Get("before"); c != "" {
		at, id, err := decCursor(c)
		if err != nil {
			writeErr(w, http.StatusBadRequest, "bad_cursor", "before is not a cursor from this API")
			return
		}
		q.BeforeAt, q.BeforeTask = at, id
	}
	rows, err := lister.IssueTopics(r.Context(), t.ID, q)
	if err != nil {
		s.o.Log.Error().Err(err).Msg("issue topics")
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	var body topicsBody
	if r.URL.Query().Has("since") { // the full page, never a delta
		full := false
		body.Delta = &full
	}
	if len(rows) == q.Limit {
		rows = rows[:q.Limit-1]
		c := encCursor(rows[len(rows)-1].LastAt, rows[len(rows)-1].TaskID)
		body.Next = &c
	}
	ids := make([]string, 0, len(rows))
	for _, row := range rows {
		ids = append(ids, row.TaskID)
	}
	pins, err := s.o.Store.ListTopicBoxPins(r.Context(), t.ID, ids)
	if err != nil {
		s.o.Log.Error().Err(err).Msg("issue topics box pins")
		writeErr(w, http.StatusInternalServerError, "internal", "topics unavailable")
		return
	}
	body.Topics = make([]viewTopic, 0, len(rows))
	for _, row := range rows {
		v := issueTopicView(row)
		v.BoxPins = boxList(pins[strings.ToLower(row.TaskID)])
		body.Topics = append(body.Topics, v)
	}
	writeJSON(w, http.StatusOK, body)
}

// issueTopicView is one #issues topic row: the opening is the issue itself.
func issueTopicView(row store.IssueTopicRow) viewTopic {
	ch := store.ChannelIssues
	parts := []string{row.CreatedBy}
	for _, a := range row.Authors {
		if a != row.CreatedBy {
			parts = append(parts, a)
		}
	}
	return viewTopic{TaskID: row.TaskID, Channel: &ch, FirstTS: rfc(row.CreatedAt), LastTS: rfc(row.LastAt),
		Count: row.Comments + 1, Kinds: map[string]int{}, Participants: parts, Subject: issueOpeningText(row),
		IssueKey: row.Key, IssueTitle: row.Title}
}

// issueOpeningText is the opening line of an issue's topic, derived at read
// time and never stored: a rename shows at the next read.
func issueOpeningText(row store.IssueTopicRow) string { return row.Key + " " + row.Title }

// topicIssue is the issue of a topic read (topicBody.Issue).
type topicIssue struct {
	Key       string `json:"key"`
	Title     string `json:"title"`
	Status    string `json:"status"`
	CreatedBy string `json:"created_by"`
	CreatedAt string `json:"created_at"`
}

// topicOpening is the derived first line of an issue's topic: no msg_id, so
// it takes no edit, reaction, file or move.
type topicOpening struct {
	Text string `json:"text"`
	From string `json:"from"`
	TS   string `json:"ts"`
}

// issueStamp sets body's issue and opening when task is an issue's topic.
// found false = no live or archived issue has task. Called only on a read
// that is not an after= poll, and only for a topic with a line under
// `issues` or with no line at all, so other topic reads pay nothing.
func (s *Server) issueStamp(ctx context.Context, tenant, task string, body *topicBody) (found bool, err error) {
	lister, ok := s.o.Store.(store.IssueTopicLister)
	if !ok {
		return false, nil
	}
	row, err := lister.IssueTopic(ctx, tenant, task)
	if errors.Is(err, store.ErrNotFound) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	body.Issue = &topicIssue{Key: row.Key, Title: row.Title, Status: row.Status, CreatedBy: row.CreatedBy, CreatedAt: rfc(row.CreatedAt)}
	body.Opening = &topicOpening{Text: issueOpeningText(row), From: row.CreatedBy, TS: rfc(row.CreatedAt)}
	return true, nil
}

// rowsInIssues reports whether a page holds a line stored under `issues`.
func rowsInIssues(rows []store.ViewMsg) bool {
	for _, m := range rows {
		if m.RowChannel == store.ChannelIssues {
			return true
		}
	}
	return false
}

// issueTopicEmpty answers the read of an issue's topic that has no comment
// yet (the topic exists from the issue's creation: its opening). true has
// answered: 200 with no message, or 500.
func (s *Server) issueTopicEmpty(w http.ResponseWriter, r *http.Request, tenant, task string) bool {
	body := topicBody{TaskID: task, Messages: []viewMsg{}}
	found, err := s.issueStamp(r.Context(), tenant, task, &body)
	if err != nil {
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return true
	}
	if !found {
		return false
	}
	writeJSON(w, http.StatusOK, body)
	return true
}
