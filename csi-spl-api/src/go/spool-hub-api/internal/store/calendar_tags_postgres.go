package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// Postgres side of calendar_tags.go (rdb 0296). Every statement runs in the
// tenant's scope; the writes lock the workspace's catalogue with a
// transaction advisory lock, so the 100-tag limit and a move's renumbering
// see every concurrent write.

const calendarTagCols = `tag_id, name, color, position, created_by, created_at, updated_at`

// calendarTagsOrderSQL is sortCalendarTags' order.
const calendarTagsOrderSQL = ` ORDER BY position, lower(name) COLLATE "C", tag_id`

// calendarHasTags is the catalogue probe for rdb 0296 (calendar_tags stands
// for calendar_events.tag_ids too: one migration added them together).
const calendarHasTags = `SELECT to_regclass('calendar_tags') IS NOT NULL`

// hasCalendarTags: is rdb 0296 there yet (the hub may roll first).
func (s *Postgres) hasCalendarTags(ctx context.Context) bool {
	return s.calTags.present(ctx, func(ctx context.Context) (ok bool, err error) {
		err = s.pool.QueryRow(ctx, calendarHasTags).Scan(&ok)
		return ok, err
	}, s.now())
}

func scanCalendarTag(row pgx.Row, extra ...any) (CalendarTag, error) {
	var t CalendarTag
	err := row.Scan(append([]any{&t.ID, &t.Name, &t.Color, &t.Position, &t.CreatedBy, &t.CreatedAt, &t.UpdatedAt}, extra...)...)
	t.CreatedAt, t.UpdatedAt = t.CreatedAt.UTC(), t.UpdatedAt.UTC()
	return t, err
}

// calendarTagsSQL counts each tag's live events (single events and series
// rows) in one pass over the workspace's events.
const calendarTagsSQL = `WITH used AS (
		SELECT u.tag_id, count(*) AS n FROM calendar_events e, unnest(e.tag_ids) AS u(tag_id)
		WHERE e.tenant_id = $1 AND e.deleted_at IS NULL AND e.recurring_event_id IS NULL GROUP BY u.tag_id)
	SELECT t.tag_id, t.name, t.color, t.position, t.created_by, t.created_at, t.updated_at, COALESCE(used.n, 0)
	FROM calendar_tags t LEFT JOIN used USING (tag_id)
	WHERE t.tenant_id = $1 ORDER BY t.position, lower(t.name) COLLATE "C", t.tag_id`

// ListCalendarTags answers the catalogue in position, then name order, with
// each tag's live event count.
func (s *Postgres) ListCalendarTags(ctx context.Context, tenant string) ([]CalendarTag, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	out := []CalendarTag{}
	if !s.hasCalendarTags(ctx) {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, calendarTagsSQL, []any{tenant}, func(rows pgx.Rows) error {
		var n int
		t, err := scanCalendarTag(rows, &n)
		t.Events = n
		out = append(out, t)
		return err
	})
	return out, err
}

// lockCalendarTags takes the workspace's catalogue lock and reads it in
// catalogue order.
func lockCalendarTags(ctx context.Context, tx pgx.Tx, tenant string) ([]CalendarTag, error) {
	if _, err := tx.Exec(ctx, `SELECT pg_advisory_xact_lock(hashtextextended($1, 296))`, "calendar_tags:"+tenant); err != nil {
		return nil, err
	}
	rows, err := tx.Query(ctx, `SELECT `+calendarTagCols+` FROM calendar_tags WHERE tenant_id = $1`+calendarTagsOrderSQL, tenant)
	if err != nil {
		return nil, err
	}
	tags := []CalendarTag{}
	return tags, scanRows(rows, func(rows pgx.Rows) error {
		t, err := scanCalendarTag(rows)
		tags = append(tags, t)
		return err
	})
}

// calendarTagsWritable checks a write's tenant and that rdb 0296 is there.
func (s *Postgres) calendarTagsWritable(ctx context.Context, tenant string) error {
	if err := checkTenant(tenant); err != nil {
		return err
	}
	if !s.hasCalendarTags(ctx) {
		return ErrCalendarUnavailable
	}
	return nil
}

// calendarTagErr maps the unique name index to ErrCalendarTagExists.
func calendarTagErr(err error) error {
	if isUniqueViolation(err) {
		return ErrCalendarTagExists
	}
	return err
}

// CreateCalendarTag stores t as a new tag, last in the catalogue.
func (s *Postgres) CreateCalendarTag(ctx context.Context, tenant string, t CalendarTag, now time.Time) (CalendarTag, error) {
	if err := validateCalendarTag(&t); err != nil {
		return CalendarTag{}, err
	}
	if err := s.calendarTagsWritable(ctx, tenant); err != nil {
		return CalendarTag{}, err
	}
	var out CalendarTag
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		tags, err := lockCalendarTags(ctx, tx, tenant)
		if err != nil {
			return err
		}
		if len(tags) >= calendarTagsMax {
			return ErrTooManyCalendarTags
		}
		// a clash of the minted id inserts nothing: mint again
		for range 8 {
			out, err = scanCalendarTag(tx.QueryRow(ctx, `INSERT INTO calendar_tags (tenant_id, tag_id, name, color, position,
					created_by, created_at, updated_at)
				VALUES ($1, $2, $3, $4, $5, $6, $7, $7) ON CONFLICT (tenant_id, tag_id) DO NOTHING
				RETURNING `+calendarTagCols,
				tenant, uuid.Hex(4), t.Name, t.Color, calendarTagsNextPosition(tags), t.CreatedBy, calendarNow(now)))
			if !errors.Is(err, pgx.ErrNoRows) {
				return err
			}
		}
		return err
	})
	return out, calendarTagErr(err)
}

// UpdateCalendarTag applies p: a rename, recolour or move.
func (s *Postgres) UpdateCalendarTag(ctx context.Context, tenant, id string, p CalendarTagPatch, now time.Time) (CalendarTag, error) {
	if err := s.calendarTagsWritable(ctx, tenant); err != nil {
		return CalendarTag{}, err
	}
	var out CalendarTag
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		was, err := lockCalendarTags(ctx, tx, tenant)
		if err != nil {
			return err
		}
		tags, err := planCalendarTagPatch(was, id, p, now)
		if err != nil {
			return err
		}
		b := &pgx.Batch{}
		for i, t := range tags {
			if t.ID == id {
				out = t
			}
			if j := indexCalendarTag(was, t.ID); t != was[j] || i != j {
				b.Queue(`UPDATE calendar_tags SET name = $3, color = $4, position = $5, updated_at = $6
					WHERE tenant_id = $1 AND tag_id = $2`, tenant, t.ID, t.Name, t.Color, t.Position, t.UpdatedAt)
			}
		}
		if b.Len() == 0 {
			return nil
		}
		return tx.SendBatch(ctx, b).Close()
	})
	return out, calendarTagErr(err)
}

// indexCalendarTag is id's index in tags (it is there: tags is the locked
// catalogue a plan was made from).
func indexCalendarTag(tags []CalendarTag, id string) int {
	for i, t := range tags {
		if t.ID == id {
			return i
		}
	}
	return -1
}

// DeleteCalendarTag removes the row and strips the id from every event row
// of the workspace in the same transaction: live, trashed and exception rows
// alike (rdb 0296 has no foreign key to do it).
func (s *Postgres) DeleteCalendarTag(ctx context.Context, tenant, id string) (CalendarTag, int, error) {
	if err := s.calendarTagsWritable(ctx, tenant); err != nil {
		return CalendarTag{}, 0, err
	}
	if !calendarTagIDRe.MatchString(id) {
		return CalendarTag{}, 0, ErrNotFound
	}
	var out CalendarTag
	var n int64
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		if _, err := lockCalendarTags(ctx, tx, tenant); err != nil {
			return err
		}
		var err error
		out, err = scanCalendarTag(tx.QueryRow(ctx, `DELETE FROM calendar_tags WHERE tenant_id = $1 AND tag_id = $2
			RETURNING `+calendarTagCols, tenant, id))
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound
		} else if err != nil {
			return err
		}
		tag, err := tx.Exec(ctx, `UPDATE calendar_events SET tag_ids = array_remove(tag_ids, $2)
			WHERE tenant_id = $1 AND $2 = ANY (tag_ids)`, tenant, id)
		n = tag.RowsAffected()
		return err
	})
	if err != nil {
		return CalendarTag{}, 0, err
	}
	return out, int(n), nil
}
