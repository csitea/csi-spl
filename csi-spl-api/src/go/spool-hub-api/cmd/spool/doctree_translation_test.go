package main

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
)

const dtTrRoute = "/v1/workspace/doctree/" + dtDocID + "/translations"

// dtTrHub is dtHub with the translation routes; reqs logs each request as "<method> <uri> <body>".
type dtTrHub struct {
	*dtHub
	reqs []string
	item string // a heading of the document dtDocID
}

func newDTTrHub(t *testing.T) *dtTrHub {
	t.Helper()
	h := &dtTrHub{dtHub: newDTHub(t)}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		r.Body = io.NopCloser(bytes.NewReader(b))
		h.reqs = append(h.reqs, strings.TrimSpace(r.Method+" "+r.URL.RequestURI()+" "+string(b)))
		switch {
		case r.URL.Path == "/v1/ws":
			h.wsHello(w, r)
		case !strings.HasPrefix(r.URL.Path, dtTrRoute):
			h.serve(w, r)
		case strings.Contains(string(b), "confirm"):
			writeJSON(w, http.StatusForbidden, map[string]string{"error": "confirm_needs_human", "detail": "only a signed-in member"})
		default:
			writeJSON(w, http.StatusOK, map[string]any{"lang": "fi", "state": "draft"})
		}
	}))
	t.Cleanup(srv.Close)
	docEnv(t, srv.URL)
	dtOK(t, "create", "--title", "T")
	h.item = dtOK(t, "add", dtDocID, "--kind", "heading", "--title", "H")["item"].(string)
	dtOK(t, "asset-put", dtDocID, "guide.assets/01-map.png", "--file", "doctree_tags.go") // any bytes do
	return h
}

// run is one command's exit code, stderr and hub requests without the sign-in.
func (h *dtTrHub) run(t *testing.T, args ...string) (int, string, []string) {
	t.Helper()
	h.reqs = nil
	rc, _, errOut := captureRun(t, append([]string{"doctree"}, args...))
	return rc, errOut, slices.DeleteFunc(slices.Clone(h.reqs), func(s string) bool { return strings.HasPrefix(s, "GET /v1/ws") })
}

// TestDocTreeLocale: each request of a read verb sends $SPOOL_DOCTREE_LOCALE as ?locale=, none of a
// write verb does (edit and add read first), and every verb of the table is one or the other.
func TestDocTreeLocale(t *testing.T) {
	h := newDTTrHub(t)
	reads := [][]string{{"list"}, {"list", "--topic", "x"}, {"nodes"}, {"nodes", "--parent", "f1"}, {"head", dtDocID},
		{"read", dtDocID}, {"read", dtDocID, "--item", h.item}, {"export", dtDocID}, {"asset-get", dtDocID, "guide.assets/01-map.png"},
		{"tags", dtDocID}, {"translations", dtDocID}}
	writes := [][]string{{"folder", "--name", "n"}, {"folder-delete", "f1"}, {"move-node", "n1"}, {"create", "--title", "U"},
		{"add", dtDocID, "--kind", "para", "--text", "p"}, {"edit", dtDocID, h.item, "--field", "title", "--value", "v"},
		{"move", dtDocID, h.item}, {"rename", dtDocID, "--title", "V"}, {"asset-put", dtDocID, "guide.assets/01-map.png", "--file", "doctree_tags.go"},
		{"media-put", dtDocID, "--file", "doctree_tags.go"}, {"tag-add", dtDocID, "k"}, {"tag-remove", dtDocID, "k"},
		{"translation-add", dtDocID, "fi"}, {"translation-set", dtDocID, "fi", "state=draft"}, {"delete", dtDocID}}
	seen := map[string]bool{}
	check := func(cmds [][]string, env string, want int) {
		t.Helper()
		t.Setenv("SPOOL_DOCTREE_LOCALE", env)
		for _, args := range cmds {
			seen[args[0]] = true
			rc, errOut, reqs := h.run(t, args...)
			if rc != 0 || len(reqs) == 0 {
				t.Errorf("%v: rc %d, stderr %q, requests %v", args, rc, errOut, reqs)
			}
			for _, r := range reqs {
				if strings.Count(r, "locale=") != want || strings.Count(r, "locale=fi") != want {
					t.Errorf("SPOOL_DOCTREE_LOCALE=%q %v sent %q, want locale=fi %d time(s)", env, args, r, want)
				}
			}
		}
	}
	check(reads, "", 0)
	check(reads, "fi", 1)
	check(reads[:1], "fi-FI", 1)
	check(writes, "fi", 0)
	for _, v := range docTreeVerbs {
		if !seen[v.name] {
			t.Errorf("verb %q is in neither list: does it send ?locale=?", v.name)
		}
	}
	h = newDTTrHub(t)
	t.Setenv("SPOOL_DOCTREE_FS", "repo")
	want := "GET /v1/workspace/doctree/" + dtDocID + "/subtree?item=" + h.item + "&fs=repo&locale=fi"
	if rc, errOut, reqs := h.run(t, "read", dtDocID, "--item", h.item); rc != 0 || len(reqs) != 1 || reqs[0] != want {
		t.Errorf("rc %d, stderr %q, requests %v, want %q", rc, errOut, reqs, want)
	}
}

// TestDocTreeTranslationVerbs: each verb sends its route and body.
func TestDocTreeTranslationVerbs(t *testing.T) {
	h := newDTTrHub(t)
	for _, c := range []struct {
		args         []string
		want, refuse string
	}{
		{[]string{"translations", dtDocID}, "GET " + dtTrRoute, ""},
		{[]string{"translation-add", dtDocID, "fi"}, "POST " + dtTrRoute + ` {"lang":"fi"}`, ""},
		{[]string{"translation-add", dtDocID, "fi-FI", "gct"}, "POST " + dtTrRoute + ` {"lang":"fi","made_by":"gct"}`, ""},
		{[]string{"translation-set", dtDocID, "fi", "state=published"}, "PATCH " + dtTrRoute + `/fi {"state":"published"}`, ""},
		{[]string{"translation-set", dtDocID, "fi", "check=gct:1a:7:42"},
			"PATCH " + dtTrRoute + `/fi {"check_item_rev":42,"check_rev":7,"check_run":"gct:1a"}`, ""},
		{[]string{"translation-set", dtDocID, "fi", "confirm"}, "PATCH " + dtTrRoute + `/fi {"confirm":true}`,
			"403: confirm_needs_human (only a signed-in member)"},
	} {
		rc, errOut, reqs := h.run(t, c.args...)
		if (rc != 0) != (c.refuse != "") || !strings.Contains(errOut, c.refuse) || len(reqs) != 1 || reqs[0] != c.want {
			t.Errorf("%v: rc %d, stderr %q, requests %q, want %q", c.args, rc, errOut, reqs, c.want)
		}
	}
}

// TestDocTreeTranslationRefused: a bad language or argument fails before any call, the sign-in included.
func TestDocTreeTranslationRefused(t *testing.T) {
	h := newDTTrHub(t)
	refused := func(want string, args ...string) {
		t.Helper()
		rc, errOut, _ := h.run(t, args...)
		if rc == 0 || !strings.Contains(errOut, want) || len(h.reqs) != 0 {
			t.Errorf("%v: rc %d, stderr %q, requests %v; want a refusal with %q and no call", args, rc, errOut, h.reqs, want)
		}
	}
	refused(dtTranslationsUsage, "translations")
	refused(dtTranslationAddUsage, "translation-add", dtDocID)
	refused(dtTranslationAddUsage, "translation-add", dtDocID, "fi", "gct", "x")
	refused(dtTranslationSetUsage, "translation-set", dtDocID, "fi")
	refused(`"xx" is not a language code`, "translation-add", dtDocID, "xx")
	refused(`"" is not a language code`, "translation-set", dtDocID, "", "confirm")
	for _, bad := range []string{"", "state", "state=", "xstate=draft", "confirm=true", "confirmed", "r:1:2", "check=", "check=r:1",
		"check=:1:2", "check=r:1:x", "check=r:1:-2", "check=r:1:2x", "check=r:1:2\n", "check=r:01:2", "check=r:1:99999999999999999999"} {
		refused("translation-set: ", "translation-set", dtDocID, "fi", bad)
	}
	t.Setenv("SPOOL_DOCTREE_LOCALE", "xx")
	for _, args := range [][]string{{"head", dtDocID}, {"export", dtDocID}, {"rename", dtDocID, "--title", "V"}, {"--check", "list"}} {
		refused(`SPOOL_DOCTREE_LOCALE: "xx" is not a language code`, args...)
	}
}
