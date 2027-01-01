package hub

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// boxTopicsDown: the channel counts' lookup fails; noSkipper cannot count
// under a lock; moderationDown and firstLinesDown fail the demo workspace's reads.
type boxTopicsDown struct{ lockedMem }
type moderationDown struct{ *store.Memory }
type firstLinesDown struct{ *store.Memory }
type noSkipper struct {
	lockedMem
	BoxTopics struct{}
}

func (boxTopicsDown) BoxTopics(context.Context, string, []string, time.Time) (map[string]store.TopicBoxes, error) {
	return nil, errRulesDown
}

func (moderationDown) HiddenMessages(context.Context, string, time.Time) (map[string]store.HiddenMessage, error) {
	return nil, errRulesDown
}
func (firstLinesDown) FirstLines(context.Context, string, []string, time.Time) ([]store.TopicRow, error) {
	return nil, errRulesDown
}

// A lookup that fails, or is not there, answers the error and no row.
// RED CONTROL: "err = nil" after BoxTopics, moderation or FirstLines.
func TestChannelCountsFailClosed(t *testing.T) {
	mem, now := lockedMem{store.NewMemory()}, time.Now()
	if _, err := mem.InsertMessage(context.Background(), store.Message{TenantID: "t1", MsgID: "m1", TaskID: "a1", Channel: store.ChannelLobby, Body: "x",
		Msg: []byte(`{"body":"x"}`), ReceivedAt: now, ExpiresAt: now.Add(time.Hour)}); err != nil {
		t.Fatal(err)
	}
	if err := mem.SetHidden(context.Background(), "t1", "m1", true, "HUM-9", now); err != nil {
		t.Fatal(err)
	}
	for name, c := range map[string]struct {
		st       store.Store
		answered bool
	}{"all reads up": {mem, true}, "lookup down": {boxTopicsDown{mem}, false}, "no skipper": {noSkipper{lockedMem: mem}, false},
		"no lock": {mem.Memory, true}, "moderation down": {moderationDown{mem.Memory}, false}, "first lines down": {firstLinesDown{mem.Memory}, false}} {
		s := rulesServer(c.st, "")
		if rows, err := s.viewChannelStats(context.Background(), "t1", nil, "HUM-1"); (err == nil) != c.answered || (len(rows) > 0) != c.answered {
			t.Errorf("%s: %v %v, want answered %v", name, rows, err, c.answered)
		}
	}
}
