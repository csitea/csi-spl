// SPDX-License-Identifier: AGPL-3.0-only

package hub_test

import (
	"net/http"
	"slices"
	"testing"
)

// Spec 212 5.1 (SPL-9441): tag: and issue: in GET /v1/view/search.
//
//	go test ./internal/hub -run 'SearchMessageTag|SearchIssueKey' -v

// searchIDs is q's hits as member as in tid, section -> sorted ids.
func searchIDs(t *testing.T, e *env, tid, as, q string) map[string][]string {
	t.Helper()
	code, _, r, raw := searchGet(t, e, tid, q, "", memberHeader, as)
	if code != http.StatusOK {
		t.Fatalf("%q as %s: %d %v", q, as, code, raw)
	}
	out := map[string][]string{}
	for group, id := range map[string]string{"messages": "msg_id", "topics": "task_id", "issues": "key"} {
		for _, row := range r.Groups[group].Results {
			out[group] = append(out[group], row[id].(string))
		}
		slices.Sort(out[group])
	}
	return out
}

func idsOf(ids ...string) []string { slices.Sort(ids); return ids }

// TestSearchIssueKeyDoors: every caller x tag: and issue:. Each finds the
// issue and the messages it may read: the private channel's only its members,
// the DM only its two ends, another workspace's member none. A foreign key
// finds nothing, a value that is no key is a 400 naming the term.
// RED CONTROL: SearchMessages without its read door: HUM-2, HUM-8 and HUM-9
// find the private message and the DM.
func TestSearchIssueKeyDoors(t *testing.T) {
	f := newFeedRig(t)
	privateChannel(t, f.e, f.tid, "priv", "HUM-1", "HUM-3")
	priv := f.put(t, uuidV4(), "priv", "HUM-1", "secret about "+f.key, 2)
	dm := f.put(t, uuidV4(), "", "HUM-1", "a DM about "+f.key, 3)
	open := f.put(t, uuidV4(), "lobby", "HUM-2", "open words on "+f.key, 4)
	f.put(t, uuidV4(), "lobby", "HUM-2", "nothing here", 5)
	for as, want := range map[string][]string{
		"HUM-1": idsOf(priv, dm, open),
		"HUM-3": idsOf(priv, open),
		"HUM-2": {open}, "HUM-8": {open}, "HUM-9": {open},
	} {
		got := searchIDs(t, f.e, f.tid, as, "issue:"+f.key)
		if !slices.Equal(got["messages"], want) || !slices.Equal(got["issues"], []string{f.key}) {
			t.Errorf("issue: as %s: %v, want the messages %v and the issue", as, got, want)
		}
		if got := searchIDs(t, f.e, f.tid, as, "tag:"+f.key); !slices.Equal(got["messages"], want) {
			t.Errorf("tag: as %s: %v, want %v", as, got["messages"], want)
		}
	}
	other, _ := f.e.tenant()
	for _, c := range [][2]string{{other, "issue:" + f.key}, {other, "tag:" + f.key}, {f.tid, "issue:CSI-1"}} {
		if got := searchIDs(t, f.e, c[0], "HUM-1", c[1]); len(got["messages"])+len(got["topics"])+len(got["issues"]) != 0 {
			t.Errorf("%s in %s finds %v", c[1], c[0], got)
		}
	}
	for _, q := range []string{"issue:", "issue:SPL-1x", "issue:billing"} {
		code, _, _, raw := searchGet(t, f.e, f.tid, "words "+q, "", memberHeader, "HUM-1")
		if code != http.StatusBadRequest || raw["error"] != "bad_query" || raw["token"] != q || raw["pos"] != float64(6) {
			t.Errorf("%q: %d %v, want 400 bad_query at the term", q, code, raw)
		}
	}
}

// TestSearchMessageTagLock (spec 025 row B5): a tagged message of a topic
// that touches a box locked to another member is not an admin's hit.
// RED CONTROL: searchSections without lockKeepResults: the admin finds it.
func TestSearchMessageTagLock(t *testing.T) {
	r := newViewRig(t)
	for _, m := range []string{r.ownMsg, r.shMsg} {
		if code, out := addMsgTag(t, r.e, r.tid, m, r.owner, "q4"); code != http.StatusOK {
			t.Fatalf("tag %s: %d %v", m, code, out)
		}
	}
	for as, want := range map[string][]string{r.owner: idsOf(r.ownMsg, r.shMsg), r.admin: {r.shMsg}} {
		if got := searchIDs(t, r.e, r.tid, as, "tag:q4"); !slices.Equal(got["messages"], want) {
			t.Errorf("%s: %v, want %v", as, got["messages"], want)
		}
	}
}

// TestSearchMessageTagHidden (specs/077 T016): a tagged message a moderator
// hid is no visitor's hit.
// RED CONTROL: searchSections without mod.keepResults: the visitor finds it.
func TestSearchMessageTagHidden(t *testing.T) {
	m := newModRig(t)
	if code, out := addMsgTag(t, m.e, m.demo, m.head, m.admin, "q4"); code != http.StatusOK {
		t.Fatalf("tag: %d %v", code, out)
	}
	if got := searchIDs(t, m.e, m.demo, m.v[3], "tag:q4"); !slices.Equal(got["messages"], []string{m.head}) {
		t.Fatalf("CONTROL: the visitor finds the shown message: %v", got)
	}
	if code, _ := call(t, m.e, m.demo, http.MethodPut, "/v1/messages/"+m.head+"/hidden", m.admin, nil); code != http.StatusOK {
		t.Fatalf("hide: %d", code)
	}
	if got := searchIDs(t, m.e, m.demo, m.v[3], "tag:q4"); len(got["messages"]) != 0 {
		t.Errorf("the visitor finds the hidden message: %v", got)
	}
}
