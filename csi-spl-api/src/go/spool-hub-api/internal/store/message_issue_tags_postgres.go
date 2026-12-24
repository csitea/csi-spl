// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of message_issue_tags.go (spec 212 row M2, SPL-8921). The
// reconciliation runs in the message write's or edit's own transaction. The
// lock order, the same on the write's side and on the issue delete's
// (DeleteIssue, its cascade, a topic's or a channel's delete), so that
// neither waits for the other in a circle:
//
//  1. the messages (a delete also the month's counter, lockDoomedMessagesTx;
//     an edit its channel copies too, before any issue; a manual tag its
//     message FOR KEY SHARE, messageTagLock);
//  2. the issues, by number: FOR KEY SHARE here, FOR UPDATE in a delete
//     (lockIssueTreeTx, issueFollowLock). A plain UPDATE of deleted_at takes
//     FOR NO KEY UPDATE, which does not wait for KEY SHARE, so every delete
//     locks its rows FOR UPDATE first;
//  3. the message's message_tag_stamps row, the tags, the links (spec 196
//     2.3): the existing tags by tag_id, then the new ones by slug
//     (lockIssueTagsTx); a drop prunes FOR UPDATE.

// liveIssueNumbersSQL keeps the asked numbers whose issue exists in the
// workspace and is not deleted (spec 212 4.1 rule 2), and holds them so until
// the commit: a delete that is not committed is waited for and seen, one that
// comes later waits and finds the links to drop.
const liveIssueNumbersSQL = `SELECT number FROM issues WHERE tenant_id = $1 AND number = ANY($2::int[]) AND deleted_at IS NULL
	ORDER BY number FOR KEY SHARE`

// issueTreeLockSQL locks issue $2 and its live subtree by number.
const issueTreeLockSQL = `WITH RECURSIVE tree AS (
		SELECT number FROM issues WHERE tenant_id = $1 AND number = $2 AND deleted_at IS NULL AND archived_at IS NULL
		UNION ALL
		SELECT c.number FROM issues c JOIN tree t ON c.parent_number = t.number
			WHERE c.tenant_id = $1 AND c.deleted_at IS NULL AND c.archived_at IS NULL)
	SELECT number FROM issues WHERE tenant_id = $1 AND number IN (SELECT number FROM tree) ORDER BY number FOR UPDATE`

// dropAutoTagsSQL deletes the message's ($2) automatic links of the slugs $3.
const dropAutoTagsSQL = `DELETE FROM topic_tag_links l USING topic_tags t
	WHERE l.tenant_id = $1 AND l.task_id = $2::uuid AND l.kind = 'message' AND l.source <> 'manual'
		AND t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id AND t.slug = ANY($3::text[])
	RETURNING l.tag_id::text`

// dropIssueAutoTagsSQL deletes every message's automatic links of the slugs $2.
const dropIssueAutoTagsSQL = `DELETE FROM topic_tag_links l USING topic_tags t
	WHERE l.tenant_id = $1 AND l.kind = 'message' AND l.source <> 'manual'
		AND t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id AND t.slug = ANY($2::text[])
	RETURNING l.tag_id::text`

// lockIssueTreeTx locks the issues a cascade delete is about to stamp. It
// asks again until the tree stops growing: a child committed under a node
// before that node was locked is in the next read, and none comes after it
// (txIssueRefs locks the parent FOR SHARE).
func lockIssueTreeTx(ctx context.Context, tx pgx.Tx, tenant string, number int) error {
	for had := 0; ; {
		tag, err := tx.Exec(ctx, issueTreeLockSQL, tenant, number)
		if n := int(tag.RowsAffected()); err != nil || n <= had {
			return err
		}
		had = int(tag.RowsAffected())
	}
}

// lockDoomedMessagesTx locks the messages a topic or channel delete removes
// (where, on $2) before its issues: an edit holds its message when it asks
// for the issues. Then the counter rows the delete's own trigger will write
// (rdb 0023: slot 0 of each message's month), made when missing: an insert
// may hold, or have just made, such a row when it asks for them.
func lockDoomedMessagesTx(ctx context.Context, tx pgx.Tx, tenant, where string, arg any) error {
	if _, err := tx.Exec(ctx, `SELECT 1 FROM messages WHERE tenant_id = $1 AND `+where+` ORDER BY msg_id FOR UPDATE`, tenant, arg); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `INSERT INTO message_period_counts (tenant_id, period_start, slot, messages)
		SELECT DISTINCT tenant_id, message_period(received_at), 0, 0 FROM messages WHERE tenant_id = $1 AND `+where+` ORDER BY 2
		ON CONFLICT (tenant_id, period_start, slot) DO UPDATE SET messages = message_period_counts.messages`, tenant, arg)
	return err
}

// wantedIssueTagsTx is the slugs of body's live workspace issue keys. The
// issues of cur's automatic links are locked with them: a delete drops those
// links too.
func wantedIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, body string, cur []MessageTag) ([]string, error) {
	prefix, err := txPrefix(ctx, tx, tenant)
	if err != nil {
		return nil, err
	}
	nums := issueKeysIn(body, prefix)
	lock := slices.Clone(nums)
	for _, t := range cur {
		if t.Source != TagSourceManual {
			lock = append(lock, issueKeysIn(t.Slug, prefix)...)
		}
	}
	if len(lock) == 0 {
		return nil, nil
	}
	rows, err := tx.Query(ctx, liveIssueNumbersSQL, tenant, lock)
	if err != nil {
		return nil, err
	}
	live, err := pgx.CollectRows(rows, pgx.RowTo[int])
	if err != nil {
		return nil, err
	}
	var out []string
	for _, n := range nums {
		if slices.Contains(live, n) {
			out = append(out, issueTagSlug(prefix, n))
		}
	}
	return out, nil
}

// syncIssueTagsTx reconciles the stored message's automatic issue tags with
// body inside tx. A body with no key and no tag to drop takes no lock.
func syncIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, msgID, body, by string, at time.Time) error {
	cur, err := messageTagsTx(ctx, tx, tenant, msgID)
	if err != nil || (len(cur) == 0 && !issueKeyHint.MatchString(body)) {
		return err
	}
	wanted, err := wantedIssueTagsTx(ctx, tx, tenant, body, cur)
	if err != nil || len(cur)+len(wanted) == 0 {
		return err
	}
	if err := messageTagLockTx(ctx, tx, tenant, msgID, at); err != nil {
		return err
	}
	if cur, err = messageTagsTx(ctx, tx, tenant, msgID); err != nil { // read again under the lock
		return err
	}
	drop, add := planIssueTags(cur, wanted)
	if err := lockIssueTagsTx(ctx, tx, tenant, drop, add); err != nil {
		return err
	}
	if len(drop) > 0 {
		if err := dropAutoTagsTx(ctx, tx, tenant, dropAutoTagsSQL, msgID, drop); err != nil {
			return err
		}
	}
	w := MessageTagWrite{Tenant: tenant, MsgID: msgID, Source: TagSourceAutoIssue, By: by, At: at}
	slices.Sort(add) // the new tag rows in one order: a second creator waits for the first
	for _, slug := range add {
		tagID, err := topicTagHoldTx(ctx, tx, tenant, slug, by, at)
		if err != nil {
			return err
		}
		if _, err := messageTagLinkTx(ctx, tx, w, tagID); err != nil {
			return err
		}
	}
	return nil
}

// lockIssueTagsTx locks the tag rows a reconciliation touches in the prune's
// order (pruneTopicTagsTx, tag_prune_unlinked: by tag_id), so that two writes,
// or a write and a delete, never wait for each other's tags. With a drop all
// are locked as the prune locks them: no lock is raised later. A tag that
// does not exist yet is created after these, in slug order.
func lockIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant string, drop, add []string) error {
	how := "FOR KEY SHARE"
	switch {
	case len(drop) > 0:
		how = "FOR UPDATE"
	case len(add) == 0:
		return nil
	}
	_, err := tx.Exec(ctx, `SELECT 1 FROM topic_tags WHERE tenant_id = $1 AND slug = ANY($2::text[]) ORDER BY tag_id `+how,
		tenant, slices.Concat(drop, add))
	return err
}

// dropAutoTagsTx runs one of the two drop statements and prunes the tags
// nothing links any more.
func dropAutoTagsTx(ctx context.Context, tx pgx.Tx, tenant, sql string, args ...any) error {
	rows, err := tx.Query(ctx, sql, append([]any{tenant}, args...)...)
	if err != nil {
		return err
	}
	gone, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return err
	}
	return pruneTopicTagsTx(ctx, tx, tenant, gone)
}

// dropIssueTagsTx removes the automatic links of soft-deleted issues inside
// the delete's transaction (spec 212 4.1 rule 2), manual ones kept.
func dropIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant string, numbers []int) error {
	if len(numbers) == 0 {
		return nil
	}
	prefix, err := txPrefix(ctx, tx, tenant)
	if err != nil {
		return err
	}
	slugs := make([]string, 0, len(numbers))
	for _, n := range numbers {
		slugs = append(slugs, issueTagSlug(prefix, n))
	}
	return dropAutoTagsTx(ctx, tx, tenant, dropIssueAutoTagsSQL, slugs)
}
