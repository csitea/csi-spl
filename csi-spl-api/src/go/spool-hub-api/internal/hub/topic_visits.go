package hub

import (
	"net/http"
	"strconv"
	"strings"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// A member's topic opens for the left panel's Recent tab (rdb 0363,
// SPL-7385). Owner HUM-10, t1 4aebdaf5: Recent is "the last 24 hours' most
// visited topics" of "that particular user". POST /v1/me/visits {task_id}
// records one open of a topic; GET /v1/me/visits answers the member's topics
// of the last 24 hours, most opens first, at most recentTopicsMax. Both
// answer {topics: [{task_id, visits, last_at}]}, so a POST hands the tab its
// fresh list without a second call. Only the member's own rows, in the
// session's tenant; the titles come from POST /v1/view/previews, whose door
// leaves out a topic the reader may no longer read.

// topicVisitsPerHour caps the opens one member records per hour in a
// tenant (a-135 R7 W2): topic_visits keeps one row per open and POST is open
// to demo visitors, so without it a loop could grow the table without bound
// inside the 24 h window. One open every 6 s, held for an hour, is far past
// a person reading; the 24 h prune keeps a member under 24 x this many rows.
const topicVisitsPerHour = 600

// recentTopicsMax is the rows Recent shows (POST /v1/view/previews takes 20).
const recentTopicsMax = 20

type wireTopicVisit struct {
	TaskID string `json:"task_id"`
	Visits int    `json:"visits"`
	LastAt string `json:"last_at"`
}

func wireTopicVisits(rows []store.TopicVisitCount) []wireTopicVisit {
	out := make([]wireTopicVisit, 0, len(rows))
	for _, c := range rows {
		out = append(out, wireTopicVisit{TaskID: c.TaskID, Visits: c.Visits, LastAt: rfc(c.LastAt)})
	}
	return out
}

// handleTopicVisits is GET and POST /v1/me/visits.
func (s *Server) handleTopicVisits(w http.ResponseWriter, r *http.Request) {
	s.allowOrigin(w, r)
	t, hum, ok := s.humanTenant(w, r)
	if !ok {
		return
	}
	if hum == "" {
		writeForbidden(w, rbac.TopicsRead, "topic visits need a signed-in member session")
		return
	}
	tv, ok := s.o.Store.(store.TopicVisits)
	if !ok {
		writeErr(w, http.StatusInternalServerError, "internal", "topic visits unavailable")
		return
	}
	now := s.o.Now()
	if r.Method == http.MethodPost {
		var body struct {
			TaskID string `json:"task_id"`
		}
		if !readJSONStrict(w, r, &body, 1<<10, "body must be {task_id: <topic uuid>}") {
			return
		}
		id := strings.ToLower(strings.TrimSpace(body.TaskID))
		if !uuidRe.MatchString(id) {
			writeErr(w, http.StatusBadRequest, "bad_task_id", "task_id must be a topic uuid")
			return
		}
		if !s.topicVisitWrite(w, t.ID, hum) {
			return
		}
		if err := tv.RecordTopicVisit(r.Context(), t.ID, hum, id, now); err != nil {
			s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("topic visit write")
			writeErr(w, http.StatusInternalServerError, "internal", "topic visit not stored")
			return
		}
	}
	rows, err := tv.RecentTopics(r.Context(), t.ID, hum, now, recentTopicsMax)
	if err != nil {
		s.o.Log.Error().Err(err).Str("tenant", t.ID).Msg("topic visits read")
		writeErr(w, http.StatusInternalServerError, "internal", "topic visits unavailable")
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	writeJSON(w, http.StatusOK, map[string]any{"topics": wireTopicVisits(rows)})
}

// topicVisitWrite applies the per-(tenant, member) hourly window; false = 429 answered.
func (s *Server) topicVisitWrite(w http.ResponseWriter, tenant, hum string) bool {
	max := s.o.TopicVisitsWriteLimit
	if max <= 0 {
		max = topicVisitsPerHour
	}
	ok, retry := s.visitsLim.Allow(tenant+"\x00"+hum, max)
	if ok {
		return true
	}
	w.Header().Set("Retry-After", strconv.Itoa(int(retry.Seconds())+1))
	writeErr(w, http.StatusTooManyRequests, "rate_limited", "too many topic opens recorded")
	s.o.Log.Warn().Str("tenant", tenant).Str("human_id", hum).Msg("topic_visits.rate_limited")
	return false
}

// topicVisitsPreflight: GET/POST with the headers every browser route allows.
func (s *Server) topicVisitsPreflight(w http.ResponseWriter, r *http.Request) {
	if s.allowOrigin(w, r) {
		h := w.Header()
		h.Set("Access-Control-Allow-Methods", "GET, POST")
		h.Set("Access-Control-Allow-Headers", "Authorization, Content-Type, X-Locale")
		h.Set("Access-Control-Max-Age", corsMaxAge)
	}
	w.WriteHeader(http.StatusNoContent)
}
