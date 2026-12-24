// SPDX-License-Identifier: AGPL-3.0-only

package store

import (
	"context"
	"errors"
	"slices"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	uuid "github.com/csitea/csi-spl/spool-hub-api/internal/uid"
)

// The one pass that tags the messages older than row M2 (spec 212 row M2b,
// decision D2, SPL-9439). Owner HUM-10 (t1 6e0c6a0c, msg aaf680c5): "back
// fill all non archived msgs". It reads the workspace's message keys once,
// then takes them IssueTagBatch at a time in (ts, msg_id) order, each batch
// one transaction, with M2's extractor, cap and order of locks: the messages,
// the issues, the stamps, the tags. It only adds: no link goes or changes
// its source, so UndoIssueTagBackfill takes back exactly what it wrote. A
// message written meanwhile is tagged by its own write. Postgres only: the
// caller is `spool message-tags-backfill`, never a route.

// IssueTagBatch is the most messages (or, in an undo, links) one transaction
// of the pass takes.
const IssueTagBatch = 500

// IssueTagBackfill is one run of the pass over one workspace.
type IssueTagBackfill struct {
	Tenant string
	Lobby  string // the lobby's task id, "" = none: archived rows there hide only themselves
	Batch  int    // 1..IssueTagBatch
	Write  bool   // false: count only, no lock and no write
	At     time.Time
	// AfterTS and AfterID are the cursor: the last message a stopped run
	// committed. Zero = from the start.
	AfterTS time.Time
	AfterID string
	// Progress, when set, is told the totals after every committed batch.
	Progress func(IssueTagBackfillResult)
}

// IssueTagBackfillResult is what a run did so far, or would do.
type IssueTagBackfillResult struct {
	Batches  int       `json:"batches"`
	Read     int       `json:"read"`     // messages read, archived ones not counted
	Messages int       `json:"messages"` // messages that got a tag
	Tags     int       `json:"tags"`     // links added
	AfterTS  time.Time `json:"after_ts"`
	AfterID  string    `json:"after_id"`
}

// issueTagNoID sorts before every message id.
const issueTagNoID = "00000000-0000-0000-0000-000000000000"

// ErrBadIssueTagBatch refuses a batch size outside 1..IssueTagBatch.
var ErrBadIssueTagBatch = errors.New("store: the batch must be 1..500")

// issueTagKeysSQL is the workspace's message keys after the cursor.
const issueTagKeysSQL = `SELECT ts, msg_id::text FROM messages
	WHERE tenant_id = $1 AND archived_at IS NULL AND (ts, msg_id) > ($2, $3::uuid) ORDER BY ts, msg_id`

// issueTagPageSQL reads the messages $2 that no archived card hides ($3 the
// lobby), with an empty body when it does not hold the prefix $4.
var issueTagPageSQL = `SELECT m.msg_id::text, CASE WHEN strpos(upper(m.body), $4) > 0 THEN m.body ELSE '' END, m.from_id
	FROM messages m WHERE m.tenant_id = $1 AND m.msg_id = ANY($2::uuid[])` + archivedHideSQL("m", "$1", "$3::text") + ` ORDER BY m.ts, m.msg_id`

type issueTagKey struct {
	ts time.Time
	id string
}

// issueTagMsg is one message of a batch: its keys' slugs, then the ones to add.
type issueTagMsg struct {
	id, body, from string
	nums           []int
	add            []string
}

// BackfillIssueTags runs the pass. On an error the result holds what is
// committed; its cursor continues the run.
func (s *Postgres) BackfillIssueTags(ctx context.Context, q IssueTagBackfill) (IssueTagBackfillResult, error) {
	res := IssueTagBackfillResult{AfterTS: q.AfterTS.UTC(), AfterID: q.AfterID}
	if q.Batch < 1 || q.Batch > IssueTagBatch {
		return res, ErrBadIssueTagBatch
	}
	if res.AfterID == "" {
		res.AfterID = issueTagNoID
	}
	var keys []issueTagKey
	err := s.queryTenant(ctx, q.Tenant, issueTagKeysSQL, []any{q.Tenant, res.AfterTS, res.AfterID}, func(r pgx.Rows) error {
		var k issueTagKey
		err := r.Scan(&k.ts, &k.id)
		keys = append(keys, k)
		return err
	})
	if err != nil {
		return res, err
	}
	for part := range slices.Chunk(keys, q.Batch) {
		ids := make([]string, len(part))
		for i, k := range part {
			ids[i] = k.id
		}
		var read, messages, tags int
		err := s.inTenantRetry(ctx, q.Tenant, func(tx pgx.Tx) (err error) {
			read, messages, tags, err = backfillIssueTagsTx(ctx, tx, q, ids)
			return err
		})
		if err != nil {
			return res, err
		}
		last := part[len(part)-1]
		res.Batches, res.Read, res.Messages, res.Tags = res.Batches+1, res.Read+read, res.Messages+messages, res.Tags+tags
		res.AfterTS, res.AfterID = last.ts.UTC(), last.id
		if q.Progress != nil {
			q.Progress(res)
		}
	}
	return res, nil
}

// backfillIssueTagsTx is one batch: how many messages it read, how many got a
// tag, and the links added.
func backfillIssueTagsTx(ctx context.Context, tx pgx.Tx, q IssueTagBackfill, ids []string) (read, messages, tags int, err error) {
	prefix, err := txPrefix(ctx, tx, q.Tenant)
	if err != nil {
		return 0, 0, 0, err
	}
	page, err := issueTagPageTx(ctx, tx, q, prefix, ids, "")
	if err != nil {
		return 0, 0, 0, err
	}
	read = len(page)
	page = namingIssues(page, prefix)
	if q.Write && len(page) > 0 {
		// The messages first, as an edit: FOR SHARE waits for an edit under way
		// and holds the next one until the commit, so the body tagged is the one
		// stored, and that edit then sees the links.
		if page, err = issueTagPageTx(ctx, tx, q, prefix, issueTagIDs(page), " FOR SHARE OF m"); err != nil {
			return 0, 0, 0, err
		}
		page = namingIssues(page, prefix)
	}
	live, err := liveIssuesOfTx(ctx, tx, q, page)
	if err != nil {
		return 0, 0, 0, err
	}
	if page, err = planBackfillTx(ctx, tx, q.Tenant, prefix, page, live); err != nil {
		return 0, 0, 0, err
	}
	if q.Write && len(page) > 0 {
		if err := messageTagLocksTx(ctx, tx, q.Tenant, issueTagIDs(page), q.At); err != nil {
			return 0, 0, 0, err
		}
		// Again under the stamps: a tag added by hand meanwhile counts for the cap.
		if page, err = planBackfillTx(ctx, tx, q.Tenant, prefix, page, live); err != nil {
			return 0, 0, 0, err
		}
		if err := linkBackfillTx(ctx, tx, q, page); err != nil {
			return 0, 0, 0, err
		}
	}
	for _, m := range page {
		tags += len(m.add)
	}
	return read, len(page), tags, nil
}

func issueTagPageTx(ctx context.Context, tx pgx.Tx, q IssueTagBackfill, prefix string, ids []string, lock string) ([]issueTagMsg, error) {
	rows, err := tx.Query(ctx, issueTagPageSQL+lock, q.Tenant, ids, q.Lobby, strings.ToUpper(strings.TrimSpace(prefix))+"-")
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (m issueTagMsg, err error) {
		err = r.Scan(&m.id, &m.body, &m.from)
		return m, err
	})
}

// namingIssues keeps the messages whose body holds a key (issueKeysIn).
func namingIssues(page []issueTagMsg, prefix string) []issueTagMsg {
	var out []issueTagMsg
	for _, m := range page {
		if m.nums = issueKeysIn(m.body, prefix); len(m.nums) > 0 {
			out = append(out, m)
		}
	}
	return out
}

func issueTagIDs(page []issueTagMsg) []string {
	ids := make([]string, len(page))
	for i, m := range page {
		ids[i] = m.id
	}
	return ids
}

// liveIssuesOfTx is the page's issues that exist and are not deleted, held
// FOR SHARE by a write (liveIssueNumbersSQL says why).
func liveIssuesOfTx(ctx context.Context, tx pgx.Tx, q IssueTagBackfill, page []issueTagMsg) (map[int]bool, error) {
	var nums []int
	for _, m := range page {
		nums = append(nums, m.nums...)
	}
	if len(nums) == 0 {
		return nil, nil
	}
	slices.Sort(nums)
	sql := liveIssueNumbersSQL
	if !q.Write {
		sql = strings.TrimSuffix(sql, " FOR SHARE")
	}
	rows, err := tx.Query(ctx, sql, q.Tenant, slices.Compact(nums))
	if err != nil {
		return nil, err
	}
	got, err := pgx.CollectRows(rows, pgx.RowTo[int])
	live := map[int]bool{}
	for _, n := range got {
		live[n] = true
	}
	return live, err
}

// planBackfillTx sets each message's add, by its tags now, and keeps the
// messages with one. Every tag a message has stays, so each counts for the cap.
func planBackfillTx(ctx context.Context, tx pgx.Tx, tenant, prefix string, page []issueTagMsg, live map[int]bool) ([]issueTagMsg, error) {
	if len(page) == 0 {
		return nil, nil
	}
	rows, err := tx.Query(ctx, messageTagsSQL, tenant, issueTagIDs(page))
	if err != nil {
		return nil, err
	}
	cur := map[string][]MessageTag{}
	var id string
	var t MessageTag
	if _, err := pgx.ForEachRow(rows, []any{&id, &t.Slug, &t.Source}, func() error {
		cur[id] = append(cur[id], t)
		return nil
	}); err != nil {
		return nil, err
	}
	var out []issueTagMsg
	for _, m := range page {
		var wanted []string
		for _, t := range cur[m.id] {
			wanted = append(wanted, t.Slug)
		}
		for _, n := range m.nums {
			if live[n] {
				wanted = append(wanted, issueTagSlug(prefix, n))
			}
		}
		if _, m.add = planIssueTags(cur[m.id], wanted); len(m.add) > 0 {
			out = append(out, m)
		}
	}
	return out, nil
}

// messageTagLocksTx is messageTagLockTx for many messages, in msg_id order.
func messageTagLocksTx(ctx context.Context, tx pgx.Tx, tenant string, ids []string, at time.Time) error {
	_, err := tx.Exec(ctx, `INSERT INTO message_tag_stamps (tenant_id, msg_id, updated_at)
		SELECT tenant_id, msg_id, $3 FROM messages WHERE tenant_id = $1 AND msg_id = ANY($2::uuid[]) ORDER BY msg_id FOR KEY SHARE
		ON CONFLICT (tenant_id, msg_id) DO UPDATE SET updated_at = EXCLUDED.updated_at`, tenant, ids, at.UTC())
	return err
}

// linkBackfillTx makes the page's tags, holds them and links them, in three
// statements: a batch holds its locks for few round trips.
func linkBackfillTx(ctx context.Context, tx pgx.Tx, q IssueTagBackfill, page []issueTagMsg) error {
	var msgs, slugs, by []string
	first := map[string]string{} // slug -> who named it first
	for _, m := range page {
		for _, slug := range m.add {
			msgs, slugs, by = append(msgs, m.id), append(slugs, slug), append(by, m.from)
			if _, ok := first[slug]; !ok {
				first[slug] = m.from
			}
		}
	}
	tagIDs, err := holdTagsTx(ctx, tx, q, first)
	if err != nil {
		return err
	}
	links := make([]string, len(slugs))
	for i, slug := range slugs {
		links[i] = tagIDs[slug]
	}
	_, err = tx.Exec(ctx, `INSERT INTO topic_tag_links (tenant_id, task_id, tag_id, added_by, added_at, kind, source)
		SELECT $1, u.m, u.t, u.b, $5, 'message', 'auto_issue_backfill' FROM unnest($2::uuid[], $3::uuid[], $4::text[]) AS u (m, t, b)
		ON CONFLICT DO NOTHING`, q.Tenant, msgs, links, by, q.At.UTC())
	return err
}

// holdTagsTx is topicTagHoldTx for many slugs, in slug order: made on first
// use, held FOR KEY SHARE until the commit, made again when a prune took one
// between the two statements.
func holdTagsTx(ctx context.Context, tx pgx.Tx, q IssueTagBackfill, first map[string]string) (map[string]string, error) {
	var slugs, by, ids []string
	for slug := range first {
		slugs = append(slugs, slug)
	}
	slices.Sort(slugs)
	for _, slug := range slugs {
		by, ids = append(by, first[slug]), append(ids, uuid.New())
	}
	for range 3 {
		if _, err := tx.Exec(ctx, `INSERT INTO topic_tags (tenant_id, tag_id, slug, created_by, created_at)
			SELECT $1, u.i, u.s, u.b, $5 FROM unnest($2::uuid[], $3::text[], $4::text[]) AS u (i, s, b)
			ON CONFLICT (tenant_id, slug) DO NOTHING`, q.Tenant, ids, slugs, by, q.At.UTC()); err != nil {
			return nil, err
		}
		rows, err := tx.Query(ctx, `SELECT slug, tag_id::text FROM topic_tags WHERE tenant_id = $1 AND slug = ANY($2::text[])
			ORDER BY slug FOR KEY SHARE`, q.Tenant, slugs)
		if err != nil {
			return nil, err
		}
		held := map[string]string{}
		var slug, id string
		if _, err := pgx.ForEachRow(rows, []any{&slug, &id}, func() error { held[slug] = id; return nil }); err != nil {
			return nil, err
		}
		if len(held) == len(slugs) {
			return held, nil
		}
	}
	return nil, ErrConflict
}
