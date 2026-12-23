package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
)

// The Postgres drive uploads (spec 194 row B3; rdb 0416). Every statement
// runs in inTenant: rdb 0416's tenant_scope keeps another workspace's rows
// out of every read and write, a query that forgot WHERE tenant_id included.

const driveUploadCols = `upload_id::text, file_id, sha256, name, bytes, trigger, requested_by,
	COALESCE(channel_id, ''), COALESCE(task_id::text, ''), COALESCE(msg_id::text, ''),
	COALESCE(folder_id, ''), COALESCE(drive_file_id, ''), COALESCE(drive_name, ''), COALESCE(revision, 0),
	state, COALESCE(error, ''), COALESCE(claimed_by, ''), claimed_at, created_at, updated_at`

// driveFileFolderKey is rdb 0416's idempotence key, UNIQUE NULLS NOT
// DISTINCT (tenant_id, file_id, folder_id).
const driveFileFolderKey = "drive_uploads_file_folder_key"

func scanDriveUpload(row pgx.Row) (DriveUpload, error) {
	var u DriveUpload
	var claimed *time.Time
	err := row.Scan(&u.UploadID, &u.FileID, &u.SHA256, &u.Name, &u.Bytes, &u.Trigger, &u.RequestedBy,
		&u.ChannelID, &u.TaskID, &u.MsgID, &u.FolderID, &u.DriveFileID, &u.DriveName, &u.Revision,
		&u.State, &u.Error, &u.ClaimedBy, &claimed, &u.CreatedAt, &u.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return u, ErrNotFound
	}
	if claimed != nil {
		u.ClaimedAt = *claimed
	}
	return u, err
}

// driveNullInt is 0 -> SQL NULL; driveNullTime is the zero time -> NULL.
func driveNullInt(n int) any {
	if n == 0 {
		return nil
	}
	return n
}

func driveNullTime(t time.Time) any {
	if t.IsZero() {
		return nil
	}
	return t
}

// driveKeyErr maps the idempotence key's unique violation to
// ErrDriveUploadExists.
func driveKeyErr(err error) error {
	var pe *pgconn.PgError
	if errors.As(err, &pe) && pe.Code == "23505" && pe.ConstraintName == driveFileFolderKey {
		return ErrDriveUploadExists
	}
	return err
}

// insertDriveEventTx appends u's change by actor to drive_upload_events.
func insertDriveEventTx(ctx context.Context, tx pgx.Tx, tenant string, e DriveUploadEvent, id string) error {
	_, err := tx.Exec(ctx, `INSERT INTO drive_upload_events
		(tenant_id, upload_id, action, state, actor, at, folder_id, drive_file_id, revision, error)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
		tenant, id, e.Action, e.State, e.Actor, e.At, nullText(e.FolderID), nullText(e.DriveFileID),
		driveNullInt(e.Revision), nullText(e.Error))
	return err
}

// QueueDriveUpload is DriveUploadStore.QueueDriveUpload.
func (s *Postgres) QueueDriveUpload(ctx context.Context, tenant string, u DriveUpload, now time.Time) (DriveUpload, bool, error) {
	u, err := newDriveUpload(tenant, u, now)
	if err != nil {
		return DriveUpload{}, false, err
	}
	var out DriveUpload
	created := true
	err = s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		out, err = scanDriveUpload(tx.QueryRow(ctx, `INSERT INTO drive_uploads
			(tenant_id, upload_id, file_id, sha256, name, bytes, trigger, requested_by, channel_id, task_id, msg_id,
			 folder_id, state, created_at, updated_at)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, 'queued', $13, $13)
			ON CONFLICT ON CONSTRAINT `+driveFileFolderKey+` DO NOTHING RETURNING `+driveUploadCols,
			tenant, u.UploadID, u.FileID, u.SHA256, u.Name, u.Bytes, u.Trigger, u.RequestedBy, nullText(u.ChannelID),
			nullText(u.TaskID), nullText(u.MsgID), nullText(u.FolderID), now))
		if errors.Is(err, ErrNotFound) { // the key is held: answer that row
			created = false
			out, err = scanDriveUpload(tx.QueryRow(ctx, `SELECT `+driveUploadCols+` FROM drive_uploads
				WHERE tenant_id = $1 AND file_id = $2 AND folder_id IS NOT DISTINCT FROM $3`,
				tenant, u.FileID, nullText(u.FolderID)))
			return err
		}
		if pe := (*pgconn.PgError)(nil); errors.As(err, &pe) && pe.Code == "23505" {
			return ErrConflict // the key is free, so the primary key: an UploadID in use
		}
		if err != nil {
			return err
		}
		return insertDriveEventTx(ctx, tx, tenant, driveEvent(out, "queue", u.RequestedBy, now), out.UploadID)
	})
	if err != nil {
		return DriveUpload{}, false, err
	}
	return out, created, nil
}

// GetDriveUpload is DriveUploadStore.GetDriveUpload.
func (s *Postgres) GetDriveUpload(ctx context.Context, tenant, id string) (DriveUpload, error) {
	var out DriveUpload
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) (err error) {
		out, err = scanDriveUpload(tx.QueryRow(ctx, `SELECT `+driveUploadCols+` FROM drive_uploads
			WHERE tenant_id = $1 AND upload_id::text = lower($2)`, tenant, id))
		return err
	})
	return out, err
}

// ListDriveUploads is DriveUploadStore.ListDriveUploads.
func (s *Postgres) ListDriveUploads(ctx context.Context, tenant, state string, limit int) ([]DriveUpload, error) {
	if state != "" && !driveStatesRx.MatchString(state) {
		return nil, ErrDriveUploadBad
	}
	out := []DriveUpload{}
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `SELECT `+driveUploadCols+` FROM drive_uploads
			WHERE tenant_id = $1 AND ($2 = '' OR state = $2)
			ORDER BY created_at, upload_id LIMIT NULLIF($3, 0)`, tenant, state, max(limit, 0))
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			u, err := scanDriveUpload(rows)
			if err != nil {
				return err
			}
			out = append(out, u)
		}
		return rows.Err()
	})
	return out, err
}

// ClaimDriveUpload is DriveUploadStore.ClaimDriveUpload. SKIP LOCKED: two
// workers claiming at once take two rows, never the same one.
func (s *Postgres) ClaimDriveUpload(ctx context.Context, tenant, worker string, now time.Time) (DriveUpload, error) {
	if err := checkDriveActor(tenant, worker); err != nil {
		return DriveUpload{}, err
	}
	var out DriveUpload
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		out, err = scanDriveUpload(tx.QueryRow(ctx, `UPDATE drive_uploads SET claimed_by = $2, claimed_at = $3, updated_at = $3
			WHERE tenant_id = $1 AND upload_id = (SELECT upload_id FROM drive_uploads
				WHERE tenant_id = $1 AND state = 'queued' AND (claimed_at IS NULL OR claimed_at <= $4)
				ORDER BY created_at, upload_id LIMIT 1 FOR UPDATE SKIP LOCKED)
			RETURNING `+driveUploadCols, tenant, worker, now, now.Add(-DriveClaimLease)))
		if err != nil {
			return err
		}
		return insertDriveEventTx(ctx, tx, tenant, driveEvent(out, "claim", worker, now), out.UploadID)
	})
	return out, err
}

// pgDriveChange locks row id, applies change and writes it back with its
// event; a (file, folder) another row holds is ErrDriveUploadExists.
func (s *Postgres) pgDriveChange(ctx context.Context, tenant, id, action, actor string, now time.Time, change func(*DriveUpload) error) (DriveUpload, error) {
	if err := checkDriveActor(tenant, actor); err != nil {
		return DriveUpload{}, err
	}
	var out DriveUpload
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		u, err := scanDriveUpload(tx.QueryRow(ctx, `SELECT `+driveUploadCols+` FROM drive_uploads
			WHERE tenant_id = $1 AND upload_id::text = lower($2) FOR UPDATE`, tenant, id))
		if err != nil {
			return err
		}
		if err := change(&u); err != nil {
			return err
		}
		out, err = scanDriveUpload(tx.QueryRow(ctx, `UPDATE drive_uploads SET folder_id = $3, drive_file_id = $4,
			drive_name = $5, revision = $6, state = $7, error = $8, claimed_by = $9, claimed_at = $10, updated_at = $11
			WHERE tenant_id = $1 AND upload_id::text = $2 RETURNING `+driveUploadCols,
			tenant, u.UploadID, nullText(u.FolderID), nullText(u.DriveFileID), nullText(u.DriveName),
			driveNullInt(u.Revision), u.State, nullText(u.Error), nullText(u.ClaimedBy), driveNullTime(u.ClaimedAt), now))
		if err != nil {
			return driveKeyErr(err)
		}
		return insertDriveEventTx(ctx, tx, tenant, driveEvent(out, action, actor, now), out.UploadID)
	})
	return out, err
}

// ReportDriveUpload is DriveUploadStore.ReportDriveUpload.
func (s *Postgres) ReportDriveUpload(ctx context.Context, tenant, id, worker string, r DriveReport, now time.Time) (DriveUpload, error) {
	return s.pgDriveChange(ctx, tenant, id, "report", worker, now, func(u *DriveUpload) error {
		return applyDriveReport(u, worker, r, now)
	})
}

// RequeueDriveUpload is DriveUploadStore.RequeueDriveUpload.
func (s *Postgres) RequeueDriveUpload(ctx context.Context, tenant, id, actor, folderID string, now time.Time) (DriveUpload, error) {
	return s.pgDriveChange(ctx, tenant, id, "requeue", actor, now, func(u *DriveUpload) error {
		return applyDriveRequeue(u, folderID, now)
	})
}

// DriveUploadEvents is DriveUploadStore.DriveUploadEvents.
func (s *Postgres) DriveUploadEvents(ctx context.Context, tenant, id string) ([]DriveUploadEvent, error) {
	out := []DriveUploadEvent{}
	err := s.queryTenant(ctx, tenant, `SELECT action, state, actor, at, COALESCE(folder_id, ''),
		COALESCE(drive_file_id, ''), COALESCE(revision, 0), COALESCE(error, '')
		FROM drive_upload_events WHERE tenant_id = $1 AND upload_id::text = lower($2) ORDER BY id`,
		[]any{tenant, id}, func(rows pgx.Rows) error {
			var e DriveUploadEvent
			if err := rows.Scan(&e.Action, &e.State, &e.Actor, &e.At, &e.FolderID, &e.DriveFileID, &e.Revision, &e.Error); err != nil {
				return err
			}
			out = append(out, e)
			return nil
		})
	return out, err
}
