package store

import (
	"context"
	"fmt"
	"slices"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// TestSearchTopicsCommonWordBuffers (SPL-9692): a word above the probe's cap
// (searchIndexCap) must not make the topic section look things up once per
// message. It did: four archive probes and one "does this topic hold the word"
// probe for every message the reader may see, 717k buffers over 204k messages
// (2.4 s warm; two searches on prd ran past their 7 s). A count, not a wall
// clock, as the runtime login (RLS binds it).
func TestSearchTopicsCommonWordBuffers(t *testing.T) {
	const n = 6000
	own, rt, tid, now := tagPlanRig(t, n) // "line" is in every message, and in every title
	ctx := context.Background()
	// prd's shape, for its plan: rows of about 1.6 KB, a sixth of them archived
	if err := own.inTenant(ctx, tid, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `UPDATE messages SET body = body || E'\n' || (SELECT string_agg(md5(msg_id::text || i), ' ') FROM generate_series(1, 20) i),
			archived_at = CASE WHEN received_at < $2::timestamptz - interval '51 days' THEN now() END WHERE tenant_id = $1`, tid, now)
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := own.pool.Exec(ctx, "VACUUM ANALYZE messages"); err != nil {
		t.Fatal(err)
	}
	q := sq(t, "line ", now)
	q.Viewer, q.ViewerChannels, q.Limit, q.HideRelay, q.Budget = "HUM-1", []string{"lobby"}, 6, true, 20*time.Second
	ids, err := rt.searchCandidates(ctx, tid, q, searchIndexCap, "text", "title")
	if err != nil || ids != nil {
		t.Fatalf("the word must be above the cap: %d ids, %v", len(ids), err)
	}
	rows, err := rt.SearchTopics(ctx, tid, q)
	if err != nil || len(rows) != q.Limit {
		t.Fatalf("control: %d topics, want %d, %v", len(rows), q.Limit, err)
	}
	sql, args := searchTopicsSQL(tid, q, rt.hasSearchSig(ctx), nil)
	got := explainBuffers(t, rt, tid, sql, args)
	t.Logf("topic section over %d messages: %d buffers", n, got)
	if got > 2*n { // the statement before SPL-9692 reads 54 120, this one about 3 500
		t.Fatalf("topic section read %d buffers for %d messages: it probes an index per message again", got, n)
	}
}

// TestArchivedSetEqualsScope: archivedSetSQL (the topic aggregate) and
// archivedScopeSQL (every other search) keep the same rows, for a live and for
// an in:archive search: an archived card and its thread, an archived reply (its
// topic hides), an archived lobby card (the lobby does not), a child topic of an
// archived one, and rows none of them touch.
func TestArchivedSetEqualsScope(t *testing.T) {
	pg, ctx, now := pgOnly(t), context.Background(), time.Now().UTC()
	tid, lobby := newTenant(t, pg), uuid4()
	put := func(id, task, parent string) {
		m := msgFor(tid, task, "box-a", now, now, "env-"+id)
		m.MsgID, m.ParentTaskID, m.Body = id, parent, "x"
		if _, err := pg.InsertMessage(ctx, m); err != nil {
			t.Fatal(err)
		}
	}
	card, cardTask, reply, replyTask, lobbyCard := uuid4(), uuid4(), uuid4(), uuid4(), uuid4()
	put(card, cardTask, "")
	put(uuid4(), cardTask, "")      // the archived card's own topic
	put(uuid4(), card, "")          // the thread whose task is the card
	put(uuid4(), uuid4(), cardTask) // a child topic
	put(reply, replyTask, "")       // an archived message hides its topic
	put(uuid4(), replyTask, "")     //
	put(lobbyCard, lobby, "")       // an archived lobby card
	put(uuid4(), lobbyCard, "")     // its thread
	put(uuid4(), lobby, "")         // the lobby itself stays
	put(uuid4(), uuid4(), lobby)    // so does a child of the lobby
	put(uuid4(), uuid4(), "")       // untouched
	if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `UPDATE messages SET archived_at = now() WHERE tenant_id = $1 AND msg_id = ANY($2::uuid[])`, tid, []string{card, reply, lobbyCard})
		return err
	}); err != nil {
		t.Fatal(err)
	}
	for archived, want := range map[bool]int{false: 3, true: 8} {
		read := func(cond string) (out []string) {
			if err := pg.inTenant(ctx, tid, func(tx pgx.Tx) error {
				return eachRow(ctx, tx, `SELECT msg_id::text FROM messages WHERE tenant_id = $1`+cond+` ORDER BY 1`, []any{tid, lobby}, func(r pgx.Rows) error {
					var id string
					err := r.Scan(&id)
					out = append(out, id)
					return err
				})
			}); err != nil {
				t.Fatal(err)
			}
			return out
		}
		scope, set := read(archivedScopeSQL("messages", "$1", "$2", archived)), read(archivedSetSQL("messages", "$1", "$2", archived))
		if len(scope) != want || !slices.Equal(scope, set) {
			t.Fatalf("archived=%v: scope keeps %d rows, want %d; the set keeps %s", archived, len(scope), want, fmt.Sprint(set))
		}
	}
}
