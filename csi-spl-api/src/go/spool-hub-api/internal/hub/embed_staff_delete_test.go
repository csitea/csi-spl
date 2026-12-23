package hub_test

import (
	"net/http"
	"testing"
	"time"

	"github.com/csitea/csi-spl/spool-hub-api/internal/rbac"
)

// SPL-9129 (owner, csitea 9d6d1ea2): the workspace staff delete the chats
// that visitors start from the website chat. A visitor channel's creator is
// the visitor's own guest id, so the creator-only channel door refused the
// owner and every admin (spec 121 4.4 now says staff may delete it). One
// probe each: the owner deletes the visitor's topic; a developer may not
// delete the visitor channel; the owner deletes it, and the visitor's token
// dies with it; an admin may not archive a second one but deletes it.
// CONTROL: a channel a member created stays creator-only, for the owner too.
func TestEmbedStaffDeletesVisitorChat(t *testing.T) {
	clk := &testClock{t: time.Now().UTC()}
	e := staffEnv(t, true, clk)
	pg := pgOnly(t, e)
	tid, _ := e.tenant()
	owner, admin, dev := seat(t, e, tid, rbac.BizOwner), seat(t, e, tid, rbac.Admin), seat(t, e, tid, rbac.Developer)
	embed := seedEmbed(t, pg, tid, true)
	tok, ch := mint(t, e, tid, embed)
	if code, raw := embedCall(t, e, tid, http.MethodPost, "/v1/embed/"+embed+"/messages", tok, solvedPost(t, e, tid, embed, tok, "a question")); code != http.StatusCreated {
		t.Fatalf("post: %d %s", code, raw)
	}
	lines := readLines(t, e, tid, embed, tok)
	if len(lines.Messages) != 1 {
		t.Fatalf("the visitor reads %+v, want its one line", lines)
	}
	if code, raw := call(t, e, tid, http.MethodDelete, "/v1/messages/"+lines.Messages[0].MsgID+"/topic", owner, nil); code != http.StatusOK {
		t.Errorf("the owner deletes the visitor's topic: %d %v, want 200", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodDelete, "/v1/channels/"+ch, dev, nil); code == http.StatusNoContent {
		t.Errorf("a developer deleted the visitor channel: %d %v, want a refusal", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodDelete, "/v1/channels/"+ch, owner, nil); code != http.StatusNoContent {
		t.Fatalf("the owner deletes the visitor channel: %d %v, want 204", code, raw)
	}
	if code, _ := embedCall(t, e, tid, http.MethodGet, "/v1/embed/"+embed+"/messages", tok, ""); code != http.StatusUnauthorized {
		t.Errorf("the visitor's token after the owner's delete: %d, want 401", code)
	}
	_, ch2 := mint(t, e, tid, embed)
	if code, raw := call(t, e, tid, http.MethodPut, "/v1/channels/"+ch2+"/archive", admin, nil); code != http.StatusForbidden {
		t.Errorf("an admin archived a visitor channel: %d %v, want 403 (archive stays the creator's)", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodDelete, "/v1/channels/"+ch2, admin, nil); code != http.StatusNoContent {
		t.Errorf("an admin deletes a visitor channel: %d %v, want 204", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodPost, "/v1/channels", dev, map[string]any{"channel": "dev-room"}); code != http.StatusCreated && code != http.StatusOK {
		t.Fatalf("CONTROL: the developer creates a channel: %d %v", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodDelete, "/v1/channels/dev-room", owner, nil); code != http.StatusForbidden && code != http.StatusNotFound {
		t.Errorf("CONTROL: the owner deleted a member's channel: %d %v, want 403 or 404", code, raw)
	}
	if code, raw := call(t, e, tid, http.MethodGet, "/v1/channels/dev-room/members", dev, nil); code != http.StatusOK {
		t.Errorf("CONTROL: the member's channel after the owner's try: %d %v, want it still there", code, raw)
	}
}
