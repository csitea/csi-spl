package store

import (
	"context"
	"strings"
	"testing"
	"time"
)

// Spec 153 3.32 (SPL-6827): the close rule the Lanes tab's done stage reads,
// and the memory store's landed notes (Postgres: hub lanes_ended_test.go
// under SPOOL_TEST_PG_DSN).

func TestClosesIssue(t *testing.T) {
	for _, c := range []struct {
		kind, area string
		want       bool
	}{
		{"feat", "wui, SPL-12", true},
		{"refactor", "SPL-12", true},
		{"fix", "api, SPL-123", false}, // another key
		{"feat", "api, XSPL-12", false},
		{"test", "wui, SPL-12", false}, // not a closing type
		{"docs", "SPL-12", false},
	} {
		if got := ClosesIssue(ReleaseNote{Kind: c.kind, Area: c.area}, "SPL-12"); got != c.want {
			t.Errorf("%s(%s) closes SPL-12: %v, want %v", c.kind, c.area, got, c.want)
		}
	}
}

func TestMemoryLandedNotes(t *testing.T) {
	ctx, now := context.Background(), time.Now().UTC().Truncate(time.Second)
	m := NewMemory()
	note := func(hex, ws string, keys []string, ago time.Duration) ReleaseNote {
		return ReleaseNote{SHA: strings.Repeat(hex, 40), CommittedAt: now.Add(-ago), Kind: "feat", Area: "api", Subject: "feat(api): x",
			State: "ok", IssueTenant: ws, IssueKeys: keys}
	}
	batch := []ReleaseNote{
		note("a", "t1", []string{"SPL-1"}, time.Hour),
		note("b", "t1", []string{"SPL-2", "SPL-1"}, 2*time.Hour),
		note("c", "t1", []string{"SPL-1"}, 30*time.Hour), // before since
		note("d", "t2", []string{"SPL-1"}, time.Hour),    // another workspace's keys
		note("e", "t1", []string{"SPL-3"}, time.Hour),    // not asked
	}
	if err := m.PutReleaseNotes(ctx, "t1", "repo", batch, now); err != nil {
		t.Fatal(err)
	}
	got, err := m.LandedNotes(ctx, "t1", []string{"SPL-1", "SPL-2"}, now.Add(-24*time.Hour))
	if err != nil {
		t.Fatal(err)
	}
	shas := []string{}
	for _, n := range got {
		shas = append(shas, n.SHA[:1])
	}
	if strings.Join(shas, "") != "ab" {
		t.Errorf("landed notes %v, want [a b] (newest first)", shas)
	}
	if _, err := m.LandedNotes(ctx, "", []string{"SPL-1"}, now); err == nil {
		t.Error("no tenant: want an error")
	}
}
