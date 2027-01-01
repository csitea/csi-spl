package hub

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Tags on channel topics (spec 196 v0.3 sections 2.4-2.6, row T3; the store
// is rows T1 and T2, rdb 0328).
//
//   - GET /v1/view/topic-tags: the workspace's tags as the reader sees them,
//     {"tags": [{"slug", "count", "topics": [{"task_id", "count"}]}]}, most
//     used first: only live, unarchived channel topics the reader may read
//     count (D2), and a topic the box owner lock or the demo moderation
//     hides from the reader does not. Each topic carries its line count as
//     the tag's topic list counts it (SPL-8193: the WUI sums new / total).
//     With ?kinds=all (spec 209 row A3) the issues and the Qto documents
//     the reader may read count too (otherKindTagCounts): such a row counts
//     objects of every kind and carries no topics.
//   - GET /v1/view/topics?tag=a,b (and repeated &tag=): channel topics that
//     carry EVERY tag (form 115fd5b2 #4B); topicTagsQuery parses it.
//   - POST /v1/topics/{task_id}/tags {"tag"} and DELETE
//     /v1/topics/{task_id}/tags/{slug}: the caller rules of a priority set
//     (topicCaller), the read door (404), 409 not_a_topic on a DM or the
//     lobby (#1A), 409 topic_archived. Any member who may read the topic
//     adds or removes its tags (poll e659ae15 A, msg 508bf438, replacing
//     form dece6b4a #1B): the read door is the only who-check, so a member
//     who cannot see the topic gets its 404. Every open view of the topic
//     gets the live frame topic_tags through fanoutTopic.

const topicTagsFrame = "topic_tags"

func (s *Server) routeTopicTags(mux *http.ServeMux) {
	mux.HandleFunc("GET /v1/view/topic-tags", s.stampedView(s.handleViewTopicTags))
	mux.HandleFunc("POST /v1/topics/{task_id}/tags", s.handleTopicTagAdd)
	mux.HandleFunc("DELETE /v1/topics/{task_id}/tags/{slug}", s.handleTopicTagRemove)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/tags", s.topicTagsPreflight)
	mux.HandleFunc("OPTIONS /v1/topics/{task_id}/tags/{slug}", s.topicTagsPreflight)
}

// topicTagsPreflight answers CORS preflight for the tag writes: POST and
// DELETE, so topicPreflight (PUT, DELETE) is not widened (spec 196 N6).
func (s *Server) topicTagsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "POST, DELETE")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}

// viewTopicTag is one tag row: Count topics, and each of them with its line
// count (the tag's topic list row count), so the WUI sums the row's new /
// total over that tag's topics (SPL-8193). A ?kinds=all row has no topics
// (store.MergeTopicTagCounts sums objects of every kind), and omits them.
type viewTopicTag struct {
	Slug   string              `json:"slug"`
	Count  int                 `json:"count"`
	Topics []viewTopicTagTopic `json:"topics,omitempty"`
}

type viewTopicTagTopic struct {
	TaskID string `json:"task_id"`
	Count  int    `json:"count"`
}

// topicTagView is c as its JSON row.
func topicTagView(c store.TopicTagCount) viewTopicTag {
	v := viewTopicTag{Slug: c.Slug, Count: c.Count, Topics: make([]viewTopicTagTopic, 0, len(c.Topics))}
	for _, tp := range c.Topics {
		v.Topics = append(v.Topics, viewTopicTagTopic{TaskID: tp.TaskID, Count: tp.Count})
	}
	return v
}

type topicTagsBody struct {
	Tags []viewTopicTag `json:"tags"`
}

func (s *Server) handleViewTopicTags(w http.ResponseWriter, r *http.Request, t store.Tenant) {
	all, ok := topicTagKinds(w, r.URL.Query())
	if !ok {
		return
	}
	hum, ok := s.readerID(r, t.ID)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topic tags unavailable")
		return
	}
	body := topicTagsBody{Tags: []viewTopicTag{}}
	viewer, ok := s.o.Store.(store.TopicTagViewer)
	if !ok {
		writeJSON(w, http.StatusOK, body)
		return
	}
	sq := store.TopicQuery{NoIssues: true, Lobby: s.o.LobbyTaskID, Now: s.o.Now()}
	if !s.readerScope(w, r, t.ID, hum, &sq) {
		return
	}
	counts, err := viewer.ViewTopicTags(r.Context(), t.ID, store.TopicTagListQuery{Reader: sq.Reader,
		ReaderChannels: sq.ReaderChannels, Lobby: sq.Lobby, Now: sq.Now})
	if err == nil {
		counts, err = s.hiddenTagCounts(r.Context(), t.ID, sq, counts)
	}
	if err == nil && all {
		counts, err = s.otherKindTagCounts(r.Context(), t.ID, hum, counts)
	}
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("topic tags")
		writeErr(w, http.StatusInternalServerError, "internal", "topic tags unavailable")
		return
	}
	for _, c := range counts {
		body.Tags = append(body.Tags, topicTagView(c))
	}
	writeJSON(w, http.StatusOK, body)
}

// topicTagKinds reads kinds= of the tag listing: absent or "" is the
// channel topics only (spec 196 2.4), "all" every readable kind (spec 209
// row A3); anything else is 400 bad_kinds. false has answered.
func topicTagKinds(w http.ResponseWriter, q url.Values) (bool, bool) {
	switch q.Get("kinds") {
	case "":
		return false, true
	case "all":
		return true, true
	}
	writeErr(w, http.StatusBadRequest, "bad_kinds", "kinds must be all, or absent")
	return false, false
}

// otherKindTagCounts adds to counts the tags of the kinds past channel
// topics (spec 209 row A3), each under its own read door: the issues as
// GET /v1/issues and the search list them (every member: live, not
// archived), the Qto documents as the search's doc section opens them
// (docSection: a reader whose role grants docs.read, in that reader's human
// scope, so a document locked to another person does not count, rdb 0256).
// The topics' count, and the box owner lock and moderation recount of it,
// stay as they are.
func (s *Server) otherKindTagCounts(ctx context.Context, tenant, hum string, counts []store.TopicTagCount) ([]store.TopicTagCount, error) {
	oc, ok := s.o.Store.(store.ObjectTagCounter)
	if !ok {
		return counts, nil
	}
	q := store.ObjectTagCountQuery{Issues: true, Docs: hum != "" && s.allowed(ctx, hum, tenant, rbac.DocsRead)}
	more, err := oc.ViewObjectTagCounts(store.WithHuman(ctx, hum), tenant, q)
	if err != nil {
		return nil, err
	}
	return store.MergeTopicTagCounts(counts, more), nil
}

// hiddenTagCounts recounts counts when the box owner lock or the demo
// moderation hides topics from the reader (the hub filters of a topic list,
// which the store's count cannot apply): each tag's topics are listed as
// GET /v1/view/topics?tag=<slug> lists them, filtered, and counted; a tag
// left with none is dropped. Neither applies in most workspaces, and then
// counts is returned as it is, with no read.
func (s *Server) hiddenTagCounts(ctx context.Context, tenant string, sq store.TopicQuery, counts []store.TopicTagCount) ([]store.TopicTagCount, error) {
	lv, err := s.lockViewFor(ctx, tenant, sq.Reader)
	if err != nil {
		return nil, err
	}
	mod, err := s.moderation(ctx, tenant, sq.Reader)
	if err != nil || (!lv.any() && (len(mod.hidden) == 0 || mod.moderator)) {
		return counts, err
	}
	pages, all := make([][]viewTopic, len(counts)), []store.TopicRow{}
	for i, c := range counts {
		q := sq
		q.Tags, q.Limit = []string{c.Slug}, c.Count+1 // the filters only drop topics
		rows, err := s.o.Store.ViewTopics(ctx, tenant, q)
		if err != nil {
			return nil, err
		}
		pages[i], _ = topicsPage(rows, len(rows)+1)
		all = append(all, rows...)
	}
	lr, err := s.readListRules(ctx, tenant, lv, mod, all, sq.Now) // one boxes read for every tag
	if err != nil {
		return nil, err
	}
	kept := counts[:0]
	for i, c := range counts {
		if left := lr.keepTopics(pages[i]); len(left) > 0 {
			kept = append(kept, store.TopicTagCount{Slug: c.Slug, Count: len(left), Topics: keptTagTopics(left)})
		}
	}
	sort.SliceStable(kept, func(i, j int) bool { return kept[i].Count > kept[j].Count }) // counts came by slug within a count
	return kept, nil
}

// topicTagsQuery reads tag= of a topic list into sq.Tags: each value split
// on ',', every token normalised (NormalizeTopicTag), deduplicated and
// sorted, at most store.TopicTagsMax. An empty or bad token is 400 bad_tag,
// more than the cap 400 too_many_tags. false has answered.
func topicTagsQuery(w http.ResponseWriter, q url.Values, sq *store.TopicQuery) (ok bool) {
	sq.Tags, ok = tagFilter(w, q)
	return ok
}

// tagFilter is the tag= filter of a topic or a message read: the distinct
// normalised slugs, sorted. false has answered.
func tagFilter(w http.ResponseWriter, q url.Values) ([]string, bool) {
	seen := map[string]bool{}
	for _, v := range q["tag"] {
		for _, raw := range strings.Split(v, ",") {
			slug, err := store.NormalizeTopicTag(raw)
			if err != nil {
				writeErr(w, http.StatusBadRequest, "bad_tag", "tag must be one or more topic tags, comma separated")
				return nil, false
			}
			seen[slug] = true
		}
	}
	if len(seen) > store.TopicTagsMax {
		writeErr(w, http.StatusBadRequest, "too_many_tags", "at most 10 tags in one filter")
		return nil, false
	}
	var tags []string
	for slug := range seen {
		tags = append(tags, slug)
	}
	sort.Strings(tags)
	return tags, true
}

// topicTagReq is one resolved tag write: the topic write's caller and card,
// and the raw tag asked for.
type topicTagReq struct {
	topicPriorityReq
	raw string
}

func (s *Server) handleTopicTagAdd(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	var q topicTagReq
	if !s.topicTagDoor(w, r, &q, "tagging a topic") {
		return
	}
	var in struct {
		Tag *string `json:"tag"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&in); err != nil || in.Tag == nil {
		writeErr(w, http.StatusBadRequest, "bad_json", "body must be {\"tag\": \"<tag>\"}")
		return
	}
	q.raw = *in.Tag
	s.topicTagWrite(w, r, q, "added", store.TopicTagStore.AddTopicTag)
}

func (s *Server) handleTopicTagRemove(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	var q topicTagReq
	if !s.topicTagDoor(w, r, &q, "untagging a topic") {
		return
	}
	q.raw = r.PathValue("slug")
	s.topicTagWrite(w, r, q, "removed", store.TopicTagStore.RemoveTopicTag)
}

// topicTagDoor is every check of a tag write before the tag itself, in the
// spec's order (2.5 steps 1-8). Who may tag is who may read the topic (poll
// e659ae15 A): priorityDoor's canReadTopic, 404 for anyone else, the read
// path's answer. false has answered.
func (s *Server) topicTagDoor(w http.ResponseWriter, r *http.Request, q *topicTagReq, what string) bool {
	if !s.topicCaller(w, r, &q.topicPriorityReq, what) || !s.priorityDoor(w, r, &q.topicPriorityReq) {
		return false
	}
	if strings.EqualFold(q.task, s.o.LobbyTaskID) || q.card.Channel == "" { // #1A: channel topics only
		writeErr(w, http.StatusConflict, "not_a_topic", "only a channel topic carries tags")
		return false
	}
	return s.topicOpenDoor(w, r, q.t.ID, q.task, q.card.MsgID)
}

// topicTagWriter is AddTopicTag or RemoveTopicTag.
type topicTagWriter func(store.TopicTagStore, context.Context, string, string, string, string, time.Time) (store.TopicTagChange, error)

// topicTagWrite runs one add or remove, answers it and sends the frame when
// the topic's tags changed; key names the slug in the answer ("added" or
// "removed").
func (s *Server) topicTagWrite(w http.ResponseWriter, r *http.Request, q topicTagReq, key string, write topicTagWriter) {
	ts, ok := s.o.Store.(store.TopicTagStore)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "tags not stored")
		return
	}
	at := s.o.Now().UTC()
	ch, err := write(ts, r.Context(), q.t.ID, q.task, q.raw, q.from, at)
	switch {
	case errors.Is(err, store.ErrBadTopicTag):
		writeErr(w, http.StatusBadRequest, "bad_tag", "a tag is 1..40 letters, digits, '-', '_' or '.'")
		return
	case errors.Is(err, store.ErrTooManyTopicTags):
		writeErr(w, http.StatusBadRequest, "too_many_tags", "a topic has at most 10 tags")
		return
	case errors.Is(err, store.ErrNotFound), errors.Is(err, store.ErrBadTopicTask):
		writeErr(w, http.StatusNotFound, "not_found", "no such topic")
		return
	case err != nil:
		s.o.Log.Error().Err(err).Str("task", q.task).Msg("topic tags store")
		writeErr(w, http.StatusInternalServerError, "internal", "tags not stored")
		return
	}
	tags := ch.Tags
	if tags == nil {
		tags = []string{}
	}
	out := map[string]any{"task_id": q.task, "tags": tags, key: ch.Slug, "set_by": q.from, "set_at": rfc(at)}
	s.o.Log.Info().Str("tenant", q.t.ID).Str("task", q.task).Str("by", q.from).Str(key, ch.Slug).Bool("changed", ch.Changed).Msg("topic tags")
	if ch.Changed {
		s.fanoutTopic(r.Context(), q.t.ID, q.card, withType(topicTagsFrame, q.card, out))
	}
	writeJSON(w, http.StatusOK, out)
}

// topicTagsStamp sets one topic read's tags: fused = the fused door read
// took them in the page's batch (tags, Postgres, no round trip of its own);
// otherwise they are read here. false has answered 500.
func (s *Server) topicTagsStamp(w http.ResponseWriter, r *http.Request, tenant string, fused bool, tags []string, body *topicBody) bool {
	ts, ok := s.o.Store.(store.TopicTagStore)
	if fused || !ok {
		body.Tags = tags
		return true
	}
	got, err := ts.TopicTagLinks(r.Context(), tenant, []string{body.TaskID})
	if err != nil {
		s.o.Log.Error().Err(err).Str("task", body.TaskID).Msg("topic tags")
		writeErr(w, http.StatusInternalServerError, "internal", "topic unavailable")
		return false
	}
	for _, l := range got[strings.ToLower(body.TaskID)] {
		body.Tags = append(body.Tags, l.Slug)
	}
	return true
}

// keptTagTopics is a recounted tag's topics: each kept row with its count,
// by task id as the store lists them.
func keptTagTopics(rows []viewTopic) []store.TopicTagTopic {
	out := make([]store.TopicTagTopic, 0, len(rows))
	for _, r := range rows {
		out = append(out, store.TopicTagTopic{TaskID: r.TaskID, Count: r.Count})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].TaskID < out[j].TaskID })
	return out
}
