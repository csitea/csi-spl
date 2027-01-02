package hub_test

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"slices"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// TestBoxFleetLaneListPages (SPL-9286): a list of every lane row of prd
// fleet main (2005 done rows, ~1.18 MB) crossed the CLI's 1 MiB frame
// limit, and every LANE_ALL=1 read failed as "hub unreachable: socket
// closed". 90 rows of ~15 KB (~1.4 MB): `spool lane` (action.Lane) reads
// every row in pages, in the store's order, and a state list too; a lane
// is closed as do_spl_lane_put closes it (read every row, then put done); one
// unpaged frame still crosses the limit and is named ErrFrameTooLarge, not
// ErrUnreachable; a bad cursor is refused. Memory, and Postgres under
// SPOOL_TEST_PG_DSN (PRE_PUSH_TIER=full).
// RED CONTROL (origin/master 4d3a36dc38): "lane {Fleet:main ...}: hub
// unreachable: socket closed".
func TestBoxFleetLaneListPages(t *testing.T) {
	e, tid, _, _, home, _ := boxArchiveRig(t)
	ctx := context.Background()
	files := make([]string, store.LaneFilesMax)
	for i := range files {
		files[i] = fmt.Sprintf("csi-spl-orc/src/%02d/%s", i, strings.Repeat("x", store.LaneFileMax-20))
	}
	t0 := time.Now().Add(-time.Hour)
	for i := range 90 {
		state := "done"
		if i%10 == 0 {
			state = "live"
		}
		l := store.FleetLane{Fleet: "main", AgentID: fmt.Sprintf("c-%03d", 100+i), AgentBox: "box-b", Repo: "csi-spl",
			Branch: "b", Files: files, Topic: fmt.Sprintf("t-%d", i), IssueKey: "SPL-1", State: state}
		if _, err := e.st.PutFleetLane(ctx, tid, l, "box-b", t0.Add(time.Duration(i*7%90)*time.Second)); err != nil {
			t.Fatalf("seed %d: %v", i, err)
		}
	}
	stored, err := e.st.ListFleetLanes(ctx, tid, "main", time.Now())
	if err != nil {
		t.Fatal(err)
	}
	want := []string{}
	for _, l := range stored {
		want = append(want, l.AgentID)
	}
	ids := func(m laneOut) []string {
		got := []string{}
		for _, l := range m.Lanes {
			got = append(got, l.AgentID)
		}
		return got
	}
	// Default PageBytes (4 MiB) fetches ~1.4 MB in one list frame (SPL-10312).
	if got := ids(laneCall(t, home, action.LaneArgs{Fleet: "main"})); !slices.Equal(got, want) {
		t.Fatalf("every row (1-page), in store order:\n got %v\nwant %v", got, want)
	}
	// Multi-page still works in store order when capped at 256 KiB.
	if got := ids(laneCall(t, home, action.LaneArgs{Fleet: "main", PageBytes: 256 << 10})); !slices.Equal(got, want) {
		t.Fatalf("every row, in store order:\n got %v\nwant %v", got, want)
	}
	if got := laneCall(t, home, action.LaneArgs{Fleet: "main", ListState: "done"}); len(got.Lanes) != 81 {
		t.Fatalf("done rows: %d, want 81", len(got.Lanes))
	}
	// do_spl_lane_put LANE_STATE=done (spl-lane-put.func.sh) reads every row,
	// takes its own row's topic and issue, and writes it done: on origin/master
	// the read came back empty and the put was refused ("topic is required").
	var row hub.LaneRow
	for _, l := range laneCall(t, home, action.LaneArgs{Fleet: "main"}).Lanes {
		if l.AgentID == "c-150" && l.AgentBox == "box-b" {
			row = l
		}
	}
	if row.Topic == "" || row.State != "live" {
		t.Fatalf("the close found no live row of c-150@box-b with a topic: %+v", row)
	}
	if got := laneCall(t, home, action.LaneArgs{Fleet: "main", Agent: row.AgentID, Box: row.AgentBox, Repo: row.Repo,
		Branch: row.Branch, Topic: row.Topic, Issue: row.IssueKey, State: "done"}); len(got.Lanes) != 1 || got.Lanes[0].State != "done" {
		t.Fatalf("close c-150@box-b: %+v", got.Lanes)
	}
	_, err = home.c.Lane(ctx, "list", "main", nil)
	if !errors.Is(err, hubclient.ErrFrameTooLarge) || errors.Is(err, hubclient.ErrUnreachable) ||
		!strings.Contains(err.Error(), "over the frame limit") {
		t.Fatalf("one unpaged frame over the limit: %v, want ErrFrameTooLarge", err)
	}
	sess, err := home.c.DialCompressed(ctx, wire.RoleCLI)
	if err != nil {
		t.Fatalf("DialCompressed: %v", err)
	}
	rawOne, err := sess.Lane(ctx, "list", "main", json.RawMessage(`{"page":true,"page_bytes":4194304}`))
	sess.Close()
	var onePage struct {
		Lanes []hub.LaneRow
		Next  string
	}
	if err != nil || json.Unmarshal(rawOne, &onePage) != nil || len(onePage.Lanes) != 90 || onePage.Next != "" {
		t.Fatalf("page_bytes 4 MiB must answer 90 rows in 1 page: err=%v len=%d next=%q", err, len(onePage.Lanes), onePage.Next)
	}
	rawOld, err := home.c.Lane(ctx, "list", "main", json.RawMessage(`{"page":true}`))
	var oldPage struct{ Next string }
	if err != nil || json.Unmarshal(rawOld, &oldPage) != nil || oldPage.Next == "" {
		t.Fatalf("older client without page_bytes must still page: err=%v next=%q", err, oldPage.Next)
	}
	for _, after := range []string{"no-box", "a@b@c"} {
		row, _ := json.Marshal(map[string]any{"page": true, "after": after})
		if out, err := home.c.Lane(ctx, "list", "main", row); err == nil {
			t.Errorf("hub took cursor %q: %.200s", after, out)
		}
	}
}

// countConn counts the bytes a client reads off its socket.
type countConn struct {
	net.Conn
	n *atomic.Int64
}

func (c countConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.n.Add(int64(n))
	return n, err
}

// TestBoxFleetLaneListIsDeflated (SPL-10312): the list of every row of prd
// fleet main is 1.5 MB (2926 rows), most of the lane map's wait on a slow
// link, and crossed it as plain JSON. `spool lane` offers the hub
// permessage-deflate: the same rows arrive in under half their size. A client
// that makes no offer (an older binary, every box session) gets plain frames.
// A hub that knows no offer is TestLaneListAllPages (its fake hub has none).
// RED CONTROL (origin/master ws.go or lane_page.go): "crossed the wire as".
func TestBoxFleetLaneListIsDeflated(t *testing.T) {
	e, tid, _, _, home, _ := boxArchiveRig(t)
	ctx := context.Background()
	for i := range 1200 {
		l := store.FleetLane{Fleet: "main", AgentID: fmt.Sprintf("c-%03d", 100+i%900), AgentBox: fmt.Sprintf("box-%d", i/900), Repo: "csi-spl",
			Branch: fmt.Sprintf("c-%03d-fix-%x", 100+i%900, i*7919), Scope: fmt.Sprintf("BUG (P%d): the list %x is read in a third of the time", i%5, i*104729),
			Files: []string{}, Topic: uuidV4(), IssueKey: fmt.Sprintf("SPL-%d", 1+i), State: "done"}
		if _, err := e.st.PutFleetLane(ctx, tid, l, "box-b", time.Now().Add(-time.Duration(i)*time.Minute)); err != nil {
			t.Fatalf("seed %d: %v", i, err)
		}
	}
	var wire atomic.Int64
	tr := home.c.HTTP.Transport.(*http.Transport).Clone()
	dial := tr.DialContext
	tr.DialContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
		c, err := dial(ctx, network, addr)
		return countConn{c, &wire}, err
	}
	home.c.HTTP = &http.Client{Transport: tr}

	raw, err := action.Lane(ctx, home.cfg, action.LaneArgs{Fleet: "main", Hub: home.c})
	if err != nil {
		t.Fatal(err)
	}
	var out laneOut
	if err := json.Unmarshal(raw, &out); err != nil || len(out.Lanes) != 1200 {
		t.Fatalf("%d rows, %v; want 1200", len(out.Lanes), err)
	}
	if got := wire.Load(); got > int64(len(raw))/2 {
		t.Fatalf("a list of %d bytes crossed the wire as %d, want under half", len(raw), got)
	}

	wire.Store(0)
	plain, err := home.c.Lane(ctx, "list", "main", json.RawMessage(`{"page":true}`)) // Client.Lane makes no offer
	if err != nil {
		t.Fatal(err)
	}
	if got := wire.Load(); got < int64(len(plain)) {
		t.Fatalf("no offer: a page of %d bytes crossed the wire as %d, want it plain", len(plain), got)
	}
}
