package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of specs/032: the edit path and the append-only register
// (rdb 0026_message_revisions.sql). Every statement runs in the tenant scope,
// so a forgotten WHERE tenant_id still cannot reach another tenant's message.

func (s *Postgres) GetEditable(ctx context.Context, tenant, msgID string, now time.Time) (EditableMessage, error) {
	var m EditableMessage
	// A non-UUID id can only be a 404; asking Postgres would be an error, not
	// an answer (ViewTopic takes the same guard).
	if !canonUUIDRe.MatchString(msgID) {
		return m, ErrNotFound
	}
	// One batch, not BEGIN / scope / row / deliveries / COMMIT: both reads
	// run in the tenant scope, and the deliveries read of a missing row
	// simply finds none.
	var channel, parent, editedBy, kindSetBy, typedBy, mvBy, mvCh, mvTask, mCh, mTask, mParent *string
	var editedAt, kindSetAt, mvAt *time.Time
	found := false
	m.Deliveries = []ViewDelivery{}
	err := s.queryTenantBatch(ctx, tenant,
		tenantRead{sql: `SELECT msg_id::text, task_id::text, channel, parent_task_id::text,
				from_box, from_id, to_box, to_id, kind, body, msg, env_sig, env, ts, received_at,
				edited_at, edited_by, kind_set_at, kind_set_by,
				COALESCE((SELECT MAX(revision) FROM message_revisions r
					WHERE r.tenant_id = m.tenant_id AND r.msg_id = m.msg_id), 0), ` + moveCols("m") + `, COALESCE(m.copied_from::text, ''),
				m.typed_by, COALESCE(m.fwd_of::text, '')
			FROM messages m
			WHERE m.tenant_id = $1 AND m.msg_id = $2 AND m.expires_at > $3`,
			args: []any{tenant, msgID, now},
			each: func(rows pgx.Rows) error {
				found = true
				return rows.Scan(&m.MsgID, &m.TaskID, &channel, &parent,
					&m.FromBox, &m.FromID, &m.ToBox, &m.ToID, &m.Kind, &m.Body, &m.Msg, &m.EnvSig, &m.Env,
					&m.TS, &m.ReceivedAt, &editedAt, &editedBy, &kindSetAt, &kindSetBy, &m.Revision,
					&mvAt, &mvBy, &mvCh, &mvTask, &mCh, &mTask, &mParent, &m.CopiedFrom, &typedBy, &m.FwdOf)
			}},
		tenantRead{sql: `SELECT to_box, state FROM deliveries
			WHERE tenant_id = $1 AND msg_id = $2 ORDER BY to_box`,
			args: []any{tenant, msgID},
			each: func(rows pgx.Rows) error {
				var d ViewDelivery
				if err := rows.Scan(&d.ToBox, &d.State); err != nil {
					return err
				}
				m.Deliveries = append(m.Deliveries, d)
				return nil
			}})
	if err == nil && !found {
		err = ErrNotFound
	}
	if err != nil {
		return EditableMessage{}, err
	}
	m.Channel, m.ParentTaskID = deref(channel), deref(parent)
	scanMove(&m.Move, moveScan{At: mvAt, By: mvBy, FromChannel: mvCh, FromTask: mvTask, Channel: mCh, Task: mTask, Parent: mParent})
	m.EditedBy, m.KindSetBy, m.TypedBy = deref(editedBy), deref(kindSetBy), deref(typedBy)
	if kindSetAt != nil {
		m.KindSetAt = *kindSetAt
	}
	if editedAt != nil {
		m.EditedAt = *editedAt
	}
	return m, nil
}

func (s *Postgres) ApplyEdit(ctx context.Context, tenant, msgID string, e Edit) (int, error) {
	if !canonUUIDRe.MatchString(msgID) {
		return 0, ErrNotFound
	}
	rev := 0
	// spec 107 T005. The probe runs before the transaction: it may take a pool
	// connection of its own, and taking one while this one is held hangs a
	// small pool (pgx's default is max(4, NumCPU)).
	hours := hoursPostMember(e.EditedBy) && s.hasHoursMinutes(ctx)
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		var err error
		rev, err = applyEditTx(ctx, tx, tenant, msgID, e)
		if err != nil || !hours {
			return err
		}
		_, err = tx.Exec(ctx, hoursEditUpsert, tenant, e.EditedBy, e.EditedAt, msgID) // spec 107 T005
		return err
	})
	if err != nil {
		return 0, err
	}
	return rev, nil
}

// applyEditTx is ApplyEdit inside tx (MergeMessages shares it).
func applyEditTx(ctx context.Context, tx pgx.Tx, tenant, msgID string, e Edit) (int, error) {
	rev := 0
	// FOR UPDATE serialises two concurrent edits of one message: without
	// it both would read the same MAX(revision) and one INSERT would lose
	// the primary key race instead of queueing behind the other.
	var body, fromID string
	var receivedAt time.Time
	err := tx.QueryRow(ctx, `SELECT body, from_id, received_at FROM messages
		WHERE tenant_id = $1 AND msg_id = $2 FOR UPDATE`, tenant, msgID).Scan(&body, &fromID, &receivedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return 0, ErrNotFound
	}
	if err != nil {
		return 0, err
	}
	// Revision 1 is the body as first sent. Captured here, in the same
	// transaction that replaces it, so no edit can ever lose it — not on a
	// crash between the two writes, because there is no between.
	if _, err := tx.Exec(ctx, `INSERT INTO message_revisions (tenant_id, msg_id, revision, body, edited_by, edited_at)
		SELECT $1, $2, 1, $3, $4, $5
		WHERE NOT EXISTS (SELECT 1 FROM message_revisions WHERE tenant_id = $1 AND msg_id = $2)`,
		tenant, msgID, body, fromID, receivedAt); err != nil {
		return 0, err
	}
	if err := tx.QueryRow(ctx, `INSERT INTO message_revisions (tenant_id, msg_id, revision, body, edited_by, edited_at)
		SELECT $1, $2, COALESCE(MAX(revision), 0) + 1, $3, $4, $5
		FROM message_revisions WHERE tenant_id = $1 AND msg_id = $2
		RETURNING revision`, tenant, msgID, e.Body, e.EditedBy, e.EditedAt).Scan(&rev); err != nil {
		return 0, err
	}
	// Two existing mechanisms ride on this UPDATE, and both do the right
	// thing without being asked: messages.search_tsv is a STORED GENERATED
	// column over body (rdb 0020), so search follows the edit; and the
	// period counters trigger on UPDATE OF tenant_id, received_at only
	// (rdb 0023), neither of which an edit touches, so an edit does not
	// spend quota — it is not a new message.
	// env_sig follows a re-signed envelope, so the column never names a
	// sig the stored env no longer carries; "" leaves it as it was.
	_, err = tx.Exec(ctx, `UPDATE messages SET body = $3, msg = $4, env = $5, edited_at = $6, edited_by = $7,
		env_sig = COALESCE(NULLIF($8, ''), env_sig)
		WHERE tenant_id = $1 AND msg_id = $2`,
		tenant, msgID, e.Body, string(e.Msg), e.Env, e.EditedAt, e.EditedBy, e.EnvSig)
	if err != nil {
		return 0, err
	}
	if err := editMirrorsTx(ctx, tx, tenant, msgID, e); err != nil { // spec 067 edge 3: the channel copy follows
		return 0, err
	}
	// spec 212 M2; last: the messages are locked before the issues
	return rev, syncIssueTagsTx(ctx, tx, tenant, msgID, e.Body, e.EditedBy, e.EditedAt)
}

func (s *Postgres) MessageRevisions(ctx context.Context, tenant, msgID string) ([]MessageRevision, error) {
	if !canonUUIDRe.MatchString(msgID) {
		return nil, nil
	}
	out := []MessageRevision{}
	err := s.queryTenant(ctx, tenant, `SELECT revision, body, edited_by, edited_at FROM message_revisions
		WHERE tenant_id = $1 AND msg_id = $2 ORDER BY revision`, []any{tenant, msgID},
		func(rows pgx.Rows) error {
			var r MessageRevision
			if err := rows.Scan(&r.Revision, &r.Body, &r.EditedBy, &r.EditedAt); err != nil {
				return err
			}
			out = append(out, r)
			return nil
		})
	return out, err
}

// DeleteMessage removes the row. message_revisions, message_reactions and
// deliveries reference it ON DELETE CASCADE, so the register, the emoji and
// the queue go with it.
func (s *Postgres) DeleteMessage(ctx context.Context, tenant, msgID string) error {
	if !canonUUIDRe.MatchString(msgID) {
		return ErrNotFound
	}
	n := int64(0)
	err := s.inTenant(ctx, tenant, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `DELETE FROM messages WHERE tenant_id = $1 AND msg_id = $2`, tenant, msgID)
		if err != nil {
			return err
		}
		n = tag.RowsAffected()
		return nil
	})
	if err != nil {
		return err
	}
	if n == 0 {
		return ErrNotFound
	}
	return nil
}

// deref is "" for a NULL text column.
func deref(p *string) string {
	if p == nil {
		return ""
	}
	return *p
}
