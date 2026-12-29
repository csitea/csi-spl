package store

import (
	"context"
	"sync"
	"sync/atomic"
	"testing"

	"github.com/jackc/pgx/v5"
)

// SPL-9492: a released repo-sync lock is free the moment release returns, so
// a "Sync now" right after another sync is not answered "busy".
// RED CONTROL: release with conn.Close alone and
// TestRepoSyncLockFreeOnRelease counts refusals: Close does not wait for the
// server, which frees a session lock only when the backend ends.

const (
	repoSyncLockWorkers = 8
	repoSyncLockRounds  = 100
)

// TestRepoSyncLockFreeOnRelease: each worker takes, releases and retakes the
// lock of its own slug, so nobody else can hold it. A connection that is
// already open asks first (the shortest gap), then TryRepoSyncLock itself.
// The caller's context is cancelled before the release, as when the browser
// of a "Sync now" went away.
func TestRepoSyncLockFreeOnRelease(t *testing.T) {
	pg := pgOnly(t)
	var probed, retaken atomic.Int64 // refusals right after a release
	var wg sync.WaitGroup
	for i := 0; i < repoSyncLockWorkers; i++ {
		slug := "csitea/" + uid("lock-")
		wg.Add(1)
		go func() {
			defer wg.Done()
			repoSyncLockRoundsOf(t, pg, slug, &probed, &retaken)
		}()
	}
	wg.Wait()
	if p, r := probed.Load(), retaken.Load(); p != 0 || r != 0 {
		t.Errorf("lock still held right after its release: %d by an open connection, %d by TryRepoSyncLock, of %d releases",
			p, r, repoSyncLockWorkers*repoSyncLockRounds)
	}
}

// repoSyncLockRoundsOf is one worker of TestRepoSyncLockFreeOnRelease.
func repoSyncLockRoundsOf(t *testing.T, pg *Postgres, slug string, probed, retaken *atomic.Int64) {
	bg := context.Background()
	probe, err := pgx.ConnectConfig(bg, pg.pool.Config().ConnConfig.Copy())
	if err != nil {
		t.Errorf("probe connection: %v", err)
		return
	}
	defer probe.Close(bg) //nolint:errcheck
	for n := 0; n < repoSyncLockRounds; n++ {
		ctx, cancel := context.WithCancel(bg)
		release, held, err := pg.TryRepoSyncLock(ctx, slug)
		cancel()
		if err != nil {
			t.Errorf("lock %s: %v", slug, err)
			return
		}
		if !held {
			retaken.Add(1)
			continue
		}
		release()
		// The transaction lock of a lone statement is gone when it answers.
		var free bool
		if err := probe.QueryRow(bg, `SELECT pg_try_advisory_xact_lock(hashtextextended('repo-sync/' || $1, 143))`, slug).Scan(&free); err != nil {
			t.Errorf("probe %s: %v", slug, err)
			return
		}
		if !free {
			probed.Add(1)
		}
	}
}

// TestRepoSyncLockReleaseOfALostConnection: the unlock fails when the
// server already ended the session; release still returns and the lock is free.
func TestRepoSyncLockReleaseOfALostConnection(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	slug := "csitea/" + uid("lost-")
	release, held, err := pg.TryRepoSyncLock(ctx, slug)
	if err != nil || !held {
		t.Fatalf("lock: %v %v", held, err)
	}
	// Ends the holder and waits (up to 5 s) until its backend is gone.
	var ended bool
	if err := pg.Pool().QueryRow(ctx, `SELECT pg_terminate_backend(l.pid, 5000)
		FROM pg_locks l, (SELECT hashtextextended('repo-sync/' || $1, 143) AS k) key
		WHERE l.locktype = 'advisory' AND l.granted AND l.objsubid = 1
		  AND l.classid::bigint = ((k >> 32) & 4294967295) AND l.objid::bigint = (k & 4294967295)`,
		slug).Scan(&ended); err != nil || !ended {
		t.Fatalf("end the holder's session: %v %v", ended, err)
	}
	release()
	again, held, err := pg.TryRepoSyncLock(ctx, slug)
	if err != nil || !held {
		t.Fatalf("lock after a lost session: %v %v", held, err)
	}
	again()
}
