package store

import (
	"context"
	"sync"
	"testing"

	"github.com/jackc/pgx/v5"
)

// SPL-8192: two transactions that make a workspace's default namespace at
// once both get the one row. Before the fix the INSERT arbitrated only on
// workspace_doc_namespace_one_default, so the loser broke
// workspace_doc_namespace_top_slug (23505) instead (TestWorkspaceDocProperty
// seeds on one workspace, wf 10 run 49794896822). Postgres only.
//
// Each round: a fresh workspace, N transactions that each open and
// scope themselves first, then all call docNamespaceDefault at the same
// release, and all commit. N is the pool's size, at most docNsRaceMax: each
// caller holds a connection at the barrier. Every call returns the same id with no error, and
// the workspace holds exactly one default row.
// CONTROL: with the arbiter put back to (tenant_id) WHERE is_default, this
// test fails 23505 on the top_slug index.
const (
	docNsRaceRounds = 40
	docNsRaceMax    = 8
)

func TestDocNamespaceDefaultConcurrentFirstUse(t *testing.T) {
	pg := rlsStore(t)
	ctx := context.Background()
	n := min(int(pg.Pool().Config().MaxConns), docNsRaceMax)
	if n < 2 {
		t.Skipf("pool of %d connection(s): no race to run", n)
	}
	for r := 0; r < docNsRaceRounds; r++ {
		tenant := newTenant(t, pg)
		ids, errs := docNsRaceRound(ctx, pg, tenant, n)
		for i, err := range errs {
			if err != nil {
				t.Fatalf("round %d, caller %d: %v", r, i, err)
			}
		}
		for i, id := range ids {
			if id == "" || id != ids[0] {
				t.Fatalf("round %d: caller %d got namespace %q, caller 0 %q", r, i, id, ids[0])
			}
		}
		var defaults int
		if err := pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
			return tx.QueryRow(ctx, `SELECT count(*) FROM workspace_doc_namespace
				WHERE tenant_id = $1 AND is_default`, tenant).Scan(&defaults)
		}); err != nil {
			t.Fatal(err)
		}
		if defaults != 1 {
			t.Fatalf("round %d: %d default namespaces, want 1", r, defaults)
		}
	}
}

// docNsRaceRound runs n first uses of tenant's default namespace at
// once: each in its own tenant transaction, held open at a barrier until all
// are scoped, then released together.
func docNsRaceRound(ctx context.Context, pg *Postgres, tenant string, n int) ([]string, []error) {
	ids, errs := make([]string, n), make([]error, n)
	var ready, done sync.WaitGroup
	release := make(chan struct{})
	ready.Add(n)
	done.Add(n)
	for i := 0; i < n; i++ {
		go func(i int) {
			defer done.Done()
			waited := false
			errs[i] = pg.inTenant(ctx, tenant, func(tx pgx.Tx) error {
				waited = true
				ready.Done()
				<-release
				var err error
				ids[i], err = docNamespaceDefault(ctx, tx, tenant)
				return err
			})
			if !waited {
				ready.Done()
			}
		}(i)
	}
	ready.Wait()
	close(release)
	done.Wait()
	return ids, errs
}
