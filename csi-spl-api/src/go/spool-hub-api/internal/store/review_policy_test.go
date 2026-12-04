package store

import (
	"context"
	"errors"
	"testing"
	"time"
)

// spec 115 section 13 (SPL-7253): Workspace settings -> Vendor split ->
// Code reviews. The code_review split row and the review policy, on Memory
// and Postgres.
//
// The defaults are TODAY's rule (owner HUM-10 msg 10ce89de, poll 0ad69890,
// answer T): code_review reads agy 100, backup claude, unset (the author's
// vendor is never drawn, so a claude author gets agy and an agy author the
// backup claude), and the policy reads same-vendor fallback off, an
// exception lasting 24 h, unset. Saving the defaults unchanged stores the
// same values (nothing changes). The owner's later numbers (msg 01c4012c:
// agy 70, grok 30, backup claude, fallback on) store and read back.
// CONTROLS: mistral at any weight, or as the backup, is refused in
// code_review (owner 2026-11-24, msgs 65a45673 and 591ca574) and writes
// nothing; an exception of 0 or 169 h is refused.
func TestCodeReviewSplitKind(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 12, 4, 7, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			sk := st.(SplitKinds)
			tid := newTenant(t, st)
			row := func() SplitKind {
				t.Helper()
				rows, err := sk.SplitKinds(ctx, tid)
				if err != nil {
					t.Fatalf("read: %v", err)
				}
				for _, k := range rows {
					if k.Kind == SplitReviewKind {
						return k
					}
				}
				t.Fatalf("no %s row in %d rows", SplitReviewKind, len(rows))
				return SplitKind{}
			}
			same := func(k SplitKind, backup string, set bool, w map[string]int) {
				t.Helper()
				if k.Backup != backup || k.Set != set {
					t.Fatalf("code_review = %+v, want backup %s set %v", k, backup, set)
				}
				for _, v := range AgentKinds {
					if k.Weights[v] != w[v] {
						t.Fatalf("code_review %s=%d, want %d", v, k.Weights[v], w[v])
					}
				}
			}
			today := map[string]int{"agy": 100}
			same(row(), "claude", false, today)
			if m := row().Main(); m != "agy" {
				t.Fatalf("main %q, want agy", m)
			}

			// saving the section unchanged stores the same values
			d := row()
			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{By: "HUM-1", Set: []SplitKind{{Kind: d.Kind, Weights: d.Weights, Backup: d.Backup}}}, now); err != nil {
				t.Fatalf("save unchanged: %v", err)
			}
			same(row(), "claude", true, today)

			owner := map[string]int{"agy": 70, "grok": 30}
			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{By: "HUM-1", Set: []SplitKind{{Kind: SplitReviewKind, Weights: owner, Backup: "claude"}}}, now); err != nil {
				t.Fatalf("owner's numbers: %v", err)
			}
			same(row(), "claude", true, owner)

			for label, k := range map[string]SplitKind{
				"mistral weight (CONTROL)": {Kind: SplitReviewKind, Weights: map[string]int{"agy": 90, "mistral": 10}, Backup: "claude"},
				"mistral backup":           {Kind: SplitReviewKind, Weights: map[string]int{"agy": 100}, Backup: "mistral"},
			} {
				if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{Set: []SplitKind{k}}, now); !errors.Is(err, ErrBadSplitKind) {
					t.Errorf("%s: %v, want ErrBadSplitKind", label, err)
				}
			}
			same(row(), "claude", true, owner)

			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{Reset: []string{SplitReviewKind}}, now); err != nil {
				t.Fatalf("reset: %v", err)
			}
			same(row(), "claude", false, today)
		})
	}
}

func TestReviewPolicy(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 12, 4, 7, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			rp, ok := st.(ReviewPolicies)
			if !ok {
				t.Fatalf("%s keeps no review policy", name)
			}
			tid, other := newTenant(t, st), newTenant(t, st)
			read := func(tenant string) ReviewPolicy {
				t.Helper()
				p, err := rp.ReviewPolicy(ctx, tenant)
				if err != nil {
					t.Fatalf("read %s: %v", tenant, err)
				}
				return p
			}
			if p := read(tid); p != DefaultReviewPolicy() || p.SameVendorFallback || p.ExceptionHours != 24 || p.Set {
				t.Fatalf("default = %+v", p)
			}

			// saving the default unchanged stores the same values
			if err := rp.SetReviewPolicy(ctx, tid, ReviewPolicy{ExceptionHours: 24, UpdatedBy: "HUM-1"}, now); err != nil {
				t.Fatalf("save unchanged: %v", err)
			}
			if p := read(tid); p.SameVendorFallback || p.ExceptionHours != 24 || !p.Set || p.UpdatedBy != "HUM-1" || !p.UpdatedAt.Equal(now) {
				t.Fatalf("unchanged save = %+v", p)
			}

			if err := rp.SetReviewPolicy(ctx, tid, ReviewPolicy{SameVendorFallback: true, ExceptionHours: 48, UpdatedBy: "HUM-2"}, now); err != nil {
				t.Fatalf("set: %v", err)
			}
			if p := read(tid); !p.SameVendorFallback || p.ExceptionHours != 48 || !p.Set || p.UpdatedBy != "HUM-2" {
				t.Fatalf("set = %+v", p)
			}
			for _, h := range []int{0, -1, 169} {
				if err := rp.SetReviewPolicy(ctx, tid, ReviewPolicy{ExceptionHours: h}, now); !errors.Is(err, ErrBadReviewPolicy) {
					t.Errorf("hours %d: %v, want ErrBadReviewPolicy", h, err)
				}
			}
			if p := read(tid); !p.SameVendorFallback || p.ExceptionHours != 48 {
				t.Fatalf("a refused set wrote: %+v", p)
			}
			if p := read(other); p.Set {
				t.Fatalf("another workspace reads it set: %+v", p)
			}
			if err := rp.ResetReviewPolicy(ctx, tid); err != nil {
				t.Fatalf("reset: %v", err)
			}
			if p := read(tid); p != DefaultReviewPolicy() {
				t.Fatalf("after reset = %+v", p)
			}
		})
	}
}
