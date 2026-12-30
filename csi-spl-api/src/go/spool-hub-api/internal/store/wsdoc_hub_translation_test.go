package store

import (
	"context"
	"errors"
	"testing"
)

// Spec 202 row L2 (SPL-7156), the store side: the listings hold a source
// once, a title still names one document, and the lock of a source carries
// its translations.
func TestDocTranslationListsAndLock(t *testing.T) {
	pg, tid := wsDocPG(t)
	ctx := context.Background()
	src := trSource(t, pg, tid)
	tr, err := pg.DocTranslationCreate(ctx, tid, DocTranslationNew{Source: src, Lang: "fi", MadeBy: "gct", Actor: "t"})
	if err != nil {
		t.Fatal(err)
	}
	hs, err := pg.DocList(ctx, tid, "", 10)
	if err != nil || len(hs) != 1 || hs[0].ID != src {
		t.Fatalf("list %+v %v, want the source alone", hs, err)
	}
	if h, err := pg.DocHeadOf(ctx, tid, tr.DocID); err != nil || h.ID != tr.DocID {
		t.Fatalf("head by id %+v %v", h, err)
	}
	if _, ns, err := pg.DocNodes(ctx, tid, ""); err != nil || len(ns) != 1 || ns[0].DocID != src {
		t.Fatalf("nodes %+v %v, want the source alone", ns, err)
	}
	if h, _, n, err := pg.DocPromptByTitle(ctx, tid, "Guide"); err != nil || n != 1 || h.ID != src {
		t.Fatalf("by title: %d documents, %s %v, want the source", n, h.ID, err)
	}
	all := []string{"workspace:*"}
	l, err := pg.DocLangsOf(ctx, tid, src, "en", all)
	if err != nil || !l.Readable || l.Lang != "en" || len(l.Rows) != 1 || !l.Rows[0].On || l.Rows[0].Stale || l.Rows[0].Title != "Guide" {
		t.Fatalf("langs %+v %v", l, err)
	}
	if in, err := pg.DocTranslationsIn(ctx, tid, "fi", []string{src}, all); err != nil || in[src].DocID != tr.DocID {
		t.Fatalf("in fi %+v %v", in, err)
	}
	if _, err := pg.DocLangsOf(ctx, tid, "nope", "en", all); !errors.Is(err, ErrDocNotFound) {
		t.Fatalf("a bad id: %v", err)
	}
	trExec(t, pg, tid, `UPDATE workspace_doc_namespace SET rules = '{"readers":{"mode":"allowlist","subjects":["role:admin"]}}' WHERE tenant_id = $1`, tid)
	for _, c := range []struct {
		subjects []string
		want     bool
	}{{nil, false}, {all, false}, {[]string{"role:admin"}, true}} {
		if l, err := pg.DocLangsOf(ctx, tid, src, "en", c.subjects); err != nil || l.Readable != c.want {
			t.Fatalf("allowlist, %v: %+v %v, want readable %v", c.subjects, l, err, c.want)
		}
	}
	hum := WithHuman(ctx, "HUM-7")
	if _, err := pg.DocLock(hum, tid, tr.DocID, 0, true, "HUM-7"); !errors.Is(err, ErrDocRefused) {
		t.Fatalf("a translation locked by itself: %v", err)
	}
	for _, on := range []bool{true, false} {
		if _, err := pg.DocLock(hum, tid, src, 0, on, "HUM-7"); err != nil {
			t.Fatal(err)
		}
		if _, err := pg.DocHeadOf(ctx, tid, tr.DocID); errors.Is(err, ErrDocNotFound) != on {
			t.Fatalf("lock %v: the translation for no human: %v", on, err)
		}
		if h, err := pg.DocHeadOf(hum, tid, tr.DocID); err != nil || (h.Restricted == "HUM-7") != on {
			t.Fatalf("lock %v: the translation for its human: %+v %v", on, h, err)
		}
	}
}
