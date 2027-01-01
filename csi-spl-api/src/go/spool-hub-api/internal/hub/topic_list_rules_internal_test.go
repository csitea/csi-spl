package hub

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

var errRulesDown = errors.New("store down (test)")

// lockedMem is the Memory store with box-x locked to HUM-9.
type lockedMem struct{ *store.Memory }

func (lockedMem) LockedBoxes(context.Context, string) ([]string, error) {
	return []string{"box-x"}, nil
}
func (lockedMem) BoxLock(_ context.Context, tenant, box string) (*store.BoxLock, error) {
	return &store.BoxLock{TenantID: tenant, BoxID: box, Owners: []string{"HUM-9"}}, nil
}

// boxesDown: the boxes lookup fails. noLookup has no lookup (the field
// shadows the promoted method); accessDown has none and TopicAccess fails.
type boxesDown struct{ lockedMem }
type noLookup struct {
	lockedMem
	TopicsBoxes struct{}
}
type accessDown struct{ noLookup }
type unlockedBoxesDown struct{ *store.Memory }

func (boxesDown) TopicsBoxes(context.Context, string, map[string]time.Time, time.Time) (map[string]store.TopicBoxes, error) {
	return nil, errRulesDown
}
func (unlockedBoxesDown) TopicsBoxes(context.Context, string, map[string]time.Time, time.Time) (map[string]store.TopicBoxes, error) {
	return nil, errRulesDown
}

// boxesAt answers what the lookup was asked at, and finds no topic while
// at is the time the page was read with.
type boxesAt struct {
	lockedMem
	page, at *time.Time
}

func (b boxesAt) ViewTopics(ctx context.Context, tenant string, q store.TopicQuery) ([]store.TopicRow, error) {
	*b.page = q.Now
	return b.lockedMem.ViewTopics(ctx, tenant, q)
}
func (b boxesAt) TopicsBoxes(_ context.Context, _ string, _ map[string]time.Time, now time.Time) (map[string]store.TopicBoxes, error) {
	*b.at = now
	return nil, nil
}
func (accessDown) TopicAccess(context.Context, string, string, time.Time) (store.TopicAccess, error) {
	return store.TopicAccess{}, errRulesDown
}

// rulesServer is a hub over st whose lobby is room; its clock never answers
// the same time twice.
func rulesServer(st store.Store, room string) *Server {
	at := time.Now()
	return &Server{o: Options{Store: st, Log: zerolog.Nop(), LobbyTaskID: room, DemoWorkspace: "t1", Authorizer: rbac.Fixed(rbac.Developer),
		Now: func() time.Time { at = at.Add(time.Millisecond); return at }}}
}

// memberRows is the member's list as hum: task -> subject; an answer that is
// not 200 is errRulesDown.
func memberRows(t *testing.T, s *Server, tid, hum string) (map[string]string, error) {
	t.Helper()
	w, out := httptest.NewRecorder(), map[string]string{}
	s.listTopics(w, httptest.NewRequest(http.MethodGet, "/v1/view/topics", nil), store.Tenant{ID: tid},
		store.TopicQuery{Limit: 10, Reader: hum, Now: s.o.Now()}, "")
	var body topicsBody
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatal(err)
	}
	for _, x := range body.Topics {
		out[x.TaskID] = x.Subject
	}
	if w.Code != http.StatusOK {
		return out, errRulesDown
	}
	return out, nil
}

// The three lists with a lock present answer the error and no row when the boxes
// lookup, or TopicAccess of a store without it, fails; a store without it
// gives the same rows; with no lock no lookup is made. RED CONTROLS:
// "err = nil" after the lookup; "continue" for the error in the fallback;
// s.o.Now() for now there; dropsTopic out of listRules.row.
func TestTopicListRulesFailClosed(t *testing.T) {
	const tid, room = "t1", "00000000-0000-4000-8000-000000000001"
	ctx, now, mem := context.Background(), time.Now().UTC(), store.NewMemory()
	tapir, urial := "00000000-0000-4000-8000-0000000000a1", "00000000-0000-4000-8000-0000000000a2"
	for i, l := range [][3]string{{room, "box-x", "lobby plans"}, {room, "box-a", "hello"}, {tapir, "box-a", "tapir open"},
		{urial, "box-a", "urial open"}, {urial, "box-x", "urial locked"}} {
		at := now.Add(time.Duration(i) * time.Second)
		_, err := mem.InsertMessage(ctx, store.Message{TenantID: tid, MsgID: fmt.Sprintf("00000000-0000-4000-8000-0000000000b%d", i), TaskID: l[0],
			Channel: store.ChannelLobby, FromBox: l[1], FromID: "c-101", ToBox: WUIBox, ToID: "ALL-0", Body: l[2],
			Msg: []byte(`{"body":"` + l[2] + `"}`), TS: at, ReceivedAt: at, ExpiresAt: at.Add(time.Hour)})
		if err != nil {
			t.Fatal(err)
		}
	}
	if err := mem.InviteChannelAgent(ctx, tid, store.ChannelLobby, "box-a", "c-101", now); err != nil {
		t.Fatal(err)
	}
	read := func(st store.Store) (map[string]string, map[string]string, error) {
		s := rulesServer(st, room)
		page, aerr := s.agentTopicPage(ctx, tid, "box-a", "c-101", store.TopicQuery{Channel: store.ChannelLobby, Limit: 10})
		sel, serr := s.resolveTopicSelector(ctx, tid, "HUM-1", topicSelector{action: actionMulticast, all: true})
		ag, se := map[string]string{}, map[string]string{}
		for _, x := range page.Topics {
			ag[x.TaskID] = x.Subject
		}
		for _, x := range sel {
			se[x.TaskID] = x.Title
		}
		me, merr := memberRows(t, s, tid, "HUM-1")
		if !maps.Equal(me, ag) || (merr == nil) != (aerr == nil) {
			t.Errorf("the member's list %v %v, the agent's %v %v, want the same", me, merr, ag, aerr)
		}
		return ag, se, errors.Join(aerr, serr)
	}
	want := map[string]string{room: "", tapir: "tapir open"}
	ag, se, err := read(lockedMem{mem})
	if err != nil || !maps.Equal(ag, want) || !maps.Equal(se, want) {
		t.Fatalf("CONTROL with the lookup: %v %v %v, want %v", ag, se, err, want)
	}
	if ag, se, err := read(noLookup{lockedMem: lockedMem{mem}}); err != nil || !maps.Equal(ag, want) || !maps.Equal(se, want) {
		t.Errorf("no lookup: %v %v %v, want %v", ag, se, err, want)
	}
	if ag, _, err := read(unlockedBoxesDown{mem}); err != nil || len(ag) != 3 || ag[room] != "lobby plans" {
		t.Errorf("no lock: %v %v, want 3 rows, the lobby's first line, and no lookup", ag, err)
	}
	var page, at time.Time
	if ag, se, err := read(boxesAt{lockedMem{mem}, &page, &at}); err != nil || len(ag)+len(se) != 0 || !at.Equal(page) {
		t.Errorf("no topic found: %v %v %v, want no row; asked at %v, the page at %v", ag, se, err, at, page)
	}
	for what, st := range map[string]store.Store{"boxes down": boxesDown{lockedMem{mem}}, "access down": accessDown{noLookup{lockedMem: lockedMem{mem}}}} {
		ag, se, err := read(st)
		if !errors.Is(err, errRulesDown) || len(ag)+len(se) != 0 {
			t.Errorf("%s: %v %v %v, want the error and no row", what, ag, se, err)
		}
	}
	// moderation: a topic whose opening line is hidden is in no list
	if err := mem.SetHidden(ctx, tid, "00000000-0000-4000-8000-0000000000b2", true, "HUM-9", now); err != nil {
		t.Fatal(err)
	}
	left := map[string]string{room: "lobby plans", urial: "urial open"}
	if ag, se, err := read(mem); err != nil || !maps.Equal(ag, left) || !maps.Equal(se, left) {
		t.Errorf("hidden opening line: %v %v %v, want %v", ag, se, err, left)
	}
}
