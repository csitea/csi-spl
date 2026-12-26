package main

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/rs/zerolog"

	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
	"github.com/csitea/csi-spl/spool-hub-api/internal/testkit"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

const posOwner = "eeed6de1-ff09-4572-9685-6b49e7390c95"

// posHub is a real hub on a memory store with box-a pinned, and cfg wired to it.
func posHub(t *testing.T) (*store.Memory, *config.Config) {
	t.Helper()
	ctx, st := context.Background(), store.NewMemory()
	rootPub, _, _ := ed25519.GenerateKey(nil)
	if err := st.CreateTenant(ctx, store.Tenant{ID: "t1", RootPubKey: rootPub}); err != nil {
		t.Fatal(err)
	}
	srv, err := hub.New(hub.Options{Store: st, Blob: blob.Dir{Root: t.TempDir()}, Log: zerolog.Nop(),
		TenantHostPattern: "{tenant}.hub.test", HelloSkew: 300 * time.Second, HelloTimeout: 2 * time.Second,
		UploadTokenTTL: time.Hour, QueueTTL: 24 * time.Hour, QueueMaxPerBox: 100, Version: "test"})
	if err != nil {
		t.Fatal(err)
	}
	ts := httptest.NewServer(srv.Handler())
	t.Cleanup(func() { srv.Shutdown(); ts.Close() })
	cfg := testkit.NewConfig(t)
	pubB64, err := sign.GenerateKey(cfg.KeysDir, "box-a", false)
	if err != nil {
		t.Fatal(err)
	}
	pub, _ := base64.StdEncoding.DecodeString(strings.TrimSpace(pubB64))
	if err := st.PutPin(ctx, "t1", "box-a", pub, true, time.Now(), time.Now()); err != nil {
		t.Fatal(err)
	}
	cfg.HubURL, cfg.BoxID, cfg.Tenant, cfg.SubmitSocket = ts.URL, "box-a", "t1", "off"
	return st, cfg
}

// posQueue queues orch rows A..E of class bug in fleet, one minute apart,
// and answers their ids by name.
func posQueue(t *testing.T, st *store.Memory, fleet string) map[string]string {
	t.Helper()
	ctx, t0, ids := context.Background(), time.Now().UTC().Add(-time.Hour), map[string]string{}
	for i, n := range []string{"A", "B", "C", "D", "E"} {
		id := fmt.Sprintf("0b6f3c1e-3333-4a2b-8c3d-%012d", i+1)
		at := t0.Add(time.Duration(i) * time.Minute)
		if _, _, err := st.PutFleetAsk(ctx, "t1", store.FleetAsk{Fleet: fleet, AskID: id, Role: "orch", Kind: "task",
			From: "c-002@box-b", Topic: "dispatch-0000abcd", Discussion: "0000abcd-0000-4000-8000-000000000001", Summary: "SPAWN REQUEST " + n}, "box-b", at); err != nil {
			t.Fatal(err)
		}
		if _, err := st.UpdateFleetAsk(ctx, "t1", store.AskUpdate{Fleet: fleet, AskID: id, Op: store.AskQueue,
			By: "c-001@sat", Class: "bug", IssueKey: "SPL-1"}, "sat", at); err != nil {
			t.Fatal(err)
		}
		ids[n] = id
	}
	return ids
}

// posOrder is fleet's queued orch rows by name, in queue order.
func posOrder(t *testing.T, st *store.Memory, fleet string, ids map[string]string) string {
	t.Helper()
	as, err := st.ListFleetAsks(context.Background(), "t1", fleet, "orch", false, time.Now())
	if err != nil {
		t.Fatal(err)
	}
	name := map[string]string{}
	for n, id := range ids {
		name[id] = n
	}
	pos := make([]string, len(ids))
	for _, a := range as {
		if a.State == "queued" && a.Position > 0 {
			pos[a.Position-1] = name[a.AskID]
		}
	}
	return strings.Join(pos, " ")
}

// TestAskVerbPositionMovesOnTheHub (spec 153 3.22.7, SPL-8454): `spool ask
// position` through a real hub and its MoveFleetAsk, rows A..E: --above X
// lands the row directly above X, --below X directly below it, the top,
// the middle and the bottom; rank_by records the owner's msg.
func TestAskVerbPositionMovesOnTheHub(t *testing.T) {
	st, cfg := posHub(t)
	for i, c := range []struct{ moved, flag, anchor, want string }{
		{"E", "--above", "B", "A E B C D"},
		{"E", "--below", "A", "A E B C D"},
		{"A", "--above", "E", "B C D A E"},
		{"E", "--above", "A", "E A B C D"},
		{"E", "--below", "C", "A B C E D"},
		{"A", "--below", "E", "B C D E A"},
		{"B", "--below", "C", "A C B D E"},
	} {
		fleet := fmt.Sprintf("pos%d", i)
		ids := posQueue(t, st, fleet)
		if got := posOrder(t, st, fleet, ids); got != "A B C D E" {
			t.Fatalf("fixture order %q", got)
		}
		rc, out, errOut := capture(t, "", func() int {
			return cmdAsk(cfg, []string{"position", "--fleet", fleet, "--id", ids[c.moved], "--by", "c-003@sat",
				"--owner-msg", posOwner, c.flag, ids[c.anchor]})
		})
		name := c.moved + " " + c.flag + " " + c.anchor
		if rc != 0 {
			t.Errorf("%s: rc %d err %q", name, rc, errOut)
			continue
		}
		if got := posOrder(t, st, fleet, ids); got != c.want {
			t.Errorf("%s: order %q, want %q", name, got, c.want)
		}
		var ans struct {
			Asks []struct {
				AskID    string `json:"ask_id"`
				Position int    `json:"position"`
				Priority int    `json:"priority"`
				RankBy   string `json:"rank_by"`
			} `json:"asks"`
		}
		if err := json.Unmarshal([]byte(out), &ans); err != nil || len(ans.Asks) != 1 || ans.Asks[0].AskID != ids[c.moved] ||
			ans.Asks[0].Position != 1+strings.Index(strings.ReplaceAll(c.want, " ", ""), c.moved) || ans.Asks[0].Priority == 0 ||
			ans.Asks[0].RankBy != "c-003@sat msg "+posOwner {
			t.Errorf("%s: answer %s (%v)", name, out, err)
		}
	}
}

// TestAskVerbPositionRefusals: bad flags exit 1 before the hub reads a
// frame; an anchor that is not queued is refused after the list read, with
// no position frame sent.
func TestAskVerbPositionRefusals(t *testing.T) {
	const id, next = "0b6f3c1e-3333-4a2b-8c3d-000000000003", "0b6f3c1e-3333-4a2b-8c3d-000000000009"
	h := newScriptHub(t, echoAnswer(wire.TAsk, func(r *wire.Frame, f wire.Frame) {
		r.Ask, _ = json.Marshal(map[string]any{"fleet": f.Fleet, "asks": []any{
			map[string]any{"ask_id": id, "role": "orch", "state": "queued", "position": 1}}})
	}), nil)
	cfg := hubCfg(t, h.URL)
	with := func(extra ...string) []string {
		return append([]string{"position", "--fleet", "csi", "--id", id, "--by", "c-003@sat"}, extra...)
	}
	runVerbCases(t, func(a []string) int { return cmdAsk(cfg, a) }, []verbCase{
		{"no owner msg", with("--above", next), 1, "needs --owner-msg"},
		{"owner msg not a uuid", with("--above", next, "--owner-msg", "eeed6de1"), 1, "needs --owner-msg"},
		{"neither anchor", with("--owner-msg", posOwner), 1, "exactly one of --above and --below"},
		{"both anchors", with("--owner-msg", posOwner, "--above", next, "--below", next), 1, "exactly one of --above and --below"},
		{"owner msg on ack", []string{"ack", "--fleet", "csi", "--id", id, "--by", "c-003@sat", "--owner-msg", posOwner}, 1, "go with position only"},
	})
	if fr := h.Frames(); len(fr) != 0 {
		t.Fatalf("bad input reached the hub: %+v", fr)
	}
	runVerbCases(t, func(a []string) int { return cmdAsk(cfg, a) }, []verbCase{
		{"anchor not queued", with("--owner-msg", posOwner, "--above", next), 1, "is not a queued ask of role orch"},
	})
	for _, f := range h.Frames() {
		if f.AskOp != "list" {
			t.Errorf("a refused move sent ask_op %q", f.AskOp)
		}
	}
}
