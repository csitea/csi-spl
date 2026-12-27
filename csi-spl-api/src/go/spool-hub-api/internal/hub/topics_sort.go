package hub

import (
	"context"
	"encoding/base64"
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9668 (spec 150 3.2, owner t1 8359ccff msg 5efe624f): a channel's topic
// list sorted by priority covers ALL its topics, not only the pages loaded.
// sort=priority&dir=asc|desc reads the list band by band (1..5, or 5..1),
// each band newest first, as many bands as fill the page; the next cursor
// names its band, so the walk goes on in that order. No sort= (or
// sort=last) is today's list, byte for byte.

// topicSort is a list's sort= and dir=.
type topicSort struct {
	prio bool // sort=priority
	desc bool // dir=desc: 5 first
}

// parseTopicSort reads sort= and dir=. false = it answered 400.
func parseTopicSort(w http.ResponseWriter, r *http.Request) (topicSort, bool) {
	q := r.URL.Query()
	var ts topicSort
	switch q.Get("sort") {
	case "", "last":
	case "priority":
		ts.prio = true
	default:
		writeErr(w, http.StatusBadRequest, "bad_json", "sort must be last or priority")
		return ts, false
	}
	switch d := q.Get("dir"); {
	case d == "" || d == "asc" && ts.prio:
	case d == "desc":
		ts.desc = ts.prio
	default:
		writeErr(w, http.StatusBadRequest, "bad_json", "dir must be asc or desc (asc only with sort=priority)")
		return ts, false
	}
	return ts, true
}

// bands are the priority bands in list order from start (0 = the first).
func (ts topicSort) bands(start int) []int {
	var out []int
	for p := store.TopicPriorityMin; p <= store.TopicPriorityMax; p++ {
		b := p
		if ts.desc {
			b = store.TopicPriorityMax + store.TopicPriorityMin - p
		}
		if start == 0 || len(out) > 0 || b == start {
			out = append(out, b)
		}
	}
	return out
}

// prioCursorTag marks a priority cursor: a last-update cursor never starts
// with it, and decCursor refuses a priority cursor (its time is "P<n>").
const prioCursorTag = "P"

func encPrioCursor(band int, at time.Time, id string) string {
	return base64.RawURLEncoding.EncodeToString([]byte(prioCursorTag + strconv.Itoa(band) + "|" + rfc(at) + "|" + id))
}

func decPrioCursor(c string) (int, time.Time, string, error) {
	b, err := base64.RawURLEncoding.DecodeString(c)
	if err != nil {
		return 0, time.Time{}, "", err
	}
	head, rest, ok := strings.Cut(string(b), "|")
	band, berr := strconv.Atoi(strings.TrimPrefix(head, prioCursorTag))
	if !ok || !strings.HasPrefix(head, prioCursorTag) || berr != nil ||
		band < store.TopicPriorityMin || band > store.TopicPriorityMax {
		return 0, time.Time{}, "", errors.New("cursor")
	}
	at, id, err := decCursor(base64.RawURLEncoding.EncodeToString([]byte(rest)))
	return band, at, id, err
}

// listCursor reads before= for ts into sq, the band it starts in into
// *band. false = it answered 400.
func listCursor(w http.ResponseWriter, r *http.Request, ts topicSort, sq *store.TopicQuery, band *int) bool {
	c := r.URL.Query().Get("before")
	if c == "" {
		return true
	}
	var at time.Time
	var id string
	var err error
	if ts.prio {
		*band, at, id, err = decPrioCursor(c)
	} else {
		at, id, err = decCursor(c)
	}
	if err != nil {
		writeErr(w, http.StatusBadRequest, "bad_cursor", "before is not a cursor from this API")
		return false
	}
	sq.BeforeAt, sq.BeforeTask = at, id
	return true
}

// readTopicsByPriority reads the page band by band from start: the cursor
// (sq.BeforeAt) holds in the first band only, each band reads what the page
// still lacks, and the walk stops once the page and its look-ahead row are
// full. The clone gate rides the first read; a reader it passed is no clone.
func (s *Server) readTopicsByPriority(ctx context.Context, tenant string, sq store.TopicQuery, cloneGate string, ts topicSort, start int) ([]store.TopicRow, bool, error) {
	var out []store.TopicRow
	for _, band := range ts.bands(start) {
		q := sq
		q.PriorityBand, q.Limit = band, sq.Limit-len(out)
		rows, clone, err := s.readTopics(ctx, tenant, q, cloneGate, true)
		if err != nil || clone {
			return nil, clone, err
		}
		out, cloneGate = append(out, rows...), ""
		if len(out) >= sq.Limit {
			break
		}
		sq.BeforeAt, sq.BeforeTask = time.Time{}, ""
	}
	return out, false, nil
}

// prioNext is a priority page's next cursor: its last row's band and key.
func prioNext(row store.TopicRow) string {
	return encPrioCursor(row.Priority, row.LastAt, row.TaskID)
}

// lastNext is a last-update page's next cursor.
func lastNext(row store.TopicRow) string { return encCursor(row.LastAt, row.TaskID) }
