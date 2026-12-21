package store

import (
	"context"
	"database/sql"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// The Postgres saved views (spec 209 4.6, row A2; rdb 0407).
//
// pgScopeViewOwner is the tenant scope plus rdb 0407's owner scope
// (app.view_owner, its own setting: the human scope setting is held to the finance
// stores, and a box is not a human), in one statement. Only inViewOwner
// sets it, from the owner the hub resolved.
const pgScopeViewOwner = `SELECT set_config('app.tenant_id', $1, true), set_config('app.view_owner', $2, true)`

// pgViewsLock serialises the writers of one owner in one workspace (the cap,
// the end position, the name key); two owners never wait on each other.
const pgViewsLock = `SELECT pg_advisory_xact_lock(hashtextextended('saved_views:' || $1 || ':' || $2, 0))`

// pgViewsWake announces a person's views write on the browser wake channel
// ("<tenant>|v:<human>", spec 209 4.7); Postgres delivers it on commit.
const pgViewsWake = `SELECT pg_notify('` + WUIWakeChannel + `', $1 || '|' || $2)`

const savedViewCols = `view_id::text, name, q, sort, COALESCE(types, ''), position, created_at, updated_at`

// inViewOwner runs fn in one transaction scoped to tenant AND owner: a row
// of another owner, or of another workspace, is neither read nor written.
func (s *Postgres) inViewOwner(ctx context.Context, tenant, owner string, fn func(pgx.Tx) error) error {
	if err := checkViewOwner(tenant, owner); err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, s.pool, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, budgeted(ctx, pgScopeViewOwner), tenant, owner); err != nil {
			return err
		}
		return fn(tx)
	})
}

// inViewOwnerWrite is inViewOwner for a write: it takes the owner's lock
// first and, when fn stored something, announces it.
func (s *Postgres) inViewOwnerWrite(ctx context.Context, tenant, owner string, fn func(pgx.Tx) error) error {
	return s.inViewOwner(ctx, tenant, owner, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, pgViewsLock, tenant, owner); err != nil {
			return err
		}
		if err := fn(tx); err != nil {
			return err
		}
		if k := viewWakeKey(owner); k != "" {
			_, err := tx.Exec(ctx, pgViewsWake, tenant, k)
			return err
		}
		return nil
	})
}

func scanSavedView(row pgx.Row) (SavedView, error) {
	var v SavedView
	err := row.Scan(&v.ViewID, &v.Name, &v.Q, &v.Sort, &v.Types, &v.Position, &v.CreatedAt, &v.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return v, ErrNotFound
	}
	return v, err
}

func listViewsTx(ctx context.Context, tx pgx.Tx, tenant, owner string) ([]SavedView, error) {
	rows, err := tx.Query(ctx, `SELECT `+savedViewCols+` FROM saved_views
		WHERE tenant_id = $1 AND owner_id = $2 ORDER BY position, created_at`, tenant, owner)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []SavedView{}
	for rows.Next() {
		v, err := scanSavedView(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, v)
	}
	return out, rows.Err()
}

// viewNameErr maps the name_key unique index to ErrViewNameTaken (the
// check under the lock answers first; this is its backstop).
func viewNameErr(err error) error {
	var pe *pgconn.PgError
	if errors.As(err, &pe) && pe.Code == "23505" {
		return ErrViewNameTaken
	}
	return err
}

func nullTypes(t string) sql.NullString { return sql.NullString{String: t, Valid: t != ""} }

// ListViews is SavedViewStore.ListViews.
func (s *Postgres) ListViews(ctx context.Context, tenant, owner string) ([]SavedView, error) {
	var out []SavedView
	err := s.inViewOwner(ctx, tenant, owner, func(tx pgx.Tx) (err error) {
		out, err = listViewsTx(ctx, tx, tenant, owner)
		return err
	})
	return out, err
}

// viewNameFreeTx is ErrViewNameTaken when key is the name key of one of
// owner's views other than id.
func viewNameFreeTx(ctx context.Context, tx pgx.Tx, tenant, owner, key, id string) error {
	var taken bool
	if err := tx.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM saved_views
		WHERE tenant_id = $1 AND owner_id = $2 AND name_key = $3 AND view_id::text <> $4)`, tenant, owner, key, id).Scan(&taken); err != nil {
		return err
	}
	if taken {
		return ErrViewNameTaken
	}
	return nil
}

// CreateView is SavedViewStore.CreateView.
func (s *Postgres) CreateView(ctx context.Context, tenant, owner string, v SavedView, now time.Time) (SavedView, error) {
	var out SavedView
	err := s.inViewOwnerWrite(ctx, tenant, owner, func(tx pgx.Tx) error {
		var n, next int
		if err := tx.QueryRow(ctx, `SELECT count(*), COALESCE(max(position) + 1, 0) FROM saved_views
			WHERE tenant_id = $1 AND owner_id = $2`, tenant, owner).Scan(&n, &next); err != nil {
			return err
		}
		if n >= ViewsCap {
			return ErrViewsCap
		}
		key := ViewNameKey(v.Name)
		if err := viewNameFreeTx(ctx, tx, tenant, owner, key, ""); err != nil {
			return err
		}
		var err error
		out, err = scanSavedView(tx.QueryRow(ctx, `INSERT INTO saved_views
			(tenant_id, owner_id, view_id, name, name_key, q, sort, types, position, created_at, updated_at)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $10) RETURNING `+savedViewCols,
			tenant, owner, v.ViewID, v.Name, key, v.Q, v.Sort, nullTypes(v.Types), next, now))
		return viewNameErr(err)
	})
	return out, err
}

// UpdateView is SavedViewStore.UpdateView.
func (s *Postgres) UpdateView(ctx context.Context, tenant, owner, id string, now time.Time, edit func(*SavedView) error) (SavedView, error) {
	var out SavedView
	err := s.inViewOwnerWrite(ctx, tenant, owner, func(tx pgx.Tx) error {
		v, err := scanSavedView(tx.QueryRow(ctx, `SELECT `+savedViewCols+` FROM saved_views
			WHERE tenant_id = $1 AND owner_id = $2 AND view_id::text = $3 FOR UPDATE`, tenant, owner, id))
		if err != nil {
			return err
		}
		if err := edit(&v); err != nil {
			return err
		}
		key := ViewNameKey(v.Name)
		if err := viewNameFreeTx(ctx, tx, tenant, owner, key, id); err != nil {
			return err
		}
		out, err = scanSavedView(tx.QueryRow(ctx, `UPDATE saved_views
			SET name = $4, name_key = $5, q = $6, sort = $7, types = $8, updated_at = $9
			WHERE tenant_id = $1 AND owner_id = $2 AND view_id::text = $3 RETURNING `+savedViewCols,
			tenant, owner, id, v.Name, key, v.Q, v.Sort, nullTypes(v.Types), now))
		return viewNameErr(err)
	})
	return out, err
}

// ReorderViews is SavedViewStore.ReorderViews.
func (s *Postgres) ReorderViews(ctx context.Context, tenant, owner string, ids []string, now time.Time) ([]SavedView, error) {
	var out []SavedView
	err := s.inViewOwnerWrite(ctx, tenant, owner, func(tx pgx.Tx) error {
		have, err := listViewsTx(ctx, tx, tenant, owner)
		if err != nil {
			return err
		}
		if !sameIDSet(viewIDs(have), ids) {
			return ErrBadViewOrder
		}
		if _, err := tx.Exec(ctx, `UPDATE saved_views v SET position = u.p - 1, updated_at = $4
			FROM unnest($3::text[]) WITH ORDINALITY AS u(id, p)
			WHERE v.tenant_id = $1 AND v.owner_id = $2 AND v.view_id::text = u.id AND v.position <> u.p - 1`,
			tenant, owner, ids, now); err != nil {
			return err
		}
		out, err = listViewsTx(ctx, tx, tenant, owner)
		return err
	})
	return out, err
}

// DeleteView is SavedViewStore.DeleteView.
func (s *Postgres) DeleteView(ctx context.Context, tenant, owner, id string) error {
	return s.inViewOwnerWrite(ctx, tenant, owner, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM saved_views WHERE tenant_id = $1 AND owner_id = $2 AND view_id::text = $3`,
			tenant, owner, id)
		if err == nil && tag.RowsAffected() == 0 {
			return ErrNotFound
		}
		return err
	})
}

// deleteMemberViewsTx removes a removed member's views, the last statement
// of removeMemberTx (spec 209 4.6). rdb 0407's owner_scope opens USING (read,
// delete) to the saved_views_member_gone scope; WITH CHECK keeps the owner
// rule, so the scope can never write a row. It is set for this statement
// only and the scope the caller's transaction held is put back, so what runs
// after in that shared tenant transaction keeps its scope. No wake: the
// human has no session left in that workspace.
func deleteMemberViewsTx(ctx context.Context, tx pgx.Tx, tenant, humanID string) error {
	var was string
	if err := tx.QueryRow(ctx, `SELECT COALESCE(current_setting('app.rls_scope', true), '')`).Scan(&was); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', 'saved_views_member_gone', true)`); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM saved_views WHERE tenant_id = $1 AND owner_id = $2`, tenant, humanID); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `SELECT set_config('app.rls_scope', $1, true)`, was)
	return err
}
