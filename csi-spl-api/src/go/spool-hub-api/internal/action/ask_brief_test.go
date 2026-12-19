package action

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"

	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// briefHub is a fake hub for askBriefUpload (SPL-8520): POST /v1/files
// stores the body and answers its sha256 (or a wrong id when lie is set),
// and every lane frame on the websocket is answered with an empty queue
// answer and kept.
type briefHub struct {
	url     string
	mu      sync.Mutex
	lie     bool
	uploads []string
	frames  []wire.Frame
}

func newBriefHub(t *testing.T) *briefHub {
	t.Helper()
	h := &briefHub{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/files" && r.Method == http.MethodPost {
			b, _ := io.ReadAll(r.Body)
			sum := sha256.Sum256(b)
			id := hex.EncodeToString(sum[:])
			h.mu.Lock()
			h.uploads = append(h.uploads, id)
			if h.lie {
				id = strings.Repeat("0", 64)
			}
			h.mu.Unlock()
			w.Header().Set("Content-Type", "application/json")
			json.NewEncoder(w).Encode(wire.FileResult{FileID: id, SHA256: id, Bytes: int64(len(b))}) //nolint:errcheck
			return
		}
		conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
		if err != nil {
			return
		}
		defer conn.CloseNow() //nolint:errcheck
		ctx := r.Context()
		var hello, f wire.Frame
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TChallenge, Nonce: "nonce-nonce-nonce"}) != nil || wsjson.Read(ctx, conn, &hello) != nil {
			return
		}
		if wsjson.Write(ctx, conn, wire.Frame{Type: wire.TWelcome, BoxID: hello.BoxID, UploadToken: "tok",
			UploadTokenExpiresAt: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}) != nil {
			return
		}
		for wsjson.Read(ctx, conn, &f) == nil {
			h.mu.Lock()
			h.frames = append(h.frames, f)
			h.mu.Unlock()
			ans := wire.Frame{Type: wire.TAsk, MsgID: f.MsgID, Fleet: f.Fleet, Ask: json.RawMessage(`{"fleet":"main","asks":[]}`)}
			if wsjson.Write(ctx, conn, ans) != nil {
				return
			}
		}
	}))
	t.Cleanup(srv.Close)
	h.url = srv.URL
	return h
}

// TestAskBriefUpload (SPL-8520): ask queue --brief blobs the file, uploads
// it to the hub and sends its sha256 as brief_sha with the issue key; a
// matching --brief-sha is accepted, and every failure is an error that
// sends no ask: --brief on another op, a missing file, a --brief-sha that
// is not the file's, a hub that stores another id, and no hub at all.
func TestAskBriefUpload(t *testing.T) {
	h := newBriefHub(t)
	cfg := hubCfg(t, &verbHub{url: h.url})
	brief := filepath.Join(t.TempDir(), "brief.md")
	body := []byte("# Lane brief\n\nIssue: SPL-8520\n")
	if err := os.WriteFile(brief, body, 0o644); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(body)
	sha := hex.EncodeToString(sum[:])
	ctx := context.Background()
	good := AskArgs{Fleet: "main", Op: "queue", AskID: askID, By: "c-003@sat", Reason: "QUEUE x",
		Class: "bug", IssueKey: "SPL-8520", BriefFile: brief}

	if _, err := Ask(ctx, cfg, good); err != nil {
		t.Fatalf("queue --brief: %v", err)
	}
	withSHA := good
	withSHA.BriefSHA = sha
	if _, err := Ask(ctx, cfg, withSHA); err != nil {
		t.Fatalf("queue --brief with its own --brief-sha: %v", err)
	}
	h.mu.Lock()
	if len(h.uploads) != 2 || h.uploads[0] != sha || len(h.frames) != 2 {
		h.mu.Unlock()
		t.Fatalf("uploads %v frames %d: want 2 uploads of %s and 2 asks", h.uploads, len(h.frames), sha)
	}
	var m map[string]any
	json.Unmarshal(h.frames[0].Ask, &m) //nolint:errcheck
	h.mu.Unlock()
	if m["brief_sha"] != sha || m["issue_key"] != "SPL-8520" {
		t.Fatalf("ask %v: want brief_sha %s and issue_key SPL-8520", m, sha)
	}

	if got, err := askBriefUpload(ctx, cfg, nil, AskArgs{Op: "queue", BriefSHA: sha}); err != nil || got.BriefSHA != sha {
		t.Fatalf("no --brief: %+v %v, want in unchanged", got, err)
	}
	refused := []struct {
		name string
		edit func(*AskArgs)
		want string
	}{
		{"another op", func(a *AskArgs) { a.Op = "ack" }, "--brief goes with queue only"},
		{"missing file", func(a *AskArgs) { a.BriefFile = brief + ".nope" }, "--brief:"},
		{"foreign sha", func(a *AskArgs) { a.BriefSHA = strings.Repeat("a", 64) }, "is not the sha256 of --brief"},
	}
	for _, c := range refused {
		t.Run(c.name, func(t *testing.T) {
			in := good
			c.edit(&in)
			if _, err := Ask(ctx, cfg, in); err == nil || !strings.Contains(err.Error(), c.want) {
				t.Fatalf("err %v, want %q", err, c.want)
			}
		})
	}
	h.mu.Lock()
	h.lie = true
	h.mu.Unlock()
	if _, err := Ask(ctx, cfg, good); err == nil || !strings.Contains(err.Error(), "--brief upload") {
		t.Fatalf("hub stored another id: err %v", err)
	}
	h.mu.Lock()
	n := len(h.frames)
	h.mu.Unlock()
	if n != 2 {
		t.Fatalf("a refused --brief sent an ask: %d frames", n)
	}
	gone := *cfg
	gone.HubURL = "http://127.0.0.1:1"
	if _, err := Ask(ctx, &gone, good); err == nil {
		t.Fatal("no hub: want a dial error")
	}
}
