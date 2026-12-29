package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/jackc/pgx/v5"
)

// SPL-9978: a join token whose minter's access has ended seats no box, an end
// of exactly now included; it stays unused and redeems once the end is cleared
// or moved later. CONTROLS: no end, an end ahead, a minter with no membership.
func TestRedeemRefusesEndedMinter(t *testing.T) {
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Microsecond)
	past, later := now.Add(-time.Minute), now.Add(time.Microsecond)
	for name, s := range drivers(t) {
		tid := newTenant(t, s)
		admitAs(t, s.(Humans), tid, rbac.Admin) // the last-admin guard refuses an end otherwise
		minter := admitAs(t, s.(Humans), tid, rbac.Admin)
		for _, c := range []struct {
			why, minter  string
			until, reset *time.Time
			want         error
		}{
			{"no end", minter, nil, nil, nil},
			{"end ahead", minter, &later, nil, nil},
			{"no membership", "HUM-999999999", nil, nil, nil},
			{"ended, then cleared", minter, &past, nil, ErrJoinTokenRevoked},
			{"ended, then moved later", minter, &past, &later, ErrJoinTokenRevoked},
			{"ends exactly now", minter, &now, nil, ErrJoinTokenRevoked},
		} {
			t.Run(name+"/"+c.why, func(t *testing.T) {
				jt := opJoinToken(tid, uid("vm-")[:12], now)
				jt.CreatedBy = c.minter
				if err := s.(JoinTokens).CreateJoinToken(ctx, jt); err != nil {
					t.Fatal(err)
				}
				redeem := func(end *time.Time) error {
					if err := s.(MemberAccess).SetMemberAccessUntil(ctx, tid, minter, end); err != nil {
						t.Fatal(err)
					}
					_, err := s.(JoinTokens).RedeemJoinToken(ctx, tid, jt.Hash, jt.BoxID, pubkey(), BoxModeDedicated, now)
					return err
				}
				if err := redeem(c.until); !errors.Is(err, c.want) {
					t.Fatalf("redeem: %v, want %v", err, c.want)
				}
				if c.want == nil {
					return
				}
				if _, err := s.GetPin(ctx, tid, jt.BoxID); !errors.Is(err, ErrNotFound) {
					t.Fatalf("the refused token pinned its box: %v", err)
				}
				if err := redeem(c.reset); err != nil {
					t.Fatalf("redeem after the end is gone: %v", err)
				}
			})
		}
	}
}

// A redeem that starts while the minter's end is being written waits for that
// write and is refused: no box is seated after the write has returned.
func TestRedeemWaitsForMinterEnd(t *testing.T) {
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("postgres only: SPOOL_TEST_PG_DSN is unset")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	now, tid, done := time.Now().UTC(), newTenant(t, pg), make(chan error, 1)
	jt := opJoinToken(tid, uid("vm-")[:12], now)
	jt.CreatedBy = admitAs(t, pg, tid, rbac.Admin)
	if err := pg.CreateJoinToken(ctx, jt); err != nil {
		t.Fatal(err)
	}
	// SetMemberAccessUntil's two statements, held open until the redeem waits.
	err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		if _, _, err := memberTx(ctx, tx, tid, jt.CreatedBy); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, `UPDATE tenant_memberships SET access_until = $3 WHERE tenant_id = $1 AND human_id = $2`,
			tid, jt.CreatedBy, now.Add(-time.Minute))
		go func() {
			_, err := pg.RedeemJoinToken(ctx, tid, jt.Hash, jt.BoxID, pubkey(), BoxModeDedicated, now)
			done <- err
		}()
		for blocked := false; err == nil && !blocked; time.Sleep(10 * time.Millisecond) {
			err = pg.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_stat_activity
				WHERE $1::int = ANY(pg_blocking_pids(pid)))`, tx.Conn().PgConn().PID()).Scan(&blocked)
		}
		return err
	})
	if got := <-done; err != nil || !errors.Is(got, ErrJoinTokenRevoked) {
		t.Fatalf("redeem during the write of the end: %v, want ErrJoinTokenRevoked (write: %v)", got, err)
	}
}
