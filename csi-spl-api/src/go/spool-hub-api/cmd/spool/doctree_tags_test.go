package main

import (
	"encoding/json"
	"net/http"
	"slices"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// serveTags is the hub's /v1/workspace/doctree/{doc}/tags[/{slug}]
// (internal/hub/wsdoc_tags.go): GET reads, POST {"tag"} adds, DELETE removes,
// with the hub's own slug rule, its limit and its refusals.
func (h *dtHub) serveTags(w http.ResponseWriter, r *http.Request, doc string, slug []string, body []byte) {
	refuse := func(status int, code, detail string) {
		writeJSON(w, status, map[string]string{"error": code, "detail": detail})
	}
	if r.URL.Query().Get("fs") == "repo" {
		refuse(http.StatusForbidden, "repo_docs_untaggable", "a repo doc is every workspace's: it carries no workspace tag")
		return
	}
	if h.docs[doc] == nil {
		refuse(http.StatusNotFound, "not_found", "no such document or item")
		return
	}
	raw, key := strings.Join(slug, "/"), "removed"
	switch r.Method {
	case http.MethodGet:
		writeJSON(w, http.StatusOK, map[string]any{"doc": doc, "tags": append([]string{}, h.tags[doc]...)})
		return
	case http.MethodPost:
		var in struct {
			Tag string `json:"tag"`
		}
		_ = json.Unmarshal(body, &in)
		raw, key = in.Tag, "added"
	}
	tag, err := store.NormalizeTopicTag(raw)
	at := slices.Index(h.tags[doc], tag)
	switch {
	case err != nil:
		refuse(http.StatusBadRequest, "bad_tag", "a tag is 1..40 letters, digits, '-', '_' or '.'")
		return
	case key == "added" && at < 0 && len(h.tags[doc]) >= store.TopicTagsMax:
		refuse(http.StatusBadRequest, "too_many_tags", "a document has at most 10 tags")
		return
	case key == "added" && at < 0:
		h.tags[doc] = append(h.tags[doc], tag)
	case key == "removed" && at >= 0:
		h.tags[doc] = slices.Delete(h.tags[doc], at, at+1)
	}
	writeJSON(w, http.StatusOK, map[string]any{"doc": doc, "tags": append([]string{}, h.tags[doc]...), key: tag, "set_by": "c-101"})
}

// dtTagsOf is the tags list of one answer, joined.
func dtTagsOf(t *testing.T, out map[string]any) string {
	t.Helper()
	l, ok := out["tags"].([]any)
	if !ok {
		t.Fatalf("the answer has no tags list: %v", out)
	}
	var s []string
	for _, x := range l {
		s = append(s, x.(string))
	}
	return strings.Join(s, ",")
}

// TestDocTreeTags: tags reads, tag-add adds (twice changes nothing and is no
// error), tag-remove removes, each over its own route (SPL-9483).
func TestDocTreeTags(t *testing.T) {
	h := newDTHub(t)
	dtOK(t, "create", "--title", "T")
	route := "/v1/workspace/doctree/" + dtDocID + "/tags"
	for _, c := range []struct {
		args       []string
		tags, call string
	}{
		{[]string{"tags", dtDocID}, "", "GET " + route},
		{[]string{"tag-add", dtDocID, "#Q4 Plan"}, "q4-plan", "POST " + route},
		{[]string{"tag-add", dtDocID, "billing"}, "q4-plan,billing", "POST " + route},
		{[]string{"tag-add", dtDocID, "billing"}, "q4-plan,billing", "POST " + route},
		{[]string{"tags", dtDocID}, "q4-plan,billing", "GET " + route},
		{[]string{"tag-remove", dtDocID, "q4-plan"}, "billing", "DELETE " + route + "/q4-plan"},
		{[]string{"tag-remove", dtDocID, "#Billing"}, "", "DELETE " + route + "/#Billing"},
		{[]string{"tags", dtDocID}, "", "GET " + route},
	} {
		out := dtOK(t, c.args...)
		if got := dtTagsOf(t, out); got != c.tags || out["doc"] != dtDocID {
			t.Errorf("%v: answer %v, want tags %q", c.args, out, c.tags)
		}
		if last := h.calls[len(h.calls)-1]; last != c.call {
			t.Errorf("%v called %q, want %q", c.args, last, c.call)
		}
	}
}

// TestDocTreeTagsRefused: the hub's 4xx is non-zero with its status and error
// code on stderr, nothing on stdout; a malformed command never reaches it.
func TestDocTreeTagsRefused(t *testing.T) {
	h := newDTHub(t)
	dtOK(t, "create", "--title", "T")
	h.tags[dtDocID] = strings.Split("a,b,c,d,e,f,g,h,i,j", ",")
	refused := func(want string, args ...string) {
		t.Helper()
		rc, out, errOut := captureRun(t, append([]string{"doctree"}, args...))
		if rc == 0 || out != "" || !strings.Contains(errOut, want) {
			t.Errorf("%v: rc %d, stdout %q, stderr %q; want non-zero with %q", args, rc, out, errOut, want)
		}
	}
	refused("400: too_many_tags (a document has at most 10 tags)", "tag-add", dtDocID, "k")
	refused("400: bad_tag (", "tag-add", dtDocID, "a,b")
	refused("400: bad_tag (", "tag-remove", dtDocID, "a/b")
	refused("no such document or item", "tags", "no-such-doc")
	refused("no such document or item", "tag-add", "no-such-doc", "k")
	t.Setenv("SPOOL_DOCTREE_FS", "repo")
	refused("403: repo_docs_untaggable (", "tags", dtDocID)
	t.Setenv("SPOOL_DOCTREE_FS", "")
	if got := strings.Join(h.tags[dtDocID], ","); got != "a,b,c,d,e,f,g,h,i,j" {
		t.Errorf("a refused write changed the tags: %s", got)
	}

	n := len(h.calls)
	refused("usage: spool doctree tags <doc>", "tags")
	refused("usage: spool doctree tag-add <doc> <tag>", "tag-add", dtDocID)
	refused("usage: spool doctree tag-add <doc> <tag>", "tag-add", dtDocID, "a", "b")
	refused("the tag is empty", "tag-add", dtDocID, " ")
	refused("usage: spool doctree tag-remove <doc> <slug>", "tag-remove", dtDocID)
	// "." and ".." are path steps: the hub's router would redirect the DELETE.
	for _, s := range []string{"", ".", ".."} {
		refused("tag-remove: ", "tag-remove", dtDocID, s)
	}
	for _, args := range [][]string{{"tags", dtDocID}, {"tag-add", dtDocID, "k"}, {"tag-remove", dtDocID, "a"}} {
		if rc, out, errOut := captureRun(t, append([]string{"doctree", "--check"}, args...)); rc != 0 || out != "" {
			t.Errorf("--check %v: rc %d, stdout %q, stderr %q", args, rc, out, errOut)
		}
	}
	if len(h.calls) != n {
		t.Errorf("a malformed or --check command reached the hub: %v", h.calls[n:])
	}
}
