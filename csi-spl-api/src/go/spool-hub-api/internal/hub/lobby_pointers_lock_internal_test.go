package hub

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// lobbyDown fails the lobby row's own read.
type lobbyDown struct{ lockedMem }

func (s lobbyDown) ViewTopics(ctx context.Context, tenant string, q store.TopicQuery) ([]store.TopicRow, error) {
	if len(q.SkipBoxes) > 0 {
		return nil, errRulesDown
	}
	return s.lockedMem.ViewTopics(ctx, tenant, q)
}

// A lookup that fails answers 500 and no row, for the lobby
// row and the pointers. RED CONTROLS: "err = nil" after each.
func TestLobbyRowAndPointersFailClosed(t *testing.T) {
	const tid, room, hum = "t1", "00000000-0000-4000-8000-000000000001", "HUM-1"
	now, mem := time.Now().UTC(), store.NewMemory()
	if _, err := mem.InsertMessage(context.Background(), store.Message{TenantID: tid, MsgID: "00000000-0000-4000-8000-0000000000b1", TaskID: room,
		Channel: store.ChannelLobby, FromBox: WUIBox, FromID: hum, ToBox: "box-a", ToID: "c-101", Body: "tapir", Msg: []byte(`{"body":"tapir"}`),
		Env: []byte(`{"from_box":"box-wui","to_box":"box-a","msg":{"task_id":"` + room + `"}}`), TS: now, ReceivedAt: now, ExpiresAt: now.Add(time.Hour)}); err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		name    string
		st      store.Store
		lob, dm bool // answered
	}{{"all reads up", lockedMem{mem}, true, true},
		{"lobby down", lobbyDown{lockedMem{mem}}, false, true}, {"boxes down", boxesDown{lockedMem{mem}}, true, false}} {
		s := &Server{o: Options{Store: c.st, Log: zerolog.Nop(), Now: time.Now, LobbyTaskID: room, Authorizer: rbac.Fixed(rbac.Developer)}}
		// each row read by itself: the page's own boxes lookup is part 4's
		out := []viewTopic{{TaskID: room, Count: 9}}
		if err := s.lobbyRow(context.Background(), tid, lockView{locks: map[string]*store.BoxLock{"box-x": nil}}, store.TopicQuery{Now: now.Add(time.Minute), Limit: 2}, out); (err == nil) != c.lob {
			t.Errorf("%s: lobby row %v, want answered %v", c.name, err, c.lob)
		}
		w, body := httptest.NewRecorder(), topicsBody{}
		ok := s.attachDMPointers(w, httptest.NewRequest(http.MethodGet, "/", nil), store.Tenant{ID: tid}, store.TopicQuery{DM: true, Agent: "c-101",
			AgentBox: "box-a", Viewer: hum, Now: now.Add(time.Minute)}, modView{}, lockView{locks: map[string]*store.BoxLock{"box-x": nil}}, &body)
		if ok != c.dm || (len(body.Pointers) == 1) != c.dm || (w.Code == http.StatusInternalServerError) == c.dm {
			t.Errorf("%s: pointers %v, %d of them, status %d, want answered %v", c.name, ok, len(body.Pointers), w.Code, c.dm)
		}
	}
	m := store.ViewMsg{Env: []byte(`{"msg":{"task_id":"` + strings.ToUpper("00000000-0000-4000-8000-0000000000aa") + `"}}`)}
	if got := pointerTask(m); got != "00000000-0000-4000-8000-0000000000aa" {
		t.Errorf("pointerTask at home = %q", got)
	}
	m.Move = store.MoveMark{TaskID: room, At: now}
	if got := pointerTask(m); got != room {
		t.Errorf("pointerTask of a moved line = %q, want the topic it is in now", got)
	}
}
