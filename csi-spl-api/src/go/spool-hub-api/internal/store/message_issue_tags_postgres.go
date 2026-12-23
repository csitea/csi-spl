// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"time"

	"github.com/jackc/pgx/v5"
)

// Postgres side of message_issue_tags.go (spec 212 row M2, SPL-8921). The
// reconciliation runs in the message write's or edit's own transaction, in
// spec 196 2.3's lock order: the message's message_tag_stamps row, then each
// tag (topicTagHoldTx), then the link; a drop prunes FOR UPDATE.

// liveIssueNumbersSQL keeps the asked numbers whose issue exists in the
// workspace and is not deleted (spec 212 4.1 rule 2).
const liveIssueNumbersSQL = `SELECT number FROM issues WHERE tenant_id = $1 AND number = ANY($2::int[]) AND deleted_at IS NULL`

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

// wantedIssueTagsTx is the slugs of body's live workspace issue keys.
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
	ok := map[int]bool{}
	for _, n := range live {
		ok[n] = true
	}
	var out []string
	for _, n := range nums {
		if ok[n] {
			out = append(out, issueTagSlug(prefix, n))
		}
	}
	return out, nil
}

// syncIssueTagsTx reconciles the stored message's automatic issue tags with
// body inside tx.
func syncIssueTagsTx(ctx context.Context, tx pgx.Tx, tenant, msgID, body, by string, at time.Time) error {
	wanted, err := wantedIssueTagsTx(ctx, tx, tenant, body)
	if err != nil {
		return err
	}
	cur, err := messageTagsTx(ctx, tx, tenant, msgID)
	if err != nil || len(cur)+len(wanted) == 0 {
		return err
	}
	if _, err := tx.Exec(ctx, messageTagLock, tenant, msgID, at.UTC()); err != nil {
		return err
	}
	if cur, err = messageTagsTx(ctx, tx, tenant, msgID); err != nil { // read again under the lock
		return err
	}
	drop, add := planIssueTags(cur, wanted)
	if len(drop) > 0 {
		if err := dropAutoTagsTx(ctx, tx, tenant, dropAutoTagsSQL, msgID, drop); err != nil {
			return err
		}
	}
	w := MessageTagWrite{Tenant: tenant, MsgID: msgID, Source: TagSourceAutoIssue, By: by, At: at}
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
