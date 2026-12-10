package store

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of rdb 0365. Every statement runs in the tenant scope except
// the retention prune, which is the operator's (every tenant at once).

// AddUIFeatureCounts is ONE multi-row upsert per batch. The keys go in
// sorted order, so two concurrent batches of one tenant and day lock the
// rows in the same order and never deadlock.
func (s *Postgres) AddUIFeatureCounts(ctx context.Context, tenant string, day time.Time, counts map[string]int) error {
	if len(counts) == 0 {
		return nil
	}
	if why := CheckUIFeatureCounts(counts); why != "" {
		return fmt.Errorf("ui feature counts: %s", why)
	}
	keys := make([]string, 0, len(counts))
	for k := range counts {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	var sb strings.Builder
	args := make([]any, 0, 2+2*len(keys))
	args = append(args, tenant, uiDay(day))
	for i, k := range keys {
		if i > 0 {
			sb.WriteString(", ")
		}
		fmt.Fprintf(&sb, "($1, $2, $%d, $%d)", 3+2*i, 4+2*i)
		args = append(args, k, counts[k])
	}
	return s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO wui_ui_feature_counts (tenant_id, day, feature_key, opens)
			VALUES `+sb.String()+`
			ON CONFLICT (tenant_id, day, feature_key) DO UPDATE
			SET opens = wui_ui_feature_counts.opens + EXCLUDED.opens`, args...)
		return err
	})
}

// ListUIFeatureCounts sums one tenant's opens per feature key from the
// day of since on, most opened first, ties by key in byte order.
func (s *Postgres) ListUIFeatureCounts(ctx context.Context, tenant string, since time.Time) ([]UIFeatureCount, error) {
	out := []UIFeatureCount{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT feature_key, sum(opens)::bigint, count(*)::int
			FROM wui_ui_feature_counts
			WHERE tenant_id = $1 AND day >= $2
			GROUP BY feature_key
			ORDER BY sum(opens) DESC, feature_key COLLATE "C"`, tenant, uiDay(since))
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var c UIFeatureCount
			if err := rows.Scan(&c.Key, &c.Opens, &c.Days); err != nil {
				return err
			}
			out = append(out, c)
		}
		return rows.Err()
	})
	return out, err
}

// PruneUIFeatureCounts deletes every tenant's rows older than the day of
// before, as the operator role, and returns how many rows it removed.
func (s *Postgres) PruneUIFeatureCounts(ctx context.Context, before time.Time) (int, error) {
	n := 0
	err := s.asOperator(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM wui_ui_feature_counts WHERE day < $1`, uiDay(before))
		if err != nil {
			return err
		}
		n = int(tag.RowsAffected())
		return nil
	})
	return n, err
}
