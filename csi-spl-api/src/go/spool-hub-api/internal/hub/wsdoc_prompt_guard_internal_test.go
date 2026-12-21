package hub

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// SPL-8920: the prompt docs guard's places (prefix and suffix neighbours,
// case, an empty path) and its failure paths: a store that cannot place a
// node, or a lookup that fails, refuses the write (500, fail closed); a node
// that does not exist passes to the write's own 404; a guarded place refuses
// an agent token without asking the member store.
//
// CONTROL (commit body): promptDocsPlace treating a lookup error as "not
// found" fails the "lookup fails" case (the write went on).

func TestPromptDocsPlaces(t *testing.T) {
	for _, c := range []struct {
		kind    string
		folders []string
		want    bool
	}{
		{"doc", []string{"prompts", "sys"}, true},
		{"doc", []string{"Prompts", "SYS", "rules"}, true},
		{"doc", []string{"prompts"}, false},
		{"doc", []string{"prompts", "system"}, false},
		{"doc", []string{"prompts", "sys2"}, false},
		{"doc", []string{"my-prompts", "sys"}, false},
		{"doc", []string{"x", "prompts", "sys"}, false},
		{"doc", []string{}, false},
		{"doc", nil, false},
		{"doc", []string{"prompts ", "sys"}, false},
		{"folder", []string{"prompts"}, true},
		{"folder", []string{"PROMPTS"}, true},
		{"folder", []string{"prompts", "sys"}, true},
		{"folder", []string{"prompts", "sys", "briefs"}, true},
		{"folder", []string{"prompts", "loops"}, false},
		{"folder", []string{"promptsx"}, false},
		{"folder", []string{"x", "prompts"}, false},
		{"folder", []string{}, false},
		{"root", []string{}, false},
		{"root", []string{"prompts", "sys"}, false},
	} {
		if got := promptPlaceGuarded(store.DocPlace{Kind: c.kind, Folders: c.folders}); got != c.want {
			t.Errorf("%s %q: guarded = %v, want %v", c.kind, c.folders, got, c.want)
		}
	}
}

// promptPlaceStore is a docTreeStore with only the place lookup.
type promptPlaceStore struct {
	docTreeStore
	place store.DocPlace
	err   error
}

func (p promptPlaceStore) DocPlaceOf(context.Context, string, string, bool) (store.DocPlace, error) {
	return p.place, p.err
}

// promptNoPlaceStore is a docTreeStore without the lookup.
type promptNoPlaceStore struct{ docTreeStore }

func TestPromptDocsGuardFailClosed(t *testing.T) {
	s := &Server{}
	sys := store.DocPlace{Kind: "doc", Folders: []string{"prompts", "sys"}}
	for _, c := range []struct {
		name  string
		st    docTreeStore
		ok    bool
		code  int
		token string
	}{
		{"no lookup in the store", promptNoPlaceStore{}, false, 500, "prompt_docs_guard_off"},
		{"lookup fails", promptPlaceStore{err: errors.New("connection reset")}, false, 500, "prompt_docs_guard_failed"},
		{"lookup fails under a not-found word", promptPlaceStore{err: errors.New("not found: the pool")}, false, 500, "prompt_docs_guard_failed"},
		{"no such node", promptPlaceStore{err: store.ErrDocNodeNotFound}, true, 200, ""},
		{"an agent on a prompt doc", promptPlaceStore{place: sys}, false, 403, codePromptDocsAdminOnly},
		{"an agent elsewhere", promptPlaceStore{place: store.DocPlace{Kind: "doc", Folders: []string{"notes"}}}, true, 200, ""},
	} {
		w := httptest.NewRecorder()
		r := httptest.NewRequest(http.MethodPatch, "/v1/workspace/doctree/x", nil)
		call := docTreeCall{tenant: "t1", who: "box-1", agent: true, st: c.st}
		got := s.promptDocsGuardNode(w, r, call, "00000000-0000-0000-0000-000000000001", true)
		if got != c.ok || w.Code != c.code || !strings.Contains(w.Body.String(), c.token) {
			t.Errorf("%s: ok=%v %d %s, want ok=%v %d %s", c.name, got, w.Code, w.Body.String(), c.ok, c.code, c.token)
		}
	}
	// the head's read-only state fails closed too: a failed lookup reads read-only
	c := docTreeCall{tenant: "t1", who: "box-1", agent: true, st: promptPlaceStore{err: errors.New("boom")}}
	if !s.promptDocsReadOnly(context.Background(), c, "d") {
		t.Error("a failed lookup must read as read-only")
	}
	c.st = promptPlaceStore{err: store.ErrDocNodeNotFound}
	if s.promptDocsReadOnly(context.Background(), c, "d") {
		t.Error("no such doc is not a prompt doc")
	}
	c.tenant = store.SystemTenant
	c.st = promptPlaceStore{place: sys}
	if s.promptDocsReadOnly(context.Background(), c, "d") {
		t.Error("the repo docs keep their own rule")
	}
}
