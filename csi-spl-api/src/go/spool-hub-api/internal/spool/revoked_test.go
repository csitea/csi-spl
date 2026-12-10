package spool

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
)

// TestRevokeMovesCopiesAndSkipsReaders (spec 195 T5, D5): inbox, archive,
// outbox and FleetRoot copies move into <root>/<id>/revoked/<subdir>/<file>,
// preserving each source subdir; Recv and Tail never return revoked copies;
// unrelated messages stay readable; a second Revoke is idempotent.
func TestRevokeMovesCopiesAndSkipsReaders(t *testing.T) {
	cfg := newCfg(t)
	fleet := t.TempDir()
	cfg.FleetRoot = fleet
	st := New(cfg)
	fcfg := *cfg
	fcfg.SpoolRoot, fcfg.FleetRoot = fleet, ""
	fst := New(&fcfg)

	const taskID = "11111111-1111-4111-8111-111111111111"
	if err := os.MkdirAll(filepath.Join(fleet, "c-002", "inbox"), 0o775); err != nil {
		t.Fatal(err)
	}

	// mInbox: stays in c-002 inbox + c-001 outbox + FleetRoot c-002 inbox.
	mInbox, err := st.Compose("c-001", "c-002", taskID, "note", "secret inbox text", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mInbox); err != nil {
		t.Fatal(err)
	}
	if err := st.WriteOutbox(mInbox); err != nil {
		t.Fatal(err)
	}

	// mArchive: delivered then acked into archive in both SpoolRoot and FleetRoot, plus c-001 outbox.
	mArchive, err := st.Compose("c-001", "c-002", taskID, "note", "secret archive text", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mArchive); err != nil {
		t.Fatal(err)
	}
	if err := st.WriteOutbox(mArchive); err != nil {
		t.Fatal(err)
	}
	// Ack only mArchive by moving it via Recv (first stash mInbox? No, ack both then re-deliver? Simpler: deliver mArchive first!)
	// Instead, directly ack mArchive into archive in both roots so mInbox stays in inbox.
	moveToArchive := func(root, id string, m *msg.Message) {
		t.Helper()
		name := msg.Filename(m)
		if err := atomicMove(filepath.Join(root, id, "inbox", name), filepath.Join(root, id, "archive", name)); err != nil {
			t.Fatal(err)
		}
	}
	moveToArchive(cfg.SpoolRoot, "c-002", mArchive)
	moveToArchive(fleet, "c-002", mArchive)

	// mKeep: unrevoked message on the same task; must stay in inbox and outbox.
	mKeep, err := st.Compose("c-001", "c-002", taskID, "note", "keep this message", nil)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := st.Deliver(mKeep); err != nil {
		t.Fatal(err)
	}
	if err := st.WriteOutbox(mKeep); err != nil {
		t.Fatal(err)
	}

	moved, err := st.Revoke([]string{mInbox.MsgID, mArchive.MsgID})
	if err != nil {
		t.Fatal(err)
	}
	// Expected moves: mInbox (SpoolRoot inbox, SpoolRoot outbox, FleetRoot inbox) +
	// mArchive (SpoolRoot archive, SpoolRoot outbox, FleetRoot archive) = 6 files.
	if moved != 6 {
		t.Errorf("moved = %d, want 6", moved)
	}

	// Verify exact destination subdirs (D5) and absence from original dirs.
	wantMoved := []struct{ root, id, subdir, name string }{
		{cfg.SpoolRoot, "c-002", "inbox", msg.Filename(mInbox)},
		{cfg.SpoolRoot, "c-001", "outbox", msg.Filename(mInbox)},
		{fleet, "c-002", "inbox", msg.Filename(mInbox)},
		{cfg.SpoolRoot, "c-002", "archive", msg.Filename(mArchive)},
		{cfg.SpoolRoot, "c-001", "outbox", msg.Filename(mArchive)},
		{fleet, "c-002", "archive", msg.Filename(mArchive)},
	}
	for _, w := range wantMoved {
		orig := filepath.Join(w.root, w.id, w.subdir, w.name)
		if _, err := os.Stat(orig); !os.IsNotExist(err) {
			t.Errorf("original still exists: %s (err=%v)", orig, err)
		}
		dst := filepath.Join(w.root, w.id, "revoked", w.subdir, w.name)
		if _, err := os.Stat(dst); err != nil {
			t.Errorf("missing revoked copy at %s: %v", dst, err)
		}
	}
	// Confirm archive copy was NOT flattened into revoked/inbox/.
	wrongFlat := filepath.Join(cfg.SpoolRoot, "c-002", "revoked", "inbox", msg.Filename(mArchive))
	if _, err := os.Stat(wrongFlat); !os.IsNotExist(err) {
		t.Errorf("archive copy was flattened into %s", wrongFlat)
	}

	// Recv on both SpoolRoot and FleetRoot must return only mKeep (never revoked text).
	for label, store := range map[string]*Store{"spool": st, "fleet": fst} {
		got, err := store.Recv("c-002", false)
		if err != nil {
			t.Fatalf("%s Recv: %v", label, err)
		}
		var bodies []string
		for _, gm := range got.Messages {
			bodies = append(bodies, gm.Body)
			if strings.Contains(gm.Body, "secret") {
				t.Errorf("%s Recv leaked revoked text: %q", label, gm.Body)
			}
		}
		if len(got.Messages) != 1 || got.Messages[0].MsgID != mKeep.MsgID {
			t.Errorf("%s Recv returned %d msgs (bodies=%q), want only mKeep", label, len(got.Messages), bodies)
		}
	}

	// Tail on both SpoolRoot and FleetRoot must skip revoked/ and return only mKeep.
	for label, store := range map[string]*Store{"spool": st, "fleet": fst} {
		tail, err := store.Tail(taskID)
		if err != nil {
			t.Fatalf("%s Tail: %v", label, err)
		}
		if len(tail) != 1 || tail[0].MsgID != mKeep.MsgID {
			t.Fatalf("%s Tail returned %d msgs (%+v), want only mKeep", label, len(tail), tail)
		}
	}

	// Idempotent: a second Revoke moves 0 files and succeeds.
	if again, err := st.Revoke([]string{mInbox.MsgID, mArchive.MsgID}); err != nil || again != 0 {
		t.Fatalf("second Revoke = (%d, %v), want (0, nil)", again, err)
	}

	// Stale redelivery of a revoked message must not resurrect it in inbox or FleetRoot.
	if wrote, err := st.Deliver(mInbox); err != nil || wrote {
		t.Fatalf("redeliver of revoked msg = (%v, %v), want (false, nil)", wrote, err)
	}
	if _, err := os.Stat(filepath.Join(cfg.SpoolRoot, "c-002", "inbox", msg.Filename(mInbox))); !os.IsNotExist(err) {
		t.Fatalf("revoked message resurrected in SpoolRoot inbox")
	}
	if _, err := os.Stat(filepath.Join(fleet, "c-002", "inbox", msg.Filename(mInbox))); !os.IsNotExist(err) {
		t.Fatalf("revoked message resurrected in FleetRoot inbox")
	}
}

func TestRevokeQualifiedLayoutAndEdgeCases(t *testing.T) {
	cfg := newCfg(t)
	cfg.DirLayout, cfg.DeskBox = "qualified", "box-a"
	cfg.FleetRoot = filepath.Join(t.TempDir(), "not-created-yet")
	st := New(cfg)

	// Empty / blank id list is a no-op.
	if n, err := st.Revoke(nil); err != nil || n != 0 {
		t.Fatalf("Revoke(nil) = (%d, %v), want (0, nil)", n, err)
	}
	if n, err := st.Revoke([]string{""}); err != nil || n != 0 {
		t.Fatalf("Revoke(empty) = (%d, %v), want (0, nil)", n, err)
	}

	m, err := st.Send("c-001", "c-002", "22222222-2222-4222-8222-222222222222", "note", "qualified secret", nil)
	if err != nil {
		t.Fatal(err)
	}
	// Plant an unrelated malformed json and a subdirectory in inbox to ensure Revoke skips them cleanly.
	if err := os.WriteFile(filepath.Join(cfg.SpoolRoot, "c-002@box-a", "inbox", "bad.json"), []byte("{not json"), 0o664); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(cfg.SpoolRoot, "c-002@box-a", "inbox", "subdir.json"), 0o775); err != nil {
		t.Fatal(err)
	}
	// Plant a legacy .md file to cover the .md branch.
	mdPath := filepath.Join(cfg.SpoolRoot, "c-002@box-a", "inbox", "20260920T120000Z--c-001--old.md")
	if err := os.WriteFile(mdPath, []byte("legacy body"), 0o664); err != nil {
		t.Fatal(err)
	}

	moved, err := st.Revoke([]string{m.MsgID})
	if err != nil || moved != 2 {
		t.Fatalf("Revoke qualified = (%d, %v), want (2, nil)", moved, err)
	}
	for _, p := range []string{
		filepath.Join(cfg.SpoolRoot, "c-002@box-a", "revoked", "inbox", msg.Filename(m)),
		filepath.Join(cfg.SpoolRoot, "c-001@box-a", "revoked", "outbox", msg.Filename(m)),
	} {
		if _, err := os.Stat(p); err != nil {
			t.Fatalf("missing qualified revoked copy %s: %v", p, err)
		}
	}
	// Compat symlink stays intact.
	if fi, err := os.Lstat(filepath.Join(cfg.SpoolRoot, "c-002")); err != nil || fi.Mode()&os.ModeSymlink == 0 {
		t.Fatalf("compat symlink damaged: %v %v", fi, err)
	}

	// Error path: destination revoked/ is a regular file so MkdirAll fails.
	m2, err := st.Send("c-001", "c-002", "22222222-2222-4222-8222-222222222222", "note", "blocked revoke", nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.RemoveAll(filepath.Join(cfg.SpoolRoot, "c-002@box-a", "revoked")); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(cfg.SpoolRoot, "c-002@box-a", "revoked"), []byte("blocker"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := st.Revoke([]string{m2.MsgID}); err == nil {
		t.Fatal("expected error when revoked/ is blocked by a file")
	}
}
