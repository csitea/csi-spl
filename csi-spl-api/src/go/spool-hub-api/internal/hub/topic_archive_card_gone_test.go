package hub_test

import (
	"context"
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/action"
	"github.com/csitea/csi-spl/spool-hub-api/internal/hub"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-7775 (specs/041 section 3.1): a topic whose opening card is past
// retention is archived and unarchived by its task id from a box
// (do_spl_topic_archive) and from the browser on its anchor, under the same
// read door and workspace setting as a card. On origin/master both answered
// not_found (c-033's walk: 65 of 66 finished csitea topics). RED CONTROL:
// drop the TaskAnchor fallback in boxTopicCard and the box archive answers
// not_found; drop c.anchor in cardOpening and the browser answers not_a_card.

// cardGoneTopic stores topic task: HUM-1's card, expired, then a reply by
// box-b's CLE-08 (the anchor) and a later reply. It answers the anchor and
// the later reply.
func cardGoneTopic(t *testing.T, e *env, tid, task string) (anchor, later string) {
	t.Helper()
	now := time.Now().UTC()
	old := now.Add(-9 * 24 * time.Hour)
	card := store.Message{TenantID: tid, MsgID: uuidV4(), TaskID: task, Channel: "lobby", IsParent: 1,
		TS: old, FromBox: hub.WUIBox, FromID: "HUM-1", ToBox: "box-b", ToID: "CLE-07", Kind: "note", Body: "old card",
		Files: []byte(`[]`), Msg: []byte(`{"v":1}`), Env: []byte(`{"id":"old"}`), ReceivedAt: old, ExpiresAt: now.Add(-time.Hour)}
	if _, err := e.st.InsertMessage(context.Background(), card); err != nil {
		t.Fatal(err)
	}
	anchor = putCard(t, e, tid, task, "", "CLE-08", "box-b", 0, now.Add(-2*time.Hour))
	later = putCard(t, e, tid, task, "", "CLE-08", "box-b", 0, now.Add(-time.Hour))
	return anchor, later
}

func TestBoxArchiveCardGone(t *testing.T) {
	e := archiveEnv(t)
	tid, _ := e.tenant()
	b, c := e.box(tid, "box-b", "CLE-08"), e.box(tid, "box-c", "CLE-09")
	e.pin(tid, b)
	e.pin(tid, c)
	ctx := context.Background()
	task := uuidV4()
	anchor, _ := cardGoneTopic(t, e, tid, task)
	if !listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("card-gone topic not listed before the archive")
	}
	refused := func(label, want, as string, bx *box) {
		t.Helper()
		if _, err := action.Archive(ctx, bx.cfg, action.ArchiveArgs{TaskID: task, As: as, Hub: bx.c}); hubToken(err) != want {
			t.Fatalf("%s: want %s, got %v", label, want, err)
		}
		if !listedTasks(t, e, tid, "HUM-2")[task] {
			t.Fatalf("%s archived the topic", label)
		}
	}
	// The read door: box-c never saw the topic, so it reads as absent.
	refused("unread topic", "not_found", "CLE-09", c)
	// The setting: admins never lets a box; starter refuses an anchor (the
	// starter's card is gone, and box-b only replied).
	ts := e.st.(store.TenantSettings)
	for _, p := range []string{store.ArchivePolicyAdmins, store.ArchivePolicyStarter, store.ArchivePolicyEveryone} {
		if err := ts.SetTenantConfig(ctx, tid, store.TenantConfigPatch{TopicArchivePolicy: &p}); err != nil {
			t.Fatal(err)
		}
		if p != store.ArchivePolicyEveryone {
			refused("policy "+p, "not_allowed", "CLE-08", b)
		}
	}

	raw, err := action.Archive(ctx, b.cfg, action.ArchiveArgs{TaskID: task, As: "CLE-08", Hub: b.c})
	if err != nil {
		t.Fatalf("archive: %v", err)
	}
	if out := archiveAnswer(t, raw); out["msg_id"] != anchor || out["task_id"] != task || out["archived"] != true {
		t.Fatalf("archive answer %v", out)
	}
	if listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("archived card-gone topic still listed")
	}
	raw, err = action.Archive(ctx, b.cfg, action.ArchiveArgs{TaskID: task, As: "CLE-08", Unarchive: true, Hub: b.c})
	if err != nil || archiveAnswer(t, raw)["archived"] != false {
		t.Fatalf("unarchive: %s %v", raw, err)
	}
	if !listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("unarchived card-gone topic not listed")
	}
}

func TestBrowserArchiveCardGone(t *testing.T) {
	e := archiveEnv(t)
	tid, _ := e.tenant()
	task := uuidV4()
	anchor, later := cardGoneTopic(t, e, tid, task)
	path := "/v1/messages/" + anchor + "/archive"

	// A later reply is no anchor, and a delete still needs the card.
	if code, out := call(t, e, tid, http.MethodPut, "/v1/messages/"+later+"/archive", "HUM-2", nil); code != http.StatusConflict || out["error"] != "not_a_card" {
		t.Fatalf("archive a later reply: %d %v", code, out)
	}
	if code, out := call(t, e, tid, http.MethodDelete, "/v1/messages/"+anchor+"/topic", "HUM-8", nil); code != http.StatusConflict || out["error"] != "not_a_card" {
		t.Fatalf("delete by anchor: %d %v", code, out)
	}
	// starter: a member without the right is refused (no starter is left,
	// so the owner or an admin only); everyone lets the member through.
	starter := store.ArchivePolicyStarter
	if err := e.st.(store.TenantSettings).SetTenantConfig(context.Background(), tid, store.TenantConfigPatch{TopicArchivePolicy: &starter}); err != nil {
		t.Fatal(err)
	}
	if code, out := call(t, e, tid, http.MethodPut, path, "HUM-2", nil); code != http.StatusForbidden || out["error"] != "not_allowed" {
		t.Fatalf("member archive under starter: %d %v", code, out)
	}
	if !listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("a refusal archived the topic")
	}
	if code, out := call(t, e, tid, http.MethodPut, path, "HUM-9", nil); code != http.StatusOK || out["archived"] != true || out["task_id"] != task {
		t.Fatalf("admin archive by anchor: %d %v", code, out)
	}
	if listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("archived card-gone topic still listed")
	}
	if code, out := call(t, e, tid, http.MethodDelete, path, "HUM-9", nil); code != http.StatusOK || out["archived"] != false {
		t.Fatalf("admin unarchive by anchor: %d %v", code, out)
	}
	if !listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("unarchived card-gone topic not listed")
	}
	// everyone: the same member archives and unarchives on the anchor.
	everyone := store.ArchivePolicyEveryone
	if err := e.st.(store.TenantSettings).SetTenantConfig(context.Background(), tid, store.TenantConfigPatch{TopicArchivePolicy: &everyone}); err != nil {
		t.Fatal(err)
	}
	if code, out := call(t, e, tid, http.MethodPut, path, "HUM-2", nil); code != http.StatusOK || out["archived"] != true || out["task_id"] != task {
		t.Fatalf("member archive under everyone: %d %v", code, out)
	}
	if listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("member-archived card-gone topic still listed")
	}
	if code, out := call(t, e, tid, http.MethodDelete, path, "HUM-2", nil); code != http.StatusOK || out["archived"] != false {
		t.Fatalf("member unarchive under everyone: %d %v", code, out)
	}
	if !listedTasks(t, e, tid, "HUM-2")[task] {
		t.Fatal("member-unarchived card-gone topic not listed")
	}
}
