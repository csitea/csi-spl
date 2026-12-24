// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// The undo of BackfillIssueTags (spec 212 row M2b, SPL-9439): it deletes the
// links whose source is auto_issue_backfill, no other, and what they leave
// alone: the tags nothing links and the lock rows of messages with no tag.

// IssueTagUndoResult is what an undo deleted, or would delete.
type IssueTagUndoResult struct {
	Batches int `json:"batches"`
	Links   int `json:"links"`
}

// issueTagUndoPick is the messages of the next $2 back-filled links, one row
// per link, after the message $3.
const issueTagUndoPick = `SELECT task_id::text FROM topic_tag_links
	WHERE tenant_id = $1 AND kind = 'message' AND source = 'auto_issue_backfill' AND task_id > $3::uuid ORDER BY task_id LIMIT $2`

// UndoIssueTagBackfill takes the workspace's back-filled links back, batch of
// them (and the rest of the last message's) per transaction; without write it only counts them. A stopped undo is
// continued by running it again.
func (s *Postgres) UndoIssueTagBackfill(ctx context.Context, tenant string, batch int, write bool, at time.Time, progress func(IssueTagUndoResult)) (IssueTagUndoResult, error) {
	var res IssueTagUndoResult
	if batch < 1 || batch > IssueTagBatch {
		return res, ErrBadIssueTagBatch
	}
	if !write {
		err := s.queryRowTenant(ctx, tenant, `SELECT count(*) FROM topic_tag_links
			WHERE tenant_id = $1 AND kind = 'message' AND source = 'auto_issue_backfill'`, []any{tenant}, &res.Links)
		return res, err
	}
	for after := issueTagNoID; ; {
		var last string
		var gone int
		err := s.inTenantRetry(ctx, tenant, func(tx pgx.Tx) (err error) {
			last, gone, err = undoIssueTagsTx(ctx, tx, tenant, after, batch, at)
			return err
		})
		if err != nil || last == "" {
			return res, err
		}
		after, res.Batches, res.Links = last, res.Batches+1, res.Links+gone
		if progress != nil {
			progress(res)
		}
	}
}

// undoIssueTagsTx is one batch, in the order of locks of every tag write: the
// stamps, the links, then the tags. It answers the batch's last message, ""
// when there was none left. The links go by message, on the primary key: a
// join on (message, tag) took 7 s a batch at 20000 links.
func undoIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, after string, batch int, at time.Time) (last string, gone int, err error) {
	rows, err := tx.Query(ctx, issueTagUndoPick, tenant, batch, after)
	if err != nil {
		return "", 0, err
	}
	msgs, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil || len(msgs) == 0 {
		return "", 0, err
	}
	last = msgs[len(msgs)-1]
	msgs = slices.Compact(msgs)
	if err := messageTagLocksTx(ctx, tx, tenant, msgs, at); err != nil {
		return "", 0, err
	}
	if rows, err = tx.Query(ctx, `DELETE FROM topic_tag_links WHERE tenant_id = $1 AND kind = 'message' AND source = 'auto_issue_backfill'
		AND task_id = ANY($2::uuid[]) RETURNING tag_id::text`, tenant, msgs); err != nil {
		return "", 0, err
	}
	tags, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return "", 0, err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM message_tag_stamps s WHERE s.tenant_id = $1 AND s.msg_id = ANY($2::uuid[])
		AND NOT EXISTS (SELECT 1 FROM topic_tag_links l WHERE l.tenant_id = s.tenant_id AND l.task_id = s.msg_id AND l.kind = 'message')`, tenant, msgs); err != nil {
		return "", 0, err
	}
	gone = len(tags)
	slices.Sort(tags)
	return last, gone, pruneTopicTagsTx(ctx, tx, tenant, slices.Compact(tags))
}
