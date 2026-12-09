package store

import (
	"context"
	"errors"
	"testing"
	"time"
)

// spec 115 HUB-1: the vendor split per task kind (rdb 0163) as the hub reads
// and writes it. Run on Memory and Postgres. A fresh workspace reads the
// spec 115 section 2 table, every kind unset; a set kind reads back whole
// with its writer; a refused patch writes nothing, not even its good kinds;
// a reset kind reads as the default again; another workspace sees none of it.
// agy takes coding work (owner HUM-10 msg dc673043, SPL-4826): agy 20 and
// agy the backup store in the coding kinds on both drivers (rdb 0262 drops
// 0163's no-agy-coding CHECK). agy takes secret-class work (owner HUM-10,
// t1 bc110159, msgs 6bc5e849, b846aec4, SPL-7604, rdb 0364): agy the backup
// in secret and agy 10 in orchestration store on both drivers. CONTROL:
// qwen in orchestration beside a good i18n is refused and writes neither
// kind. reporting (spec 177 B1, rdb 0344)
// reads agy 100 / claude unset, stores a row with mistral and codex (not a
// secret-class kind) on both drivers, and resets; on Postgres it is red
// while tenant_agent_split_kind_kind_check lacks 'reporting'.
func TestSplitKinds(t *testing.T) {
	ctx := context.Background()
	now := time.Date(2026, 10, 10, 9, 0, 0, 0, time.UTC)
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			sk, ok := st.(SplitKinds)
			if !ok {
				t.Fatalf("%s keeps no agent split per kind", name)
			}
			tid, other := newTenant(t, st), newTenant(t, st)
			read := func(tenant string) map[string]SplitKind {
				t.Helper()
				rows, err := sk.SplitKinds(ctx, tenant)
				if err != nil || len(rows) != len(SplitTaskKinds) {
					t.Fatalf("read %s: %d rows, %v", tenant, len(rows), err)
				}
				out := map[string]SplitKind{}
				for i, k := range rows {
					if k.Kind != SplitTaskKinds[i] {
						t.Fatalf("row %d is %s, want %s", i, k.Kind, SplitTaskKinds[i])
					}
					out[k.Kind] = k
				}
				return out
			}
			want := func(k SplitKind, main, backup string, set bool, w map[string]int) {
				t.Helper()
				if k.Main() != main || k.Backup != backup || k.Set != set || len(k.Weights) != len(AgentKinds) {
					t.Fatalf("%s = %+v, want main %s backup %s set %v", k.Kind, k, main, backup, set)
				}
				for _, v := range AgentKinds {
					if k.Weights[v] != w[v] {
						t.Fatalf("%s: %s=%d, want %d", k.Kind, v, k.Weights[v], w[v])
					}
				}
			}

			got := read(tid)
			for _, d := range DefaultSplitKinds() {
				want(got[d.Kind], d.Main(), d.Backup, false, d.Weights)
			}
			want(got["simple_coding"], "claude", "agy", false, map[string]int{"claude": 44, "agy": 41, "codex": 15})
			want(got["tests"], "claude", "agy", false, map[string]int{"claude": 70, "agy": 15, "codex": 15})
			want(got["specs_and_docs"], "agy", "claude", false, map[string]int{"agy": 80, "mistral": 15, "claude": 5})
			want(got["orchestration"], "claude", "grok", false, map[string]int{"claude": 100})
			want(got["reporting"], "agy", "claude", false, map[string]int{"agy": 100})

			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{By: "HUM-1", Set: []SplitKind{
				{Kind: "simple_coding", Weights: map[string]int{"mistral": 60, "claude": 30, "grok": 10}, Backup: "claude"},
				{Kind: "secret", Weights: map[string]int{"claude": 70, "mistral": 30}, Backup: "mistral"},
				{Kind: "orchestration", Weights: map[string]int{"grok": 60, "mistral": 40}, Backup: "claude"},
			}}, now); err != nil {
				t.Fatalf("set: %v", err)
			}
			got = read(tid)
			want(got["simple_coding"], "mistral", "claude", true, map[string]int{"mistral": 60, "claude": 30, "grok": 10})
			want(got["secret"], "claude", "mistral", true, map[string]int{"claude": 70, "mistral": 30})
			want(got["orchestration"], "grok", "claude", true, map[string]int{"grok": 60, "mistral": 40})
			// grok takes secret work (the data rule, owner msgs 26117740, 474f32a0)
			if err := sk.SetSplitKinds(ctx, other, SplitKindPatch{By: "HUM-1", Set: []SplitKind{
				{Kind: "secret", Weights: map[string]int{"claude": 60, "grok": 40}, Backup: "grok"},
			}}, now); err != nil {
				t.Fatalf("secret on grok: %v", err)
			}
			// agy takes secret-class work too (owner msgs 6bc5e849, b846aec4, rdb 0364)
			if err := sk.SetSplitKinds(ctx, other, SplitKindPatch{By: "HUM-1", Set: []SplitKind{
				{Kind: "secret", Weights: map[string]int{"claude": 100}, Backup: "agy"},
				{Kind: "orchestration", Weights: map[string]int{"claude": 90, "agy": 10}, Backup: "grok"},
			}}, now); err != nil {
				t.Fatalf("agy in secret and orchestration: %v", err)
			}
			got2 := read(other)
			want(got2["secret"], "claude", "agy", true, map[string]int{"claude": 100})
			want(got2["orchestration"], "claude", "grok", true, map[string]int{"claude": 90, "agy": 10})
			if err := sk.SetSplitKinds(ctx, other, SplitKindPatch{Reset: []string{"secret", "orchestration"}}, now); err != nil {
				t.Fatalf("reset secret: %v", err)
			}
			if got["simple_coding"].UpdatedBy != "HUM-1" || !got["simple_coding"].UpdatedAt.Equal(now) {
				t.Fatalf("writer: %q %v", got["simple_coding"].UpdatedBy, got["simple_coding"].UpdatedAt)
			}
			want(got["tests"], "claude", "agy", false, map[string]int{"claude": 70, "agy": 15, "codex": 15})

			for label, p := range map[string]SplitKindPatch{
				"qwen in orchestration beside a good i18n (CONTROL)": {Set: []SplitKind{
					{Kind: "i18n", Weights: map[string]int{"agy": 90, "claude": 10}, Backup: "claude"},
					{Kind: "orchestration", Weights: map[string]int{"claude": 90, "qwen": 10}, Backup: "grok"}}},
				"secret on qwen":             {Set: []SplitKind{{Kind: "secret", Weights: map[string]int{"claude": 90, "qwen": 10}, Backup: "mistral"}}},
				"secret qwen backup":         {Set: []SplitKind{{Kind: "secret", Weights: map[string]int{"claude": 100}, Backup: "qwen"}}},
				"secret on codex":            {Set: []SplitKind{{Kind: "secret", Weights: map[string]int{"claude": 85, "codex": 15}, Backup: "grok"}}},
				"orchestration codex backup": {Set: []SplitKind{{Kind: "orchestration", Weights: map[string]int{"claude": 100}, Backup: "codex"}}},
				"orchestration qwen backup":  {Set: []SplitKind{{Kind: "orchestration", Weights: map[string]int{"claude": 100}, Backup: "qwen"}}},
				"sum 99":                     {Set: []SplitKind{{Kind: "tests", Weights: map[string]int{"claude": 70, "mistral": 29}, Backup: "mistral"}}},
				"tie":                        {Set: []SplitKind{{Kind: "tests", Weights: map[string]int{"claude": 50, "mistral": 50}, Backup: "mistral"}}},
				"backup is main":             {Set: []SplitKind{{Kind: "tests", Weights: map[string]int{"claude": 70, "mistral": 30}, Backup: "claude"}}},
				"alias kind":                 {Reset: []string{"hard"}},
				"named twice":                {Set: []SplitKind{{Kind: "secret", Weights: map[string]int{"claude": 100}, Backup: "mistral"}}, Reset: []string{"secret"}},
				"empty":                      {},
			} {
				if err := sk.SetSplitKinds(ctx, tid, p, now); !errors.Is(err, ErrBadSplitKind) {
					t.Errorf("%s: %v, want ErrBadSplitKind", label, err)
				}
			}
			got = read(tid)
			want(got["simple_coding"], "mistral", "claude", true, map[string]int{"mistral": 60, "claude": 30, "grok": 10})
			want(got["i18n"], "agy", "claude", false, map[string]int{"agy": 100})

			// agy codes: a weight and the backup in the coding kinds.
			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{Set: []SplitKind{
				{Kind: "complex_coding", Weights: map[string]int{"claude": 80, "agy": 20}, Backup: "agy"},
				{Kind: "tests", Weights: map[string]int{"claude": 70, "mistral": 30}, Backup: "agy"},
				// codex (rdb 0283, SPL-5454): a weight and the backup in a coding kind.
				{Kind: "specs_and_docs", Weights: map[string]int{"agy": 60, "codex": 40}, Backup: "codex"},
			}, By: "HUM-1"}, now); err != nil {
				t.Fatalf("agy in the coding kinds: %v", err)
			}
			got = read(tid)
			want(got["complex_coding"], "claude", "agy", true, map[string]int{"claude": 80, "agy": 20})
			want(got["tests"], "claude", "agy", true, map[string]int{"claude": 70, "mistral": 30})
			want(got["specs_and_docs"], "agy", "codex", true, map[string]int{"agy": 60, "codex": 40})

			for _, k := range read(other) {
				if k.Set {
					t.Fatalf("another workspace reads %s as set", k.Kind)
				}
			}

			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{Reset: []string{"simple_coding"}}, now); err != nil {
				t.Fatalf("reset: %v", err)
			}
			got = read(tid)
			want(got["simple_coding"], "claude", "agy", false, map[string]int{"claude": 44, "agy": 41, "codex": 15})
			want(got["secret"], "claude", "mistral", true, map[string]int{"claude": 70, "mistral": 30})

			// reporting (spec 177 B1): a PATCH stores, mistral and codex
			// included, and a reset reads the default again.
			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{By: "HUM-1", Set: []SplitKind{
				{Kind: "reporting", Weights: map[string]int{"agy": 60, "mistral": 25, "codex": 15}, Backup: "claude"},
			}}, now); err != nil {
				t.Fatalf("set reporting: %v", err)
			}
			want(read(tid)["reporting"], "agy", "claude", true, map[string]int{"agy": 60, "mistral": 25, "codex": 15})
			if err := sk.SetSplitKinds(ctx, tid, SplitKindPatch{Reset: []string{"reporting"}}, now); err != nil {
				t.Fatalf("reset reporting: %v", err)
			}
			want(read(tid)["reporting"], "agy", "claude", false, map[string]int{"agy": 100})
		})
	}
}
