package hub

import (
	"context"
	"errors"
	"net/http"
	"testing"

	"github.com/csitea/csi-spl/spool-hub-api/internal/promptdoc"
	"github.com/csitea/csi-spl/spool-hub-api/internal/store"
)

// Spec 204 row QL-2 (SPL-7651): readPromptDoc's own guards, store-free, and
// on the memory store. The Postgres reads are prompt_doc_test.go.
//
// RED CONTROLS (commit body):
//   - drop readPromptDoc's "maxChars <= 0" refusal: Extract reads 0 as no
//     char cap, the memory-store call below then reaches the store, and
//     TestReadPromptDocRefusesNoCap fails on 0 and -1 (QL-1 R7 note N3).
//   - drop the HumanOf(ctx) refusal: TestReadPromptDocRefusesHumanCtx fails.
//
//	go test ./internal/hub -run 'ReadPromptDoc|PromptDocWriters' -v

func memPromptServer() *Server { return &Server{o: Options{Store: store.NewMemory()}} }

func promptDocCode(t *testing.T, err error) (int, string) {
	t.Helper()
	var pe *promptDocError
	if !errors.As(err, &pe) {
		t.Fatalf("error %v (%T), want *promptDocError", err, err)
	}
	return pe.status, pe.code
}

// TestReadPromptDocRefusesNoCap (N3): a zero or negative char or byte cap is
// refused by readPromptDoc itself, before the link or the store is read.
func TestReadPromptDocRefusesNoCap(t *testing.T) {
	s := memPromptServer()
	doc := "be6e6b23-420f-4866-b83a-8f3b9d6743c5"
	for _, c := range []struct{ chars, bytes int }{{0, promptdoc.PromptDocMaxBytes}, {-1, promptdoc.PromptDocMaxBytes},
		{8000, 0}, {8000, -5}} {
		_, err := s.readPromptDoc(context.Background(), "t1", "HUM-1", doc, c.chars, c.bytes)
		if _, code := promptDocCode(t, err); code != "prompt_doc_cap" {
			t.Errorf("caps %d/%d: %v, want prompt_doc_cap", c.chars, c.bytes, err)
		}
	}
	// CONTROL: a positive cap gets past the guard to the store.
	_, err := s.readPromptDoc(context.Background(), "t1", "HUM-1", doc, 8000, promptdoc.PromptDocMaxBytes)
	if status, code := promptDocCode(t, err); status != http.StatusNotFound || code != "workspace_doc_tree_off" {
		t.Fatalf("CONTROL memory store: %d %s, want 404 workspace_doc_tree_off", status, code)
	}
}

// TestReadPromptDocRefusesHumanCtx: a context marked with a human (the
// preview's request after docTreeCaller) is refused, so no consumer reads a
// locked document through its owner's session.
func TestReadPromptDocRefusesHumanCtx(t *testing.T) {
	ctx := store.WithHuman(context.Background(), "HUM-1")
	if store.HumanOf(ctx) == "" {
		t.Fatal("WithHuman did not mark the context")
	}
	_, err := memPromptServer().readPromptDoc(ctx, "t1", "HUM-1", "be6e6b23-420f-4866-b83a-8f3b9d6743c5", 8000, 100)
	if _, code := promptDocCode(t, err); code != "prompt_doc_human_ctx" {
		t.Fatalf("human ctx: %v, want prompt_doc_human_ctx", err)
	}
}

// TestReadPromptDocBadLink: a bad link is 400 prompt_doc_invalid_link before
// the store is asked (the memory store would answer workspace_doc_tree_off).
func TestReadPromptDocBadLink(t *testing.T) {
	for _, l := range []string{"", "be6e6b23", "/t/be6e6b23-420f-4866-b83a-8f3b9d6743c5", "javascript:alert(1)"} {
		_, err := memPromptServer().readPromptDoc(context.Background(), "t1", "HUM-1", l, 8000, 100)
		if status, code := promptDocCode(t, err); status != http.StatusBadRequest || code != promptdoc.CodeInvalidLink {
			t.Errorf("link %q: %d %s, want 400 %s", l, status, code, promptdoc.CodeInvalidLink)
		}
	}
}

// TestPromptDocWritersCheck (W1/W7, OQ4=A): Wave 1 refuses a link on a
// setting whose editors are narrower than workspace docs.write.
func TestPromptDocWritersCheck(t *testing.T) {
	if err := promptDocWritersCheck(false); err != nil {
		t.Fatalf("editors as wide as docs.write: %v", err)
	}
	if status, code := promptDocCode(t, promptDocWritersCheck(true)); status != http.StatusForbidden || code != codePromptDocWritersTooWide {
		t.Fatalf("narrower editors: %d %s, want 403 %s", status, code, codePromptDocWritersTooWide)
	}
}
