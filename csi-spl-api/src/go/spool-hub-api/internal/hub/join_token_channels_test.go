package hub_test

import (
	"context"
	"net/http"
	"slices"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 073 4.10, AC14 (SPL-7289): a join token minted with agent_id and
// channels seats that agent on the redeemed box in those channels, with no
// "Add to #lobby" afterwards. Runs on memory and, with the postgres tier, on
// postgres (newEnv).

// lobbyAgents is GET /v1/channels/<ch>/members' agents as "<id>@<box>".
func channelAgents(t *testing.T, e *env, tid, ch, as string) []string {
	t.Helper()
	code, out := call(t, e, tid, http.MethodGet, "/v1/channels/"+ch+"/members", as, nil)
	if code != http.StatusOK {
		t.Fatalf("GET %s members: %d %v", ch, code, out)
	}
	var got []string
	ags, _ := out["agents"].([]any)
	for _, a := range ags {
		m, _ := a.(map[string]any)
		got = append(got, fmtAgent(m))
	}
	return got
}

// n = 1 flow. CONTROL: before the redeem the agent is in no channel, and a
// second token with no channels seats its box in none.
func TestJoinTokenSeatsAgentInChannels(t *testing.T) {
	e := joinEnv(t)
	tid, _ := joinTenant(t, e)
	admin := seat(t, e, tid, rbac.Admin)
	b := e.box(tid, "box-seated", "c-031")
	tok, out := mintToken(t, e, tid, admin, map[string]any{
		"box_id": b.id, "agent_id": "c-031", "channels": []string{"lobby", "general"}, // general = the lobby alias
	})
	if line, _ := out["join_line"].(string); line != "SPOOL_JOIN_TOKEN="+tok+" spool join --box "+b.id+" http://"+tid+domain {
		t.Fatalf("join_line %q: the bound box id must be on the line", line)
	}
	if chs, _ := out["channels"].([]any); len(chs) != 1 || chs[0] != "lobby" || out["agent_id"] != "c-031" {
		t.Fatalf("mint answer seat: %v %v", out["agent_id"], out["channels"])
	}
	if got := channelAgents(t, e, tid, "lobby", admin); slices.Contains(got, "c-031@"+b.id) {
		t.Fatalf("CONTROL: agent in #lobby before the redeem: %v", got)
	}
	if code, eb := redeem(t, e, nil, tok, b.id, boxKey(t, b), time.Now()); code != http.StatusOK {
		t.Fatalf("redeem: %d %+v", code, eb)
	}
	if got := channelAgents(t, e, tid, "lobby", admin); !slices.Contains(got, "c-031@"+b.id) {
		t.Fatalf("after the redeem #lobby agents %v, want c-031@%s", got, b.id)
	}
	// CONTROL: a token with no seat adds nobody.
	b2 := e.box(tid, "box-bare", "c-032")
	tok2, _ := mintToken(t, e, tid, admin, map[string]any{"box_id": b2.id})
	if code, eb := redeem(t, e, nil, tok2, b2.id, boxKey(t, b2), time.Now()); code != http.StatusOK {
		t.Fatalf("redeem bare: %d %+v", code, eb)
	}
	for _, a := range channelAgents(t, e, tid, "lobby", admin) {
		if a == "c-032@"+b2.id {
			t.Fatalf("a token with no channels seated %s", a)
		}
	}
}

// The mint refusals of 4.10. n = 4 refusals; CONTROL: the lobby-only body
// mints (TestJoinTokenSeatsAgentInChannels), and no refused body left a token.
func TestJoinTokenChannelRefusals(t *testing.T) {
	e := joinEnv(t)
	tid, _ := joinTenant(t, e)
	admin := seat(t, e, tid, rbac.Admin)
	other := seat(t, e, tid, rbac.Admin)
	// a members-only channel the admin is not in: they cannot add to it
	if err := e.st.CreateChannel(context.Background(), store.Channel{TenantID: tid, ChannelID: "private-room",
		Name: "private-room", CreatedBy: other, CreatedAt: time.Now()}); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name string
		body map[string]any
		code int
		tok  string
	}{
		{"channels without agent_id", map[string]any{"box_id": "box-x", "channels": []string{"lobby"}}, 400, "bad_request"},
		{"channels without box_id", map[string]any{"agent_id": "c-031", "channels": []string{"lobby"}}, 400, "bad_request"},
		{"a human as the agent", map[string]any{"box_id": "box-x", "agent_id": "HUM-3", "channels": []string{"lobby"}}, 400, "bad_request"},
		{"a channel the minter may not add to", map[string]any{"box_id": "box-x", "agent_id": "c-031",
			"channels": []string{"lobby", "private-room"}}, 400, "join_token_channel"},
		{"an unknown channel", map[string]any{"box_id": "box-x", "agent_id": "c-031", "channels": []string{"no-such"}}, 400, "join_token_channel"},
	}
	for _, c := range cases {
		code, out := call(t, e, tid, http.MethodPost, joinPath, admin, c.body)
		if code != c.code || out["error"] != c.tok {
			t.Errorf("%s: %d %v, want %d %s", c.name, code, out, c.code, c.tok)
		}
	}
	code, out := call(t, e, tid, http.MethodGet, joinPath, admin, nil)
	if toks, _ := out["tokens"].([]any); code != http.StatusOK || len(toks) != 0 {
		t.Fatalf("a refused mint left tokens: %d %v", code, out)
	}
}
