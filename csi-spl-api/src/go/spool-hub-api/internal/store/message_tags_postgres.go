// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of message_tags.go (rdb 0423, spec 212 3.2). A write is one
// transaction in the workspace's scope, in spec 196 2.3's order: the
// message's message_tag_stamps row first (the upsert holds it until the
// commit, so two writes on one message queue and the cap of 10 holds; a
// missing message is ErrNotFound), then the tag row
// (topicTagHoldTx, FOR KEY SHARE), then the link. A remove prunes the tag
// FOR UPDATE (pruneTopicTagsTx). The lock row is never a topic's
// (topic_tag_stamps), so a card whose msg_id is its task_id locks the two
// sets apart.

// messageTagLock upserts the message's stamp row: the per-message lock. It
// takes the message FOR KEY SHARE first. The foreign key takes that lock too,
// but after the insert of a first stamp: an edit, which holds its message and
// then asks for the stamp, closed a circle with it every time they met.
const messageTagLock = `INSERT INTO message_tag_stamps (tenant_id, msg_id, updated_at)
	SELECT tenant_id, msg_id, $3 FROM messages WHERE tenant_id = $1 AND msg_id = $2::uuid FOR KEY SHARE
	ON CONFLICT (tenant_id, msg_id) DO UPDATE SET updated_at = EXCLUDED.updated_at`

// messageTagLockTx takes the message's lock; ErrNotFound when it is gone.
func messageTagLockTx(ctx context.Context, tx pgx.Tx, tenant, msgID string, at time.Time) error {
	tag, err := tx.Exec(ctx, messageTagLock, tenant, msgID, at.UTC())
	if err == nil && tag.RowsAffected() == 0 {
		return ErrNotFound
	}
	return err
}

// messageTagsSQL reads the messages' tags ($2), kind message, by msg_id
// then slug ("C" order, Go's byte order, so both drivers list them alike).
const messageTagsSQL = `SELECT l.task_id::text, t.slug, l.source FROM topic_tag_links l
	JOIN topic_tags t ON t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id
	WHERE l.tenant_id = $1 AND l.task_id = ANY($2::uuid[]) AND l.kind = 'message'
	ORDER BY l.task_id, t.slug COLLATE "C"`

// AddMessageTag implements MessageTagStore.
func (s *Postgres) AddMessageTag(ctx context.Context, w MessageTagWrite) (MessageTagChange, error) {
	w, slug, err := checkMessageTag(w)
	if err != nil {
		return MessageTagChange{}, err
	}
	ch := MessageTagChange{MsgID: w.MsgID, Slug: slug}
	err = s.inTenantRetry(ctx, w.Tenant, func(tx pgx.Tx) error {
		if err := messageTagLockTx(ctx, tx, w.Tenant, w.MsgID, w.At); err != nil {
			return err
		}
		tagID, err := topicTagHoldTx(ctx, tx, w.Tenant, slug, w.By, w.At)
		if err != nil {
			return err
		}
		if ch.Changed, err = messageTagLinkTx(ctx, tx, w, tagID); err != nil {
			return err
		}
		ch.Tags, err = messageTagsTx(ctx, tx, w.Tenant, w.MsgID)
		return err
	})
	if err != nil {
		return MessageTagChange{}, mapFK(err)
	}
	return ch, nil
}

// messageTagLinkTx links the held tag to the message under the cap; false:
// it was linked already.
func messageTagLinkTx(ctx context.Context, tx pgx.Tx, w MessageTagWrite, tagID string) (bool, error) {
	var linked bool
	var n int
	err := tx.QueryRow(ctx, `SELECT coalesce(bool_or(tag_id = $3::uuid), false), count(*) FROM topic_tag_links
		WHERE tenant_id = $1 AND task_id = $2::uuid AND kind = 'message'`, w.Tenant, w.MsgID, tagID).Scan(&linked, &n)
	switch {
	case err != nil:
		return false, err
	case linked:
		return false, nil
	case n >= TopicTagsMax:
		return false, ErrTooManyTopicTags
	}
	_, err = tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind, source)
		VALUES ($1, $2::uuid, $3::uuid, $4, $5, 'message', $6)`, w.Tenant, w.MsgID, tagID, w.By, w.At.UTC(), w.Source)
	return err == nil, err
}

// RemoveMessageTag implements MessageTagStore.
func (s *Postgres) RemoveMessageTag(ctx context.Context, w MessageTagWrite) (MessageTagChange, error) {
	w, slug, err := checkMessageTag(w)
	if err != nil {
		return MessageTagChange{}, err
	}
	ch := MessageTagChange{MsgID: w.MsgID, Slug: slug}
	err = s.inTenantRetry(ctx, w.Tenant, func(tx pgx.Tx) error {
		if err := messageTagLockTx(ctx, tx, w.Tenant, w.MsgID, w.At); err != nil {
			return err
		}
		if ch.Changed, err = messageTagUnlinkTx(ctx, tx, w, slug); err != nil {
			return err
		}
		ch.Tags, err = messageTagsTx(ctx, tx, w.Tenant, w.MsgID)
		return err
	})
	if err != nil {
		return MessageTagChange{}, mapFK(err)
	}
	return ch, nil
}

// messageTagUnlinkTx deletes the manual link of slug and prunes its tag;
// ErrAutoMessageTag when the link is an automatic one, false when there is
// none.
func messageTagUnlinkTx(ctx context.Context, tx pgx.Tx, w MessageTagWrite, slug string) (bool, error) {
	var src string
	err := tx.QueryRow(ctx, `SELECT l.source FROM topic_tag_links l JOIN topic_tags t ON t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id
		WHERE l.tenant_id = $1 AND l.task_id = $2::uuid AND l.kind = 'message' AND t.slug = $3`, w.Tenant, w.MsgID, slug).Scan(&src)
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return false, nil
	case err != nil:
		return false, err
	case src != TagSourceManual:
		return false, ErrAutoMessageTag
	}
	rows, err := tx.Query(ctx, `DELETE FROM topic_tag_links l USING topic_tags t
		WHERE l.tenant_id = $1 AND l.task_id = $2::uuid AND l.kind = 'message' AND l.source = 'manual'
			AND t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id AND t.slug = $3
		RETURNING l.tag_id::text`, w.Tenant, w.MsgID, slug)
	if err != nil {
		return false, err
	}
	gone, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil || len(gone) == 0 {
		return false, err
	}
	return true, pruneTopicTagsTx(ctx, tx, w.Tenant, gone)
}

// messageTagsTx is one message's tags, by slug.
func messageTagsTx(ctx context.Context, tx pgx.Tx, tenant, msgID string) ([]MessageTag, error) {
	rows, err := tx.Query(ctx, messageTagsSQL, tenant, []string{msgID})
	if err != nil {
		return nil, err
	}
	out := []MessageTag{}
	var id string
	var t MessageTag
	_, err = pgx.ForEachRow(rows, []any{&id, &t.Slug, &t.Source}, func() error {
		out = append(out, t)
		return nil
	})
	return out, err
}

// MessageTags implements MessageTagStore: one read, none with no uuid.
func (s *Postgres) MessageTags(ctx context.Context, tenant string, msgIDs []string) (map[string][]MessageTag, error) {
	if err := checkTenant(tenant); err != nil {
		return nil, err
	}
	out := map[string][]MessageTag{}
	keys := topicTagKeys(msgIDs)
	if len(keys) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, messageTagsSQL, []any{tenant, keys}, func(r pgx.Rows) error {
		var id string
		var t MessageTag
		err := r.Scan(&id, &t.Slug, &t.Source)
		out[id] = append(out[id], t)
		return err
	})
	if err != nil {
		return nil, err
	}
	return out, nil
}
