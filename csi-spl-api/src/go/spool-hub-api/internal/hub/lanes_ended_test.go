package hub_test

import (
	"context"
	"net/http"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 153 3.32 (SPL-6827; owner HUM-10, t1 e3ea5f2a, msg 97314c6b: "...
// get done and result into features"): a lane that ended within the window
// is a row of GET /v1/operator/fleet-lanes after the queue, newest end
// first, at its furthest stage: feature (its landed commit is in a tag),
// done (on master, in no tag yet) or ended (no commit closes its issue).
// Memory, and Postgres under SPOOL_TEST_PG_DSN.
// RED CONTROL (base a9111a9a7): the route sends no ended row, so C170 and
// C171 find no c-9xx row; C173's ended=x answers 200.

// endedLane stores a lane row of agent that ended (state done) at at.
func endedLane(t *testing.T, r *fleetTokensRig, agent, issue string, at time.Time) {
	t.Helper()
	l := store.FleetLane{Fleet: "main", AgentID: agent, AgentBox: r.opBox.id, Scope: "scope of " + agent,
		Topic: store.LaneUnknown, IssueKey: issue, State: "done", Files: []string{}}
	if _, err := r.e.st.PutFleetLane(context.Background(), r.op, l, r.opBox.id, at); err != nil {
		t.Fatalf("ended lane %s: %v", agent, err)
	}
}

// landNote stores one master commit's release note of the operator
// workspace: sha (one hex digit, repeated), its subject's kind and scope,
// the keys its message cites, its version ("" = in no tag yet).
func landNote(t *testing.T, r *fleetTokensRig, hex, kind, area, version string, keys []string, at time.Time) string {
	t.Helper()
	rs, ok := r.e.st.(store.ReleaseNotes)
	if !ok {
		t.Skip("store without release notes")
	}
	sha := strings.Repeat(hex, 40)
	n := store.ReleaseNote{SHA: sha, Version: version, CommittedAt: at.UTC().Truncate(time.Second), Kind: kind, Area: area,
		Subject: kind + "(" + area + "): landed", State: "ok", IssueTenant: r.op, IssueKeys: keys}
	if err := rs.PutReleaseNotes(context.Background(), r.op, "csi-spl", []store.ReleaseNote{n}, at); err != nil {
		t.Fatalf("note %s: %v", hex, err)
	}
	return sha
}

// endedRows is each row of the rig's c-9xx lanes as "<agent> <state> <sha8> <release>", in the order sent.
func endedRows(t *testing.T, r *fleetTokensRig, query string) []string {
	t.Helper()
	code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath+query, r.admin, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s%s: %d %v", fleetLanesPath, query, code, body)
	}
	out := []string{}
	for _, x := range body["lanes"].([]any) {
		l := x.(map[string]any)
		id, _ := l["agent_id"].(string)
		if ws, _ := l["workspace"].(string); !r.ws[ws] || !strings.HasPrefix(id, "c-9") {
			continue
		}
		sha, _ := l["landed_sha"].(string)
		rel, _ := l["release"].(string)
		state, _ := l["state"].(string)
		out = append(out, strings.TrimSpace(id+" "+state+" "+sha[:min(8, len(sha))]+" "+rel))
	}
	return out
}

func lanePrefix(t *testing.T, r *fleetTokensRig) string {
	t.Helper()
	is, ok := r.e.st.(store.Issues)
	if !ok {
		t.Skip("store without issues")
	}
	p, err := is.IssuePrefix(context.Background(), r.op)
	if err != nil || p == "" {
		t.Fatalf("issue prefix: %q %v", p, err)
	}
	return p
}

// C170, C171, C172: each ended lane at its furthest stage, after the live
// one, newest end first.
func TestLanesEndedStages(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	p := lanePrefix(t, r)
	key := func(n string) string { return p + "-" + n }
	laneAt(t, r, "c-900", r.opBox.id, "", key("1"), now.Add(-time.Minute)) // live: stays first

	// C170: in a tagged release
	endedLane(t, r, "c-901", key("11"), now.Add(-2*time.Hour))
	landNote(t, r, "a", "feat", "api, "+key("11"), "v5.0.2-c4", []string{key("11")}, now.Add(-3*time.Hour))
	// C171: its newest landing is in no tag yet; an older tagged one of the
	// same key does not make it a feature
	endedLane(t, r, "c-902", key("12"), now.Add(-time.Hour))
	landNote(t, r, "b", "fix", "wui, "+key("12"), "", []string{key("12")}, now.Add(-90*time.Minute))
	landNote(t, r, "c", "feat", "wui, "+key("12"), "v5.0.1-c4", []string{key("12")}, now.Add(-5*time.Hour))
	// C172: cited, but by no subject that closes it: a test subject, and a
	// feat whose scope names another key; and a lane with no key at all
	endedLane(t, r, "c-903", key("13"), now.Add(-3*time.Hour))
	landNote(t, r, "d", "test", "wui, "+key("13"), "v5.0.2-c4", []string{key("13")}, now.Add(-4*time.Hour))
	landNote(t, r, "e", "feat", "wui, "+key("14"), "v5.0.2-c4", []string{key("14"), key("13")}, now.Add(-4*time.Hour))
	endedLane(t, r, "c-904", store.LaneUnknown, now.Add(-4*time.Hour))

	got := endedRows(t, r, "")
	want := []string{"c-900 live", "c-902 done bbbbbbbb", "c-901 feature aaaaaaaa v5.0.2-c4", "c-903 ended", "c-904 ended"}
	if !slices.Equal(got, want) {
		t.Errorf("C170-C172 rows\n got %q\nwant %q", got, want)
	}
}

// C173: the window. Default 24 h; ended=48 reaches a lane that ended 30 h
// ago; ended=0 sends none; a window outside 0..168 is a 400.
func TestLanesEndedWindow(t *testing.T) {
	r := newFleetTokensRig(t)
	now := time.Now()
	endedLane(t, r, "c-911", store.LaneUnknown, now.Add(-time.Hour))
	endedLane(t, r, "c-912", store.LaneUnknown, now.Add(-30*time.Hour))
	for _, c := range []struct {
		q    string
		want []string
	}{
		{"", []string{"c-911 ended"}},
		{"?ended=48", []string{"c-911 ended", "c-912 ended"}},
		{"?ended=0", []string{}},
	} {
		if got := endedRows(t, r, c.q); !slices.Equal(got, c.want) {
			t.Errorf("C173 %q: %q, want %q", c.q, got, c.want)
		}
	}
	for _, q := range []string{"?ended=x", "?ended=-1", "?ended=169", "?ended=1.5"} {
		if code, body := call(t, r.e, r.op, http.MethodGet, fleetLanesPath+q, r.admin, nil); code != http.StatusBadRequest {
			t.Errorf("C173 %s: %d %v, want 400", q, code, body)
		}
	}
}
