package hub

import (
	"context"
	"encoding/json"
	"maps"
	"slices"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// listLock is the box owner lock (spec 025 box-owner-lock.md row B5) on one
// page of a list of topics, read as the topic page reads it: a topic is
// hidden when ANY of its messages touches a hidden box (TopicAccess.Boxes,
// as topicDoor asks), not only the lines the list's own query selected; the
// lobby stays, and its first line is the first one the page shows this
// reader. Shared by the lists so the rule is written once.
type listLock struct {
	hidden    map[string]bool
	lobby     string
	lobbyLine []byte
	lobbyRead bool
}

// readListLock reads what lv hides of tasks: nothing, and no read at all,
// when lv hides nothing; else one read of every topic's boxes for the page
// and, when the lobby is on it, one of the lobby's first open line. An error
// means the caller answers no row.
func (s *Server) readListLock(ctx context.Context, tenant string, lv lockView, tasks []string) (listLock, error) {
	ll := listLock{lobby: s.o.LobbyTaskID}
	if !lv.any() {
		return ll, nil
	}
	ask := slices.DeleteFunc(slices.Clone(tasks), func(t string) bool { return ll.lobby != "" && t == ll.lobby })
	boxes, err := s.topicsBoxes(ctx, tenant, ask)
	if err != nil {
		return ll, err
	}
	ll.hidden = map[string]bool{}
	for t, bs := range boxes {
		ll.hidden[t] = lv.hidesAny(bs)
	}
	if len(ask) < len(tasks) {
		hidden := slices.Sorted(maps.Keys(lv.locks))
		ll.lobbyRead = true // a store without the read opens no lobby line: fail closed, no subject
		if r, ok := s.o.Store.(store.TopicLockReader); ok {
			ll.lobbyLine, err = r.FirstOpenLine(ctx, tenant, ll.lobby, hidden, s.o.Now())
		}
	}
	return ll, err
}

// topicsBoxes is store.TopicLockReader.TopicsBoxes, or TopicAccess per task
// on a store without it (a test double wrapping the store).
func (s *Server) topicsBoxes(ctx context.Context, tenant string, tasks []string) (map[string][]string, error) {
	if len(tasks) == 0 {
		return nil, nil
	}
	if r, ok := s.o.Store.(store.TopicLockReader); ok {
		return r.TopicsBoxes(ctx, tenant, tasks, s.o.Now())
	}
	out := map[string][]string{}
	for _, t := range tasks {
		a, err := s.o.Store.TopicAccess(ctx, tenant, t, s.o.Now())
		if err != nil {
			return nil, err
		}
		out[t] = a.Boxes
	}
	return out, nil
}

// firstLine is task's first line for this reader: first, or the lobby's
// first open line when the lock hides something.
func (ll listLock) firstLine(task string, first []byte) []byte {
	if ll.lobbyRead && task == ll.lobby {
		return ll.lobbyLine
	}
	return first
}

// keep is out without the hidden topics, the lobby's subject as the page
// shows it.
func (ll listLock) keep(out []viewTopic) []viewTopic {
	kept := out[:0]
	for _, t := range out {
		if ll.hidden[t.TaskID] {
			continue
		}
		if ll.lobbyRead && t.TaskID == ll.lobby {
			t.Subject = lineSubject(ll.lobbyLine)
		}
		kept = append(kept, t)
	}
	return kept
}

// lineSubject is the subject of a first line as TopicRow.FirstMsg holds it.
func lineSubject(first []byte) string {
	var m struct {
		Body string `json:"body"`
	}
	if json.Unmarshal(first, &m) != nil {
		return ""
	}
	return subject(m.Body)
}
