package store

import (
	"context"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
)

// r18-06 (SPL-7572): BlockerAnswer matches the id's own "<id>@<box>" rows by
// prefix, never by LIKE, so a "_" or "%" in the id is no wildcard. Postgres
// only (SPOOL_TEST_PG_DSN, PRE_PUSH_TIER=full). RED CONTROL: with
// `from_id LIKE $4 || '@%'`, answerScan posts from "ab-1@box-x" match the id
// "a_-1", fill the scan, and the id's own later answer is never read.
func TestBlockerAnswerIDIsNoLikePattern(t *testing.T) {
	pg := pgOnly(t)
	ctx := context.Background()
	tid := newTenant(t, pg)
	now := time.Now().UTC().Truncate(time.Millisecond)
	at := now.Add(-time.Hour)

	post := func(task, from, box, body string, n int) {
		t.Helper()
		m := msgFor(tid, task, "box-c", at, at.Add(time.Duration(n)*time.Second), uuid4())
		m.FromID, m.FromBox, m.Body = from, box, body
		if ins, err := pg.InsertMessage(ctx, m); err != nil || !ins {
			t.Fatalf("insert %s: ins=%v err=%v", from, ins, err)
		}
	}
	find := func(task, id string) (TopicPost, bool) {
		t.Helper()
		p, ok, err := pg.BlockerAnswer(ctx, tid, AnswerQuery{Task: task, ID: id, At: at})
		if err != nil {
			t.Fatalf("BlockerAnswer %s: %v", id, err)
		}
		return p, ok
	}

	wild := uuid4()
	for i := 1; i <= answerScan; i++ {
		post(wild, "ab-1@box-x", "box-x", "not yours", i)
	}
	post(wild, "a_-1@box-b", "box-b", "answer", answerScan+1)
	if p, ok := find(wild, "a_-1"); !ok || p.FromID != "a_-1@box-b" {
		t.Errorf("id a_-1: got %+v found=%v, want its own answer past %d ab-1 posts", p, ok, answerScan)
	}

	cases := []struct{ name, from, box, body string }{
		{"own bare id", "c-101", "box-b", "answer"},
		{"own id at box", "c-101@box-b", "box-b", "answer"},
		{"relayed", "c-900", "box-r", spool.FromAgentPrefix + "c-101@box-r\nanswer"},
	}
	for _, c := range cases {
		task := uuid4()
		post(task, c.from, c.box, c.body, 1)
		if p, ok := find(task, "c-101"); !ok || p.FromID != c.from {
			t.Errorf("%s: got %+v found=%v, want the post from %s", c.name, p, ok, c.from)
		}
	}
}
