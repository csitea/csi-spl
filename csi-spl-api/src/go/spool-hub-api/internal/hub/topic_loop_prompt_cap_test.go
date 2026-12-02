package hub_test

import (
	"net/http"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/msg"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// TestTopicLoopPrompt8000PostsWhole: a loop of 8000 characters (SPL-7003,
// owner msg ea3013b3) is added through the route and fires with its whole
// prompt in the message body. Each character is a 4-byte rune, and the
// fired post's quote is at its own cap, so the body is as large as a loop
// prompt can make it and still within the message limit (msg.MaxBodyBytes).
// 8001 characters are refused by the route.
func TestTopicLoopPrompt8000PostsWhole(t *testing.T) {
	r := newLoopRig(t)
	prompt := strings.Repeat("😀", store.TopicLoopPromptMax)
	if store.TopicLoopPromptMax != 8000 {
		t.Fatalf("TopicLoopPromptMax = %d, want 8000", store.TopicLoopPromptMax)
	}
	over := map[string]any{"prompt": prompt + "😀", "triggers": []string{store.LoopAfterHumanReply}}
	if code, out := call(t, r.e, r.tid, http.MethodPost, "/v1/topics/"+r.task+"/loops", "HUM-1", over); code != http.StatusBadRequest {
		t.Fatalf("a loop of 8001 characters: %d %v, want 400", code, out)
	}
	r.addLoop(t, map[string]any{"prompt": prompt, "triggers": []string{store.LoopAfterHumanReply}})
	w := dialMember(t, r.e, r.tid, "Owner", "HUM-1")
	r.wuiPost(t, w, uuidV4(), "", strings.Repeat("😀", 2000))
	r.wuiBarrier(t, w)
	p := r.wantPrompts(t, "an 8000-character loop", 1)[0]
	if !strings.Contains(p.Body, "\n\n"+prompt+"\n\n> ") {
		t.Fatalf("the fired body (%d bytes) lacks the whole 8000-character prompt", len(p.Body))
	}
	if len(p.Body) > msg.MaxBodyBytes {
		t.Fatalf("the fired body is %d bytes, over the message limit %d", len(p.Body), msg.MaxBodyBytes)
	}
}
