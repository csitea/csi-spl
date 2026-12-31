package store

import (
	"bytes"
	"context"
	"log/slog"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 199 3.2, change iv of row B1b (SPL-7152): a gate that cannot read never
// refuses anybody. Every case asks for a seat a working gate holds (at_max).

// fullRig is a gateRig with csitea at its max; c-101 is what it would hold.
func fullRig(t *testing.T, st Store) gateRig {
	r := newGateRig(t, st)
	r.use(r.csi, 12)
	r.seat("CONTROL: a real hold", r.csi, r.boxA, "c-101", "at_max")
	return r
}

// gateLines is how many lines the gate logs while f runs, and the text.
func gateLines(f func()) (int, string) {
	var log bytes.Buffer
	was := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&log, nil)))
	defer slog.SetDefault(was)
	f()
	return strings.Count(log.String(), "cluster.share.gate"), log.String()
}

// admits seats c-101 past a broken gate: seated, committed, one line with why.
func (r gateRig) admits(what, why string) {
	r.t.Helper()
	if n, log := gateLines(func() { r.seat(what, r.csi, r.boxA, "c-101", "") }); n != 1 || !strings.Contains(log, why) {
		r.t.Errorf("%s: %d log lines, want 1 with %q: %s", what, n, why, log)
	}
}

func TestClusterShareGateBadSchedule(t *testing.T) {
	for name, st := range shareStores(t) {
		t.Run(name, func(t *testing.T) {
			r := fullRig(t, st)
			switch s := st.(type) {
			case *Memory:
				s.mu.Lock()
				c := s.sharesLocked()[r.csi]
				c.Timezone = "No/Where"
				s.sharesLocked()[r.csi] = c
				s.mu.Unlock()
			case *Postgres:
				_, err := s.asOperator2(context.Background(), `UPDATE workspace_cluster_shares SET timezone = 'No/Where' WHERE tenant_id = $1`, r.csi)
				r.must(err)
				t.Cleanup(func() {
					r.must(st.(ClusterShareStore).DeleteClusterShare(context.Background(), r.csi, shareOperator, gateNow))
				})
			}
			r.admits("a bad stored schedule", "No/Where")
		})
	}
}

// TestClusterShareGateReadError: an operator id with a NUL byte makes Postgres
// refuse the first read of the measure, inside the operator scope. The rollback
// ends that scope and the lock_timeout.
func TestClusterShareGateReadError(t *testing.T) {
	pg, _ := tracedStore(t)
	r, ctx := fullRig(t, pg), context.Background()
	settings := func(when string) {
		r.must(pg.inTenant(ctx, r.csi, func(tx pgx.Tx) error {
			if _, err := tx.Exec(ctx, `SET LOCAL lock_timeout = '7s'`); err != nil {
				return err
			}
			if err := pg.clusterShareGate(ctx, tx, r.csi, r.away, []string{"c-102"}, gateNow); err != nil {
				return err
			}
			var scope, tenant, wait string
			err := tx.QueryRow(ctx, `SELECT current_setting('app.rls_scope', true), current_setting('app.tenant_id'), current_setting('lock_timeout')`).Scan(&scope, &tenant, &wait)
			if scope != "" || tenant != r.csi || wait != "7s" {
				t.Errorf("%s: scope %q, tenant %q, lock_timeout %q; want none, %q, 7s", when, scope, tenant, wait, r.csi)
			}
			return err
		}))
	}
	settings("after a gate that admits")
	pg.shareGate.op = "\x00"
	settings("after a rolled-back gate")
	r.admits("a failed read", "22021")
}

func TestClusterShareGateLockWait(t *testing.T) {
	pg, _ := tracedStore(t)
	r, ctx := fullRig(t, pg), context.Background()
	holder, err := pg.pool.Begin(ctx)
	r.must(err)
	defer holder.Rollback(ctx) //nolint:errcheck
	_, err = holder.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtext('cluster_share_gate'))`)
	r.must(err)

	short, cancel := context.WithTimeout(ctx, shareGateLockWait/10)
	defer cancel()
	if n, log := gateLines(func() { err = pg.SetRoster(short, r.csi, r.boxA, []string{"c-101"}, gateNow) }); err == nil || n != 0 {
		t.Errorf("an ended context: %v, %d log lines; want an error and none: %s", err, n, log)
	}
	from := time.Now()
	r.admits("a lock held too long", "55P03")
	if took := time.Since(from); took < shareGateLockWait {
		t.Errorf("admitted after %v, before the bound of %v", took, shareGateLockWait)
	}
}
