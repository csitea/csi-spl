package hub

import (
	"context"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// boxTopicsDown: the channel counts' lookup fails; noSkipper cannot count
// under a lock.
type boxTopicsDown struct{ lockedMem }
type noSkipper struct {
	lockedMem
	BoxTopics struct{}
}

func (boxTopicsDown) BoxTopics(context.Context, string, []string, time.Time) (map[string]store.TopicBoxes, error) {
	return nil, errRulesDown
}

// A lookup that fails, or is not there, answers the error and no row.
// RED CONTROL: "err = nil" after BoxTopics.
func TestChannelCountsFailClosed(t *testing.T) {
	mem := lockedMem{store.NewMemory()}
	for name, c := range map[string]struct {
		st       store.Store
		answered bool
	}{"all reads up": {mem, true}, "lookup down": {boxTopicsDown{mem}, false}, "no skipper": {noSkipper{lockedMem: mem}, false}} {
		s := &Server{o: Options{Store: c.st, Log: zerolog.Nop(), Now: time.Now}}
		if rows, err := s.viewChannelStats(context.Background(), "t1", nil, "HUM-1"); (err == nil) != c.answered || (len(rows) > 0) != c.answered {
			t.Errorf("%s: %v %v, want answered %v", name, rows, err, c.answered)
		}
	}
}
