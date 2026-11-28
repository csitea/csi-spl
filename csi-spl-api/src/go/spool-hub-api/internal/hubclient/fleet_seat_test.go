package hubclient

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// fleetClient is a box-a client whose key lives outside the spool root.
// newPriv is a second key, the one enrol signs with. The verb does not make it.
func fleetClient(t *testing.T, hub string) (*Client, ed25519.PrivateKey) {
	t.Helper()
	base := t.TempDir()
	keys := filepath.Join(base, "keys")
	if _, err := sign.GenerateKey(keys, "box-a", false); err != nil {
		t.Fatal(err)
	}
	_, newPriv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	c := New(&config.Config{
		SpoolRoot: filepath.Join(base, "spool"),
		KeysDir:   keys,
		BoxID:     "box-a",
		HubURL:    hub,
	})
	return c, newPriv
}

func TestFleetClientListAndEnrol(t *testing.T) {
	var op ed25519.PublicKey
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/v1/fleet/workspaces":
			box := r.Header.Get(wire.FleetBoxHeader)
			ts := r.Header.Get(wire.FleetTSHeader)
			payload, err := wire.FleetWorkspacesPayload(box, ts)
			if err != nil || sign.Verify(op, payload, r.Header.Get(wire.FleetSigHeader)) != nil {
				http.Error(w, "bad list sig", http.StatusUnauthorized)
				return
			}
			_, _ = io.WriteString(w, `{"items":[{"tenant":"ws-a","pinned":true},{"tenant":"ws-b","pinned":false}]}`)
		case "/v1/fleet/enrol":
			var req wire.FleetEnrolRequest
			if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
				t.Errorf("decode: %v", err)
				http.Error(w, "bad body", http.StatusBadRequest)
				return
			}
			payload, err := wire.FleetEnrolPayload(req.Tenant, req.BoxID, req.PubKey, req.TS)
			pub, _ := base64.StdEncoding.DecodeString(req.PubKey)
			if err != nil || sign.Verify(op, payload, req.SigOp) != nil ||
				sign.Verify(ed25519.PublicKey(pub), payload, req.SigNew) != nil {
				w.Header().Set("Content-Type", "application/json")
				w.WriteHeader(http.StatusUnauthorized)
				_, _ = io.WriteString(w, `{"error":"bad_sig","detail":"the new key's signature (sig_new) does not verify"}`)
				return
			}
			w.WriteHeader(http.StatusCreated)
			_, _ = io.WriteString(w, `{"tenant":"ws-a"}`)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	c, newPriv := fleetClient(t, srv.URL)
	loaded, err := sign.LoadPrivate(c.Cfg.KeysDir, "box-a")
	if err != nil {
		t.Fatal(err)
	}
	op = loaded.Public().(ed25519.PublicKey)

	items, err := c.FleetWorkspaces(context.Background())
	if err != nil || len(items) != 2 || items[0].Tenant != "ws-a" || !items[0].Pinned || items[1].Tenant != "ws-b" || items[1].Pinned {
		t.Fatalf("list: %+v err %v", items, err)
	}
	if err := c.FleetEnrol(context.Background(), "ws-a", newPriv); err != nil {
		t.Fatal(err)
	}
}

func TestFleetClientRejectsLocally(t *testing.T) {
	c, newPriv := fleetClient(t, "http://127.0.0.1:1")
	if err := c.FleetEnrol(context.Background(), "dev", newPriv); err == nil || !strings.Contains(err.Error(), "not a workspace id") {
		t.Fatalf("tenant: %v", err)
	}
	if err := c.FleetEnrol(context.Background(), "ws-a", nil); err == nil || !strings.Contains(err.Error(), "wrong size") {
		t.Fatalf("size: %v", err)
	}
	c.Cfg.BoxID = "nope"
	if _, err := c.FleetWorkspaces(context.Background()); err == nil {
		t.Fatal("bad box id was accepted")
	}
	c.Cfg.BoxID = "box-a"
	c.Cfg.HubURL = "://bad"
	if _, err := c.FleetWorkspaces(context.Background()); err == nil || !strings.Contains(err.Error(), "not a URL") {
		t.Fatalf("url: %v", err)
	}
}

func TestFleetClientHubErrors(t *testing.T) {
	c, newPriv := fleetClient(t, "")
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		switch r.URL.Path {
		case "/v1/fleet/workspaces":
			w.WriteHeader(http.StatusForbidden)
			_, _ = io.WriteString(w, `{"error":"fleet_box_not_listed","detail":"box box-a is not a fleet desk box: the operator lists it first"}`)
		case "/v1/fleet/enrol":
			w.WriteHeader(http.StatusInternalServerError)
			_, _ = io.WriteString(w, `{"error":"boom"}`)
		case "/empty":
			w.WriteHeader(http.StatusOK)
		case "/junk":
			w.WriteHeader(http.StatusOK)
			_, _ = io.WriteString(w, `{`)
		case "/notoken":
			w.WriteHeader(http.StatusBadRequest)
			_, _ = io.WriteString(w, `{}`)
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	c.Cfg.HubURL = srv.URL

	_, err := c.FleetWorkspaces(context.Background())
	var he *HubError
	if !errors.As(err, &he) || he.Token != "fleet_box_not_listed" || he.Status != http.StatusForbidden {
		t.Fatalf("403: %v", err)
	}
	err = c.FleetEnrol(context.Background(), "ws-a", newPriv)
	if !errors.Is(err, ErrUnreachable) {
		t.Fatalf("500: %v", err)
	}
	var out struct{}
	if err := c.fleetDo(context.Background(), http.MethodGet, "/empty", nil, nil, &out); err != nil {
		t.Fatal(err)
	}
	if err := c.fleetDo(context.Background(), http.MethodGet, "/junk", nil, nil, &out); err == nil {
		t.Fatal("junk json was accepted")
	}
	err = c.fleetDo(context.Background(), http.MethodGet, "/notoken", nil, nil, nil)
	if !errors.As(err, &he) || he.Token != http.StatusText(http.StatusBadRequest) {
		t.Fatalf("empty token: %v", err)
	}
	srv.Close()
	_, err = c.FleetWorkspaces(context.Background())
	if !errors.Is(err, ErrUnreachable) {
		t.Fatalf("dial: %v", err)
	}
	if _, err := fleetRequest(context.Background(), "NO SUCH", "http://127.0.0.1", []byte("{}"), http.Header{"X-A": {"1"}}); err == nil {
		t.Fatal("bad method was accepted")
	}
}
