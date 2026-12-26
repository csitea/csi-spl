package hub_test

import (
	"bytes"
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/blob"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hubclient"
	"github.com/csitea/csi-spl/spool-hub-api/internal/wire"
)

// SPL-8520 (split from SPL-8503, rdb 0406): a queued spawn request carries
// its issue key and its brief, and the brief is a hub blob ANY box of the
// tenant reads. Measured before the fix (deb, n=47): every queued row had an
// empty issue_key and its brief only in the enqueuing box's briefs dir, so a
// placer on any other box was blind to it.
//
//  1. box-b (the enqueuer) queues an ask with --issue and --brief: the list
//     answer on box-c carries issue_key and brief_sha
//  2. box-c, never an end of a message that carries the blob, fetches the
//     brief through the file read door, past the upload grace
//  3. the RED control: a blob box-b uploaded that no ask names stays
//     not_found for box-c (the door before this change, for every brief)
//  4. retention keeps the named brief past the orphan grace and deletes the
//     unnamed one
func TestBoxFleetAskQueueBriefFleetReadable(t *testing.T) {
	e, tid, _, _, b, c := boxArchiveRig(t)
	ctx := context.Background()
	const id = "b8520b85-0000-4000-8000-000000008520"
	brief := []byte("# Lane brief: SPL-8520 test\n\nIssue: SPL-8520\n")
	path := filepath.Join(t.TempDir(), "brief.md")
	if err := os.WriteFile(path, brief, 0o600); err != nil {
		t.Fatal(err)
	}
	askCall(t, b, action.AskArgs{Fleet: "main", Op: "put", AskID: id, Kind: "task", From: "c-002@box-b", Discussion: laneDisc1, Summary: "QUEUE spl8520"})
	got := askCall(t, b, action.AskArgs{Fleet: "main", Op: "queue", AskID: id, By: "c-003@box-b", Class: "bug",
		IssueKey: "SPL-8520", BriefFile: path})
	sha := sha256Hex(brief)
	if r := got.Asks[0]; r.IssueKey != "SPL-8520" || r.BriefSHA != sha || r.State != "queued" {
		t.Fatalf("queue answer: %+v", r)
	}
	// a later queue op without the fields keeps them (the placer re-queues)
	askCall(t, c, action.AskArgs{Fleet: "main", Op: "queue", AskID: id, By: "c-001@box-c"})
	if r := askCall(t, c, action.AskArgs{Fleet: "main", Role: "orch"}).Asks[0]; r.IssueKey != "SPL-8520" || r.BriefSHA != sha {
		t.Fatalf("box-c list: %+v", r)
	}

	stray := []byte("uploaded by box-b, named by no ask")
	strayID := sha256Hex(stray)
	key, _ := blob.Key(tid, strayID)
	if err := (blob.Dir{Root: e.blobs}).Put(ctx, key, stray); err != nil {
		t.Fatal(err)
	}
	past := time.Now().Add(-2 * hub.FileUploadGrace)
	ageBlob(t, e, tid, sha, past)
	ageBlob(t, e, tid, strayID, past)
	if err := fetchAs(ctx, c, sha); err != nil {
		t.Fatalf("box-c fetch of the brief: %v", err)
	}
	if held, err := os.ReadFile(filepath.Join(c.cfg.FilesDir(), sha)); err != nil || !bytes.Equal(held, brief) {
		t.Fatalf("box-c local copy: %q %v", held, err)
	}
	var he *hubclient.HubError
	if err := fetchAs(ctx, c, strayID); !errors.As(err, &he) || he.Token != "not_found" {
		t.Fatalf("RED control, unnamed blob for box-c: %v, want not_found", err)
	}

	stale := time.Now().Add(-hub.FileOrphanGrace - time.Hour)
	ageBlob(t, e, tid, sha, stale)
	ageBlob(t, e, tid, strayID, stale)
	if _, err := e.srv.SweepFiles(ctx, time.Now()); err != nil {
		t.Fatal(err)
	}
	bl := blob.Dir{Root: e.blobs}
	briefKey, _ := blob.Key(tid, sha)
	if ok, _ := bl.Exists(ctx, briefKey); !ok {
		t.Errorf("the sweep deleted a brief an ask names")
	}
	if ok, _ := bl.Exists(ctx, key); ok {
		t.Errorf("the sweep kept an orphan no ask names")
	}
}

// The client and the hub refuse a bad issue key or brief sha, and both
// fields off a queue op, before anything is written.
func TestBoxFleetAskQueueBriefRefusals(t *testing.T) {
	_, _, _, _, b, _ := boxArchiveRig(t)
	const id = "b8520b85-0000-4000-8000-000000008521"
	askCall(t, b, action.AskArgs{Fleet: "main", Op: "put", AskID: id, Kind: "task", From: "c-002@box-b", Summary: "QUEUE refusals"})
	for _, tc := range []struct {
		in   action.AskArgs
		want string
	}{
		{action.AskArgs{Op: "queue", Class: "bug", IssueKey: "spl-1"}, "issue_key"},
		{action.AskArgs{Op: "queue", Class: "bug", BriefSHA: "abc"}, "brief_sha"},
		{action.AskArgs{Op: "ack", IssueKey: "SPL-1"}, "queue op only"},
		{action.AskArgs{Op: "ack", BriefFile: "/nonexistent"}, "--brief goes with queue only"},
		{action.AskArgs{Op: "queue", Class: "bug", BriefFile: filepath.Join(t.TempDir(), "missing.md")}, "--brief"},
	} {
		tc.in.Fleet, tc.in.AskID, tc.in.By, tc.in.Hub = "main", id, "c-003@box-b", b.c
		if _, err := action.Ask(context.Background(), b.cfg, tc.in); err == nil || !strings.Contains(err.Error(), tc.want) {
			t.Errorf("%+v: %v, want %q", tc.in, err, tc.want)
		}
	}
	if r := askCall(t, b, action.AskArgs{Fleet: "main", Role: "orch"}).Asks[0]; r.IssueKey != "" || r.BriefSHA != "" || r.State != "open" {
		t.Fatalf("a refused op wrote: %+v", r)
	}
}

// fetchAs downloads fileID through the file read door as box x.
func fetchAs(ctx context.Context, x *box, fileID string) error {
	sess, err := x.c.Dial(ctx, wire.RoleCLI)
	if err != nil {
		return err
	}
	defer sess.Close()
	return sess.FetchFile(ctx, fileID)
}
