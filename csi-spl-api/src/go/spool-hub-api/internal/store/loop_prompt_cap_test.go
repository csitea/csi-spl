package store

import (
	"errors"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5"
)

// A loop's prompt holds up to 8000 characters (SPL-7003; owner HUM-10,
// csitea topic e33eba0a, msg ea3013b3: "A - Cap 8000 characters"). The cap
// counts characters, not bytes: "ä" is two bytes, so an 8000-"ä" prompt is
// 16000 bytes and still fits.

// TestLoopPromptCap8000: a topic loop and a channel loop each store an
// 8000-character prompt and read it back whole; 8001 is refused.
func TestLoopPromptCap8000(t *testing.T) {
	if TopicLoopPromptMax != 8000 {
		t.Fatalf("TopicLoopPromptMax = %d, want 8000", TopicLoopPromptMax)
	}
	full, over := strings.Repeat("ä", 8000), strings.Repeat("ä", 8001)
	eachDriver(t, func(t *testing.T, s Store) {
		f := newLoopFix(t, s)
		f.add(full, 0, LoopAfterAgentReply)
		got, err := f.ls.TopicLoops(f.ctx, f.tn, f.task)
		if err != nil || len(got) != 1 || got[0].Prompt != full {
			t.Fatalf("topic loop of 8000 characters: %d loops, %v; want it back whole", len(got), err)
		}
		bad := TopicLoop{TaskID: f.task, Prompt: over, Triggers: []string{LoopAfterAgentReply}, SetBy: "HUM-1"}
		if _, err := f.ls.AddTopicLoop(f.ctx, f.tn, bad); !errors.Is(err, ErrBadTopicLoop) {
			t.Fatalf("topic loop of 8001 characters: %v, want ErrBadTopicLoop", err)
		}

		c := newChLoopFix(t, s)
		l := chLoopOf(c.ch, LoopAfterAgentReply)
		l.Prompt = full
		c.add(l)
		cl, err := c.ls.ChannelLoops(c.ctx, c.tn, c.ch)
		if err != nil || len(cl) != 1 || cl[0].Prompt != full {
			t.Fatalf("channel loop of 8000 characters: %d loops, %v; want it back whole", len(cl), err)
		}
		l.Prompt = over
		if _, err := c.ls.AddChannelLoop(c.ctx, c.tn, l); !errors.Is(err, ErrBadTopicLoop) {
			t.Fatalf("channel loop of 8001 characters: %v, want ErrBadTopicLoop", err)
		}
	})
}

// TestLoopPromptCapRDB: rdb 0340's CHECKs take 8000 characters and refuse
// 8001, written past the store (Postgres only), on both loop tables.
func TestLoopPromptCapRDB(t *testing.T) {
	pg := pgOnly(t)
	f := newChLoopFix(t, pg)
	ins := map[string]string{
		"topic_loops": `INSERT INTO topic_loops (tenant_id, loop_id, task_id, prompt, triggers, set_by, set_at)
			VALUES ($1, $2, $2, repeat('ä', $3::int), ARRAY['after_agent_reply'], 'HUM-1', now())`,
		"channel_loops": `INSERT INTO channel_loops (tenant_id, loop_id, channel_id, prompt, triggers, set_by, set_at)
			VALUES ($1, $2, $4, repeat('ä', $3::int), ARRAY['after_agent_reply'], 'HUM-1', now())`,
	}
	for table, q := range ins {
		for _, n := range []int{8000, 8001} {
			err := pg.inTenant(f.ctx, f.tn, func(tx pgx.Tx) error {
				args := []any{f.tn, uuid4(), n}
				if table == "channel_loops" {
					args = append(args, f.ch)
				}
				_, err := tx.Exec(f.ctx, q, args...)
				return err
			})
			switch {
			case n == 8000 && err != nil:
				t.Errorf("%s: a prompt of 8000 characters: %v, want it stored", table, err)
			case n == 8001 && sqlState(err) != "23514":
				t.Errorf("%s: a prompt of 8001 characters: %v, want check_violation 23514", table, err)
			}
		}
	}
}
