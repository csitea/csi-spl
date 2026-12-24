// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"slices"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of message_issue_tags.go (spec 212 row M2, SPL-8921). The
// reconciliation runs in the message write's or edit's own transaction, the
// drop in the issue delete's. Their locks may close a circle: every one of
// these transactions runs again on a deadlock (deadlock_retry.go).

// liveIssueNumbersSQL keeps the asked numbers whose issue exists in the
// workspace and is not deleted (spec 212 4.1 rule 2), and holds them so until
// the commit: a delete that is not committed is waited for and seen, one that
// comes later waits and finds the links to drop. FOR SHARE, not KEY SHARE: a
// delete is an UPDATE of deleted_at (FOR NO KEY UPDATE), which KEY SHARE lets
// pass.
const liveIssueNumbersSQL = `SELECT number FROM issues WHERE tenant_id = $1 AND number = ANY($2::int[]) AND deleted_at IS NULL
	ORDER BY number FOR SHARE`

// dropAutoTagsSQL deletes the automatic links of the slugs $2 from the
// message $3, or from every message when it is null.
const dropAutoTagsSQL = `DELETE FROM topic_tag_links l USING topic_tags t
	WHERE l.tenant_id = $1 AND l.kind = 'message' AND l.source <> 'manual' AND ($3::uuid IS NULL OR l.task_id = $3::uuid)
		AND t.tenant_id = l.tenant_id AND t.tag_id = l.tag_id AND t.slug = ANY($2::text[])
	RETURNING l.tag_id::text`

// wantedIssueTagsTx is the slugs of body's live workspace issue keys, in the
// body's order.
func wantedIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, body string) ([]string, error) {
	if !issueKeyHint.MatchString(body) {
		return nil, nil
	}
	prefix, err := txPrefix(ctx, tx, tenant)
	if err != nil {
		return nil, err
	}
	nums := issueKeysIn(body, prefix)
	if len(nums) == 0 {
		return nil, nil
	}
	rows, err := tx.Query(ctx, liveIssueNumbersSQL, tenant, nums)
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
// body inside tx. A body with no live key and a message with no tag take no
// stamp row.
func syncIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, msgID, body, by string, at time.Time) error {
	wanted, err := wantedIssueTagsTx(ctx, tx, tenant, body)
	if err != nil {
		return err
	}
	if len(wanted) == 0 {
		if cur, err := messageTagsTx(ctx, tx, tenant, msgID); err != nil || len(cur) == 0 {
			return err
		}
	}
	if err := messageTagLockTx(ctx, tx, tenant, msgID, at); err != nil {
		return err
	}
	cur, err := messageTagsTx(ctx, tx, tenant, msgID) // under the lock: the cap counts them
	if err != nil {
		return err
	}
	drop, add := planIssueTags(cur, wanted)
	if err := dropAutoTagsTx(ctx, tx, tenant, drop, &msgID); err != nil {
		return err
	}
	w := MessageTagWrite{Tenant: tenant, MsgID: msgID, Source: TagSourceAutoIssue, By: by, At: at}
	slices.Sort(add) // spares two sends that name the same new issues a deadlock's second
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

// dropAutoTagsTx deletes the automatic links of slugs, from msgID or (nil)
// from every message, and prunes the tags nothing links any more.
func dropAutoTagsTx(ctx context.Context, tx pgx.Tx, tenant string, slugs []string, msgID *string) error {
	if len(slugs) == 0 {
		return nil
	}
	rows, err := tx.Query(ctx, dropAutoTagsSQL, tenant, slugs, msgID)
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
// the delete's transaction (spec 212 4.1 rule 2), manual ones kept. It runs
// after the stamp: its snapshot then has every write the stamp waited for.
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
	return dropAutoTagsTx(ctx, tx, tenant, slugs, nil)
}
