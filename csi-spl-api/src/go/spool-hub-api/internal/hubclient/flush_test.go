package hubclient

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/config"
	"github.com/csitea/csi-spl/spool-hub-api/internal/sign"
	"github.com/csitea/csi-spl/spool-hub-api/internal/spool"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

func testClient(t *testing.T) *Client {
	t.Helper()
	root := t.TempDir()
	cfg := &config.Config{
		SpoolRoot: filepath.Join(root, "spool"),
		KeysDir:   filepath.Join(root, "keys"),
		PinsDir:   filepath.Join(root, "spool", "pins"),
		BoxID:     "box-a",
	}
	if _, err := sign.GenerateKey(cfg.KeysDir, "box-a", false); err != nil {
		t.Fatal(err)
	}
	return New(cfg)
}

func TestPendingOldestFirstAndReject(t *testing.T) {
	c := testClient(t)
	priv, err := sign.LoadPrivate(c.Cfg.KeysDir, "box-a")
	if err != nil {
		t.Fatal(err)
	}
	st := spool.New(c.Cfg)
	m1, err := st.Compose("GRK-03", "CLE-07", "", "task", "first", nil)
	if err != nil {
		t.Fatal(err)
	}
	m1.TS = "2026-09-18T10:00:00Z"
	m2, err := st.Compose("GRK-03", "CLE-07", "", "task", "second", nil)
	if err != nil {
		t.Fatal(err)
	}
	m2.TS = "2026-09-18T10:00:01Z"
	env1, err := wire.NewEnvelope(priv, "box-a", "box-b", m1)
	if err != nil {
		t.Fatal(err)
	}
	env2, err := wire.NewEnvelope(priv, "box-a", "box-b", m2)
	if err != nil {
		t.Fatal(err)
	}
	p1, err := c.writePending(m1, env1, Claims{})
	if err != nil {
		t.Fatal(err)
	}
	p2, err := c.writePending(m2, env2, Claims{})
	if err != nil {
		t.Fatal(err)
	}
	list, err := c.Pending()
	if err != nil || len(list) != 2 || list[0] != p1 || list[1] != p2 {
		t.Fatalf("oldest first: %v %v", list, err)
	}
	raw, err := os.ReadFile(p1)
	if err != nil {
		t.Fatal(err)
	}
	want, err := env1.Marshal()
	if err != nil {
		t.Fatal(err)
	}
	if string(raw) != string(want) {
		t.Fatal("pending file is not the signed envelope bytes")
	}
	c.reject(p1, &HubError{Token: "bad_sig", Status: 400, Detail: "nope"})
	left, err := c.Pending()
	if err != nil || len(left) != 1 || left[0] != p2 {
		t.Fatalf("after reject pending=%v err=%v", left, err)
	}
	rej := filepath.Join(c.rejectedDir(), filepath.Base(p1))
	if _, err := os.Stat(rej); err != nil {
		t.Fatalf("rejected file missing: %v", err)
	}
	if _, err := os.Stat(p1); !os.IsNotExist(err) {
		t.Fatal("rejected pending file still in pending/")
	}
}

// A pending envelope this binary cannot read is rejected by the flush with a
// LOCAL reason (status 0, the parse error) beside it - the prd 2026-10-02
// shape: an old sidecar could not validate the c-NNN id and left no trace.
func TestFlushRejectsUnreadableWithReason(t *testing.T) {
	c := testClient(t)
	p := filepath.Join(c.pendingDir(), "20261002T223918Z--6e21fc60-5143-4c09-ada5-9c416e23c673.json")
	if err := writeAtomic(p, []byte("{not an envelope")); err != nil {
		t.Fatal(err)
	}
	s := &Session{c: c}
	if _, err := s.Flush(context.Background()); err == nil {
		t.Fatal("want the flush to return the parse error")
	}
	if left, _ := c.Pending(); len(left) != 0 {
		t.Fatalf("pending still holds %v", left)
	}
	raw, err := os.ReadFile(filepath.Join(c.rejectedDir(), filepath.Base(p)) + reasonSuffix)
	if err != nil {
		t.Fatalf("no reason beside the rejected envelope: %v", err)
	}
	var r rejectReason
	if err := json.Unmarshal(raw, &r); err != nil || r.Status != 0 || r.Token != "" || r.Error == "" || r.At == "" {
		t.Fatalf("reason = %s (%v), want a local reason: status 0, the parse error, a time", raw, err)
	}
}

// Spec 150 3.3.3 (SPL-9415): a queued channel post keeps its origin claim
// beside the envelope, so the flush sends it, and the claim file goes with it.
func TestPendingKeepsOriginClaim(t *testing.T) {
	c := testClient(t)
	priv, err := sign.LoadPrivate(c.Cfg.KeysDir, "box-a")
	if err != nil {
		t.Fatal(err)
	}
	m, err := spool.New(c.Cfg).Compose("GRK-03", "CLE-07", "", "task", "a tangent", nil)
	if err != nil {
		t.Fatal(err)
	}
	env, err := wire.NewEnvelope(priv, "box-a", "box-b", m)
	if err != nil {
		t.Fatal(err)
	}
	p, err := c.writePending(m, env, Claims{Origin: "SPL-9415"})
	if err != nil {
		t.Fatal(err)
	}
	if got := pendingClaims(p).Origin; got != "SPL-9415" {
		t.Fatalf("pending origin %q, want SPL-9415", got)
	}
	removePending(p)
	if _, err := os.Stat(p + originSuffix); !os.IsNotExist(err) {
		t.Fatalf("the origin claim file outlived its envelope: %v", err)
	}
}
