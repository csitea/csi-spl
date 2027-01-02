package main

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/agentid"
)

// TestLanePutCarriesIssue: `spool lane --issue SPL-1` puts a row carrying
// issue_key (spec 153 3.4); without the flag the key is "" (CONTROL), and a
// key the hub would refuse is refused before anything is sent.
func TestLanePutCarriesIssue(t *testing.T) {
	h := newScriptHub(t, laneAnswer(map[string]string{"put": `{"fleet":"main","lanes":[]}`}), nil)
	cfg := hubCfg(t, h.URL)
	base := []string{"--fleet", "main", "--agent", "c-001", "--box", "box-a", "--topic", "5e7b15c9"}
	for _, c := range []struct {
		name string
		args []string
		want string
	}{
		{"with --issue", append(append([]string{}, base...), "--issue", "SPL-1"), "SPL-1"},
		{"control: no --issue", base, ""},
	} {
		rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, c.args) })
		if rc != 0 {
			t.Fatalf("%s: rc %d err %q", c.name, rc, errOut)
		}
		fr := h.Frames()
		last := fr[len(fr)-1]
		var row map[string]any
		if err := json.Unmarshal(last.Lane, &row); err != nil {
			t.Fatalf("%s: row %s (%v)", c.name, last.Lane, err)
		}
		if got, ok := row["issue_key"]; !ok || got != c.want || last.LaneOp != "put" {
			t.Errorf("%s: op %s issue_key %v (present %v), want %q", c.name, last.LaneOp, got, ok, c.want)
		}
	}
	n := len(h.Frames())
	bad := append(append([]string{}, base...), "--issue", "spl 1")
	rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, bad) })
	if rc != 1 || !strings.Contains(errOut, "issue_key must be an issue key") || len(h.Frames()) != n {
		t.Errorf("bad key: rc %d %q, %d frames sent, want rc 1 refused locally", rc, errOut, len(h.Frames())-n)
	}
}

// TestLaneRetiredIDDoneOnly (SPL-4962): past the spec 061 deadline `spool lane`
// sends a done write on a retired id as written; live stays refused before
// anything is sent (CONTROL).
func TestLaneRetiredIDDoneOnly(t *testing.T) {
	old := agentid.Now
	t.Cleanup(func() { agentid.Now = old })
	agentid.Now = func() time.Time { return agentid.LegacyUntil.Add(time.Second) }
	h := newScriptHub(t, laneAnswer(map[string]string{"put": `{"fleet":"main","lanes":[]}`}), nil)
	cfg := hubCfg(t, h.URL)
	base := []string{"--fleet", "main", "--agent", "CLE-100006", "--box", "box-a", "--topic", "unknown", "--issue", "unknown"}

	rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, append(append([]string{}, base...), "--state", "live")) })
	if rc != 1 || !strings.Contains(errOut, "CLE-100006 is retired as an id") || len(h.Frames()) != 0 {
		t.Fatalf("live: rc %d %q, %d frames, want rc 1 refused locally", rc, errOut, len(h.Frames()))
	}
	rc, _, errOut = capture(t, "", func() int { return cmdLane(cfg, append(append([]string{}, base...), "--state", "done")) })
	if rc != 0 {
		t.Fatalf("done: rc %d %q", rc, errOut)
	}
	fr := h.Frames()
	var row map[string]any
	if err := json.Unmarshal(fr[len(fr)-1].Lane, &row); err != nil {
		t.Fatal(err)
	}
	if row["agent_id"] != "CLE-100006" || row["state"] != "done" {
		t.Errorf("done row %v, want CLE-100006 done", row)
	}
}

// TestLaneListState (SPL-4630): `spool lane --fleet main --state live` lists
// with the lane {"state":"live"}, which the hub filters on; a list with no
// --state sends no state, so it reads every row (CONTROL: the write's
// default state live does not leak into the list). Every list asks for
// pages (SPL-9286: every row of a fleet was over the CLI's 1 MiB frame).
func TestLaneListState(t *testing.T) {
	h := newScriptHub(t, laneAnswer(map[string]string{"list": `{"fleet":"main","lanes":[]}`}), nil)
	cfg := hubCfg(t, h.URL)
	for _, c := range []struct {
		name string
		args []string
		want string
	}{
		{"--state live", []string{"--fleet", "main", "--state", "live"}, `{"page":true,"page_bytes":4194304,"state":"live"}`},
		{"--state done", []string{"--fleet", "main", "--state", "done"}, `{"page":true,"page_bytes":4194304,"state":"done"}`},
		{"control: no --state", []string{"--fleet", "main"}, `{"page":true,"page_bytes":4194304}`},
	} {
		rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, c.args) })
		if rc != 0 {
			t.Fatalf("%s: rc %d err %q", c.name, rc, errOut)
		}
		fr := h.Frames()
		if last := fr[len(fr)-1]; last.LaneOp != "list" || string(last.Lane) != c.want {
			t.Errorf("%s: op %s lane %s, want list %s", c.name, last.LaneOp, last.Lane, c.want)
		}
	}
}

// TestLaneTopics (perf round 24 row 01, SPL-7016): `spool lane --paused
// --topics a,b` sends ONE frame whose lane object holds "topics":["a","b"]
// (the script hub records it); --topic with --topics, and --topics with no
// id, are refused before anything is sent. RED CONTROL (parent 244fd010e4):
// the flag is unknown, rc 1.
func TestLaneTopics(t *testing.T) {
	h := newScriptHub(t, laneAnswer(map[string]string{"paused": `{"fleet":"main","lanes":[],"topics":[]}`}), nil)
	cfg := hubCfg(t, h.URL)
	rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, []string{"--fleet", "main", "--paused", "--topics", "a, b"}) })
	if rc != 0 || len(h.Frames()) != 1 {
		t.Fatalf("--topics: rc %d %q, %d frames, want rc 0 and one frame", rc, errOut, len(h.Frames()))
	}
	var row struct {
		Topics []string `json:"topics"`
		Topic  *string  `json:"topic"`
	}
	if f := h.Frames()[0]; f.LaneOp != "paused" || json.Unmarshal(f.Lane, &row) != nil || strings.Join(row.Topics, ",") != "a,b" || row.Topic != nil {
		t.Errorf("frame op %s lane %s, want paused {\"topics\":[\"a\",\"b\"]}", f.LaneOp, f.Lane)
	}
	for name, args := range map[string][]string{
		"--topic and --topics": {"--fleet", "main", "--paused", "--topic", "a", "--topics", "b"},
		"no id":                {"--fleet", "main", "--paused", "--topics", " , "},
		"no read":              {"--fleet", "main", "--topics", "a"},
	} {
		if rc, _, errOut := capture(t, "", func() int { return cmdLane(cfg, args) }); rc != 1 || len(h.Frames()) != 1 {
			t.Errorf("%s: rc %d %q, %d frames, want rc 1 refused locally", name, rc, errOut, len(h.Frames()))
		}
	}
}
