package store

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// SPL-7775 (specs/041 section 3.1): a topic whose opening card is past
// retention is archived, and unarchived, by its anchor - its earliest live
// row - and the unarchive also clears the archived card that expired, so
// the archive stays reversible. RED CONTROL: without TaskAnchor /
// SetTopicArchived this file does not build; with an unarchive that clears
// only the anchor, the last step keeps T hidden.
func TestTopicArchiveCardGone(t *testing.T) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) {
			ctx := context.Background()
			now := time.Now().UTC().Truncate(time.Microsecond)
			tid := newTenant(t, s)
			put := func(task string, isParent int, ago, ttl time.Duration) Message {
				t.Helper()
				m := msgFor(tid, task, "box-b", now.Add(-ago), now.Add(-ago), `{"n":"`+uuid4()+`"}`)
				m.IsParent, m.ExpiresAt = isParent, now.Add(ttl)
				if _, err := s.InsertMessage(ctx, m); err != nil {
					t.Fatal(err)
				}
				return m
			}
			T, U := uuid4(), uuid4()
			card := put(T, 1, 9*24*time.Hour, -time.Hour) // the card, past retention
			r1 := put(T, 0, 2*time.Hour, time.Hour)       // the anchor
			r2 := put(T, 0, time.Hour, time.Hour)
			put(U, 1, time.Hour, time.Hour) // a topic with a live card
			listed := func() bool {
				t.Helper()
				rows, err := s.ViewTopics(ctx, tid, TopicQuery{Limit: 50, Now: now})
				if err != nil {
					t.Fatal(err)
				}
				for _, r := range rows {
					if r.TaskID == T {
						return true
					}
				}
				return false
			}

			if _, err := s.TaskCard(ctx, tid, T, now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("a card past retention still resolves: %v", err)
			}
			if a, err := s.TaskAnchor(ctx, tid, T, now); err != nil || a.MsgID != r1.MsgID {
				t.Fatalf("anchor: %+v %v, want %s", a, err, r1.MsgID)
			}
			if _, err := s.TaskAnchor(ctx, tid, U, now); !errors.Is(err, ErrNotFound) {
				t.Fatalf("a topic with a live card has an anchor: %v", err)
			}
			if st, err := s.CardState(ctx, tid, r1.MsgID, now); err != nil || !st.Anchor {
				t.Fatalf("anchor state: %+v %v", st, err)
			}
			if st, _ := s.CardState(ctx, tid, r2.MsgID, now); st.Anchor {
				t.Fatal("a later reply read as the anchor")
			}
			if !listed() {
				t.Fatal("before archive: T not listed")
			}

			st, err := s.SetTopicArchived(ctx, tid, T, r1.MsgID, "HUM-1", now, true)
			if err != nil || st.ArchivedAt.IsZero() || st.ArchivedBy != "HUM-1" {
				t.Fatalf("archive by anchor: %+v %v", st, err)
			}
			if listed() {
				t.Fatal("archived by anchor: T still listed")
			}
			if at, _, _ := s.TopicArchived(ctx, tid, T, ""); at.IsZero() {
				t.Fatal("archived by anchor: TopicArchived answers live")
			}
			if st, err = s.SetTopicArchived(ctx, tid, T, r1.MsgID, "HUM-1", now, false); err != nil || !st.ArchivedAt.IsZero() {
				t.Fatalf("unarchive by anchor: %+v %v", st, err)
			}
			if !listed() {
				t.Fatal("unarchived by anchor: T not listed")
			}

			// A card archived before it expired: the anchor's unarchive lifts it.
			if _, err := s.SetArchived(ctx, tid, card.MsgID, "HUM-1", now, true); err != nil {
				t.Fatal(err)
			}
			if listed() {
				t.Fatal("archived card past retention: T still listed")
			}
			if _, err := s.SetTopicArchived(ctx, tid, T, r1.MsgID, "HUM-1", now, false); err != nil {
				t.Fatal(err)
			}
			if !listed() {
				t.Fatal("unarchive by anchor left the expired archived card hiding T")
			}
		})
	}
}

// SPL-7775: topic_heads.card_archived says what the lists hide. A topic
// whose card is not its task id (every box-opened topic), a topic archived
// by its anchor and a topic whose card is its task id are all hidden, so
// the heads with card_archived false are the listed topics; the lobby stays
// listed while one of its cards is archived. On origin/master the first two
// kept card_archived false (c-033's walk: 287 open heads, 63 listed).
func TestTopicHeadOpenCountIsListed(t *testing.T) {
	pg := pgOnly(t)
	ensureRelTenant(t, pg)
	ctx := context.Background()
	now := time.Now().UTC().Truncate(time.Microsecond)
	tid := newTenant(t, pg)
	put := func(task, msgID string, isParent int, ago time.Duration) Message {
		t.Helper()
		m := msgFor(tid, task, "box-b", now.Add(-ago), now.Add(-ago), `{"n":"`+uuid4()+`"}`)
		m.IsParent = isParent
		if msgID != "" {
			m.MsgID = msgID
		}
		if _, err := pg.InsertMessage(ctx, m); err != nil {
			t.Fatal(err)
		}
		return m
	}
	arch := func(msgID string) {
		t.Helper()
		if _, err := pg.SetArchived(ctx, tid, msgID, "HUM-1", now, true); err != nil {
			t.Fatal(err)
		}
	}
	A, B, C, D, L := uuid4(), uuid4(), uuid4(), uuid4(), uuid4()
	arch(put(A, "", 1, 5*time.Hour).MsgID) // box shape: card msg_id != task id
	put(B, "", 1, 4*time.Hour)             // live
	cg := put(C, "", 1, 3*time.Hour)       // card gone: archived by its anchor
	ca := put(C, "", 0, 2*time.Hour)
	arch(put(D, D, 1, time.Hour).MsgID) // browser shape: card msg_id = task id
	l1 := put(L, "", 1, 50*time.Minute) // the lobby, one card archived
	put(L, "", 1, 40*time.Minute)
	arch(l1.MsgID)
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `UPDATE messages SET expires_at = $3 WHERE tenant_id = $1 AND msg_id = $2`, tid, cg.MsgID, now.Add(-time.Minute))
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := pg.SetTopicArchived(ctx, tid, C, ca.MsgID, "HUM-1", now, true); err != nil {
		t.Fatal(err)
	}

	rows, err := pg.ViewTopics(ctx, tid, TopicQuery{Lobby: L, Limit: 50, Now: now})
	if err != nil {
		t.Fatal(err)
	}
	listed := map[string]bool{}
	for _, r := range rows {
		listed[r.TaskID] = true
	}
	if !listed[B] || !listed[L] || listed[A] || listed[C] || listed[D] {
		t.Fatalf("listed %v: want B and the lobby only", listed)
	}
	open := map[string]bool{}
	if err := pg.asOperator(ctx, func(tx pgx.Tx) error {
		return eachRow(ctx, tx, `SELECT task_id::text FROM topic_heads WHERE tenant_id = $1 AND NOT card_archived AND task_id <> $2::uuid`,
			[]any{tid, L}, func(r pgx.Rows) error {
				var id string
				err := r.Scan(&id)
				open[id] = true
				return err
			})
	}); err != nil {
		t.Fatal(err)
	}
	delete(listed, L)
	if len(open) != len(listed) || !open[B] {
		t.Fatalf("heads not card_archived %v, listed %v: the open count must be what the list shows", open, listed)
	}
}
