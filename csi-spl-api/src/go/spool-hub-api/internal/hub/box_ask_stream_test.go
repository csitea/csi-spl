package hub_test

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9765: `spool ask list` read the whole book once per 256 KiB page, for
// the hub ran ListFleetAsks again for every page asked. One list is one read.

// askReadSpy counts the hub's reads of the ask book per workspace.
type askReadSpy struct {
	store.Store
	mu    sync.Mutex
	reads map[string]int
}

func (s *askReadSpy) ListFleetAsks(ctx context.Context, tenant, fleet, role string, all bool, now time.Time) ([]store.FleetAsk, error) {
	s.mu.Lock()
	s.reads[tenant]++
	s.mu.Unlock()
	return s.Store.ListFleetAsks(ctx, tenant, fleet, role, all, now)
}

// taken is the reads of a workspace since the last taken.
func (s *askReadSpy) taken(tenant string) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := s.reads[tenant]
	s.reads[tenant] = 0
	return n
}

func askSpyRig(t *testing.T) (*env, *askReadSpy) {
	t.Helper()
	spy := &askReadSpy{reads: map[string]int{}}
	e := archiveEnv(t, func(o *hub.Options) { spy.Store, o.Store = o.Store, spy })
	return e, spy
}

// askBookOf puts n asks of about 900 bytes, every seventh left open or queued.
func askBookOf(t *testing.T, e *env, tid string, n int) {
	t.Helper()
	ctx, now, pad, disc := context.Background(), time.Now().UTC(), strings.Repeat("x", 440), uuidV4()
	for i := range n {
		id, at := fmt.Sprintf("%08x-0000-4000-8000-%012x", i, i), now.Add(time.Duration(i-n)*time.Second)
		if _, _, err := e.st.PutFleetAsk(ctx, tid, store.FleetAsk{Fleet: "main", AskID: id, Role: "orch", Kind: "task",
			From: "c-002@box-b", Topic: "t", Discussion: disc, Summary: pad}, "box-b", at); err != nil {
			t.Fatalf("put %d: %v", i, err)
		}
		u := store.AskUpdate{Fleet: "main", AskID: id, Op: store.AskDone, By: "c-001@box-b", Reason: "closed " + pad}
		if i%14 == 0 {
			continue // open
		} else if i%7 == 0 {
			u.Op, u.Reason, u.Class, u.IssueKey = store.AskQueue, "", "bug", "SPL-1"
		}
		if _, err := e.st.UpdateFleetAsk(ctx, tid, u, "box-b", at); err != nil {
			t.Fatalf("%s %d: %v", u.Op, i, err)
		}
	}
}

// The counting test. RED CONTROL (the CLI and hub of origin/master): 1000 asks
// in 5 reads, one per page.
func TestBoxAskListIsOneReadOfTheBook(t *testing.T) {
	e, spy := askSpyRig(t)
	tid, _ := e.tenant()
	b := e.box(tid, "box-b", "CLE-08")
	e.pin(tid, b)
	list := func(in action.AskArgs, want int) {
		t.Helper()
		in.Fleet = "main"
		spy.taken(tid)
		got := askCall(t, b, in)
		if n := spy.taken(tid); n != 1 || len(got.Asks) != want {
			t.Errorf("list role %q all %v: %d asks in %d reads of the book, want %d in 1", in.Role, in.All, len(got.Asks), n, want)
		}
	}
	list(action.AskArgs{Role: "orch", All: true}, 0)
	const n = 1000 // five pages
	askBookOf(t, e, tid, n)
	list(action.AskArgs{Role: "orch", All: true}, n)
	list(action.AskArgs{All: true}, n)
	list(action.AskArgs{Role: "orch"}, (n+6)/7)
	list(action.AskArgs{Role: "od", Free: true}, 0)

	// same rows, order, position and priority as the store's own read
	as, err := e.st.ListFleetAsks(context.Background(), tid, "main", "orch", true, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	raw, err := action.Ask(context.Background(), b.cfg, action.AskArgs{Fleet: "main", Role: "orch", All: true, Hub: b.c})
	if err != nil {
		t.Fatal(err)
	}
	var got struct{ Asks []hub.AskRow }
	if err := json.Unmarshal(raw, &got); err != nil || len(got.Asks) != len(as) {
		t.Fatalf("%d rows, the store has %d (%v)", len(got.Asks), len(as), err)
	}
	for i, a := range as {
		if g := got.Asks[i]; g.AskID != a.AskID || g.State != a.State || g.Position != a.Position || g.QueueLen != a.QueueLen || g.Priority != a.Priority {
			t.Fatalf("row %d: %+v, the store has %+v", i, g, a)
		}
	}
	if strings.Contains(string(raw), `"more"`) || strings.Contains(string(raw), `"next"`) {
		t.Error("the merged answer carries a paging field")
	}
}

// An older CLI asks page by page, with no stream: it gets one page an ask and
// every row, as before.
func TestBoxAskListPageByPageStillWorks(t *testing.T) {
	e, _ := askSpyRig(t)
	tid, _ := e.tenant()
	b := e.box(tid, "box-b", "CLE-08")
	e.pin(tid, b)
	const n = 700
	askBookOf(t, e, tid, n)
	seen, after, pages := map[string]bool{}, "", 0
	for {
		raw, err := b.c.Ask(context.Background(), "list", "main", json.RawMessage(fmt.Sprintf(`{"role":"orch","all":true,"page":true,"after":%q}`, after)))
		if err != nil {
			t.Fatal(err)
		}
		var got struct {
			Asks []hub.AskRow
			Next string
			More bool
		}
		if err := json.Unmarshal(raw, &got); err != nil || got.More {
			t.Fatalf("page %d: more %v, %v", pages, got.More, err)
		}
		pages++
		for _, r := range got.Asks {
			seen[r.AskID] = true
		}
		if after = got.Next; after == "" {
			break
		}
	}
	if len(seen) != n || pages < 3 {
		t.Fatalf("%d asks in %d pages, want %d in 3 or more", len(seen), pages, n)
	}
}

// Two workspaces list at the same time: each gets its own book in one read.
func TestBoxAskListTwoWorkspacesAtOnce(t *testing.T) {
	e, spy := askSpyRig(t)
	sizes := []int{600, 900}
	var wg sync.WaitGroup
	for i, n := range sizes {
		tid, _ := e.tenant()
		b := e.box(tid, fmt.Sprintf("box-%d", i), fmt.Sprintf("CLE-1%d", i))
		e.pin(tid, b)
		askBookOf(t, e, tid, n)
		wg.Go(func() {
			raw, err := action.Ask(context.Background(), b.cfg, action.AskArgs{Fleet: "main", All: true, Hub: b.c})
			var got askOut
			if err == nil {
				err = json.Unmarshal(raw, &got)
			}
			if r := spy.taken(tid); err != nil || len(got.Asks) != n || r != 1 {
				t.Errorf("workspace %d: %d asks in %d reads, want %d in 1 (%v)", i, len(got.Asks), r, n, err)
			}
		})
	}
	wg.Wait()
}
