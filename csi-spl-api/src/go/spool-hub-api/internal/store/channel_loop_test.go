package store

import (
	"context"
	"errors"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
)

// Spec 182 v0.10 row C1 (rdb 0338): channel loops. Every test runs on
// Memory and, with SPOOL_TEST_PG_DSN, on Postgres with the same assertions:
// the two stores answer alike (parity).

// eachDriver runs fn as a subtest on every driver.
func eachDriver(t *testing.T, fn func(t *testing.T, s Store)) {
	for name, s := range drivers(t) {
		t.Run(name, func(t *testing.T) { fn(t, s) })
	}
}

// chLoopFix is one driver's tenant and human-created channel for a test.
type chLoopFix struct {
	t   *testing.T
	ctx context.Context
	s   Store
	ls  ChannelLoopStore
	tn  string
	ch  string
	t0  time.Time
}

func newChLoopFix(t *testing.T, s Store) *chLoopFix {
	t.Helper()
	f := &chLoopFix{t: t, ctx: context.Background(), s: s, ls: s.(ChannelLoopStore), tn: newTenant(t, s), ch: uid("cl-"),
		t0: time.Now().UTC().Truncate(time.Microsecond)}
	f.channel(f.ch)
	return f
}

// channel creates a human-made channel id in f's tenant.
func (f *chLoopFix) channel(id string) {
	f.t.Helper()
	if err := f.s.CreateChannel(f.ctx, Channel{TenantID: f.tn, ChannelID: id, Name: id, CreatedBy: "HUM-1", CreatedAt: f.t0}); err != nil {
		f.t.Fatal(err)
	}
}

// chLoopOf is a valid loop on channel with the one trigger key and its field.
func chLoopOf(channel, key string) ChannelLoop {
	l := ChannelLoop{ChannelID: channel, Prompt: "p " + key, Triggers: []string{key}, SetBy: "HUM-1"}
	switch key {
	case LoopEveryNMinutes:
		l.IntervalMin = 30
	case LoopPostHasKeyword:
		l.Keyword = "pdf"
	case LoopNoReplyAfterHuman:
		l.IdleMin = 30
	case LoopDailyAt:
		l.DailyAt = "09:00"
	}
	return l
}

// add stores l at f.t0 on f.ch (when l names no channel), failing the test on an error.
func (f *chLoopFix) add(l ChannelLoop) ChannelLoop {
	f.t.Helper()
	if l.ChannelID == "" {
		l.ChannelID = f.ch
	}
	if l.SetAt.IsZero() {
		l.SetAt = f.t0
	}
	got, err := f.ls.AddChannelLoop(f.ctx, f.tn, l)
	if err != nil {
		f.t.Fatalf("add %+v: %v", l, err)
	}
	return got
}

// post stores a message of task in channel at at; card makes it the
// topic's card (msg_id = task_id, as the hub opens a topic).
func (f *chLoopFix) post(task, channel string, at time.Time, card bool) {
	f.t.Helper()
	m := msgFor(f.tn, task, "box-wui", at, at, uid("e"))
	m.Channel = channel
	if card {
		m.MsgID = task
	} else {
		m.IsParent = 0
	}
	if _, err := f.s.InsertMessage(f.ctx, m); err != nil {
		f.t.Fatal(err)
	}
}

// TestChannelLoopEachTrigger: each of TopicLoopTriggers is a valid channel
// loop alone, with its field; zero triggers and two are ErrBadTopicLoop (N6).
func TestChannelLoopEachTrigger(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		for i, k := range TopicLoopTriggers {
			ch := f.ch
			if i >= ChannelLoopsMax/2 { // spread over two channels: 13 keys, plus room for the refusals below
				ch = f.ch + "-b"
				if i == ChannelLoopsMax/2 {
					f.channel(ch)
				}
			}
			got := f.add(chLoopOf(ch, k))
			if !got.Has(k) || len(got.Triggers) != 1 || got.ChannelID != ch || got.State != TopicLoopOn {
				t.Fatalf("add %s: %+v", k, got)
			}
		}
		for why, ts := range map[string][]string{"no trigger": nil, "empty": {}, "two": {LoopAfterAgentReply, LoopBlockerPosted},
			"same twice": {LoopAfterAgentReply, LoopAfterAgentReply}} {
			l := chLoopOf(f.ch, LoopAfterAgentReply)
			l.Triggers = ts
			if _, err := f.ls.AddChannelLoop(f.ctx, f.tn, l); !errors.Is(err, ErrBadTopicLoop) {
				t.Errorf("%s: %v, want ErrBadTopicLoop", why, err)
			}
		}
		loops, err := f.ls.ChannelLoops(f.ctx, f.tn, f.ch)
		if err != nil || len(loops) != ChannelLoopsMax/2 {
			t.Fatalf("list: %d %v, want %d", len(loops), err, ChannelLoopsMax/2)
		}
		two := []string{LoopAfterAgentReply, LoopBlockerPosted}
		if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, loops[0].LoopID, TopicLoopEdit{Triggers: two, By: "HUM-1"}); !errors.Is(err, ErrBadTopicLoop) {
			t.Errorf("edit to two triggers: %v, want ErrBadTopicLoop", err)
		}
		if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, loops[0].LoopID, TopicLoopEdit{Triggers: []string{}, By: "HUM-1"}); !errors.Is(err, ErrBadTopicLoop) {
			t.Errorf("edit to no trigger: %v, want ErrBadTopicLoop", err)
		}
	})
}

// TestChannelLoopRDBChecks: rdb 0338's CHECKs refuse what the store
// refuses, written past the store (Postgres only): zero or two triggers,
// an unknown key, a missing or stray field.
func TestChannelLoopRDBChecks(t *testing.T) {
	pg := pgOnly(t)
	f := newChLoopFix(t, pg)
	for why, c := range map[string]struct {
		triggers []string
		interval any
	}{
		"no trigger":  {[]string{}, nil},
		"two":         {[]string{LoopAfterAgentReply, LoopBlockerPosted}, nil},
		"unknown":     {[]string{"before_human_reply"}, nil},
		"no interval": {[]string{LoopEveryNMinutes}, nil},
		"stray n":     {[]string{LoopAfterAgentReply}, 30},
		"n under 5":   {[]string{LoopEveryNMinutes}, 4},
	} {
		err := pg.inTenant(f.ctx, f.tn, func(tx pgx.Tx) error {
			_, err := tx.Exec(f.ctx, `INSERT INTO channel_loops (tenant_id, loop_id, channel_id, prompt, triggers, interval_min, set_by, set_at)
				VALUES ($1, $2, $3, 'p', $4, $5, 'HUM-1', now())`, f.tn, uuid4(), f.ch, c.triggers, c.interval)
			return err
		})
		if sqlState(err) != "23514" {
			t.Errorf("%s: %v, want check_violation 23514", why, err)
		}
	}
	if _, err := pg.AddChannelLoop(f.ctx, f.tn, chLoopOf(f.ch, LoopEveryNMinutes)); err != nil {
		t.Fatalf("a valid loop after the refusals: %v", err)
	}
}

// TestChannelLoopAddRefusals: every bad loop is refused before any write.
func TestChannelLoopAddRefusals(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		ok := chLoopOf(f.ch, LoopAfterAgentReply)
		with := func(fn func(l *ChannelLoop)) ChannelLoop { l := ok; fn(&l); return l }
		for why, c := range map[string]struct {
			l    ChannelLoop
			want error
		}{
			"empty prompt":     {with(func(l *ChannelLoop) { l.Prompt = " " }), ErrBadTopicLoop},
			"prompt over 4000": {with(func(l *ChannelLoop) { l.Prompt = strings.Repeat("a", TopicLoopPromptMax+1) }), ErrBadTopicLoop},
			"unknown trigger":  {with(func(l *ChannelLoop) { l.Triggers = []string{"other"} }), ErrBadTopicLoop},
			"n, no n":          {with(func(l *ChannelLoop) { l.Triggers = []string{LoopEveryNMinutes} }), ErrBadTopicLoop},
			"stray keyword":    {with(func(l *ChannelLoop) { l.Keyword = "x" }), ErrBadTopicLoop},
			"daily bad zone":   {with(func(l *ChannelLoop) { l.Triggers, l.DailyAt, l.DailyTZ = []string{LoopDailyAt}, "09:00", "Mars/Base" }), ErrBadTopicLoop},
			"no author":        {with(func(l *ChannelLoop) { l.SetBy = "" }), ErrBadTopicLoop},
			"loop id":          {with(func(l *ChannelLoop) { l.LoopID = "x" }), ErrBadTopicLoop},
			"no such channel":  {with(func(l *ChannelLoop) { l.ChannelID = "nosuch-" + f.ch }), ErrNotFound},
			"bad channel id":   {with(func(l *ChannelLoop) { l.ChannelID = "Not A Slug" }), ErrNotFound},
		} {
			if _, err := f.ls.AddChannelLoop(f.ctx, f.tn, c.l); !errors.Is(err, c.want) {
				t.Errorf("%s: %v, want %v", why, err, c.want)
			}
		}
		if _, err := f.ls.AddChannelLoop(f.ctx, uid("gone-"), ok); !errors.Is(err, ErrNotFound) {
			t.Errorf("no such workspace: %v, want ErrNotFound", err)
		}
		if has, err := f.ls.TenantHasChannelLoops(f.ctx, f.tn); err != nil || has {
			t.Fatalf("TenantHasChannelLoops = %v %v, want false", has, err)
		}
		if got := f.add(chLoopOf(ChannelLobby, LoopBlockerPosted)); got.ChannelID != ChannelLobby {
			t.Fatalf("a default channel takes a loop: %+v", got)
		}
		if has, err := f.ls.TenantHasChannelLoops(f.ctx, f.tn); err != nil || !has {
			t.Fatalf("TenantHasChannelLoops = %v %v, want true", has, err)
		}
	})
}

// TestChannelLoopMax: a channel holds ChannelLoopsMax loops; the next is
// ErrBadTopicLoop, another channel still takes one.
func TestChannelLoopMax(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		for i := 0; i < ChannelLoopsMax; i++ {
			f.add(chLoopOf(f.ch, LoopAfterHumanReply))
		}
		if _, err := f.ls.AddChannelLoop(f.ctx, f.tn, chLoopOf(f.ch, LoopAfterHumanReply)); !errors.Is(err, ErrBadTopicLoop) {
			t.Fatalf("loop %d: %v, want ErrBadTopicLoop", ChannelLoopsMax+1, err)
		}
		f.channel(f.ch + "-2")
		f.add(chLoopOf(f.ch+"-2", LoopAfterHumanReply))
		if n, err := f.ls.DeleteChannelLoops(f.ctx, f.tn, f.ch); err != nil || n != ChannelLoopsMax {
			t.Fatalf("DeleteChannelLoops = %d %v, want %d", n, err, ChannelLoopsMax)
		}
	})
}

// TestChannelLoopCRUD: the list is SetAt order, ChannelLoopsOn drops paused
// loops; a pause zeroes the due times and disarms the state rows' idle
// counts, a new prompt resets the hour counters of the loop and its state
// rows (9.7); the deletes answer what they did and the state rows go too.
func TestChannelLoopCRUD(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		task, post := uuid4(), uuid4()
		every := chLoopOf(f.ch, LoopEveryNMinutes)
		every.Prompt = "  every  "
		a := f.add(every)
		if a.Prompt != "every" || !a.NextDueAt.Equal(f.t0.Add(30*time.Minute)) || !a.DailyDueAt.IsZero() {
			t.Fatalf("add: %+v", a)
		}
		idle := f.add(ChannelLoop{Prompt: "idle", Triggers: []string{LoopNoReplyAfterHuman}, IdleMin: 10, SetBy: "HUM-1", SetAt: f.t0.Add(time.Second)})
		if n, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, task, post, f.t0); err != nil || n != 1 {
			t.Fatalf("arm: %d %v", n, err)
		}
		if _, _, out, err := f.ls.CountChannelLoopFire(f.ctx, f.tn, idle.LoopID, task, f.t0, ChannelLoopCaps{}); err != nil || out != ChannelFireOK {
			t.Fatalf("fire: %q %v", out, err)
		}
		paused := TopicLoopPaused
		p, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, idle.LoopID, TopicLoopEdit{State: &paused, By: "HUM-2", At: f.t0})
		if err != nil || p.State != TopicLoopPaused || p.SetBy != "HUM-1" || p.FiresInHour != 1 {
			t.Fatalf("pause: %+v %v", p, err)
		}
		sts, err := f.ls.ChannelLoopStates(f.ctx, f.tn, task, []string{idle.LoopID})
		if err != nil || len(sts) != 1 || !sts[0].IdleDueAt.IsZero() || sts[0].IdlePost != "" || sts[0].FiresInHour != 1 {
			t.Fatalf("state after pause: %+v %v", sts, err)
		}
		prompt := "new"
		if p, err = f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, idle.LoopID, TopicLoopEdit{Prompt: &prompt, By: "HUM-2", At: f.t0.Add(time.Minute)}); err != nil ||
			p.FiresInHour != 0 || !p.HourStart.IsZero() || p.FiresTotal != 1 || p.SetBy != "HUM-2" {
			t.Fatalf("new prompt: %+v %v", p, err)
		}
		if sts, _ = f.ls.ChannelLoopStates(f.ctx, f.tn, task, nil); len(sts) != 1 || sts[0].FiresInHour != 0 || sts[0].FiresTotal != 1 {
			t.Fatalf("state after a new prompt: %+v", sts)
		}
		f.crudReads(a, idle)
		f.crudDeletes(a, idle, task)
	})
}

// crudReads checks the two lists and the edit refusals of TestChannelLoopCRUD.
func (f *chLoopFix) crudReads(a, idle ChannelLoop) {
	t := f.t
	t.Helper()
	all, err := f.ls.ChannelLoops(f.ctx, f.tn, f.ch)
	if err != nil || len(all) != 2 || all[0].LoopID != a.LoopID || all[1].LoopID != idle.LoopID {
		t.Fatalf("list: %+v %v", all, err)
	}
	on, err := f.ls.ChannelLoopsOn(f.ctx, f.tn, f.ch)
	if err != nil || len(on) != 1 || on[0].LoopID != a.LoopID {
		t.Fatalf("on: %+v %v", on, err)
	}
	from := "09:00"
	if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, a.LoopID, TopicLoopEdit{WindowFrom: &from, By: "HUM-1"}); !errors.Is(err, ErrBadTopicLoop) {
		t.Errorf("a work window: %v, want ErrBadTopicLoop", err)
	}
	if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, "other", a.LoopID, TopicLoopEdit{By: "HUM-1"}); !errors.Is(err, ErrNotFound) {
		t.Errorf("edit on another channel: %v, want ErrNotFound", err)
	}
	if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, uuid4(), TopicLoopEdit{By: "HUM-1"}); !errors.Is(err, ErrNotFound) {
		t.Errorf("edit a missing loop: %v, want ErrNotFound", err)
	}
}

// crudDeletes checks the deletes of TestChannelLoopCRUD.
func (f *chLoopFix) crudDeletes(a, idle ChannelLoop, task string) {
	t := f.t
	t.Helper()
	if ok, err := f.ls.DeleteChannelLoop(f.ctx, f.tn, "other", a.LoopID); err != nil || ok {
		t.Fatalf("delete on another channel: %v %v", ok, err)
	}
	if ok, err := f.ls.DeleteChannelLoop(f.ctx, f.tn, f.ch, idle.LoopID); err != nil || !ok {
		t.Fatalf("delete: %v %v", ok, err)
	}
	if sts, err := f.ls.ChannelLoopStates(f.ctx, f.tn, task, nil); err != nil || len(sts) != 0 {
		t.Fatalf("state rows after the delete: %+v %v", sts, err)
	}
	if ok, err := f.ls.DeleteChannelLoop(f.ctx, f.tn, f.ch, idle.LoopID); err != nil || ok {
		t.Fatalf("second delete: %v %v", ok, err)
	}
	if err := f.ls.SetChannelLoopAwaiting(f.ctx, f.tn, idle.LoopID, task, "c-1", f.t0); !errors.Is(err, ErrNotFound) {
		t.Fatalf("await a deleted loop: %v, want ErrNotFound", err)
	}
}

// TestChannelLoopAwaiting: the awaited agent is per (loop, topic) (Q10 A):
// one topic's wait leaves the other's empty; "" clears it; the topic's
// state rows go with DeleteChannelLoopTopicState.
func TestChannelLoopAwaiting(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		l := f.add(chLoopOf(f.ch, LoopAfterAgentReply))
		t1, t2 := uuid4(), uuid4()
		until := f.t0.Add(30 * time.Minute)
		if err := f.ls.SetChannelLoopAwaiting(f.ctx, f.tn, l.LoopID, t1, "c-1", until); err != nil {
			t.Fatal(err)
		}
		if err := f.ls.SetChannelLoopAwaiting(f.ctx, f.tn, l.LoopID, t1, strings.Repeat("c", 65), until); !errors.Is(err, ErrBadTopicLoop) {
			t.Fatalf("agent over 64: %v", err)
		}
		st, err := f.ls.ChannelLoopStates(f.ctx, f.tn, t1, nil)
		if err != nil || len(st) != 1 || st[0].Awaiting != "c-1" || !st[0].AwaitUntil.Equal(until) || st[0].TaskID != t1 {
			t.Fatalf("t1: %+v %v", st, err)
		}
		if st, err = f.ls.ChannelLoopStates(f.ctx, f.tn, t2, nil); err != nil || len(st) != 0 {
			t.Fatalf("t2: %+v %v", st, err)
		}
		if err := f.ls.SetChannelLoopAwaiting(f.ctx, f.tn, l.LoopID, t1, "", until); err != nil {
			t.Fatal(err)
		}
		if st, _ = f.ls.ChannelLoopStates(f.ctx, f.tn, t1, []string{l.LoopID, uuid4()}); len(st) != 1 || st[0].Awaiting != "" || !st[0].AwaitUntil.IsZero() {
			t.Fatalf("cleared: %+v", st)
		}
		if n, err := f.ls.DeleteChannelLoopTopicState(f.ctx, f.tn, t1); err != nil || n != 1 {
			t.Fatalf("DeleteChannelLoopTopicState = %d %v", n, err)
		}
		if loops, _ := f.ls.ChannelLoops(f.ctx, f.tn, f.ch); len(loops) != 1 {
			t.Fatalf("the loop stays: %+v", loops)
		}
	})
}

// fire counts one fire of loopID on task at at with the default caps.
func (f *chLoopFix) fire(loopID, task string, at time.Time) string {
	f.t.Helper()
	_, _, out, err := f.ls.CountChannelLoopFire(f.ctx, f.tn, loopID, task, at, ChannelLoopCaps{})
	if err != nil {
		f.t.Fatal(err)
	}
	return out
}

// TestChannelLoopTopicAndLoopCap: 12 fires on one topic, then topic_cap
// there while another topic still fires; 60 across the loop's topics, then
// loop_cap; a refusal counts nothing; an hour later both counters roll over.
func TestChannelLoopTopicAndLoopCap(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		l := f.add(chLoopOf(f.ch, LoopAfterAgentReply))
		tasks := make([]string, 6)
		for i := range tasks {
			tasks[i] = uuid4()
		}
		at := f.t0
		for i := 0; i < TopicLoopCapDefault; i++ {
			if out := f.fire(l.LoopID, tasks[0], at); out != ChannelFireOK {
				t.Fatalf("fire %d on t0: %q", i+1, out)
			}
		}
		if out := f.fire(l.LoopID, tasks[0], at); out != ChannelFireTopicCap {
			t.Fatalf("fire 13 on t0: %q, want topic_cap", out)
		}
		for _, task := range tasks[1:] { // 12 + 4*12 = 60, then the fifth topic's first is refused
			for i := 0; i < TopicLoopCapDefault && task != tasks[5]; i++ {
				if out := f.fire(l.LoopID, task, at); out != ChannelFireOK {
					t.Fatalf("fire on %s: %q", task, out)
				}
			}
		}
		got, st, out, err := f.ls.CountChannelLoopFire(f.ctx, f.tn, l.LoopID, tasks[5], at, ChannelLoopCaps{})
		if err != nil || out != ChannelFireLoopCap || got.FiresInHour != ChannelLoopCapDefault || st.FiresInHour != 0 {
			t.Fatalf("fire 61: %q %+v %+v %v, want loop_cap and nothing counted", out, got, st, err)
		}
		if sts, _ := f.ls.ChannelLoopStates(f.ctx, f.tn, tasks[5], nil); len(sts) != 0 {
			t.Fatalf("a refused fire made a state row: %+v", sts)
		}
		later := at.Add(time.Hour)
		got, st, out, err = f.ls.CountChannelLoopFire(f.ctx, f.tn, l.LoopID, tasks[0], later, ChannelLoopCaps{})
		if err != nil || out != ChannelFireOK || got.FiresInHour != 1 || !got.HourStart.Equal(later) || st.FiresInHour != 1 ||
			got.FiresTotal != ChannelLoopCapDefault+1 || st.FiresTotal != TopicLoopCapDefault+1 {
			t.Fatalf("an hour later: %q %+v %+v %v", out, got, st, err)
		}
	})
}

// TestChannelLoopChannelCap: three loops on one channel share the 120/h
// channel total (9.6): loops A and B reach 60 each, so C's first fire is
// channel_cap and counts nothing; once A's hour is over (B's is not), C
// fires again until the total is back at 120. Red control (b): drop the
// channel-sum check in channelLoopFireIn and C's fire 121 is counted.
func TestChannelLoopChannelCap(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		a, b, c := f.add(chLoopOf(f.ch, LoopAfterAgentReply)), f.add(chLoopOf(f.ch, LoopAfterHumanReply)), f.add(chLoopOf(f.ch, LoopBlockerPosted))
		f.fillLoop(a.LoopID, f.t0)
		f.fillLoop(b.LoopID, f.t0.Add(30*time.Minute))
		at := f.t0.Add(31 * time.Minute)
		got, st, out, err := f.ls.CountChannelLoopFire(f.ctx, f.tn, c.LoopID, uuid4(), at, ChannelLoopCaps{})
		if err != nil || out != ChannelFireChannelCap || got.FiresInHour != 0 || st.FiresInHour != 0 {
			t.Fatalf("fire 121 on the channel: %q %+v %+v %v, want channel_cap", out, got, st, err)
		}
		if out := f.fire(a.LoopID, uuid4(), at); out != ChannelFireLoopCap {
			t.Fatalf("A at 60: %q, want loop_cap", out)
		}
		rolled := f.t0.Add(time.Hour) // A's hour is over, B's runs to t0+90m: 60 of 120 used
		n := 0
		for out := ChannelFireOK; out == ChannelFireOK; n++ {
			out = f.fire(c.LoopID, uuid4(), rolled)
			if out != ChannelFireOK && out != ChannelFireLoopCap {
				t.Fatalf("C after the roll: %q", out)
			}
		}
		if n-1 != ChannelLoopCapDefault {
			t.Fatalf("C fired %d after A rolled, want %d (its own 60/h)", n-1, ChannelLoopCapDefault)
		}
		if out := f.fire(a.LoopID, uuid4(), rolled); out != ChannelFireChannelCap {
			t.Fatalf("A with B 60 + C 60 in the hour: %q, want channel_cap", out)
		}
	})
}

// fillLoop fires loopID 60 times at at, 12 a topic, all OK.
func (f *chLoopFix) fillLoop(loopID string, at time.Time) {
	f.t.Helper()
	for i := 0; i < ChannelLoopCapDefault/TopicLoopCapDefault; i++ {
		task := uuid4()
		for j := 0; j < TopicLoopCapDefault; j++ {
			if out := f.fire(loopID, task, at); out != ChannelFireOK {
				f.t.Fatalf("fill %s: fire %d: %q", loopID, i*TopicLoopCapDefault+j+1, out)
			}
		}
	}
}

// TestChannelLoopFireConcurrent: fires from many goroutines (on Postgres:
// many connections) on three loops of one channel never pass any cap: the
// channel counts exactly 120, no loop over 60, no topic over 12.
func TestChannelLoopFireConcurrent(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		loops := []ChannelLoop{f.add(chLoopOf(f.ch, LoopAfterAgentReply)), f.add(chLoopOf(f.ch, LoopAfterHumanReply)),
			f.add(chLoopOf(f.ch, LoopBlockerPosted))}
		tasks := make([]string, 20)
		for i := range tasks {
			tasks[i] = uuid4()
		}
		var mu sync.Mutex
		ok := map[string]int{}
		var wg sync.WaitGroup
		for w := 0; w < 8; w++ {
			wg.Add(1)
			go func(w int) {
				defer wg.Done()
				for i := 0; i < 40; i++ {
					l, task := loops[(w+i)%3], tasks[(w*7+i)%len(tasks)]
					_, _, out, err := f.ls.CountChannelLoopFire(f.ctx, f.tn, l.LoopID, task, f.t0, ChannelLoopCaps{})
					mu.Lock()
					ok[out]++
					ok[l.LoopID+"/"+task] += map[bool]int{true: 1}[out == ChannelFireOK && err == nil]
					mu.Unlock()
				}
			}(w)
		}
		wg.Wait()
		if ok[ChannelFireOK] != ChannelLoopTotalCapDefault {
			t.Fatalf("counted %d of 320 tries, want exactly %d: %v", ok[ChannelFireOK], ChannelLoopTotalCapDefault, ok)
		}
		f.checkConcurrentCaps(loops, tasks, ok)
	})
}

// checkConcurrentCaps holds each loop at <= 60 and each topic at <= 12.
func (f *chLoopFix) checkConcurrentCaps(loops []ChannelLoop, tasks []string, ok map[string]int) {
	f.t.Helper()
	got, err := f.ls.ChannelLoops(f.ctx, f.tn, f.ch)
	if err != nil {
		f.t.Fatal(err)
	}
	sum := 0
	for _, l := range got {
		sum += l.FiresInHour
		if l.FiresInHour > ChannelLoopCapDefault {
			f.t.Errorf("loop %s counted %d", l.LoopID, l.FiresInHour)
		}
	}
	for _, l := range loops {
		for _, task := range tasks {
			if n := ok[l.LoopID+"/"+task]; n > TopicLoopCapDefault {
				f.t.Errorf("topic %s of loop %s fired %d", task, l.LoopID, n)
			}
		}
	}
	if sum != ChannelLoopTotalCapDefault {
		f.t.Fatalf("stored sum %d, want %d", sum, ChannelLoopTotalCapDefault)
	}
}

// claimOf is the claim at at, only f's tenant's loops (on Postgres the
// claim serves every workspace of the test database).
func (f *chLoopFix) claimOf(at time.Time) []ChannelLoop {
	f.t.Helper()
	got, err := f.ls.ClaimDueChannelLoops(f.ctx, at, 10000)
	if err != nil {
		f.t.Fatal(err)
	}
	var out []ChannelLoop
	for _, l := range got {
		if l.TenantID == f.tn {
			out = append(out, l)
		}
	}
	return out
}

// TestChannelLoopClaimDue: a due every_n_minutes loop is claimed once with
// Due and the pre-move DueAt, its next_due_at moved from the claim's at; a
// paused loop and a loop of an archived channel (kept by ArchiveChannel)
// are not claimed. Red control (a): drop channelLoopNotArchived from
// ClaimDueChannelLoops and the archived channel's loop is claimed.
func TestChannelLoopClaimDue(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		gone := f.ch + "-arch"
		f.channel(gone)
		n5 := chLoopOf(f.ch, LoopEveryNMinutes)
		n5.IntervalMin = 5
		a := f.add(n5)
		p := f.add(n5)
		paused := TopicLoopPaused
		if _, err := f.ls.EditChannelLoop(f.ctx, f.tn, f.ch, p.LoopID, TopicLoopEdit{State: &paused, By: "HUM-1", At: f.t0}); err != nil {
			t.Fatal(err)
		}
		n5.ChannelID = gone
		arch := f.add(n5)
		if _, err := f.s.ArchiveChannel(f.ctx, f.tn, gone, "HUM-1", f.t0); err != nil {
			t.Fatal(err)
		}
		if kept, err := f.ls.ChannelLoops(f.ctx, f.tn, gone); err != nil || len(kept) != 1 || kept[0].LoopID != arch.LoopID {
			t.Fatalf("archive keeps the loops: %+v %v", kept, err)
		}
		if on, err := f.ls.ChannelLoopsOn(f.ctx, f.tn, gone); err != nil || len(on) != 0 {
			t.Fatalf("ChannelLoopsOn of an archived channel: %+v %v", on, err)
		}
		if out := f.fire(arch.LoopID, uuid4(), f.t0); out != ChannelFireInactive {
			t.Fatalf("fire on an archived channel: %q, want inactive", out)
		}
		if got := f.claimOf(f.t0.Add(4 * time.Minute)); len(got) != 0 {
			t.Fatalf("claim before due: %+v", got)
		}
		at := f.t0.Add(6 * time.Minute)
		got := f.claimOf(at)
		if len(got) != 1 || got[0].LoopID != a.LoopID {
			t.Fatalf("claim: %d loops %+v, want only %s (not the paused one, not the archived channel's %s)", len(got), got, a.LoopID, arch.LoopID)
		}
		c := got[0]
		if len(c.Due) != 1 || c.Due[0] != LoopEveryNMinutes || !c.DueAt.Equal(f.t0.Add(5*time.Minute)) || !c.NextDueAt.Equal(at.Add(5*time.Minute)) {
			t.Fatalf("claimed row: Due %v DueAt %v NextDueAt %v", c.Due, c.DueAt, c.NextDueAt)
		}
		if again := f.claimOf(at); len(again) != 0 {
			t.Fatalf("a second claim at the same time: %+v", again)
		}
		ls, _ := f.ls.ChannelLoops(f.ctx, f.tn, f.ch)
		if l, ok := channelLoopByID(ls, a.LoopID); !ok || !l.NextDueAt.Equal(at.Add(5*time.Minute)) || len(l.Due) != 0 {
			t.Fatalf("stored after the claim: %+v", l)
		}
	})
}

// TestChannelLoopClaimDailyDST: a daily_at loop in Europe/Helsinki claimed
// on the day before the spring change moves to 09:00 local the next day,
// one hour earlier in UTC (EET 07:00Z -> EEST 06:00Z).
func TestChannelLoopClaimDailyDST(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		d := chLoopOf(f.ch, LoopDailyAt)
		d.DailyTZ, d.SetAt = "Europe/Helsinki", time.Date(2026, 3, 27, 8, 0, 0, 0, time.UTC)
		l := f.add(d)
		due := time.Date(2026, 3, 28, 7, 0, 0, 0, time.UTC)
		if !l.DailyDueAt.Equal(due) || !l.NextDueAt.IsZero() {
			t.Fatalf("add: DailyDueAt %v, want %v", l.DailyDueAt, due)
		}
		got := f.claimOf(due.Add(30 * time.Second))
		if len(got) != 1 || len(got[0].Due) != 1 || got[0].Due[0] != LoopDailyAt || !got[0].DueAt.Equal(due) {
			t.Fatalf("claim: %+v", got)
		}
		if want := time.Date(2026, 3, 29, 6, 0, 0, 0, time.UTC); !got[0].DailyDueAt.Equal(want) {
			t.Fatalf("after the claim DailyDueAt %v, want %v (09:00 EEST)", got[0].DailyDueAt, want)
		}
	})
}

// idlesOf is the idle claim at at, only f's tenant's.
func (f *chLoopFix) idlesOf(at time.Time) []ChannelLoopIdleDue {
	f.t.Helper()
	got, err := f.ls.ClaimDueChannelLoopIdles(f.ctx, at, 10000)
	if err != nil {
		f.t.Fatal(err)
	}
	var out []ChannelLoopIdleDue
	for _, d := range got {
		if d.Loop.TenantID == f.tn {
			out = append(out, d)
		}
	}
	return out
}

// TestChannelLoopIdle: a human post arms each topic on its own; an agent
// reply clears only its topic; the due count is claimed once, with the
// arming post, and cleared; an archived channel's armed count is not claimed.
func TestChannelLoopIdle(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		l := f.add(ChannelLoop{Prompt: "nudge", Triggers: []string{LoopNoReplyAfterHuman}, IdleMin: 10, SetBy: "HUM-1"})
		f.add(chLoopOf(f.ch, LoopAfterAgentReply)) // no idle trigger: never armed
		t1, t2, p1, p2 := uuid4(), uuid4(), uuid4(), uuid4()
		for task, post := range map[string]string{t1: p1, t2: p2} {
			if n, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, task, post, f.t0); err != nil || n != 1 {
				t.Fatalf("arm %s: %d %v", task, n, err)
			}
		}
		if _, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, t1, "not-a-uuid", f.t0); !errors.Is(err, ErrBadTopicLoop) {
			t.Fatalf("arm with a bad post: %v", err)
		}
		if n, err := f.ls.ClearChannelLoopIdle(f.ctx, f.tn, t2); err != nil || n != 1 {
			t.Fatalf("clear t2: %d %v", n, err)
		}
		if got := f.idlesOf(f.t0.Add(9 * time.Minute)); len(got) != 0 {
			t.Fatalf("claim before due: %+v", got)
		}
		got := f.idlesOf(f.t0.Add(10 * time.Minute))
		if len(got) != 1 || got[0].TaskID != t1 || got[0].IdlePost != p1 || got[0].Loop.LoopID != l.LoopID ||
			len(got[0].Loop.Due) != 1 || got[0].Loop.Due[0] != LoopNoReplyAfterHuman {
			t.Fatalf("idle claim: %+v", got)
		}
		if again := f.idlesOf(f.t0.Add(time.Hour)); len(again) != 0 {
			t.Fatalf("a second idle claim: %+v", again)
		}
		if _, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, t1, p1, f.t0); err != nil {
			t.Fatal(err)
		}
		if _, err := f.s.ArchiveChannel(f.ctx, f.tn, f.ch, "HUM-1", f.t0); err != nil {
			t.Fatal(err)
		}
		if got := f.idlesOf(f.t0.Add(time.Hour)); len(got) != 0 {
			t.Fatalf("idle claim on an archived channel: %+v", got)
		}
		if n, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, t2, p2, f.t0); err != nil || n != 0 {
			t.Fatalf("arm on an archived channel: %d %v, want 0", n, err)
		}
	})
}

// TestChannelLoopUnarchive: a loop that came due while its channel was
// archived fires no missed tick on unarchive: next_due_at and daily_due_at
// are counted from now, and the stale idle count is cleared (9.5).
func TestChannelLoopUnarchive(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		old := f.t0.Add(-48 * time.Hour)
		n5 := chLoopOf(f.ch, LoopEveryNMinutes)
		n5.IntervalMin, n5.SetAt = 5, old
		every := f.add(n5)
		daily := chLoopOf(f.ch, LoopDailyAt)
		daily.SetAt = old
		f.add(daily)
		idle := f.add(ChannelLoop{Prompt: "nudge", Triggers: []string{LoopNoReplyAfterHuman}, IdleMin: 5, SetBy: "HUM-1", SetAt: old})
		task := uuid4()
		if _, err := f.ls.ArmChannelLoopIdle(f.ctx, f.tn, f.ch, task, uuid4(), old); err != nil {
			t.Fatal(err)
		}
		if _, err := f.s.ArchiveChannel(f.ctx, f.tn, f.ch, "HUM-1", old); err != nil {
			t.Fatal(err)
		}
		before := time.Now().UTC().Truncate(time.Microsecond)
		if _, err := f.s.UnarchiveChannel(f.ctx, f.tn, f.ch, "HUM-1"); err != nil {
			t.Fatal(err)
		}
		loops, err := f.ls.ChannelLoops(f.ctx, f.tn, f.ch)
		if err != nil || len(loops) != 3 {
			t.Fatalf("loops after unarchive: %+v %v", loops, err)
		}
		for _, l := range loops {
			switch {
			case l.LoopID == every.LoopID && l.NextDueAt.Before(before.Add(5*time.Minute)):
				t.Errorf("every_n_minutes NextDueAt %v, want >= %v", l.NextDueAt, before.Add(5*time.Minute))
			case l.Has(LoopDailyAt) && !l.DailyDueAt.After(before):
				t.Errorf("daily_at DailyDueAt %v, want after %v", l.DailyDueAt, before)
			}
		}
		if got := f.claimOf(before); len(got) != 0 {
			t.Fatalf("a missed tick fired after unarchive: %+v", got)
		}
		sts, err := f.ls.ChannelLoopStates(f.ctx, f.tn, task, []string{idle.LoopID})
		if err != nil || len(sts) != 1 || !sts[0].IdleDueAt.IsZero() || sts[0].IdlePost != "" {
			t.Fatalf("idle after unarchive: %+v %v", sts, err)
		}
	})
}

// TestChannelOpenTopics: the open topics of a channel, newest first,
// keyset pages with no recency cutoff; an archived card, the lobby
// container and a topic whose canonical channel is another (it has rows in
// both) are left out.
func TestChannelOpenTopics(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		other := f.ch + "-o"
		f.channel(other)
		base := f.t0.Add(-400 * 24 * time.Hour) // over a year old: no recency cutoff
		open := make([]string, 5)
		for i := range open {
			open[i] = uuid4()
			f.post(open[i], f.ch, base.Add(time.Duration(i)*time.Hour), true)
		}
		f.post(open[0], f.ch, base.Add(10*time.Hour), false) // a reply makes open[0] the newest
		archived, lobby, foreign := uuid4(), uuid4(), uuid4()
		f.post(archived, f.ch, base.Add(20*time.Hour), true)
		if _, err := f.s.SetArchived(f.ctx, f.tn, archived, "HUM-1", base.Add(21*time.Hour), true); err != nil {
			t.Fatal(err)
		}
		f.post(lobby, f.ch, base.Add(22*time.Hour), true)
		f.post(foreign, other, base.Add(23*time.Hour), true) // opened in other ...
		f.post(foreign, f.ch, base.Add(24*time.Hour), false) // ... a row in f.ch too
		want := []string{open[0], open[4], open[3], open[2], open[1]}
		var got []string
		var cur ChannelOpenTopic
		for page := 0; page < 4; page++ {
			ts, err := f.ls.ChannelOpenTopics(f.ctx, f.tn, f.ch, lobby, cur.LastAt, cur.TaskID, 2)
			if err != nil {
				t.Fatal(err)
			}
			for _, x := range ts {
				got = append(got, x.TaskID)
			}
			if len(ts) < 2 {
				break
			}
			cur = ts[len(ts)-1]
		}
		if strings.Join(got, ",") != strings.Join(want, ",") {
			t.Fatalf("open topics %v, want %v", got, want)
		}
		if ts, err := f.ls.ChannelOpenTopics(f.ctx, f.tn, other, "", time.Time{}, "", 0); err != nil || len(ts) != 1 || ts[0].TaskID != foreign {
			t.Fatalf("the other channel: %+v %v, want only %s", ts, err, foreign)
		}
	})
}

// TestChannelLoopDeleteChannelCascades: DeleteChannel removes the
// channel's loops and their state rows (the rdb 0338 FK cascade).
func TestChannelLoopDeleteChannelCascades(t *testing.T) {
	eachDriver(t, func(t *testing.T, s Store) {
		f := newChLoopFix(t, s)
		l := f.add(chLoopOf(f.ch, LoopAfterAgentReply))
		task := uuid4()
		if out := f.fire(l.LoopID, task, f.t0); out != ChannelFireOK {
			t.Fatalf("fire: %q", out)
		}
		if _, err := f.s.DeleteChannel(f.ctx, f.tn, f.ch, "HUM-1", f.t0); err != nil {
			t.Fatal(err)
		}
		if loops, err := f.ls.ChannelLoops(f.ctx, f.tn, f.ch); err != nil || len(loops) != 0 {
			t.Fatalf("loops after the delete: %+v %v", loops, err)
		}
		if sts, err := f.ls.ChannelLoopStates(f.ctx, f.tn, task, nil); err != nil || len(sts) != 0 {
			t.Fatalf("state rows after the delete: %+v %v", sts, err)
		}
		if has, err := f.ls.TenantHasChannelLoops(f.ctx, f.tn); err != nil || has {
			t.Fatalf("TenantHasChannelLoops after the delete: %v %v", has, err)
		}
	})
}
