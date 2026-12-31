package hub

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

var errDown = errors.New("store down (test)")

type locksDown struct{ *store.Memory }

func (locksDown) LockedBoxes(context.Context, string) ([]string, error) { return nil, errDown }

type moderationDown struct{ *store.Memory }

func (moderationDown) HiddenMessages(context.Context, string, time.Time) (map[string]store.HiddenMessage, error) {
	return nil, errDown
}

// The agent's topic list, the topic export and the bulk selection answer an
// error and no row when the lock read or the moderation read fails. RED
// CONTROL: ignore the error of the one read and its case answers rows.
func TestTopicListsFailClosed(t *testing.T) {
	const tid, room = "t1", "00000000-0000-4000-8000-000000000001"
	ctx, now, mem := context.Background(), time.Now().UTC(), store.NewMemory()
	_, err := mem.InsertMessage(ctx, store.Message{TenantID: tid, MsgID: "00000000-0000-4000-8000-0000000000aa", TaskID: room,
		Channel: store.ChannelLobby, IsParent: 1, FromBox: WUIBox, FromID: "HUM-1", ToBox: WUIBox, ToID: "ALL-0", Msg: []byte(`{"body":"hello"}`),
		TS: now, ReceivedAt: now, ExpiresAt: now.Add(time.Hour)})
	if err = errors.Join(err, mem.InviteChannelAgent(ctx, tid, store.ChannelLobby, "box-a", "c-101", now)); err != nil {
		t.Fatal(err)
	}
	for what, st := range map[string]store.Store{"up": mem, "locks down": locksDown{mem}, "moderation down": moderationDown{mem}} {
		s := &Server{o: Options{Store: st, Log: zerolog.Nop(), Now: time.Now, DemoWorkspace: tid, LobbyTaskID: room, Authorizer: rbac.Fixed(rbac.Developer)}}
		page, lerr := s.agentTopicPage(ctx, tid, "box-a", "c-101", store.TopicQuery{Channel: store.ChannelLobby, Limit: 10})
		rows, xerr := s.topicExportRows(ctx, tid, room, "HUM-1")
		sel, serr := s.resolveTopicSelector(ctx, tid, "HUM-1", topicSelector{action: actionMulticast, all: true})
		n, want := [3]int{len(page.Topics), len(rows), len(sel)}, [3]int{}
		if st == store.Store(mem) { // CONTROL
			want = [3]int{1, 1, 1}
		}
		for i, err := range []error{lerr, xerr, serr} {
			if n[i] != want[i] || (want[i] == 0) != errors.Is(err, errDown) {
				t.Errorf("%s, %s: %d rows, %v, want %d", what, []string{"agent list", "export", "selection"}[i], n[i], err, want[i])
			}
		}
	}
}
