// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// Postgres side of object_tags.go (rdb 0383, spec 196 section 9). A write is
// AddTopicTag's, on a document: one transaction in the workspace's scope
// with the reader's human (humanScope: a document locked to another person
// reads as no row, rdb 0256), the document's topic_tag_stamps row first,
// then the tag row (spec 196 2.3).

// objectTagDocLock checks the document is there for the caller, then takes
// its lock row.
func objectTagDocLock(ctx context.Context, tx pgx.Tx, w ObjectTagWrite) error {
	var ok bool
	err := tx.QueryRow(ctx, `SELECT true FROM workspace_doc WHERE tenant_id = $1 AND id = $2::uuid`,
		w.Tenant, w.ID).Scan(&ok)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, topicTagLock, w.Tenant, w.ID, w.At.UTC())
	return err
}

// AddObjectTag implements ObjectTagStore.
func (s *Postgres) AddObjectTag(ctx context.Context, w ObjectTagWrite) (TopicTagChange, error) {
	w, slug, err := checkObjectTag(w)
	if err != nil {
		return TopicTagChange{}, err
	}
	ch := TopicTagChange{TaskID: w.ID, Slug: slug}
	err = s.inTenantRetry(ctx, w.Tenant, func(tx pgx.Tx) error {
		if err := objectTagDocLock(ctx, tx, w); err != nil {
			return err
		}
		tagID, err := topicTagHoldTx(ctx, tx, w.Tenant, slug, w.By, w.At)
		if err != nil {
			return err
		}
		if ch.Changed, err = objectTagLinkTx(ctx, tx, w, tagID); err != nil {
			return err
		}
		ch.Tags, err = topicTagSlugsTx(ctx, tx, w.Tenant, w.Kind, w.ID)
		return err
	})
	if err != nil {
		return TopicTagChange{}, mapFK(err)
	}
	return ch, nil
}

// objectTagLinkTx links the held tag to the object under the cap, as kind;
// false: it was linked already.
func objectTagLinkTx(ctx context.Context, tx pgx.Tx, w ObjectTagWrite, tagID string) (bool, error) {
	var linked bool
	var n int
	err := tx.QueryRow(ctx, `SELECT coalesce(bool_or(tag_id = $3::uuid), false), count(*) FROM topic_tag_links
		WHERE tenant_id = $1 AND task_id = $2::uuid AND kind = $4`, w.Tenant, w.ID, tagID, w.Kind).Scan(&linked, &n)
	switch {
	case err != nil:
		return false, err
	case linked:
		return false, nil
	case n >= TopicTagsMax:
		return false, ErrTooManyTopicTags
	}
	_, err = tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind)
		VALUES ($1, $2::uuid, $3::uuid, $4, $5, $6)`, w.Tenant, w.ID, tagID, w.By, w.At.UTC(), w.Kind)
	return err == nil, err
}

// RemoveObjectTag implements ObjectTagStore.
func (s *Postgres) RemoveObjectTag(ctx context.Context, w ObjectTagWrite) (TopicTagChange, error) {
	w, slug, err := checkObjectTag(w)
	if err != nil {
		return TopicTagChange{}, err
	}
	ch := TopicTagChange{TaskID: w.ID, Slug: slug}
	err = s.inTenantRetry(ctx, w.Tenant, func(tx pgx.Tx) error {
		if err := objectTagDocLock(ctx, tx, w); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `DELETE FROM topic_tag_links l USING topic_tags t
			WHERE l.tenant_id = $1 AND l.task_id = $2::uuid AND l.kind = $4
				AND t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id AND t.slug = $3
			RETURNING l.tag_id::text`, w.Tenant, w.ID, slug, w.Kind)
		if err != nil {
			return err
		}
		gone, err := pgx.CollectRows(rows, pgx.RowTo[string])
		if err != nil {
			return err
		}
		if ch.Changed = len(gone) > 0; ch.Changed {
			if err = pruneTopicTagsTx(ctx, tx, w.Tenant, gone); err != nil {
				return err
			}
		}
		ch.Tags, err = topicTagSlugsTx(ctx, tx, w.Tenant, w.Kind, w.ID)
		return err
	})
	if err != nil {
		return TopicTagChange{}, mapFK(err)
	}
	return ch, nil
}

// ObjectTagLinks implements ObjectTagStore: one read of the kind's links.
func (s *Postgres) ObjectTagLinks(ctx context.Context, tenant, kind string, ids []string) (map[string][]TopicTagLink, error) {
	if err := checkObjectTagRead(tenant, kind); err != nil {
		return nil, err
	}
	out := map[string][]TopicTagLink{}
	keys := topicTagKeys(ids)
	if len(keys) == 0 {
		return out, nil
	}
	err := s.queryTenant(ctx, tenant, `SELECT l.task_id::text, t.slug, l.added_by, l.added_at FROM topic_tag_links l
		JOIN topic_tags t ON t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id
		WHERE l.tenant_id = $1 AND l.task_id = ANY($2::uuid[]) AND l.kind = $3 ORDER BY l.task_id, t.slug COLLATE "C"`,
		[]any{tenant, keys, kind}, func(r pgx.Rows) error {
			var id string
			var l TopicTagLink
			err := r.Scan(&id, &l.Slug, &l.AddedBy, &l.AddedAt)
			l.AddedAt = l.AddedAt.UTC()
			out[id] = append(out[id], l)
			return err
		})
	if err != nil {
		return nil, err
	}
	return out, nil
}
