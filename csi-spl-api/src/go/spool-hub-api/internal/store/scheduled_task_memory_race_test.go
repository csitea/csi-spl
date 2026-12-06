package store

import (
	"context"
	"crypto/ed25519"
	"fmt"
	"sync"
	"testing"
)

// Two Memory stores reach the package maps of scheduled_task_memory.go at
// once (each holds only its own s.mu): spec 187 row S4's event runs do so
// off the request path. Under -race, without memTaskMaps this fails with
// "race detected during execution of test".
func TestMemoryTaskMapsTwoStores(t *testing.T) {
	ctx := context.Background()
	var wg sync.WaitGroup
	for k := 0; k < 8; k++ {
		wg.Add(1)
		go func(k int) {
			defer wg.Done()
			m, tid := NewMemory(), fmt.Sprintf("race%d", k)
			pub, _, _ := ed25519.GenerateKey(nil)
			if err := m.CreateTenant(ctx, Tenant{ID: tid, RootPubKey: pub}); err != nil {
				t.Error(err)
				return
			}
			for i := 0; i < 50; i++ {
				if _, err := m.EventTasks(ctx, tid, "issue"); err != nil {
					t.Error(err)
				}
				if _, err := m.ListRuns(ctx, tid, "00000000-0000-4000-8000-000000000000", 1); err != nil {
					t.Error(err)
				}
			}
		}(k)
	}
	wg.Wait()
}
