package hub_test

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// shareStore answers SetRoster as the gate of spec 199 3.2 will: a roster that
// adds an agent and has more than max is over the workspace's share. The vendor
// cap comes first, here on c-009; q-500 is a store that fails.
type shareStore struct {
	store.Store
	max int
}

func (s *shareStore) SetRoster(ctx context.Context, tenant, box string, agents []string, now time.Time) error {
	had, err := s.Roster(ctx, tenant)
	if err != nil {
		return err
	}
	adds := slices.ContainsFunc(agents, func(a string) bool { return !slices.Contains(had[box], a) })
	switch {
	case slices.Contains(agents, "q-500"):
		return errors.New("store down (test)")
	case slices.Contains(agents, "c-009"):
		return &store.VendorCapError{Tenant: tenant, Vendor: "claude", Cap: 1, Live: 2}
	case adds && len(agents) > s.max:
		return fmt.Errorf("set roster: %w", &store.ErrClusterShareExceeded{
			Workspace: tenant, Reason: "at_max", MinPct: 30, MaxPct: 60, UsedPct: 61.5, Window: "Mon-Fri 08:00-18:00"})
	}
	return s.Store.SetRoster(ctx, tenant, box, agents, now)
}

// Spec 199 3.2: a workspace over its cluster share keeps its seated agents and
// loses only the new ones there is no room for. One case per place in ws.go:
// the hello (seatRoster), the announce (onAnnounce) and the loop in
// admitUnderCaps, there behind a vendor cap that refused the roster first.
func TestClusterShareRoster(t *testing.T) {
	ends := map[string][]string{wire.THello: {wire.TWelcome}, wire.TAnnounce: {wire.TRoster, wire.TAnnounceError}}
	for _, tc := range []struct {
		name            string
		hello, announce []string
		want            string // the box's roster after the last frame
		left            string // the agents the one log line names, "" for no line
		refused         bool
	}{
		{"hello", []string{"c-004", "q-004", "q-005", "q-006"}, nil, "c-004,q-004,q-005", `"q-006"`, false},
		{"announce", []string{"c-004", "q-004"}, []string{"c-004", "q-004", "q-005", "q-006", "q-007"}, "c-004,q-004,q-005", `"q-006","q-007"`, false},
		{"loop behind a vendor cap", []string{"c-004", "q-004"}, []string{"c-004", "c-009", "q-004", "q-005", "q-006"}, "c-004,q-004,q-005", `"q-006"`, false},
		{"room for all", []string{"c-004", "q-004"}, []string{"c-004", "q-004", "q-005"}, "c-004,q-004,q-005", "", false},
		{"another store error", []string{"c-004", "q-004"}, []string{"c-004", "q-004", "q-500"}, "c-004,q-004", "", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			logs := &logBuf{}
			e := newEnv(t, func(o *hub.Options) {
				o.Store, o.Log = &shareStore{Store: o.Store, max: 3}, zerolog.New(logs)
			})
			tid, _ := e.tenant()
			a := e.box(tid, "box-a", "c-004", "q-004") // seated before the hello
			e.pin(tid, a)
			c, n := e.raw(tid)
			defer c.Close(websocket.StatusNormalClosure, "") //nolint:errcheck
			h := helloFrame(a, n, time.Now().UTC().Format(time.RFC3339), wire.RoleBox)
			h.Agents = tc.hello
			frames := []wire.Frame{h}
			if tc.announce != nil {
				frames = append(frames, wire.Frame{Type: wire.TAnnounce, Agents: tc.announce})
			}
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			var last wire.Frame
			for _, f := range frames {
				wsjson.Write(ctx, c, f) //nolint:errcheck // the read below fails then
				for last = (wire.Frame{}); !slices.Contains(ends[f.Type], last.Type); {
					last = wire.Frame{}
					if err := wsjson.Read(ctx, c, &last); err != nil {
						t.Fatalf("no answer to the %s: %v", f.Type, err)
					}
				}
			}
			if refused := last.Type == wire.TAnnounceError; refused != tc.refused {
				t.Fatalf("refused %v, want %v: %+v", refused, tc.refused, last)
			}
			r, err := e.st.Roster(ctx, tid)
			if got := strings.Join(r["box-a"], ","); err != nil || got != tc.want {
				t.Fatalf("roster %q (%v), want %q", got, err, tc.want)
			}
			line, count := `"agents":[`+tc.left+`],"workspace":"`+tid+`","reason":"at_max"`, strings.Count(logs.String(), "cluster share: agents")
			if (tc.left == "" && count != 0) || (tc.left != "" && (count != 1 || !strings.Contains(logs.String(), line))) {
				t.Fatalf("%d log lines, want one with %s (none when no agent is left out):\n%s", count, line, logs)
			}
		})
	}
}
