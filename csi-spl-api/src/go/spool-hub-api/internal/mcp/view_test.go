package mcp

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	sdk "github.com/modelcontextprotocol/go-sdk/mcp"

	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit/fakehub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

const boxViewID = "0f8fad5b-d9cb-469f-a165-70867728950e"

// viewStubHub speaks the hub handshake (upload token "tok") and answers the
// views routes and the search; it records each REST call.
func viewStubHub(t *testing.T, calls *[]string) string {
	t.Helper()
	mux := http.NewServeMux()
	mux.HandleFunc("/v1/ws", func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
		if err != nil {
			return
		}
		defer conn.CloseNow() //nolint:errcheck
		var f wire.Frame
		if wsjson.Write(r.Context(), conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-nonce-nonce"}) != nil || wsjson.Read(r.Context(), conn, &f) != nil {
			return
		}
		if wsjson.Write(r.Context(), conn, wire.Frame{Type: wire.TWelcome, BoxID: f.BoxID, UploadToken: "tok",
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
			return
		}
		for wsjson.Read(r.Context(), conn, &f) == nil {
		}
	})
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		*calls = append(*calls, strings.TrimSpace(r.Method+" "+r.URL.RequestURI()+" "+string(b)))
		w.Header().Set("Content-Type", "application/json")
		switch {
		case r.Header.Get("Authorization") != "Bearer tok":
			w.WriteHeader(http.StatusUnauthorized)
			io.WriteString(w, `{"error":"door"}`) //nolint:errcheck
		case r.Method == http.MethodDelete:
			w.WriteHeader(http.StatusNoContent)
		case r.Method == http.MethodPost:
			w.WriteHeader(http.StatusCreated)
			io.WriteString(w, `{"view":{"view_id":"`+boxViewID+`","name":"Bills"}}`) //nolint:errcheck
		case r.URL.Path == "/v1/view/search":
			io.WriteString(w, `{"query":"tag:billing","groups":{}}`) //nolint:errcheck
		default:
			io.WriteString(w, `{"views":[{"view_id":"`+boxViewID+`","name":"Bills","q":"tag:billing","sort":"newest","types":null}]}`) //nolint:errcheck
		}
	})
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	return srv.URL
}

// spool_view (spec 209 section 8, row C1): each op sends its request with the
// box token and answers the hub's object; an unknown view is a not_found tool
// error; without a hub it is refused.
func TestViewTool(t *testing.T) {
	var calls []string
	cfg := testkit.NewConfig(t)
	(&fakehub.Hub{URL: viewStubHub(t, &calls)}).Wire(t, cfg, "box-a")
	ctx := context.Background()
	ct, st := sdk.NewInMemoryTransports()
	if _, err := NewServer(cfg, "test").Connect(ctx, st, nil); err != nil {
		t.Fatal(err)
	}
	cs, err := sdk.NewClient(&sdk.Implementation{Name: "c1", Version: "test"}, nil).Connect(ctx, ct, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cs.Close() })
	for _, c := range []struct {
		args         map[string]any
		isErr        bool
		answer, last string
	}{
		{map[string]any{"op": "list"}, false, `"name":"Bills"`, "GET /v1/views"},
		{map[string]any{"op": "save", "name": "Bills", "q": "tag:billing"}, false, `{"view":{`, `POST /v1/views {"name":"Bills","q":"tag:billing"}`},
		{map[string]any{"op": "run", "view": "bills"}, false, `{"query":"tag:billing","groups":{}}`, "GET /v1/view/search?q=tag%3Abilling&sort=newest"},
		{map[string]any{"op": "delete", "view": boxViewID}, false, `{"deleted":"` + boxViewID + `"}`, "DELETE /v1/views/" + boxViewID},
		{map[string]any{"op": "run", "view": "nobody"}, true, "not_found", "GET /v1/views"},
		{map[string]any{"op": "run"}, true, "needs the view's name or id", ""},
		{map[string]any{"op": "rename"}, true, "op must be list, save, run or delete", ""},
	} {
		calls = nil
		out, isErr := callText(t, cs, "spool_view", c.args)
		last := ""
		if len(calls) > 0 {
			last = calls[len(calls)-1]
		}
		if isErr != c.isErr || !strings.Contains(out, c.answer) || last != c.last {
			t.Errorf("%v: isErr %v %q, last call %q; want %v %q, %q", c.args, isErr, out, last, c.isErr, c.answer, c.last)
		}
	}
	local, _ := seated(t, "a-1")
	if out, isErr := callText(t, local, "spool_view", map[string]any{"op": "list"}); !isErr || !strings.Contains(out, "hub mode") {
		t.Errorf("folder mode: %v %q", isErr, out)
	}
}
