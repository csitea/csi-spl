package store

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// SPL-8996 (spec 206): a queued land, rebase or takeover row that an After:
// row waits on ranks at its waiters' best priority. The counting case: a P3
// rebase row that blocks a P2 row is placed before an unrelated P3 row that
// has waited longer.
//
// RED CONTROL (seen 2026-12-22): askFillPriorities without its
// askInheritPriorities call -> "rebase position 3, want before unrelated
// (position 2)"; restored, green.
func TestAskInheritCountingRebaseBeforeUnrelated(t *testing.T) {
	t0 := time.Date(2026, 12, 22, 9, 0, 0, 0, time.UTC)
	row := func(id, place, disc, hold string, at int) FleetAsk {
		return FleetAsk{AskID: id, Role: "orch", State: "queued", Class: "bug", Placement: place, Discussion: disc,
			HoldReason: hold, EnqueuedAt: t0.Add(time.Duration(at) * time.Minute)}
	}
	as := []FleetAsk{
		row("u3", "claude:c003-unrelated-fix", "d3", "", 0),
		row("w2", "claude:triage-spl-8971-build", "d2", "on sat: held: waiting on SPL-8919: not landed on origin/master", 1),
		row("b3", "claude:c003-spl8919-r3-rebase", "d3", "", 2),
	}
	prio := map[string]TopicPriority{"d2": {Priority: 2, SetAt: t0}, "d3": {Priority: 3, SetAt: t0}}
	askFillPriorities(as, prio)
	askPositions(as)
	u, w, b := as[0], as[1], as[2]
	if b.Position >= u.Position {
		t.Fatalf("rebase position %d, want before unrelated (position %d)", b.Position, u.Position)
	}
	if b.Priority != 2 || b.PrioritySource != AskPrioInherited+"w2" {
		t.Fatalf("rebase priority %d source %s, want 2 inherited:w2", b.Priority, b.PrioritySource)
	}
	if b.Blocks != 1 || u.Blocks != 0 || w.Blocks != 0 {
		t.Fatalf("blocks rebase %d unrelated %d waiter %d, want 1 0 0", b.Blocks, u.Blocks, w.Blocks)
	}
	if u.Priority != 3 || u.PrioritySource != AskPrioDiscussion {
		t.Fatalf("unrelated row changed: %d %s", u.Priority, u.PrioritySource)
	}
}

// The forms of the target and what never inherits.
func TestAskInheritPriorities(t *testing.T) {
	q := func(id, place string, prio int, hold string) FleetAsk {
		return FleetAsk{AskID: id, Role: "orch", State: "queued", Placement: place, Priority: prio, PrioritySource: AskPrioDiscussion, HoldReason: hold}
	}
	cases := []struct {
		name   string
		rows   []FleetAsk
		want   int // the last row's priority
		blocks int // the last row's Blocks
	}{
		{"by slug", []FleetAsk{q("w", "claude:x", 2, "held: waiting on c003-spl1-land: review/c003-spl1-land not on origin/master (2 commits missing)"),
			q("b", "claude:c003-spl1-land", 4, "")}, 2, 1},
		{"by slug (key)", []FleetAsk{q("w", "claude:x", 2, "held: waiting on c003-y-takeover-r2 (SPL-5): a shared-issue row"),
			q("b", "claude:c003-y-takeover-r2", 5, "")}, 2, 1},
		{"by issue key", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-7: not landed on origin/master"),
			{AskID: "b", Role: "orch", State: "queued", Placement: "claude:hand-box-a-reland", IssueKey: "SPL-7", Priority: 3}}, 2, 1},
		{"best of two waiters", []FleetAsk{q("w4", "claude:x", 4, "held: waiting on SPL-9: not landed"), q("w2", "claude:y", 2, "held: waiting on SPL-9: not landed"),
			q("b", "claude:c003-spl9-land", 5, "")}, 2, 2},
		{"never above 2", []FleetAsk{q("w", "claude:x", 1, "held: waiting on SPL-9: not landed"), q("b", "claude:c003-spl9-land", 3, "")}, 2, 1},
		{"own better stays", []FleetAsk{q("w", "claude:x", 3, "held: waiting on SPL-9: not landed"), q("b", "claude:c003-spl9-land", 2, "")}, 2, 1},
		{"a feature row inherits nothing", []FleetAsk{q("w", "claude:x", 2, "held: waiting on c003-lander-disc: not landed"), q("b", "claude:c003-lander-disc", 3, "")}, 3, 0},
		{"another key", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-91: not landed"), q("b", "claude:c003-spl9-land", 3, "")}, 3, 0},
		{"no After: hold", []FleetAsk{q("w", "claude:x", 2, "PRIO-01 first: priority-1 row(s) not started"), q("b", "claude:c003-spl9-land", 3, "")}, 3, 0},
		{"waiter not queued", []FleetAsk{{AskID: "w", Role: "orch", State: "acked", Priority: 2, HoldReason: "held: waiting on SPL-9: not landed"},
			q("b", "claude:c003-spl9-land", 3, "")}, 3, 0},
		{"another role", []FleetAsk{{AskID: "w", Role: "od", State: "queued", Priority: 2, HoldReason: "held: waiting on SPL-9: not landed"},
			q("b", "claude:c003-spl9-land", 3, "")}, 3, 0},
		{"a chain passes it on", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-2: not landed"),
			q("m", "claude:c003-spl2-rebase", 4, "held: waiting on SPL-1: not landed"), q("b", "claude:c003-spl1-land", 5, "")}, 2, 1},
		// SPL-9148: a review seat inherits too
		{"a -reviewer seat by key", []FleetAsk{q("w", "claude:triage-spl-8206-build", 2, "held: waiting on SPL-8205: not landed on origin/master"),
			q("b", "agy:c003-spl8205-reviewer", 3, "")}, 2, 1},
		{"a -tests-r7 seat by key", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-8205: not landed"), q("b", "grok:c003-spl8205-tests-r7", 3, "")}, 2, 1},
		{"a -delta-r7 seat by key", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-8205: not landed"), q("b", "agy:c003-spl8205-delta-r7", 3, "")}, 2, 1},
		{"a panel seat by slug", []FleetAsk{q("w", "claude:x", 2, "held: waiting on c003-z-panel-seat-agy-2: not done"), q("b", "agy:c003-z-panel-seat-agy-2", 4, "")}, 2, 1},
		{"a review seat never above 2", []FleetAsk{q("w", "claude:x", 1, "held: waiting on SPL-8205: not landed"), q("b", "agy:c003-spl8205-reviewer", 3, "")}, 2, 1},
		{"an author row of the key inherits nothing", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-8205: not landed"), q("b", "claude:c003-spl8205-build", 3, "")}, 3, 0},
		{"an author row that names a reviewer inherits nothing", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-8205: not landed"), q("b", "claude:c003-spl8205-reviewer-human", 3, "")}, 3, 0},
		{"a panel-seat coding row inherits nothing", []FleetAsk{q("w", "claude:x", 2, "held: waiting on SPL-8205: not landed"), q("b", "claude:c003-spl8205-panel-seat-no-ui-swap", 3, "")}, 3, 0},
	}
	for _, c := range cases {
		askInheritPriorities(c.rows)
		b := c.rows[len(c.rows)-1]
		if b.Priority != c.want || b.Blocks != c.blocks {
			t.Errorf("%s: priority %d blocks %d (source %s), want %d %d", c.name, b.Priority, b.Blocks, b.PrioritySource, c.want, c.blocks)
		}
	}
}

// SPL-9148: the hub's review-seat slugs are the placer's (SPL-8926): the
// seatrow rule up to -panel-seat, then the panel seat's tail.
func TestAskReviewSlugMatchesPlacer(t *testing.T) {
	head, tail, ok := strings.Cut(askReviewSlugRe.String(), "-panel-seat")
	if !ok {
		t.Fatalf("askReviewSlugRe names no -panel-seat: %s", askReviewSlugRe)
	}
	for file, want := range map[string]string{
		"spl-spawn-place.func.sh": `def seatrow: rslug | test("` + head + `-panel-seat");`,
		"spl-lane-mix.func.sh":    `rx='-panel(-seat)?` + tail + `'`,
	} {
		raw, err := os.ReadFile(filepath.Join(repoRoot(t), "csi-spl-orc", "src", "bash", "run", file))
		if err != nil {
			t.Fatal(err)
		}
		if !strings.Contains(string(raw), want) {
			t.Errorf("%s has no %s: its review-seat slugs and askReviewSlugRe differ, change both", file, want)
		}
	}
}
