package action

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

// TestBriefPriority (SPL-8975): the first `Priority: N` line of a brief,
// N 1..5 with no digit after it (the form spl_lane_issue_enqueue reads); 0
// when the brief has none.
func TestBriefPriority(t *testing.T) {
	for _, c := range []struct {
		name, body string
		want       int
	}{
		{"header", "# Lane brief\n\nEpic: SPL-1\nPriority: 2\nIssue: SPL-2\n", 2},
		{"no line", "# Lane brief\n\nIssue: SPL-2\n", 0},
		{"no space", "Priority:4\n", 4},
		{"tab and a note", "Priority:\t1 (owner PRIO-01)\n", 1},
		{"crlf", "Priority: 5\r\n", 5},
		{"last line, no newline", "Issue: SPL-2\nPriority: 3", 3},
		{"two digits", "Priority: 12\n", 0},
		{"out of range", "Priority: 0\nPriority: 6\n", 0},
		{"a word", "Priority: high\n", 0},
		{"empty value", "Priority:\n", 0},
		{"indented", "  Priority: 2\n", 0},
		{"prefixed", "Ask-Priority: 2\n", 0},
		{"lower case", "priority: 2\n", 0},
		{"first match wins", "Priority: high\nPriority: 4\nPriority: 1\n", 4},
		{"quoted", "Priority: \"2\"\n", 0},
	} {
		t.Run(c.name, func(t *testing.T) {
			p := filepath.Join(t.TempDir(), "brief.md")
			if err := os.WriteFile(p, []byte(c.body), 0o600); err != nil {
				t.Fatal(err)
			}
			if got, err := briefPriority(p); err != nil || got != c.want {
				t.Fatalf("briefPriority(%q) = %d %v, want %d", c.body, got, err, c.want)
			}
		})
	}
	if _, err := briefPriority(filepath.Join(t.TempDir(), "missing.md")); err == nil {
		t.Fatal("a missing brief: no error")
	}
}

// TestAskBriefUploadPriority (SPL-8975): ask queue --brief sends the brief's
// Priority: as brief_priority; a brief with none sends no brief_priority, so
// the hub keeps the stored one.
func TestAskBriefUploadPriority(t *testing.T) {
	h := newBriefHub(t)
	cfg := hubCfg(t, &verbHub{url: h.url})
	ctx := context.Background()
	for i, body := range []string{"# Lane brief\n\nPriority: 2\nIssue: SPL-8975\n", "# Lane brief\n\nIssue: SPL-8975\n"} {
		brief := filepath.Join(t.TempDir(), "brief.md")
		if err := os.WriteFile(brief, []byte(body), 0o600); err != nil {
			t.Fatal(err)
		}
		if _, err := Ask(ctx, cfg, AskArgs{Fleet: "main", Op: "queue", AskID: askID, By: "c-003@sat", Reason: "QUEUE x",
			Class: "bug", BriefFile: brief}); err != nil {
			t.Fatalf("queue --brief %d: %v", i, err)
		}
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.frames) != 2 {
		t.Fatalf("frames %d, want 2", len(h.frames))
	}
	var with, without map[string]any
	json.Unmarshal(h.frames[0].Ask, &with)    //nolint:errcheck
	json.Unmarshal(h.frames[1].Ask, &without) //nolint:errcheck
	if with["brief_priority"] != float64(2) {
		t.Errorf("brief with Priority: 2 sent %v, want brief_priority 2", with)
	}
	if _, ok := without["brief_priority"]; ok {
		t.Errorf("brief with no Priority: sent brief_priority: %v", without)
	}
}
