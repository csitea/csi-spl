package hub

import (
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-9355 row P2-03b: an issue task's scope matches a word, a link and a key
// that stand only in a field, and the digest of its cause sees a field change.
func TestScheduledTaskReadsIssueFields(t *testing.T) {
	r := newTaskRig(t)
	note := store.TaskActionSpec{Mention: []string{"HUM-2"}}
	word := r.eventTask(t, "HUM-1", "issue", "issue_new", "walrus", "notify", note)
	key := r.eventTask(t, "HUM-1", "issue", "issue_new", "SPL-777", "notify", note)
	unset := r.eventTask(t, "HUM-1", "issue", "issue_new", "defined", "notify", note)
	title, kind, text := "plain", store.IssueKindEpic, "the walrus of SPL-777"
	ds := []string{r.post(t, "ops", "", "HUM-1", "talk")}
	i, ie := r.s.createIssue(t.Context(), r.tid, "HUM-1", issueRequest{Title: &title, Kind: &kind, Discussions: &ds,
		issueFieldsRequest: issueFieldsRequest{AttrContext: &text}})
	if ie != nil {
		t.Fatalf("create issue: %+v", ie)
	}
	r.s.taskEventsWait()
	if w, k, u := len(r.runsOf(t, word)), len(r.runsOf(t, key)), len(r.runsOf(t, unset)); w != 1 || k != 1 || u != 0 {
		t.Errorf("runs by word %d, by key %d, by the unset value %d; want 1, 1, 0", w, k, u)
	}
	was := issueStateDigest(i)
	i.DodGo = "yes"
	if issueStateDigest(i) == was {
		t.Error("the digest does not see a change of dod_go")
	}
}
