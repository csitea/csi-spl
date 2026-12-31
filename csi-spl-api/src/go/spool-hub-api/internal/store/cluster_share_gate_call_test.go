package store

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"reflect"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Spec 199 row B1b part 2b change ii-b (SPL-7152): clusterShareGate in
// SetRoster of both stores, control C3.

// gateRig is an operator, csitea (min 30, max 75 %) and two workspaces of G on
// two listed boxes of 16 cores.
type gateRig struct {
	t                *testing.T
	st               Store
	op, csi, g1, g2  string
	boxA, boxB, away string
}

func newGateRig(t *testing.T, st Store) gateRig {
	r := gateRig{t, st, newTenant(t, st), newTenant(t, st), newTenant(t, st), newTenant(t, st), uid("a-"), uid("b-"), uid("x-")}
	switch s := st.(type) {
	case *Memory:
		s.shareGate = &shareGateConf{r.op, shareKnobs}
	case *Postgres:
		s.shareGate = &shareGateConf{r.op, shareKnobs}
	}
	ctx := context.Background()
	for _, box := range []string{r.boxA, r.boxB, r.away} {
		if box != r.away {
			_, _, err := st.(FleetDeskBoxes).PutFleetDeskBox(ctx, box, "HUM-1")
			r.must(err)
			r.must(st.(BoxStats).AppendBoxStat(ctx, r.op, BoxStat{Box: box, WriterBox: box, At: gateNow.Add(-time.Minute), CPUs: 16, Load1: 16, MemTotalKB: 64 * gib, MemAvailKB: 32 * gib}))
		}
		for _, ws := range []string{r.op, r.csi, r.g1, r.g2} {
			r.must(st.PutPin(ctx, ws, box, pubkey(), false, gateNow, gateNow))
			r.must(st.TouchBox(ctx, ws, box, gateNow))
		}
	}
	setWaiting(t, st, ClusterShareWaiting{WorkspaceID: r.op}, gateNow.Add(-time.Hour)) // no set another test left
	sc := workday(r.csi, 30)
	sc.Windows[0].MaxPct = 75
	_, err := st.(ClusterShareStore).SetClusterShare(ctx, sc, shareOperator, gateNow)
	r.must(err)
	return r
}

func (r gateRig) must(err error) {
	r.t.Helper()
	if err != nil {
		r.t.Fatal(err)
	}
}

// use is one lane of ws that takes cores of each box; the lane estimate too.
func (r gateRig) use(ws string, cores float32) {
	for _, box := range []string{r.boxA, r.boxB} {
		putLanes(r.t, r.st.(BoxLaneUsageStore), box, gateNow.Add(-time.Minute), BoxLaneUsage{AgentID: "c-900", WorkTenant: ws, CPUCores: cores})
	}
}

// seat announces agents and checks the roster after it: the new one, or on a
// hold for reason the one before.
func (r gateRig) seat(what, ws, box, agents, reason string) {
	r.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	before, err := r.st.Roster(ctx, ws)
	r.must(err)
	err = r.st.SetRoster(ctx, ws, box, strings.Fields(agents), gateNow)
	after, rerr := r.st.Roster(ctx, ws)
	r.must(rerr)
	var over *ErrClusterShareExceeded
	want := strings.Fields(agents)
	if errors.As(err, &over); reason != "" {
		want = before[box]
	}
	if (err != nil) != (reason != "") || over != nil && (over.Reason != reason || over.Workspace != ws) || strings.Join(after[box], " ") != strings.Join(want, " ") {
		r.t.Errorf("%s: %v, roster %v, want reason %q and %v", what, err, after[box], reason, want)
	}
}

// TestClusterShareGate runs on a pool of ONE connection: a read that takes a
// second one hangs until the deadline.
func TestClusterShareGate(t *testing.T) {
	shareStores(t)
	for name, st := range claimKeyDrivers(t, 1) {
		t.Run(name, func(t *testing.T) {
			r := newGateRig(t, st)
			r.use(r.csi, 11)
			r.seat("the last seat", r.csi, r.boxA, "c-101", "")
			r.seat("at its max", r.csi, r.boxA, "c-101 c-102", "at_max")
			r.seat("role seat", r.csi, r.boxA, "c-001 c-101", "")
			r.seat("a box outside the pool", r.csi, r.away, "c-103", "")
			r.seat("the operator is not charged for csitea's lanes", r.op, r.boxA, "c-104", "")
			dedicate(t, st, r.csi, r.boxB)
			r.seat("the asker's own pin is dedicated", r.csi, r.boxB, "c-105", "")
			r.seat("only removes", r.csi, r.boxA, "c-001", "")
			r.use(r.op, 16)
			r.seat("the operator's own use", r.op, r.boxB, "c-106", "at_max")

			var log bytes.Buffer
			was := slog.Default()
			slog.SetDefault(slog.New(slog.NewTextHandler(&log, nil)))
			defer slog.SetDefault(was)
			quiet := newGateRig(t, st) // no usage: the one seat is all of a busy box
			quiet.seat("nothing runs", quiet.g1, quiet.boxA, "c-107", "")
			quiet.seat("the same workspace", quiet.g1, quiet.boxB, "c-107", "")
			quiet.seat("at max by an estimate", quiet.g1, quiet.boxA, "c-107 c-108", "")
			if n := strings.Count(log.String(), "cluster.share.gate"); n != 1 || !strings.Contains(log.String(), "at_max rests on missing data") {
				t.Errorf("%d log lines, want 1: %s", n, log.String())
			}
		})
	}
}

// gateTracer counts what goes to the server, and calls the func a call's
// context carries before its commit.
type gateTracer struct{ sent atomic.Int32 }

type beforeCommit struct{}

func (g *gateTracer) TraceQueryStart(ctx context.Context, _ *pgx.Conn, d pgx.TraceQueryStartData) context.Context {
	g.sent.Add(1)
	if f, ok := ctx.Value(beforeCommit{}).(func()); ok && d.SQL == "commit" {
		f()
	}
	return ctx
}
func (*gateTracer) TraceQueryEnd(context.Context, *pgx.Conn, pgx.TraceQueryEndData) {}

func tracedStore(t *testing.T) (*Postgres, *gateTracer) {
	pgOnly(t)
	shareStores(t)
	cfg, err := pgxpool.ParseConfig(perfDSN(t))
	if err != nil {
		t.Fatal(err)
	}
	tr := &gateTracer{}
	cfg.ConnConfig.Tracer, cfg.MaxConns = tr, 4
	pool, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(pool.Close)
	return &Postgres{pool: pool}, tr
}

// TestClusterShareGateRace is C3: G is one lane below its max of 100, and two
// of its workspaces announce from two boxes. The first call is held right
// before its commit until the second has ended or waits for the gate's lock.
// (Two calls of ONE workspace already wait for its tenants row: botSeatGate.)
// RED CONTROL: without the lock both are seated.
func TestClusterShareGateRace(t *testing.T) {
	pg, _ := tracedStore(t)
	r := newGateRig(t, pg)
	r.use(r.g1, 15)
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	second := make(chan error, 1)
	first := pg.SetRoster(context.WithValue(ctx, beforeCommit{}, func() {
		done := make(chan struct{})
		go func() {
			defer close(done)
			second <- pg.SetRoster(ctx, r.g2, r.boxB, []string{"c-102"}, gateNow)
		}()
		for waits := false; !waits && ctx.Err() == nil; {
			select {
			case <-done:
				return
			default: // the query paces the loop, ctx ends it
				pg.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_locks WHERE locktype = 'advisory' AND NOT granted)`).Scan(&waits) //nolint:errcheck
			}
		}
	}), r.g1, r.boxA, []string{"c-101"}, gateNow)
	var over *ErrClusterShareExceeded
	if err := <-second; first != nil || !errors.As(err, &over) || over.Reason != "at_max" {
		t.Errorf("first %v, second %v; want one seated and one at_max", first, err)
	}
}

// TestClusterShareGateOff: without the field SetRoster sends what it sent
// before the gate existed; with it and no rdb 0450 it adds the savepoint and
// its release, for no new agent the asker's row too: no lock and no measure. After the gate the operator scope is off.
func TestClusterShareGateOff(t *testing.T) {
	pg, tr := tracedStore(t)
	r, ctx := newGateRig(t, pg), context.Background()
	r.use(r.csi, 12)
	r.must(pg.SetRoster(ctx, r.op, r.away, []string{"c-001"}, gateNow)) // the probes
	sent := func(agents, reason string) int {
		before := tr.sent.Load()
		err := pg.SetRoster(ctx, r.csi, r.boxA, strings.Fields(agents), gateNow)
		if (err != nil) != (reason != "") {
			t.Errorf("%s: %v, want %q", agents, err, reason)
		}
		return int(tr.sent.Load() - before)
	}
	on := pg.shareGate
	sent("c-101", "at_max")
	r.must(pg.inTenant(ctx, r.g1, func(tx pgx.Tx) error {
		r.must(pg.clusterShareGate(ctx, tx, r.g1, r.boxA, []string{"c-101"}, gateNow))
		var scope string
		if err := tx.QueryRow(ctx, `SELECT current_setting('app.rls_scope', true)`).Scan(&scope); err != nil || scope != "" {
			t.Errorf("scope after the gate %q (%v), want none", scope, err)
		}
		return nil
	}))
	roleOnly := sent("c-001", "")
	pg.shareGate = nil
	off := sent("c-101", "")
	pg.shareGate, pg.share.ok, pg.share.check = on, false, func(context.Context) (bool, error) { return false, nil }
	noTable := sent("c-101 c-102", "")
	if got, want := []int{off, noTable, roleOnly}, []int{gateOffSent, gateOffSent + 2, gateOffSent + 3}; !reflect.DeepEqual(got, want) {
		t.Errorf("sent %v, want %v", got, want)
	}
}

// gateOffSent: begin, scope, botSeatGate, vendorCapGate, commit; the batch is
// not counted. The same on origin/master before the gate.
const gateOffSent = 5
