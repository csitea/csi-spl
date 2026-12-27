package action

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// pagedFleet routes a list to pagedAsk in the verb hub: fleet "paged" pages
// a b c (b again, closed, on the last page), "paged-loop" answers the same
// next forever, "paged-bad" answers asks that do not decode.
const pagedFleet = "paged"

func pagedAsk(f wire.Frame) wire.Frame {
	var in struct {
		Page  bool   `json:"page"`
		After string `json:"after"`
	}
	json.Unmarshal(f.Ask, &in) //nolint:errcheck
	ans := func(s string) wire.Frame {
		return wire.Frame{Type: wire.TAsk, MsgID: f.MsgID, Fleet: f.Fleet, Ask: json.RawMessage(s)}
	}
	switch {
	case !in.Page:
		return wire.Frame{Type: wire.TError, Error: "bad_frame", Status: http.StatusBadRequest, Detail: "no page"}
	case f.Fleet == "paged-loop":
		return ans(`{"fleet":"paged-loop","asks":[],"next":"0.1.x"}`)
	case f.Fleet == "paged-bad":
		return ans(`{"fleet":"paged-bad","asks":{"no":1}}`)
	case in.After == "":
		return ans(`{"fleet":"paged","created":false,"asks":[{"ask_id":"a","state":"open"},{"ask_id":"b","state":"open"}],"next":"0.2.b"}`)
	case in.After == "0.2.b":
		return ans(`{"fleet":"paged","created":false,"asks":[{"ask_id":"c","state":"done"}],"next":"1.3.c"}`)
	}
	return ans(`{"fleet":"paged","created":false,"asks":[{"ask_id":"b","state":"done"}]}`)
}

// SPL-4018: a list follows every page and answers one book with no next; a
// row answered twice keeps its later copy. RED CONTROL (Ask without
// askListAll, origin/master): "hub refused: bad_frame (no page)".
func TestAskListFollowsPages(t *testing.T) {
	cfg := hubCfg(t, newVerbHub(t))
	raw, err := Ask(context.Background(), cfg, AskArgs{Fleet: "paged", Role: "orch", All: true})
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	var got struct {
		Fleet string `json:"fleet"`
		Next  string `json:"next"`
		Asks  []struct {
			AskID string `json:"ask_id"`
			State string `json:"state"`
		} `json:"asks"`
	}
	if err := json.Unmarshal(raw, &got); err != nil {
		t.Fatalf("answer %s: %v", raw, err)
	}
	var ids []string
	for _, a := range got.Asks {
		ids = append(ids, a.AskID+"="+a.State)
	}
	if got.Fleet != "paged" || got.Next != "" || strings.Join(ids, " ") != "a=open c=done b=done" {
		t.Fatalf("merged book: %s", raw)
	}
	for fleet, want := range map[string]string{"paged-loop": "same page twice", "paged-bad": "asks do not decode"} {
		if _, err := Ask(context.Background(), cfg, AskArgs{Fleet: fleet, All: true}); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("%s: %v, want %q", fleet, err, want)
		}
	}
}

// streamFleet streams its list: a and b on one request, then the socket ends
// (a hub restart) with c still to come; c answers a request after b.
const streamFleet = "streamed"

func streamAsk(ctx context.Context, conn *websocket.Conn, f wire.Frame) bool {
	var in struct {
		Stream bool   `json:"stream"`
		After  string `json:"after"`
	}
	json.Unmarshal(f.Ask, &in) //nolint:errcheck
	const c = `{"fleet":"streamed","asks":[{"ask_id":"c"}]}`
	ans := []string{c}
	if in.After == "0.1.a" { // the client saw the cut before it took b
		ans = []string{`{"fleet":"streamed","asks":[{"ask_id":"b"}],"next":"0.2.b","more":true}`, c}
	}
	if in.After == "" && in.Stream {
		ans = []string{`{"fleet":"streamed","p1_open":{},"asks":[{"ask_id":"a"}],"next":"0.1.a","more":true}`,
			`{"fleet":"streamed","asks":[{"ask_id":"b"}],"next":"0.2.b","more":true}`}
	}
	for _, s := range ans {
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TAsk, MsgID: f.MsgID, Fleet: f.Fleet, Ask: json.RawMessage(s)}) != nil {
			return false
		}
	}
	return in.After != ""
}

// SPL-9765: a streamed list whose socket ends halfway asks on from the last
// page it got: two requests for three pages, no row lost or answered twice,
// and no paging field left in the answer.
func TestAskListStreamResumesAfterACut(t *testing.T) {
	h := newVerbHub(t)
	raw, err := Ask(context.Background(), hubCfg(t, h), AskArgs{Fleet: streamFleet, All: true})
	if err != nil {
		t.Fatalf("list: %v", err)
	}
	if want := `{"asks":[{"ask_id":"a"},{"ask_id":"b"},{"ask_id":"c"}],"fleet":"streamed","p1_open":{}}`; string(raw) != want {
		t.Fatalf("book %s, want %s", raw, want)
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	if len(h.frames) != 2 || !strings.Contains(string(h.frames[1].Ask), `"after":"0.`) {
		t.Fatalf("%d requests: %+v", len(h.frames), h.frames)
	}
}
