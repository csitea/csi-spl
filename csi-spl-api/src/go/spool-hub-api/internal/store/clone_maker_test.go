package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// cloneRig: a tenant with a spare admin (the last-admin guard), the maker
// admin whose access ends at end (nil: no end), and start, which starts the
// maker's act-as of a developer.
func cloneRig(t *testing.T, pg *Postgres, end *time.Time) (tid, maker string, start func() (Clone, error)) {
	t.Helper()
	tid = newTenant(t, pg)
	seatMember(t, pg, tid, "admin")
	maker, target := seatMember(t, pg, tid, "admin"), seatMember(t, pg, tid, "developer")
	if err := pg.SetMemberAccessUntil(context.Background(), tid, maker, end); err != nil {
		t.Fatal(err)
	}
	return tid, maker, func() (Clone, error) {
		now := time.Now().UTC()
		return pg.StartClone(context.Background(), CloneStart{TenantID: tid, TargetHum: target, AdminName: "A",
			CreatedBy: maker, ExpiresAt: now.Add(time.Hour)}, now)
	}
}

// SPL-9978: an act-as clone's seat holds only while its maker's does: an end
// past or exactly now, a suspension or a removal of the maker refuses it; an
// end cleared or moved later, an end in another workspace, or a live maker
// (the CONTROL) keeps it.
func TestCloneSeatFollowsMaker(t *testing.T) {
	pg, ctx := rlsStore(t), context.Background()
	at := func(d time.Duration) *time.Time { u := time.Now().Add(d); return &u }
	end := func(tid, m string, ds ...*time.Time) (err error) {
		for _, d := range ds {
			err = errors.Join(err, pg.SetMemberAccessUntil(ctx, tid, m, d))
		}
		return err
	}
	for why, c := range map[string]struct {
		do   func(tid, maker string) error
		live bool
	}{
		"live maker":            {func(string, string) error { return nil }, true},
		"end ahead":             {func(tid, m string) error { return end(tid, m, at(time.Hour)) }, true},
		"end past":              {func(tid, m string) error { return end(tid, m, at(-time.Minute)) }, false},
		"end exactly now":       {func(tid, m string) error { return end(tid, m, at(0)) }, false},
		"end past, cleared":     {func(tid, m string) error { return end(tid, m, at(-time.Minute), nil) }, true},
		"end past, moved later": {func(tid, m string) error { return end(tid, m, at(-time.Minute), at(time.Hour)) }, true},
		"suspended":             {func(tid, m string) error { return pg.SetMemberDisabled(ctx, tid, m, true, time.Now()) }, false},
		"removed":               {func(tid, m string) error { return pg.RemoveMember(ctx, tid, m) }, false},
		"ended in another workspace": {func(_, m string) error {
			other := newTenant(t, pg)
			seatMember(t, pg, other, "admin")
			return errors.Join(pg.inTenant(ctx, other, func(tx pgx.Tx) error {
				_, err := tx.Exec(ctx, `INSERT INTO tenant_memberships (tenant_id, human_id, role, admitted_by)
					VALUES ($1, $2, 'admin', 'operator')`, other, m)
				return err
			}), end(other, m, at(-time.Minute)))
		}, true},
	} {
		t.Run(why, func(t *testing.T) {
			tid, maker, start := cloneRig(t, pg, nil)
			cl, err := start()
			if err != nil {
				t.Fatal(err)
			}
			if err := c.do(tid, maker); err != nil {
				t.Fatal(err)
			}
			if _, err := pg.MemberRole(ctx, cl.CloneHum, tid); (err == nil) != c.live {
				t.Fatalf("clone MemberRole: %v, want live=%v", err, c.live)
			}
		})
	}
}

// An end set BEFORE the act-as and never written again: the clock alone ends
// the clone's seat with its maker's.
func TestCloneSeatEndsOnMakersClock(t *testing.T) {
	pg, ctx, end := rlsStore(t), context.Background(), time.Now().Add(2*time.Second)
	tid, _, start := cloneRig(t, pg, &end)
	cl, err := start()
	if _, err2 := pg.MemberRole(ctx, cl.CloneHum, tid); err != nil || err2 != nil && time.Now().Before(end) {
		t.Fatalf("clone before the end: %v %v", err, err2)
	}
	for deadline := end.Add(10 * time.Second); ; time.Sleep(50 * time.Millisecond) { // bounded poll on the event
		_, err := pg.MemberRole(ctx, cl.CloneHum, tid)
		if errors.Is(err, ErrNotFound) {
			if time.Now().Before(end) {
				t.Fatal("clone refused before its maker's end")
			}
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("clone still live 10 s past its maker's end: %v", err)
		}
	}
}

// Round 2 W1, forced: the maker's end is written while an act-as starts. The
// tenant row is held; the end's write queues on it first, then the act-as,
// which has read its maker by then; both run in that order on release.
func TestCloneSeatEndWrittenDuringStart(t *testing.T) {
	pg := rlsStore(t)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	tid, maker, start := cloneRig(t, pg, nil)
	past, set, started := time.Now().Add(-time.Minute), make(chan error, 1), make(chan error, 1)
	var cl Clone
	waits := func(query string) error { // until a statement starting with query waits on a lock
		for waiting := false; !waiting; time.Sleep(20 * time.Millisecond) {
			if err := pg.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_stat_activity
				WHERE wait_event_type = 'Lock' AND starts_with(query, $1))`, query).Scan(&waiting); err != nil {
				return err
			}
		}
		return nil
	}
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `SELECT 1 FROM tenants WHERE tenant_id = $1 FOR UPDATE`, tid); err != nil {
			return err
		}
		go func() { set <- pg.SetMemberAccessUntil(ctx, tid, maker, &past) }()
		if err := waits(`SELECT 1 FROM tenants WHERE tenant_id = $1 FOR UPDATE`); err != nil {
			return err
		}
		go func() { var err error; cl, err = start(); started <- err }()
		return waits(`INSERT INTO tenant_memberships (tenant_id, human_id, role, created_at, admitted_by`)
	}); err != nil {
		t.Fatal(err)
	}
	if err := errors.Join(<-set, <-started); err != nil {
		t.Fatal(err)
	}
	if role, err := pg.MemberRole(ctx, cl.CloneHum, tid); err == nil {
		t.Fatalf("maker ended, the clone is live as %q", role)
	}
}
