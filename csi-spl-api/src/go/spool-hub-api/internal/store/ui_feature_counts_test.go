package store

import (
	"context"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestUIFeatureKeysPinRdbCheck pins rdb 0365's feature_key CHECK to the Go
// shape, and every allow-listed key to that shape (SPL-7607).
func TestUIFeatureKeysPinRdbCheck(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join(sqlDir(t), "0365_wui_ui_feature_counts.sql"))
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `feature_key ~ '`+uiFeatureKeyRe.String()+`'`) {
		t.Errorf("0365 feature_key CHECK is not %s", uiFeatureKeyRe)
	}
	seen := map[string]bool{}
	for _, k := range UIFeatureKeys {
		if !uiFeatureKeyRe.MatchString(k) || seen[k] {
			t.Errorf("allow-list key %q: bad shape or duplicate", k)
		}
		seen[k] = true
	}
}

func TestCheckUIFeatureCounts(t *testing.T) {
	if why := CheckUIFeatureCounts(map[string]int{"route:home": 1, "dialog:channel_create": 1000}); why != "" {
		t.Fatalf("CONTROL: a good batch refused: %s", why)
	}
	for name, c := range map[string]map[string]int{
		"unknown key":      {"dialog:nope": 1},
		"right shape, off": {"panel:user_id": 1},
		"free text":        {"route:home?u=a@example.com": 1},
		"zero":             {"route:home": 0},
		"negative":         {"route:home": -3},
		"over the max":     {"route:home": UIFeatureOpensMax + 1},
	} {
		if CheckUIFeatureCounts(c) == "" {
			t.Errorf("%s: %v taken", name, c)
		}
	}
	many := map[string]int{}
	for i := 0; i <= UIFeatureKeysMax; i++ {
		many["route:k"+strconv.Itoa(i)] = 1
	}
	if CheckUIFeatureCounts(many) == "" {
		t.Error("more than UIFeatureKeysMax keys taken")
	}
}

// add, sum, tenant scope, prune: on memory and, with SPOOL_TEST_PG_DSN,
// Postgres.
func TestUIFeatureCounts(t *testing.T) {
	ctx := context.Background()
	for name, st := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			uc := st.(UIFeatureCounts)
			tid, other := newTenant(t, st), newTenant(t, st)
			today := time.Now().UTC()
			yesterday := today.Add(-24 * time.Hour)
			old := today.Add(-UIFeatureCountRetention - 48*time.Hour)

			for _, step := range []struct {
				tenant string
				day    time.Time
				counts map[string]int
			}{
				{tid, today, map[string]int{"route:home": 3, "panel:user_menu": 1}},
				{tid, today, map[string]int{"route:home": 2}}, // adds to today's row
				{tid, yesterday, map[string]int{"panel:user_menu": 4, "composer:attach": 5}},
				{tid, old, map[string]int{"dialog:logo": 9}},
				{other, today, map[string]int{"route:home": 100}},
			} {
				if err := uc.AddUIFeatureCounts(ctx, step.tenant, step.day, step.counts); err != nil {
					t.Fatal(err)
				}
			}
			if err := uc.AddUIFeatureCounts(ctx, tid, today, nil); err != nil {
				t.Fatalf("empty batch: %v", err)
			}

			got, err := uc.ListUIFeatureCounts(ctx, tid, yesterday)
			if err != nil {
				t.Fatal(err)
			}
			want := []UIFeatureCount{{"route:home", 5, 1}, {"composer:attach", 5, 1}, {"panel:user_menu", 5, 2}}
			// ties by key: composer:attach < panel:user_menu < route:home
			want = []UIFeatureCount{want[1], want[2], want[0]}
			if len(got) != len(want) {
				t.Fatalf("list %+v, want %+v", got, want)
			}
			for i := range want {
				if got[i] != want[i] {
					t.Fatalf("row %d = %+v, want %+v (all %+v)", i, got[i], want[i], got)
				}
			}
			if one, _ := uc.ListUIFeatureCounts(ctx, tid, today); len(one) != 2 || one[0].Key != "route:home" || one[0].Opens != 5 {
				t.Fatalf("today only %+v", one)
			}
			// tenant scope: the other workspace sees only its own row.
			if oth, _ := uc.ListUIFeatureCounts(ctx, other, time.Time{}); len(oth) != 1 || oth[0].Opens != 100 {
				t.Fatalf("other tenant %+v", oth)
			}

			n, err := uc.PruneUIFeatureCounts(ctx, today.Add(-UIFeatureCountRetention))
			if err != nil || n != 1 {
				t.Fatalf("prune %d: %v", n, err)
			}
			if all, _ := uc.ListUIFeatureCounts(ctx, tid, time.Time{}); len(all) != 3 {
				t.Fatalf("after prune %+v", all)
			}
			if oth, _ := uc.ListUIFeatureCounts(ctx, other, time.Time{}); len(oth) != 1 {
				t.Fatalf("other tenant after prune %+v", oth)
			}
		})
	}
}

// The 0365 CHECKs refuse a key outside the shape and a negative count, and
// RLS refuses a row written into another tenant, on the raw table.
func TestUIFeatureCountsRLSIsolation(t *testing.T) {
	pg, ok := drivers(t)["postgres"].(*Postgres)
	if !ok {
		t.Skip("needs $SPOOL_TEST_PG_DSN")
	}
	ctx := context.Background()
	tid, other := newTenant(t, pg), newTenant(t, pg)
	ins := func(scope, rowTenant, key string, opens int) error {
		return pg.inTenant(ctx, scope, func(tx pgx.Tx) error {
			_, err := tx.Exec(ctx, `INSERT INTO wui_ui_feature_counts (tenant_id, day, feature_key, opens)
				VALUES ($1, current_date, $2, $3)`, rowTenant, key, opens)
			return err
		})
	}
	if err := ins(tid, tid, "route:home", 1); err != nil {
		t.Fatalf("CONTROL: row refused: %v", err)
	}
	for _, bad := range []struct {
		key   string
		opens int
	}{{"route:Home", 1}, {"user:abc", 1}, {"route:a b", 1}, {"route:" + strings.Repeat("a", 41), 1}, {"route:x", -1}} {
		if err := ins(tid, tid, bad.key, bad.opens); err == nil {
			t.Errorf("rdb took %+v", bad)
		}
	}
	if err := ins(tid, other, "route:lobby", 1); err == nil {
		t.Error("RLS took a row for another tenant")
	}
	var seen int
	if err := pg.inTenant(ctx, other, func(tx pgx.Tx) error {
		return tx.QueryRow(ctx, `SELECT count(*) FROM wui_ui_feature_counts`).Scan(&seen)
	}); err != nil || seen != 0 {
		t.Fatalf("other tenant reads %d rows of the first: %v", seen, err)
	}
}
